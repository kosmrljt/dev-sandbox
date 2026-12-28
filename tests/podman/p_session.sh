#!/bin/bash
# running session: SSH, sudo password, ls, exec, second start
source "$(dirname "$0")/lib.sh"
PORT=$(free_port)
KEY="$DSTEST_DIR/key"
[ -e "$KEY" ] || ssh-keygen -q -t ed25519 -N "" -f "$KEY"

# remote USER COMMAND... — over SSH with the test key; your ~/.ssh is not used
remote() {
    ssh -F /dev/null -i "$KEY" -p "$PORT" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=10 \
        -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR "$1@127.0.0.1" "${@:2}"
}

step "Start a sandbox with SSH and leave it running"
session_start --ssh-port "$PORT" --ssh-key "$KEY.pub" || { summary; exit 1; }
name=$(pm ps --filter label=dev-sandbox-profile=dstest --format '{{.Names}}')
check    "it is running"                          test -n "$name"
contains "dev-sandbox ls shows it"                "$(ds ls)" "$name"

step "SSH: dev with a key, never root, only from this computer"
check    "dev can log in"                         test "$(remote dev id -un)" = dev
check    "root cannot"                            test "$(remote root id -un 2>/dev/null)" != root
contains "port is on 127.0.0.1 only"              "$(pm port "$name" 22/tcp)" "127.0.0.1:$PORT"

step "sudo: only with the password dev-sandbox printed at the start"
password=$(sed -n 's/^ *sudo: *\([A-Za-z0-9]*\).*/\1/p' "$SESSION_LOG" | head -n 1)
contains     "right password: root"               "$(remote dev sudo -S id -un <<< "$password" 2>&1)" "root"
not_contains "wrong password: refused"            "$(remote dev sudo -S id -un <<< "wrong" 2>&1)" "root"

step "exec: a second shell in the same sandbox"
if [ "$DSTEST_KRUN" = true ]; then
    echo "  - skipped: with krun, exec uses SSH and asks for the password"
else
    out=$(ds exec sh -c 'echo "user=$(id -un) dir=$(pwd)"')
    contains "runs as dev"                        "$out" "user=dev"
    contains "in the project directory"           "$out" "dir=/app/"
    ln -sfn "$PROJ" "$DSTEST_DIR/link"
    contains "also through a symlink to the project" "$(PROJ="$DSTEST_DIR/link" ds exec echo via-link)" "via-link"
fi

step "Second start in the same project is refused"
out=$(ds -- true); rc=$?
check    "stops with an error"                    test "$rc" -ne 0
contains "says why"                               "$out" "Session already active"

step "--force does not stop a session of another project with the same name"
mkdir -p "$DSTEST_DIR/copy/.dev-sandbox"
echo "${name#dstest-}" > "$DSTEST_DIR/copy/.dev-sandbox/name"
out=$(PROJ="$DSTEST_DIR/copy" ds --force -- true); rc=$?
check    "stops with an error"                    test "$rc" -ne 0
contains "names the other project"                "$out" "belongs to another project: $PROJ"
contains "that session is still running"          "$(pm ps --format '{{.Names}}')" "$name"

step "End of the session"
session_stop
check    "no container is left"                   test -z "$(pm ps -aq --filter label=dev-sandbox-profile=dstest)"

step "SSH and the firewall at the same time"
WEB=$(free_port)
python3 -m http.server "$WEB" --directory "$DSTEST_DIR/proj" >/dev/null 2>&1 & SERVER=$!
trap 'kill $SERVER 2>/dev/null' EXIT
if session_start --ssh-port "$PORT" --ssh-key "$KEY.pub" --net locked; then
    check    "dev can log in"                     test "$(remote dev id -un)" = dev
    check    "the server on the host answers"     curl -s --noproxy '*' -o /dev/null -m 5 "http://127.0.0.1:$WEB/"
    contains "… but not to the sandbox"           "$(remote dev "curl -s --noproxy '*' -m 5 http://host.containers.internal:$WEB/ >/dev/null; echo rc=\$?")" "rc=7"
    session_stop
fi

echo; summary
