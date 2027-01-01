# shellcheck shell=bash disable=SC2034
# Mistral Vibe
DIRS=(.vibe)
install() { uv tool install --upgrade --python 3.13 mistral-vibe; }
before()  { git_as "Mistral Vibe"; }
