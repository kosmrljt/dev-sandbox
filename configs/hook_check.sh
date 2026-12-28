# hook_check.sh — dev-sandbox config: hooks and settings that can run programs on your host
#
# Usage: dev-sandbox --config hook_check           # or with a profile: datalab,hook_check
#        HOOK_CHECK_EXTRA="Makefile .husky" dev-sandbox --config hook_check   # also these
#
# Some files in a project start programs without a word: a git hook on `git commit`,
# a program named in .git/config already on `git status`, a hook in .claude/settings.json
# when Claude Code starts. This add-on shows
#   before the session: which of them are already there (once, and again when that changes)
#   after the session:  which of them are new or changed
# Changes that start nothing, such as a new branch or remote in .git/config, are only named.
#
# It runs on the host, where the agent cannot change it, and it only reads files:
# git is never run in the project. It does not undo anything.
#
# Checked:
#   git, in every repository inside the project (also submodules and worktrees):
#     hooks/, the directory in core.hooksPath, config and the files that it names,
#     commondir, a .git that is a file or link
#   in the project directory: HOOK_CHECK_FILES and HOOK_CHECK_EXTRA
# NOT checked: the code itself, libraries (node_modules, .venv), Makefile, package.json.
#   "unchanged" means the hooks, not that the project is safe. For an agent that you do not
#   trust, use a clone: see "Review and push" in docs/SECURITY.md.

HOOK_CHECK_FILES=(
    .claude/settings.json .claude/settings.local.json
    .claude/hooks .claude/agents .claude/skills        # agents and skills can have their own hooks
    .mcp.json                                          # MCP servers are programs
    .vscode/tasks.json .envrc
)

# Git settings that cannot start a program. All others are shown: git has too many that can
_HC_GIT_HARMLESS='^(user\.(name|email)|branch\..*\.(remote|merge|rebase|pushremote|description|vscode-merge-base|gh-merge-base)|remote\..*\.(fetch|push|url|pushurl|gh-resolved|tagopt)|submodule\..*\.(url|active|branch)|alias\..*|core\.(repositoryformatversion|abbrev|autocrlf|eol|compression|worktree)|extensions\.(objectformat|refstorage|partialclone)|lfs\.repositoryformatversion|init\.defaultbranch|push\.default|pull\.ff|gc\..*|color\..*|column\..*)$'

# Run in /, so git reads this one file and no repository
_hc_git_config() { (cd / && git config --file "$@" 2>/dev/null); }

_hc_note() {   # MAP_NAME PATH — remember one file: kind, permissions and content
    local -n _hc_map="$1"
    local f="$2"
    if   [[ -L "$f" ]]; then _hc_map["$f"]="link to $(readlink -- "$f")"
    elif [[ -f "$f" ]]; then _hc_map["$f"]="$(stat -c %A -- "$f") $(sha256sum 2>/dev/null < "$f" || echo unreadable)"
    elif [[ -e "$f" ]]; then _hc_map["$f"]="$(stat -c %F -- "$f")"
    fi
}

_hc_dir() {   # MAP_NAME DIRECTORY [hook] — every file in it; hook: git runs only executable ones
    local f dir
    if [[ -L "$2" ]]; then _hc_note "$1" "$2"; fi
    dir=$(realpath -e -- "$2" 2>/dev/null) || return 0
    # The agent can only write in the project, and hooksPath could name a huge directory
    [[ -d "$dir" && "$dir/" == "$_HC_DIR"/* ]] || return 0
    while IFS= read -r -d '' f; do
        _hc_note "$1" "$f"
        if [[ "${3:-}" == hook ]]; then _HC_IS_HOOK["$f"]=1; fi
    done < <(find "$dir" ! -type d ! -name '*.sample' -print0 2>/dev/null)
}

_hc_repo() {   # MAP_NAME GIT_DIRECTORY
    local repo="$2" f top path word words key value real
    _hc_dir "$1" "$repo/hooks" hook
    _hc_note "$1" "$repo/commondir"
    top="${repo%/*}"                          # the working directory of this repository
    for f in "$repo/config" "$repo/config.worktree"; do
        _hc_note "$1" "$f"
        [[ -f "$f" ]] || continue
        path=$(_hc_git_config "$f" --get core.worktree) || path=""
        if [[ "$path" == /* ]]; then top="$path"; elif [[ -n "$path" ]]; then top="$repo/$path"; fi
    done
    for f in "$repo/config" "$repo/config.worktree"; do
        [[ -f "$f" ]] || continue
        # Files of the project that a setting names: a script, an included file
        while IFS= read -r -d '' key; do
            value="${key#*$'\n'}"; key="${key%%$'\n'*}"
            [[ ! "$key" =~ $_HC_GIT_HARMLESS && "$key" != core.hookspath ]] || continue
            read -rd '' -a words <<< "${value//[\"\'\;\!]/ }" || true
            for word in "${words[@]}"; do
                [[ "$word" == */* || "$key" == include* ]] || continue
                for path in "$word" "$top/$word" "$repo/$word"; do
                    [[ "$path" == /* && -f "$path" ]] || continue
                    real=$(realpath -- "$path")
                    if [[ "$real" == "$_HC_DIR"/* ]]; then _hc_note "$1" "$real"; fi
                done
            done
        done < <(_hc_git_config "$f" -z --list)
    done
    # core.hooksPath of the project, or your global one (a relative path is in the project)
    while IFS= read -r path; do
        [[ -n "$path" ]] || continue
        [[ "$path" == /* ]] || path="$top/$path"
        _hc_dir "$1" "$path" hook
        if [[ "$path" == */_ ]]; then _hc_dir "$1" "${path%/_}"; fi      # husky: .husky/_ runs .husky/*
    done < <(for f in "$repo/config" "$repo/config.worktree"; do
                 if [[ -f "$f" ]]; then _hc_git_config "$f" --type=path --get core.hooksPath || true; fi
             done
             cd / && git config --global --type=path --get core.hooksPath 2>/dev/null || true)
}

