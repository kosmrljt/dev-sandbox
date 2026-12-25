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
#   2. Points the hosts below to 255.255.255.255 in the sandbox. No connection to it
#      is possible (0.0.0.0 would lead to a server in the sandbox): they fail at once,
#      everything else works. No rebuild needed.
#
# LIMITS
#   - Whole hosts only: with HTTPS nobody on the way sees the path of a URL.
#   - Logs sent to a host the agent needs (api.anthropic.com) cannot be blocked
#     here, only switched off with the variables.
#   - Stops ordinary logging, not a program that wants to get data out. For that
#     use --allow or --net locked.
#   - agy: also set "Enable Telemetry" to off in /config.

NO_LOGS_HOSTS=(
    http-intake.logs.us5.datadoghq.com    # Claude Code: usage events
    browser-intake-us5-datadoghq.com      # Claude Code: error reports
    play.googleapis.com                   # agy: telemetry
    opncd.ai                              # OpenCode: /share uploads the session
)
NO_LOGS_ENV=(
    DISABLE_TELEMETRY=1                   # Claude Code (Remote Control may stop working)
    DISABLE_ERROR_REPORTING=1             # Claude Code
    OPENCODE_DISABLE_SHARE=1              # OpenCode
)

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
    info "  No logs:  ${NO_LOGS_HOSTS[*]}"
}
PRE_RUN_HOOKS+=(_no_logs_pre)
