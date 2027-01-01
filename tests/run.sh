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

log=$(mktemp) || exit 1
trap 'rm -f "$log"' EXIT
failed=()
for t in "${tests[@]}"; do
    [ -f "$t" ] || { echo "No such test: ${t}" >&2; exit 1; }   # "-v" would start a shell
    echo "▶ ${t}"
    echo "${t}" >> "$log"
    bash "$t" 2>&1 | tee -a "$log"
    [ "${PIPESTATUS[0]}" -eq 0 ] || failed+=("$t")
done

# The last file can be fine when an earlier one was not: say it all once more
red='' green='' off=''
[ ! -t 1 ] || { red=$'\e[1;31m' green=$'\e[1;32m' off=$'\e[0m'; }
echo
if [ ${#failed[@]} -eq 0 ]; then
    echo "${green}All ${#tests[@]} test files passed.${off}"
else
    echo "${red}FAILED: $(grep -c '^  [^ ]*✗' "$log") tests in ${#failed[@]} of ${#tests[@]} files${off}"
    awk '/^t_/ { file = $0 } /^  [^ ]*✗/ { if (file != shown) print file; shown = file; print }' "$log"
    exit 1
fi
