#!/bin/bash
# Level 2 tests: real podman, a small real image. Run locally as a normal user.
usage() {
    cat << 'EOF'
bash tests/podman/run.sh [OPTIONS] [p_*.sh ...]     (no file = all tests)

  -v, --verbose   show the generated Dockerfiles, the build, every podman
                  command, the scripts that run in the sandbox and their output
  --krun          run the tests in a krun microVM instead of a container
  --rebuild       build the test images from scratch
  --keep          keep the temporary directory with the generated files
  --clean         only remove the test images

What happens:
  1. dev-sandbox.sh build, with test-profile.sh   → images dstest-base and
                                                    dstest-sandbox-image
  2. each p_*.sh starts sandboxes from that image and checks the result
  3. containers, volumes and the temporary directory are removed; the images
     stay, so the next run starts quickly

Everything is named dstest*: your own images, volumes and profiles are not touched.
EOF
}
cd "$(dirname "$0")" || exit 1

# ── options ──────────────────────────────────────────────────────────────
export DSTEST_KRUN=false DSTEST_VERBOSE=false
tests=() rebuild=() clean_only=false keep=false
for arg in "$@"; do
    case "$arg" in
        -v|--verbose) DSTEST_VERBOSE=true ;;
        --krun)       DSTEST_KRUN=true ;;
        --rebuild)    rebuild=(-f) ;;
        --keep)       keep=true ;;
        --clean)      clean_only=true ;;
        -h|--help)    usage; exit 0 ;;
        p_*.sh)       tests+=("$arg") ;;
        *) echo "Unknown argument: $arg (see --help)" >&2; exit 1 ;;
    esac
done
# p_clean.sh last: it removes the profile image
[ ${#tests[@]} -gt 0 ] || tests=(p_start.sh p_firewall.sh p_session.sh p_from.sh p_clean.sh)

# ── requirements ─────────────────────────────────────────────────────────
[ "$(id -u)" -ne 0 ] || { echo "Run as a normal user." >&2; exit 1; }
for tool in podman script python3 ssh ssh-keygen openssl; do
    command -v "$tool" >/dev/null || { echo "Missing: $tool" >&2; exit 1; }
done
if [ "$DSTEST_KRUN" = true ] && [ ! -w /dev/kvm ]; then
    echo "--krun needs access to /dev/kvm" >&2; exit 1
fi

# ── temporary directory, removed at the end ──────────────────────────────
DSTEST_DIR=$(mktemp -d); export DSTEST_DIR
mkdir "$DSTEST_DIR/proj" "$DSTEST_DIR/bin"
source ./lib.sh

cleanup() {
    local id
    for id in $(pm ps -aq --filter label=dev-sandbox-profile=dstest); do pm rm -f "$id"; done
    for id in $(pm volume ls -q | grep '^dstest-sandbox-'); do pm volume rm "$id"; done
    [ "$keep" = true ] || rm -rf "$DSTEST_DIR"
}
trap 'cleanup >/dev/null 2>&1' EXIT
trap 'exit 130' INT TERM

if [ "$clean_only" = true ]; then
    pm rmi dstest-sandbox-image dstest-base 2>/dev/null
    exit 0
fi

# --verbose: a wrapper in front of the real podman writes down every call
if [ "$VERBOSE" = true ]; then
    cat > "$DSTEST_DIR/bin/podman" << EOF
#!/bin/bash
echo "podman \$*" >> "\${DSTEST_PODMAN_LOG:-/dev/null}"
exec "$(command -v podman)" "\$@"
EOF
    chmod +x "$DSTEST_DIR/bin/podman"
    export PATH="$DSTEST_DIR/bin:$PATH"
fi

# ── 1. build ─────────────────────────────────────────────────────────────
echo "▶ building the test images (the first time takes a few minutes)"
base_cached=false
if [ ${#rebuild[@]} -eq 0 ] && pm image exists dstest-base; then base_cached=true; fi

if [ "$VERBOSE" = true ]; then
    # live output; the box at the end of ds() would only repeat it
    VERBOSE=false ds build "${rebuild[@]}" | tee "$DSTEST_DIR/build.log" | sed 's/^/     │ /'
    build_rc=${PIPESTATUS[0]}
else
    ds build "${rebuild[@]}" > "$DSTEST_DIR/build.log" 2>&1
    build_rc=$?
fi
if [ "$build_rc" -ne 0 ]; then
    [ "$VERBOSE" = true ] || tail -30 "$DSTEST_DIR/build.log"
    echo "Build failed."
    exit 1
fi

# a copy for --keep: p_clean.sh removes the originals
[ "$keep" = false ] || cp -R "$DSTEST_DIR/build" "$DSTEST_DIR/generated"

if [ "$VERBOSE" = true ]; then
    B="$DSTEST_DIR/build"
    printf '\n  \033[1mWhat was generated and built\033[0m\n'
    if [ "$base_cached" = true ]; then
        echo "     Image dstest-base already existed, so its Dockerfile was not generated again."
        echo "     To see the whole build: run.sh --verbose --rebuild"
    else
        show "base/Dockerfile → image dstest-base (yours: ~/.dev-sandbox/base/Dockerfile)" < "$B/base/Dockerfile"
    fi
    show "dstest/Dockerfile → image dstest-sandbox-image (yours: ~/.dev-sandbox/<profile>/Dockerfile)" < "$B/dstest/Dockerfile"
    echo "     dstest/entrypoint.sh: $(wc -l < "$B/dstest/entrypoint.sh") lines, runs at every start of the sandbox:"
    grep -oE '# ── [0-9]+\. .* ──' "$B/dstest/entrypoint.sh" | sed -E 's/# ── (.*) ──/       \1/'
    pm images --format '{{.Repository}}  {{.Size}}' | grep dstest | show "images"
fi

# ── 2. tests ─────────────────────────────────────────────────────────────
failed=()
for t in "${tests[@]}"; do
    printf '\n▶ %s — %s\n' "$t" "$(sed -n '2s/^# //p' "$t")"
    bash "$t" || failed+=("$t")
done

# ── 3. result ────────────────────────────────────────────────────────────
echo
[ "$keep" = false ] || echo "Generated files: $DSTEST_DIR/generated   (delete $DSTEST_DIR when done)"
if [ ${#failed[@]} -eq 0 ]; then
    echo "All ${#tests[@]} test files passed (krun: ${DSTEST_KRUN})."
else
    echo "Failed (krun: ${DSTEST_KRUN}): ${failed[*]}"
    exit 1
fi
