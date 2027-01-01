# ─────────────────────────────────────────────────────────────────────────────
# no_logs.sh — dev-sandbox config: agents do not send usage logs
# ─────────────────────────────────────────────────────────────────────────────
#
# USAGE
#   dev-sandbox --config no_logs
#   dev-sandbox --config no_logs -p agy
#   dev-sandbox --config my_profile,no_logs        # load it last: it covers all profiles
#
# HOW
#   1. Sets the official opt-out variables of the agents.
#   2. Codex has no variables for it: puts no_logs_src/codex.toml into the sandbox as
#      /etc/codex/config.toml. Your own ~/.codex/config.toml comes before it.
#   3. Points the hosts below to 255.255.255.255 in the sandbox. No connection to it
#      is possible (0.0.0.0 would lead to a server in the sandbox): they fail at once,
#      everything else works. No rebuild needed.
#
# LIMITS
#   - Whole hosts only: with HTTPS nobody on the way sees the path of a URL.
#   - Logs sent to a host the agent needs (api.anthropic.com, chatgpt.com, api.mistral.ai) cannot be blocked
#     here, only switched off with 1. and 2.
#   - Stops ordinary logging, not a program that wants to get data out. For that
#     use --allow or --net locked.
#   - agy: also set "Enable Telemetry" to off in /config.

NO_LOGS_HOSTS=(
    http-intake.logs.us5.datadoghq.com    # Claude Code: usage events
    browser-intake-us5-datadoghq.com      # Claude Code: error reports
    play.googleapis.com                   # agy: telemetry
    opncd.ai                              # OpenCode: /share uploads the session
    o33249.ingest.us.sentry.io            # Codex: /feedback, with logs of the session
    o4507101628137472.ingest.de.sentry.io # Vibe: error reports
)
NO_LOGS_ENV=(
    DISABLE_TELEMETRY=1                   # Claude Code (Remote Control may stop working)
    DISABLE_ERROR_REPORTING=1             # Claude Code
    OPENCODE_DISABLE_SHARE=1              # OpenCode
    VIBE_ENABLE_TELEMETRY=false           # Vibe
)

_NO_LOGS_CODEX="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/no_logs_src/codex.toml"

for _p in "${ALL_PROFILES[@]}"; do
    get_profile_array_ref "$_p" ENV "_no_logs_env"
    declare -ga "PROFILE_${_p}_ENV=()"
    declare -n _ref="PROFILE_${_p}_ENV"
    _ref=("${_no_logs_env[@]}" "${NO_LOGS_ENV[@]}")
    unset -n _ref
done

_no_logs_pre() {
    local h
    for h in "${NO_LOGS_HOSTS[@]}"; do
        HOOK_PODMAN_ARGS+=(--add-host "${h}:255.255.255.255")
    done
    if [[ -f "$_NO_LOGS_CODEX" ]]; then
        HOOK_PODMAN_ARGS+=(-v "${_NO_LOGS_CODEX}:/etc/codex/config.toml:ro")
    else
        warn "no_logs: ${_NO_LOGS_CODEX} is missing, Codex may send usage logs"
    fi
    info "  No logs:  ${NO_LOGS_HOSTS[*]}"
}
PRE_RUN_HOOKS+=(_no_logs_pre)
