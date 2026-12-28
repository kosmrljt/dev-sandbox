#!/bin/bash
# chrome — Chromium with a debugging port, for the Chrome DevTools MCP server
#   chrome            start: a window on Wayland or X11 (VNC), else headless
#   Agents see it after: lab-mcp on browser
#
#   CHROME_PORT=9222        debugging port, only on 127.0.0.1 inside the sandbox:
#                           never publish it, whoever reaches it controls the browser
#   CHROME_HEADLESS=auto    auto, 1 (no window), 0 (window)
#   CHROME_LEAN=0           1 = fewest processes: all sites share one renderer.
#                           Saves memory, but sites are no longer isolated from
#                           each other: only for your own pages
#   CHROME_PROFILE=<path>   session: logins, cookies, history. Default: temporary, in
#                           /tmp, gone with the sandbox. To keep it, set a path in a
#                           volume, such as /home/dev/.config/lab-chrome — agents with
#                           the browser MCP can then use what you are logged in to.
#                           Not for two sandboxes at the same time.
#   chrome clean            delete the session (stop chrome first)
#   CHROME_ARGS="..."       more Chromium options

profile() { echo "${CHROME_PROFILE:-$SVC_DIR/profile}"; }

run() {
    local bin="" b port="${CHROME_PORT:-9222}" headless="${CHROME_HEADLESS:-auto}"
    for b in ${CHROME_BIN:-} chromium-browser chromium google-chrome chromium-headless; do
        bin=$(command -v "$b") && break
    done
    [[ -n "$bin" ]] || { echo "Chromium not found: LAB_PARTS needs browser, then build"; exit 1; }

    local -a args=(
        --remote-debugging-address=127.0.0.1 --remote-debugging-port="$port"
        --user-data-dir="$(profile)"
        --no-first-run --no-default-browser-check --password-store=basic
        --disable-dev-shm-usage --disk-cache-size=50000000
        # no telemetry, crash reports, updates or other traffic of its own
        --disable-background-networking --disable-component-update
        --disable-sync --disable-domain-reliability --disable-breakpad
        --disable-crash-reporter --metrics-recording-only --no-pings
        --disable-default-apps --disable-client-side-phishing-detection
        # tabs of one site share a renderer; different sites stay separate
        --renderer-process-limit=1 --disable-extensions
    )
    # one list: Chromium takes only the last --disable-features
    local off="OptimizationHints,MediaRouter,Translate,InterestFeedContentSuggestions"
    off+=",CertificateTransparencyComponentUpdater,AutofillServerCommunication"
    off+=",SpareRendererForSitePerProcess,AimEnabled,AimServerEligibilityEnabled"
    if [[ "${CHROME_LEAN:-0}" == 1 ]]; then
        args+=(--disable-site-isolation-trials)
        off+=",IsolateOrigins,site-per-process"
    fi
    args+=("--disable-features=${off}")
    # WAYLAND_DISPLAY can be set without the socket being there: check it
    local wl="${WAYLAND_DISPLAY:-}" platform=""
    [[ -z "$wl" || "$wl" == /* ]] || wl="${XDG_RUNTIME_DIR:-/nonexistent}/$wl"
    if [[ -n "$wl" && -S "$wl" ]]; then platform=wayland
    elif [[ -n "${DISPLAY:-}" ]]; then platform=x11; fi
    [[ "$headless" == auto ]] && { [[ -n "$platform" ]] && headless=0 || headless=1; }
    [[ "$headless" == 1 || -z "$platform" ]] || args+=(--ozone-platform="$platform")
    echo "display: $([[ "$headless" == 0 ]] && echo "${platform:-none}" || echo headless)"
    # shellcheck disable=SC2054
    [[ "$headless" == 0 ]] || args+=(--headless=new --window-size=1280,900)
    # Chromium's own sandbox needs user namespaces; not every container allows them
    if [[ $(id -u) -eq 0 ]] || ! unshare -Ur true 2>/dev/null; then
        echo "no user namespaces: Chromium runs with --no-sandbox"
        args+=(--no-sandbox)
    fi
    # a lock left by an earlier sandbox (HOSTNAME-PID): Chromium would refuse to start
    local lock; lock=$(readlink "$(profile)/SingletonLock" || true)
    if [[ -n "$lock" && "${lock%-*}" != "$(uname -n)" ]]; then
        echo "removing the lock of an earlier sandbox: $lock"
        rm -f "$(profile)"/Singleton{Lock,Cookie,Socket}
    fi
    echo "session: $(profile)"
    echo "http://127.0.0.1:${port}" > "$SVC_DIR/url"
    # shellcheck disable=SC2086
    exec "$bin" "${args[@]}" ${CHROME_ARGS:-} about:blank
}

ready() { curl -fsS -m 2 --noproxy '*' "$(url)/json/version"; }

url() { cat "$SVC_DIR/url"; }

clean() {
    local dir; dir=$(profile)
    if bgrun status chrome >/dev/null; then echo "✗ chrome is running, first: chrome stop" >&2; exit 1; fi
    [[ -d "$dir" ]] || { echo "▶ no session in $dir"; exit 0; }
    # CHROME_PROFILE could point anywhere: delete only what Chromium made
    [[ -f "$dir/Local State" ]] || { echo "✗ $dir is not a Chromium session, not deleted" >&2; exit 1; }
    rm -rf "$dir"
    echo "✓ session deleted: $dir"
}

# MCP server for this Chromium, started by the agent (lab-mcp on browser)
mcp() {
    local endpoint="http://127.0.0.1:${CHROME_PORT:-9222}"
    [[ ! -s "$SVC_DIR/url" ]] || endpoint=$(url)
    exec chrome-devtools-mcp --browserUrl "$endpoint" --no-usage-statistics --no-performance-crux
}

"${@:-run}"
