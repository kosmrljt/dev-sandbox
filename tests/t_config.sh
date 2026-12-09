#!/bin/bash
# --config lookup: a bare name only from ~/.dev-sandbox, never from the
# project directory (a planted file there would run on the host)
source "$(dirname "$0")/lib.sh"
setup

echo 'echo "MARK: trusted config"' > "$T/home/.dev-sandbox/tools.conf"
echo 'echo "MARK: PLANTED in project"' > "$PROJ/tools.sh"
echo 'echo "MARK: explicit local"' > "$PROJ/local.sh"

out=$(ds --config tools -- true)
contains     "bare name loads ~/.dev-sandbox/tools.conf"  "$out" "MARK: trusted config"
not_contains "bare name ignores ./tools.sh in project"     "$out" "MARK: PLANTED"

out=$(ds --config ./local -- true)
contains     "./local loads the file from the project"     "$out" "MARK: explicit local"

out=$(ds --config local -- true)
contains     "bare name that exists only in project → not found" "$out" "Config file not found"

teardown
summary
