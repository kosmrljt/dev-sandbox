# shellcheck shell=bash disable=SC2034
# profile.sh — second half of datalab.sh, runs on the host: turns its options into settings of the
# profile. Nothing to change here for daily use; options and packages are in datalab.sh.

_dl_src="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_dl_own="$(dirname "$_dl_src")/datalab_own"        # yours, does not have to exist

# Copied into the image as /opt/ctx at every build
PROFILE_datalab_CTX="$_dl_src"

# NAME of every NAME.sh in these directories
_dl_names() {
    local d f
    for d in "$@"; do
        for f in "$d"/*.sh; do [[ ! -f "$f" ]] || basename "$f" .sh; done
    done | sort -u
}

# Items of a list in a file, one per line:  _dl_list agents/claude.sh DIRS  →  .claude
# In a separate bash, so that install() and before() of the file do not end up in dev-sandbox
_dl_list() {
    bash -c 'source "$1" >/dev/null 2>&1; declare -n list="$2"
             for item in "${list[@]}"; do echo "$item"; done' _ "$1" "$2"
}

# ── Agents: agents/NAME.sh, installed in the sandbox at first use ────────────

_dl_all_agents=$(_dl_names "$_dl_src/agents" "$_dl_own/agents" | paste -sd' ')
[[ "$LAB_AGENTS" != all ]] || LAB_AGENTS="$_dl_all_agents"
for _agent in $LAB_AGENTS; do
    if [[ " $_dl_all_agents " != *" $_agent "* ]]; then
        err "datalab: unknown agent '${_agent}' in LAB_AGENTS (there are: ${_dl_all_agents})"; exit 1
    fi
done
PROFILE_datalab_DESCRIPTION="Data lab — ${LAB_AGENTS// /, } (GPU + Wayland)"
PROFILE_datalab_ENV=("LAB_AGENTS=${LAB_AGENTS}")
PROFILE_datalab_AGENTS=()                          # none in the image
PROFILE_datalab_ROOT_WRAPPERS=(                    # the same command as in other profiles
    'install_agent|#!/bin/bash
exec /usr/local/bin/lab-agents install_agent "$@"'
)

# Volumes: DIRS of every agent, also of those that are switched off, so nothing is lost
PROFILE_datalab_VOLUMES=(.cache .config)
for _agent in $_dl_all_agents; do
    _file="$_dl_own/agents/$_agent.sh"
    [[ -f "$_file" ]] || _file="$_dl_src/agents/$_agent.sh"
    for _dir in $(_dl_list "$_file" DIRS); do
        if [[ " ${PROFILE_datalab_VOLUMES[*]} " != *" $_dir "* ]]; then PROFILE_datalab_VOLUMES+=("$_dir"); fi
    done
done

# ── Parts of the image: setup/parts/NAME.sh ──────────────────────────────────

PROFILE_datalab_TOOLS=(
    'curl -fsSL https://astral.sh/uv/install.sh | env UV_INSTALL_DIR=/usr/local/bin sh'
)
for _part in $LAB_PARTS; do
    _file="$_dl_src/setup/parts/$_part.sh"
    if [[ ! -f "$_file" ]]; then
        err "datalab: unknown part '${_part}' in LAB_PARTS (there are: $(_dl_names "$_dl_src/setup/parts" | paste -sd' '))"; exit 1
    fi
    for _needed in $(_dl_list "$_file" NEEDS); do
        if [[ " $LAB_PARTS " != *" $_needed "* ]]; then err "datalab: ${_part} needs ${_needed} in LAB_PARTS"; exit 1; fi
    done
    # the same package in two parts is fine: dnf installs it once
    for _package in $(_dl_list "$_file" DNF); do PROFILE_datalab_DNF+=("$_package"); done
    PROFILE_datalab_TOOLS+=("# ${_part}
        bash /opt/ctx/setup/tools.sh ${_part}")
done

# ── In the sandbox: at start as root, and in every shell ─────────────────────

PROFILE_datalab_ROOT_STARTUP='. /opt/ctx/root_startup.sh'
PROFILE_datalab_DEV_DOTFILES=("${DEFAULT_DEV_DOTFILES[@]}")
PROFILE_datalab_DEV_DOTFILES[0]+='

# Python venv and Jupyter
. /opt/ctx/dev_dotfiles.sh'

# ── Podman options: ports, devices, desktop, sound ───────────────────────────

_dl_add() { PROFILE_datalab_PODMAN_ARGS+=("$@"); }
PROFILE_datalab_PODMAN_ARGS=()
_dl_add --tmpfs "/var/log:rw,size=50m,mode=1777" --tmpfs "/tmp:rw,size=400m,mode=1777"
_dl_add --group-add keep-groups                    # your groups, such as video and render

[[ ! -d "$_dl_own" ]] || _dl_add -v "$_dl_own:/opt/own:ro"

# The port is the same inside, so the address that jl prints works on the host
if [[ ! "$DL_PORT" =~ ^[0-9]+$ ]]; then
    err "datalab: DL_PORT must be a number, not '${DL_PORT}'"; exit 1
elif [[ "$DL_PORT" != 0 ]]; then
    _dl_add -p "127.0.0.1:${DL_PORT}:${DL_PORT}"
    PROFILE_datalab_ENV+=("JL_PORT=${DL_PORT}")
fi

if [[ "$DL_GPU" == 1 && -e /dev/dri ]]; then _dl_add --device /dev/dri; fi
if [[ "$DL_NVIDIA" == 1 ]]; then _dl_add --device nvidia.com/gpu=all; fi    # host: nvidia-ctk cdi generate

# "0" or "false" must not switch the microphone on
for _option in DL_WAYLAND DL_AUDIO; do
    case "${!_option}" in
        auto|on|off) ;;
        *) err "datalab: ${_option} must be auto, on or off, not '${!_option}'"; exit 1 ;;
    esac
done

# Desktop and sound are sockets in XDG_RUNTIME_DIR of the host; the sandbox gets only these
_dl_run="${XDG_RUNTIME_DIR:-/nonexistent}"
_dl_box=/tmp/runtime-user                          # XDG_RUNTIME_DIR in the sandbox

if [[ "$DL_WAYLAND" != off && -n "${WAYLAND_DISPLAY:-}" && -S "$_dl_run/$WAYLAND_DISPLAY" ]]; then
    _dl_add -v "$_dl_run/$WAYLAND_DISPLAY:$_dl_box/$WAYLAND_DISPLAY:ro"
    _dl_add -e "XDG_RUNTIME_DIR=$_dl_box" -e "WAYLAND_DISPLAY=$WAYLAND_DISPLAY"
    _dl_add -e MOZ_ENABLE_WAYLAND=1 -e QT_QPA_PLATFORM=wayland -e GDK_BACKEND=wayland
elif [[ "$DL_WAYLAND" == on ]]; then
    warn "datalab: DL_WAYLAND=on, but no Wayland socket found"
fi

if [[ "$DL_AUDIO" != off && ( -S "$_dl_run/pipewire-0" || -S "$_dl_run/pulse/native" ) ]]; then
    _dl_add -e "XDG_RUNTIME_DIR=$_dl_box"
    [[ ! -S "$_dl_run/pipewire-0" ]] || _dl_add -v "$_dl_run/pipewire-0:$_dl_box/pipewire-0"
    if [[ -S "$_dl_run/pulse/native" ]]; then      # browsers use this one
        _dl_add -v "$_dl_run/pulse/native:$_dl_box/pulse/native"
        _dl_add -e "PULSE_SERVER=unix:$_dl_box/pulse/native"
    fi
elif [[ "$DL_AUDIO" == on ]]; then
    warn "datalab: DL_AUDIO=on, but no PipeWire or Pulse socket found"
fi

unset _agent _part _file _dir _needed _package _option
