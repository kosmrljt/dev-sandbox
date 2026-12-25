# shellcheck shell=bash
# tests/podman/lib.sh — helpers for the level 2 tests (sourced, not run)
#
#   step "title"                 heading of one step
#   ds ARGS...                   run dev-sandbox.sh ARGS with the test profile
#   inside [OPTIONS] <<'EOF'     start a sandbox and run the script below in it
#   session_start [OPTIONS]      start a sandbox that keeps running …
#   session_stop                 … until this
#   check / contains / not_contains   assertions, from ../lib.sh
#
# Directories of one test run (temporary, $DSTEST_DIR):
#   proj/           the "project" that is mounted into the sandbox
#   build/base/     Dockerfile of the base image      (normally ~/.dev-sandbox/base)
#   build/dstest/   Dockerfile + entrypoint.sh        (normally ~/.dev-sandbox/<profile>)

L2_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$L2_DIR/../lib.sh"
: "${DSTEST_DIR:?start the tests with: bash tests/podman/run.sh}"
PROJ="$DSTEST_DIR/proj"
VERBOSE="${DSTEST_VERBOSE:-false}"

# ── output ───────────────────────────────────────────────────────────────
# fd 3 = the terminal, also inside out=$(…)
{ true >&3; } 2>/dev/null || exec 3>&1
STEP=0
step() { STEP=$((STEP + 1)); printf '\n  \033[1m%d. %s\033[0m\n' "$STEP" "$1" >&3; }

# show "title" — with --verbose: print stdin in a box, otherwise drop it
show() {
    if [ "$VERBOSE" = true ]; then
        printf '     \033[36m┌ %s\033[0m\n' "$1" >&3
        cat -s | sed 's/^/     │ /' >&3
        printf '     └\n' >&3
    else
        cat > /dev/null
    fi
}

# ── podman ───────────────────────────────────────────────────────────────
# pm — podman with the same storage as dev-sandbox.sh
pm() {
    if [ -n "${DEV_SANDBOX_STORAGE:-}" ]; then
        podman --root "$DEV_SANDBOX_STORAGE" --storage-driver overlay "$@"
    else
        podman "$@"
    fi
}

# show_podman_calls FILE — the podman commands dev-sandbox.sh ran that change
# something, one option per line (recorded by the wrapper from run.sh)
show_podman_calls() {
    local calls
    calls=$(grep -E '^podman (--root [^ ]+ --storage-driver overlay )?(build|run|exec|rm|image rm|volume rm) ' "$1") || return 0
    sed -E 's/ (-[a-z]|--[a-z][a-z-]*) /\n    \1 /g; s/ (dstest-sandbox-image .*)$/\n    \1/' <<< "$calls" \
        | show "podman commands started by dev-sandbox"
}

# ── dev-sandbox ──────────────────────────────────────────────────────────
# ds ARGS... — run dev-sandbox.sh in the project directory; prints its output
# (without colors) and returns its exit status. dev-sandbox uses "podman run -it",
# which needs a terminal: script(1) provides one.
ds() {
    local cmd out rc=0
    cmd=$(printf '%q ' bash "$SCRIPT" --config "$L2_DIR/test-profile.sh" "$@")
    out=$(mktemp -p "$DSTEST_DIR")
    [ "$VERBOSE" != true ] || printf '     \033[33m$ dev-sandbox %s\033[0m\n' "$*" >&3
    (
        cd "$PROJ" || exit 1
        export DSTEST_PODMAN_LOG="$out.podman"
        script -qec "$cmd" /dev/null < /dev/null | sed -u 's/\x1b\[[0-9;?]*[a-zA-Z]//g; s/\r//g; s/\x00//g; s/\^@//g' | tee "$out"
        exit "${PIPESTATUS[0]}"
    ) || rc=$?
    if [ "$VERBOSE" = true ]; then
        show_podman_calls "$out.podman"
        show "output (exit status $rc)" < "$out"
    fi
    rm -f "$out" "$out.podman"
    return "$rc"
}

# inside [OPTIONS...] <<'EOF' … EOF — start a new sandbox with these options and
# run the script from stdin in it, as user dev, in the project directory
inside() {
    cat > "$PROJ/inside.sh"
    show "script that runs inside the sandbox" < "$PROJ/inside.sh"
    ds "$@" -- bash inside.sh
}

# session_start [OPTIONS...] — a sandbox in the background; its output (with the
# sudo password) is in $SESSION_LOG. It ends when the file "stop" appears.
session_start() {
    SESSION_LOG="$DSTEST_DIR/session.log"
    rm -f "$PROJ/ready" "$PROJ/stop"
    inside "$@" > "$SESSION_LOG" 2>&1 << 'EOF' &
touch ready
while [ ! -e stop ]; do sleep 0.2; done
EOF
    SESSION_PID=$!
    local i
    for ((i = 0; i < 300; i++)); do
        [ -e "$PROJ/ready" ] && return 0
        kill -0 "$SESSION_PID" 2>/dev/null || break
        sleep 0.2
    done
    fail "sandbox session did not start" "$(tail -5 "$SESSION_LOG")"
    return 1
}
session_stop() {
    touch "$PROJ/stop"
    wait "$SESSION_PID" 2>/dev/null
    rm -f "$PROJ/ready" "$PROJ/stop"
}

# free_port — an unused TCP port on the host
free_port() { python3 -c 'import socket; s = socket.socket(); s.bind(("", 0)); print(s.getsockname()[1])'; }
