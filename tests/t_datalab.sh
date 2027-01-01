#!/bin/bash
# configs/datalab.sh (image, port, startup) and datalab_src/scripts/bgrun
# (start, status, log, hooks, stop) with a small service instead of Chromium.
source "$(dirname "$0")/lib.sh"
setup
cp -R "$REPO_DIR/configs/datalab.sh" "$REPO_DIR/configs/datalab_src" "$T/home/.dev-sandbox/"
cp "$REPO_DIR/configs/work.example.sh" "$T/home/.dev-sandbox/work.sh"
SRC="$T/home/.dev-sandbox/datalab_src"
H="$T/home/.dev-sandbox/datalab"

out=$(ds --config datalab build)
contains "build: the command to run it"    "$out" "Run with: dev-sandbox --config datalab"
not_contains "… without -p, it is the default" "$out" "-p datalab"
df=$(cat "$H/Dockerfile")
check    "build: setup/ copied apart"      test -f "$H/ctx-setup/tools.sh"
check    "build: scripts copied"           test -x "$H/ctx/scripts/bgrun"
contains "build: Chromium"                 "$df" " chromium "
for p in science jupyter browser serena; do
    contains "build: part $p"              "$df" "tools.sh $p"
done
contains "root_startup.sh runs at start"       "$(cat "$H/entrypoint.sh")" ". /opt/ctx/root_startup.sh"
not_contains "Jupyter MCP not by default"  "$df" "tools.sh jupyter_mcp"
LAB_PARTS="jupyter jupyter_mcp" ds --config datalab build >/dev/null
contains "Jupyter MCP on request"          "$(cat "$H/Dockerfile")" "tools.sh jupyter_mcp"
contains "Jupyter MCP needs jupyter"       "$(LAB_PARTS=jupyter_mcp ds --config datalab -- true)" "needs jupyter"
LAB_PARTS="" ds --config datalab build >/dev/null
not_contains "LAB_PARTS empty: no Chromium" "$(cat "$H/Dockerfile")" " chromium "
contains "unknown agent refused"           "$(LAB_AGENTS=foo ds --config datalab -- true)" "unknown agent 'foo'"
contains "unknown part refused"            "$(LAB_PARTS=foo ds --config datalab -- true)" "unknown part 'foo'"

export FAKE_IMAGE_VERSION=4      # --net internet, the default here, refuses an old image
ds --config datalab -- true >/dev/null; args=$(podman_run_args)
contains "network: internet by default"    "$args" "-e SANDBOX_FIREWALL=internet"
contains "Jupyter only on 127.0.0.1"       "$args" "-p 127.0.0.1:8888:8888"

# sound: off by default; a profile on top turns it on for itself, without a build
mkdir -p "$T/run"
python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$T/run/pipewire-0"
: > "$FAKE_LOG"; XDG_RUNTIME_DIR="$T/run" ds --config datalab -- true >/dev/null
not_contains "sound is off by default"     "$(podman_run_args)" "pipewire-0"
sed -i 's/^#DL_AUDIO=/DL_AUDIO=/' "$T/home/.dev-sandbox/work.sh"
: > "$FAKE_LOG"; XDG_RUNTIME_DIR="$T/run" ds --config work -- true >/dev/null
contains "work.sh turns it on"             "$(podman_run_args)" "$T/run/pipewire-0:/tmp/runtime-user/pipewire-0"
contains "agents passed to the sandbox"    "$args" "-e LAB_AGENTS=agy claude codex opencode vibe"
contains "jl gets the same port"           "$args" "-e JL_PORT=8888"
DL_PORT=0 ds --config datalab -- true >/dev/null
not_contains "DL_PORT=0: not published"    "$(podman_run_args)" ":8888"
contains "DL_PORT must be a number"        "$(DL_PORT=x ds --config datalab -- true)" "must be a number"

