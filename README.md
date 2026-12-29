# dev-sandbox

[![version](https://img.shields.io/github/v/tag/kosmrljt/dev-sandbox?sort=semver)](https://github.com/kosmrljt/dev-sandbox/tags)
[![tests](https://github.com/kosmrljt/dev-sandbox/actions/workflows/tests.yml/badge.svg?branch=main)](https://github.com/kosmrljt/dev-sandbox/actions/workflows/tests.yml?query=branch%3Amain)

**Run AI coding agents in isolated Podman containers. The agent sees only the folder you start it in, not the rest of your files.**

One self-contained bash script, with optional configs. No dependencies beyond Podman.
Developed and used on Fedora 44 and 45, works on other Linux distributions with Podman.

<details>
  <summary>▶️ Watch a short demo (GIF)</summary>
  <br>
  <img src="https://github.com/kosmrljt/dev-sandbox/blob/main/docs/demo.gif" alt="Demo">
</details>

## Why

An AI agent runs code on your computer. Without isolation it, or a malicious package it installs,
can read your SSH keys, browser cookies and API keys, or delete your files.

In dev-sandbox it gets its own environment with only the current project directory.

## Quick start

```bash
# 1. Podman
sudo dnf install podman crun-krun libkrun passt    # only Fedora
sudo apt install podman crun                       # only Ubuntu 24.04+, Debian

# 2. dev-sandbox (asks before each step, no root)
curl -fsSL https://raw.githubusercontent.com/kosmrljt/dev-sandbox/main/install.sh | bash
```

Then put your files in one folder and start there, instead of `~/my-project` (your home directory itself is refused):

```bash
cd ~/my-project && dev-sandbox      # Ubuntu, Debian: add --no-krun
```

The first start builds the image (~1.6 GB, a few minutes). Then type `claude` and log in with your Claude
account (paid plan). Type `exit` to leave: your files are in your folder; logins, settings and pip packages are kept too.

**Next time:** the same `cd` and `dev-sandbox`, then `claude --continue`.

The script alone is enough, the configs are extras:
[read it first, install by hand, update, remove](docs/CONFIGURATION.md#installing-and-updating).

## Profiles

Every profile has its own logins, settings and conversations.

```bash
dev-sandbox                 # claude: Claude Code (default)
dev-sandbox -p agy          # Antigravity
dev-sandbox -p vncgui       # XFCE desktop: vncviewer localhost:5901, password: sandbox
dev-sandbox -p research     # empty, for an agent you do not trust yet
```

## Common options

By default the sandbox can reach the internet, your local network and services on your computer.

```bash
dev-sandbox --net internet                  # internet, but not your local network and computer
dev-sandbox --net locked                    # no network
dev-sandbox --allow api.anthropic.com:443 --allow platform.claude.com:443    # only Claude (install and log in first)
dev-sandbox --proxy 1080                    # everything through a SOCKS proxy on the host
dev-sandbox --env ANTHROPIC_API_KEY         # pass a variable from the host
dev-sandbox --ram 8192 --cpus 8             # limits
dev-sandbox help                            # all options
```

## Optional configs

The installer also puts these into `~/.dev-sandbox/`. Load them with `--config`:

```bash
dev-sandbox --config datalab
dev-sandbox --config datalab,no_logs        # a profile and an add-on
```

| Profile | |
|---|---|
| [`datalab`](configs/datalab.sh) | Several agents, Python, [JupyterLab](docs/CONFIGURATION.md#example-a-notebook-with-an-agent) and a browser |
| [`decompile`](configs/decompile.sh) | Analysis of binaries you are allowed to inspect |
| [`work.example`](configs/work.example.sh) | Template for your own: `datalab` with its own login, webcam and USB |

| Add-on | |
|---|---|
| [`no_logs`](configs/no_logs.sh) | Agents do not send usage logs |
| [`_git-guard`](configs/_git-guard.sh) | Blocks `git push` and destructive git commands. Load it at every `build` |
| [`hook_check`](configs/hook_check.sh) | Warns when a session added a hook (git, Claude Code, VS Code) that can start a program on your host |
| [`run_ssh_proxy`](configs/run_ssh_proxy.sh) | Opens an SSH tunnel for `--proxy` |
| [`add_args`](configs/add_args.sh) | Extra podman options for one session |
| [`pin_name`](configs/pin_name.sh) | Fixed sandbox name for a directory |
| [`bg_color`](configs/bg_color.sh) | Tints the terminal during a session |

Your own profile is a few lines, for example [a second Claude account](docs/CONFIGURATION.md#same-image-other-volumes-from)
or [more packages](docs/CONFIGURATION.md#adding-a-new-profile).

## Good to know

- On Fedora a session runs in a krun microVM, a small VM with its own kernel. `--no-krun` uses a
  standard container: [which one to choose](docs/ARCHITECTURE.md#choosing-a-runtime),
  [krun limitations](docs/ARCHITECTURE.md#krun-limitations).
- The agent can read everything in your project, also passwords in `.env` files.
- What the agent writes can run on your host later, when you build the project or use git there. Run it in the
  sandbox, or [review it first](docs/SECURITY.md#what-the-agent-writes-can-later-run-on-your-host).

## Related

[sockLight](https://github.com/kosmrljt/socklight) — SOCKS5 proxy with live terminal dashboard. Route sandbox traffic through it to see every connection and DNS query.

## Documentation

- [Architecture](docs/ARCHITECTURE.md) — how dev-sandbox works (images, volumes, networking, krun vs standard containers)
- [Configuration](docs/CONFIGURATION.md) — all profile variables, priority chain, persistence, CLI reference
- [Security model](docs/SECURITY.md) — isolation boundaries, known limitations, sudo password handling, network modes
- [Testing guide](docs/TESTING.md) — step-by-step tests for all features, can be also a practical tutorial
- [Bash tricks](docs/BASH-TRICKS.md) — patterns and gotchas discovered while building the script

## License

[![license](https://img.shields.io/github/license/kosmrljt/dev-sandbox)](LICENSE) © Tomaž Košmrlj

Inspired by the [Fedora Magazine article on sandboxing AI agents with microVMs](https://fedoramagazine.org/sandbox-ai-coding-agents-with-microvms-on-fedora-linux/). 
Built through iterative pair programming with [![Claude](https://img.shields.io/badge/Claude-D97757?logo=claude&logoColor=white)](https://claude.com/claude-code) (Anthropic).
