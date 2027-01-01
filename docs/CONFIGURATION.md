# Configuration

dev-sandbox works without any configuration. When you want something else, write a small file and load it
with `--config`; the script itself does not need to be changed.

The first half goes from simple to special. The second half, from [Rebuilding](#rebuilding) on, is for
looking things up. Why things work this way is in [Architecture](ARCHITECTURE.md).

- [Installing and updating](#installing-and-updating)
- [Using a config](#using-a-config)
- [What persists between sessions](#what-persists-between-sessions)
- [Your own config](#your-own-config): [packages](#more-packages) ·
  [new profile](#adding-a-new-profile) · [camera, USB, ports](#devices-and-ports) ·
  [windows and desktop](#windows-and-desktop) ·
  [same image, other volumes](#same-image-other-volumes-from) · [based on datalab](#one-base-image-your-own-profiles)
- [Example: a notebook with an agent](#example-a-notebook-with-an-agent)
- [Connecting to host services](#connecting-to-host-services)
- [SSH and VS Code](#ssh-and-vs-code)
- [Rebuilding](#rebuilding)
- [All settings](#all-settings)
- [Advanced configs](#advanced-configs)
- [CLI reference](#cli-reference)

---

## Installing and updating

[`install.sh`](../install.sh) installs the script and everything in `configs/`, and updates them later:

```bash
curl -fsSL https://raw.githubusercontent.com/kosmrljt/dev-sandbox/main/install.sh | bash

./install.sh              # from a clone: what is in the clone
./install.sh datalab      # only this config
./install.sh -n           # only show what would change
```

**To read it first, or to stay on one version**, take a clone and look at `dev-sandbox.sh` and `install.sh`; `./install.sh -n`
changes nothing. Or name a commit, which cannot change later:

```bash
R=COMMIT      # from the list of commits on GitHub, or a version such as v1.2.0
curl -fsSL "https://raw.githubusercontent.com/kosmrljt/dev-sandbox/$R/install.sh" | BRANCH=$R bash
```

- Files that you did not change are updated together. For a file with your changes it asks, can show the
  difference, and keeps yours if you press Enter. If you replace it, your last version is in
  `~/.dev-sandbox/config-backup/`.
- Configs of your own are not touched: keep your changes in a file with its own name, such as `work.sh`.
- A directory such as `datalab_src/` always follows its config, `datalab.sh`.
- The script goes where `dev-sandbox` is in your `PATH`, else to `~/.local/bin`. For another place:
  `DEV_SANDBOX_BIN=~/scripts/dev-sandbox.sh ./install.sh`.

**Requirements:** Podman 4 or newer. For krun, the default, also `crun-krun`, `libkrun` and
`passt`; on a system without them use `--no-krun`. What is missing is
reported before the first build.

**By hand:** the script alone is enough.

```bash
mkdir -p ~/.local/bin
curl -o ~/.local/bin/dev-sandbox https://raw.githubusercontent.com/kosmrljt/dev-sandbox/main/dev-sandbox.sh
chmod +x ~/.local/bin/dev-sandbox
```

**Removing everything:** first `clean --purge` for each profile you used, with its `--config` if it has one. It also
deletes the logins. A profile with `FROM`, such as `work`, has no image: clean the other one too, here `datalab`.

```bash
dev-sandbox -p claude clean --purge
dev-sandbox --config datalab clean --purge
podman rmi dev-sandbox-base
rm -r ~/.dev-sandbox ~/.local/bin/dev-sandbox      # also your own configs
podman volume ls --filter name=-sandbox-           # what is left: shared volumes, remove with podman volume rm
```

**A project in a gocryptfs directory:** mount it with `-allow_other` and enable `user_allow_other` in
`/etc/fuse.conf`, otherwise Podman cannot read it.

---

## Using a config

A config is a file in `~/.dev-sandbox/`. Load it by its name:

```bash
dev-sandbox --config datalab                    # ~/.dev-sandbox/datalab.sh
dev-sandbox --config datalab,no_logs            # several, in this order
dev-sandbox --config datalab -p datalab         # -p selects one of its profiles
dev-sandbox --config ~/my-configs/my.sh         # a file elsewhere, by path
```

There are two kinds:

- **A profile**, such as [`datalab`](../configs/datalab.sh) or [`decompile`](../configs/decompile.sh). It usually
  makes itself the default, so `-p` is not needed.
- **An add-on** changes the profile you run, whichever it is. [`_git-guard`](../configs/_git-guard.sh)
  blocks `git push`, tags, new branches, `reset --hard` and `clean -f`; [`no_logs`](../configs/no_logs.sh) stops usage
  logs. The full list is in the [README](../README.md#optional-configs).

`_git-guard` is part of the image, so load it at every build, always after the profile:
`dev-sandbox --config datalab,_git-guard build`. It keeps an agent to the rules, but is not a hard barrier.

`dev-sandbox --config <name> info` shows the result: runtime, network, volumes, packages and agents.

> ⚠️ **A config runs on your host**, not in the sandbox. It is a bash script and can do anything you can.
> Load only configs you trust. A config inside the current project is refused, also through a link,
> because the agent could change it.

---

## What persists between sessions

| Data | Kept in |
|---|---|
| Your project, `/app/<dir>` | your directory on the host |
| pip and npm packages, scripts, shell settings, history, `git config --global` | volume → `~/.local` |
| Logins, settings and caches of the agents (`~/.claude`, `~/.cache`, …) | a volume for each |
| SSH host keys, startup scripts, wrappers, Privoxy config | volume → `/etc/sandbox` |
| **Not kept:** packages installed with `sudo dnf`, everything else | add packages to [your config](#more-packages) |

`dev-sandbox -p <profile> clean` removes the image and keeps the volumes. `clean --purge` also removes the
volumes, with the logins and history in them. Your configs are never touched.

---

## Your own config

### More packages

One line is enough. This adds packages to the built-in profile `claude`:

```bash
# ~/.dev-sandbox/mytools.sh
PROFILE_claude_DNF+=(ffmpeg-free strace)
```

```bash
dev-sandbox --config mytools build      # once
dev-sandbox                             # the packages are in the image
```

Load the config at every later `build` too, otherwise the new image is without them.

Every setting has this form: `PROFILE_<profile>_<SETTING>`. All of them are listed in
[All settings](#all-settings). For a list, `+=( )` adds to the list of the profile and `=( )` replaces it. If the
profile has no such list, the default is lost in both cases; `PODMAN_ARGS` [below](#devices-and-ports) shows how to
keep it.

### Adding a new profile

```bash
# ~/.dev-sandbox/test.sh
PROFILE_test_DESCRIPTION="My test sandbox"
PROFILE_test_AGENTS=('pip install --user aider-chat')         # how to install the agent

PROFILE_test_COLOR="33"                                       # yellow prompt
PROFILE_test_DNF=(htop strace)
PROFILE_test_VOLUMES=(.cache .config)                         # directories of ~ to keep
PROFILE_test_ENV=("OLLAMA_HOST=http://host.containers.internal:11434")
PROFILE_test_ENV_PASS=("ANTHROPIC_API_KEY")                   # value comes from the host

ALL_PROFILES=(test)
```

```bash
dev-sandbox --config test build
dev-sandbox --config test
```

Only the description and `ALL_PROFILES` are needed, the rest has defaults. `ALL_PROFILES` lists the profiles
you can choose, and the first one is the default. `ALL_PROFILES+=(test)` keeps the built-in ones as well;
then start yours with `-p test`.

Do not write secrets into a config. Forward them from the host with `ENV_PASS`, as above.

### Devices and ports

A camera, USB or GPU needs a standard container instead of krun:

```bash
# ~/.dev-sandbox/camera.sh: build once, then start, both with --config camera
PROFILE_claude_USE_KRUN=false
PROFILE_claude_DNF+=(v4l-utils)
PROFILE_claude_PODMAN_ARGS=(
    "${DEFAULT_PODMAN_ARGS[@]}"             # keep the default /tmp and /var/log
    --group-add keep-groups                 # your groups on the host, such as video
    --device /dev/video0                    # camera
    -p 127.0.0.1:8080:8080                  # port, reachable only from your computer
)
```

- **Only a port?** Leave out `USE_KRUN=false`, it works in krun too. Below 1024 in the sandbox it needs
  [one more option](ARCHITECTURE.md#krun-networking).
- `PODMAN_ARGS` takes any option of `podman run`. For USB devices use `--device /dev/bus/usb`, for a serial
  port `--device /dev/ttyUSB0`.
- A device must be plugged in before the start, otherwise Podman refuses to start.
- Your user on the host must be allowed to use it: usually group `video` for cameras, `dialout` for serial ports.
- **`Permission denied`** on a serial port: the group may not be enough. Give your user access on the host, after
  every plugging in: `sudo setfacl -m u:$USER:rw /dev/ttyUSB0`.
- For one session, without a config of your own:
  `ADD_PODMAN_ARGS='-p 127.0.0.1:8080:8080' dev-sandbox --config add_args`

[`work.example.sh`](../configs/work.example.sh) has all this ready, and adds only devices that are plugged in.

### Windows and desktop

Programs with a window can be shown in two ways:

| | Wayland, as in `datalab` | VNC, as in `vncgui` |
|---|---|---|
| You see | each window on your own desktop | a whole XFCE desktop in one VNC window |
| Speed | like a normal program, can use the GPU | slower, no GPU |
| Works with | Wayland programs: browsers, Qt, GTK | all, also older X11 and Java programs |
| Needs on the host | a Wayland session, the default on Fedora | only a VNC viewer |
| Separation from your desktop | shares its socket | separate |

**Wayland.** `datalab` and `work` share it by themselves if the host has it (`echo $WAYLAND_DISPLAY`):

```bash
dev-sandbox --config datalab
chrome                          # Chromium opens on your desktop
xwin with java -jar app.jar     # an X11 program, in a window of its own

# on the host
DL_AUDIO=auto dev-sandbox --config datalab      # with sound (off by default) and microphone
DL_WAYLAND=off dev-sandbox --config datalab     # without windows
```

For your own profile, build on `datalab`, [as below](#one-base-image-your-own-profiles).

**VNC.** `vncgui` is built in and has Firefox and Java, but no agent:

```bash
dev-sandbox -p vncgui
dev-sandbox -p vncgui --krun                            # the whole desktop in a small VM
dev-sandbox -p vncgui --env SANDBOX_VNC_PASS=secret      # own password, up to 8 characters

vncviewer localhost:5901        # on the host; default password: sandbox
```

With an agent and your own packages:

```bash
# ~/.dev-sandbox/desktop.sh, then: dev-sandbox --config desktop -p vncgui build
PROFILE_vncgui_DNF+=(gimp)
PROFILE_vncgui_AGENTS=('curl -fsSL https://claude.ai/install.sh | bash')
PROFILE_vncgui_VOLUMES+=(.claude)                         # keep its login
```

[`decompile`](../configs/decompile.sh) uses the same desktop. What sharing the desktop and sound means for security:
[security model](SECURITY.md#shared-desktop-sound-and-devices).

### Same image, other volumes (FROM)

A second login, for example a work account, needs no second image. `FROM` uses the image and the settings of
another profile, but its own volumes:

```bash
# ~/.dev-sandbox/account2.sh
PROFILE_account2_FROM=claude
PROFILE_account2_DESCRIPTION="Claude, second account"
PROFILE_account2_COLOR="34"
ALL_PROFILES+=(account2)
```

```bash
dev-sandbox --config account2 -p account2       # log in once; nothing to build
```

What comes from where:

| | In `account2` |
|---|---|
| **Image**: `DNF`, `TOOLS`, `AGENTS`, `CTX`, `IMAGE_VERSION`, `ROOT_STARTUP`, `ROOT_WRAPPERS`, `DEV_DOTFILES` | always from `claude`; setting one is an error |
| **All other settings** | from `claude`, unless you set your own |
| **Content of the volumes** | its own, unless you share a volume |

- Secrets (`ENV_PASS`) and devices, mounts and ports (`PODMAN_ARGS`) are inherited too.
- `+=` does not add to an inherited list. Repeat that list first:
  `PROFILE_account2_ENV=("${PROFILE_claude_ENV[@]}" A=1)`. An empty `=()` clears it.
- Give each profile its own `SSH_PORT`. The host keys differ, so `ssh` refuses a second profile on the same
  port. Ports in `PODMAN_ARGS` must differ if both run at once.
- `FROM` must name a profile with its own image, not one that uses `FROM` itself. If that profile is in another
  config, load it first: `--config decompile,re`.
- Changing an existing profile to `FROM` keeps its volumes; `clean` removes its old image.

#### Sharing a volume

`.dir@name` in `VOLUMES` uses the volume of another profile:

```bash
PROFILE_account2_VOLUMES=(.claude .cache@claude)    # own login, the cache of claude
```

| In `VOLUMES` | Used by |
|---|---|
| `.claude` | only this profile |
| `.cache@claude` | this profile and `claude`, which needs no change |
| `.cache@shared` | all profiles that write `@shared` |
| `.local@claude` | both: programs, pip packages, aliases. Only for profiles with the same image |

- **Share only between profiles you trust equally.** Through a shared directory one agent can run code in the
  other, and `.claude` contains the login.
- With a shared `.local`, bash and fish history and the git config stay separate. An agent that keeps its login in
  `~/.local/share` (OpenCode) shares it.
- `/etc/sandbox` is never shared. Sharing also works without `FROM`.
- `clean --purge` deletes only the volumes that a profile owns, not those it borrows with `@`. If others borrow from
  it, they lose that volume too; while one of them runs, this is refused.
- A volume such as `@shared` belongs to no profile. The first start prints `New shared volume: …`, which also
  shows a typo. Delete it with `podman volume rm shared-sandbox-cache`
  (list: `podman volume ls --filter name=-sandbox-`).

### One base image, your own profiles

One config can load another. [`datalab.sh`](../configs/datalab.sh) is made for this: several agents, Python,
JupyterLab, Chromium and MCP servers, built once. Your profiles on top differ in login, agents, devices or
ports.

[`work.example.sh`](../configs/work.example.sh) is ready to use. Copy it, and change what you want:

```bash
cd ~/.dev-sandbox && cp work.example.sh work.sh
dev-sandbox --config work build      # builds the image of datalab, for both
dev-sandbox --config work
```

The main lines in it:

```bash
source "$(dirname "${BASH_SOURCE[0]}")/datalab.sh"    # the base

PROFILE_work_FROM=datalab                             # its image, own volumes
PROFILE_work_VOLUMES=(.claude .config .cache@datalab) # own login, shared cache
PROFILE_work_ENV=("${PROFILE_datalab_ENV[@]}" "LAB_AGENTS=claude")   # of the agents in datalab, only this one

ALL_PROFILES=(work datalab)
```

A second copy with another name is the next profile.

**How a profile starts is its own choice.** Options such as `DL_AUDIO`, `DL_WAYLAND`, `DL_GPU` and `DL_PORT` only change
the start: set them in `work.sh` before the `source` line, and no build is needed. All are listed in `datalab.sh`.

**All of them use the same image**, so choose what is in it once, for all. In `datalab` that is `LAB_PARTS`. Set it on
the host in `~/.bashrc`, so that it is the same at every build and start:

```bash
export LAB_PARTS="science jupyter browser"      # all parts: see datalab.sh
```

Do not set it in `work.sh` if you also use `datalab`: the two would replace each other's image at every build. To add
Fedora packages for all of them, put `PROFILE_datalab_DNF+=(…)` in a small config and load it last at every build.

---

### Add your own agent or service to datalab

`datalab.sh` starts with a table of what you can change and where. You can add an agent or a program in the background
without changing it, and without a build. Put one file into your own directory next to it:

```
~/.dev-sandbox/
    datalab.sh             options and packages
    datalab_src/           the files of datalab, replaced as a whole by an update
        root_startup.sh    and others: the name is the setting that runs it, here ROOT_STARTUP
        agents/            claude.sh, vibe.sh ...        copy claude.sh for a new agent
        services/          jl.sh, chrome.sh ...          copy example.sh for a new service
        setup/parts/       jupyter.sh, browser.sh ...    the parts in LAB_PARTS
    datalab_own/           yours, an update never touches it
        agents/
        services/
```

**A service.** The name of the file is the command:

```bash
cd ~/.dev-sandbox && mkdir -p datalab_own/services datalab_own/agents
cp datalab_src/services/example.sh datalab_own/services/web.sh      # then change run() in it
dev-sandbox --config datalab

# in the sandbox
web             # starts it in the background and prints the address
web log -f
web stop
```

**An agent** needs three things: which directories must stay, how to install it, and what to set before it starts. This is how
`codex` is done:

```bash
# datalab_own/agents/NAME.sh, then in the sandbox: NAME
DIRS=(.codex)
install() { npm install -g --prefix "$HOME/.local" @openai/codex@latest; }
before()  { git_as "Codex"; }
```

It is installed when you start it for the first time. A file with the same name as in `datalab_src/` is used instead of
it, so you can also change `jl` or `chrome` in this way. The sandbox sees `datalab_own/` read-only.

- `DIRS` is read on your computer at every start, so read the file of somebody else before you use it.
- In a profile on top, such as `work.sh`, add the agent to `LAB_AGENTS` and its directory to `PROFILE_work_VOLUMES`.

**When something does not work**, look at the step where it goes wrong:

| Problem | Look at |
|---|---|
| a port, device or volume is missing | `dev-sandbox --config datalab info`, on the host: everything that the options turned into |
| the command does not exist | `ls -l /usr/local/bin /etc/bgrun`: is the file in `datalab_own/`, and did you start again? |
| a service does not start | `web log` |
| an agent does not install | `lab-agents install NAME`: shows the error |
| still not clear | `bash -x ~/.local/bin/dev-sandbox --config datalab info 2>&1 \| less`: every step on the host |

---

## Example: a notebook with an agent

The notebook is in the browser on your host, and the agent works in the same notebook. The Jupyter MCP server,
which connects them, is not in the image by default. Add `jupyter_mcp` to `LAB_PARTS` in `~/.bashrc`:

```bash
export LAB_PARTS="science jupyter jupyter_mcp browser serena"
```

```bash
dev-sandbox --config datalab build
dev-sandbox --config datalab

# in the sandbox
claude                  # datalab installs it at first use: log in, then exit
jl                      # start JupyterLab, open the printed URL on the host
lab-mcp on jupyter      # connect the agent to it, once per project
claude
```

---

## Connecting to host services

In the sandbox `localhost` is the sandbox itself. Your computer is `host.containers.internal`:

```bash
curl http://host.containers.internal:11434/api/tags   # Ollama on the host
psql -h host.containers.internal -U myuser mydb        # PostgreSQL on the host
getent hosts host.containers.internal                  # check that the name works
```

This works for services that listen on all addresses (`0.0.0.0`). With the firewall, also with `--net internet`, allow it:
`--allow host.containers.internal:11434`.

### A service that listens only on 127.0.0.1

Many do, for good reason: then [nobody else in your network can reach them](SECURITY.md#services-on-your-computer-0000-or-127001).
Do not open them to `0.0.0.0` for the sandbox.
In a standard container podman can lead one port straight to `127.0.0.1` of your computer:

```bash
ADD_PODMAN_ARGS='--network pasta:-T,5432' dev-sandbox --no-krun --config add_args
psql -h 127.0.0.1 -U myuser mydb      # in the sandbox: PostgreSQL on the host
```

Now `127.0.0.1:5432` in the sandbox is `127.0.0.1:5432` on the host, and only this port. More ports: `pasta:-T,5432,-T,11434`.
The firewall does not block it, with any `--net` option. The same port must be free in the sandbox. It needs podman 5 or newer.

**Example: the agent uses Chrome on your computer.** On the host, start a separate Chrome, without your logins:

```bash
google-chrome --remote-debugging-port=9223 --user-data-dir="$HOME/.chrome-mcp"
ADD_PODMAN_ARGS='--network pasta:-T,9223' dev-sandbox --config datalab,add_args
```

In the sandbox:

```bash
curl http://127.0.0.1:9223/json/version      # test: Chrome answers
claude mcp add chrome-host -- chrome-devtools-mcp --browserUrl http://127.0.0.1:9223
```

Port 9223, because the browser inside datalab uses 9222.

> ⚠️ **This opens the sandbox.** Chrome runs on your host as you, and the agent controls it completely. Through it the agent can
> open `file:///home/you/.ssh/...`, save files in your home directory, and reach `localhost` and your local network. The separate
> `--user-data-dir` protects only your logins and cookies. Use it with an agent that you would also run without a sandbox, and close
> Chrome afterwards.

Most of the time you do not need it: the [browser inside datalab](#example-a-notebook-with-an-agent) also opens a window on
your desktop, the agent uses it in the same way, and it sees only the sandbox.

---

## SSH and VS Code

```bash
dev-sandbox --ssh-port 2228 --ssh-key ~/.ssh/id_ed25519.pub

ssh -p 2228 dev@localhost       # from another terminal
```

Without `--ssh-key` the password is the one in the line `sudo:` at start. The port is open only on your computer.

**With the firewall:** SSH into the sandbox works, and the sandbox still reaches only what you allow:

```bash
dev-sandbox --ssh-port 2228 --ssh-key ~/.ssh/id_ed25519.pub --allow api.anthropic.com:443
```

**VS Code Remote SSH:** add this to `~/.ssh/config` on the host, then in VS Code `Remote-SSH: Connect to Host` →
`sandbox`:

```
Host sandbox
    HostName localhost
    Port 2228
    User dev
    IdentityFile ~/.ssh/id_ed25519
    StrictHostKeyChecking no
    UserKnownHostsFile /dev/null
```

More memory helps: `--ram 8192`. It also works together with the firewall, even installing extensions, because VS Code
can download on the host and copy through SSH.

> ⚠️ **VS Code connects the sandbox with your computer.** Code in the sandbox can use this connection to run commands on
> the host, past the VM and the firewall. Use it only for a sandbox you trust, not for unknown agents or packages. Plain
> `ssh` does not have this problem. See the [security model](SECURITY.md#vs-code-remote-ssh).

**If the connection fails** (`Connection reset`, or VS Code stops at `open failed`), krun or passt on your system may be
too old. Tested on 2026-12-28 with Fedora 45, crun 1.31, libkrun 1.19.8. Try in this order:

| Add | SSH | VS Code | Firewall | Isolation |
|---|---|---|---|---|
| nothing (default) | ✓ | ✓ | ✓ | VM |
| `--tsi` | ✓ | — | — | VM |
| `--no-krun` | ✓ | ✓ | ✓ | container |

For a web server in the sandbox, publish its [port](#devices-and-ports).

---

## Rebuilding

Most settings work at the next start. Only what is in the image needs a build:

| You changed | Run | Also |
|---|---|---|
| Memory, network, `ENV`, `VOLUMES`, `PODMAN_ARGS`, color, SSH, … | nothing | |
| `DNF`, `TOOLS`, files in `CTX` | `build` | |
| `AGENTS` | `build` | the installed agent stays: run `install_agent` in the sandbox |
| `ROOT_STARTUP`, `ROOT_WRAPPERS` | `build` | if you edited the file in the sandbox: [take over the new one](ARCHITECTURE.md#generated-files-in-the-rootconf-volume) |
| `DEV_DOTFILES` | `build` | your file stays: delete it in the sandbox, for example `rm ~/.local/etc/bashrc.local`, and start again |
| `BASE_DNF_PACKAGES`, `BASE_EXTERNAL_TOOLS` in the script | `build -f` | then `build` for the other profiles |

```bash
dev-sandbox -p <profile> build           # uses the cache; builds the base if needed
dev-sandbox -p <profile> build -f        # everything again, the base too
```

A build never touches volumes. If a broken shell setting keeps you out
of the sandbox, delete the file from the host:

```bash
podman run --rm -v <profile>-sandbox-local:/x alpine rm -f /x/etc/bashrc.local
```

### Image version

An image is not rebuilt by itself, but a start warns when it is too old:

```
⚠ Image decompile-sandbox-image is outdated (version 1-1, now 1-2) — run build
```

- The first number belongs to dev-sandbox, the second is `IMAGE_VERSION` of the profile. **Increase yours**
  when others who use your config must build again.
- The base image has its own number. If it is too old, `build` renews it too.
- These numbers are not the version of dev-sandbox. `dev-sandbox -p <profile> status` shows the number of the
  profile image and which dev-sandbox built it.

---

## All settings

Write `PROFILE_<profile>_<NAME>` for one profile, or `DEFAULT_<NAME>` for all that do not set it (not for
`FROM`).

**Which value is used**, if there are several:

```
option (--ram 8192)  >  PROFILE_claude_RAM  >  the profile in FROM  >  DEFAULT_RAM
```

Three defaults can also come from the environment: `DEV_SANDBOX_RAM` (MiB), `DEV_SANDBOX_CPUS` and
`DEV_SANDBOX_STORAGE`, another place for the images and volumes of Podman:

```bash
DEV_SANDBOX_STORAGE="/mnt/disk2/podman" dev-sandbox
```

**General**

| Name | Default | |
|---|---|---|
| `DESCRIPTION` | — | Shown by `profiles`, `status` and `info` |
| `COLOR` | `0` | Prompt: `31` red, `32` green, `33` yellow, `34` blue, `35` magenta. Shows at a glance how much you trust a profile |
| `FROM` | — | Use the image and settings of [another profile](#same-image-other-volumes-from) |
| `USE_KRUN` | `true` | `false` = [standard container](ARCHITECTURE.md#choosing-a-runtime) |
| `RAM` | `4096` | Memory in MiB |
| `CPUS` | — | Number of cores; empty = all |

**Network** ([explained](ARCHITECTURE.md#network-modes))

| Name | Default | |
|---|---|---|
| `NET_MODE` | `open`, `datalab`: `internet` | `open`, `internet` = not the local network, `locked`, or `filtered` = only what `--allow` and the proxy open. `--allow` itself is only an option, not a setting |
| `RUN_PRIVOXY` | `false` | HTTP proxy in the sandbox on port 8118, passes everything to the SOCKS proxy |
| `PRIVOXY_SOCKS` | `host.containers.internal:1080` | Address of the SOCKS proxy |
| `SSH_PORT` | `0` | SSH server on this port of your host, `127.0.0.1` only; `0` = off |
| `SSH_KEY` | — | Your public key, for example `~/.ssh/id_ed25519.pub`; without it, use the sudo password |

**Environment, storage, devices**

| Name | Default | |
|---|---|---|
| `ENV` | `()` | `KEY=VALUE` |
| `ENV_PASS` | `()` | `KEY`; the value comes from the host. For secrets |
| `VOLUMES` | `(.cache)` | Directories of `~` to keep; `.dir@name` = [shared](#sharing-a-volume) |
| `PODMAN_ARGS` | `/tmp` 400 MB and `/var/log` 50 MB in memory | More options of `podman run`; see [Devices and ports](#devices-and-ports) |

**In the image** (needs a build)

| Name | Default | |
|---|---|---|
| `DNF` | `()` | Fedora packages |
| `TOOLS` | `()` | Other installation commands, run as root |
| `AGENTS` | `()` | Installation commands of agents, run as `dev` |
| `CTX` | — | Directory with your files for the build, see [Files for the build](#files-for-the-build-ctx) |
| `IMAGE_VERSION` | — | See [Image version](#image-version) |
| `ROOT_STARTUP` | — | Bash code, run as root at every start |
| `ROOT_WRAPPERS` | `()` | `name\|script`: a command `<name>` that comes first in `PATH`, for example to set something before an agent starts |
| `DEV_DOTFILES` | `bashrc.local`, `tmux.conf` | `name\|text`: files in `~/.local/etc`, written only if missing |

Every command in `TOOLS` and `AGENTS` is its own step of the build. After each one `/tmp` and the caches of pip, uv
and npm are deleted, so commands that share files in `/tmp` belong in one entry: `cmd1 && cmd2`.

---

## Advanced configs

### Rules for config files

- **Order:** configs are loaded after the built-in profiles and before the options are read. A config can
  change every `PROFILE_*` and `DEFAULT_*` variable, `ALL_PROFILES` and the [hooks](#run-hooks-prepost-run).
- **Variables of the options** (`NET_MODE`, `USE_KRUN`, `ALLOW_DESTINATIONS`, …) are reset after that. Write
  `PROFILE_<profile>_NET_MODE="locked"`, not `NET_MODE="locked"`.
- **Where a name is searched:** only in `~/.dev-sandbox/`, as `name`, `name.sh` and `name.conf` (the
  endings are also tried for a path). Never in the current directory. The file that is used is printed:
  `Load /full/path`.
- **Position:** options come before the command. What follows a command or `--` belongs to it:
  `dev-sandbox -- npx eslint --config ./x.js`.
- **An add-on** should do nothing unless it is needed, like `run_ssh_proxy`, which acts only with `--proxy`.
  Then it can always be loaded. It works either in the sandbox, with `ROOT_WRAPPERS` and `ROOT_STARTUP`
  (`_git-guard`), or on the host, with hooks (`hook_check`, `run_ssh_proxy`).

### Run hooks (pre/post-run)

Functions that run on the host, before the sandbox starts and after it ends:

```bash
_my_pre()  { _MY_DIR=$(mktemp -d); HOOK_PODMAN_ARGS+=(-v "${_MY_DIR}:/run/sandbox"); }
_my_post() { rm -rf "${_MY_DIR:-/nonexistent}"; }
PRE_RUN_HOOKS+=(_my_pre)
POST_RUN_HOOKS+=(_my_post)
```

- They run for every profile. A pre-run hook gets its name in `$1`, a post-run hook gets no argument.
- `HOOK_PODMAN_ARGS`, as above, adds options to `podman run`. Use it for what is known only at start, such as the temporary
  directory above; everything else belongs in `PODMAN_ARGS`.
- An error in a pre-run hook stops the start. The post-run hooks always run, also after Ctrl-C or a failed
  pre-run hook; an error in one is only reported.

### Files for the build (`CTX`)

Longer installation scripts are easier to keep as files. `CTX` names their directory, and in the image it is
`/opt/ctx`:

```bash
PROFILE_mytool_CTX="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/mytool_src"   # next to the config
PROFILE_mytool_TOOLS=("bash /opt/ctx/setup/install.sh")
```

- **Put installation scripts into the subdirectory `setup/`.** Only it is there when `TOOLS` and `AGENTS` run,
  the other files are added afterwards. If you change those, the installation does not run again.
  [`decompile`](../configs/decompile.sh) is an example. Without `setup/`, all files are there from the beginning.
- Links that lead out of the directory do not work in the image.
- Every build makes a new copy in `~/.dev-sandbox/<profile>/ctx`. Edit your directory, not the copy.
- Without `CTX`, an existing `~/.dev-sandbox/<profile>/ctx` is used as it is, for older configs that fill it
  themselves. Such a config must refresh it, or you run `clean` before `build`.

---

## CLI reference

```
dev-sandbox                           Start the default profile
dev-sandbox -p <profile>              Start a specific profile
dev-sandbox build [-f]                Build the profile image (-f: all again, base too)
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
--tsi                   krun: TSI instead of passt networking, if passt does not work
                        (no firewall); ignored in a standard container
--ram MiB | --cpus N    Resource limits
--force                 Kill an existing session for this directory and restart
--net open | internet | locked   Network mode (internet: no local network)
--allow host:port       Allow one egress destination (repeatable → filtered)
--allow-dns [IP[:p]]    With the firewall: also allow DNS, to this server or, without
                        a value, the usual one (a host name: --allow-dns=NAME)
--proxy PORT            Route traffic via a host SOCKS5 proxy
--run-privoxy | --no-privoxy
--privoxy-socks host:p  Upstream SOCKS for Privoxy
--ssh-port PORT         Enable sshd on a host port
--ssh-key PATH          Install a public key for SSH
--env KEY=VALUE | --env KEY   Set / forward an environment variable (repeatable; -e)
```

Examples:

```bash
# Only what Claude Code needs (install and log in first, with an open network)
dev-sandbox --allow api.anthropic.com:443 --allow platform.claude.com:443

# Untrusted code, without network (an online agent does not work then)
dev-sandbox -p research --net locked
```

`--env KEY=VALUE` is visible in the process list of the host. Use `--env KEY` for secrets.
