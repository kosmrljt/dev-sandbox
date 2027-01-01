# shellcheck shell=bash disable=SC2154,SC2034
# MCP server for JupyterLab, in the same Python: it shares JupyterLab with it
# (own environment: 260 MB instead of 80)
NEEDS=(jupyter)

install() {
    # httpx: used by the server, but missing in its list of dependencies
    pip install --no-cache-dir "jupyter-mcp-server==$JUPYTER_MCP_SERVER_VER" httpx \
        "jupyter-collaboration==$JUPYTER_COLLABORATION_VER" "jupyter-mcp-tools==$JUPYTER_MCP_TOOLS_VER" \
        "jupyter-nbmodel-client==$JUPYTER_NBMODEL_CLIENT_VER" "jupyter-server-nbmodel==$JUPYTER_SERVER_NBMODEL_VER"
    jupyter-mcp-server --help >/dev/null      # does it start at all
}
