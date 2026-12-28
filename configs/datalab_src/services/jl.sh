#!/bin/bash
# jl — JupyterLab
#   JL_PORT=8888      port
#   JL_IP=0.0.0.0     bind address (0.0.0.0 is needed for a port published by podman)
#   JL_HOST=127.0.0.1 host in the printed URL
#   JL_DIR=<path>     notebook root (default: the directory jl is started in)
#   JL_TOKEN=<token>  fixed token (default: generated, kept until the sandbox ends)

run() {
    if ! python3 -c 'import jupyterlab' 2>/dev/null; then
        echo "JupyterLab not found: LAB_PARTS needs jupyter, then build."
        echo "A venv made by an older datalab does not see the packages of the image, repair it with:"
        echo "  sed -i '/system-site/s/false/true/' ${VIRTUAL_ENV:-~/.local/venv}/pyvenv.cfg"
        exit 1
    fi
    local port="${JL_PORT:-8888}" tok="${JL_TOKEN:-}" old="$SVC_DIR/token"
    [[ -z "$tok" && -s "$old" ]] && tok=$(<"$old")
    [[ -n "$tok" ]] || tok=$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')
    printf '%s' "$tok" > "$SVC_DIR/token"
    echo "http://${JL_HOST:-127.0.0.1}:${port}/lab?token=${tok}" > "$SVC_DIR/url"
    echo "http://127.0.0.1:${port}/api" > "$SVC_DIR/check"
    # the token goes through the environment: arguments are visible in ps
    export JUPYTER_TOKEN="$tok"
    # with the Python of the venv, so that notebooks see the packages of both
    exec python3 -m jupyterlab --no-browser --ip "${JL_IP:-0.0.0.0}" --port "$port" \
        --ServerApp.port_retries=0 --ServerApp.root_dir="${JL_DIR:-$PWD}"
}

ready() { curl -fsS -m 2 --noproxy '*' "$(<"$SVC_DIR/check")"; }

url() { cat "$SVC_DIR/url"; }

# MCP server for the running JupyterLab, started by the agent (lab-mcp on jupyter).
# The token is read here: it is new in every sandbox and stays out of the settings.
mcp() {
    { [[ -s "$SVC_DIR/url" ]] && ready >/dev/null 2>&1; } || { echo "JupyterLab is not running: start it with jl" >&2; exit 1; }
    local check; check=$(<"$SVC_DIR/check")
    JUPYTER_TOKEN=$(<"$SVC_DIR/token") JUPYTER_URL="${check%/api}" exec jupyter-mcp-server
}

"${@:-run}"
