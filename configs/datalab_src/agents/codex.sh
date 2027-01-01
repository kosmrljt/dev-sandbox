# shellcheck shell=bash disable=SC2034
# OpenAI Codex
DIRS=(.codex)
install() { npm install -g --prefix "$HOME/.local" @openai/codex@latest; }
before()  { git_as "Codex"; }
