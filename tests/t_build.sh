#!/bin/bash
# build: progress messages, Dockerfile lines, failures
source "$(dirname "$0")/lib.sh"
setup

# a profile with a named tool, one without a name and one that is commented out
cat > "$T/home/.dev-sandbox/tool.sh" << 'EOF'
PROFILE_tool_TOOLS=(
    '# My tool 2.0
     echo one   # comment
     && echo two'
    'echo unnamed'
    '# echo disabled'
)
ALL_PROFILES=(tool)
EOF

out=$(FAKE_IMAGE_MISSING=1 ds --config tool build)
contains "step 1: base image"             "$out" "[1/2] dev-sandbox-base built: 1.6 GB"
contains "step 2: profile image"          "$out" "[2/2] tool-sandbox-image built: 1.6 GB"
base=$(cat "$T/home/.dev-sandbox/base/Dockerfile")
contains "tools of the base image have names" "$base" "Installing external tool DuckDB ..."
file=$(cat "$T/home/.dev-sandbox/tool/Dockerfile")
contains "named tool, comments removed"   "$file" 'Installing tool My tool 2.0 ..." && echo one && echo two'
contains "tool without a name"            "$file" 'Installing tool ..." && echo unnamed'
not_contains "commented-out tool skipped" "$file" "disabled"

: > "$FAKE_LOG"
out=$(ds --config tool build)
contains "existing base image is not rebuilt" "$out" "[1/2] dev-sandbox-base exists"
check    "… only the profile image is"    test "$(grep -c '^build ' "$FAKE_LOG")" -eq 1
ds --config tool build -f >/dev/null
contains "-f builds without cache"        "$(grep '^build ' "$FAKE_LOG" | tail -1)" "--no-cache"

out=$(FAKE_IMAGE_MISSING=1 FAKE_BUILD_RC=1 ds --config tool -- true); rc=$?
check    "failed build: exit status"      test "$rc" -ne 0
contains "failed build: says which image" "$out" "[1/2] dev-sandbox-base failed"
check    "failed build: nothing started"  test -z "$(podman_run_args)"

teardown
summary