_hc_scan() {   # MAP_NAME
    local head f extra
    # A git directory is one with a file HEAD, whatever its name is
    while IFS= read -r -d '' head; do
        if [[ "${head##*/}" == .git ]]; then _hc_note "$1" "$head"; continue; fi
        _hc_repo "$1" "${head%/*}"
    done < <(find "$_HC_DIR" \( -name HEAD -o -name .git ! -type d \) -print0 2>/dev/null)

    read -ra extra <<< "${HOOK_CHECK_EXTRA:-}"
    for f in "${HOOK_CHECK_FILES[@]}" "${extra[@]}"; do
        f="$_HC_DIR/${f%/}"
        if [[ -L "${f%/*}" ]]; then _hc_note "$1" "${f%/*}"; fi
        if [[ -d "$f" ]]; then _hc_dir "$1" "$f"; else _hc_note "$1" "$f"; fi
    done
}

_hc_text() { { head -c 100000 -- "$1" | tr -d '\0'; } 2>/dev/null; }

# What a file can start: nothing (no output), or one line for each program. $1 = file
_hc_programs() {
    local name="${1#"$_HC_DIR"/}" key value
    if [[ -n "${_HC_IS_HOOK[$1]:-}" ]]; then
        if [[ -x "$1" ]]; then echo "$name"; fi
        return 0
    fi
    case "$name" in
        */config|*/config.worktree|config)
            while IFS= read -r -d '' key; do
                value="${key#*$'\n'}"; key="${key%%$'\n'*}"
                case "$value" in true|false|"") continue ;; esac      # on/off, no program
                if [[ "$key" =~ $_HC_GIT_HARMLESS ]]; then
                    case "$key" in
                        alias.*)         [[ "$value" == \!* ]] || continue ;;
                        *url)            [[ "$value" == *::* ]] || continue ;;    # ext::command
                        *)               continue ;;
                    esac
                fi
                printf '%s: %s = %s\n' "$name" "$key" "${value//$'\n'/ }"
            done < <(_hc_git_config "$1" -z --list) ;;
        */worktrees/*/commondir)
            if [[ "$(_hc_text "$1")" != ../.. ]]; then echo "$name"; fi ;;
        .claude/settings*.json)                                       # \u: a name written so that you do not see it
            if grep -qE '"(hooks|command|[A-Za-z]*(Helper|Refresh|Export))"|\\u' -- "$1" 2>/dev/null; then echo "$name"; fi ;;
        .claude/agents/*|.claude/skills/*)
            if grep -qE '^"?hooks"?:' -- "$1" 2>/dev/null; then echo "$name"; fi ;;
        .git|*/.git) ;;
        *) echo "$name" ;;
    esac
}

# Only the permissions are different (needs jq; without it the change is shown)
_hc_only_permissions() {   # OLD_TEXT FILE
    local old new
    old=$(jq -S 'del(.permissions)' <<< "$1" 2>/dev/null) && new=$(jq -S 'del(.permissions)' "$2" 2>/dev/null) \
        && [[ -n "$old" && "$old" == "$new" ]]
}

