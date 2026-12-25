# shellcheck shell=bash
# tests/lib.sh — helpers shared by the tests (sourced, not run)
#
# Level 1 tests: no root, no real podman. dev-sandbox.sh runs against a fake
# podman (tests/fake/podman) in a throwaway HOME, so nothing on your machine
# changes and no container is started.

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname "$TESTS_DIR")"
SCRIPT="$REPO_DIR/dev-sandbox.sh"

PASS=0
FAIL=0

# ── assertions ───────────────────────────────────────────────────────────
pass() { PASS=$((PASS + 1)); printf '  \033[32m✓\033[0m %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  \033[31m✗\033[0m %s\n' "$1"; [ -n "${2:-}" ] && printf '      %s\n' "$2"; }

# check "description" command...   → pass if the command succeeds
check() {
    local desc="$1"; shift
    if "$@" >/dev/null 2>&1; then pass "$desc"; else fail "$desc"; fi
}
# contains "description" "haystack" "needle"
contains() {
    if [[ "$2" == *"$3"* ]]; then pass "$1"; else fail "$1" "expected to find: $3"; fi
}
# not_contains "description" "haystack" "needle"
not_contains() {
    if [[ "$2" != *"$3"* ]]; then pass "$1"; else fail "$1" "did not expect: $3"; fi
}

# ── sandbox for one test: temp HOME, project dir, fake podman ──────────────
# Sets: T (temp root), FAKE_LOG (one line per podman call), PROJ (project dir)
setup() {
    T=$(mktemp -d)
    mkdir -p "$T/home/.dev-sandbox" "$T/proj" "$T/bin"
    PROJ="$T/proj"
    FAKE_LOG="$T/podman.log"
    : > "$FAKE_LOG"
    # fake podman + the tools check_prereqs looks for (used only if a build is needed)
    ln -s "$TESTS_DIR/fake/podman" "$T/bin/podman"
    # FAKE_CRUN: version, FAKE_CRUN_FEATURES: feature list
    cat > "$T/bin/crun" << 'EOF'
#!/bin/sh
echo "crun version ${FAKE_CRUN:-1.27.1}"
echo "${FAKE_CRUN_FEATURES:-+SECCOMP +LIBKRUN}"
EOF
    printf '#!/bin/sh\necho "libkrun.so.1 (libc6,x86-64) => /usr/lib64/libkrun.so.1"\n' > "$T/bin/ldconfig"
    printf '#!/bin/sh\nexit 0\n' > "$T/bin/passt"
    chmod +x "$T/bin/"*
}
teardown() { rm -rf "$T"; }

# ds [args...] — run dev-sandbox.sh in the test sandbox; prints output without
# colors; returns the script's exit status
ds() {
    (cd "$PROJ" && env HOME="$T/home" PATH="$T/bin:$PATH" FAKE_LOG="$FAKE_LOG" \
        bash "$SCRIPT" "$@" 2>&1 | sed 's/\x1b\[[0-9;]*m//g'; exit "${PIPESTATUS[0]}")
}

# podman_run_args — the arguments of the last "podman run" call (from FAKE_LOG)
podman_run_args() { grep '^run ' "$FAKE_LOG" | tail -1; }

# started "description" [args...] — dev-sandbox starts a container
started() {
    local desc="$1" out rc=0; shift
    : > "$FAKE_LOG"
    out=$(ds "$@") || rc=$?
    if [ "$rc" -eq 0 ] && [ -n "$(podman_run_args)" ]; then pass "$desc"
    else fail "$desc" "exit $rc: $(tail -1 <<< "$out")"; fi
}
# refused "description" "message" [args...] — dev-sandbox stops with an error that
# contains the message; nothing is started, built or removed
refused() {
    local desc="$1" msg="$2" out rc=0; shift 2
    : > "$FAKE_LOG"
    out=$(ds "$@") || rc=$?
    if [ "$rc" -eq 0 ]; then fail "$desc" "exit 0, expected an error"
    elif grep -qE '^(run|build|rm|rmi|image rm|volume rm) ' "$FAKE_LOG"; then
        fail "$desc" "podman was called: $(tail -1 "$FAKE_LOG")"
    else contains "$desc" "$out" "$msg"; fi
}

# script_lib FILE — copy of dev-sandbox.sh without its main part, so its
# functions (e.g. generate_entrypoint) can be sourced in a test
script_lib() {
    local main
    main=$(grep -n '^#  MAIN — Argument parsing' "$SCRIPT" | cut -d: -f1)
    head -n $((main - 2)) "$SCRIPT" > "$1"
}

# summary — print totals; exit status 1 if anything failed
summary() {
    echo "  ── ${PASS} passed, ${FAIL} failed"
    [ "$FAIL" -eq 0 ]
}
