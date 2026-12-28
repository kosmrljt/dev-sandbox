#!/usr/bin/env bash
# ==============================================================================
# setup-root.sh PART — installs one part of the RE toolchain (as root, at build)
# ==============================================================================
#   ghidra   Ghidra, PyGhidra, yq, Python libraries for binaries   (always)
#   dotnet   .NET runtime, ilspycmd
#   python   pycdc, pyinstxtractor
#   mcp      GhidraMCP: Ghidra extension + bridge
#   web      Chromium without a window, jsdom, Playwright
#   cv       OpenCV, SciPy, matplotlib, ffmpeg, tesseract
#   jadx     jadx (Java and Android decompiler)
#   cutter   Cutter
#   imhex    ImHex
#
# Every part is its own layer in the image. RE_PARTS in decompile.sh selects them.
# RE_VERSIONS=pinned installs the versions from versions.env, RE_VERSIONS=latest the
# newest. What was installed is recorded in /opt/versions.env.
# A file in ./vendor is used instead of a download (see vendor/README.md).
#
# An error stops the build: a part that you selected is never silently missing.
# ==============================================================================
set -euo pipefail

SETUP="$(cd "$(dirname "$0")" && pwd)"
VENDOR="$SETUP/vendor"
INSTALLED=/opt/versions.env

# Caches go to a temporary home that is removed at the end
export HOME=/tmp/root-home PIP_BREAK_SYSTEM_PACKAGES=1 PIP_NO_CACHE_DIR=1
mkdir -p "$HOME" /usr/local/bin /usr/share/applications
trap 'rm -rf "$HOME" /tmp/setup' EXIT
mkdir -p /tmp/setup

# ── versions ─────────────────────────────────────────────────────────────────
[[ -f "$INSTALLED" ]] || cp "$SETUP/versions.env" "$INSTALLED"
source "$SETUP/versions.env"
case "${RE_VERSIONS:-pinned}" in
    pinned) LATEST=false ;;
    latest) LATEST=true ;;
    *) echo "RE_VERSIONS must be pinned or latest, not '${RE_VERSIONS}'" >&2; exit 1 ;;
esac

# record KEY VALUE — write the installed version to /opt/versions.env
record() {
    awk -v key="$1" -v line="$1=\"$2\"" \
        'index($0, key "=") == 1 { print line; done = 1; next } { print } END { if (!done) print line }' \
        "$INSTALLED" > /tmp/setup/versions
    cat /tmp/setup/versions > "$INSTALLED"
    log "$1 = $2"
}

# ── helpers ──────────────────────────────────────────────────────────────────
log() { printf '\033[1;36m  [i]\033[0m \033[1m%s\033[0m\n' "$*"; }
die() { printf '\033[1;31m  [✗] %s\033[0m\n' "$*" >&2; exit 1; }

packages() { log "dnf packages: $*"; dnf install -y --setopt=max_parallel_downloads=10 "$@" && dnf clean all; }

# latest_asset OWNER/REPO REGEX — download URL in the latest GitHub release
latest_asset() {
    curl -fsSL "https://api.github.com/repos/$1/releases/latest" | grep -oE "https://[^\"]*/$2" | head -n 1 || true
}

# fetch NAME OWNER/REPO REGEX VENDOR_GLOB TARGET — file from vendor/, the pinned
# NAME_URL (checked against NAME_SHA256) or the latest release
fetch() {
    local target="$5" url="${1}_URL" sum="${1}_SHA256" file
    file=$(compgen -G "$VENDOR/$4" | head -n 1 || true)
    if [[ -n "$file" ]]; then
        log "from vendor/: $(basename "$file")"
        cp "$file" "$target"
        record "$url" "vendor/$(basename "$file")"
        return
    fi
    if [[ "$LATEST" == true ]]; then
        printf -v "$url" '%s' "$(latest_asset "$2" "$3")"
        [[ -n "${!url}" ]] || die "no download found in the latest release of $2"
    fi
    log "download: ${!url}"
    curl -fsSL --retry 3 -o "$target" "${!url}"
    if [[ "$LATEST" == true ]]; then
        printf -v "$sum" '%s' "$(sha256sum "$target" | cut -d' ' -f1)"
    fi
    echo "${!sum}  $target" | sha256sum -c --quiet - || die "wrong checksum: ${!url}"
    record "$url" "${!url}"
    record "$sum" "${!sum}"
}

# checkout NAME URL DIR — git clone at the pinned NAME_REF or the latest commit
checkout() {
    local ref="${1}_REF"
    git clone -q "$2" "$3"
    [[ "$LATEST" == true ]] || git -C "$3" checkout -q --detach "${!ref}"
    record "$ref" "$(git -C "$3" rev-parse HEAD)"
}

