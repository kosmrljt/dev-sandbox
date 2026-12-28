# Mistral Vibe — see scripts/lab-agents
# shellcheck shell=bash
install() { uv tool install --upgrade --python 3.13 mistral-vibe; }
before()  { git_as "Mistral Vibe"; }
