#!/bin/bash
# --config lookup: a bare name only from ~/.dev-sandbox, never from the
# project directory (a planted file there would run on the host). Files in the
# project are refused, and --config after a command belongs to that command.
source "$(dirname "$0")/lib.sh"
setup

echo 'echo "MARK: trusted config"' > "$T/home/.dev-sandbox/tools.conf"
echo 'echo "MARK: PLANTED in project"' > "$PROJ/tools.sh"
echo 'echo "MARK: explicit local"' > "$PROJ/local.sh"

out=$(ds --config tools -- true)
contains     "bare name loads ~/.dev-sandbox/tools.conf"  "$out" "MARK: trusted config"
not_contains "bare name ignores ./tools.sh in project"     "$out" "MARK: PLANTED"

# files the sandbox could change are refused
ln -s "$PROJ/local.sh" "$T/home/.dev-sandbox/link.sh"
echo 'echo "MARK: outside"' > "$T/outside.sh"
ln -s "$T/outside.sh" "$PROJ/inlink.sh"
for cfg in ./local "$PROJ/local.sh" link ./inlink.sh; do
    refused  "--config ${cfg/#$T/…} refused"   "inside the current project" --config "$cfg" -- true
    not_contains "--config ${cfg/#$T/…} not run" "$(ds --config "$cfg" -- true)" "MARK:"
done
out=$(ds --config ../outside.sh -- true)
contains     "file outside the project loads"              "$out" "MARK: outside"
out=$(PROJ="$T/home" ds --config tools ls)
contains     "bare name works from the home directory"     "$out" "MARK: trusted config"

# GATE without comp_gate would silently mean open internet
out=$(GATE_OUT=guard ds -- true)
contains     "GATE_OUT without comp_gate is refused"       "$out" "need the config comp_gate"

out=$(ds --config local -- true)
contains     "bare name that exists only in project → not found" "$out" "Config file not found"

# after "--" or a command, --config is that command's option
out=$(ds -- npx eslint --config ./local.sh .)
not_contains "-- cmd --config is not run on the host"      "$out" "MARK:"
contains     "-- cmd --config is passed on"   "$(podman_run_args)" "npx eslint --config ./local.sh ."
out=$(ds exec npx eslint --config=./local.sh .)
not_contains "exec cmd --config= is not run on the host"   "$out" "MARK:"
out=$(ds --ram 2048 --allow-dns 1.1.1.1 --allow a.b:1 --config=tools -- true)
contains     "--config after other options loads"          "$out" "MARK: trusted config"

# configs/no_logs.sh: every profile, own ENV of a profile is kept
cp -R "$REPO_DIR/configs/no_logs.sh" "$REPO_DIR/configs/no_logs_src" "$T/home/.dev-sandbox/"
for p in claude agy vncgui; do
    out=$(ds --config no_logs -p "$p" --no-krun -- true)
    args=$(podman_run_args)
    contains "no_logs, $p: host blocked"  "$args" "--add-host play.googleapis.com:255.255.255.255"
    contains "no_logs, $p: opt-out set"   "$args" "-e DISABLE_TELEMETRY=1"
    contains "no_logs, $p: Codex"         "$args" "no_logs_src/codex.toml:/etc/codex/config.toml:ro"
done
contains     "no_logs keeps the profile's ENV"             "$args" "-e DISPLAY=:1"

# configs/run_ssh_proxy.sh: the proxy only on 127.0.0.1 when pasta can lead it into the sandbox
cp "$REPO_DIR/configs/run_ssh_proxy.sh" "$T/home/.dev-sandbox/"
printf '#!/bin/sh\necho "$*" >> "%s/ssh.log"\n' "$T" > "$T/bin/ssh"; chmod +x "$T/bin/ssh"
proxy() { : > "$T/ssh.log"; ds --config run_ssh_proxy --proxy 1080 "$@" -- true >/dev/null; args=$(podman_run_args); }
FAKE_RUNTIME=pasta proxy --no-krun
contains     "ssh proxy: only on 127.0.0.1"           "$(cat "$T/ssh.log")" "-D 127.0.0.1:1080"
contains     "ssh proxy: port led into the sandbox"   "$args" "--network pasta:-T,1080 -e SANDBOX_PRIVOXY_SOCKS=127.0.0.1:1080"
proxy --no-krun
contains     "ssh proxy without pasta: all addresses" "$(cat "$T/ssh.log")" "-D 0.0.0.0:1080"
not_contains "and no pasta option"                    "$args" "pasta"

teardown
summary
