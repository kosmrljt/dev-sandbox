# shellcheck shell=bash disable=SC2034
# Antigravity CLI
DIRS=(.gemini)
install() { curl -fsSL https://antigravity.google/cli/install.sh | bash; }
before()  { git_as "Antigravity"; }
