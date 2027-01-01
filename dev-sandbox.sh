#!/usr/bin/env bash
# shellcheck disable=SC2034  # DEFAULT_* and PROFILE_* vars accessed via indirect refs (${!ref})
# shellcheck disable=SC1090  # Non-constant source is intentional (--config)
# shellcheck disable=SC2054  # Commas in tmpfs mount options are not array separators
# ═══════════════════════════════════════════════════════════════════════
#  dev-sandbox — Sandboxed AI Coding Agents with Podman & krun microVMs
# ═══════════════════════════════════════════════════════════════════════
#
#  PURPOSE
#  -------
#  Run AI coding agents (Claude Code, Antigravity, etc.) in isolated
#  containers with controlled network access. Each agent gets its own
#  profile with separate credentials, volumes, and firewall rules.
#
#  ARCHITECTURE
#  ------------
#  The script builds a two-layer image:
#
#    Base image (shared)     All common packages, tools, user setup
#         ↓
#    Profile image           Agent-specific packages, entrypoint
#         ↓
#    Runtime                 krun microVM (default) or standard container
#
#  Data persistence uses named Podman volumes:
#    - local volume:     ~/.local (pip packages, scripts, dotfiles, history)
#    - rootconf volume:  /etc/sandbox (SSH keys, startup hooks, wrappers)
#    - extra volumes:    per-profile home dirs (.claude, .cache, etc.)
#
#  PODMAN vs PODMAN + KRUN
#  -----------------------
#  Standard container (--no-krun):
#    - Shares host kernel (Linux namespaces isolation)
#    - Full networking support, nftables firewall works
#    - Lower overhead, faster startup
#    - Use for: browser testing, GUI apps, firewall-dependent workflows
#
#  krun microVM (default):
#    - Runs its own Linux kernel inside a lightweight VM
#    - Stronger isolation boundary (VM escape vs container escape)
#    - With passt networking (krun.use_passt=1): nftables works
#    - Without passt (TSI): bypasses netfilter, firewall ineffective
#    - Use for: running untrusted code
#
#  KEY PODMAN PARAMETERS USED
#  --------------------------
#  --annotation run.oci.handler=krun   Use krun microVM runtime
#  --annotation krun.ram_mib=N         VM memory limit in MiB
#  --annotation krun.cpus=N            VM CPU cores
#  --annotation krun.use_passt=1       Use passt networking (enables nftables)
#  --userns keep-id                    Map host UID to container UID 1:1
#  --security-opt label=disable        Disable SELinux labeling
#  --cap-add NET_ADMIN                 Allow firewall rules (only when needed)
#  --tmpfs /path:opts                  RAM-backed filesystem (cleared on exit)
#  -v name:/path                       Named volume (persists between runs)
#  -v /host/path:/container/path       Bind mount (project directory)
#  -p hostPort:containerPort           Port mapping (SSH server)
#  --hostname name                     Container hostname
#
#  USAGE
#  -----
#    dev-sandbox                          Default profile (claude)
#    dev-sandbox -p research              Different profile
#    dev-sandbox build -f                 Rebuild from scratch
#    dev-sandbox --allow host:1080        Firewall: only allow this destination
#    dev-sandbox --net locked             Firewall: block everything outbound
#    dev-sandbox --no-krun                Use standard container (no microVM)
#    dev-sandbox profiles                 List available profiles
#    dev-sandbox help                     Full help
#
# ═══════════════════════════════════════════════════════════════════════
set -euo pipefail

# Do not run as root — rootless podman requires a regular user
if [[ $(id -u) -eq 0 ]]; then
    echo "✗ Do not run dev-sandbox as root. Use a regular user." >&2
    exit 1
fi

# ═══════════════════════════════════════════════════════════════════════
#  COMMON CONFIGURATION
#
#  Settings that apply to ALL profiles.
#  Changes here affect the base image (rebuild required).
# ═══════════════════════════════════════════════════════════════════════

# Paths and names
SANDBOX_BASE="${HOME}/.dev-sandbox"     # Build files location
BASE_IMAGE_NAME="dev-sandbox-base"      # Base podman image name
# Default profile is the first entry in ALL_PROFILES
VERSION="1.2.1"                         # dev-sandbox version
IMAGE_VERSION=4                         # increase when a change needs new images (entrypoint, Dockerfile)
BASE_IMAGE_VERSION=1                    # increase after changing BASE_OS, BASE_DNF_PACKAGES, BASE_EXTERNAL_TOOLS

# Base OS
BASE_OS="fedora:44"

# Podman storage (empty = default ~/.local/share/containers/storage)
# Set for a different disk: PODMAN_STORAGE="/mnt/disk2/podman"
PODMAN_STORAGE="${DEV_SANDBOX_STORAGE:-}"

# ── Base image DNF packages (shared across all profiles) ──
BASE_DNF_PACKAGES=(
    # Core system
    tini
    util-linux sudo hostname procps-ng
    findutils which diffutils less man-db

    # Networking
    openssh-server openssh-clients
    curl wget nmap iputils iproute
    bind-utils                          # dig, nslookup, host
    net-tools                           # netstat, ifconfig
    nftables privoxy
    ca-certificates openssl             # TLS/HTTPS support

    # File tools
    git tar zip unzip xz gzip rsync
    vim nano tree mc fzf
    bat                                 # cat with syntax highlighting
    fd-find                             # better find
    ripgrep jq

    # Terminal
    tmux htop

    # Development
    nodejs npm
    python3 python3-pip python3-devel
    gcc gcc-c++ make cmake
    ShellCheck                          # bash script linting

    # Debugging
    strace ltrace

    # Database clients
    sqlite mycli pgcli
    mariadb postgresql

    # Shell
    fish

    # Cloud/sync
    rclone
)

# ── Base image external tools (binary, not from DNF) ──
BASE_EXTERNAL_TOOLS=(
    # DuckDB — SQL analytics on local files (pinned; v2 ships .tar.gz)
    '# DuckDB
     DUCK_VER=v2.0.1
     && DUCK_ARCH=$(uname -m | sed "s/x86_64/amd64/;s/aarch64/arm64/")
     && TMP=$(mktemp -d)
     && curl -fsSL "https://github.com/duckdb/duckdb/releases/download/${DUCK_VER}/duckdb-cli-linux-${DUCK_ARCH}.tar.gz" -o "$TMP/duckdb.tar.gz"
     && tar -xzf "$TMP/duckdb.tar.gz" -C "$TMP"
     && install -m 0755 "$(find "$TMP" -type f -name duckdb | head -n1)" /usr/local/bin/duckdb
     && rm -rf "$TMP"
     && duckdb --version'
)


# ═══════════════════════════════════════════════════════════════════════
#  PROFILE DEFAULTS
#
#  Default values for all profiles. Each profile only needs to
#  override what differs. Less repetition, easier to add new profiles.
# ═══════════════════════════════════════════════════════════════════════

DEFAULT_USE_KRUN=true                   # krun microVM (false = standard container)
DEFAULT_NET_MODE="open"                 # open, internet (no local network), filtered, locked
DEFAULT_SSH_PORT=0                      # 0 = no SSH server
DEFAULT_SSH_KEY=""                      # Path to public key
DEFAULT_RUN_PRIVOXY=false               # Privoxy HTTP proxy
DEFAULT_PRIVOXY_SOCKS="host.containers.internal:1080"
DEFAULT_RAM="${DEV_SANDBOX_RAM:-4096}"   # Override with: DEV_SANDBOX_RAM=8192 dev-sandbox
DEFAULT_CPUS="${DEV_SANDBOX_CPUS:-}"    # Empty = no limit. Override with: DEV_SANDBOX_CPUS=8 dev-sandbox
DEFAULT_CTX=""                          # Directory with files for the build, copied to /opt/ctx in the image
DEFAULT_IMAGE_VERSION=""                # Profile's own image version, increase when its image must be rebuilt
DEFAULT_COLOR="0"                       # Prompt color (0=default, 32=green, 31=red, 33=yellow, 34=blue)
DEFAULT_ENV=()                          # Extra env vars set in container (KEY=VALUE)
DEFAULT_ENV_PASS=()                     # Env vars passed through from host (KEY only, no values in script)
DEFAULT_VOLUMES=(.cache)                # ~/.dir as volumes; .dir@name = shared volume name-sandbox-dir
DEFAULT_PODMAN_ARGS=(
    --tmpfs /var/log:rw,size=50m,mode=1777
    --tmpfs /tmp:rw,size=400m,mode=1777
)
DEFAULT_ROOT_STARTUP=''
DEFAULT_ROOT_WRAPPERS=()
DEFAULT_DEV_DOTFILES=(
    'bashrc.local|# Your personal shell settings (persist in the .local volume).
# Sandbox environment and colored prompt come from /etc/profile.d/zz-sandbox.sh

# Persistent history (stored in local volume)
export HISTFILE="$HOME/.local/etc/.bash_history"
export HISTSIZE=10000
export HISTFILESIZE=20000

# npm global packages in persistent volume (no sudo needed)
npm config set prefix ~/.local 2>/dev/null

# Aliases
alias ll="ls -la"
alias la="ls -A"
alias ..="cd .."
alias ...="cd ../.."

# tmux with custom config
alias tmux="tmux -f ~/.local/etc/tmux.conf"

# Project-specific shell settings (also for SSH sessions)
if [ -n "${SANDBOX_PROJECT_DIR:-}" ] && [ -f "${SANDBOX_PROJECT_DIR}/.dev-sandbox/bashrc" ]; then
    source "${SANDBOX_PROJECT_DIR}/.dev-sandbox/bashrc"
fi
'
    'tmux.conf|# --- Minimal status bar ---
set -g status-style "bg=default,fg=colour8"
set -g status-left "#[fg=colour4]#S "
set -g status-right "#[fg=colour8]%H:%M"
set -g status-left-length 20
setw -g window-status-current-style "fg=colour2"
setw -g window-status-style "fg=colour8"
# --- Mouse support, scrollback history & numbering ---
set -g mouse on
set -g history-limit 50000
set -g base-index 1
setw -g pane-base-index 1
set -g renumber-windows on
# --- Responsiveness & 24-bit TrueColor ---
set -sg escape-time 10
set -g default-terminal "tmux-256color"
set -ag terminal-overrides ",xterm-256color:RGB"
# --- Open a floating terminal popup with Ctrl + b + p
bind p display-popup -E -w 80% -h 80%
'
)


# ═══════════════════════════════════════════════════════════════════════
#  PROFILES
#
#  Each profile only defines what differs from defaults above.
#  New profile: add overrides and the name to ALL_PROFILES.
#  PROFILE_<name>_FROM=<other>: image and settings of <other>, own volumes.
#
#  All DEFAULT_* variables can be overridden per profile with
#  PROFILE_<name>_<variable>. CLI flags override both.
# ═══════════════════════════════════════════════════════════════════════


# ─── Claude (default) ─────────────────────────────────────────────────

PROFILE_claude_DESCRIPTION="Claude Code — production agent"
PROFILE_claude_COLOR="32"               # Green prompt — trusted agent
#PROFILE_claude_SSH_PORT=2228
PROFILE_claude_AGENTS=(
    'curl -fsSL https://claude.ai/install.sh | bash'
)
PROFILE_claude_VOLUMES=(
    .claude       # Claude credentials and settings
    .cache        # npm/pip cache
)

# Claude-specific startup: restore config from backup
PROFILE_claude_ROOT_STARTUP='
cfg="${CLAUDE_CONFIG_DIR}/.claude.json"
backupdir="${CLAUDE_CONFIG_DIR}/backups"
rootbackup="/etc/sandbox/claude-config-backup.json"

if [ ! -f "$cfg" ]; then
    if [ -d "$backupdir" ]; then
        latest=$(ls -t "$backupdir"/.claude.json.backup.* 2>/dev/null | head -1)
        if [ -n "$latest" ]; then
            runuser -u "${U}" -- cp "$latest" "$cfg"
            echo "▶ Config restored from Claude backup"
        fi
    fi
    if [ ! -f "$cfg" ] && [ -f "$rootbackup" ]; then
        runuser -u "${U}" -- tee "$cfg" < "$rootbackup" >/dev/null
        echo "▶ Config restored from rootconf backup"
    fi
fi
# read as dev: $cfg can be a link to a file that only root may read
if runuser -u "${U}" -- cat "$cfg" > "$rootbackup.tmp" 2>/dev/null; then
    mv "$rootbackup.tmp" "$rootbackup"
fi
rm -f "$rootbackup.tmp"
'

# Claude wrapper — checks config before starting
PROFILE_claude_ROOT_WRAPPERS=(
    'claude|#!/bin/bash
CFGDIR="${CLAUDE_CONFIG_DIR:-${HOME}/.claude}"
CFG="${CFGDIR}/.claude.json"
BACKUPDIR="${CFGDIR}/backups"
if [ ! -f "$CFG" ] && [ -d "$BACKUPDIR" ]; then
    latest=$(ls -t "$BACKUPDIR"/.claude.json.backup.* 2>/dev/null | head -1)
    if [ -n "$latest" ]; then
        cp "$latest" "$CFG"
        echo "▶ Config restored from backup"
    fi
fi
# Check both possible install locations
if [ -x "${HOME}/.local/bin/claude" ]; then
    exec "${HOME}/.local/bin/claude" "$@"
elif [ -x "${HOME}/.claude/bin/claude" ]; then
    exec "${HOME}/.claude/bin/claude" "$@"
else
    echo "✗ Claude not found. Run: curl -fsSL https://claude.ai/install.sh | bash"
    exit 1
fi'
)



# ─── Agy (Antigravity only) ───────────────────────────────────────────

PROFILE_agy_DESCRIPTION="Antigravity sandbox — Google AI agent"
PROFILE_agy_COLOR="33"                  # Yellow prompt
PROFILE_agy_SSH_PORT=2230
PROFILE_agy_AGENTS=(
    'curl -fsSL https://antigravity.google/cli/install.sh | bash'
)
PROFILE_agy_VOLUMES=(
    .gemini       # Antigravity credentials
    .cache
    .config       # XDG config
)


# ─── Research (experimentation) ───────────────────────────────────────

PROFILE_research_DESCRIPTION="Research sandbox — untrusted agents"
PROFILE_research_COLOR="31"             # Red prompt — untrusted
PROFILE_research_USE_KRUN=true          # VM isolation
PROFILE_research_SSH_PORT=0             # No SSH
PROFILE_research_RUN_PRIVOXY=true
PROFILE_research_NET_MODE="filtered"   # Only the SOCKS proxy is reachable (add more with --allow)
PROFILE_research_AGENTS=(
    # Uncomment or add as needed
    # 'pip install --user aider-chat'
    # 'pip install --user open-interpreter'
)
PROFILE_research_DNF=(
)
PROFILE_research_VOLUMES=(
    .cache        # Shared cache
    .config       # XDG config
)
PROFILE_research_PODMAN_ARGS=(
    --shm-size 2g
    --tmpfs /var/log:rw,size=50m,mode=1777
    --tmpfs /tmp:rw,size=400m,mode=1777
)


# ─── VNC GUI (graphical applications) ─────────────────────────────────

PROFILE_vncgui_DESCRIPTION="GUI sandbox — VNC + XFCE for graphical apps"
PROFILE_vncgui_COLOR="35"               # Purple prompt
PROFILE_vncgui_USE_KRUN=false           # Standard container; --krun works too
PROFILE_vncgui_SSH_PORT=2231
PROFILE_vncgui_DNF=(
    tigervnc-server
    xfdesktop xfconf xfce4-settings
    xfce4-session xfce4-panel xfwm4 xfce4-terminal thunar mousepad
    dejavu-sans-fonts dejavu-serif-fonts
    dbus-x11 xorg-x11-xinit
    java-latest-openjdk
    firefox
)
PROFILE_vncgui_VOLUMES=(
    .cache
    .config       # XFCE settings persist
    .vnc          # VNC password and config
)
PROFILE_vncgui_PODMAN_ARGS=(
    --shm-size 2g
    -p 127.0.0.1:5901:5901
    --tmpfs /var/log:rw,size=50m,mode=1777
    --tmpfs /tmp:rw,size=200m,mode=1777
)
PROFILE_vncgui_AGENTS=()
PROFILE_vncgui_ENV=(
    "DISPLAY=:1"
)
PROFILE_vncgui_ROOT_STARTUP='
U=dev