# info shows what the options turned into
out=$(DL_PORT=8890 ds --config datalab --env MY_TOKEN=x info)
contains "info: podman options"            "$out" "-p 127.0.0.1:8890:8890"
contains "info: environment"               "$out" "JL_PORT=8890"
cp "$T/home/.dev-sandbox/datalab.sh" "$T/ds.bak"
sed -i 's/^#PROFILE_datalab_PODMAN_ARGS/PROFILE_datalab_PODMAN_ARGS/; s/^#PROFILE_datalab_VOLUMES/PROFILE_datalab_VOLUMES/' "$T/home/.dev-sandbox/datalab.sh"
echo 'PROFILE_datalab_ENV+=(API_KEY=abc123); PROFILE_datalab_PODMAN_ARGS+=(-e MY_TOKEN=abc123 --env=db_pass=abc123)' >> "$T/home/.dev-sandbox/datalab.sh"
out=$(ds --config datalab info)
contains "own additions: podman option"    "$out" "-p 127.0.0.1:8000:8000"
contains "own additions: volume"           "$out" ".myapp → "
not_contains "info does not show a key"    "$out" "abc123"
contains "… only its name"                 "$out" "-e MY_TOKEN=(hidden)"
contains "DL_AUDIO=0 is refused"           "$(DL_AUDIO=0 ds --config datalab -- true)" "must be auto, on or off"
mv "$T/ds.bak" "$T/home/.dev-sandbox/datalab.sh"

# ── work.sh: loads datalab.sh, FROM=datalab ──
rm -rf "$H"
ds --config work build >/dev/null
check    "work: build makes datalab"       test -f "$H/Dockerfile"
ds --config work -- true >/dev/null; args=$(podman_run_args)
contains "work: image of datalab"          "$args" "datalab-sandbox-image"
contains "work: own .claude"               "$args" "work-sandbox-claude:"
contains "work: .cache of datalab"         "$args" "datalab-sandbox-cache:"
contains "work: only claude"               "$args" "-e LAB_AGENTS=claude "
contains "work: settings of datalab"       "$args" "-p 127.0.0.1:8888:8888"

# ── datalab_own: an agent and a service of the user, without a build ──
OWN_SRC="$T/home/.dev-sandbox/datalab_own"
mkdir -p "$OWN_SRC/agents" "$OWN_SRC/services"
cat > "$OWN_SRC/agents/robo.sh" <<'S'
DIRS=(.robo .cache)
install() { printf '#!/bin/sh\necho "robo $GIT_AUTHOR_NAME $*"\n' > "$HOME/.local/bin/robo"; chmod +x "$HOME/.local/bin/robo"; }
before()  { git_as "Robo"; }
S
cp "$SRC/services/example.sh" "$OWN_SRC/services/web.sh"; chmod -x "$OWN_SRC/services/web.sh"
echo '# mine' > "$OWN_SRC/services/jl.sh"
ds --config datalab -- true >/dev/null; args=$(podman_run_args)
contains "own agent is known"              "$args" "LAB_AGENTS=agy claude codex opencode robo vibe"
contains "own agent: DIRS is a volume"     "$args" "datalab-sandbox-robo:"
check    "a volume only once"              test "$(grep -o 'datalab-sandbox-cache:' <<< "$args" | wc -l)" = 1
contains "own directory, read-only"        "$args" "-v $OWN_SRC:/opt/own:ro"
contains "own agent can be left out"       "$(LAB_AGENTS=claude ds --config datalab -- true >/dev/null; podman_run_args)" "LAB_AGENTS=claude "

