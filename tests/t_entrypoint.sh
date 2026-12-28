#!/bin/bash
# The generated entrypoint.sh of every built-in profile: valid bash, and the
# generator escaped its variables (nothing from the host leaked into it)
source "$(dirname "$0")/lib.sh"
setup

script_lib "$T/lib.sh"
for profile in claude agy research vncgui; do
    # generate into the test sandbox instead of ~/.dev-sandbox
    if ! (export HOME="$T/home"; source "$T/lib.sh"
          profile_home() { echo "$T/gen/$1"; }
          mkdir -p "$T/gen/$profile"
          generate_entrypoint "$profile" >/dev/null 2>&1); then
        fail "$profile: generate_entrypoint failed"
        continue
    fi
    ep="$T/gen/$profile/entrypoint.sh"

    check "$profile: entrypoint is valid bash" bash -n "$ep"
    if command -v shellcheck >/dev/null; then
        check "$profile: shellcheck" shellcheck -S warning "$ep"
    fi

    content=$(cat "$ep")
    # \$HOME in the generator must stay $HOME in the entrypoint — a host path
    # here means a variable was expanded on the host by mistake
    not_contains "$profile: no host HOME leaked" "$content" "$T/home"
    contains "$profile: env file for all sessions" "$content" "/run/sandbox-env.sh"
    contains "$profile: git config kept in volume" "$content" 'GIT_CONFIG_GLOBAL="${HOME}/.local/etc/gitconfig${SANDBOX_LOCAL_SUFFIX:-}"'
    contains "$profile: fish history per profile"  "$content" 'export fish_history="${SANDBOX_PROFILE}"'
done

# Files of dev that root copies are read as dev: a link must not reveal what only root may read
contains "claude: config backup is read as dev"  "$(cat "$T/gen/claude/entrypoint.sh")" 'runuser -u "${U}" -- cat "$cfg" > "$rootbackup.tmp"'

teardown
summary
