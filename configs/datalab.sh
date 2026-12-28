# datalab.sh — dev-sandbox config: data lab for several agents (Claude Code, agy,
# OpenCode, Mistral Vibe) with Python, JupyterLab, GPU and Wayland windows; sound is optional.
# A standard container (krun can't pass host devices/sockets).
#
#   dev-sandbox --config datalab build
#   dev-sandbox --config datalab
#   Your own profile with the same image and own volumes: work.example.sh
#
# Toggles (env; 0 disables, 1 forces; default shown):
#   DL_GPU=1        pass /dev/dri (Intel/AMD GPU: OpenGL, VA-API, Vulkan)
#   DL_NVIDIA=0     pass an NVIDIA GPU via CDI (needs nvidia-container-toolkit +
#                   `nvidia-ctk cdi generate` on the host; then DL_NVIDIA=1)
#   DL_WAYLAND=auto auto = share Wayland if available; on = require; off = never
#   DL_AUDIO=off    off = no sound; auto = share PipeWire/Pulse if available; on = require.
#                   Sharing also gives the sandbox the microphone
#   DL_PORT=8888    JupyterLab port on the host, 127.0.0.1 only; 0 = not published
#                   (a second sandbox at the same time needs another port)
#
# Host: a Wayland session (echo $WAYLAND_DISPLAY) and, for sound, PipeWire
# (the usual Fedora default). Verify audio socket:  ls "$XDG_RUNTIME_DIR"/pipewire-0
#
# In the sandbox:
#   jl | chrome      start in the background (jl url, jl log -f, jl stop, bgrun status)
#   claude | agy | opencode | vibe      installed at first use (lab-agents help);
#                    before every start: ~/.local/etc/agents/<name>.sh, yours to edit
#   xwin with <cmd>  a program that needs X11, such as Java (Swing)
#   lab-mcp          MCP servers for the agents: installed, but off until you
#                    switch them on: lab-mcp on browser
#
# Layout of ./datalab_src (next to this file; after a change run build):
#   setup/      setup-root.sh, versions.env: a change installs the tools again
#   scripts/    commands, linked to /usr/local/bin (a trailing .sh is dropped)
#   agents/     <name>.sh = how to install an agent, and what to set before it starts
#   services/   <name>.sh = a program in the background and the command <name>
#
# Python: the packages are in the image. The venv ~/.local/venv sees them, and
# "pip install" adds more to the venv, in the volume of the profile.

# ── What to install ──────────────────────────────────────────────────────────
# Agents: installed at first use into ~/.local, so every profile has its own copy and
# they update themselves. A change here needs no build. Commands: lab-agents help
# With --net locked or --allow the first use cannot download them: start once with an
# open network, or run "lab-agents install" there.
LAB_AGENTS="${LAB_AGENTS-claude agy opencode vibe}"

# Parts of the image: remove what you do not need, then build
#   science   Python packages from datalab_src/setup/requirements.txt
#   jupyter   JupyterLab
#   browser   Chromium + Chrome DevTools MCP    the agent sees and clicks pages
#   serena    Serena MCP server                 the agent searches code by symbols
# Not on by default:
#   jupyter_mcp   Jupyter MCP server, 80 MB     the agent works in the open notebook
#   torch         PyTorch + torchvision for the CPU, large
LAB_PARTS="${LAB_PARTS-science jupyter browser serena}"

DL_GPU="${DL_GPU:-1}"
DL_NVIDIA="${DL_NVIDIA:-0}"
DL_WAYLAND="${DL_WAYLAND:-auto}"
DL_AUDIO="${DL_AUDIO:-off}"
DL_PORT="${DL_PORT:-8888}"

PROFILE_datalab_DESCRIPTION="Data lab — ${LAB_AGENTS// /, } (GPU + Wayland)"
PROFILE_datalab_COLOR="34"            # blue prompt
PROFILE_datalab_USE_KRUN=false        # required — pass host GPU/sockets
PROFILE_datalab_SSH_PORT=0
PROFILE_datalab_NET_MODE="internet"    # not your local network and computer; for one session: --net open
# Increase the number after changing datalab_src or the packages below
PROFILE_datalab_IMAGE_VERSION="12-${LAB_PARTS// /+}"
# Copied into the image (/opt/ctx) at every build
PROFILE_datalab_CTX="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/datalab_src"

