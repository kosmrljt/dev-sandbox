#!/bin/bash
# FROM: a profile with the image of another one; .dir@name: shared volumes
source "$(dirname "$0")/lib.sh"
setup
CFG="$T/home/.dev-sandbox/work.sh"
cat > "$CFG" << 'EOF'
PROFILE_work_FROM=claude
PROFILE_work_DESCRIPTION="work account"
PROFILE_work_VOLUMES=(.claude .cache@claude)
ALL_PROFILES+=(work)
EOF
w() { ds --config work -p work "$@"; }

out=$(w -- true); args=$(podman_run_args)
contains     "run: image of the other profile" "$args" " claude-sandbox-image "
contains     "run: own volume"                 "$args" "work-sandbox-claude:/home/dev/.claude"
contains     "run: shared volume"              "$args" "claude-sandbox-cache:/home/dev/.cache"
contains     "run: own .local"                 "$args" "work-sandbox-local:/home/dev/.local"
contains     "run: own label"                  "$args" "dev-sandbox-profile=work"
contains     "the start says whose image it is" "$out" "claude-sandbox-image (from claude)"
contains     "profiles says it too"            "$(w profiles)" "1.6 GB (from claude)"
contains     "info: image"                     "$(w info)" "claude-sandbox-image (from claude)"
contains     "info: shared volume"             "$(w info)" ".cache → claude-sandbox-cache"

: > "$FAKE_LOG"
out=$(w build); log=$(cat "$FAKE_LOG")
contains     "build: builds that image"        "$log" "-t claude-sandbox-image"
not_contains "… and no other"                  "$log" "work-sandbox-image"
contains     "… and names the right profile"   "$out" "Run with: dev-sandbox --config work -p work"

: > "$FAKE_LOG"
w clean --purge >/dev/null; log=$(cat "$FAKE_LOG")
contains     "purge removes own volumes"       "$log" "volume rm work-sandbox-claude"
not_contains "purge keeps the shared volume"   "$log" "volume rm claude-sandbox-cache"
not_contains "purge keeps the image"           "$log" "image rm claude-sandbox-image"

# .local of another profile, with its own history and git config
sed 's/.cache@claude/.local@claude/' "$CFG" > "$T/home/.dev-sandbox/loc.sh"
: > "$FAKE_LOG"
ds --config loc -p work -- true >/dev/null; args=$(podman_run_args)
contains     "shared .local: volume"           "$args" "claude-sandbox-local:/home/dev/.local"
check        "… mounted once"                  test "$(grep -o ':/home/dev/.local ' <<< "$args" | wc -l)" -eq 1
contains     "… own names for history, git"    "$args" "SANDBOX_LOCAL_SUFFIX=-work"
ds --config loc -p work clean --purge >/dev/null
not_contains "… kept by purge"                 "$(cat "$FAKE_LOG")" "volume rm claude-sandbox-local"
ds -- true >/dev/null
not_contains "own .local: usual names"         "$(podman_run_args)" "SANDBOX_LOCAL_SUFFIX"

# settings: own, then those of FROM, then the default
cat > "$T/home/.dev-sandbox/set.sh" << 'EOF'
PROFILE_claude_RAM=5000
PROFILE_claude_CPUS=3
PROFILE_claude_ENV=(FROM_CLAUDE=1)
PROFILE_work_CPUS=2
PROFILE_work_PODMAN_ARGS=()
EOF
out=$(ds --config work --config set -p work info)
contains     "inherited setting"               "$out" "5000 MiB"
contains     "own setting wins"                "$out" "CPUS             2"
ds --config work --config set -p work -- true >/dev/null; args=$(podman_run_args)
contains     "inherited list"                  "$args" "FROM_CLAUDE=1"
not_contains "() clears a list"                "$args" "/var/log"

# mistakes are refused by every command, also when another profile is used
bad() {   # DESCRIPTION EXPECTED LINE
    printf '%s\nALL_PROFILES+=(x)\n' "$3" > "$T/home/.dev-sandbox/x.sh"
    refused "$1" "$2" --config work --config x -- true
}
bad "FROM: unknown profile"     "no profile 'cluade'"   'PROFILE_x_FROM=cluade'
bad "FROM: only one level"      "use FROM=claude"       'PROFILE_x_FROM=work'
bad "FROM: itself"              "no image of its own"   'PROFILE_x_FROM=x'
printf 'PROFILE_l1_FROM=l2\nPROFILE_l2_FROM=l1\nALL_PROFILES+=(l1 l2)\n' > "$T/home/.dev-sandbox/loop.sh"
refused "FROM: loop, with a config that reads the profiles" "no image of its own" \
    --config loop --config "$REPO_DIR/configs/no_logs.sh" -- true
bad "FROM: build setting"       "DNF has no effect"     'PROFILE_x_FROM=claude; PROFILE_x_DNF=(htop)'
for v in .cache@ @claude .cache@/etc .cache@a:ro ../x .local .local@a/b .rootconf@claude; do
    bad "VOLUMES: $v"           "invalid '$v'"          "PROFILE_x_VOLUMES=($v)"
done
bad "VOLUMES: .local, other image" "same image"         "PROFILE_x_VOLUMES=(.local@agy)"
bad "VOLUMES: .local, no profile"  "same image"         "PROFILE_x_FROM=claude; PROFILE_x_VOLUMES=(.local@shared)"

# the guard goes into the image, also if only the derived profile is listed
sed -i 's/+=(work)/=(work)/' "$CFG"
ds --config work --config "$REPO_DIR/configs/_git-guard.sh" build >/dev/null
check        "git-guard is in the image"       grep -q git-guard "$T/home/.dev-sandbox/claude/entrypoint.sh"

teardown
summary