# 1. Prepare X11 socket directory as root (fixes _XSERVTransmkdir error and window opening issues)
rm -f /tmp/.X1-lock /tmp/.X11-unix/X1
mkdir -p /tmp/.X11-unix /var/run/dbus
chmod 1777 /tmp/.X11-unix

# Start system D-Bus if available so desktop apps and Thunar do not hang waiting for it
if command -v dbus-daemon >/dev/null 2>&1; then
    dbus-uuidgen --ensure 2>/dev/null || true
    dbus-daemon --system --fork 2>/dev/null || true
fi

# 2. Setup user directories
runuser -u "${U}" -- mkdir -p "/home/${U}/.vnc"
runuser -u "${U}" -- mkdir -p "/home/${U}/.config/xfce4/xfconf/xfce-perchannel-xml"
runuser -u "${U}" -- mkdir -p "/home/${U}/.config/autostart"

# VNC password: SANDBOX_VNC_PASS if set (e.g. --env SANDBOX_VNC_PASS=…),
# otherwise "sandbox" (port is published on 127.0.0.1 only). Max. 8 characters.
# Written as dev: ~/.vnc is a dev volume (never let root follow a symlink there).
echo "${SANDBOX_VNC_PASS:-sandbox}" | vncpasswd -f | runuser -u "${U}" -- sh -c "cat > \"/home/${U}/.vnc/passwd\" && chmod 600 \"/home/${U}/.vnc/passwd\""

# 3. Disable compositing and enable outline dragging/resizing directly via XML
# Note: Using <<"XML" instead of single quotes so we do not break the outer single-quoted variable!
runuser -u "${U}" -- tee "/home/${U}/.config/xfce4/xfconf/xfce-perchannel-xml/xfwm4.xml" >/dev/null <<"XML"
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfwm4" version="1.0">
  <property name="general" type="empty">
    <property name="use_compositing" type="bool" value="false"/>
    <property name="box_move" type="bool" value="true"/>
    <property name="box_resize" type="bool" value="true"/>
  </property>
</channel>
XML

# 4. Prevent PolicyKit agents from autostarting
runuser -u "${U}" -- tee "/home/${U}/.config/autostart/xfce-polkit.desktop" >/dev/null <<"AUTOSTART"
[Desktop Entry]
Hidden=true
AUTOSTART

# 5. Create the VNC xstartup script
# Note: Using <<"XSTARTUP" and escaping \$ so variables evaluate at VNC runtime as user dev, NOT now as root!
runuser -u "${U}" -- tee "/home/${U}/.vnc/xstartup" >/dev/null <<"XSTARTUP"
#!/bin/sh
unset SESSION_MANAGER
unset DBUS_SESSION_BUS_ADDRESS
export DISPLAY=:1
export XDG_SESSION_TYPE=x11
export XDG_CURRENT_DESKTOP=XFCE
export XDG_RUNTIME_DIR="/tmp/runtime-$(id -u)"
mkdir -p "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"

# Start an isolated D-Bus session bus for the VNC user
if command -v dbus-launch >/dev/null 2>&1; then
    eval $(dbus-launch --sh-syntax)
    export DBUS_SESSION_BUS_ADDRESS
    export DBUS_SESSION_BUS_PID
fi

# 1st: Start window manager first and wait briefly so it registers _NET_WORKAREA
xfwm4 --compositor=off --sm-client-disable &
sleep 1

# 2nd: Start settings daemon
xfsettingsd --replace --sm-client-disable &

# 3rd: Start desktop and panel after window manager is ready
xfdesktop --sm-client-disable &
xfce4-panel --sm-client-disable &
thunar --daemon &

# Keep xstartup running
wait
XSTARTUP

# Pre-create .Xauthority so xauth does not complain that the file is missing
touch "/home/${U}/.Xauthority"

# Set executable permissions and fix ownership (including .Xauthority)
runuser -u "${U}" -- chmod +x "/home/${U}/.vnc/xstartup"
chown -R "${U}:${U}" "/home/${U}/.vnc" "/home/${U}/.config" "/home/${U}/.Xauthority"

# Launch TigerVNC and silence the deprecated wrapper warning + stdout noise
if su - "${U}" -c "vncserver :1 -geometry 1920x1080 -depth 24 -localhost no >/dev/null 2>&1"; then
    echo "▶ VNC server started on :5901 (connect 127.0.0.1:5901)"
else
    echo "⚠ VNC server failed to start — see ~/.vnc/*.log"
fi

'

# ─── Profile registry ─────────────────────────────────────────────────
ALL_PROFILES=(claude agy research vncgui)


# ═══════════════════════════════════════════════════════════════════════
#  INTERNAL — Helper functions
#  Color output, profile variable resolution, podman wrapper
# ═══════════════════════════════════════════════════════════════════════

RED=$'\033[0;31m'; GREEN=$'\033[0;32m'
YELLOW=$'\033[1;33m'; CYAN=$'\033[0;36m'; NC=$'\033[0m'
info()  { echo -e "${CYAN}▶${NC} $*"; }
ok()    { echo -e "${GREEN}✓${NC} $*"; }
warn()  { echo -e "${YELLOW}⚠${NC} $*"; }
err()   { echo -e "${RED}✗${NC} $*" >&2; }

# Podman global flags (custom storage path)
PODMAN_GLOBAL_FLAGS=()
if [[ -n "$PODMAN_STORAGE" ]]; then
    PODMAN_GLOBAL_FLAGS=(--root "$PODMAN_STORAGE" --storage-driver overlay)
fi

# Podman wrapper with global flags
pcmd() {
    #debug only
    #echo podman "${PODMAN_GLOBAL_FLAGS[@]}" "$@"
    podman "${PODMAN_GLOBAL_FLAGS[@]}" "$@"
}

# krun on/off for a profile: --krun/--no-krun > PROFILE_<p>_USE_KRUN > DEFAULT_USE_KRUN
effective_krun() {
    local v
    if [[ -n "${KRUN_CLI_SET:-}" ]]; then
        echo "$USE_KRUN"
        return
    fi
    v=$(get_profile_var "$1" USE_KRUN)
    echo "${v:-$USE_KRUN}"
}

# Name of the variable that holds a setting: the profile's own, that of its FROM, the default
setting_name() {   # PROFILE VAR
    local from; from=$(profile_image_owner "$1")
    if   declare -p "PROFILE_$1_$2"      &>/dev/null; then echo "PROFILE_$1_$2"
    elif declare -p "PROFILE_${from}_$2" &>/dev/null; then echo "PROFILE_${from}_$2"
    else echo "DEFAULT_$2"
    fi
}

get_profile_var() {   # PROFILE VAR
    local ref; ref=$(setting_name "$1" "$2")
    echo "${!ref:-}"
}

# Read a profile array into TARGET (an array of the caller)
get_profile_array_ref() {   # PROFILE VAR TARGET
    local ref; ref=$(setting_name "$1" "$2")
    if declare -p "$ref" &>/dev/null; then
        eval "$3=(\"\${${ref}[@]}\")"
    else
        eval "$3=()"
    fi
}

# Derive names from profile
profile_image_owner()        { local from="PROFILE_${1}_FROM"; echo "${!from:-$1}"; }   # FROM = use that profile's image
profile_image()      { echo "$(profile_image_owner "$1")-sandbox-image"; }
from_note()          { [[ "$(profile_image_owner "$1")" == "$1" ]] || echo " (from $(profile_image_owner "$1"))"; }
profile_home()       { echo "${SANDBOX_BASE}/${1}"; }
profile_vol_local()    {   # ~/.local: the profile's own, or shared with ".local@owner" in VOLUMES
    local vols v
    get_profile_array_ref "$1" VOLUMES vols
    for v in "${vols[@]}"; do
        [[ "$v" != .local@* ]] || { profile_vol "$1" "$v"; return; }
    done
    echo "${1}-sandbox-local"
}
profile_vol_rootconf()   { echo "${1}-sandbox-rootconf"; }
profile_vol()        {   # PROFILE DIR[@OWNER] (.cache@shared = volume shared-sandbox-cache)
    local dir="${2%@*}" owner="$1"
    [[ "$2" != *@* ]] || owner="${2##*@}"
    echo "${owner}-sandbox-${dir#.}"
}

# ═══════════════════════════════════════════════════════════════════════
#  INTERNAL — Prerequisites check
# ═══════════════════════════════════════════════════════════════════════

check_prereqs() {
    local missing=0

    if ! command -v podman &>/dev/null; then
        err "podman not installed"
        err "  Fedora/RHEL: sudo dnf install podman"
        err "  Ubuntu/Debian: sudo apt install podman"
        missing=1
    else
        # Check podman version >= 4.0
        local podman_ver
        podman_ver=$(podman --version 2>/dev/null | grep -oP '\d+\.\d+' | head -1)
        local podman_major="${podman_ver%%.*}"
        if [[ "${podman_major:-0}" -lt 4 ]]; then
            err "podman ${podman_ver} too old — requires 4.0+"
            missing=1
        fi
    fi

    if ! command -v crun &>/dev/null; then
        err "crun not installed"
        err "  Fedora/RHEL: sudo dnf install crun"
        err "  Ubuntu/Debian: sudo apt install crun"
        missing=1
    fi

    if [[ "$(effective_krun "$PROFILE")" == "true" ]]; then
        if crun --version 2>/dev/null | grep -c '+LIBKRUN' >/dev/null; then
            ok "crun + libkrun"
        else
            err "crun-krun not installed: sudo dnf install crun-krun (or use --no-krun)"
            missing=1
        fi
        # crun can be built with krun support while the library itself is missing
        # grep -c reads all input: with -q, ldconfig would get SIGPIPE and pipefail
        # would report a false "not found"
        if ! ldconfig -p 2>/dev/null | grep -c 'libkrun\.so\.1' >/dev/null; then
            err "libkrun not found: sudo dnf install libkrun (or use --no-krun)"
            missing=1
        fi
        # passt: krun networking (without it only --tsi would work)
        if ! command -v passt &>/dev/null; then
            err "passt not installed: sudo dnf install passt (or use --no-krun)"
            missing=1
        fi

        local ver="0.0"
        if command -v rpm &>/dev/null && rpm -q libkrun &>/dev/null; then
            ver=$(rpm -q --qf '%{VERSION}' libkrun 2>/dev/null || echo "0.0")
        fi
        local major minor
        major=$(echo "$ver" | cut -d. -f1)
        minor=$(echo "$ver" | cut -d. -f2)
        if [[ "$major" -lt 1 ]] || { [[ "$major" -eq 1 ]] && [[ "$minor" -lt 8 ]]; }; then
            warn "libkrun $ver — recommended >= 1.8: sudo dnf update libkrun"
        fi
    fi

    if [[ $missing -ne 0 ]]; then
        err "Missing prerequisites."
        exit 1
    fi
}

# A typo in a profile must not silently weaken the sandbox
check_profile_settings() {
    local var val
    for var in NET_MODE USE_KRUN RUN_PRIVOXY; do
        val=$(get_profile_var "$1" "$var")
        [[ "${var}=${val}" =~ ^(NET_MODE=(open|internet|filtered|locked)?|(USE_KRUN|RUN_PRIVOXY)=(true|false)?)$ ]] && continue
        err "Invalid ${var} '${val}' in profile '$1' (NET_MODE: open, internet, filtered, locked; others: true, false)"
        exit 1
    done
}

