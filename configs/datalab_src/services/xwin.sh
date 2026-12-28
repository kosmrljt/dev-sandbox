#!/bin/bash
# xwin — one window on the Wayland desktop with an X11 display in it, for programs
# that know only X11: Java (Swing), cv2.imshow of the opencv-python package, ...
# It has its own window manager (openbox), so menus and dialogs do not depend on
# the desktop.
#
#   xwin                            open the empty window
#   xwin with python3 camera.py     run this program in it (opens it if needed)
#   xwin stop
#
#   XWIN_SIZE=1280x800   size of the window
#   XWIN_DISPLAY=7       X11 display number

socket() { echo "/tmp/.X11-unix/X${XWIN_DISPLAY:-7}"; }

run() {
    command -v Xwayland >/dev/null || { echo "Xwayland not found: build the image again"; exit 1; }
    [[ -n "${WAYLAND_DISPLAY:-}" ]] || { echo "no Wayland desktop in this sandbox (DL_WAYLAND)"; exit 1; }
    local -a args=(-geometry "${XWIN_SIZE:-1280x800}")
    if Xwayland -help 2>&1 | grep -q -- '-decorate'; then args+=(-decorate); fi
    Xwayland ":${XWIN_DISPLAY:-7}" "${args[@]}" &
    local server=$!
    until ready; do
        kill -0 "$server" 2>/dev/null || exit 1
        sleep 0.1
    done
    if command -v openbox >/dev/null; then
        window_manager &
    fi
    wait "$server"        # until the window is closed
}

# openbox with its usual settings, but a menu of our own (right click on the background):
# the default one starts programs that are not in the sandbox and shows an error
window_manager() {
    local rc="$SVC_DIR/rc.xml" default=/etc/xdg/openbox/rc.xml
    local -a config=()
    cat > "$SVC_DIR/menu.xml" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<openbox_menu xmlns="http://openbox.org/3.4/menu">
  <menu id="root-menu" label="xwin">
    <menu id="client-list-combined-menu"/>
  </menu>
</openbox_menu>
XML
    if [[ -r "$default" ]]; then
        # one desktop (the mouse wheel would switch to an empty one); only our menu file
        sed -e 's|<number>[0-9]*</number>|<number>1</number>|' -e '/<file>.*<\/file>/d' -e "s|^ *<menu> *\$|<menu><file>$SVC_DIR/menu.xml</file>|" "$default" > "$rc"
        config=(--config-file "$rc")
    fi
    exec env -u WAYLAND_DISPLAY DISPLAY=":${XWIN_DISPLAY:-7}" openbox "${config[@]}"
}

ready() { [[ -S "$(socket)" ]]; }

with() {
    [[ $# -gt 0 ]] || { echo "usage: xwin with <command> [args]" >&2; exit 2; }
    bgrun start xwin >&2 || exit 1
    # only for this program: everything else stays on Wayland
    exec env -u WAYLAND_DISPLAY DISPLAY=":${XWIN_DISPLAY:-7}" QT_QPA_PLATFORM=xcb GDK_BACKEND=x11 "$@"
}

"${@:-run}"
