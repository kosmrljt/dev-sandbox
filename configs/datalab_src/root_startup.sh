# shellcheck shell=bash
# root_startup.sh — ROOT_STARTUP of the profile: runs as root at every start of the sandbox: makes the commands

# desktop and sound sockets of the host are mounted in here
mkdir -p /tmp/runtime-user/pulse
chown "${U}:${U}" /tmp/runtime-user /tmp/runtime-user/pulse 2>/dev/null || true
chmod 700 /tmp/runtime-user

# scripts/NAME → command NAME
for f in /opt/ctx/scripts/*; do
    [ -x "$f" ] || chmod 755 "$f"
    ln -sf "$f" "/usr/local/bin/$(basename "$f")"
done

# services/NAME.sh → command NAME (bgrun). Yours come last, so they win
rm -rf /etc/bgrun
mkdir -p /etc/bgrun
for f in /opt/ctx/services/*.sh /opt/own/services/*.sh; do
    if [ -f "$f" ] && [ "$f" != /opt/ctx/services/example.sh ]; then
        n=$(basename "$f" .sh)
        install -m 755 "$f" "/etc/bgrun/$n.sh"
        ln -sf /opt/ctx/scripts/bgrun "/usr/local/bin/$n"
    fi
done

# agents/NAME.sh → command NAME (lab-agents), found before the real one in ~/.local/bin
for f in /opt/ctx/agents/*.sh /opt/own/agents/*.sh; do
    n=$(basename "$f" .sh)
    case " ${LAB_AGENTS:-} " in
        *" $n "*|*" all "*) [ ! -f "$f" ] || ln -sf /opt/ctx/scripts/lab-agents "/usr/local/bin/$n" ;;
    esac
done
