#!/bin/bash
# install.sh — install or update dev-sandbox and its example configs. Asks before it
# changes anything.
#
#   curl -fsSL https://raw.githubusercontent.com/kosmrljt/dev-sandbox/develop/install.sh | bash
#
#   ./install.sh                from a clone: installs what is in the clone
#   ./install.sh -n             only show what would change
#   ./install.sh -y             yes to all questions
#   ./install.sh NAME ...       only these configs (also if they are up to date), not the script
#   BRANCH=main ./install.sh    download this branch (without a clone; default: develop)
#
# The script goes where "dev-sandbox" is now, else to ~/.local/bin (or set DEV_SANDBOX_BIN).
#
# CONFIGS: everything in configs/ is installed to ~/.dev-sandbox; no name is written here,
# a new config needs no change of this script.
#   NAME.sh     decides: is it new, newer, or changed by you?
#   NAME_src/   follows its NAME.sh and is replaced as a whole. After a change in it, also
#               increase IMAGE_VERSION in NAME.sh, else nobody gets the change.
#   other/      directories used by several configs: always updated with them
#
# YOUR CHANGES are noticed by the checksums of the last install (~/.dev-sandbox/.installed).
# For a changed file you are asked, and Enter keeps yours. If it is replaced, your version
# goes to ~/.dev-sandbox/config-backup/: only the last one, and only what you had changed.
set -euo pipefail

DEST="$HOME/.dev-sandbox"
MANIFEST="$DEST/.installed"
BACKUP="$DEST/config-backup"
DRY=false YES=false

die() { echo "✗ $*" >&2; exit 1; }

# OLD NEW — in color (not with NO_COLOR); a long one in less: q = back to the question
show_diff() {
    local color=() out
    if [[ -z "${NO_COLOR:-}" ]] && diff --color=always /dev/null /dev/null 2>/dev/null; then color=(--color=always); fi
    out=$(diff -u ${color[@]+"${color[@]}"} --label "installed: $1" --label "new" "$1" "$2" || true)
    if [[ "$(wc -l <<< "$out")" -gt 40 ]] && command -v less >/dev/null; then less -R <<< "$out"
    else printf '%s\n' "$out"; fi
}

# QUESTION DEFAULT(y|n) [COMMAND... that shows the difference]; without a terminal the answer is no
ask() {
    local q="$1" default="$2" hint answer
    [[ "$DRY" == false ]] || return 1
    [[ "$YES" == false ]] || return 0
    if [[ "$default" == y ]]; then hint="Y/n"; else hint="y/N"; fi
    [[ $# -le 2 ]] || hint="$hint/d=diff"
    while true; do
        # "curl ... | bash": stdin is the script, so ask the terminal
        if ! { printf '%s [%s] ' "$q" "$hint" >/dev/tty; } 2>/dev/null || ! read -r answer 2>/dev/null </dev/tty; then
            echo "  $q — no terminal to ask, skipped (-y: yes to all)"
            return 1
        fi
        case "${answer:-$default}" in
            [Yy]*) return 0 ;;
            [Nn]*) return 1 ;;
            [Dd]*) [[ $# -le 2 ]] || "${@:3}" >/dev/tty || true ;;
        esac
    done
}

checksum() {   # FILE or DIRECTORY
    if [[ -d "$1" ]]; then
        (cd "$1" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum) | sha256sum | cut -d' ' -f1
    else
        sha256sum < "$1" | cut -d' ' -f1
    fi
}
remember() {   # NAME PATH
    local rest=""
    [[ ! -f "$MANIFEST" ]] || rest=$(awk -v n="$1" '$2 != n' "$MANIFEST")
    mkdir -p "$DEST"
    { [[ -z "$rest" ]] || echo "$rest"; echo "$(checksum "$2") $1"; } > "$MANIFEST.tmp"
    mv "$MANIFEST.tmp" "$MANIFEST"
}
installed() { [[ -f "$MANIFEST" && "$(checksum "$2")" == "$(awk -v n="$1" '$2 == n {print $1}' "$MANIFEST")" ]]; }   # NAME PATH

# NAME NEW OLD → new | same | older | changed (by you, or installed before .installed)
state() {
    if   [[ ! -e "$3" ]]; then echo new
    elif cmp -s "$2" "$3"; then echo same
    elif installed "$1" "$3"; then echo older
    else echo changed; fi
}
put() {        # NAME NEW OLD
    if [[ -e "$3" ]]; then
        if ! installed "$1" "$3" && ! diff -rq "$2" "$3" >/dev/null; then
            mkdir -p "$BACKUP"
            rm -rf "${BACKUP:?}/$1"
            cp -a "$3" "$BACKUP/$1"
            echo "  your version of $1: $BACKUP/$1"
        fi
        [[ ! -d "$3" ]] || rm -rf "${3:?}"
    fi
    mkdir -p "$(dirname "$3")"
    # new file under another name first: a running dev-sandbox keeps the old one
    cp -R "$2" "$3.new.$$"
    mv "$3.new.$$" "$3"
    remember "$1" "$3"
}
version() { sed -n 's/^VERSION="\([^"]*\)".*/\1/p' "$1" | head -n 1; }

install_script() {   # SRC
    local new="$1/dev-sandbox.sh" old="${DEV_SANDBOX_BIN:-}"
    [[ -n "$old" ]] || old=$(command -v dev-sandbox || true)
    old=$(readlink -m "${old:-$HOME/.local/bin/dev-sandbox}")
    bash -n "$new" || die "the new dev-sandbox.sh is damaged, nothing installed"
    echo "▶ Script: $old"
    [[ "$old" != "$(readlink -f "$new")" ]] || { echo "  is a link to this clone"; return 0; }
    local st; st=$(state dev-sandbox.sh "$new" "$old")
    case "$st" in
        same)  echo "  up to date ($(version "$new"))"; [[ "$DRY" == true ]] || remember dev-sandbox.sh "$old"; return 0 ;;
        new)   echo "  not installed yet, version $(version "$new")"
               ask "  Install it?" y || return 0 ;;
        *)     echo "  $(version "$old") → $(version "$new"), $(diff "$old" "$new" | grep -c '^[<>]') lines differ"
               if [[ "$st" == older ]]; then ask "  Update it?" y show_diff "$old" "$new" || return 0
               else
                   echo "  ⚠ it is not the version that was installed: you may have changed it"
                   ask "  Replace it?" n show_diff "$old" "$new" || return 0
               fi ;;
    esac
    [[ -w "$(dirname "$old")" || ! -e "$(dirname "$old")" ]] || die "no write access to $(dirname "$old")"
    put dev-sandbox.sh "$new" "$old"
    chmod 755 "$old"
    echo "  ✓ installed"
    [[ ":$PATH:" == *":$(dirname "$old"):"* ]] || echo "  ⚠ $(dirname "$old") is not in PATH"
}

