# run_ssh_proxy.sh — dev-sandbox config: SSH SOCKS5 tunnel for --proxy.
# Usage: dev-sandbox --config run_ssh_proxy --proxy 1080
#
# Standard container (--no-krun): the proxy listens only on 127.0.0.1 of your computer.
#   pasta, the network of rootless podman, leads this one port into the sandbox.
# krun, or podman without pasta (before 5.0): it listens on 0.0.0.0, so the sandbox can
#   reach it. SECURITY: others in your network can then use it too, if your firewall lets them.
# RUN_SSH_PROXY_BIND=ADDRESS sets the address yourself.

RUN_SSH_PROXY_REMOTE="${RUN_SSH_PROXY_REMOTE:-localhost}"

_proxy_pre() {   # PROFILE
    [[ -n "${PROXY_SHORTCUT:-}" ]] || return 0
    local bind="${RUN_SSH_PROXY_BIND:-}" own=()
    if [[ -z "$bind" ]]; then
        bind=0.0.0.0
        get_profile_array_ref "$1" PODMAN_ARGS own
        if [[ "$(effective_krun "$1")" != true && " ${own[*]} ${HOOK_PODMAN_ARGS[*]}" != *" --net"* \
              && "$(podman info --format '{{.Host.RootlessNetworkCmd}}' 2>/dev/null)" == pasta ]]; then
            bind=127.0.0.1
            HOOK_PODMAN_ARGS+=(--network "pasta:-T,${PROXY_SHORTCUT}"
                               -e "SANDBOX_PRIVOXY_SOCKS=127.0.0.1:${PROXY_SHORTCUT}")
        else
            warn "proxy: listens on all network interfaces (0.0.0.0:${PROXY_SHORTCUT}), not only for the sandbox"
        fi
    fi
    _RUN_SSH_PROXY_CTL=$(mktemp -u "${XDG_RUNTIME_DIR:-/tmp}/ds-proxy.XXXXXX.ctl")
    ssh -fN -M -S "$_RUN_SSH_PROXY_CTL" -D "${bind}:${PROXY_SHORTCUT}" \
        -o ExitOnForwardFailure=yes \
        -o ServerAliveInterval=30 "$RUN_SSH_PROXY_REMOTE" \
        || { warn "proxy: SSH tunnel to ${RUN_SSH_PROXY_REMOTE} failed"; _RUN_SSH_PROXY_CTL=""; }
}

_proxy_post() {
    [[ -n "${_RUN_SSH_PROXY_CTL:-}" ]] || return 0
    ssh -S "$_RUN_SSH_PROXY_CTL" -O exit "$RUN_SSH_PROXY_REMOTE" 2>/dev/null || true
    _RUN_SSH_PROXY_CTL=""
}

PRE_RUN_HOOKS+=(_proxy_pre)
POST_RUN_HOOKS+=(_proxy_post)
