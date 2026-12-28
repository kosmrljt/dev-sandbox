# Claude Code — see scripts/lab-agents
# shellcheck shell=bash
install() { curl -fsSL https://claude.ai/install.sh | bash; }
before()  { git_as "Claude Code"; }
