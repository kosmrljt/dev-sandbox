# decompile.sh — dev-sandbox profile for binary reverse engineering, with a
# VNC desktop for the Ghidra GUI.
#
# DISCLAIMER: Provided solely for authorized security auditing, interoperability
# analysis, malware triage, and debugging of software you own or have explicit
# permission to inspect. The author assumes no responsibility for misuse.
#
# The scripts ship in ./decompile_src (next to this config). 
# After editing ./decompile_src: increase IMAGE_VERSION below and run
#   dev-sandbox --config decompile.sh build
#
# Layout of ./decompile_src:
#   setup/     setup-root.sh (installs the tools), versions.env, vendor/
#   scripts/   re, decompile-init, ghidra-mcp-up, ... (linked to /usr/local/bin)
#   init/      CLAUDE.md, .mcp.json, skills/ - copied into a project by decompile-init
#   docs/
# A change in setup/ installs the tools again; a change elsewhere builds in seconds.
#
# Use:    dev-sandbox --config decompile.sh
# Connect: VNC client -> 127.0.0.1:5901 (password $SANDBOX_VNC_PASS, default "sandbox").

# ── What to install ──────────────────────────────────────────────────────────
# Always: Ghidra + PyGhidra, Java, the VNC desktop (XFCE, Geany), radare2, gdb, binwalk,
#   exiftool, upx, innoextract, unshield, cabextract, yq, and the Python packages pefile,
#   capstone, lief, unicorn, duckdb.
#
# Optional, names for RE_PARTS:
#   dotnet  ilspycmd + .NET runtime          C# source from .NET programs
#   python  pycdc, pyinstxtractor            source from Python programs packed as .exe
#   mcp     GhidraMCP (built with Maven)     Claude works in the open Ghidra
#   web     Chromium (no window), jsdom,     Claude checks the pages it generates
#           Playwright
#   cv      OpenCV, SciPy, matplotlib,       programs that process images and video, OCR
#           ffmpeg, tesseract
#   jadx    jadx                             Java and Android programs (.jar, .apk)
#   cutter  Cutter                           second disassembler with a window
#   imhex   ImHex                            hex editor with a window
#
# Then run build. Add a part at the end of the list: only the new one is installed.
RE_PARTS="dotnet python mcp web"

# pinned: versions from decompile_src/setup/versions.env, known to work
# latest: newest versions; the image records them in /opt/versions.env
RE_VERSIONS="pinned"

PROFILE_decompile_DESCRIPTION="RE sandbox — Ghidra via VNC, radare2, ilspycmd, python decompilers + Claude Code"
PROFILE_decompile_COLOR="35"
# Increase the number after changing decompile_src or the packages below
PROFILE_decompile_IMAGE_VERSION="2-${RE_PARTS// /+}"
# Copied into the image (/opt/ctx) at every build
PROFILE_decompile_CTX="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/decompile_src"
PROFILE_decompile_USE_KRUN=false
PROFILE_decompile_SSH_PORT=2232

PROFILE_decompile_DNF=(
    tigervnc-server
    xfwm4 xfce4-session xfce4-panel xfce4-terminal xfdesktop xfconf xfce4-settings thunar
    dbus-x11 xorg-x11-xinit
    dejavu-sans-fonts dejavu-serif-fonts fontconfig
    gdk-pixbuf2 shared-mime-info
    gtk-update-icon-cache desktop-file-utils hicolor-icon-theme adwaita-icon-theme
    geany
    java-25-openjdk
    file binutils radare2 binwalk perl-Image-ExifTool
    gdb upx innoextract unshield cabextract
    patchelf
)
# ROOT stage (before USER dev): one step, and so one layer, for every part.
# Nothing is written to ~/.local at build.
PROFILE_decompile_TOOLS=()
_re_latest=""       # latest: a new step every day, otherwise the build cache is used
[[ "$RE_VERSIONS" != latest ]] || _re_latest=" RE_DATE=$(date +%F)"
for _part in ghidra ${RE_PARTS//ghidra/}; do
    grep -q "^part_${_part}()" "${PROFILE_decompile_CTX}/setup/setup-root.sh" \
        || { err "decompile.sh: unknown part '${_part}' in RE_PARTS"; exit 1; }
    PROFILE_decompile_TOOLS+=("# ${_part}
        RE_VERSIONS=${RE_VERSIONS}${_re_latest} bash /opt/ctx/setup/setup-root.sh ${_part}
        && rm -rf /tmp/* /tmp/.[!.]*")
done

# DEV stage (as dev) — Claude Code via its native installer into ~/.local/bin.
PROFILE_decompile_AGENTS=(
    "curl -fsSL https://claude.ai/install.sh | bash && rm -rf /tmp/* /tmp/.[!.]* "
)

PROFILE_decompile_ENV=(
    "DISPLAY=:1"
    "GHIDRA_HOME=/opt/ghidra"
    "GHIDRA_INSTALL_DIR=/opt/ghidra"
    "JAVA_HOME=/usr/lib/jvm/java-25-openjdk"
    "DOTNET_ROOT=/opt/dotnet"
    "DOTNET_ROLL_FORWARD=Major"
    "DOTNET_CLI_TELEMETRY_OPTOUT=1"
)

PROFILE_decompile_VOLUMES=(
    .claude
    .cache
    .config
    .vnc
)

PROFILE_decompile_PODMAN_ARGS=(
    --shm-size 2g
    -p 127.0.0.1:5901:5901
    --tmpfs /var/log:rw,size=50m,mode=1777
)

PROFILE_decompile_ROOT_STARTUP='
for s in /opt/ctx/scripts/*; do
    [ -x "$s" ] || chmod 755 "$s"
    ln -sf "$s" /usr/local/bin/
done
'"${PROFILE_vncgui_ROOT_STARTUP}"

# Set as the sole and default profile for this config
ALL_PROFILES=(decompile)