PROFILE_datalab_DNF=(
    # GPU userspace (Intel/AMD): OpenGL, Vulkan, VA-API video decode
    mesa-libGL mesa-libEGL mesa-dri-drivers vulkan-loader libva-utils
    # Wayland / GUI
    qt5-qtwayland
    xorg-x11-server-Xwayland openbox      # xwin: X11 programs in a window
    # Audio client libraries (apps connect to the host PipeWire/Pulse socket)
    pipewire-libs pulseaudio-libs
    # Camera: v4l2-ctl, mpv av://v4l2:/dev/video0
    v4l-utils mpv ffmpeg-free
    tesseract tesseract-langpack-eng dejavu-sans-fonts fontconfig
    dialog
    usbutils picocom minicom              # lsusb, serial terminals (see work.example.sh)
    python3-pyserial
)

PROFILE_datalab_TOOLS=(
    'curl -fsSL https://astral.sh/uv/install.sh | env UV_INSTALL_DIR=/usr/local/bin sh'
)
for _part in $LAB_AGENTS; do
    [[ -f "${PROFILE_datalab_CTX}/agents/${_part}.sh" ]] \
        || { err "datalab.sh: unknown agent '${_part}' in LAB_AGENTS (no agents/${_part}.sh)"; exit 1; }
done
for _part in $LAB_PARTS; do
    case "$_part" in
        browser) PROFILE_datalab_DNF+=(chromium) ;;
        science|torch|jupyter|serena) ;;
        jupyter_mcp) [[ " $LAB_PARTS " == *" jupyter "* ]] || { err "datalab.sh: jupyter_mcp needs jupyter in LAB_PARTS"; exit 1; } ;;
        *) err "datalab.sh: unknown part '${_part}' in LAB_PARTS (science jupyter browser serena jupyter_mcp torch)"; exit 1 ;;
    esac
    PROFILE_datalab_TOOLS+=("# ${_part}
        bash /opt/ctx/setup/setup-root.sh ${_part}")
done

PROFILE_datalab_AGENTS=()             # not in the image, see LAB_AGENTS
PROFILE_datalab_ROOT_WRAPPERS=(       # the same command as in other profiles
    'install_agent|#!/bin/bash
exec /usr/local/bin/lab-agents install_agent "$@"'
)

# Logins and settings of the agents (OpenCode keeps its login in ~/.local/share)
PROFILE_datalab_VOLUMES=(
    .claude
    .gemini        # agy
    .vibe
    .cache
    .config        # app config (XDG), also OpenCode
)

PROFILE_datalab_ENV=("LAB_AGENTS=${LAB_AGENTS}")

PROFILE_datalab_DEV_DOTFILES=("${DEFAULT_DEV_DOTFILES[@]}")
PROFILE_datalab_DEV_DOTFILES[0]+='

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
fi'

# ── Assemble podman args from the toggles ────────────────────────────────────
_dl_args=(
    #--shm-size 2g                                     # browsers / data frames like RAM
    --tmpfs /var/log:rw,size=50m,mode=1777
    --tmpfs /tmp:rw,size=400m,mode=1777
    --group-add keep-groups                           # keep host 'video'/'render' groups
)

# JupyterLab in the host browser; jl uses the same port inside
if [[ ! "$DL_PORT" =~ ^[0-9]+$ ]]; then
    err "datalab.sh: DL_PORT must be a number, not '${DL_PORT}'"; exit 1
elif [[ "$DL_PORT" != 0 ]]; then
    _dl_args+=(-p "127.0.0.1:${DL_PORT}:${DL_PORT}")
    PROFILE_datalab_ENV+=("JL_PORT=${DL_PORT}")
fi

# GPU (Intel/AMD) — the render/card nodes
if [[ "$DL_GPU" == 1 && -e /dev/dri ]]; then
    _dl_args+=(--device /dev/dri)
fi

# NVIDIA via CDI (opt-in; host must have the toolkit + a generated CDI spec)
if [[ "$DL_NVIDIA" == 1 ]]; then
    _dl_args+=(--device nvidia.com/gpu=all)
fi

# ── Wayland (share the compositor socket) ────────────────────────────────────
_wl_ok=0
if [[ -n "${WAYLAND_DISPLAY:-}" && -n "${XDG_RUNTIME_DIR:-}" \
      && -S "${XDG_RUNTIME_DIR}/${WAYLAND_DISPLAY}" ]]; then
    _wl_ok=1
fi
case "$DL_WAYLAND" in
    off) _wl_ok=0 ;;
    on)  [[ "$_wl_ok" == 1 ]] || echo "⚠ datalab: DL_WAYLAND=on but no Wayland socket found" >&2 ;;