# root_startup.sh with other paths instead of /opt, /etc and /usr/local
B="$T/box"; mkdir -p "$B/bin"
sed "s#/opt/ctx#$SRC#g; s#/opt/own#$OWN_SRC#g; s#/etc/bgrun#$B/bgrun#g; s#/usr/local/bin#$B/bin#g; s#/tmp/runtime-user#$B/run#g" "$SRC/root_startup.sh" > "$B/root_startup.sh"
U=$(id -un) LAB_AGENTS="claude robo" bash -euo pipefail "$B/root_startup.sh"
check    "startup: commands"               test -L "$B/bin/lab-mcp" -a -L "$B/bin/chrome" -a -L "$B/bin/web" -a -L "$B/bin/robo"
check    "startup: example is not a command" test ! -e "$B/bin/example"
check    "startup: only the chosen agents"  test ! -e "$B/bin/vibe"
contains "startup: own service wins"       "$(cat "$B/bgrun/jl.sh")" "# mine"
check    "startup: own service can run"    test -x "$B/bgrun/web.sh"
rm "$B/bin/vibe" 2>/dev/null; U=$(id -un) LAB_AGENTS="all typo" bash -euo pipefail "$B/root_startup.sh"
check    "startup: all, for a profile on top" test -L "$B/bin/vibe" -a ! -e "$B/bin/all" -a ! -e "$B/bin/typo"
box() { HOME="$T/home" LAB_OWN="$OWN_SRC" BGRUN_SERVICES="$B/bgrun" BGRUN_DIR="$B/state" EXAMPLE_PORT=18473 PATH="$B/bin:$T/home/.local/bin:/usr/bin:/bin" "$@" 2>&1; }
mkdir -p "$T/home/.local/bin"
contains "own agent: installs and starts"  "$(box robo hi)" "robo Robo hi"
sed -i 's/"Robo"/"Robo2"/' "$OWN_SRC/agents/robo.sh"
contains "own agent: a later change works" "$(box robo hi)" "robo Robo2 hi"
contains "own agent in lab-agents"         "$(box lab-agents)" "robo "
contains "own service: other command"      "$(box web hello Ana)" "Hello, Ana"
if command -v curl >/dev/null; then
    contains "own service: starts"         "$(box web)" "http://127.0.0.1:18473"
    contains "own service: stops"          "$(box web stop)" "stopped"
fi