# FROM and VOLUMES of all profiles: a typo must not give an empty or a shared sandbox
check_profile_definitions() {
    local p from var v vols msg re='^\.?[A-Za-z0-9][A-Za-z0-9_.-]*(@[A-Za-z0-9][A-Za-z0-9_.-]*)?$'
    for p in "${ALL_PROFILES[@]}"; do
        msg="" from="PROFILE_${p}_FROM"; from="${!from:-}"
        if [[ -n "$from" ]]; then
            var="PROFILE_${from}_FROM"
            if [[ -z "$(compgen -v "PROFILE_${from}_")" ]]; then
                msg="FROM: no profile '${from}' (a typo, or its --config is not loaded)"
            elif [[ -n "${!var:-}" ]]; then
                msg="FROM: '${from}' has no image of its own, use FROM=${!var}"
            fi
            for v in DNF TOOLS AGENTS CTX IMAGE_VERSION ROOT_STARTUP ROOT_WRAPPERS DEV_DOTFILES; do
                [[ -n "$msg" ]] || ! declare -p "PROFILE_${p}_${v}" &>/dev/null \
                    || msg="${v} has no effect: the image is from '${from}', set it there"
            done
        fi
        if [[ -z "$msg" ]]; then
            get_profile_array_ref "$p" VOLUMES vols
            for v in "${vols[@]}"; do      # rootconf is never shared, .local only with the same image
                if [[ "$v" == .local@* && "$v" =~ $re ]]; then
                    [[ "$(profile_image_owner "${v#*@}")" == "$(profile_image_owner "$p")" ]] \
                        || msg="VOLUMES: '${v}' needs a profile with the same image"
                    continue
                fi
                [[ -z "$v" ]] || [[ "$v" =~ $re && ! "$v" =~ ^\.?(local|rootconf)(@|$) ]] \
                    || msg="VOLUMES: invalid '${v}' (use .dir or .dir@name)"
            done
        fi
        [[ -z "$msg" ]] || { err "Profile '${p}': ${msg}"; exit 1; }
    done
}

# crun before 1.27.1 ignores krun.use_passt → TSI, firewall has no effect
check_krun_runtime() {   # NET_MODE USES_PASST(true|false)
    local runtime out
    runtime=$(pcmd info --format '{{.Host.OCIRuntime.Path}}' 2>/dev/null) || true
    out=$("${runtime:=crun}" --version 2>/dev/null) || true
    if ! [[ "$out" =~ ^crun\ version\ ([0-9.]*).*\+LIBKRUN ]]; then
        err "Podman runtime '${runtime}' is not crun with libkrun — install crun-krun or use --no-krun (weaker isolation)"
        exit 1
    fi
    local ver="${BASH_REMATCH[1]}"
    if [[ "$2" != true ]] || printf '%s\n' 1.27.1 "$ver" | sort -VC; then
        return 0
    fi
    if [[ "$1" != open ]]; then
        err "Network '$1' cannot be enforced: crun ${ver} has no passt support for krun — update to 1.27.1+ or use --no-krun"
        exit 1
    fi
    warn "crun ${ver} has no passt support for krun (needs 1.27.1+) — --allow and --net locked will not work"
}

# ═══════════════════════════════════════════════════════════════════════
#  INTERNAL — Scaffold (generate build files from config)
#  Creates Dockerfile and entrypoint.sh in ~/.dev-sandbox/<profile>/
# ═══════════════════════════════════════════════════════════════════════

# Install command without comments, on one line
one_line() { sed -E 's/(^|[[:space:]])#.*$//' <<< "$1" | tr '\n' ' ' | sed 's/  */ /g; s/^ //; s/ $//'; }

# Dockerfile RUN lines for install commands; a first line "# Name" is shown in the build
run_lines() {   # KIND COMMANDS...
    # Cleaned up in the same step: a file deleted in a later one still takes space in the
    # image. A trap, so that it works after any command and keeps its exit code.
    local clean="trap 'rm -rf /tmp/* /tmp/.[!.]* ~/.npm/_cacache ~/.npm/_logs ~/.cache/pip ~/.cache/uv 2>/dev/null' EXIT"
    local kind="$1" item cmd name
    for item in "${@:2}"; do
        cmd=$(one_line "$item")
        [[ -n "$cmd" ]] || continue
        name="..."
        [[ "$item" =~ ^[[:space:]]*#\ *([A-Za-z0-9\ ._+-]+) ]] && name="${BASH_REMATCH[1]} ..."
        echo "RUN ${clean}; (set -o pipefail) 2>/dev/null && set -o pipefail; echo \"▶ Installing ${kind} ${name}\" && ${cmd}"
    done
}

scaffold_base() {
    local base_home="${SANDBOX_BASE}/base"
    mkdir -p "$base_home"

    info "Generating base Dockerfile ..."

    local packages_joined
    packages_joined=$(printf '%s ' "${BASE_DNF_PACKAGES[@]}")

    local external_runs
    external_runs=$(run_lines "external tool" "${BASE_EXTERNAL_TOOLS[@]}")

    cat > "${base_home}/Dockerfile" << DEOF
FROM ${BASE_OS}

ARG HOST_UID=1000
ARG HOST_GID=1000

RUN echo "▶ Creating dev user ..." && \\
    groupadd -g \${HOST_GID} dev 2>/dev/null || true && \\
    useradd -u \${HOST_UID} -g \${HOST_GID} -m -s /bin/bash dev 2>/dev/null || true

RUN echo "▶ Installing system packages (this may take a few minutes) ..." && \\
    dnf install -y --setopt=max_parallel_downloads=10 \\
        ${packages_joined} \\
    && dnf clean all && \\
    echo "✓ System packages installed"

${external_runs}
RUN echo "▶ Configuring sudo and SSH ..." && \\
    printf 'dev ALL=(ALL) ALL\\nDefaults:dev timestamp_timeout=0\\n' > /etc/sudoers.d/dev

RUN mkdir -p /var/run/sshd && \\
    sed -i 's/#PermitRootLogin.*/PermitRootLogin no/' /etc/ssh/sshd_config && \\
    sed -i 's/#PasswordAuthentication.*/PasswordAuthentication yes/' /etc/ssh/sshd_config && \\
    echo 'AllowUsers dev' >> /etc/ssh/sshd_config

RUN echo 'mesg n 2>/dev/null || true' >> /home/dev/.bashrc
RUN echo '[ -f ~/.local/etc/bashrc.local ] && . ~/.local/etc/bashrc.local' >> /home/dev/.bashrc

USER dev
RUN mkdir -p /home/dev/.local/lib /home/dev/.local/bin
USER root

WORKDIR /app
DEOF

    ok "Base Dockerfile: ${base_home}/"
}

scaffold_profile() {
    local profile="$1"
    local phome
    phome=$(profile_home "$profile")
    mkdir -p "$phome"

    info "Generating profile '${profile}' ..."

    generate_profile_dockerfile "$profile"
    generate_entrypoint "$profile"

    ok "Profile '${profile}': ${phome}/"
}

generate_profile_dockerfile() {
    local profile="$1"
    local phome
    phome=$(profile_home "$profile")

    # The profile's own files: a fresh copy for every build
    # (a part "setup/" goes in before TOOLS, the rest last: changing it repeats nothing)
    local ctx_first="" ctx_last="" ctx_src
    ctx_src=$(get_profile_var "$profile" CTX)
    if [[ -n "$ctx_src" ]]; then
        [[ -d "$ctx_src" ]] || { err "PROFILE_${profile}_CTX is not a directory: ${ctx_src}"; exit 1; }
        rm -rf "${phome}/ctx" "${phome}/ctx-setup"
        cp -a "$ctx_src" "${phome}/ctx"
        chmod -R u+rwX,a+rX "${phome}/ctx"
    fi
    if [[ -n "$ctx_src" && -d "${phome}/ctx/setup" ]]; then
        mv "${phome}/ctx/setup" "${phome}/ctx-setup"
        ctx_first="COPY ctx-setup /opt/ctx/setup"
        ctx_last="COPY ctx /opt/ctx"
    elif [[ -d "${phome}/ctx" ]]; then
        ctx_first="COPY ctx /opt/ctx"
    fi

    local extra_dnf=()
    get_profile_array_ref "$profile" DNF extra_dnf
    local dnf_line=""
    if [[ ${#extra_dnf[@]} -gt 0 ]] && [[ -n "${extra_dnf[0]:-}" ]]; then
        local pkgs
        pkgs=$(printf '%s ' "${extra_dnf[@]}")
        dnf_line="RUN echo \"▶ Installing profile packages ...\" && dnf install -y --setopt=max_parallel_downloads=10 ${pkgs} && dnf clean all && echo \"✓ Profile packages installed\""
    fi

    local extra_tools=()
    get_profile_array_ref "$profile" TOOLS extra_tools
    local tools_runs
    tools_runs=$(run_lines "tool" "${extra_tools[@]}")

    local agents=()
    get_profile_array_ref "$profile" AGENTS agents
    local agent_runs
    agent_runs=$(run_lines "agent" "${agents[@]}")

    cat > "${phome}/Dockerfile" << DEOF
FROM ${BASE_IMAGE_NAME}:latest

${dnf_line}

${ctx_first}

${tools_runs}
USER dev
${agent_runs}
USER root

${ctx_last}

COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

ENTRYPOINT ["/usr/bin/tini", "-s", "-g", "--", "/entrypoint.sh"]

CMD ["/bin/bash"]
DEOF
}

generate_entrypoint() {
    local profile="$1"
    local phome
    phome=$(profile_home "$profile")

    local startup_content
    startup_content=$(get_profile_var "$profile" ROOT_STARTUP)

    local wrappers=()
    get_profile_array_ref "$profile" ROOT_WRAPPERS wrappers

    local wrapper_init_block=""
    for entry in "${wrappers[@]}"; do
        if [[ -n "$entry" ]]; then
            local wname="${entry%%|*}"
            local wbody="${entry#*|}"
            wrapper_init_block="${wrapper_init_block}
    managed_write \"\${ROOTCONF}/wrappers/${wname}\" 0755 << 'WRAPEOF'
${wbody}
WRAPEOF"
        fi
    done

    # install_agent wrapper — generated from AGENTS so you can (re)install the
    # agent manually inside the sandbox (runs as dev, into ~/.local; persists).
    local agents=()
    get_profile_array_ref "$profile" AGENTS agents
    local agent_cmds=""
    for a in "${agents[@]}"; do
        local clean
        clean=$(one_line "$a")
        [[ -n "$clean" ]] && agent_cmds="${agent_cmds}${clean}
"
    done
    local agent_wrapper_block=""
    if [[ -n "$agent_cmds" ]]; then
        agent_wrapper_block="
    managed_write \"\${ROOTCONF}/wrappers/install_agent\" 0755 << 'IAEOF'
#!/bin/bash
set -eo pipefail
echo \"▶ Installing/updating agent(s) ...\"
${agent_cmds}echo \"✓ install_agent done — restart the agent if it was running.\"
IAEOF"
    fi

    local dotfiles=()
    get_profile_array_ref "$profile" DEV_DOTFILES dotfiles

    local dotfiles_init_block=""
    for entry in "${dotfiles[@]}"; do
        if [[ -n "$entry" ]]; then
            local dname="${entry%%|*}"
            local dbody="${entry#*|}"
            dotfiles_init_block="${dotfiles_init_block}
        if [ ! -f \"\${H}/.local/etc/${dname}\" ]; then
            if runuser -u \"\${U}\" -- sh -c 'cat > \"\$1\"' sh \"\${H}/.local/etc/${dname}\" << 'DOTEOF'
${dbody}
DOTEOF
            then echo \"▶ Generated dotfile: ${dname}\"; fi
        fi"
        fi
    done

    cat > "${phome}/entrypoint.sh" << EEOF
#!/bin/bash
set -e

U="dev"
H="/home/\${U}"
ROOTCONF="/etc/sandbox"

export HOME="\${H}"
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:\${H}/.local/bin:\${H}/.claude/bin"
export TERM="\${TERM:-xterm-256color}"
export COLORTERM="\${COLORTERM:-truecolor}"
export CLAUDE_CONFIG_DIR="\${H}/.claude"
export PYTHONUSERBASE="\${H}/.local"
export LANG="en_US.UTF-8"

cleanup() { sync 2>/dev/null || true; }
trap cleanup EXIT INT TERM

if [ "\$(id -un)" = "root" ]; then

    # ── 1. Set sudo password from host-provided hash ──
    if [ -n "\${SANDBOX_SUDO_HASH:-}" ]; then
        usermod -p "\${SANDBOX_SUDO_HASH}" "\${U}"
        unset SANDBOX_SUDO_HASH
    fi

    # ── 2. Fix volume ownership ──
    for d in "\${H}"/.*/; do
        dir_name=\$(basename "\$d")
        if [ "\$dir_name" = "." ] || [ "\$dir_name" = ".." ]; then
            continue
        fi
        [ -L "\${d%/}" ] && continue    # never follow a symlink as root
        if [ -d "\$d" ] && [ "\$(stat -c '%U' "\$d" 2>/dev/null)" != "\${U}" ]; then
            echo "▶ Fixing ownership: \$d → \${U}"
            chown -h "\${U}:\${U}" "\${d%/}" 2>/dev/null || true
        fi
    done

    # ── 3. Root config (generated files, kept like RPM/dpkg config files) ──
    # startup.sh, wrappers and the Privoxy base config live in the rootconf
    # volume so you can edit them. The checksum of the last generated version
    # is kept next to each file (.<name>.sha256):
    #   - missing                → created
    #   - unchanged since then   → updated to the new version
    #   - changed by you         → kept; the new version is written as <name>.new
    #   - from dev-sandbox ≤1.1.3 (no checksum) → copy kept as <name>.bak, updated
    managed_write() {   # managed_write PATH MODE  (content on stdin)
        _mw_sum="\$(dirname "\$1")/.\$(basename "\$1").sha256"
        _mw_new=\$(mktemp)
        cat > "\$_mw_new"
        _mw_newsum=\$(sha256sum < "\$_mw_new" | cut -d' ' -f1)
        _mw_untouched=false
        _mw_legacy=false
        if [ -f "\$1" ]; then
            if [ -f "\$_mw_sum" ]; then
                [ "\$(sha256sum < "\$1" | cut -d' ' -f1)" = "\$(cat "\$_mw_sum")" ] && _mw_untouched=true
            elif grep -q '^# dev-sandbox: managed file' "\$1"; then
                _mw_untouched=true      # written by 1.1.4-dev (rewritten every start)
            else
                _mw_untouched=true      # written by ≤1.1.3 (no checksum): update,
                _mw_legacy=true         # but keep the old file as <name>.bak
            fi
        fi
        if [ -f "\$1" ] && cmp -s "\$_mw_new" "\$1"; then
            echo "\$_mw_newsum" > "\$_mw_sum"      # already the current version
            rm -f "\$1.new"
        elif [ ! -f "\$1" ] || [ "\$_mw_untouched" = true ]; then
            if ! cmp -s "\$_mw_new" "\$1"; then
                if [ "\$_mw_legacy" = true ]; then
                    cp -p "\$1" "\$1.bak"
                    echo "▶ Updated \$1 — previous version (older dev-sandbox) saved as \$(basename "\$1").bak"
                elif [ -f "\$1" ]; then
                    echo "▶ Updated \$1"
                fi
                cat "\$_mw_new" > "\$1"
            fi
            chmod "\$2" "\$1"
            echo "\$_mw_newsum" > "\$_mw_sum"
            rm -f "\$1.new"
        elif ! cmp -s "\$_mw_new" "\$1" && ! cmp -s "\$_mw_new" "\$1.new"; then
            cat "\$_mw_new" > "\$1.new"
            echo "⚠ \$1 has your changes — kept. New version: \$1.new (diff \$1 \$1.new)"
        fi
        rm -f "\$_mw_new"
    }

    mkdir -p "\${ROOTCONF}/wrappers"

    # Startup hook (your own root-start code: \${ROOTCONF}/startup.local.sh)
    managed_write "\${ROOTCONF}/startup.sh" 0755 << 'STARTUPEOF'
#!/bin/bash
# Root startup hook — runs on every container start
${startup_content}
STARTUPEOF

    # Command wrappers
${wrapper_init_block}
${agent_wrapper_block}

    # ── 4. Firewall (nftables) ──
    # Before anything runs that dev could have prepared (startup hooks, SSH):
    # a connection opened earlier would stay open.
    # Allowed names always resolve to the addresses the firewall allows (also without DNS)
    pin_host() {   # IP NAME
        [ "\$1" = "\$2" ] || grep -qxF "\$1 \$2" /etc/hosts || echo "\$1 \$2" >> /etc/hosts
    }
    # filtered: only the allowed destinations. internet: everything except the local network
    if [ "\${SANDBOX_FIREWALL:-}" = "filtered" ] || [ "\${SANDBOX_FIREWALL:-}" = "internet" ]; then
        if command -v nft &>/dev/null; then
            nft add table inet filter 2>/dev/null || true
            nft flush table inet filter 2>/dev/null || true
            trap 'echo "✗ Firewall: setup failed — container stopped (no shell was started)" >&2' ERR
            # accept while rules are added (names still resolve), drop at the end
            nft add chain inet filter output '{ type filter hook output priority 0; policy accept; }'
            nft add rule inet filter output ct state established,related accept
            nft add rule inet filter output oif lo accept

            IFS=',' read -ra _DESTS <<< "\${SANDBOX_ALLOW:-}"
            for _hostport in "\${_DESTS[@]}"; do
                if [ -z "\$_hostport" ]; then continue; fi

                # Parse host:port, :port, or bare port
                if [[ "\$_hostport" == *:* ]]; then
                    _host="\${_hostport%:*}"
                    _port="\${_hostport#*:}"
                else
                    _host=""
                    _port="\$_hostport"
                fi
                case "\$_port" in
                    ''|*[!0-9-]*) echo "⚠ Firewall: bad port in '\$_hostport' — skipped"; continue ;;
                esac

                if [ -z "\$_host" ]; then
                    # :port only — allow to any destination
                    if nft add rule inet filter output tcp dport "\$_port" accept; then
                        echo "▶ Firewall: allowed → *:\$_port"
                    else
                        echo "⚠ Firewall: failed to add rule for port \$_port"
                    fi
                else
                    # host:port — allow to specific destination
                    _ips=\$(getent ahostsv4 "\$_host" | awk '{print \$1}' | sort -u)
                    if [ -n "\$_ips" ]; then
                        for _ip in \$_ips; do
                            nft add rule inet filter output ip daddr "\$_ip" tcp dport "\$_port" accept
                            pin_host "\$_ip" "\$_host"
                        done
                        echo "▶ Firewall: allowed → \$_host:\$_port (" \$_ips ")"
                    else
                        echo "⚠ Firewall: cannot resolve \$_host — \$_host:\$_port NOT allowed"
                    fi
                fi
            done

            if [ "\${SANDBOX_PRIVOXY:-}" = "true" ]; then
                SOCKS_DEST="\${SANDBOX_PRIVOXY_SOCKS:-host.containers.internal:1080}"
                _socks_host="\${SOCKS_DEST%:*}"
                _socks_port="\${SOCKS_DEST#*:}"
                if [ "\$_socks_host" != "localhost" ] && [ "\$_socks_host" != "127.0.0.1" ]; then
                    _ips=\$(getent ahostsv4 "\$_socks_host" | awk '{print \$1}' | sort -u)
                    for _ip in \$_ips; do
                        nft add rule inet filter output ip daddr "\$_ip" tcp dport "\$_socks_port" accept
                        pin_host "\$_ip" "\$_socks_host"
                    done
                    if [ -n "\$_ips" ]; then
                        echo "▶ Firewall: SOCKS5 allowed → \$_socks_host:\$_socks_port"
                    else
                        echo "⚠ Firewall: cannot resolve SOCKS host \$_socks_host"
                    fi
                fi
            fi

            # Allow DNS if --allow-dns was specified. "internet" needs it: the server is often the router
            if [ "\${SANDBOX_FIREWALL}" = "internet" ] && [ "\${SANDBOX_ALLOW_DNS:-auto}" != "auto" ]; then
                for _r in \$(awk '/^nameserver/ {print \$2}' /etc/resolv.conf); do
                    case "\$_r" in *:*) continue ;; esac
                    nft add rule inet filter output ip daddr "\$_r" udp dport 53 accept
                    nft add rule inet filter output ip daddr "\$_r" tcp dport 53 accept
                done
            elif [ "\${SANDBOX_FIREWALL}" = "internet" ]; then
                SANDBOX_ALLOW_DNS=auto
            fi
            if [ -n "\${SANDBOX_ALLOW_DNS:-}" ]; then
                if [ "\${SANDBOX_ALLOW_DNS}" = "auto" ]; then
                    _resolvers=\$(awk '/^nameserver/ {print \$2}' /etc/resolv.conf)
                else
                    _resolvers="\${SANDBOX_ALLOW_DNS%:*}"
                fi
                _dnsport="53"
                case "\${SANDBOX_ALLOW_DNS}" in *:*) _dnsport="\${SANDBOX_ALLOW_DNS#*:}" ;; esac

                for _r in \$_resolvers; do
                    case "\$_r" in *:*) continue ;; esac
                    nft add rule inet filter output ip daddr "\$_r" udp dport "\$_dnsport" accept || true
                    nft add rule inet filter output ip daddr "\$_r" tcp dport "\$_dnsport" accept || true
                    echo "▶ Firewall: DNS allowed → \$_r:\$_dnsport"
                done
                [ -z "\$_resolvers" ] && echo "⚠ --allow-dns: no resolver found in /etc/resolv.conf"
            fi

            # Refuse instead of silently dropping: blocked connections fail at once
            # ("Connection refused") instead of hanging until a client timeout
            if [ "\${SANDBOX_FIREWALL}" = "internet" ]; then
                # private, shared (CGNAT), link-local (also the host), multicast, broadcast.
                # All of IPv6: devices at home often have public IPv6 addresses
                _local='{ 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10, 169.254.0.0/16, 224.0.0.0/4, 255.255.255.255 }'
                nft add rule inet filter output meta nfproto ipv6 meta l4proto tcp reject with tcp reset
                nft add rule inet filter output meta nfproto ipv6 reject
                nft add rule inet filter output ip daddr "\$_local" meta l4proto tcp reject with tcp reset
                nft add rule inet filter output ip daddr "\$_local" reject
                trap - ERR
                echo "▶ Firewall: internet allowed, local network, host and IPv6 blocked"
            else
                nft add rule inet filter output meta l4proto tcp reject with tcp reset
                nft add rule inet filter output reject
                nft chain inet filter output '{ policy drop; }'
                trap - ERR
                echo "▶ Firewall: everything else blocked"
            fi
        else
            echo "✗ nftables not available — container stopped" >&2; exit 1
        fi
    elif [ "\${SANDBOX_FIREWALL:-}" = "locked" ]; then
        if command -v nft &>/dev/null; then
            nft add table inet filter 2>/dev/null || true
            nft flush table inet filter 2>/dev/null || true
            trap 'echo "✗ Firewall: setup failed — container stopped (no shell was started)" >&2' ERR
            nft add chain inet filter output '{ type filter hook output priority 0; policy drop; }'
            nft add rule inet filter output ct state established,related accept
            nft add rule inet filter output oif lo accept
            nft add rule inet filter output meta l4proto tcp reject with tcp reset
            nft add rule inet filter output reject
            trap - ERR
            echo "▶ Firewall: locked — loopback only"
        else
            echo "✗ nftables not available — container stopped" >&2; exit 1
        fi
    elif [ -n "\${SANDBOX_FIREWALL:-}" ]; then
        # a newer dev-sandbox asks for something this image does not know: never start open
        echo "✗ Firewall: unknown mode '\${SANDBOX_FIREWALL}', run build — container stopped" >&2; exit 1
    fi

    # ── 5. Run startup hooks ──
    if [ -f "\${ROOTCONF}/startup.sh" ]; then
        ( set +e; source "\${ROOTCONF}/startup.sh" ) || \
            echo "⚠ startup.sh exited non-zero — continuing"
    fi
    if [ -f "\${ROOTCONF}/startup.local.sh" ]; then
        ( set +e; source "\${ROOTCONF}/startup.local.sh" ) || \
            echo "⚠ startup.local.sh exited non-zero — continuing"
    fi

    # Install wrappers into PATH (symlinks → edits in the volume take effect live)
    if [ -d "\${ROOTCONF}/wrappers" ]; then
        for w in "\${ROOTCONF}/wrappers/"*; do
            case "\$w" in *.bak|*.new) continue ;; esac
            if [ -f "\$w" ]; then
                chmod +x "\$w"
                ln -sf "\$w" "/usr/local/bin/\$(basename "\$w")"
            fi
        done
    fi

    # ── 6. Dev dotfiles (from .local volume) ──
    runuser -u "\${U}" -- mkdir -p "\${H}/.local/etc" || true
${dotfiles_init_block}
    # Shared .local: history of this profile only (after bashrc.local, which sets HISTFILE)
    if [ -n "\${SANDBOX_LOCAL_SUFFIX:-}" ]; then
        echo '[ "\$HISTFILE" != ~/.local/etc/.bash_history ] || HISTFILE="\$HISTFILE\$SANDBOX_LOCAL_SUFFIX"' >> "\${H}/.bashrc"
    fi

    # ── 7. SSH server ──
    if [ "\${SANDBOX_SSHD:-}" = "true" ]; then
        mkdir -p "\${ROOTCONF}/sshd"
        if [ ! -f "\${ROOTCONF}/sshd/ssh_host_ed25519_key" ]; then
            echo "▶ Generating SSH host keys ..."
            ssh-keygen -t ed25519 -f "\${ROOTCONF}/sshd/ssh_host_ed25519_key" -N "" -q
            ssh-keygen -t rsa -b 4096 -f "\${ROOTCONF}/sshd/ssh_host_rsa_key" -N "" -q
        fi
        cp "\${ROOTCONF}/sshd/ssh_host_"* /etc/ssh/ 2>/dev/null || true
        chmod 600 /etc/ssh/ssh_host_*_key
        chmod 644 /etc/ssh/ssh_host_*_key.pub

        # Install SSH public key for passwordless auth
        if [ -f "\${SANDBOX_SSH_KEY:-/dev/null}" ]; then
            mkdir -p "\${H}/.ssh"
            cp "\${SANDBOX_SSH_KEY}" "\${H}/.ssh/authorized_keys"
            chmod 700 "\${H}/.ssh"
            chmod 600 "\${H}/.ssh/authorized_keys"
            chown -R "\${U}:\${U}" "\${H}/.ssh"
            echo "▶ SSH key auth configured"
        fi

        # Enable TCP forwarding (required for VS Code Remote SSH)
        mkdir -p /etc/ssh/sshd_config.d
        echo "AllowTcpForwarding yes" > /etc/ssh/sshd_config.d/99-sandbox.conf

        /usr/sbin/sshd -e
        echo "▶ SSH server started"
    fi

    # ── 8. Privoxy (HTTP → SOCKS5 proxy) ──
    if [ "\${SANDBOX_PRIVOXY:-}" = "true" ]; then
        PRIVOXY_CONF="\${ROOTCONF}/privoxy"
        mkdir -p "\${PRIVOXY_CONF}"

        # Base config in the volume (yours to edit); the running config is put
        # together in /run on every start: base + config.local + forward line
        managed_write "\${PRIVOXY_CONF}/config" 0644 << 'PXYEOF'
# Privoxy base config — edit freely; config.local is appended and the
# SOCKS forward line (from --privoxy-socks) is added at start

listen-address  127.0.0.1:8118
toggle  1
enable-remote-toggle  0
enable-remote-http-toggle  0
enable-edit-actions  0

logdir /var/log/privoxy
logfile privoxy.log
debug  4096
PXYEOF
        SOCKS_DEST="\${SANDBOX_PRIVOXY_SOCKS:-host.containers.internal:1080}"
        PRIVOXY_RUN=/run/sandbox-privoxy.conf
        {
            grep -v '^forward-socks5t' "\${PRIVOXY_CONF}/config"
            [ -f "\${PRIVOXY_CONF}/config.local" ] && cat "\${PRIVOXY_CONF}/config.local"
            echo "forward-socks5t / \${SOCKS_DEST} ."
        } > "\${PRIVOXY_RUN}"

        mkdir -p /var/log/privoxy
        chown privoxy:privoxy /var/log/privoxy 2>/dev/null || true
        privoxy --no-daemon "\${PRIVOXY_RUN}" &
        echo "▶ Privoxy started (:8118 → SOCKS5 \${SOCKS_DEST})"
    fi

    # Environment file for all sessions of THIS container (direct, exec, SSH).
    # Lives in /run (container-local, gone with the container) — not in the
    # shared rootconf volume, where sessions overwrote each other and secrets
    # stayed on disk.
    {
        echo "# Auto-generated on each container start — do not edit"
        echo "# PATH: ~/.local/bin at end to prevent agent from shadowing system binaries"
        printf 'export PATH=%q\n' "\${PATH}"
        printf 'export CLAUDE_CONFIG_DIR=%q\n' "\${CLAUDE_CONFIG_DIR}"
        printf 'export PYTHONUSERBASE=%q\n' "\${PYTHONUSERBASE}"
        printf 'export SANDBOX_PROJECT_DIR=%q\n' "\${PWD}"
        if [ -n "\${SANDBOX_COLOR:-}" ]; then
            printf 'export SANDBOX_COLOR=%q\n' "\${SANDBOX_COLOR}"
        fi
        if [ -n "\${SANDBOX_PROFILE:-}" ]; then
            printf 'export SANDBOX_PROFILE=%q\n' "\${SANDBOX_PROFILE}"
        fi
        if [ -n "\${SANDBOX_LOCAL_SUFFIX:-}" ]; then
            printf 'export SANDBOX_LOCAL_SUFFIX=%q\n' "\${SANDBOX_LOCAL_SUFFIX}"
        fi
        # Proxy vars only when set
        for _pvar in HTTP_PROXY HTTPS_PROXY http_proxy https_proxy NO_PROXY; do
            _val="\$(printenv \$_pvar 2>/dev/null)" || true
            if [ -n "\$_val" ]; then
                printf 'export %s=%q\n' "\$_pvar" "\$_val"
            fi
        done
        # Custom env vars from --env / PROFILE_*_ENV
        if [ -n "\${SANDBOX_EXTRA_ENV:-}" ]; then
            IFS=',' read -ra _EVARS <<< "\${SANDBOX_EXTRA_ENV}"
            for _evar in "\${_EVARS[@]}"; do
                _val="\$(printenv \$_evar 2>/dev/null)" || true
                if [ -n "\$_val" ]; then
                    printf 'export %s=%q\n' "\$_evar" "\$_val"
                fi
            done
        fi
    } > /run/sandbox-env.sh
    chown root:"\${U}" /run/sandbox-env.sh
    chmod 0640 /run/sandbox-env.sh
    rm -f "\${ROOTCONF}/env.sh"          # old shared copy from earlier versions

    # gnupg2's profile script runs GPG_TTY=\$(tty) in every interactive shell;
    # on the krun console tty(1) fails noisily ("ttyname error") — silence it
    sed -i 's|\$(tty)|\$(tty 2>/dev/null)|' /etc/profile.d/gnupg2.sh 2>/dev/null || true

    # Environment + prompt from the image, not from the (frozen) bashrc.local.
    # Fedora's /etc/bashrc (interactive) and /etc/profile (login, SSH, exec -l)
    # both source /etc/profile.d/*.sh.
    cat > /etc/profile.d/zz-sandbox.sh << 'PROFEOF'
# dev-sandbox — written by the entrypoint on every container start
[ -r /run/sandbox-env.sh ] && . /run/sandbox-env.sh
unset SANDBOX_SUDO_HASH
# "git config --global" → .local volume (~/.gitconfig would be lost on restart)
[ -d "\${HOME}/.local/etc" ] && export GIT_CONFIG_GLOBAL="\${HOME}/.local/etc/gitconfig\${SANDBOX_LOCAL_SUFFIX:-}"
# Shared .local: fish history in ~/.local/share/fish/<profile>_history
[ -z "\${SANDBOX_LOCAL_SUFFIX:-}" ] || export fish_history="\${SANDBOX_PROFILE}"
if [ -n "\${BASH_VERSION:-}" ] && [ -n "\${PS1:-}" ] && [ -n "\${SANDBOX_COLOR:-}" ]; then
    if [ "\${EUID:-1}" = 0 ]; then
        # root (sudo -i / sudo -s): bold red "root" and "#"
        PS1="\[\e[\${SANDBOX_COLOR}m\][\${SANDBOX_PROFILE:-sandbox}]\[\e[0m\] \[\e[1;31m\]root\[\e[0m\] \w# "
    else
        PS1="\[\e[\${SANDBOX_COLOR}m\][\${SANDBOX_PROFILE:-sandbox}]\[\e[0m\] \w\\\$ "
    fi
fi
PROFEOF

    # Switch to dev user — env + prompt come from /etc/profile.d/zz-sandbox.sh
    exec runuser -u "\${U}" -- env \\
        HOME="\${HOME}" \\
        PATH="\${PATH}" \\
        TERM="\${TERM}" \\
        COLORTERM="\${COLORTERM:-}" \\
        LANG="\${LANG}" \\
        "\$@"
else
    if [ -f "\${ROOTCONF}/startup.sh" ]; then
        source "\${ROOTCONF}/startup.sh" 2>/dev/null || true
    fi
    exec "\$@"
fi
EEOF
}

# ═══════════════════════════════════════════════════════════════════════
#  INTERNAL — Build
#  podman build: base image (shared) → profile image (agent-specific)
# ═══════════════════════════════════════════════════════════════════════

build_image() {   # STEP IMAGE DIR FORCE [podman args...]
    local label="[$1/2] $2" dir="$3" start=$SECONDS args=("${@:5}")
    [[ "$4" != "-f" ]] || args+=(--no-cache)
    echo ""
    info "${label} — building from ${dir}/Dockerfile"
    if ! pcmd build "${args[@]}" -t "$2" "$dir"; then
        err "${label} failed, see the error above"
        exit 1
    fi
    local t=$((SECONDS - start))
    ok "${label} built: $(pcmd images --format '{{.Size}}' "$2" | head -n 1), $((t / 60)) min $((t % 60)) s"
}

# Version of a profile's image: IMAGE_VERSION, with "-N" if the profile has its own
image_version() {
    local own
    own=$(get_profile_var "$1" IMAGE_VERSION)
    echo "${IMAGE_VERSION}${own:+-$own}"
}
image_label() {   # IMAGE LABEL
    pcmd image inspect --format "{{index .Config.Labels \"$2\"}}" "$1" 2>/dev/null || true
}
# The base version is a label of the base image, profile images inherit it (none = 1)
base_is_current() {   # IMAGE
    local v
    v=$(image_label "$1" dev-sandbox.base-version)
    [[ "${v:-1}" == "$BASE_IMAGE_VERSION" ]]
}

# The command that the user can type for this profile, with the configs of this call
own_command() {   # PROFILE [-p]   (-p: name the profile also when it is the default)
    local cmd="dev-sandbox"
    [[ -z "${LOADED_CONFIGS:-}" ]] || cmd+=" --config ${LOADED_CONFIGS}"
    [[ "$1" == "$DEFAULT_PROFILE" && -z "${2:-}" ]] || cmd+=" -p $1"
    echo "$cmd"
}

do_build() {
    local profile force="${2:-}"
    profile=$(profile_image_owner "$1")

    if [[ "$force" != "-f" ]] && pcmd image exists "${BASE_IMAGE_NAME}" 2>/dev/null \
        && base_is_current "$BASE_IMAGE_NAME"; then
        ok "[1/2] ${BASE_IMAGE_NAME} exists (use build -f to rebuild)"
    else
        scaffold_base
        info "First build takes several minutes (~1.4 GB download)"
        build_image 1 "$BASE_IMAGE_NAME" "${SANDBOX_BASE}/base" "$force" \
            --build-arg "HOST_UID=$(id -u)" --build-arg "HOST_GID=$(id -g)" \
            --label "dev-sandbox.base-version=${BASE_IMAGE_VERSION}"
    fi

    scaffold_profile "$profile"
    build_image 2 "$(profile_image "$profile")" "$(profile_home "$profile")" "$force" \
        --label "dev-sandbox.image-version=$(image_version "$profile")" --label "dev-sandbox.version=${VERSION}"

    # For --userns keep-id podman needs a copy of the image with other file owners. It is
    # made when the first container is created: do that now, not at the first start.
    info "Preparing the image for the first start ..."
    local id
    if id=$(pcmd create --userns keep-id "$(profile_image "$profile")" true); then
        pcmd rm "$id" >/dev/null
    fi

    ok "Run with: $(own_command "$1")"
    local agents=()
    get_profile_array_ref "$profile" AGENTS agents
    if [[ -n "${agents[*]}" ]] && pcmd volume exists "$(profile_vol_local "$1")" 2>/dev/null; then
        info "Agent in existing volumes is not updated by a rebuild — run 'install_agent' inside the sandbox"
    fi
}

# ═══════════════════════════════════════════════════════════════════════
#  INTERNAL — Run
#  Assemble podman flags, start container, display startup info
# ═══════════════════════════════════════════════════════════════════════

# ── Sandbox name (container <profile>-<name>, mount /app/<name>) ──
# If <project>/.dev-sandbox/name exists, its (single) line is the name; otherwise
# the name is computed from the directory path. Both functions are also available
# to --config files (e.g. pin_name.sh), which are sourced after this point.
SANDBOX_NAME_FILE=".dev-sandbox/name"

# Default name: <basename>-<md5(path)[0:6]> (unchanged formula, keeps existing containers)
sandbox_default_name() {
    local dir="$1" dir_name path_hash
    dir_name="$(basename "$dir" | tr -cs 'A-Za-z0-9-' '-')"
    path_hash="$(echo -n "$dir" | md5sum | cut -c1-6)"
    echo "${dir_name}-${path_hash}"
}

# Make any string a valid podman name: č/ć→c, š→s, ž→z, đ→d (and uppercase),
# other characters outside [A-Za-z0-9_.-] → '-', leading non-alphanumerics removed.
# Prints an empty string if nothing usable remains.
sandbox_sanitize_name() {
    local n="$1"
    n="${n//č/c}"; n="${n//ć/c}"; n="${n//š/s}"; n="${n//ž/z}"; n="${n//đ/d}"
    n="${n//Č/C}"; n="${n//Ć/C}"; n="${n//Š/S}"; n="${n//Ž/Z}"; n="${n//Đ/D}"
    printf '%s' "$n" | LC_ALL=C sed -E 's/[^A-Za-z0-9_.-]+/-/g; s/^[^A-Za-z0-9]+//'
}

do_run() {
    local profile="$1"
    shift
    local -a HOOK_PODMAN_ARGS=()      # pre-run hooks append dynamic podman flags here

    check_profile_settings "$profile"

    local image_name
    image_name=$(profile_image "$profile")
    local vol_local
    vol_local=$(profile_vol_local "$profile")
    local vol_rootconf
    vol_rootconf=$(profile_vol_rootconf "$profile")
    local desc
    desc=$(get_profile_var "$profile" DESCRIPTION)
    local ssh_port
    ssh_port=$(get_profile_var "$profile" SSH_PORT)
    ssh_port="${ssh_port:-0}"
    if [[ -n "$SSH_PORT_OVERRIDE" ]]; then
        ssh_port="$SSH_PORT_OVERRIDE"
    fi

    if ! pcmd image exists "${image_name}" 2>/dev/null; then
        warn "Image not found. Building ..."
        check_prereqs            # only needed before a build; skipped when the image exists
        do_build "$profile"
    fi
    local built
    built=$(image_label "$image_name" dev-sandbox.image-version)
    if [[ "$built" != "$(image_version "$profile")" ]]; then
        warn "Image ${image_name} is outdated (version ${built:-none}, now $(image_version "$profile")) — run build"
    elif ! base_is_current "$image_name"; then
        warn "Image ${image_name} was built on an outdated base image — run build"
    fi

    local project_dir
    project_dir="$(pwd)"

    # The project directory is mounted read-write: refuse places that would
    # expose the whole home directory, credentials or dev-sandbox's own configs
    local real_dir real_home
    real_dir="$(pwd -P)"
    real_home="$(realpath "$HOME")"
    if [[ "${real_home}/" == "${real_dir%/}/"* ]]; then
        err "Refusing to run in ${real_dir}: it is (or contains) your home directory"
        err "Change to a project directory first"
        exit 1
    fi
    if [[ "${real_dir}/" == "${real_home}/."* ]]; then
        err "Refusing to run in ${real_dir}: hidden directory in your home (credentials, configs)"
        exit 1
    fi
    # The sandbox can write here; a symlink would make the host read any file
    # and expose its content as the sandbox name
    if [[ -L "${project_dir}/.dev-sandbox" || -L "${project_dir}/${SANDBOX_NAME_FILE}" ]]; then
        err ".dev-sandbox and ${SANDBOX_NAME_FILE} must not be symbolic links"
        exit 1
    fi

    local mount_name
    if [[ -f "${project_dir}/${SANDBOX_NAME_FILE}" ]]; then
        # Pinned name: survives moving/copying the project directory
        if (( $(wc -l < "${project_dir}/${SANDBOX_NAME_FILE}") > 1 )); then
            err "${SANDBOX_NAME_FILE} must contain a single line"
            exit 1
        fi
        mount_name="$(sandbox_sanitize_name "$(cat "${project_dir}/${SANDBOX_NAME_FILE}")")"
        if [[ -z "$mount_name" ]]; then
            err "${SANDBOX_NAME_FILE} contains no usable name"
            exit 1
        fi
    else
        mount_name="$(sandbox_default_name "$project_dir")"
    fi
    local container_name="${profile}-${mount_name}"
    local mount_point="/app/${mount_name}"

    # Extra volumes from profile config (falls back to DEFAULT_VOLUMES)
    local extra_vols=()
    get_profile_array_ref "$profile" VOLUMES extra_vols
    local vol_flags=()
    for vdir in "${extra_vols[@]}"; do
        if [[ -n "$vdir" && "$vdir" != .local@* ]]; then      # .local is mounted below
            local vname; vname=$(profile_vol "$profile" "$vdir")
            [[ "$vdir" != *@* ]] || pcmd volume exists "$vname" || info "New shared volume: ${vname}"
            vol_flags+=(-v "${vname}:/home/dev/${vdir%@*}")
        fi
    done

    # Resolve per-profile defaults (CLI overrides > profile > global default)
    local use_krun
    use_krun=$(effective_krun "$profile")

    local profile_net
    profile_net=$(get_profile_var "$profile" NET_MODE)
    local effective_net="${NET_MODE:-${profile_net:-open}}"
    # Without comp_gate they would do nothing, and the internet would be open
    if [[ -n "${GATE:-}${GATE_OUT:-}" ]] && ! declare -F _gate_pre >/dev/null; then
        err "GATE and GATE_OUT need the config comp_gate: add  --config comp_gate"
        exit 1
    fi

    local profile_ram
    profile_ram=$(get_profile_var "$profile" RAM)
    local effective_ram="${RAM_OVERRIDE:-${profile_ram:-${DEFAULT_RAM}}}"
    local profile_cpus
    profile_cpus=$(get_profile_var "$profile" CPUS)
    local effective_cpus="${CPUS_OVERRIDE:-${profile_cpus:-${DEFAULT_CPUS}}}"

    # Runtime mode and resource limits
    local krun_flags=()
    local runtime_label

    if [[ "$use_krun" == "true" ]]; then
        krun_flags+=(--annotation "run.oci.handler=krun")
        krun_flags+=(--annotation "krun.ram_mib=${effective_ram}")
        # krun needs a CPU value — default to available cores
        local krun_cpus="${effective_cpus:-$(nproc)}"
        krun_flags+=(--annotation "krun.cpus=${krun_cpus}")
        runtime_label="krun microVM"
    else
        krun_flags+=(--memory "${effective_ram}m")
        # --cpus only when explicitly set (requires cgroup cpu delegation)
        if [[ -n "${effective_cpus}" ]]; then
            krun_flags+=(--cpus "${effective_cpus}")
        fi
        runtime_label="container"
    fi

    # krun network: passt (a real interface: the firewall works, many connections) unless --tsi
    # (socket proxying, bypasses nftables)
    if [[ "$use_krun" == "true" ]] && [[ "$TSI_OVERRIDE" != "true" ]]; then
        krun_flags+=(--annotation "krun.use_passt=1")
        runtime_label="krun microVM (passt)"
        # passt itself opens the ports in the container's network, without the right to open those
        # below 1024 (crun issue 2251): allow it from 22 on, for the SSH server
        [[ "${ssh_port:-0}" == 0 ]] || krun_flags+=(--sysctl net.ipv4.ip_unprivileged_port_start=22)
    elif [[ "$use_krun" == "true" ]] && [[ "$TSI_OVERRIDE" == "true" ]]; then
        runtime_label="krun microVM (TSI, forced)"
    fi
    if [[ "$use_krun" == "true" ]]; then
        local uses_passt=false
        [[ "${krun_flags[*]}" == *krun.use_passt=1* ]] && uses_passt=true
        check_krun_runtime "$effective_net" "$uses_passt"
    fi

    # Network and environment flags
    local net_flags=()
    local net_label="open"
    local env_flags=()
    env_flags+=(-e "TERM=xterm-256color")
    env_flags+=(-e "COLORTERM=truecolor")
    env_flags+=(-e "SANDBOX_PROFILE=${profile}")

    # Shared .local: own names for bash and fish history and git config
    [[ "$vol_local" == "${profile}-sandbox-local" ]] || env_flags+=(-e "SANDBOX_LOCAL_SUFFIX=-${profile}")

    # Profile color for prompt
    local pcolor
    pcolor=$(get_profile_var "$profile" COLOR)
    if [[ -n "$pcolor" ]] && [[ "$pcolor" != "0" ]]; then
        env_flags+=(-e "SANDBOX_COLOR=${pcolor}")
    fi

    # Generate sudo password on host, send only hash to container
    local sudo_pass
    sudo_pass=$(head -c 24 /dev/urandom | base64 | tr -dc 'a-zA-Z0-9' | head -c 16)
    local sudo_hash
    sudo_hash=$(openssl passwd -6 "$sudo_pass")
    # Pass by name only: podman reads the value from its environment, so it
    # never appears on the command line (ps, /proc/*/cmdline)
    export SANDBOX_SUDO_HASH="$sudo_hash"
    env_flags+=(-e SANDBOX_SUDO_HASH)

    # Extra env vars from profile and CLI
    local profile_env=()
    get_profile_array_ref "$profile" ENV profile_env
    local profile_env_pass=()
    get_profile_array_ref "$profile" ENV_PASS profile_env_pass
    local extra_env_names=()

    # Profile ENV: set values
    for evar in "${profile_env[@]}"; do
        if [[ -n "$evar" ]]; then
            env_flags+=(-e "$evar")
            extra_env_names+=("${evar%%=*}")
        fi
    done

    # Profile ENV_PASS: pass through from host (no values in script)
    for evar in "${profile_env_pass[@]}"; do
        if [[ -n "$evar" ]] && [[ -n "${!evar:-}" ]]; then
            export "${evar?}"                 # by name only — value stays off the command line
            env_flags+=(-e "${evar}")
            extra_env_names+=("$evar")
        elif [[ -n "$evar" ]]; then
            warn "ENV_PASS: ${evar} not set on host — skipping"
        fi
    done

    # CLI --env: auto-detect set (KEY=VALUE) vs passthrough (KEY)
    for evar in "${ENV_OVERRIDES[@]}"; do
        if [[ -n "$evar" ]]; then
            if [[ "$evar" == *=* ]]; then
                # KEY=VALUE → set
                env_flags+=(-e "$evar")
                extra_env_names+=("${evar%%=*}")
            else
                # KEY only → pass through from host
                if [[ -n "${!evar:-}" ]]; then
                    export "${evar?}"         # by name only — value stays off the command line
                    env_flags+=(-e "${evar}")
                    extra_env_names+=("$evar")
                else
                    warn "--env ${evar} not set on host — skipping"
                fi
            fi
        fi
    done

    # Tell entrypoint which extra vars to pass through to dev user
    if [[ ${#extra_env_names[@]} -gt 0 ]]; then
        local env_names_joined
        env_names_joined=$(IFS=','; echo "${extra_env_names[*]}")
        env_flags+=(-e "SANDBOX_EXTRA_ENV=${env_names_joined}")
    fi

    # SSH server
    local ssh_flags=()
    local ssh_label="off"
    if [[ "$ssh_port" != "0" ]] && [[ -n "$ssh_port" ]]; then
        ssh_flags+=(-p "127.0.0.1:${ssh_port}:22")
        env_flags+=(-e "SANDBOX_SSHD=true")
        ssh_label="port ${ssh_port}"

        # SSH key auth
        local ssh_key
        ssh_key=$(get_profile_var "$profile" SSH_KEY)
        if [[ -n "$SSH_KEY_OVERRIDE" ]]; then
            ssh_key="$SSH_KEY_OVERRIDE"
        fi
        # Expand ~ in path
        ssh_key="${ssh_key/#\~/$HOME}"
        if [[ -n "$ssh_key" ]] && [[ -f "$ssh_key" ]]; then
            ssh_key=$(realpath "$ssh_key")      # podman takes a relative path for a volume name
            if grep -q 'PRIVATE KEY' "$ssh_key" 2>/dev/null; then
                err "SSH key ${ssh_key} is a PRIVATE key — use the .pub file"
                exit 1
            fi
            if command -v ssh-keygen >/dev/null 2>&1 && ! ssh-keygen -l -f "$ssh_key" >/dev/null 2>&1; then
                err "SSH key ${ssh_key} is not a valid public key"
                exit 1
            fi
            ssh_flags+=(-v "${ssh_key}:/tmp/.ssh-pub-key:ro")
            env_flags+=(-e "SANDBOX_SSH_KEY=/tmp/.ssh-pub-key")
            ssh_label="${ssh_label}, key auth"
        elif [[ -n "$ssh_key" ]]; then
            warn "SSH key not found: ${ssh_key}"
        fi
    elif [[ -n "$SSH_KEY_OVERRIDE" ]]; then
        warn "--ssh-key has no effect: SSH is off (add --ssh-port)"
    fi

    # Privoxy
    local privoxy_enabled
    privoxy_enabled=$(get_profile_var "$profile" RUN_PRIVOXY)
    if [[ -n "$PRIVOXY_OVERRIDE" ]]; then
        privoxy_enabled="$PRIVOXY_OVERRIDE"
    fi
    # "locked" blocks everything, Privoxy's upstream included (CLI conflicts
    # are rejected earlier; this catches a profile with RUN_PRIVOXY=true)
    if [[ "$effective_net" == "locked" && "$privoxy_enabled" == "true" ]]; then
        warn "Network 'locked' — Privoxy disabled for this session (it could not reach its proxy)"
        privoxy_enabled=false
    fi
    local privoxy_label="off"
    if [[ "$privoxy_enabled" == "true" ]]; then
        local forward_socks
        forward_socks=$(get_profile_var "$profile" PRIVOXY_SOCKS)
        forward_socks="${forward_socks:-host.containers.internal:1080}"
        if [[ -n "$PRIVOXY_SOCKS_OVERRIDE" ]]; then
            forward_socks="$PRIVOXY_SOCKS_OVERRIDE"
        fi
        env_flags+=(-e "SANDBOX_PRIVOXY=true")
        env_flags+=(-e "SANDBOX_PRIVOXY_SOCKS=${forward_socks}")
        env_flags+=(-e "HTTP_PROXY=http://127.0.0.1:8118")
        env_flags+=(-e "HTTPS_PROXY=http://127.0.0.1:8118")
        env_flags+=(-e "http_proxy=http://127.0.0.1:8118")
        env_flags+=(-e "https_proxy=http://127.0.0.1:8118")
        env_flags+=(-e "NO_PROXY=localhost,127.0.0.1")
        privoxy_label=":8118 → SOCKS5 ${forward_socks}"
    elif [[ -n "$PRIVOXY_SOCKS_OVERRIDE" ]]; then
        warn "--privoxy-socks has no effect: Privoxy is off (add --run-privoxy)"
    fi

    # Network mode (effective_net already set above)
    local cap_flags=()
    if [[ "$effective_net" == "internet" && ! "${built%%-*}" =~ ^([3-9]|[1-9][0-9]+)$ ]]; then
        err "The image is too old for --net internet: it would ignore it, and the local network would stay open"
        err "Run build first (the same command with: build)"
        exit 1
    fi
    if [[ "$effective_net" == "filtered" || "$effective_net" == "internet" ]]; then
        local allow_joined
        allow_joined=$(IFS=','; echo "${ALLOW_DESTINATIONS[*]}")
        if [[ "$effective_net" == "filtered" && ${#ALLOW_DESTINATIONS[@]} -eq 0 && "$privoxy_enabled" != "true" && -z "$DNS_OVERRIDE" ]]; then
            warn "Network 'filtered' without --allow/--allow-dns/Privoxy — nothing is allowed (same as 'locked')"
        fi
        local _a _own=0
        for _a in "${ALLOW_DESTINATIONS[@]}"; do
            [[ "$_a" =~ ^:?[0-9]+(-[0-9]+)?$ ]] && warn "--allow ${_a}: port only — any destination, host services (host.containers.internal) included"
            [[ "$_a" == "${forward_socks:-}" ]] || _own=$((_own + 1))   # the SOCKS hop itself is not "own"
        done
        if [[ "$privoxy_enabled" == "true" && "$effective_net" == "internet" ]]; then
            warn "Privoxy is on: via 127.0.0.1:8118 the sandbox reaches whatever your SOCKS proxy reaches — also the local network"
        elif [[ "$privoxy_enabled" == "true" && $_own -gt 0 ]]; then
            warn "Privoxy is on: via 127.0.0.1:8118 the sandbox reaches whatever your SOCKS proxy reaches — --allow does not limit that"
        fi
        env_flags+=(-e "SANDBOX_FIREWALL=${effective_net}")
        env_flags+=(-e "SANDBOX_ALLOW=${allow_joined}")
        cap_flags+=(--cap-add NET_ADMIN)
        net_label="filtered (${allow_joined})"
        [[ "$effective_net" != "internet" ]] || net_label="internet, no local network${allow_joined:+ (except ${allow_joined})}"

        # DNS override
        if [[ -n "$DNS_OVERRIDE" ]]; then
            env_flags+=(-e "SANDBOX_ALLOW_DNS=${DNS_OVERRIDE}")
            net_label="${net_label}, dns"
            # Warn if Privoxy+DNS both enabled (DNS hole around SOCKS chain)
            if [[ "$privoxy_enabled" == "true" ]]; then
                warn "Both Privoxy and --allow-dns enabled — DNS queries bypass SOCKS proxy"
            fi
        fi
    elif [[ "$effective_net" == "locked" ]]; then
        env_flags+=(-e "SANDBOX_FIREWALL=locked")
        cap_flags+=(--cap-add NET_ADMIN)
        net_label="locked"
    elif [[ -n "$DNS_OVERRIDE" ]]; then
        warn "--allow-dns has no effect: network is open (restrict it with --allow or NET_MODE=filtered)"
    fi

    info "Starting ${runtime_label} ..."
    info "  Profile:  ${profile} — ${desc}"
    info "  Project:  ${project_dir} → ${mount_point}"
    local cpu_label="${effective_cpus:-all}"
    if [[ "$use_krun" == "true" ]]; then
        info "  RAM/CPU:  ${effective_ram} MiB / ${cpu_label} cores"
    else
        info "  RAM/CPU:  ${effective_ram} MiB / ${cpu_label} cores (limits)"
    fi
    info "  Image:    ${image_name}$(from_note "$profile")"
    info "  Network:  ${net_label}"
    info "  SSH:      ${ssh_label}"
    info "  Privoxy:  ${privoxy_label}"
    if [[ -n "$PODMAN_STORAGE" ]]; then
        info "  Storage:  ${PODMAN_STORAGE}"
    fi
    echo ""
    echo -e "  ${GREEN}Persisted on exit:${NC}"
    echo -e "    ✓ Project files in ${project_dir}"
    echo -e "    ✓ Root config — SSH keys, rules (${vol_rootconf})"
    echo -e "    ✓ pip, dotfiles, history (${vol_local})"
    # Collect extra volume names for compact display
    local vol_names=""
    for vdir in "${extra_vols[@]}"; do
        if [[ -n "$vdir" ]]; then
            if [[ -n "$vol_names" ]]; then
                vol_names="${vol_names}, ${vdir}"
            else
                vol_names="${vdir}"
            fi
        fi
    done
    if [[ -n "$vol_names" ]]; then
        echo -e "    ✓ ${vol_names}"
    fi
    echo -e "    ✗ dnf packages → edit profile and rebuild"
    echo ""
    echo -e "  ${GREEN}sudo:${NC} ${sudo_pass}   (also the SSH password for user dev)"
    echo ""

    # A container with this name: remove it if stopped, otherwise only with --force
    local old_state old_dir
    old_state=$(pcmd container inspect --format '{{.State.Status}}' "${container_name}" 2>/dev/null || true)
    case "$old_state" in
        "") ;;
        exited|created|configured|stopped)
            pcmd rm "${container_name}" >/dev/null 2>&1 || true ;;
        *)
            old_dir=$(sandbox_project_mount "$container_name" | cut -d'|' -f1)
            if [[ -n "$old_dir" && ! "$old_dir" -ef "$project_dir" ]]; then
                err "Session ${container_name} belongs to another project: ${old_dir}"
                err "Close it, or change the name in ${SANDBOX_NAME_FILE}"
                exit 1
            elif [[ "$FORCE_RUN" != "true" ]]; then
                err "Session already active: ${container_name} (${old_state})"
                err "Use --force to kill and restart, or dev-sandbox ls to see all sessions"
                exit 1
            fi
            warn "Killing active session: ${container_name}"
            pcmd rm -f "${container_name}" >/dev/null 2>&1 || true ;;
    esac

    # Note if another container with same profile is running (shared volumes)
    local other_sessions
    other_sessions=$(pcmd ps --format "{{.Names}}" 2>/dev/null | grep "^${profile}-" | grep -v "^${container_name}$" || true)
    if [[ -n "$other_sessions" ]]; then
        info "Note: another ${profile} session is running (${other_sessions})"
    fi

    # Check for port conflicts
    if [[ "$ssh_port" != "0" ]] && [[ -n "$ssh_port" ]]; then
        if ss -tlnp 2>/dev/null | grep -c ":${ssh_port} " >/dev/null; then
            err "Port ${ssh_port} already in use"
            err "Another sandbox running? Check: dev-sandbox ls"
            exit 1
        fi
    fi

    local profile_args=()
    get_profile_array_ref "$profile" PODMAN_ARGS profile_args

    # Close inherited file descriptors > 2 (leaked by shell tools like
    # Starship, direnv, ssh-agent — causes crun "cannot stat /proc/self/fd/N"
    # errors on some systems)
    #for fd in $(ls /proc/$$/fd/ 2>/dev/null); do
    #    if [[ "$fd" -gt 2 ]]; then
    #        eval "exec $fd>&-" 2>/dev/null || true
    #    fi
    #done

    # Register teardown before the pre-run hooks, so post-run hooks still fire
    # if a pre-run hook aborts. (After the early exits above → no empty teardown.)
    trap '_sandbox_teardown' EXIT
    local _h
    for _h in "${PRE_RUN_HOOKS[@]}"; do
        [[ -n "$_h" ]] || continue
        declare -F "$_h" >/dev/null || continue
        "$_h" "$profile"
    done

    # Ignore Ctrl+Z (SIGTSTP) — prevents accidental suspend of podman run
    trap '' TSTP

    local run_rc=0
    pcmd run --rm -it \
        --name "${container_name}" \
        --hostname "${profile}-sandbox" \
        --label dev-sandbox=1 \
        --label "dev-sandbox-profile=${profile}" \
        "${krun_flags[@]}" \
        "${net_flags[@]}" \
        "${ssh_flags[@]}" \
        "${cap_flags[@]}" \
        "${profile_args[@]}" \
        --security-opt label=disable \
        --security-opt apparmor=unconfined \
        --user root \
        --userns keep-id \
        -v "${project_dir}:${mount_point}" \
        -v "${vol_local}:/home/dev/.local" \
        -v "${vol_rootconf}:/etc/sandbox" \
        "${vol_flags[@]}" \
        -w "${mount_point}" \
        "${env_flags[@]}" \
        "${HOOK_PODMAN_ARGS[@]}" \
        "${image_name}" \
        "$@" \
    || run_rc=$?

    echo ""
    if [[ $run_rc -eq 125 || $run_rc -eq 126 ]]; then      # podman / OCI runtime error
        err "Sandbox could not be started (exit status ${run_rc}), see the error above"
    else
        ok "Shell closed. Changes in ${project_dir} saved."
    fi
    return "$run_rc"      # exit status of the shell / of "-- cmd"
}

# ═══════════════════════════════════════════════════════════════════════
#  INTERNAL — List running sandboxes
# ═══════════════════════════════════════════════════════════════════════

# Project bind mount of a sandbox container: "<host dir>|/app/<name>" (empty if none)
sandbox_project_mount() {
    pcmd inspect "$1" --format '{{range .Mounts}}{{.Source}}|{{.Destination}}{{"\n"}}{{end}}' 2>/dev/null \
        | awk -F'|' '$2 ~ /^\/app\// {print; exit}' || true
}

do_list() {
    echo ""
    info "Running sandboxes:"
    echo ""

    # List every sandbox by its image (*-sandbox-image) 
    local containers
    containers=$(pcmd ps --format "{{.Names}}|{{.Status}}|{{.Ports}}|{{.Image}}" 2>/dev/null)

    local found=false
    if [[ -n "$containers" ]]; then
        while IFS='|' read -r name status ports image; do
            [[ -n "$name" ]] || continue
            case "$image" in *-sandbox-image*) ;; *) continue ;; esac   # only our sandboxes
            found=true
            local ssh_info=""
            if [[ -n "$ports" ]]; then
                # || true: no :22 mapping is normal (SSH off) and must not abort under set -e
                ssh_info=$(echo "$ports" | grep -oP '\d+->22' | head -1 || true)
                [[ -n "$ssh_info" ]] && ssh_info=" ssh:${ssh_info}"
            fi
            # Host project dir = source of the /app/... bind mount (no label needed)
            local workdir
            workdir=$(sandbox_project_mount "$name" | cut -d'|' -f1)
            echo -e "  ${CYAN}${name}${NC}  ${status}${ssh_info}"
            [[ -n "$workdir" ]] && echo -e "      ${workdir}"
        done <<< "$containers"
    fi

    if [[ "$found" == true ]]; then
        echo ""
        echo "  Attach another shell: dev-sandbox exec -s <name>   (krun: only with --ssh-port)"
    else
        echo "  No running sandboxes"
    fi
    echo ""
}

# ═══════════════════════════════════════════════════════════════════════
#  INTERNAL — Exec: another shell/command in the running sandbox of $PWD
# ═══════════════════════════════════════════════════════════════════════

do_exec() {
    local profile="$1"
    shift
    local project_dir
    project_dir="$(pwd)"

    local name src dst found="" workdir="" session=""

    # Options: -s/--session NAME (a session from "dev-sandbox ls"); -- ends options
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -s|--session)
                [[ -n "${2:-}" ]] || { err "$1 needs a session name (see: dev-sandbox ls)"; exit 1; }
                session="$2"; shift 2 ;;
            --session=*) session="${1#*=}"; shift ;;
            --) shift; break ;;
            -*) err "Unknown option for exec: $1"
                err "Options go before the command: dev-sandbox -p <profile> exec [-s NAME] [cmd ...]"
                exit 1 ;;
            *)  break ;;
        esac
    done

    if [[ -n "$session" ]]; then
        if ! pcmd ps --format '{{.Names}}|{{.Image}}' 2>/dev/null \
                | awk -F'|' -v n="$session" '$1 == n && $2 ~ /-sandbox-image/ {f=1} END {exit !f}'; then
            err "No running sandbox session '${session}' (see: dev-sandbox ls)"
            exit 1
        fi
        found="$session"
        workdir=$(sandbox_project_mount "$found" | cut -d'|' -f2)
    fi

    # Otherwise: the running container of this profile whose /app/... mount is $PWD
    [[ -n "$found" ]] || while read -r name; do
        [[ -n "$name" ]] || continue
        IFS='|' read -r src dst <<< "$(sandbox_project_mount "$name")"
        if [[ -n "$dst" && "$src" -ef "$project_dir" ]]; then
            found="$name"; workdir="$dst"; break
        fi
    done < <(pcmd ps --filter "label=dev-sandbox-profile=${profile}" --format '{{.Names}}' 2>/dev/null)

    if [[ -z "$found" ]]; then
        err "No running '${profile}' sandbox for ${project_dir}"
        err "Start one with: $(own_command "$profile")"
        err "Or attach to a running one: dev-sandbox exec -s <name>   (names: dev-sandbox ls)"
        exit 1
    fi

    # krun: podman exec cannot enter a microVM (libkrun cannot inject processes
    # after boot) — use the session's SSH server instead
    local handler
    handler=$(pcmd inspect "$found" --format '{{index .Config.Annotations "run.oci.handler"}}' 2>/dev/null || true)
    if [[ "$handler" == "krun" ]]; then
        local ssh_addr
        ssh_addr=$(pcmd port "$found" 22/tcp 2>/dev/null | head -1 || true)
        if [[ -z "$ssh_addr" ]]; then
            err "${found} was started without SSH, which krun needs for a second shell"
            err "Now: run tmux in its first terminal. Next time: start it with --ssh-port 2222 or --no-krun"
            exit 1
        fi
        local remote="exec bash -l"
        if [[ $# -gt 0 ]]; then
            remote="exec$(printf ' %q' "$@")"
        fi
        [[ -n "$workdir" ]] && remote="cd $(printf '%q' "$workdir") && ${remote}"
        # -a -x: never forward your SSH agent or X11 into the sandbox
        ssh -a -x -t -p "${ssh_addr##*:}" -o StrictHostKeyChecking=accept-new \
            "dev@${ssh_addr%:*}" "$remote"
        return
    fi

    # Always as dev (the container itself starts as root), login shell by default
    [[ $# -gt 0 ]] || set -- bash -l
    local tty_flags=(-i)
    [[ -t 0 && -t 1 ]] && tty_flags=(-it)
    local wd_flags=()
    [[ -n "$workdir" ]] && wd_flags=(-w "$workdir")
    pcmd exec "${tty_flags[@]}" --user dev -e HOME=/home/dev "${wd_flags[@]}" "$found" "$@"
}

# ═══════════════════════════════════════════════════════════════════════
#  INTERNAL — Clean
# ═══════════════════════════════════════════════════════════════════════

remove_podman_object() {   # image|volume NAME (a missing one is fine)
    local rc=0
    pcmd "$1" exists "$2" || rc=$?
    [[ $rc -ne 1 ]] || return 0
    if [[ $rc -eq 0 ]] && pcmd "$1" rm "$2" >/dev/null; then
        ok "Removed $1: $2"
    else
        err "NOT removed: $1 $2"
        return 1
    fi
}

do_clean() {   # PROFILE [--purge]
    local profile="$1" purge="${2:-}" failed=false
    local phome vols extra_vols=() v running
    phome=$(profile_home "$profile")
    vols=("$(profile_vol_rootconf "$profile")")
    get_profile_array_ref "$profile" VOLUMES extra_vols
    [[ "${extra_vols[*]}" == *.local@* ]] || vols+=("${profile}-sandbox-local")
    for v in "${extra_vols[@]}"; do
        [[ -z "$v" || "$v" == *@* ]] || vols+=("$(profile_vol "$profile" "$v")")   # @ = shared, kept
    done

    running=$(pcmd ps --filter "label=dev-sandbox-profile=${profile}" --format '{{.Names}}') \
        || { err "Cannot list running sandboxes — nothing was removed"; exit 1; }
    # sessions of profiles with FROM=<this one> use the image too
    [[ -n "$running" || "$(profile_image_owner "$profile")" != "$profile" ]] \
        || running=$(pcmd ps --filter "ancestor=$(profile_image "$profile")" --format '{{.Names}}' 2>/dev/null) || true
    # and any session may use its volumes (.dir@<this one>)
    [[ -n "$running" || "$purge" != "--purge" ]] \
        || running=$(pcmd ps "${vols[@]/#/--filter=volume=}" --format '{{.Names}}' 2>/dev/null) || true
    if [[ -n "$running" ]]; then
        err "Profile '${profile}' is in use, close first: ${running//$'\n'/, }"
        exit 1
    fi

    info "Cleaning profile '${profile}' ..."
    # own name, not profile_image: with FROM only an image from before FROM is removed
    remove_podman_object image "${profile}-sandbox-image" || failed=true
    if [[ -d "$phome" ]]; then
        rm -rf "$phome" && ok "Removed: ${phome}/" || failed=true
    fi

    if [[ "$purge" == "--purge" ]]; then
        for v in "${vols[@]}"; do
            remove_podman_object volume "$v" || failed=true
        done
    else
        warn "Volumes not removed (contain data): ${vols[*]}"
        warn "Use: $(own_command "$profile" -p) clean --purge"
    fi

    [[ "${extra_vols[*]}" != *@* ]] || info "Shared volumes (@) are never removed here"
    if [[ "$failed" == true ]]; then
        err "Profile '${profile}' was NOT fully cleaned (see the errors above)"
        exit 1
    fi
    ok "Profile '${profile}' cleaned."
}

# ═══════════════════════════════════════════════════════════════════════
#  INTERNAL — Profiles list
# ═══════════════════════════════════════════════════════════════════════

do_profiles() {
    echo ""
    info "Profiles:"
    echo ""
    for p in "${ALL_PROFILES[@]}"; do
        local desc
        desc=$(get_profile_var "$p" DESCRIPTION)
        local image_name
        image_name=$(profile_image "$p")
        local marker=""
        if [[ "$p" == "$DEFAULT_PROFILE" ]]; then
            marker=" ${GREEN}(default)${NC}"
        fi

        local img_status="${RED}not built${NC}"
        if pcmd image exists "${image_name}" 2>/dev/null; then
            local size
            size=$(pcmd images "${image_name}" --format "{{.Size}}" 2>/dev/null | head -n 1)
            img_status="${GREEN}${size}${NC}"
        fi

        echo -e "  ${CYAN}${p}${NC}${marker}"
        echo -e "    ${desc}"
        echo -e "    Image: ${img_status}$(from_note "$p")"
        
        echo ""
    done

    # Profiles in ~/.dev-sandbox/*.sh|*.conf not yet loaded (read as text, not sourced)
    local f line name header=""
    for f in "${SANDBOX_BASE}"/*.sh "${SANDBOX_BASE}"/*.conf; do
        [[ -f "$f" ]] || continue
        while IFS= read -r line; do
            [[ "$line" =~ ^PROFILE_([A-Za-z0-9]+)_DESCRIPTION= ]] || continue
            name="${BASH_REMATCH[1]}"
            [[ " ${ALL_PROFILES[*]} " == *" ${name} "* ]] && continue
            [[ -n "$header" ]] || { header=1; info "Config profiles:"; echo ""; }
            echo -e "  ${CYAN}${name}${NC}"
        done < "$f"
    done
}


# ═══════════════════════════════════════════════════════════════════════
#  INTERNAL — Info (show profile settings)
# ═══════════════════════════════════════════════════════════════════════

# API_KEY=abc → API_KEY=(hidden), everything else as it is
hide_secret() {
    if [[ "${1^^}" =~ ^(--ENV=|-E)?[A-Z0-9_]*(KEY|TOKEN|SECRET|PASS)[A-Z0-9_]*= ]]; then
        printf '%s(hidden)\n' "${1:0:${#BASH_REMATCH[0]}}"
    else
        printf '%s\n' "$1"
    fi
}

do_info() {
    local profile="$1"
    local desc
    desc=$(get_profile_var "$profile" DESCRIPTION)

    echo ""
    info "Profile: ${profile}"
    echo "  ${desc}"
    echo "  Image: $(profile_image "$profile")$(from_note "$profile")"
    echo ""

    echo "Runtime:"
    echo "  USE_KRUN         $(get_profile_var "$profile" USE_KRUN)"
    echo "  RAM              $(get_profile_var "$profile" RAM) MiB"
    echo "  CPUS             $(get_profile_var "$profile" CPUS)"
    echo ""

    echo "Network:"
    echo "  NET_MODE         $(get_profile_var "$profile" NET_MODE)"
    echo "  RUN_PRIVOXY      $(get_profile_var "$profile" RUN_PRIVOXY)"
    echo "  PRIVOXY_SOCKS    $(get_profile_var "$profile" PRIVOXY_SOCKS)"
    echo ""

    echo "Services:"
    echo "  SSH_PORT          $(get_profile_var "$profile" SSH_PORT)"
    echo "  SSH_KEY           $(get_profile_var "$profile" SSH_KEY)"
    echo "  COLOR             $(get_profile_var "$profile" COLOR)"
    echo ""

    echo "Volumes:"
    local vols=()
    get_profile_array_ref "$profile" VOLUMES vols
    for v in "${vols[@]}"; do
        [[ -n "$v" ]] && echo "  ${v%@*} → $(profile_vol "$profile" "$v")"
    done
    echo ""

    echo "Environment:"
    local envs=() e
    get_profile_array_ref "$profile" ENV envs
    for e in "${envs[@]}"; do
        [[ -z "$e" ]] || echo "  $(hide_secret "$e")"
    done
    echo ""

    echo "Podman options:"
    local pargs=() line="" p
    get_profile_array_ref "$profile" PODMAN_ARGS pargs
    for p in "${pargs[@]}"; do
        # every option on its own line, together with its value
        if [[ "$p" == -* && -n "$line" ]]; then echo "  ${line}"; line=""; fi
        line+="${line:+ }$(hide_secret "$p")"
    done
    [[ -z "$line" ]] || echo "  ${line}"
    echo ""

    echo "Agents:"
    local agents=()
    get_profile_array_ref "$profile" AGENTS agents
    if [[ ${#agents[@]} -eq 0 ]] || [[ -z "${agents[0]:-}" ]]; then
        echo "  (none)"
    else
        for a in "${agents[@]}"; do
            [[ -n "$a" ]] && echo "  ${a}"
        done
    fi
    echo ""

    echo "Extra DNF:"
    local dnf=()
    get_profile_array_ref "$profile" DNF dnf
    if [[ ${#dnf[@]} -eq 0 ]] || [[ -z "${dnf[0]:-}" ]]; then
        echo "  (none)"
    else
        echo "  ${dnf[*]}"
    fi
    echo ""
}

# ═══════════════════════════════════════════════════════════════════════
#  INTERNAL — Status
# ═══════════════════════════════════════════════════════════════════════

do_status() {
    local profile="$1"
    local image_name
    image_name=$(profile_image "$profile")
    local phome
    phome=$(profile_home "$(profile_image_owner "$profile")")
    local vol_local
    vol_local=$(profile_vol_local "$profile")
    local vol_rootconf
    vol_rootconf=$(profile_vol_rootconf "$profile")
    local desc
    desc=$(get_profile_var "$profile" DESCRIPTION)

    echo ""
    info "=== Profile: ${profile} ==="
    echo "  ${desc}"

    echo ""
    echo "Configuration:"
    echo "  Sandbox base:  ${SANDBOX_BASE}"
    echo "  Profile home:  ${phome}"
    echo "  Base OS:       ${BASE_OS}"
    local status_ram
    status_ram=$(get_profile_var "$profile" RAM)
    local status_cpus
    status_cpus=$(get_profile_var "$profile" CPUS)
    echo "  RAM:           ${status_ram:-${DEFAULT_RAM}} MiB"
    echo "  CPU:           ${status_cpus:-all}"

    echo ""
    echo "Images:"
    echo -n "  Base:    "
    if pcmd image exists "${BASE_IMAGE_NAME}" 2>/dev/null; then
        pcmd images "${BASE_IMAGE_NAME}" --format "{{.Repository}}:{{.Tag}}  {{.Size}}" 2>/dev/null | head -n 1
    else
        echo "not built"
    fi
    echo -n "  Profile: "
    if pcmd image exists "${image_name}" 2>/dev/null; then
        pcmd images "${image_name}" --format "{{.Repository}}:{{.Tag}}  {{.Size}}" 2>/dev/null | head -n 1
        local built by
        built=$(image_label "$image_name" dev-sandbox.image-version)
        by=$(image_label "$image_name" dev-sandbox.version)
        echo "           version ${built:-none} (now $(image_version "$profile")), built by dev-sandbox ${by:-before 1.2.0}"
    else
        echo "not built"
    fi

    echo ""
    echo "Volumes:"
    for v in  "${vol_rootconf}" "${vol_local}"; do
        if pcmd volume exists "$v" 2>/dev/null; then
            echo "  ✓ $v"
        else
            echo "  ✗ $v (missing)"
        fi
    done
    local extra_vols=()
    get_profile_array_ref "$profile" VOLUMES extra_vols
    for vdir in "${extra_vols[@]}"; do
        if [[ -n "$vdir" && "$vdir" != .local@* ]]; then
            local vname; vname=$(profile_vol "$profile" "$vdir")
            if pcmd volume exists "$vname" 2>/dev/null; then
                echo "  ✓ $vname (~/${vdir%@*})"
            else
                echo "  ✗ $vname (missing)"
            fi
        fi
    done

    echo ""
    echo "Build files:"
    if [[ -d "${phome}" ]]; then
        echo "  ✓ ${phome}/"
        ls -1 "${phome}/" | sed 's/^/    /'
    else
        echo "  ✗ ${phome}/ (missing)"
    fi

    echo ""
    echo "System:"
    echo "  libkrun: $(rpm -q libkrun 2>/dev/null || echo 'not installed')"
    echo "  crun:    $(crun --version 2>/dev/null | head -1 || echo 'not installed')"
    echo ""
}

# ═══════════════════════════════════════════════════════════════════════
#  INTERNAL — Help
#  Usage text and examples
# ═══════════════════════════════════════════════════════════════════════

usage() {
    cat << EOF

${CYAN}dev-sandbox${NC} — Sandboxed AI Coding Agents with Podman & krun microVMs

${GREEN}Syntax:${NC}
  dev-sandbox [OPTIONS]
  dev-sandbox [OPTIONS] <command>
  Options go before the command: dev-sandbox -p research build

${GREEN}Commands:${NC}
  (none)                  Start sandbox container/microVM (default)
  build [-f]              Build profile image (-f: rebuild without cache)
  profiles                List all configured profiles
  info                    Show the resolved settings of a profile (-p)
  ls                      List currently running sandboxes
  exec [-s NAME] [cmd ...] Open a shell (or run cmd) as dev in a running sandbox:
                          -s/--session NAME from "ls", default: this directory's
  -- cmd ...              Start a new sandbox and run cmd instead of a shell
  status                  Show system status and image/volume health
  clean [--purge]         Remove image and build files (--purge: also its volumes, not the shared ones)
  help                    Show this help message
  version                 Show version

${GREEN}Profile & Config:${NC}
  -p <profile>            Select profile (default: ${DEFAULT_PROFILE})
  --config PATH[,PATH...] Source config/profile scripts (repeatable; comma-separated list)
                          Runs on the host: files inside the current project are refused

${GREEN}Runtime & Isolation:${NC}
  --krun                  Force krun microVM isolation (default)
  --no-krun               Use standard container (shares host kernel)
  --tsi                   krun: TSI instead of passt networking, if passt does not work
                          (no firewall). Ignored in a standard container
  --ram MiB               Memory limit (default: ${DEFAULT_RAM})
  --cpus N                CPU core limit (default: ${DEFAULT_CPUS:-all})
  --force                 Terminate existing session for directory and restart

${GREEN}Network Control:${NC}
  --net open              Unrestricted outbound access (default)
  --net internet          Internet, but not the local network and the host
                          (--allow host:port makes an exception; no IPv6)
  --net locked            Block all outbound traffic (loopback only)
  --allow host:port       Allow only specified egress destination (repeatable)
                          Names are resolved once at start (IPv4 only); if a
                          CDN changes its IPs later, restart the sandbox
  --allow-dns [SERVER]    Allow DNS (default auto = resolv.conf; or IP[:port];
                          a host name needs --allow-dns=NAME)

${GREEN}Services & Environment:${NC}
  --proxy PORT            Shortcut: route all traffic via host SOCKS5 proxy
  --run-privoxy           Enable Privoxy HTTP proxy (:8118)
  --no-privoxy            Disable Privoxy (override profile)
  --privoxy-socks host:p  Upstream SOCKS proxy for Privoxy
  --ssh-port PORT         Enable SSH server on host port (0 = disabled)
  --ssh-key PATH          Install public key for passwordless SSH access
  --env KEY=VALUE         Set environment variable inside container (repeatable; -e)
  --env KEY               Forward host environment variable (repeatable; -e)

${GREEN}Examples:${NC}
  dev-sandbox                                 Claude profile, full internet
  dev-sandbox -p research --net locked        Untrusted agent, complete isolation
  dev-sandbox --config my-agents.sh -p coder  Use custom profile from external file
  dev-sandbox --proxy 1080                    Route all traffic via host SOCKS proxy

${GREEN}Architecture:${NC}
  Base image (shared)  ←  DNF packages, external tools, user setup
       ↓
  Profile image        ←  agents, extra packages, entrypoint
       ↓
  krun microVM         ←  own kernel, passt networking (default)
  or container         ←  shared host kernel (--no-krun)

EOF
}

# ═══════════════════════════════════════════════════════════════════════
#  MAIN — Argument parsing, conflict checks, dispatch
#  Supports both --opt value and --opt=value formats
# ═══════════════════════════════════════════════════════════════════════

# Pre-scan for --config (must load before profile validation)
# Config file lookup: the name as given, then with .sh / .conf appended.
# A bare name is searched in ~/.dev-sandbox/ (SANDBOX_BASE) only; a path
# (../x, /abs/x) is used as given. So `--config run_ssh_proxy` finds
# ~/.dev-sandbox/run_ssh_proxy.conf, and `--config ../local` finds ../local.sh.
_resolve_config() {
    local cfg="$1" base c bases=("${SANDBOX_BASE}/")
    # A bare name is looked up in ~/.dev-sandbox only — never in the current
    # directory, where a cloned (untrusted) repo could shadow it with code that
    # runs on the host. Files elsewhere need an explicit path: ../x.sh or /path/x.sh
    [[ "$cfg" == */* ]] && bases=("")
    for base in "${bases[@]}"; do
        for c in "$cfg" "$cfg.sh" "$cfg.conf"; do
            if [[ -f "${base}${c}" ]]; then
                echo "${base}${c}"
                return 0
            fi
        done
    done
    echo ""
}

# Config (or a link to it) in the current project: the sandbox could change it
_config_in_project() {
    local project base p
    project="$(pwd -P)"
    base="$(realpath -m "$SANDBOX_BASE")"
    for p in "$(realpath "$1")" "$(realpath "$(dirname "$1")")/"; do
        [[ "$p" != "${base}/"* && "$p" == "${project%/}/"* ]] && return 0
    done
    return 1
}

# Load one or more configs given as a comma-separated list (e.g.
# "--config run_ssh_proxy,bg_color"). Each entry is resolved and sourced in order.
LOADED_CONFIGS=""
_load_configs() {
    local list="$1" cfg resolved
    IFS=',' read -ra _cfgs <<< "$list"
    for cfg in "${_cfgs[@]}"; do
        [[ -n "$cfg" ]] || continue
        resolved=$(_resolve_config "$cfg")
        if [[ -n "$resolved" ]]; then
            if _config_in_project "$resolved"; then
                err "Refusing config inside the current project: ${resolved}"
                err "The sandbox can change it, but it runs on the host — move it to ${SANDBOX_BASE}/"
                exit 1
            fi
            echo "Load $(realpath "$resolved")"
            LOADED_CONFIGS+="${LOADED_CONFIGS:+,}${cfg}"      # for own_command
            source "$resolved"
        else
            echo "✗ Config file not found: $cfg" >&2
            echo "  Searched $cfg (and .sh/.conf) in ${SANDBOX_BASE} — for another place give a path (/path/$cfg)" >&2
            exit 1
        fi
    done
}

# ═══════════════════════════════════════════════════════════════════════
#  Run hooks — pre/post-run extension points
#
#  A --config file registers hook functions by name:
#     PRE_RUN_HOOKS+=(my_pre)    # runs just before `pcmd run`, $1 = profile
#     POST_RUN_HOOKS+=(my_post)  # runs after the container exits (also on Ctrl-C)
#
#  A pre-run hook may append podman flags to HOOK_PODMAN_ARGS (global + dynamic,
#  spliced into `pcmd run` before the image name — unlike the static per-profile
#  PROFILE_<p>_PODMAN_ARGS). A pre-run error aborts the run; a post-run error is
#  only reported and the rest still run.
#
#  Usage example — copy into a --config file and uncomment:
#     _my_pre() {                                           # $1 = profile
#         _MY_DIR=$(mktemp -d)                              # set something up
#         HOOK_PODMAN_ARGS+=(-v "${_MY_DIR}:/run/sandbox")  # expose it (optional)
#         echo "> start"
#     }
#     _my_post() {                                          # tear the same down
#         rm -rf "${_MY_DIR:-/nonexistent}"
#         echo "> end"
#     }
#     PRE_RUN_HOOKS+=(_my_pre)
#     POST_RUN_HOOKS+=(_my_post)
# ═══════════════════════════════════════════════════════════════════════
declare -ga PRE_RUN_HOOKS=()
declare -ga POST_RUN_HOOKS=()

# Runs every registered post-run hook; one failing hook does not stop the rest.
_sandbox_teardown() {
    local _h
    for _h in "${POST_RUN_HOOKS[@]}"; do
        [[ -n "$_h" ]] || continue
        declare -F "$_h" >/dev/null || continue
        "$_h" || warn "run hook '$_h' failed"
    done
}

_args=("$@")
for (( _i=0; _i<${#_args[@]}; _i++ )); do
    case "${_args[$_i]}" in
        --config=*)
            _load_configs "${_args[$_i]#*=}"
            ;;
        --config)
            _cfg="${_args[$((_i+1))]:-}"
            if [[ -z "$_cfg" ]]; then
                echo "✗ Missing config file path after --config" >&2; exit 1
            fi
            _load_configs "$_cfg"
            ((_i++)) || true
            ;;
        # After "--" or a command, --config belongs to that command: never source it
        --) break ;;
        # Skip option values (add new options with a value here too)
        --net|--allow|--privoxy-socks|--ssh-port|--ssh-key|--ram|--cpus|--proxy|--env|-e|-p)
            ((_i++)) || true
            ;;
        --allow-dns)
            if [[ "${_args[$((_i+1))]:-}" =~ ^(auto|[0-9.]+)(:[0-9]+)?$ ]]; then ((_i++)) || true; fi
            ;;
        -*) ;;
        *) break ;;
    esac
