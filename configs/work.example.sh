# work.example.sh — dev-sandbox config: your own profile on top of datalab, with camera,
# USB and its own login. It loads datalab.sh itself.
#
#   cp work.example.sh work.sh              # next to datalab.sh, then change what you want
#   dev-sandbox --config work build         # builds the image of datalab, shared by both
#   dev-sandbox --config work
#   DL_PORT=8889 dev-sandbox --config work  # next to a running datalab
#
# Own: ~/.claude (login, settings), ~/.local (agents, venv, history).
# Devices plugged in later are not visible: plug them in first, then start.
# Host: your user must be in the groups video and dialout.

# Options of datalab.sh for this profile, before the "source" line. They only change how the
# sandbox starts, so no build is needed:
#DL_PORT="${DL_PORT:-8889}"            # another port for JupyterLab
#DL_AUDIO="${DL_AUDIO:-auto}"          # sound, also gives access to the microphone
#DL_WAYLAND="${DL_WAYLAND:-off}"       # no windows on your desktop
#
# LAB_PARTS does not belong here if you also use datalab: the image is the same one for both.
# Set it for both in ~/.bashrc:  export LAB_PARTS="science jupyter browser"
source "$(dirname "${BASH_SOURCE[0]}")/datalab.sh"

PROFILE_work_FROM=datalab
PROFILE_work_DESCRIPTION="Claude Code + data lab + camera + USB"
PROFILE_work_COLOR="32"               # green prompt
PROFILE_work_VOLUMES=(
    .claude .config
    .cache@datalab                    # shared with datalab
)

# Only these agents (others: add the name here and their directory above; no build)
PROFILE_work_ENV=("${PROFILE_datalab_ENV[@]}" "LAB_AGENTS=claude")

# Keep the session of chrome (logins, cookies); delete it with: chrome clean
#PROFILE_work_ENV+=("CHROME_PROFILE=/home/dev/.config/lab-chrome")

# What is set here replaces the settings of datalab, so start from its list
PROFILE_work_PODMAN_ARGS=("${PROFILE_datalab_PODMAN_ARGS[@]}")
for _dev in /dev/video* /dev/ttyUSB* /dev/ttyACM* /dev/bus/usb; do
    [[ ! -e "$_dev" ]] || PROFILE_work_PODMAN_ARGS+=(--device "$_dev")
done

ALL_PROFILES=(work datalab)          # the first one is the default