_hc_pre() {
    local f found="" seen
    _HC_DIR=$(pwd -P)
    declare -gA _HC_OLD=() _HC_TEXT=() _HC_PROG=() _HC_IS_HOOK=()
    _hc_scan _HC_OLD
    [[ ${#_HC_OLD[@]} -gt 0 ]] || return 0
    while IFS= read -r -d '' f; do
        [[ -f "$f" ]] || continue
        _HC_TEXT["$f"]=$(_hc_text "$f") || true
        _HC_PROG["$f"]=$(_hc_programs "$f") || true
        if [[ -n "${_HC_PROG[$f]}" ]]; then found+="${_HC_PROG[$f]}"$'\n'; fi
    done < <(printf '%s\0' "${!_HC_OLD[@]}" | sort -z)
    # Listed once, then again only when the list is different
    seen="${SANDBOX_BASE}/.hook_check/$(sha256sum <<< "$_HC_DIR" | cut -c 1-16)"
    if [[ -z "$found" ]]; then rm -f "$seen"; return 0; fi
    if [[ "$(cat "$seen" 2>/dev/null)" == "$(sha256sum <<< "$found")" ]]; then return 0; fi
    info "hook_check: these files in the project can start programs on your host (listed once):"
    _hc_show 15 "${found%$'\n'}"
    { mkdir -p "${seen%/*}" && sha256sum <<< "$found" > "$seen"; } || true
}

# Print text indented. cat -v: the agent may have written it, so no control codes to your terminal
_hc_show() {   # MAX_LINES TEXT
    local n
    n=$(wc -l <<< "$2")
    head -n "$1" <<< "$2" | cut -c 1-200 | cat -v | sed 's/^/    /' || true
    if (( n > $1 )); then echo "    … and $(( n - $1 )) more lines"; fi
}

_hc_post() {
    [[ -n "${_HC_DIR:-}" ]] || return 0
    local f what lines name quiet="" alarm=false
    local -A now=() all=()
    _hc_scan now
    for f in "${!_HC_OLD[@]}" "${!now[@]}"; do
        if [[ "${_HC_OLD[$f]:-}" != "${now[$f]:-}" ]]; then all["$f"]=1; fi
    done
    if [[ ${#all[@]} -eq 0 ]]; then
        if [[ ${#now[@]} -gt 0 ]]; then ok "hook_check: hooks and settings are unchanged (code is not checked)"; fi
        return 0
    fi

    while IFS= read -r -d '' f; do
        name="${f#"$_HC_DIR"/}"
        what=changed
        if   [[ -z "${_HC_OLD[$f]:-}" ]]; then what=new
        elif [[ -z "${now[$f]:-}" ]];     then what=removed; fi

        # Which lines to show; none = the change cannot start a program
        if [[ "$what" == removed ]]; then lines=""
        elif [[ -L "$f" || ! -f "$f" ]]; then lines="${now[$f]}"
        else
            lines=$(_hc_programs "$f") || true
            if [[ "$name" == config || "$name" == */config || "$name" == */config.worktree ]]; then
                # only programs that were not there before, not a new branch or remote
                lines=$(grep -vxFf <(echo "${_HC_PROG[$f]:-#}") <<< "$lines" | sed "s/^[^:]*: /+ /" || true)
            elif [[ "$name" == .claude/settings*.json ]] && _hc_only_permissions "${_HC_TEXT[$f]:-}" "$f"; then
                lines=""
            elif [[ -n "$lines" ]]; then
                lines=$(diff <(printf '%s\n' "${_HC_TEXT[$f]:-}") <(_hc_text "$f"; echo) \
                    | grep '^[<>] *[^<> ]' | tr '<>' '-+' || true)
                lines="${lines:-permissions: ${now[$f]%% *}}"
            fi
        fi
        if [[ -z "$lines" ]]; then quiet+="${quiet:+, }$name"; continue; fi

        if ! $alarm; then
            warn "hook_check: this session added or changed something that can start a program on your host:"
            alarm=true
        fi
        printf '\n  %s: %s\n' "$what" "$name" | cat -v
        _hc_show 20 "$lines"
    done < <(printf '%s\0' "${!all[@]}" | sort -z)

    if $alarm; then
        printf '\n  This can be normal, tools like husky add hooks too. If you did not expect it, look at it before you\n'
        printf '  use git, an editor or an agent here on the host.\n'
    else
        ok "hook_check: no new hooks or programs in settings (code is not checked)"
    fi
    if [[ -n "$quiet" ]]; then printf '  Also changed, starts nothing: %s\n' "$(cut -c 1-300 <<< "${quiet//$'\n'/ }")" | cat -v; fi
}

PRE_RUN_HOOKS+=(_hc_pre)
POST_RUN_HOOKS+=(_hc_post)