esac
if [[ "$_wl_ok" == 1 ]]; then
    _dl_args+=(
        -e "WAYLAND_DISPLAY=${WAYLAND_DISPLAY}"
        -e "XDG_RUNTIME_DIR=/tmp/runtime-user"
        -v "${XDG_RUNTIME_DIR}/${WAYLAND_DISPLAY}:/tmp/runtime-user/${WAYLAND_DISPLAY}:ro"
        -e "MOZ_ENABLE_WAYLAND=1"
        -e "QT_QPA_PLATFORM=wayland"
        -e "GDK_BACKEND=wayland"
    )
fi

# ── Audio (share PipeWire + its Pulse-compatible socket) ─────────────────────
# Browsers use libpulse by default, so pointing PULSE_SERVER at the mounted Pulse
# socket is the most compatible; the native PipeWire socket is mounted too.
_au_ok=0
if [[ -n "${XDG_RUNTIME_DIR:-}" ]] \
   && { [[ -S "${XDG_RUNTIME_DIR}/pipewire-0" ]] || [[ -S "${XDG_RUNTIME_DIR}/pulse/native" ]]; }; then
    _au_ok=1
fi
case "$DL_AUDIO" in
    off) _au_ok=0 ;;
    on)  [[ "$_au_ok" == 1 ]] || echo "⚠ datalab: DL_AUDIO=on but no PipeWire/Pulse socket found" >&2 ;;
esac
if [[ "$_au_ok" == 1 ]]; then
    # container XDG_RUNTIME_DIR is /tmp/runtime-user (same as Wayland)
    _dl_args+=(-e "XDG_RUNTIME_DIR=/tmp/runtime-user")
    [[ -S "${XDG_RUNTIME_DIR}/pipewire-0" ]] && \
        _dl_args+=(-v "${XDG_RUNTIME_DIR}/pipewire-0:/tmp/runtime-user/pipewire-0")
    if [[ -S "${XDG_RUNTIME_DIR}/pulse/native" ]]; then
        _dl_args+=(
            -v "${XDG_RUNTIME_DIR}/pulse/native:/tmp/runtime-user/pulse/native"
            -e "PULSE_SERVER=unix:/tmp/runtime-user/pulse/native"
        )
    fi
fi

PROFILE_datalab_PODMAN_ARGS=("${_dl_args[@]}")

# runtime dir must exist, owned by dev, with the private mode sockets expect
PROFILE_datalab_ROOT_STARTUP='
mkdir -p /tmp/runtime-user/pulse
chown "${U}:${U}" /tmp/runtime-user /tmp/runtime-user/pulse 2>/dev/null || true
chmod 700 /tmp/runtime-user

# commands and services from the image
ln -sfn /opt/ctx/services /etc/bgrun
for f in /opt/ctx/scripts/*; do
    [ -f "$f" ] || continue
    [ -x "$f" ] || chmod 755 "$f"
    ln -sf "$f" "/usr/local/bin/$(basename "$f" .sh)"
done
for f in /opt/ctx/services/*.sh; do
    [ -f "$f" ] || continue
    [ -x "$f" ] || chmod 755 "$f"
    ln -sf /opt/ctx/scripts/bgrun "/usr/local/bin/$(basename "$f" .sh)"
done
# agents: /usr/local/bin comes before ~/.local/bin in PATH
for f in ${LAB_AGENTS:-}; do
    [ ! -f "/opt/ctx/agents/$f.sh" ] || ln -sf /opt/ctx/scripts/lab-agents "/usr/local/bin/$f"
done
'

ALL_PROFILES=(datalab)