# pip_part NAME — install the packages listed in PY_NAME
pip_part() {
    local var="PY_$1" spec specs=() installed=()
    for spec in ${!var}; do
        if [[ "$LATEST" == true ]]; then specs+=("${spec%%==*}"); else specs+=("$spec"); fi
    done
    log "installing Python packages: ${specs[*]}"
    pip install "${specs[@]}"
    for spec in "${specs[@]}"; do
        installed+=("${spec%%==*}==$(python3 -c 'import sys; from importlib.metadata import version; print(version(sys.argv[1]))' "${spec%%==*}")")
    done
    record "$var" "${installed[*]}"
}

# as_dev COMMAND... — check that the user of the sandbox can run a tool
as_dev() {
    local home; home=$(mktemp -d -p /tmp/setup); chown dev "$home"; chmod 755 /tmp/setup
    (cd / && runuser -u dev -- env HOME="$home" DOTNET_ROOT=/opt/dotnet DOTNET_CLI_TELEMETRY_OPTOUT=1 "$@") \
        || die "user dev cannot run: $*"
}

# desktop NAME COMMAND COMMENT — entry in the XFCE menu
desktop() {
    cat > "/usr/share/applications/$1.desktop" << EOF
[Desktop Entry]
Type=Application
Name=$1
Exec=$2
Comment=$3
Terminal=false
Categories=Development;Utility;
Icon=applications-engineering
EOF
}

# ── parts ────────────────────────────────────────────────────────────────────
part_ghidra() {
    fetch GHIDRA NationalSecurityAgency/ghidra 'ghidra_[^"]*_PUBLIC_[^"]*\.zip' 'ghidra_*_PUBLIC_*.zip' /tmp/setup/ghidra.zip
    log "unpacking Ghidra to /opt/ghidra"
    unzip -q /tmp/setup/ghidra.zip -d /opt
    mv /opt/ghidra_*_PUBLIC /opt/ghidra
    ln -sf /opt/ghidra/support/analyzeHeadless /usr/local/bin/analyzeHeadless
    ln -sf /opt/ghidra/ghidraRun /usr/local/bin/ghidraRun
    desktop Ghidra /usr/local/bin/ghidraRun "Software reverse engineering suite"

    # PyGhidra: the wheel that comes with this Ghidra
    local dist=/opt/ghidra/Ghidra/Features/PyGhidra/pypkg/dist
    pip install --no-index -f "$dist" pyghidra || pip install -f "$dist" pyghidra

    # yq keeps the comments in decompile.yaml (unlike the package of the distribution)
    fetch YQ mikefarah/yq 'yq_linux_amd64' yq_linux_amd64 /tmp/setup/yq
    install -m 755 /tmp/setup/yq /usr/local/bin/yq

    pip_part GHIDRA
    ln -sfn /opt/ctx/scripts /opt/scripts
    as_dev yq --version
}

part_dotnet() {
    packages libicu
    export DOTNET_ROOT=/opt/dotnet DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1
    if [[ -d "$VENDOR/dotnet" ]]; then
        cp -a "$VENDOR/dotnet" /opt/dotnet
    else
        curl -fsSL --retry 3 -o /tmp/setup/dotnet-install.sh https://dot.net/v1/dotnet-install.sh
        local want=(--version "$DOTNET_VER")
        if [[ "$LATEST" == true ]]; then want=(--channel LTS); fi
        log "installing the .NET SDK"
        bash /tmp/setup/dotnet-install.sh "${want[@]}" --install-dir /opt/dotnet
    fi
    record DOTNET_VER "$(/opt/dotnet/dotnet --version)"

    local want_tool=(--version "$ILSPYCMD_VER")
    if [[ "$LATEST" == true ]]; then want_tool=(); fi
    log "installing ilspycmd"
    /opt/dotnet/dotnet tool install ilspycmd "${want_tool[@]}" --tool-path /opt/dotnet-tools
    record ILSPYCMD_VER "$(/opt/dotnet/dotnet tool list --tool-path /opt/dotnet-tools | awk '$1 == "ilspycmd" { print $2 }')"
    ln -sf /opt/dotnet/dotnet /usr/local/bin/dotnet
    ln -sf /opt/dotnet-tools/ilspycmd /usr/local/bin/ilspycmd
    # NuGet unpacks programs so that only their owner (root) may run them
    chmod -R a+rX /opt/dotnet /opt/dotnet-tools

    # The SDK (most of the size) is only needed to install the tool: remove it if
    # ilspycmd works without it
    local dir sdk=/tmp/setup/sdk
    mkdir "$sdk"
    for dir in sdk sdk-manifests packs templates; do
        [[ ! -d "/opt/dotnet/$dir" ]] || mv "/opt/dotnet/$dir" "$sdk/"
    done
    if (as_dev ilspycmd --version); then
        log "SDK removed, runtime kept"
    else
        log "ilspycmd needs the SDK, keeping it"
        cp -a "$sdk/." /opt/dotnet/
        as_dev ilspycmd --version
    fi
}

