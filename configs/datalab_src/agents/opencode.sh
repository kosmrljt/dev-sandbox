# OpenCode — see scripts/lab-agents
# shellcheck shell=bash
install() { npm install -g --prefix "$HOME/.local" opencode-ai@latest; }
before()  { git_as "OpenCode"; }