config_put() {     # SRC NAME...
    local n p
    for n in "${@:2}"; do
        put "$n.sh" "$1/$n.sh" "$DEST/$n.sh"
        [[ ! -d "$1/${n}_src" ]] || put "${n}_src" "$1/${n}_src" "$DEST/${n}_src"
    done
    for p in "$1"/*/; do
        n=$(basename "$p")
        [[ "$n" == *_src ]] || put "$n" "$1/$n" "$DEST/$n"
    done
}

install_configs() {   # SRC [NAME...]
    local src="$1/configs" named=false names=() n p; shift
    if [[ $# -gt 0 ]]; then
        named=true names=("$@")
        for n in "$@"; do [[ -f "$src/$n.sh" ]] || die "no config '$n' in the repository"; done
    else
        for p in "$src"/*.sh; do names+=("$(basename "$p" .sh)"); done
    fi

    local new=() older=() changed=()
    for n in "${names[@]}"; do
        case "$(state "$n.sh" "$src/$n.sh" "$DEST/$n.sh")" in
            new) new+=("$n") ;;
            older) older+=("$n") ;;
            changed) changed+=("$n") ;;
            same) if [[ "$named" == true ]]; then older+=("$n")
                  elif [[ "$DRY" == false ]]; then remember "$n.sh" "$DEST/$n.sh"; fi ;;
        esac
    done

    echo "▶ Configs: $DEST"
    if [[ $((${#new[@]} + ${#older[@]} + ${#changed[@]})) -eq 0 ]]; then
        echo "  up to date"
        return 0
    fi
    if [[ ${#older[@]} -gt 0 ]]; then
        echo "  To update: ${older[*]}"
        if ask "  Update?" y; then config_put "$src" "${older[@]}"; echo "  ✓ updated"; fi
    fi
    if [[ ${#new[@]} -gt 0 ]]; then
        echo "  Not installed: ${new[*]}"
        if ask "  Install?" y; then config_put "$src" "${new[@]}"; echo "  ✓ installed"; fi
    fi
    for n in ${changed[@]+"${changed[@]}"}; do
        echo "  ⚠ $n.sh: changed by you, or installed without this script"
        if ask "  Replace it?" n show_diff "$DEST/$n.sh" "$src/$n.sh"; then
            config_put "$src" "$n"
            echo "  ✓ replaced"
        fi
    done
}

main() {
    local names=() a src="" self="${BASH_SOURCE[0]:-}"
    for a in "$@"; do
        case "$a" in
            -n) DRY=true ;;
            -y) YES=true ;;
            [A-Za-z0-9_]*) names+=("${a%.sh}") ;;
            *) echo "Usage: install.sh [-n] [-y] [config...]" >&2; exit 2 ;;
        esac
    done
    [[ "$(id -u)" -ne 0 ]] || die "run it as your own user, not as root"

    # With "curl ... | bash" there is no script file: never take the files of the current
    # directory then, it can be a project that an agent changes
    if [[ "$(basename "$self")" == install.sh && -f "$self" ]]; then
        src="$(cd "$(dirname "$self")" && pwd)"
    fi
    if [[ -z "$src" || ! -f "$src/dev-sandbox.sh" || ! -d "$src/configs" ]]; then
        local branch="${BRANCH:-develop}"
        TMP=$(mktemp -d)
        trap 'rm -rf "$TMP"' EXIT
        echo "▶ Downloading branch ${branch} to ${TMP} ..."
        curl -fsSL "https://github.com/kosmrljt/dev-sandbox/archive/refs/heads/${branch}.tar.gz" \
            | tar -xz -C "$TMP" --strip-components=1
        src="$TMP"
    fi

    [[ ${#names[@]} -gt 0 ]] || install_script "$src"
    install_configs "$src" ${names[@]+"${names[@]}"}
    [[ "$DRY" == false ]] || echo "  (-n: nothing changed)"
}

main "$@"