# every part has install(), and tools.sh runs it
for f in "$SRC"/setup/parts/*.sh; do check "part $(basename "$f" .sh): install()" grep -q '^install() {' "$f"; done
mkdir "$B/fake"; for c in npm chrome-devtools-mcp install; do printf '#!/bin/sh\necho "%s $*" >> "%s/log"\n' "$c" "$B" > "$B/fake/$c"; chmod +x "$B/fake/$c"; done
PATH="$B/fake:$PATH" timeout 10 bash "$SRC/setup/tools.sh" browser >/dev/null 2>&1
contains "part browser: runs to its end"   "$(cat "$B/log" 2>/dev/null)" "/etc/opt/chrome/policies/managed/datalab.json"

# ── bgrun ──
export BGRUN_DIR="$T/run" BGRUN_SERVICES="$T/svc" BGRUN_TIMEOUT=2
mkdir "$T/svc"
cat > "$T/svc/demo.sh" <<'S'
#!/bin/bash
run()   { echo hello; touch "$SVC_DIR/up"; sleep 300 & exec sleep 300; }
ready() { [ -f "$SVC_DIR/up" ]; }
url()   { echo "http://demo"; }
greet() { echo "hi $1"; }
"${@:-run}"
S
chmod +x "$T/svc/demo.sh"
ln -s "$SRC/scripts/bgrun" "$T/bin/demo"
bg() { "$SRC/scripts/bgrun" "$@" 2>&1; }

contains "start prints the url"        "$(bg start demo)" "http://demo"
contains "second start does nothing"   "$(bg start demo)" "already running"
contains "status: running"             "$(bg status)" "running   pid"
contains "log"                         "$(bg log demo)" "hello"
contains "command of the service"      "$(bg greet demo you)" "hi you"
contains "link named like the service" "$("$T/bin/demo" status 2>&1)" "running   pid"
grp=$(cut -d' ' -f1 "$T/run/demo/pid")
contains "stop"                        "$(bg stop demo)" "stopped"
left=$(ps -eo pgid=,stat= | awk -v g="$grp" '$1 == g && $2 !~ /^Z/')
check    "children stopped too"        test -z "$left"
echo "$$ 1" > "$T/run/demo/pid"
contains "reused PID is not ours"      "$(bg status demo)" "ENDED"
contains "ad-hoc command"              "$(bg start job sleep 300)" "started"
bg stop job >/dev/null
contains "failed start shows the log"  "$(bg start bad sh -c 'echo oops; exit 1')" "oops"
contains "bad name refused"            "$(bg start ../x)" "invalid name"

# ── lab-mcp: settings files of agents ──
for a in agy opencode; do printf "#!/bin/sh\n" > "$T/bin/$a"; chmod +x "$T/bin/$a"; done
ln -s /bin/true "$T/bin/chrome-devtools-mcp"
mkdir -p "$T/home/.gemini/config"; echo "{\"mcpServers\":{\"mine\":{\"command\":\"x\"}}}" > "$T/home/.gemini/config/mcp_config.json"
lm() { env -u XDG_CONFIG_HOME HOME="$T/home" PATH="$T/bin:/usr/bin:/bin" "$SRC/scripts/lab-mcp" "$@" 2>&1; }
lm on browser -a agy >/dev/null; lm on browser -a opencode >/dev/null
agy=$(cat "$T/home/.gemini/config/mcp_config.json")
contains "lab-mcp: agy"                "$agy" "lab-browser"
contains "lab-mcp: own servers kept"   "$agy" "mine"
contains "lab-mcp: opencode"           "$(cat "$T/home/.config/opencode/opencode.json")" "lab-browser"
lm off browser -a agy >/dev/null
not_contains "lab-mcp off"             "$(cat "$T/home/.gemini/config/mcp_config.json")" "lab-browser"
contains "lab-mcp: unknown server"     "$(lm on nope)" "unknown MCP server"

# ── lab-agents: link first in PATH, the real program behind it ──
A="$T/a"; mkdir -p "$A/scripts" "$A/agents" "$A/first" "$T/home/.local/bin"
cp "$SRC/scripts/lab-agents" "$A/scripts/"
cat > "$A/agents/bot.sh" <<'S'
install() { echo x >> "$HOME/installs"; printf '#!/bin/sh\necho "real $GIT_AUTHOR_NAME $*"\n' > "$HOME/.local/bin/bot"; chmod +x "$HOME/.local/bin/bot"; }
before()  { git_as "Bot"; }
S
ln -s "$A/scripts/lab-agents" "$A/first/bot"
la() { HOME="$T/home" PATH="$A/first:$T/home/.local/bin:/usr/bin:/bin" "$@" 2>/dev/null; }
contains "lab-agents: not installed yet"   "$(la "$A/scripts/lab-agents")" "not installed"
contains "first use installs and starts"   "$(la bot a b)" "real Bot a b"
la bot >/dev/null
check    "installed only once"             test "$(wc -l < "$T/home/installs")" = 1
contains "install_agent: updates the installed one" "$(la "$A/scripts/lab-agents" install_agent 2>&1)" "✓ bot"
check    "… with its install()"            test "$(wc -l < "$T/home/installs")" = 2
contains "install_agent is in the sandbox"  "$(cat "$H/entrypoint.sh")" "lab-agents install_agent"
contains "path: the real program"          "$(la "$A/scripts/lab-agents" path bot)" ".local/bin/bot"
OWN="$T/home/.local/etc/agents/bot.sh"
contains "own script created"              "$(cat "$OWN")" 'git_as "Bot"'
echo 'before() { git_as "Mine"; }' > "$OWN"
contains "own script wins"                 "$(la bot)" "real Mine"
contains "shared .local: own copy"         "$(SANDBOX_LOCAL_SUFFIX=-work la bot; ls "$(dirname "$OWN")")" "bot-work.sh"
echo 'before() { git_as "Work"; }' > "${OWN%.sh}-work.sh"
contains "shared .local: own script"       "$(SANDBOX_LOCAL_SUFFIX=-work la bot)" "real Work"
contains "shared .local: owner unchanged"  "$(la bot)" "real Mine"
echo 'before() { false; echo $NOT_SET; }' > "$OWN"
contains "error in it: agent still starts" "$(la bot a)" "real"

teardown
summary
