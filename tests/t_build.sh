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
contains "clean-up in the same step"      "$file" "RUN trap 'rm -rf /tmp/*"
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

# CTX: copied fresh at every build, not at a start
mkdir "$T/src"; echo v1 > "$T/src/setup.sh"
echo "PROFILE_tool_CTX='$T/src'" >> "$T/home/.dev-sandbox/tool.sh"
COPY="$T/home/.dev-sandbox/tool/ctx"
ds --config tool -- true >/dev/null
check    "CTX: a start does not copy it"  test ! -e "$COPY"
ds --config tool build >/dev/null
check    "CTX: build copies it"           grep -q v1 "$COPY/setup.sh"
check    "… and adds it to the image"     grep -q '^COPY ctx /opt/ctx' "$T/home/.dev-sandbox/tool/Dockerfile"
rm "$T/src/setup.sh"; echo v2 > "$T/src/new.sh"
ds --config tool build >/dev/null
check    "CTX: next build has the new files" grep -q v2 "$COPY/new.sh"
check    "… and not the removed ones"     test ! -e "$COPY/setup.sh"

# CTX with setup/: goes in before TOOLS, the other files after them
mkdir "$T/src/setup"; echo x > "$T/src/setup/install.sh"
ds --config tool build >/dev/null
order=$(grep -oE '^(COPY ctx[^ ]*|USER dev)' "$T/home/.dev-sandbox/tool/Dockerfile" | tr '\n' ',')
check    "CTX: setup/ first, the rest last" test "$order" = "COPY ctx-setup,USER dev,COPY ctx,"
check    "… and only once"                test ! -e "$COPY/setup"
rm -r "$T/src"
refused  "CTX: missing directory is an error" "is not a directory" --config tool build
mkdir "$T/src"

# image version: written at build, compared at start
now=$(sed -n 's/^IMAGE_VERSION=\([0-9]*\).*/\1/p' "$SCRIPT")
echo 'PROFILE_tool_IMAGE_VERSION=3' >> "$T/home/.dev-sandbox/tool.sh"
: > "$FAKE_LOG"
ds --config tool build >/dev/null
contains "build writes the image version"      "$(cat "$FAKE_LOG")" "--label dev-sandbox.image-version=$now-3 "
contains "build writes the dev-sandbox version" "$(cat "$FAKE_LOG")" "--label dev-sandbox.version=$(ds version | sed 's/.*v//')"
contains "image without a version: warning"    "$(ds --config tool -- true)" "outdated (version none, now $now-3)"
contains "older profile version: warning"      "$(FAKE_IMAGE_VERSION=$now-2 ds --config tool -- true)" "outdated (version $now-2, now $now-3)"
not_contains "current version: no warning"     "$(FAKE_IMAGE_VERSION=$now-3 ds --config tool -- true)" "outdated"
not_contains "profile without its own version" "$(FAKE_IMAGE_VERSION=$now ds -- true)" "outdated"
contains "status shows both versions"          "$(FAKE_IMAGE_VERSION=$now FAKE_BUILT_BY=1.2.0 ds status)" "version $now (now $now), built by dev-sandbox 1.2.0"

# base image version: checked at start and at build
contains "outdated base image: warning"        "$(FAKE_IMAGE_VERSION=$now FAKE_BASE_VERSION=0 ds -- true)" "outdated base image"
not_contains "no base version counts as 1"     "$(FAKE_IMAGE_VERSION=$now ds -- true)" "outdated"
contains "build renews an outdated base image" "$(FAKE_BASE_VERSION=0 ds build)" "[1/2] dev-sandbox-base built"
contains "… and writes its version"            "$(cat "$FAKE_LOG")" "--label dev-sandbox.base-version="
: > "$FAKE_LOG"
ds build >/dev/null
contains "build prepares the first start"      "$(cat "$FAKE_LOG")" "create --userns keep-id claude-sandbox-image true"

# configs/decompile.sh: one step per part of RE_PARTS
rm -r "$T/src"; cp -R "$REPO_DIR/configs/decompile.sh" "$REPO_DIR/configs/decompile_src" "$T/home/.dev-sandbox/"
sed -i 's/^RE_PARTS=.*/RE_PARTS="dotnet cv"/' "$T/home/.dev-sandbox/decompile.sh"
: > "$FAKE_LOG"
ds --config decompile build >/dev/null
parts=$(grep -oE 'setup-root.sh [a-z]+' "$T/home/.dev-sandbox/decompile/Dockerfile" | cut -d' ' -f2 | tr '\n' ' ')
check    "decompile: the selected parts"  test "$parts" = "ghidra dotnet cv "
check    "… every one cleans /tmp"        test "$(grep -cE '^RUN trap .rm -rf /tmp/.* EXIT; .*setup-root.sh [a-z]+$' "$T/home/.dev-sandbox/decompile/Dockerfile")" -eq 3
contains "… are in the image version"    "$(cat "$FAKE_LOG")" "-dotnet+cv "
sed -i 's/^RE_PARTS=.*/RE_PARTS="dotnet foo"/' "$T/home/.dev-sandbox/decompile.sh"
refused  "decompile: unknown part"        "unknown part 'foo'" --config decompile build

teardown
summary