done

# Re-derive default profile (config may have changed ALL_PROFILES)
if [[ ${#ALL_PROFILES[@]} -eq 0 ]]; then
    echo "✗ ALL_PROFILES is empty — define at least one profile" >&2
    exit 1
fi
check_profile_definitions
DEFAULT_PROFILE="${ALL_PROFILES[0]}"
PROFILE="${DEFAULT_PROFILE}"
USE_KRUN=true
KRUN_CLI_SET=""             # Set to "true" when --krun/--no-krun is used
TSI_OVERRIDE=false          # --tsi (force TSI networking, skip passt)
NET_MODE=""                 # open, internet, locked, filtered (empty = profile default → open)
ALLOW_DESTINATIONS=()       # --allow host:port (repeatable)
PRIVOXY_SOCKS_OVERRIDE=""   # --privoxy-socks host:port
SSH_PORT_OVERRIDE=""        # --ssh-port PORT
SSH_KEY_OVERRIDE=""         # --ssh-key /path/to/key.pub
PRIVOXY_OVERRIDE=""         # --run-privoxy / --no-privoxy
RAM_OVERRIDE=""             # --ram MiB
CPUS_OVERRIDE=""            # --cpus N
FORCE_RUN=false             # --force
DNS_OVERRIDE=""             # --allow-dns [resolver]
PROXY_SHORTCUT=""           # --proxy PORT (shortcut for --allow + --run-privoxy + --privoxy-socks)
ENV_OVERRIDES=()            # --env KEY=VALUE (repeatable)

# Helper: extract value from --opt=value or --opt value
parse_opt_value() {
    local opt="$1"
    if [[ "$opt" == *=* ]]; then
        echo "${opt#*=}"
        return 0
    fi
    return 1
}

while [[ "${1:-}" == -* ]]; do
    case "${1:-}" in
        --config|--config=*)
            # Already processed in pre-scan above — skip
            val=""
            if val=$(parse_opt_value "$1"); then shift
            elif [[ -n "${2:-}" ]]; then val="$2"; shift 2
            else shift; fi
            ;;
        --no-krun)
            USE_KRUN=false
            KRUN_CLI_SET=true
            shift
            ;;
        --krun)
            USE_KRUN=true
            KRUN_CLI_SET=true
            shift
            ;;
        --tsi)
            TSI_OVERRIDE=true
            shift
            ;;
        --net|--net=*)
            val=""
            if val=$(parse_opt_value "$1"); then shift
            elif [[ -n "${2:-}" ]]; then val="$2"; shift 2
            else err "Missing mode. Usage: --net open|internet|locked"; exit 1; fi
            case "$val" in
                open|internet|locked) NET_MODE="$val" ;;
                *) err "Unknown mode: $val (use: open, internet, locked)"; exit 1 ;;
            esac
            ;;
        --allow|--allow=*)
            val=""
            if val=$(parse_opt_value "$1"); then shift
            elif [[ -n "${2:-}" ]]; then val="$2"; shift 2
            else err "Missing address. Usage: --allow host:port"; exit 1; fi
            ALLOW_DESTINATIONS+=("$val")
            ;;
        --privoxy-socks|--privoxy-socks=*)
            val=""
            if val=$(parse_opt_value "$1"); then shift
            elif [[ -n "${2:-}" ]]; then val="$2"; shift 2
            else err "Missing address. Usage: --privoxy-socks host:port"; exit 1; fi
            PRIVOXY_SOCKS_OVERRIDE="$val"
            ;;
        --ssh-port|--ssh-port=*)
            val=""
            if val=$(parse_opt_value "$1"); then shift
            elif [[ -n "${2:-}" ]]; then val="$2"; shift 2
            else err "Missing port. Usage: --ssh-port PORT"; exit 1; fi
            SSH_PORT_OVERRIDE="$val"
            ;;
        --ssh-key|--ssh-key=*)
            val=""
            if val=$(parse_opt_value "$1"); then shift
            elif [[ -n "${2:-}" ]]; then val="$2"; shift 2
            else err "Missing path. Usage: --ssh-key ~/.ssh/id_ed25519.pub"; exit 1; fi
            SSH_KEY_OVERRIDE="$val"
            ;;
        --run-privoxy)
            PRIVOXY_OVERRIDE="true"
            shift
            ;;
        --no-privoxy)
            PRIVOXY_OVERRIDE="false"
            shift
            ;;
        --ram|--ram=*)
            val=""
            if val=$(parse_opt_value "$1"); then shift
            elif [[ -n "${2:-}" ]]; then val="$2"; shift 2
            else err "Missing value. Usage: --ram 8192"; exit 1; fi
            RAM_OVERRIDE="$val"
            ;;
        --cpus|--cpus=*)
            val=""
            if val=$(parse_opt_value "$1"); then shift
            elif [[ -n "${2:-}" ]]; then val="$2"; shift 2
            else err "Missing value. Usage: --cpus 8"; exit 1; fi
            CPUS_OVERRIDE="$val"
            ;;
        --force)
            FORCE_RUN=true
            shift
            ;;
        --allow-dns|--allow-dns=*)
            val=""
            if val=$(parse_opt_value "$1"); then
                DNS_OVERRIDE="$val"; shift
            elif [[ "${2:-}" =~ ^(auto|[0-9.]+)(:[0-9]+)?$ ]]; then
                # only auto / IPv4 (+ :port) — so "--allow-dns exec"
                # does not swallow the command; names need --allow-dns=NAME
                DNS_OVERRIDE="$2"; shift 2
            else
                DNS_OVERRIDE="auto"; shift
            fi
            ;;
        --proxy|--proxy=*)
            val=""
            if val=$(parse_opt_value "$1"); then shift
            elif [[ -n "${2:-}" ]]; then val="$2"; shift 2
            else err "Missing port. Usage: --proxy 1080"; exit 1; fi
            PROXY_SHORTCUT="$val"
            ;;
        --env|--env=*|-e|-e=*)
            val=""
            if val=$(parse_opt_value "$1"); then shift
            elif [[ -n "${2:-}" ]]; then val="$2"; shift 2
            else err "Missing value. Usage: --env KEY=VALUE"; exit 1; fi
            ENV_OVERRIDES+=("$val")
            ;;
        -p|-p=*)
            val=""
            if val=$(parse_opt_value "$1"); then shift
            elif [[ -n "${2:-}" ]]; then val="$2"; shift 2
            else err "Missing profile name. Usage: dev-sandbox -p <profile>"; err "Available: ${ALL_PROFILES[*]}"; exit 1; fi
            PROFILE="$val"

            local_valid=false
            for p in "${ALL_PROFILES[@]}"; do
                if [[ "$p" == "$PROFILE" ]]; then
                    local_valid=true
                    break
                fi
            done
            if [[ "$local_valid" != "true" ]]; then
                err "Unknown profile: ${PROFILE}"
                err "Available: ${ALL_PROFILES[*]}"
                exit 1
            fi
            ;;
        --)
            shift
            RUN_CMD=true          # everything after -- is the command to run
            break
            ;;
        -h|-help|--help)
            usage
            exit 0
            ;;
        --version)
            echo "dev-sandbox v${VERSION}"
            exit 0
            ;;
        -*)
            err "Unknown option: $1"
            err "Run 'dev-sandbox help' for usage"
            exit 1
            ;;
    esac
