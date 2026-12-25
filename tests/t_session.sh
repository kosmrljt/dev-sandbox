#!/bin/bash
# Active sessions, exec, end of a session, options that have no effect
source "$(dirname "$0")/lib.sh"
setup

# a session with the same name
FAKE_STATE=running refused "active session: refused"      "already active" -- true
FAKE_STATE=paused  refused "paused session: refused"      "already active" -- true
FAKE_STATE=running FAKE_DIR="$T/other" refused "--force: session of another project is kept" \
    "belongs to another project: $T/other" --force -- true
for state in running paused; do
    FAKE_STATE=$state started "--force: $state session is replaced" --force -- true
    contains "… the old container is removed" "$(cat "$FAKE_LOG")" "rm -f claude-proj"
done
FAKE_STATE=exited started "stopped container does not block" -- true

# exec into a krun session goes over SSH
printf '#!/bin/sh\necho "ssh $*"\n' > "$T/bin/ssh"; chmod +x "$T/bin/ssh"
export FAKE_LIVE=claude-x FAKE_HANDLER=krun
out=$(ds exec); rc=$?
check    "exec, krun without SSH: error"          test "$rc" -ne 0
contains "… says what to do"                      "$out" "--ssh-port 2222"
out=$(FAKE_PORT=2222 ds exec)
contains "exec, krun with SSH: no agent or X11 forwarding" "$out" "ssh -a -x "
unset FAKE_LIVE FAKE_HANDLER

# end of a session
out=$(FAKE_RUN_RC=125 ds -- true); rc=$?
contains     "podman error: says it did not start" "$out" "could not be started"
not_contains "… and not that changes are saved"    "$out" "Shell closed"
check        "… exit status is kept"               test "$rc" -eq 125
contains     "command failed: normal end"          "$(FAKE_RUN_RC=1 ds -- false)" "Shell closed"

# options without effect
contains "--ssh-key without a port warns"         "$(ds --ssh-key x.pub -- true)" "--ssh-key has no effect"
contains "--privoxy-socks without Privoxy warns"  "$(ds --privoxy-socks h:9050 -- true)" "--privoxy-socks has no effect"
not_contains "--proxy: no such warning"           "$(ds --proxy 1080 -- true)" "has no effect"
echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl x" > "$PROJ/id.pub"
ds --ssh-port 45871 --ssh-key id.pub -- true >/dev/null
contains "relative --ssh-key becomes a full path" "$(podman_run_args)" "-v $PROJ/id.pub:/tmp/.ssh-pub-key:ro"

teardown
summary
