#!/usr/bin/env bash
# tools.sh PART — in TOOLS of the profile: installs parts/PART.sh into the image (as root, at build).
# LAB_PARTS in datalab.sh selects them; every part is its own layer in the image.
# In parts/PART.sh:
#   install() { ... }    required; the program "install" is in it: command install
#   DNF=(package ...)    Fedora packages that it needs
#   NEEDS=(part ...)     other parts that must be selected too
# An error stops the build: a part that you selected is never silently missing.
set -euo pipefail
SETUP="$(cd "$(dirname "$0")" && pwd)"
source "$SETUP/versions.env"

export HOME=/tmp/root-home UV_NO_CACHE=1
export UV_TOOL_DIR=/opt/uv-tools UV_TOOL_BIN_DIR=/usr/local/bin
export UV_EXCLUDE_NEWER="$SERENA_DATE"
export UV_PYTHON_PREFERENCE=only-system      # not a second Python (100 MB) for the tools
mkdir -p "$HOME"
trap 'rm -rf "$HOME"' EXIT

# shellcheck source=/dev/null
source "$SETUP/parts/${1:?name of the part is missing}.sh"
before=$(pip check 2>&1 || true)
install
# parts share the Python of the system: the last one wins, and pip only mentions it
diff <(echo "$before") <(pip check 2>&1 || true) | sed -n "s/^>/⚠ $1: Python packages do not fit together:/p" | grep -v 'No broken' >&2 || true
