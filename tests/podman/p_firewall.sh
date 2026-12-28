#!/bin/bash
# firewall: real connections from the sandbox to two servers on the host
source "$(dirname "$0")/lib.sh"

# Two small web servers on the host. They answer every request with "hello" and
# are reachable from your network while this test runs; they serve nothing else.
P1=$(free_port); P2=$(free_port)
python3 - "$P1" "$P2" << 'EOF' &
import sys, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
class Hello(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200); self.end_headers(); self.wfile.write(b"hello")
    def log_message(self, *args): pass
for port in sys.argv[1:]:
    threading.Thread(target=ThreadingHTTPServer(("", int(port)), Hello).serve_forever).start()
EOF
SERVER=$!
trap 'kill $SERVER 2>/dev/null' EXIT

# The sandbox reaches the host under this name
HOST=host.containers.internal

# try.sh, used by all steps: connect to both servers. Prints "hello" or
# "blocked(N)", N = exit status of curl (7 = connection refused, 28 = timeout)
cat > "$PROJ/try.sh" << EOF
try() { r=\$(curl -s --noproxy '*' --max-time 5 "http://$HOST:\$1/") && echo "\$r" || echo "blocked(\$?)"; }
echo "server1=\$(try $P1)"
echo "server2=\$(try $P2)"
EOF
show "try.sh" < "$PROJ/try.sh"

step "Open network: both servers answer"
out=$(inside <<< 'bash try.sh')
contains "server 1 reachable"                     "$out" "server1=hello"
contains "server 2 reachable"                     "$out" "server2=hello"
if [[ "$out" != *"server1=hello"* ]]; then
    echo "  The sandbox cannot reach the host at all, the results below mean nothing."
fi

step "--allow HOST:PORT: only server 1"
out=$(inside --allow "$HOST:$P1" <<< 'bash try.sh')
contains "server 1 reachable"                     "$out" "server1=hello"
contains "server 2 refused"                       "$out" "server2=blocked(7)"

step "--allow :PORT: only the port of server 2, on any host"
out=$(inside --allow ":$P2" <<< 'bash try.sh')
contains "server 1 refused"                       "$out" "server1=blocked(7)"
contains "server 2 reachable"                     "$out" "server2=hello"

step "--net internet: not the host, except server 1; the internet stays open"
WWW=https://example.com
out=$(inside --net internet --allow "$HOST:$P1" <<< "bash try.sh; curl -s --noproxy '*' -m 10 -o /dev/null $WWW && echo internet=works")
contains "server 1 reachable (--allow)"           "$out" "server1=hello"
contains "server 2 refused"                       "$out" "server2=blocked(7)"
if curl -s -m 10 -o /dev/null "$WWW"; then
    contains "internet reachable, names resolve"  "$out" "internet=works"
else
    echo "  - skipped: this computer has no internet"
fi

step "--net locked: nothing outside, and dev cannot switch it off"
out=$(inside --net locked << 'EOF'
nft flush ruleset 2>/dev/null && echo "flush=done" || echo "flush=denied"
bash try.sh

# a server inside the sandbox must still work
python3 -m http.server 8000 --bind 127.0.0.1 >web.log 2>&1 &
for _ in $(seq 50); do      # it can take a while to start
    curl -s --noproxy '*' -m 5 -o /dev/null http://127.0.0.1:8000/; rc=$?
    [ "$rc" -ne 0 ] || { echo "loopback=works"; break; }
    sleep 0.2
done
[ "$rc" -eq 0 ] || echo "loopback: last curl status $rc, server: $(tail -1 web.log)"
EOF
)
contains "dev cannot remove the firewall"         "$out" "flush=denied"
contains "server 1 refused"                       "$out" "server1=blocked(7)"
contains "server 2 refused"                       "$out" "server2=blocked(7)"
contains "loopback works"                         "$out" "loopback=works"
[[ "$out" == *"loopback=works"* ]] || grep "^loopback" <<< "$out" | sed 's/^/      /'

# Only the firewall setup finds "allowed.test": this getent comes before the real
# one for root, other programs ask /etc/hosts and DNS as usual.
cat > "$DSTEST_DIR/getent" << EOF
#!/bin/bash
[ "\$2" != allowed.test ] || set -- "\$1" $HOST
exec /usr/bin/getent "\$@"
EOF
chmod 755 "$DSTEST_DIR/getent"
cat > "$DSTEST_DIR/names.sh" << EOF
PROFILE_dstest_PODMAN_ARGS=(-v "$DSTEST_DIR/getent:/usr/local/sbin/getent:ro")
EOF

step "--allow NAME:PORT: the name works in the sandbox without DNS"
out=$(inside --config "$DSTEST_DIR/names.sh" --allow "allowed.test:$P1" << EOF
grep allowed.test /etc/hosts
echo "name=\$(curl -s --noproxy '*' --max-time 5 http://allowed.test:$P1/)"
echo "port2=\$(curl -s --noproxy '*' --max-time 5 http://allowed.test:$P2/ || echo "blocked(\$?)")"
EOF
)
contains "server 1 answers under its name"        "$out" "name=hello"
contains "server 2 refused"                       "$out" "port2=blocked(7)"

step "Startup hooks run behind the firewall"
cat > "$DSTEST_DIR/hook.sh" << EOF
PROFILE_dstest_ROOT_STARTUP='
curl -s --noproxy "*" --max-time 5 -o /dev/null http://$HOST:$P1/ && echo "hook=open" || echo "hook=blocked"'
EOF
# the hook is part of the image: build with it, afterwards without it again
ds --config "$DSTEST_DIR/hook.sh" build > /dev/null
out=$(inside <<< true)
contains "open network: the hook connects"        "$out" "hook=open"
out=$(inside --net locked <<< true)
contains "--net locked: the hook is blocked"      "$out" "hook=blocked"
ds build > /dev/null

echo; summary
