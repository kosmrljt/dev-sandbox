# Antigravity CLI — see scripts/lab-agents
# shellcheck shell=bash
install() { curl -fsSL https://antigravity.google/cli/install.sh | bash; }
before()  { git_as "Antigravity"; }
