# shellcheck shell=bash disable=SC2034
# OpenCode
DIRS=()       # nothing more: login in ~/.local/share, settings in ~/.config
install() { npm install -g --prefix "$HOME/.local" opencode-ai@latest; }
before()  { git_as "OpenCode"; }
