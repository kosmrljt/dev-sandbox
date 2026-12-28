#!/bin/bash
# Run all level 1 tests: no root, no real podman, nothing on the machine changes.
#   bash tests/run.sh            all tests
#   bash tests/run.sh t_cli.sh   one test
cd "$(dirname "$0")" || exit 1

if [ "$(id -u)" -eq 0 ]; then
    echo "Run as a normal user (dev-sandbox.sh refuses to run as root)." >&2
    exit 1
fi

tests=("$@")
[ ${#tests[@]} -gt 0 ] || tests=(t_*.sh)

failed=()
for t in "${tests[@]}"; do
    [ -f "$t" ] || { echo "No such test: ${t}" >&2; exit 1; }   # "-v" would start a shell
    echo "▶ ${t}"
    bash "$t" || failed+=("$t")
done

echo
if [ ${#failed[@]} -eq 0 ]; then
    echo "All ${#tests[@]} test files passed."
else
    echo "Failed: ${failed[*]}"
    exit 1
fi
