#!/bin/bash
# Checks before a start: project directory, sandbox name, crun version
source "$(dirname "$0")/lib.sh"
setup

# directories that would expose the home directory or credentials
mkdir -p "$T/home/.ssh" "$T/home/work/app"
ln -s "$T/home" "$T/homelink"
PROJ="$T/home"      refused "home directory refused"         "home directory"   -- true
PROJ="$T/homelink"  refused "link to home refused"           "home directory"   -- true
PROJ="$T"           refused "parent of home refused"         "home directory"   -- true
PROJ=/              refused "/ refused"                      "home directory"   -- true
PROJ="$T/home/.ssh" refused "hidden directory in home refused" "hidden directory" -- true
PROJ="$T/home/work/app" started "project below home works"   -- true

# a symlinked name file would show the content of any host file in the sandbox
echo "secret-token" > "$T/secret"
mkdir "$PROJ/.dev-sandbox"; ln -s "$T/secret" "$PROJ/.dev-sandbox/name"
refused "symlinked .dev-sandbox/name refused" "symbolic links" -- true
rm -r "$PROJ/.dev-sandbox"
mkdir "$T/elsewhere"; ln -s "$T/elsewhere" "$PROJ/.dev-sandbox"
refused "symlinked .dev-sandbox refused" "symbolic links" -- true
rm "$PROJ/.dev-sandbox"

# krun.use_passt needs crun 1.27.1: without it the firewall has no effect
for v in 1.9 1.26 1.27; do
    FAKE_CRUN=$v refused "crun $v + --net locked refused" "cannot be enforced" --net locked -- true
    FAKE_CRUN=$v refused "crun $v + --allow refused"      "cannot be enforced" --allow a.b:443 -- true
done
for v in 1.27.1 1.28 1.100 2.0 1.27.1.0.0.3-abcd; do
    FAKE_CRUN=$v started "crun $v + --net locked works" --net locked -- true
done
contains     "old crun + open network warns"       "$(FAKE_CRUN=1.26 ds -- true)" "no passt support"
not_contains "old crun + --tsi: no warning"        "$(FAKE_CRUN=1.26 ds --tsi --ssh-port 45871 -- true)" "no passt support"
out=$(ds --ssh-port 45871 --allow a.b:443 -- true); args=$(podman_run_args)
contains "krun: SSH and firewall together, passt"  "$args" "krun.use_passt=1"
contains "… passt may open port 22"                "$args" "--sysctl net.ipv4.ip_unprivileged_port_start=22"
contains "… SSH is on"                             "$args" "-p 127.0.0.1:45871:22"
contains "… firewall is on"                        "$out" "filtered (a.b:443)"
ds -- true >/dev/null
not_contains "krun without SSH: no sysctl"         "$(podman_run_args)" "--sysctl"
FAKE_CRUN=1.26 started "old crun + --no-krun --net locked works" --no-krun --net locked -- true
FAKE_CRUN_FEATURES=+SECCOMP refused "crun without libkrun refused" "not crun with libkrun" -- true
printf '#!/bin/sh\necho "runc version 1.3.0"\n' > "$T/bin/runc"; chmod +x "$T/bin/runc"
FAKE_RUNTIME=runc refused "podman with runc refused" "not crun with libkrun" -- true

# the profile for untrusted agents is not on the open network
ds -p research -- true >/dev/null
contains "research: firewall on by default" "$(podman_run_args)" "SANDBOX_FIREWALL=filtered"

# the script is replaced (same file, new content) while the sandbox runs
cp "$SCRIPT" "$T/copy.sh"
cat > "$T/home/.dev-sandbox/ow.sh" << EOF
_overwrite() { { head -c 300000 /dev/zero | tr '\\0' '\\n'; echo 'echo WRONG-CODE'; } > "$T/copy.sh"; }
PRE_RUN_HOOKS+=(_overwrite)
EOF
out=$(SCRIPT="$T/copy.sh"; ds --config ow </dev/null)
check        "replaced while running: the test did it" grep -q WRONG-CODE "$T/copy.sh"
not_contains "… and the new content is not executed"   "$out" "WRONG-CODE"

# --tsi: only krun has this choice, a standard container ignores it
out=$(ds --tsi)
contains "--tsi: krun with TSI"               "$out" "krun microVM (TSI, forced)"
refused_tsi=$(ds --tsi --allow a.b:443); check "--tsi + firewall refused (krun)" test $? -ne 0
contains "… and says why"                     "$refused_tsi" "incompatible"
out=$(ds --no-krun --tsi --allow a.b:443);    check "--no-krun: --tsi ignored" test $? -eq 0
contains "… the firewall stays"               "$out" "filtered (a.b:443)"

# --net internet: everything except the local network
export FAKE_IMAGE_VERSION=3
out=$(ds --net internet -- true); args=$(podman_run_args)
contains "--net internet: firewall on"             "$args" "SANDBOX_FIREWALL=internet"
contains "… with the right to set it up"           "$args" "--cap-add NET_ADMIN"
contains "… shown at start"                        "$out" "no local network"
ds --net internet --allow host.containers.internal:11434 -- true >/dev/null; args=$(podman_run_args)
contains "… --allow is an exception, not a filter" "$args" "SANDBOX_FIREWALL=internet -e SANDBOX_ALLOW=host.containers.internal:11434"
refused  "… not with --tsi"                        "incompatible" --net internet --tsi -- true
FAKE_IMAGE_VERSION=2 refused "… old image refused, not started open" "too old for --net internet" --net internet -- true
echo 'PROFILE_claude_NET_MODE=internet' > "$T/home/.dev-sandbox/lan.sh"
ds --config lan -- true >/dev/null
contains "… as a setting of a profile"             "$(podman_run_args)" "SANDBOX_FIREWALL=internet"
ds --config lan --allow a.b:443 -- true >/dev/null
contains "… --allow alone still means: only this"  "$(podman_run_args)" "SANDBOX_FIREWALL=filtered"
contains "… --proxy: warning"                      "$(ds --net internet --proxy 1080 -- true)" "also the local network"
unset FAKE_IMAGE_VERSION

teardown
summary
