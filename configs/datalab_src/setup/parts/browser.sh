# shellcheck shell=bash disable=SC2154,SC2034
# Chromium and the Chrome DevTools MCP server
DNF=(chromium)

install() {
    npm install -g --prefix /usr/local "chrome-devtools-mcp@$CHROME_DEVTOOLS_MCP_VER"
    chrome-devtools-mcp --version
    # what has no command line option: no search warm-up, AI or time requests of its own
    local d
    for d in /etc/chromium /etc/opt/chrome; do
        command install -Dm 644 "$SETUP/chromium-policy.json" "$d/policies/managed/datalab.json"
    done
}
