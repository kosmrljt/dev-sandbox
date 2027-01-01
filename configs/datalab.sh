# shellcheck shell=bash
# datalab.sh — dev-sandbox config: data lab for several agents, with Python, JupyterLab,
# a browser and windows on your desktop. A standard container: krun cannot share a desktop.
#
#   dev-sandbox --config datalab build
#   dev-sandbox --config datalab
#
#   claude | agy | codex | opencode | vibe    an agent, installed at first use (lab-agents help)
#   jl | chrome                       JupyterLab, Chromium in the background (jl url, jl stop)
#   xwin with <cmd>                   a program that needs X11, such as Java (Swing)
#   lab-mcp on browser                let the agents use the browser (lab-mcp help)
#
# WHAT YOU CAN CHANGE                 where                                     then
#   options, ports, sound             below, or in ~/.bashrc                    start
#   Fedora packages                   below: PROFILE_datalab_DNF                build
#   Python packages                   datalab_src/setup/requirements.txt        build
#                                     or in the sandbox: pip install (it stays)
#   versions of the tools             datalab_src/setup/versions.env            build
#   add an agent                      datalab_own/agents/NAME.sh                start
#   add a service, like jl            datalab_own/services/NAME.sh              start
#   your own profile, login, camera   work.example.sh
#
# datalab_own/ is yours: make it next to this file. An update never touches it, but it replaces
# datalab_src/ as a whole. A file with the same name as in datalab_src/ is used instead of it.
# Examples to copy: datalab_src/agents/claude.sh, datalab_src/services/example.sh

# ── Options: change them here, or for one start: DL_PORT=8889 dev-sandbox ... ──
# DL_* = how the sandbox is connected to your computer, LAB_* = what is in it

DL_PORT="${DL_PORT:-8888}"            # JupyterLab on 127.0.0.1 of the host; 0 = not published
DL_WAYLAND="${DL_WAYLAND:-auto}"      # windows on your desktop: auto, on, off
DL_AUDIO="${DL_AUDIO:-off}"           # sound, and with it the microphone: off, auto, on
DL_GPU="${DL_GPU:-1}"                 # Intel/AMD graphics card: 1, 0
DL_NVIDIA="${DL_NVIDIA:-0}"           # NVIDIA: 1 needs nvidia-container-toolkit on the host

# Agents: all, or only some of them: "claude vibe". No build is needed
LAB_AGENTS="${LAB_AGENTS-all}"

# Parts of the image, one file for each in datalab_src/setup/parts/. After a change: build
#   science      numpy, pandas, matplotlib ...    (requirements.txt)
#   jupyter      JupyterLab
#   browser      Chromium, and its MCP server: the agent sees and clicks pages
#   serena       MCP server: the agent searches code by symbols
#   jupyter_mcp  MCP server: the agent works in the open notebook   (off, 80 MB)
#   torch        PyTorch for the CPU                                (off, large)
LAB_PARTS="${LAB_PARTS-science jupyter browser serena}"

# ── Fedora packages, after a change: build ──

PROFILE_datalab_DNF=(
    # graphics: OpenGL, Vulkan, video decoding
    mesa-libGL mesa-libEGL mesa-dri-drivers vulkan-loader libva-utils
    # windows: Wayland, and X11 programs through xwin
    qt5-qtwayland xorg-x11-server-Xwayland openbox
    # sound
    pipewire-libs pulseaudio-libs
    # camera and video:  mpv av://v4l2:/dev/video0
    v4l-utils mpv ffmpeg-free
    # text recognition, fonts
    tesseract tesseract-langpack-eng dejavu-sans-fonts fontconfig
    # USB and serial port (devices: see work.example.sh)
    usbutils picocom minicom python3-pyserial
    dialog
)

# ── The profile ──

PROFILE_datalab_COLOR="34"            # blue prompt
PROFILE_datalab_NET_MODE="internet"   # not your local network and computer; for one session: --net open
PROFILE_datalab_SSH_PORT=0
PROFILE_datalab_USE_KRUN=false
# Increase it after a change in datalab_src/ or in the packages: an old image then gives a warning
PROFILE_datalab_IMAGE_VERSION="14-${LAB_PARTS// /+}"

# The rest (devices, windows, volumes) follows from the options above
source "$(dirname "${BASH_SOURCE[0]}")/datalab_src/profile.sh"

# ── Your own additions: here, after the line above ──

#PROFILE_datalab_PODMAN_ARGS+=(-p 127.0.0.1:8000:8000)   # a second port; any option of "podman run"
#PROFILE_datalab_VOLUMES+=(.myapp)                       # a directory in the home that must stay

ALL_PROFILES=(datalab)

# HOW IT WORKS: a file has the name of the setting of the profile that runs it
#   in datalab_src/     setting           when it runs                 to see what it did
#   profile.sh          (all of them)     every command, on the host   dev-sandbox --config datalab info
#   setup/tools.sh      TOOLS             build, once for each part    the output of build
#   root_startup.sh     ROOT_STARTUP      start, as root               ls -l /usr/local/bin /etc/bgrun
#   dev_dotfiles.sh     DEV_DOTFILES      every new shell              env
