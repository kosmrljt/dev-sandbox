#!/bin/bash
# Command line → what dev-sandbox passes to "podman run" (seen by the fake podman)
source "$(dirname "$0")/lib.sh"
setup

# "-- cmd": the command's exit status comes back
FAKE_RUN_RC=3 ds -- false >/dev/null; rc=$?
if [ "$rc" -eq 3 ]; then pass "-- cmd returns the exit status of cmd (3)"; else fail "-- cmd exit status" "got $rc, expected 3"; fi

# secrets go by name only: the value is not on the podman command line
: > "$FAKE_LOG"
SECRET_KEY=sk-test-123 ds --env SECRET_KEY -- true >/dev/null
args=$(podman_run_args)
contains     "--env KEY passes the name"         "$args" "-e SECRET_KEY"
not_contains "--env KEY keeps the value off argv" "$args" "sk-test-123"

# --allow-dns must not swallow the next word ("exec" is a command)
: > "$FAKE_LOG"
ds --allow 1.2.3.4:443 --allow-dns -- true >/dev/null
contains "--allow-dns without value = auto" "$(podman_run_args)" "SANDBOX_ALLOW_DNS=auto"
out=$(ds --allow 1.2.3.4:443 --allow-dns exec)
not_contains "--allow-dns exec: 'exec' is not taken as DNS server" "$(podman_run_args)" "SANDBOX_ALLOW_DNS=exec"

# warnings
out=$(ds --allow :8000 -- true)
contains "port-only --allow warns" "$out" "port only"
out=$(ds --proxy 1080 -- true)
not_contains "--proxy alone: no Privoxy warning" "$out" "Privoxy is on"
out=$(ds --proxy 1080 --allow api.example.com:443 -- true)
contains "--proxy + own --allow: Privoxy warning" "$out" "Privoxy is on"

teardown
summary
