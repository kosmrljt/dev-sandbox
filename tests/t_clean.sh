#!/bin/bash
# clean / clean --purge: removes the right things and does not hide failures
source "$(dirname "$0")/lib.sh"
setup
BASE="$T/home/.dev-sandbox"

mkdir -p "$BASE/claude" "$BASE/agy"
touch "$BASE/claude/Dockerfile" "$BASE/agy/Dockerfile"
ds clean >/dev/null
check        "clean removes the profile directory"   test ! -e "$BASE/claude"
check        "clean keeps other profiles"            test -f "$BASE/agy/Dockerfile"
contains     "clean removes the image"               "$(cat "$FAKE_LOG")" "image rm claude-sandbox-image"
not_contains "clean keeps volumes"                   "$(cat "$FAKE_LOG")" "volume rm"

: > "$FAKE_LOG"
out=$(ds -p agy clean --purge)
contains     "--purge reports success"               "$out" "cleaned."
contains     "--purge removes the profile's volumes" "$(cat "$FAKE_LOG")" "volume rm agy-sandbox-gemini"
not_contains "--purge keeps other profiles"          "$(cat "$FAKE_LOG")" "rm claude"

# nothing is removed while the profile is in use or podman does not answer
FAKE_LIVE=claude-x refused "running session: refused" "in use" clean --purge
FAKE_PS_RC=125 refused "podman error: refused" "nothing was removed" clean --purge

# failures are not reported as success
out=$(FAKE_VOLUME_RM_RC=2 ds clean --purge); rc=$?
contains     "failed volume rm is reported"          "$out" "NOT fully cleaned"
check        "failed volume rm: exit status"         test "$rc" -ne 0
FAKE_VOLUME_RC=125 ds clean --purge >/dev/null; rc=$?
check        "podman error on volumes: exit status"  test "$rc" -ne 0
FAKE_IMAGE_MISSING=1 FAKE_VOLUME_RC=1 ds clean --purge >/dev/null; rc=$?
check        "nothing to remove is fine"             test "$rc" -eq 0

# a config that stages ctx/ only when it is missing (like configs/decompile.sh)
mkdir "$BASE/tool_src"; echo v1 > "$BASE/tool_src/setup.sh"
cat > "$BASE/tool.sh" << 'EOF'
_src="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/tool_src"
_ctx="${SANDBOX_BASE}/tool/ctx"
[[ -d "$_ctx" ]] || { mkdir -p "$_ctx"; cp -a "$_src/." "$_ctx/"; }
PROFILE_tool_DESCRIPTION="test"
ALL_PROFILES=(tool)
EOF
ds --config tool build >/dev/null
check        "ctx/ is copied into the image"         grep -q '^COPY ctx /opt/ctx' "$BASE/tool/Dockerfile"
echo v2 > "$BASE/tool_src/setup.sh"
ds --config tool clean >/dev/null
check        "clean removes the staged ctx/"         test ! -e "$BASE/tool"
check        "clean keeps the source of ctx/"        test -f "$BASE/tool_src/setup.sh"
ds --config tool build >/dev/null
check        "next build uses the new version"       grep -q v2 "$BASE/tool/ctx/setup.sh"

teardown
summary
