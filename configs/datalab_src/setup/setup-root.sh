#!/usr/bin/env bash
# setup-root.sh PART — installs one part of datalab (as root, at build).
# LAB_PARTS in datalab.sh selects them; every part is its own layer in the image.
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

# Chromium itself comes from the package list in datalab.sh
part_browser() {
    npm install -g --prefix /usr/local "chrome-devtools-mcp@$CHROME_DEVTOOLS_MCP_VER"
    chrome-devtools-mcp --version
    # what has no command line option: no search warm-up, AI or time requests of its own
    local d
    for d in /etc/chromium /etc/opt/chrome; do
        install -Dm 644 "$SETUP/chromium-policy.json" "$d/policies/managed/datalab.json"
    done
}

# For the Python of the system: every venv made with --system-site-packages sees them
part_science() {
    pip install --no-cache-dir -r "$SETUP/requirements.txt"
}

# PyTorch without CUDA (the packages on PyPI bring several GB for NVIDIA cards)
part_torch() {
    pip install --no-cache-dir --index-url https://download.pytorch.org/whl/cpu \
        "torch==$TORCH_VER" "torchvision==$TORCHVISION_VER"
    python3 -c 'import torch, torchvision; print("torch", torch.__version__, "torchvision", torchvision.__version__)'
}

# JupyterLab like above
part_jupyter() {
    pip install --no-cache-dir "jupyterlab==$JUPYTERLAB_VER" "ipykernel==$IPYKERNEL_VER"
}

# The MCP server for JupyterLab, in the same Python: it fits the other packages and
# shares JupyterLab with them (own environment: 260 MB instead of 80)
part_jupyter_mcp() {
    # httpx: used by the server, but missing in its list of dependencies
    pip install --no-cache-dir "jupyter-mcp-server==$JUPYTER_MCP_SERVER_VER" httpx \
        "jupyter-collaboration==$JUPYTER_COLLABORATION_VER" "jupyter-mcp-tools==$JUPYTER_MCP_TOOLS_VER" \
        "jupyter-nbmodel-client==$JUPYTER_NBMODEL_CLIENT_VER" "jupyter-server-nbmodel==$JUPYTER_SERVER_NBMODEL_VER"
    jupyter-mcp-server --help >/dev/null      # does it start at all
}

# Own environment (uv tool): it needs older versions of requests, pyyaml and others
part_serena() {
    uv tool install "serena-agent==$SERENA_VER"
    serena --version
}

part="${1:-}"
declare -F "part_$part" >/dev/null || { echo "unknown part '${part}'" >&2; exit 1; }
"part_$part"
