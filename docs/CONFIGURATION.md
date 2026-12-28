# Configuration

All configuration lives in `dev-sandbox.sh`. Common settings and sensible defaults
apply to every profile; a profile overrides only what differs. External files loaded
with `--config` can add profiles or layer behavior without touching the script.

- [Priority chain](#priority-chain)
- [Build model](#build-model)
- [Profile variables](#profile-variables)
- [Environment variable overrides](#environment-variable-overrides)
- [What persists between sessions](#what-persists-between-sessions)
- [Adding a new profile](#adding-a-new-profile)
- [External config files](#external-config-files)
- [Rebuilding](#rebuilding)
- [CLI reference](#cli-reference)
- [Examples](#examples)
- [Connecting to host services](#connecting-to-host-services)

---

## Priority chain

For any setting, the first source that provides a value wins:

```
CLI flag  >  PROFILE_<profile>_<VAR>  >  environment variable  >  DEFAULT_<VAR>
```

Worked example for RAM (each line is the result when that is the highest source set):

```
dev-sandbox --ram 8192        → 8192    (CLI flag wins over everything)
PROFILE_<p>_RAM=6144          → 6144    (profile, when no flag)
DEV_SANDBOX_RAM=16384         → 16384   (environment, feeds DEFAULT_RAM)
(nothing set)                 → 4096    (DEFAULT_RAM)
```

A profile with `FROM` takes what it does not set from that profile, before the environment
and the default.

Settings are resolved per run, so changing a runtime one takes effect on the next
`dev-sandbox` with no rebuild. See [Rebuilding](#rebuilding) for the ones that don't.

---

## Build model

`dev-sandbox build` builds two images:

- **Base image** — `dev-sandbox-base`, shared by every profile. Base OS,
  `BASE_DNF_PACKAGES`, `BASE_EXTERNAL_TOOLS`, the `dev` user (same UID as you, via
  `--userns keep-id`), plus sudo and sshd setup.
- **Profile image** — `<profile>-sandbox-image`. `FROM` the base, then the profile's
  `DNF` and `TOOLS` (as **root**), then `AGENTS` (as **dev**), then the generated
  entrypoint.

At container start the entrypoint runs first as **root** — it writes wrappers and
`startup.sh` to the rootconf volume (see [generated files](#generated-files-in-the-rootconf-volume)),
creates dotfiles in the local volume (only if they don't exist yet), and sets up
SSH/Privoxy/firewall — then switches to **dev** for your session. Your project
directory is bind-mounted, and because `dev` shares your host UID, files there are
yours without any `chmod`.

Who applies each variable, and where it ends up:

| Variable | Applied | As user | Lands in |
|---|---|---|---|
| `DNF`, `TOOLS` | build | root | image |
| `AGENTS` | build | dev | image → seeded into the `.local`/agent volume on first run |
| `ROOT_STARTUP`, `ROOT_WRAPPERS` | container start | root | `/etc/sandbox` (rootconf volume), updated unless you changed them |
| `DEV_DOTFILES` | container start | dev | `~/.local/etc` (local volume), written only if absent |
| everything else | container start | — | `podman run` flags / container env (nothing stored) |

Consequences that trip people up (both handled in [Rebuilding](#rebuilding)):

- `AGENTS` install into volume-mounted paths (`~/.local`, `~/.claude`), so the first
  run seeds the volume from the image; afterwards the **volume wins**. Updating an
  agent through a rebuild needs the volume purged — or let the agent self-update.
- `ROOT_WRAPPERS` / `ROOT_STARTUP` reach existing volumes after a rebuild — unless
  you edited the file; then yours is kept and the new version waits as `<name>.new`.
- Every command in `TOOLS` and `AGENTS` is its own step in the image. After each one `/tmp` and
  the caches of pip, uv and npm are deleted, so commands that pass files in `/tmp` belong into
  one entry (`cmd1 && cmd2`).
- `DEV_DOTFILES` are yours after the first run: written only if the file isn't there
  yet, so a rebuild won't refresh them. Delete the file (or `clean --purge`) and the
  next run regenerates it.

### Generated files in the rootconf volume

`startup.sh`, `wrappers/*` and `privoxy/config` are handled like config files in
RPM/dpkg. Next to each file the checksum of the last generated version is kept
(`.<name>.sha256`); on every start:

| The file is … | Result |
|---|---|
| missing | created |
| unchanged since it was generated | updated to the new version (`▶ Updated …`) |
| changed by you | **kept**; the new version is written as `<name>.new` (`⚠ … has your changes`) |

To adopt a `.new`, inside the sandbox (sudo asks for the password shown in your host
terminal at start):

```bash
cd /etc/sandbox                      # wrappers: /etc/sandbox/wrappers
diff startup.sh startup.sh.new
sudo mv startup.sh.new startup.sh    # take the new version; used from the next start
```

If you keep your own version instead, leave `<name>.new` in place — it stops the
message. Better: take the generated file and move your additions to
`startup.local.sh` / `privoxy/config.local`, so future updates apply on their own.

Upgrading from dev-sandbox 1.1.3 or older: those versions kept no checksum, so each
such file is updated once and the old one saved as `<name>.bak`
(`▶ Updated … — previous version saved as <name>.bak`). If you had changed it,
copy your changes from the `.bak` to `startup.local.sh` / `config.local`.

A wrapper you remove from the config (e.g. you stop loading `_git-guard.sh`) stays in
the volume and on `PATH`. Delete it:
`sudo rm /etc/sandbox/wrappers/<name> /etc/sandbox/wrappers/.<name>.sha256`
(or `clean --purge`).

Your own additions can also go to separate files that are never generated:
`/etc/sandbox/startup.local.sh` (sourced after `startup.sh`) and
`/etc/sandbox/privoxy/config.local` (appended to the Privoxy config). The running
Privoxy config is assembled in `/run` on every start: base + `config.local` + the
SOCKS forward line.

---

## Profile variables

Every setting follows the `DEFAULT_<NAME>` / `PROFILE_<profile>_<NAME>` pattern: set
`DEFAULT_<NAME>` to change it everywhere, or `PROFILE_<profile>_<NAME>` for one profile.

**Runtime & isolation**

| Variable | Default | Purpose |
|---|---|---|
| `USE_KRUN` | `true` | krun microVM (stronger isolation) vs. a standard container (`false`; needed for device passthrough, GUI, SSH port mapping). |
| `RAM` | `4096` | Memory in MiB. A hard VM limit under krun, otherwise `--memory`. |
| `CPUS` | *(empty)* | CPU cores. Empty = no limit (krun uses `nproc`). |
| `COLOR` | `0` | ANSI prompt color (`32` green, `31` red, `33` yellow, `34` blue, `35` magenta). Marks trusted vs. untrusted profiles at a glance. |
| `DESCRIPTION` | — | Shown by `profiles` / `status` / `info`. |
| `FROM` | *(empty)* | Use the image and settings of another profile, with own volumes — see [FROM](#same-image-other-volumes-from). No `DEFAULT_FROM`. |

**Network**

| Variable | Default | Purpose |
|---|---|---|
| `NET_MODE` | `open` | `open`, `locked` (loopback only), or `filtered` (allow-list via `--allow`). |
| `RUN_PRIVOXY` | `false` | Run Privoxy (HTTP → SOCKS5) on `:8118`. |
| `PRIVOXY_SOCKS` | `host.containers.internal:1080` | Upstream SOCKS for Privoxy. |

**Services**

| Variable | Default | Purpose |
|---|---|---|
| `SSH_PORT` | `0` | `0` = no SSH. A port opens sshd on `127.0.0.1:<port>`. (Under krun, SSH port mapping and the firewall are mutually exclusive — see the script's notes.) |
| `SSH_KEY` | *(empty)* | Public key for passwordless SSH, e.g. `~/.ssh/id_ed25519.pub` (only with `SSH_PORT` > 0). |

**Environment**

| Variable | Default | Purpose |
|---|---|---|
| `ENV` | `()` | Variables set inside the container, as `KEY=VALUE` (values live in the config). |
| `ENV_PASS` | `()` | Variables forwarded **from the host**, as `KEY` only (keeps secrets out of the script). |

**Storage**

| Variable | Default | Purpose |
|---|---|---|
| `VOLUMES` | `(.cache)` | Which `~/.<name>` dirs are persistent named volumes. Credentials, caches and settings go here. `.dir@name` is a shared volume — see [FROM](#same-image-other-volumes-from). |
| `PODMAN_ARGS` | tmpfs for `/var/log`, `/tmp` | Raw `podman run` flags (tmpfs, `-p`, `--device`, `--shm-size`). Static — resolved when the profile is read. For run-time/dynamic flags, see [Run hooks](#run-hooks-prepost-run). |

**Build — baked into the image (needs a rebuild)**

| Variable | Default | Purpose |
|---|---|---|
| `DNF` | `()` | Extra dnf packages for this profile (installed as root). |
| `TOOLS` | `()` | Arbitrary root install commands at build time (e.g. `bash /opt/ctx/setup-root.sh`). |
| `AGENTS` | `()` | Agent install commands, run as `dev` (e.g. `curl … \| bash`). |
| `CTX` | *(empty)* | Directory with files for the build, available as `/opt/ctx` — see [Staging files](#staging-files-into-the-image-ctx). |
| `IMAGE_VERSION` | *(empty)* | The profile's own image version. Increase it when the image must be rebuilt — see [Image version](#image-version). |

**In-container behavior — written to a volume at start** (see [generated files](#generated-files-in-the-rootconf-volume))

| Variable | Default | Purpose |
|---|---|---|
| `ROOT_STARTUP` | `''` | Bash sourced as root on every start (written to `/etc/sandbox/startup.sh` — see [generated files](#generated-files-in-the-rootconf-volume); own additions → `startup.local.sh`). For root-level setup: restoring config, preparing dirs, launching services. |
| `ROOT_WRAPPERS` | `()` | `name\|body` entries → `/usr/local/bin/<name>` wrapper commands (e.g. the `claude` launcher). Early on `PATH`. |
| `DEV_DOTFILES` | `bashrc.local`, `tmux.conf` | `name\|body` entries → `~/.local/etc/<name>`, loaded into each dev session. |

The profile registry is `ALL_PROFILES=(…)`; its first entry is the default profile.
Built-in profiles: `claude`, `agy`, `research`, `vncgui`.

---

## Environment variable overrides

A few settings can be changed for a single run without editing the script:

```bash
DEV_SANDBOX_RAM=8192 dev-sandbox                    # memory (MiB)
DEV_SANDBOX_CPUS=8   dev-sandbox                    # CPU cores
DEV_SANDBOX_STORAGE="/mnt/disk2/podman" dev-sandbox # podman storage root
```

For arbitrary variables inside the container, use the CLI:

```bash
dev-sandbox --env KEY=VALUE                 # set a value
dev-sandbox --env KEY                        # forward KEY from the host (use this for secrets)
```

---

## What persists between sessions

| Data | Where | Persists? |
|---|---|---|
| Project files | bind mount `/app/<dir>` ↔ your working directory | yes, on the host |
| pip/npm globals, scripts, dotfiles (`~/.local/etc`), git global config (`~/.local/etc/gitconfig`), bash history, seeded agent binaries | `<profile>-sandbox-local` volume → `~/.local` | yes |
| SSH host keys, `startup.sh` / `startup.local.sh`, wrappers, Privoxy config (`config.local`), config backup | `<profile>-sandbox-rootconf` volume → `/etc/sandbox` | yes |
| Agent credentials, caches, settings (`.claude`, `.gemini`, `.cache`, …) | `<profile>-sandbox-<name>` volumes → `~/.<name>` | yes |
| Volumes shared with [`.dir@name`](#same-image-other-volumes-from) | `<name>-sandbox-<dir>` volume → `~/.<dir>` | yes, also after `clean --purge` of a profile that only uses it |
| System (dnf) packages | the image | add them to `DNF` in a config and rebuild, see [Adding a new profile](#adding-a-new-profile) |
| Anything else outside `/app` and the mounted `~/…` paths | — | lost on exit (`--rm`) |

`/run/sandbox-env.sh` is written on every start (inside the container, not in a
volume), so it always reflects the current `ENV` / proxy / color settings.

---

## Adding a new profile

Minimal profile — a description and an agent:

```bash
PROFILE_test_DESCRIPTION="My test sandbox"
PROFILE_test_AGENTS=('pip install --user aider-chat')

ALL_PROFILES=(claude agy research vncgui test)   # register it (first entry = default)
```

Override any `DEFAULT_*` as needed:

```bash
PROFILE_test_COLOR="33"
PROFILE_test_SSH_PORT=2232                                   # enable SSH (0 = off)
PROFILE_test_DNF=(htop strace)
PROFILE_test_VOLUMES=(.cache .config)
PROFILE_test_ENV=("OLLAMA_HOST=http://host.containers.internal:11434")
PROFILE_test_ENV_PASS=("ANTHROPIC_API_KEY")                 # forwarded from the host
```

Build and run:

```bash
dev-sandbox -p test build -f
dev-sandbox -p test
```

To add packages to a built-in profile, do not edit the script; a small config is enough:

```bash
# ~/.dev-sandbox/mytools.sh — then: dev-sandbox --config mytools build
PROFILE_claude_DNF=(ffmpeg-free strace)
```

### Same image, other volumes (FROM)

`FROM` makes a profile that uses the image and the settings of another one, but has its
own volumes: a second login, separate history. Nothing is built twice.

| | In `work` with `FROM=claude` |
|---|---|
| **Image**: `DNF`, `TOOLS`, `AGENTS`, `CTX`, `IMAGE_VERSION`, `ROOT_STARTUP`, `ROOT_WRAPPERS`, `DEV_DOTFILES` | always from `claude`; setting one in `work` is an error |
| **Settings**: `USE_KRUN`, `RAM`, `CPUS`, `NET_MODE`, `RUN_PRIVOXY`, `PRIVOXY_SOCKS`, `SSH_PORT`, `SSH_KEY`, `ENV`, `ENV_PASS`, `PODMAN_ARGS`, `COLOR`, `DESCRIPTION` | from `claude`, unless `work` sets its own |
| **`VOLUMES`** | the *list* is from `claude` unless `work` sets its own; the *content* is separate, except for `.dir@name` |
| **`~/.local`, `/etc/sandbox`** (agent, packages, history, SSH host keys, startup scripts) | always own; `~/.local` can be shared with `.local@claude` |

`dev-sandbox --config work -p work info` shows the result.

```bash
PROFILE_work_FROM=claude                       # a profile with its own image (one level only)
PROFILE_work_DESCRIPTION="Claude, work account"
PROFILE_work_COLOR="34"
PROFILE_work_VOLUMES=(.claude .cache@claude)   # own .claude, the .cache of claude
ALL_PROFILES+=(work)
```

Put it in `~/.dev-sandbox/work.sh` and start it with `dev-sandbox --config work -p work`.
The first start creates the volumes and fills `~/.local` (the agent) and `~/.claude` from the
image; log in once.

| In `VOLUMES` | Volume | |
|---|---|---|
| `.claude` | `work-sandbox-claude` | only `work` |
| `.cache@claude` | `claude-sandbox-cache` | shared with `claude`, which needs no change |
| `.cache@shared` | `shared-sandbox-cache` | shared by all that write `@shared`; no `clean` removes it |
| `.local@claude` | `claude-sandbox-local` | shared programs, see below |

- `.dir@name` is the volume `name-sandbox-dir`: the name of a profile, or any name if all
  profiles that share it write the same one (`.cache@shared`). It works for every profile,
  also without `FROM`. The name is not checked: a start prints `New shared volume: …` when it
  creates one, so a typo is visible.
- Delete a volume that belongs to no profile with `podman volume rm shared-sandbox-cache`
  (list: `podman volume ls --filter name=-sandbox-`).
- `.local@claude` shares programs: one agent to update, the same `pip --user` packages, aliases
  and tmux settings. Only between profiles with the same image. Bash and fish history and
  git config stay separate, in files with the profile's name (`~/.local/etc/gitconfig-work`). Agents that
  keep their login in `~/.local/share` (OpenCode) share the login too.
- `/etc/sandbox` (SSH host keys, startup scripts) is never shared.
- Note that `ENV_PASS` (secrets) and `PODMAN_ARGS` (mounts, devices, ports) are inherited.
- What you set replaces the inherited value, also with `+=`. To add, start from the other list:
  `PROFILE_work_ENV=("${PROFILE_claude_ENV[@]}" A=1)`. `=()` clears it.
- Give each profile its own `SSH_PORT`: the host keys differ, so `ssh` refuses a second
  profile on the same port ("host identification has changed"). The same goes for ports in
  `PODMAN_ARGS` if both run at once.
- `clean --purge` keeps the image and the `@` volumes. The profile that owns a volume does
  remove it, for the others too (refused while one of them is running).
- The other profile's config must be loaded too: `--config decompile,re` (in this order,
  a config may replace `ALL_PROFILES`).
- Changing an existing profile to `FROM`: its volumes stay in use, `clean` removes its old image.
- Share only between profiles you trust equally: through a shared `.cache`, `.local`,
  `.config` or `.claude` one agent can run code in the other, and `.claude` contains the login.

### One base image, your own profiles

One config can load another. That gives a base with all the tools, built once, and small
profiles on top of it: other logins, agents, devices or ports, without another image.

```bash
# ~/.dev-sandbox/work.sh
source "$(dirname "${BASH_SOURCE[0]}")/datalab.sh"    # the base: image and settings

PROFILE_work_FROM=datalab                             # its image, own volumes
PROFILE_work_VOLUMES=(.claude .config .cache@datalab) # own login, shared cache
PROFILE_work_ENV=("${PROFILE_datalab_ENV[@]}" "LAB_AGENTS=claude")
PROFILE_work_PODMAN_ARGS=("${PROFILE_datalab_PODMAN_ARGS[@]}" --device /dev/video0)

ALL_PROFILES=(work datalab)                           # the first one is the default
```

```bash
dev-sandbox --config work build      # builds the image of datalab, for both
dev-sandbox --config work
```

- [`datalab.sh`](../configs/datalab.sh) is the base: Claude Code, Antigravity, OpenCode and Mistral
  Vibe (installed at first use), Python, JupyterLab, Chromium and MCP servers.
- [`work.example.sh`](../configs/work.example.sh) is a profile to start from. Copy it to `work.sh`;
  a second copy with another name is the next profile.
- A list you set replaces the one of the base, so start from it, as with `ENV` above.
- Packages belong to the image: add them in the base.

---

## External config files

Keep profiles or site policies in separate files instead of editing the script.

> ⚠️ **Security:** a config file is a bash script sourced on the **host**, before the
> container starts — not inside the sandbox. A config from an untrusted source can run
> anything as you: read your files, change your sudo rules, install software. Only load
> configs you trust.

### Installing and updating

[`install.sh`](../install.sh) installs the script and everything in `configs/`, and updates them later:

```bash
curl -fsSL https://raw.githubusercontent.com/kosmrljt/dev-sandbox/develop/install.sh | bash

./install.sh              # from a clone: what is in the clone
./install.sh datalab      # only this config
./install.sh -n           # only show what would change
```

- Files that you did not change are updated together. For a file with your changes it asks,
  can show the difference, and keeps yours if you press Enter. If you replace it, your last
  version is in `~/.dev-sandbox/config-backup/`.
- A directory such as `datalab_src/` always follows its config, `datalab.sh`.
- Configs of your own are not touched: keep your changes in a file with its own name, such as
  `work.sh`.
- The script goes where `dev-sandbox` is in your `PATH`, else to `~/.local/bin`. For another
  place: `DEV_SANDBOX_BIN=~/scripts/dev-sandbox.sh ./install.sh`.

**Requirements:**

- **Podman 4.x+** 
- **crun-krun** + **libkrun** — optional, for krun microVM mode. Without them, use `--no-krun` for standard containers
- **passt** — needed in krun mode (networking for `--allow`, `--net locked` and sessions without SSH); `--allow` and `--net locked` in krun mode need crun 1.27.1+

In krun mode, crun-krun, libkrun and passt are checked before an image is built (`build`, `info`, or the first start).

If running dev-sandbox from a **gocryptfs**-mounted directory, mount with `-allow_other` and enable `user_allow_other` in `/etc/fuse.conf`. Otherwise Podman's user namespace cannot access the FUSE mount.

**By hand:** the script alone is enough, the configs are optional.

```bash
mkdir -p ~/.local/bin
curl -o ~/.local/bin/dev-sandbox https://raw.githubusercontent.com/kosmrljt/dev-sandbox/develop/dev-sandbox.sh
chmod +x ~/.local/bin/dev-sandbox
```

**Removing everything:** first `clean --purge` for each profile you used, with its `--config` if
it has one. It also deletes the logins.

```bash
dev-sandbox -p claude clean --purge
dev-sandbox --config datalab clean --purge
podman rmi dev-sandbox-base
rm -r ~/.dev-sandbox ~/.local/bin/dev-sandbox      # also your own configs
```

### Usage

```bash
dev-sandbox --config ~/my-configs/my.sh             # by path
cp my.sh ~/.dev-sandbox/ && dev-sandbox --config my   # install, then by name
dev-sandbox --config my -p test                     # one of its profiles
dev-sandbox --config base.sh --config agents.sh     # repeatable / composable
```

### Example: a notebook with an agent

The notebook is in the browser on your host, and the agent works in it.
The MCP server for it is not installed by default: add `jupyter_mcp` to `LAB_PARTS` and build.

```bash
dev-sandbox --config datalab

# inside
claude                  # installed at first use: log in, then exit
jl                      # start JupyterLab, open the printed URL on the host
lab-mcp on jupyter      # connect the agent to it, once per project
claude
```

`_git-guard` is part of the image, so build once: `dev-sandbox --config _git-guard build`. It keeps
an agent to the rules, but is not a hard barrier.

### How it works

The file is **sourced** at the very top, before argument parsing and profile
validation. It can therefore define `PROFILE_<name>_*` variables, override any
`DEFAULT_*`, change `ALL_PROFILES`, and register [run hooks](#run-hooks-prepost-run).

### Config file lookup

The name is resolved as given, then with `.sh` and `.conf` appended. A **bare name**
is looked up in `~/.dev-sandbox/` only; a **path** (`../x`, `/abs/x`) is used as
given:

```
myconfig    → ~/.dev-sandbox/myconfig → ~/.dev-sandbox/myconfig.sh → ~/.dev-sandbox/myconfig.conf
../myconfig → ../myconfig → ../myconfig.sh → ../myconfig.conf
```

So `--config run_ssh_proxy` finds `~/.dev-sandbox/run_ssh_proxy.sh`, and `--config ../local`
finds `../local.sh`. The current directory is never searched for a bare name: it is
usually a project the agent can write to, and a planted `run_ssh_proxy.sh` there would
otherwise run on the host. The resolved file is printed as `Load /full/path`.

For the same reason a config **inside the current project** is refused, also by path
or through a symlink. Keep configs in `~/.dev-sandbox/`.

Put `--config` (like all options) before the command. After `--` or a command it is
passed on: in `dev-sandbox -- npx eslint --config ./x.js` it belongs to eslint.

### Two types of config files

- **Profile config** — defines a profile (`PROFILE_<name>_*`) and adds it to
  `ALL_PROFILES`; pick it with `-p <name>`. Examples: `configs/datalab.sh` (several agents,
  JupyterLab, Wayland), `configs/decompile.sh` (reverse-engineering toolchain).
- **Add-on config** — defines no profile; it layers behavior onto whatever profile you
  run. Two ways to do that:
  - *container-side* via `ROOT_WRAPPERS` / `ROOT_STARTUP` — e.g. `configs/_git-guard.sh`
    intercepts `git` to block `push`, `tag`, branch creation, `reset --hard` and
    `clean -f`.
  - *host-side* via [run hooks](#run-hooks-prepost-run) — e.g. `configs/run_ssh_proxy.sh`
    (SSH SOCKS5 tunnel), `configs/bg_color.sh` (terminal background tint),
    `configs/no_logs.sh` (agents do not send usage logs: opt-out variables + blocked hosts).

Combine freely — `dev-sandbox --config datalab.sh --config _git-guard.sh` — and because
add-ons register by unique name, several coexist. `dev-sandbox -p <p> info` shows the
resolved settings so you can confirm what a config changed.

A config sets `PROFILE_*` and `DEFAULT_*` variables. The variables behind the command
line options (`NET_MODE`, `ALLOW_DESTINATIONS`, `USE_KRUN`, `*_OVERRIDE` …) are reset
after the configs are loaded, so setting them there has no effect: use
`PROFILE_<name>_NET_MODE="locked"`, not `NET_MODE="locked"`.

### Run hooks (pre/post-run)

A config can register functions that run around the container:

```bash
PRE_RUN_HOOKS+=(my_pre)    # runs just before `pcmd run`, $1 = profile
POST_RUN_HOOKS+=(my_post)  # runs after the container exits (also on Ctrl-C)
```

A pre-run hook may append podman flags to `HOOK_PODMAN_ARGS`, which are spliced into
`pcmd run` before the image name. These are **global** (every profile) and **dynamic**
(resolved at run time — e.g. a path from `mktemp`), unlike the static per-profile
`PROFILE_<p>_PODMAN_ARGS`. A pre-run error aborts the run; a post-run error is only
reported, and the remaining hooks still run (teardown is registered before the hooks,
so cleanup happens even if a pre-run hook fails).

Minimal example:

```bash
_my_pre()  { _MY_DIR=$(mktemp -d); HOOK_PODMAN_ARGS+=(-v "${_MY_DIR}:/run/sandbox"); }
_my_post() { rm -rf "${_MY_DIR:-/nonexistent}"; }
PRE_RUN_HOOKS+=(_my_pre)
POST_RUN_HOOKS+=(_my_post)
```

### Staging files into the image (`ctx/`)

`PROFILE_<name>_CTX` names a directory with your own files. Every `build` copies it
afresh to `~/.dev-sandbox/<profile>/ctx` and from there into the image as `/opt/ctx`,
so real script files can be called from `TOOLS` / `AGENTS`:

```bash
PROFILE_mytool_CTX="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/mytool_src"   # next to the config
PROFILE_mytool_TOOLS=("bash /opt/ctx/setup-root.sh")
```

Edit the files in the source directory, never the copy. Unchanged files come from the
build cache. The directory must contain the files themselves: symlinks that lead out of
it do not work in the image.

A subdirectory `setup/` is treated separately: only it is in the image (as
`/opt/ctx/setup`) when `TOOLS` and `AGENTS` run, everything else is added afterwards.
Put the installation scripts there; a change to any other file then does not install
the tools again. `configs/decompile.sh` is an example.

Without `CTX`, an existing `~/.dev-sandbox/<profile>/ctx` is used as it is (older configs
that copy it themselves). Such a config has to refresh it, or run `clean` before `build`.

### Tips

- `ALL_PROFILES=(datalab)` makes a config self-contained (only its profile is offered);
  `ALL_PROFILES=(claude datalab research)` adds to the built-ins.
- Keep secrets out of config files — forward them with `ENV_PASS` / `--env KEY`.
  A value given as `--env KEY=VALUE` is visible in the process list of the host.
- An add-on config should do nothing unless its trigger is present (e.g. `run_ssh_proxy`
  only acts on `--proxy`), so it's safe to load by default.

---

## Rebuilding

### Image version

An image is not rebuilt by itself when the script or a config changes. Every profile
image therefore carries a version, and a start warns when it is not the current one:

```
⚠ Image decompile-sandbox-image is outdated (version 1-1, now 1-2) — run build
```

The version is `IMAGE_VERSION` in `dev-sandbox.sh` (increased when the entrypoint or the
Dockerfile changes), followed by the profile's own `PROFILE_<name>_IMAGE_VERSION` if it
has one. Both are independent of the dev-sandbox version. `dev-sandbox -p <name> status`
shows the version of the image and the dev-sandbox version that built it.

The base image has its own number, `BASE_IMAGE_VERSION` (increased when the packages or
tools in it change). A start warns when the profile image was built on an older base;
`build` then rebuilds the base as well.

Volumes have no version: they hold your data and are never replaced by a rebuild.
Generated files in them are updated at the next start (see
[generated files](#generated-files-in-the-rootconf-volume)).

### What needs a rebuild

What a change needs depends on where it lands (see [Build model](#build-model)):

| You changed | Needs | Also |
|---|---|---|
| `DNF` / `TOOLS` (profile packages) | `dev-sandbox -p <p> build` | — |
| `AGENTS` (agent version) | `dev-sandbox -p <p> build` | **purge** the `.local`/agent volume, or let the agent self-update |
| `ROOT_WRAPPERS` / `ROOT_STARTUP` | `dev-sandbox -p <p> build` | — (updated on next start; if you edited the file: merge `<name>.new`) |
| `DEV_DOTFILES` | `dev-sandbox -p <p> build` | **delete** the stale file from the local volume (or `clean --purge`) |
| `BASE_DNF_PACKAGES` / `BASE_EXTERNAL_TOOLS` | `dev-sandbox build -f` | profile rebuilds on top |
| `VOLUMES`, `ENV`, `PODMAN_ARGS`, color, RAM, network, SSH, Privoxy, … | nothing | takes effect next run |

Commands:

```bash
dev-sandbox -p <profile> build        # rebuild profile (and base if missing)
dev-sandbox -p <profile> build -f     # rebuild without cache (--no-cache; rebuilds base too)
dev-sandbox -p <profile> clean        # remove the image and build files, ctx/ included (volumes kept)
dev-sandbox -p <profile> clean --purge # the same AND all volumes (shared ones, .dir@name, are kept)
```

To refresh one dotfile without purging the whole profile, delete just that file from
the local volume, then run again:

```bash
# inside the sandbox
rm ~/.local/etc/<name>                        # e.g. bashrc.local
# or from the host
podman run --rm -v <profile>-sandbox-local:/x alpine rm -f /x/etc/<name>
dev-sandbox -p <profile>                      # entrypoint recreates it on next start
```

> Removing the `*-sandbox-local` volume also deletes bash history and all pip/npm
> packages installed in the session. Agent credentials live in separate volumes
> (`.claude`, `.gemini`), so they survive unless you remove those too (or `clean --purge`).
> Your `~/.dev-sandbox/*.sh` config files are never touched by `clean`.

---

## CLI reference

```
dev-sandbox                           Start the default profile
dev-sandbox -p <profile>              Start a specific profile
dev-sandbox build [-f]                Build the profile image (-f: no cache)
dev-sandbox info                      Show the resolved settings for a profile
dev-sandbox profiles                  List configured profiles
dev-sandbox ls                        List running sandboxes
dev-sandbox exec [-s NAME] [cmd …]    Shell (or cmd) as dev in a running sandbox:
                                      -s NAME from ls, default: this directory's
dev-sandbox -- cmd …                  Start a new sandbox and run cmd instead of a shell
dev-sandbox status                    Image/volume health and system info
dev-sandbox clean [--purge]           Remove image and build files (--purge: also its volumes,
                                      not the shared ones)
dev-sandbox version | --version       Print version
dev-sandbox help                      Full help

-p <profile>            Select profile (default: first in ALL_PROFILES)
--config NAME|PATH      Source a config/profile file (repeatable, or a,b,c;
                        a bare NAME only from ~/.dev-sandbox)
--krun | --no-krun      Force microVM / standard container
--tsi                   Force TSI networking (bypasses passt/firewall)
--ram MiB | --cpus N    Resource limits
--force                 Kill an existing session for this directory and restart
--net open | locked     Network mode
--allow host:port       Allow one egress destination (repeatable → filtered)
--allow-dns [IP[:p]]    Allow DNS (default auto = resolv.conf; a host name:
                        --allow-dns=NAME)
--proxy PORT            Route traffic via a host SOCKS5 proxy
--run-privoxy | --no-privoxy
--privoxy-socks host:p  Upstream SOCKS for Privoxy
--ssh-port PORT         Enable sshd on a host port
--ssh-key PATH          Install a public key for SSH
--env KEY=VALUE | --env KEY   Set / forward an environment variable (repeatable; -e)
```

---

## Examples

```bash
# Only what Claude Code needs (install and log in first, with an open network)
dev-sandbox --allow api.anthropic.com:443 --allow platform.claude.com:443

# VS Code Remote SSH (needs --no-krun)
dev-sandbox --no-krun --ssh-port 2228 --ssh-key ~/.ssh/id_ed25519.pub

# Resolved settings of a profile
dev-sandbox -p research info
```

## Connecting to host services

From inside the container, reach a service listening on the host (a database, an LLM
server, a dev server) via the hostname `host.containers.internal`:

```bash
curl http://host.containers.internal:11434/api/tags   # host Ollama
psql -h host.containers.internal -U myuser mydb        # host PostgreSQL
getent hosts host.containers.internal                  # verify it resolves
```

This is also how `--proxy` / Privoxy reach the host SOCKS5 endpoint. Note that under
`--no-krun` the container has its own network namespace, so `localhost` /
`127.0.0.1` means the **container itself**, not the host — always use
`host.containers.internal` for host services.
