# dev-sandbox

[![tests](https://github.com/kosmrljt/dev-sandbox/actions/workflows/tests.yml/badge.svg?branch=develop)](https://github.com/kosmrljt/dev-sandbox/actions/workflows/tests.yml?query=branch%3Adevelop)

**Run AI coding agents in isolated Podman containers, optionally with krun microVMs.**

For Linux distributions with Podman support. Developed and tested on Fedora 44 (45).

One self-contained bash script. No dependencies beyond Podman. Configure profiles, build, run — everything in a single file.

## Why

AI coding agents need shell access and run arbitrary code. Without isolation:

- An agent can read `~/.ssh/`, `~/.aws/`, browser cookies, API keys
- A malicious pip package in `setup.py` can exfiltrate data silently
- Prompt injection in a file can instruct the agent to run destructive commands
- You have no visibility into what network connections the agent makes

dev-sandbox runs each agent in its own isolated environment with only the current project directory visible.


## Quick start

<details>
  <summary>▶️ Watch a short demo (GIF)</summary>
  <br>
  <img src="https://github.com/kosmrljt/dev-sandbox/blob/main/docs/demo.gif" alt="Demo">
</details>

```bash
# Prerequisites (Fedora/RHEL)
sudo dnf install podman crun-krun libkrun passt

# Prerequisites (Ubuntu/Debian)
sudo apt install podman crun

# Install
curl -o ~/.local/bin/dev-sandbox https://raw.githubusercontent.com/kosmrljt/dev-sandbox/develop/dev-sandbox.sh
chmod +x ~/.local/bin/dev-sandbox

# Optionally install new profiles
mkdir -p ~/.dev-sandbox
curl -L https://github.com/kosmrljt/dev-sandbox/archive/refs/heads/develop.tar.gz \
  | tar xz -C ~/.dev-sandbox --strip-components=2 dev-sandbox-develop/configs

# Run from your project directory
cd ~/my-project
dev-sandbox                      # with krun (Fedora)
dev-sandbox --no-krun            # without krun (Ubuntu or any Linux)
```

First run: Builds the container image (~1.6 GB, takes a few minutes).
Subsequent runs: Starts in (mili)seconds. Agent setup and logins are preserved across sessions.

Once inside, you are in an isolated container:

```
[claude] /app/my-project--[HASH]$          ← colored prompt shows profile name
```

- You are user `dev`, not your host user
- Only your project directory is visible (mounted at `/app/...`)
- Your home directory, SSH keys, and other host files are not accessible
- pip packages, credentials, and config persist between sessions in named volumes
- Type `exit` to leave



> **Note (2026-10-25):** After a recent Fedora update, krun's passt networking broke
> (`start passt` error) due to a crun-krun ↔ passt version mismatch. Workaround: `sudo dnf downgrade passt` — or run with `--tsi`.

> Test if the package update resolves the issue: `podman run --rm --annotation run.oci.handler=krun --annotation krun.use_passt=1 fedora:44 echo ok `

## Profiles

Four built-in profiles with color-coded prompts. Each is isolated — separate volumes, credentials, and settings.

| Profile | Agent | Color | Description | 
|---|---|---|---|
| `claude` (default) | Claude Code: claude | Green |  |
| `research` | None (template) | Red | Add your own untrusted agents |
| `agy` | Antigravity: agy | Yellow | Google AI agent |
| `vncgui` | GUI apps | Purple | VNC + XFCE desktop |

```bash
dev-sandbox                         # claude (default)
claude                              # start agent inside container

dev-sandbox -p vncgui               # XFCE desktop
# On host: connect with VNC viewer (e.g. TigerVNC)
vncviewer localhost:5901            # password: sandbox
```

Show resolved settings for any profile:

```bash
dev-sandbox info                    # default profile
dev-sandbox -p research info        # specific profile
```
## Usage examples

```bash
# All traffic through SOCKS proxy on host
dev-sandbox --proxy 1080

# No outbound traffic
dev-sandbox --net locked

# SSH for VS Code (requires --no-krun)
dev-sandbox --no-krun --ssh-port 2228 --ssh-key ~/.ssh/id_ed25519.pub

# Pass env from host (never in script or CLI history)
dev-sandbox --env ANTHROPIC_API_KEY

# Resource limits
dev-sandbox --ram 8192 --cpus 8
```

All flags: `dev-sandbox help`


## Requirements

- **Podman 4.x+** 
- **crun-krun** + **libkrun** — optional, for krun microVM mode. Without them, use `--no-krun` for standard containers
- **passt** — needed in krun mode (networking for `--allow`, `--net locked` and sessions without SSH); `--allow` and `--net locked` in krun mode need crun 1.27.1+

In krun mode, crun-krun, libkrun and passt are checked before an image is built (`build`, `info`, or the first start).

If running dev-sandbox from a **gocryptfs**-mounted directory, mount with `-allow_other` and enable `user_allow_other` in `/etc/fuse.conf`. Otherwise Podman's user namespace cannot access the FUSE mount.


## Choosing a runtime

| Need | Runtime |
|---|---|
| VM isolation + firewall | krun, SSH off (auto-passt) |
| VM isolation + SSH terminal | krun (auto-TSI) or `--tsi` |
| VS Code Remote SSH | `--no-krun` |
| Firewall + SSH | `--no-krun` |

krun runs its own Linux kernel inside a microVM — a different isolation boundary than container namespaces. Standard container shares the host kernel but has full support for SSH tunneling and firewall.

Architecture details: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

```mermaid
graph LR
    Script[dev-sandbox.sh] -->|build| Image[Profile Image]
    Script -->|run| Container
    Container --- Volumes[Named Volumes]
    Project[Project Dir] -->|bind mount| Container
```


## Configuration

Defaults apply to all profiles. Each profile only overrides what differs:

```bash
DEFAULT_USE_KRUN=true
DEFAULT_SSH_PORT=0
DEFAULT_COLOR="0"              # 31=red, 32=green, 33=yellow

PROFILE_claude_COLOR="32"      # Green — trusted

PROFILE_research_COLOR="31"    # Red — untrusted
PROFILE_research_SSH_PORT=0    # No SSH → passt → firewall works

ALL_PROFILES=(claude research agy vncgui)
```

Adding a new profile:

```bash
PROFILE_test_DESCRIPTION="My test sandbox"
PROFILE_test_COLOR="33"
ALL_PROFILES=(claude research agy vncgui test)
```

A second profile with the same image but its own login and history (nothing is built twice):

```bash
PROFILE_work_FROM=claude
PROFILE_work_DESCRIPTION="Claude, work account"
PROFILE_work_VOLUMES=(.claude .cache@claude)   # own .claude, shared .cache
ALL_PROFILES+=(work)
```

See [FROM](docs/CONFIGURATION.md#same-image-other-volumes-from) for what can be shared.

Settings resolve: CLI flag > Profile > Environment > Default.

### External config files

Instead of editing the script, profiles and policies can be kept in separate config files loaded with `--config`. Config files can define new profiles (e.g. hardware development with USB and Wayland access) or modify existing ones (e.g. restricting git commands like push, tag, and branch creation). Multiple configs are composable:

```bash
dev-sandbox --config devhw.sh                          # new profile
dev-sandbox --config _git-guard.sh                     # policy for all profiles
dev-sandbox --config devhw.sh --config _git-guard.sh   # combine both
```

Config files given by name are loaded from `~/.dev-sandbox/`; a file elsewhere needs a path (`--config ~/my-configs/my.sh`). Files inside the current project are refused: the sandbox could change them, and they run on the host. Install the included examples:

```bash
mkdir -p ~/.dev-sandbox
curl -sL https://github.com/kosmrljt/dev-sandbox/archive/refs/heads/main.tar.gz \
  | tar -xz -C ~/.dev-sandbox --strip-components=2 dev-sandbox-main/configs
```

Full configuration reference: [docs/CONFIGURATION.md](docs/CONFIGURATION.md).

## Known limitations

- **Workspace Security**: An agent can write to `.git/hooks` and persistent volumes, which execute on the next run. See [docs/SECURITY.md](docs/SECURITY.md).
- **krun + SSH port mapping**: Does not work with passt networking. The script uses passt when firewall is active or SSH is off, TSI otherwise; with a firewall, SSH is turned off for that session.
- **TSI connection bottleneck**: TSI stalls under many concurrent connections (e.g. loading a portal with many resources). This is why passt is preferred. Use `--tsi` only for testing.
- **No `podman exec` with krun**: `dev-sandbox exec` connects through the session's SSH port instead (start with `--ssh-port`); otherwise use tmux for additional terminals.


## Related

[sockLight](https://github.com/kosmrljt/socklight) — SOCKS5 proxy with live terminal dashboard. Route sandbox traffic through it to see every connection and DNS query.

## Documentation

- [Architecture](docs/ARCHITECTURE.md) — how dev-sandbox works (images, volumes, networking, krun vs standard containers)
- [Configuration](docs/CONFIGURATION.md) — all profile variables, priority chain, persistence, CLI reference
- [Security model](docs/SECURITY.md) — isolation boundaries, known limitations, sudo password handling, network modes
- [Testing guide](docs/TESTING.md) — step-by-step tests for all features, can be also a practical tutorial
- [Bash tricks](docs/BASH-TRICKS.md) — patterns and gotchas discovered while building the script

## License

MIT © Tomaž Košmrlj

Inspired by the [Fedora Magazine article on sandboxing AI agents with microVMs](https://fedoramagazine.org/sandbox-ai-coding-agents-with-microvms-on-fedora-linux/). Built through iterative pair programming with Claude (Anthropic).
