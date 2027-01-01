# shellcheck shell=bash
# dev_dotfiles.sh — in DEV_DOTFILES of the profile: read by every shell of dev in the sandbox

# Python venv in persistent volume, on top of the packages in the image
export VIRTUAL_ENV="$HOME/.local/venv"
[ -d "$VIRTUAL_ENV" ] || python3 -m venv --system-site-packages "$VIRTUAL_ENV"
export PATH="$VIRTUAL_ENV/bin:$PATH"

# Jupyter: keep everything under ~/.local/jupyter, do not auto-open a browser
export JUPYTER_CONFIG_DIR="$HOME/.local/jupyter"
export JUPYTER_DATA_DIR="$HOME/.local/jupyter/data"
export JUPYTER_RUNTIME_DIR="$HOME/.local/jupyter/runtime"

if [ ! -f "$JUPYTER_CONFIG_DIR/jupyter_server_config.py" ]; then
    mkdir -p "$JUPYTER_CONFIG_DIR"
    echo "c.ServerApp.open_browser = False" > "$JUPYTER_CONFIG_DIR/jupyter_server_config.py"
fi