part_python() {
    if [[ -d "$VENDOR/pycdc" ]]; then
        cp -a "$VENDOR/pycdc" /tmp/setup/pycdc
        record PYCDC_REF vendor/pycdc
    else
        checkout PYCDC https://github.com/zrax/pycdc /tmp/setup/pycdc
    fi
    log "building pycdc"
    cmake -S /tmp/setup/pycdc -B /tmp/setup/pycdc/build -DCMAKE_BUILD_TYPE=Release
    cmake --build /tmp/setup/pycdc/build -j"$(nproc)"
    install -m 755 /tmp/setup/pycdc/build/pycdc /tmp/setup/pycdc/build/pycdas /usr/local/bin/
    pip_part PYTHON
    as_dev sh -c 'command -v pycdc && command -v pyinstxtractor-ng'
}

# bethington/ghidra-mcp: extension and bridge from the same commit
part_mcp() {
    packages maven
    pip install uv
    checkout GHIDRA_MCP https://github.com/bethington/ghidra-mcp /tmp/setup/ghidra-mcp
    cd /tmp/setup/ghidra-mcp
    log "building the Ghidra extension with Maven (takes a while)"
    python3 -m tools.setup ensure-prereqs --ghidra-path /opt/ghidra
    python3 -m tools.setup build
    unzip -q -o target/GhidraMCP-*.zip -d /opt/ghidra/Ghidra/Extensions
    log "installing the MCP bridge"
    pip install .
    cd /
    rm -rf /root/.m2        # Maven does not follow $HOME
    as_dev sh -c 'command -v bridge-mcp-ghidra'
}

# To check generated pages: chromium-headless (dnf) for screenshots, jsdom for buttons
# and sliders in Node, Playwright for clicks. Playwright uses the same Chromium:
#   p.chromium.launch(executable_path="/usr/lib64/chromium-browser/headless_shell")
part_web() {
    packages chromium-headless
    ln -sf /usr/lib64/chromium-browser/headless_shell /usr/local/bin/chromium-headless
    if [[ "$LATEST" == true ]]; then JSDOM_VER=latest; fi
    log "installing jsdom"
    npm install -g --prefix /usr/local "jsdom@$JSDOM_VER"
    record JSDOM_VER "$(node -p 'require("/usr/local/lib/node_modules/jsdom/package.json").version')"
    echo 'export NODE_PATH="/usr/local/lib/node_modules${NODE_PATH:+:$NODE_PATH}"' > /etc/profile.d/node-global.sh
    as_dev env NODE_PATH=/usr/local/lib/node_modules node -e 'require("jsdom")'
    pip_part WEB
}

part_jadx() {
    fetch JADX skylot/jadx 'jadx-[0-9][^"]*\.zip' 'jadx-*.zip' /tmp/setup/jadx.zip
    mkdir -p /opt/jadx
    unzip -q /tmp/setup/jadx.zip -d /opt/jadx
    ln -sf /opt/jadx/bin/jadx /opt/jadx/bin/jadx-gui /usr/local/bin/
    desktop jadx /usr/local/bin/jadx-gui "Java/APK decompiler"
    as_dev jadx --version
}

# app_image NAME COMMENT — wrapper and menu entry for /opt/NAME.AppImage. AppImages run
# with --appimage-extract-and-run (no FUSE in the sandbox) and use the system's OpenGL.
app_image() {
    packages libxkbcommon mesa-libGL mesa-libEGL libglvnd-opengl
    chmod 755 "/opt/$1.AppImage"
    printf '#!/bin/sh\nexec /opt/%s.AppImage --appimage-extract-and-run "$@"\n' "$1" > "/usr/local/bin/${1,,}"
    chmod 755 "/usr/local/bin/${1,,}"
    desktop "$1" "/usr/local/bin/${1,,}" "$2"
}

part_cutter() {
    fetch CUTTER rizinorg/cutter 'Cutter-[^"]*Linux-x86_64\.AppImage' 'Cutter-*.AppImage' /opt/Cutter.AppImage
    app_image Cutter "Rizin GUI"
}

part_imhex() {
    fetch IMHEX WerWolv/ImHex 'imhex-[^"]*x86_64\.AppImage' 'imhex-*.AppImage' /opt/ImHex.AppImage
    app_image ImHex "Hex editor for reverse engineers"
}

part_cv() {
    packages ffmpeg-free tesseract tesseract-langpack-fra
    pip_part CV
}

# ── main ─────────────────────────────────────────────────────────────────────
part="${1:-}"
declare -F "part_$part" > /dev/null || die "unknown part '${part}' (ghidra dotnet python mcp web cv jadx cutter imhex)"
title="${part} (${RE_VERSIONS:-pinned} versions)"
line=$(printf '━%.0s' $(seq $((66 - ${#title}))))
printf '\n\033[1;34m━━━ \033[1;36m%s \033[1;34m%s\033[0m\n' "$title" "$line"
"part_$part"
printf '\033[1;32m  [✓] %s installed in %d min %02d s\033[0m\n\n' "$part" $((SECONDS / 60)) $((SECONDS % 60))
