# shellcheck shell=bash disable=SC2154,SC2034
# Serena MCP server: search code by symbols. In its own environment (uv tool), because it needs
# older versions of requests, pyyaml and others

install() {
    uv tool install "serena-agent==$SERENA_VER"
    serena --version
}
