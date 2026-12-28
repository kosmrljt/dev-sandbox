#!/bin/bash
# Syntax and lint: all scripts of the repository, and what the configs generate
source "$(dirname "$0")/lib.sh"
setup

have_sc=false
if command -v shellcheck >/dev/null; then have_sc=true; else echo "  - shellcheck not installed, only bash -n"; fi

# lint FILE [EXCLUDED CODES]    (SC2034 "unused variable" is never reported)
lint() {
    local out name="${1#"$REPO_DIR"/}"
    if ! out=$(bash -n "$1" 2>&1); then fail "$name" "$(head -3 <<< "$out")"; return; fi
    if [ "$have_sc" = true ] && ! out=$(shellcheck -s bash -S warning -f gcc -e "SC2034${2:+,$2}" "$1" 2>&1); then
        fail "$name" "$(head -5 <<< "$out")"; return
    fi
    pass "$name"
}

# Every *.sh, and files without this ending that start with #!...sh
while IFS= read -r f; do
    if [[ "$f" != *.sh ]]; then
        [[ "$f" != *.* && "$(head -c 200 "$f" | tr -d '\0' | head -n 1)" =~ ^\#\!.*sh$ ]] || continue
    fi
    case "${f#"$REPO_DIR"/}" in
        # Loaded by dev-sandbox.sh: variables that are "not assigned" (SC2154) belong to it.
        # SC2054: the commas are in podman options.
        configs/*_src/*) lint "$f" ;;
        configs/*)   lint "$f" SC2154,SC2054 ;;
        *)           lint "$f" ;;
    esac
done < <(find "$REPO_DIR" -name .git -prune -o -type f -print | LC_ALL=C sort)

# Bash code inside the quotes of a config is only checked in the generated entrypoint
cp -R "$REPO_DIR/configs/." "$T/home/.dev-sandbox/"
for c in "$REPO_DIR"/configs/*.sh; do
    c=$(basename "$c" .sh)
    grep -q "^PROFILE_.*_DESCRIPTION=" "$REPO_DIR/configs/$c.sh" || continue       # an add-on
    rm -f "$T"/home/.dev-sandbox/*/entrypoint.sh
    ds --config "$c" build >/dev/null
    f=$(find "$T/home/.dev-sandbox" -name entrypoint.sh)
    if [ -z "$f" ]; then fail "$c: build makes an entrypoint"; continue; fi
    check "$c: generated entrypoint is valid bash" bash -n "$f"
    # startup.sh and the wrappers are text in the entrypoint, so bash -n does not look into them
    rm -rf "$T/parts"; mkdir "$T/parts"
    awk -v d="$T/parts" -v q="'" '
        end == "" && match($0, "<< " q "(STARTUPEOF|WRAPEOF|IAEOF)" q "$") {
            end = substr($0, RSTART + 4, RLENGTH - 5); n = split($2, p, "/"); file = d "/" p[n]; gsub(/"/, "", file); next }
        $0 == end { end = ""; close(file); next }
        end != "" { print > file }' "$f"
    for part in "$T"/parts/*; do
        head -n 1 "$part" | grep -qE '^#!.*sh$' || continue      # a wrapper in another language
        if out=$(bash -n "$part" 2>&1); then pass "$c: $(basename "$part")"
        else fail "$c: $(basename "$part")" "$(head -3 <<< "$out" | sed "s|$T/parts/||")"; fi
    done
done

teardown
summary