done

# --allow: host:port, :port or port (also a range or comma-separated list)
IFS=',' read -ra _items <<< "$(IFS=','; echo "${ALLOW_DESTINATIONS[*]}")"
for _d in "${_items[@]}"; do
    if [[ "$_d" =~ ^([A-Za-z0-9_][A-Za-z0-9._-]*:|:)?([0-9]{1,5})(-([0-9]{1,5}))?$ ]]; then
        _lo=$((10#${BASH_REMATCH[2]})); _hi=$((10#${BASH_REMATCH[4]:-$_lo}))
        (( 1 <= _lo && _lo <= _hi && _hi <= 65535 )) && continue
    fi
    err "Invalid --allow '${_d}': use host:port, for example github.com:443 (no https://, no path, no *)"
    exit 1
done
if [[ "$NET_MODE" == "open" ]] && [[ ${#ALLOW_DESTINATIONS[@]} -gt 0 ]]; then
    err "--net open and --allow are mutually exclusive"
    err "Use --allow alone: it blocks everything else"
    exit 1
fi

# Expand --proxy shortcut (before auto-filter)
if [[ -n "$PROXY_SHORTCUT" ]]; then
    ALLOW_DESTINATIONS+=("host.containers.internal:${PROXY_SHORTCUT}")
    PRIVOXY_OVERRIDE="true"
    PRIVOXY_SOCKS_OVERRIDE="host.containers.internal:${PROXY_SHORTCUT}"
fi

# --allow implicitly sets filtered mode
if [[ ${#ALLOW_DESTINATIONS[@]} -gt 0 ]] && [[ -z "$NET_MODE" ]]; then
    NET_MODE="filtered"
fi

# Parameter validation
if [[ -n "$SSH_PORT_OVERRIDE" ]] && ! [[ "$SSH_PORT_OVERRIDE" =~ ^[0-9]+$ ]]; then
    err "--ssh-port must be a number: $SSH_PORT_OVERRIDE"
    exit 1
fi
if [[ -n "$RAM_OVERRIDE" ]] && ! [[ "$RAM_OVERRIDE" =~ ^[0-9]+$ ]]; then
    err "--ram must be a number: $RAM_OVERRIDE"
    exit 1
fi
if [[ -n "$CPUS_OVERRIDE" ]] && ! [[ "$CPUS_OVERRIDE" =~ ^[0-9]+$ ]]; then
    err "--cpus must be a number: $CPUS_OVERRIDE"
    exit 1
fi
if [[ -n "$PROXY_SHORTCUT" ]] && ! [[ "$PROXY_SHORTCUT" =~ ^[0-9]+$ ]]; then
    err "--proxy must be a port number: $PROXY_SHORTCUT"
    exit 1
fi

# Conflict detection
# TSI check must account for profile-resolved NET_MODE
_effective_net="$NET_MODE"
if [[ -z "$_effective_net" ]]; then
    _effective_net=$(get_profile_var "$PROFILE" NET_MODE)
fi
_effective_net="${_effective_net:-open}"

# --tsi is about krun: a standard container ignores it
[[ "$(effective_krun "$PROFILE")" == "true" ]] || TSI_OVERRIDE=false
if [[ "$TSI_OVERRIDE" == "true" ]] && [[ "$_effective_net" != "open" || ${#ALLOW_DESTINATIONS[@]} -gt 0 ]]; then
    err "--tsi and network restrictions are incompatible"
    err "TSI bypasses nftables — firewall rules have no effect"
    err "Remove --tsi or use --no-krun for working firewall"
    exit 1
fi
if [[ "$NET_MODE" == "locked" ]] && [[ ${#ALLOW_DESTINATIONS[@]} -gt 0 ]]; then
    err "--net locked and --allow are mutually exclusive"
    err "Use --net locked (no exceptions) or --allow (with exceptions)"
    exit 1
fi
if [[ "$NET_MODE" == "locked" ]] && [[ -n "$DNS_OVERRIDE" ]]; then
    err "--net locked and --allow-dns are mutually exclusive"
    exit 1
fi
if [[ "$NET_MODE" == "locked" ]] && [[ "$PRIVOXY_OVERRIDE" == "true" ]]; then
    err "--net locked and --run-privoxy are mutually exclusive"
    err "--net locked blocks all traffic, including Privoxy"
    err "Use --proxy PORT to route traffic through proxy with firewall"
    exit 1
fi

# dev-sandbox [OPTIONS] -- cmd args...  → run cmd in a new sandbox
if [[ "${RUN_CMD:-false}" == true ]]; then
    do_run "$PROFILE" "$@"
    exit $?
fi

# "clean --purge -p agy" must not purge the default profile
check_command_args() {   # COMMAND "ALLOWED ARGS" ARGS...
    local cmd="$1" allowed=" $2 " arg
    for arg in "${@:3}"; do
        [[ "$allowed" == *" ${arg} "* ]] && continue
        err "Unexpected argument for '${cmd}': '${arg}'"
        err "Options go before the command: dev-sandbox -p <profile> ${cmd}"
        exit 1
    done
}
case "${1:-}" in
    build)               check_command_args "$1" "-f" "${@:2}" ;;
    clean)               check_command_args "$1" "--purge" "${@:2}" ;;
    status|info|ls|list|profiles|help|version)
                         check_command_args "$1" "" "${@:2}" ;;
esac

case "${1:-}" in
    build)
        shift
        check_prereqs
        do_build "$PROFILE" "${1:-}"
        ;;
    clean)      shift; do_clean "$PROFILE" "$@" ;;
    status)     do_status "$PROFILE" ;;
    info)       check_prereqs; do_info "$PROFILE" ;;
    ls|list)    do_list ;;
    exec)       shift; do_exec "$PROFILE" "$@" ;;
    profiles)   do_profiles ;;
    help|--help|-h) usage ;;
    version)  echo "dev-sandbox v${VERSION}" ;;
    *)
        # Check if argument is a profile name (common mistake: forgetting -p)
        if [[ -n "${1:-}" ]]; then
            for p in "${ALL_PROFILES[@]}"; do
                if [[ "$p" == "$1" ]]; then
                    err "Did you mean: dev-sandbox -p $1"
                    exit 1
                fi
            done
            # Unknown command — not a profile, not a known subcommand
            err "Unknown command: $1"
            err "Run 'dev-sandbox help' for usage"
            exit 1
        fi
        # No check_prereqs here: do_run runs it only when it must build.
        do_run "$PROFILE" "$@"
        ;;
esac; exit $?   # same line: bash must not read on, the script may have been replaced meanwhile
