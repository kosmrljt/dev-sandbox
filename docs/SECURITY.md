# Security Model

An AI agent runs commands with your rights. On your computer it could read your SSH keys and browser cookies, or delete your
files. In dev-sandbox it works in its own environment and sees one directory: your project.

| | |
|---|---|
| **Protected** | Your other files, keys, passwords and programs. A mistake or a malicious package stays in the sandbox. |
| **Shared with the agent** | The project directory: it can read and change everything in it. |
| **Open until you close it** | The network: internet, your local network and services on your computer. |

So every day:

1. Start with `dev-sandbox --net internet`, and your local network is closed too.
2. Keep passwords and keys out of the project.
3. Run and test the project in the sandbox. Before you run it on the host, [look at what changed](#what-the-agent-writes-can-later-run-on-your-host).

## Which options to use

| Situation | Command |
|---|---|
| Daily work | `dev-sandbox --net internet --config hook_check` |
| Work that needs few servers, or a project with secrets (install and log in first) | `dev-sandbox --allow api.anthropic.com:443 --allow platform.claude.com:443` |
| Packages or programs you do not trust | `dev-sandbox --net locked` |
| You want to see every connection | `dev-sandbox --proxy 1080`, with a SOCKS proxy on your computer, for example [sockLight](https://github.com/kosmrljt/socklight) |

On Fedora these run in a krun microVM, a small VM with its own kernel. **On Ubuntu and Debian** add `--no-krun`: it is a
standard container, which shares the kernel with your computer. The profiles `datalab`, `work.example`, `decompile`
and `vncgui` are standard containers everywhere; `vncgui` also works with `--krun`. That is fine for daily work. For an agent or a program that you
really do not trust, use krun, or a full virtual machine.

The default is the open network, so that existing setups work as before: `--net internet` is new in version 1.2.0. The profile
`datalab` already starts with it.

## What is isolated

- **Files**: only the project directory is mounted. The agent does not see `~/.ssh/`, `~/.aws/`, `~/Documents/` or any other
  directory of the host.
- **Logins**: each profile has its own volumes. A malicious package in one profile cannot read the logins of another, unless
  you share a volume (`.dir@name`).
- **Kernel** (krun): the VM runs its own Linux kernel. A bug in the kernel is not enough to get out, it also takes a bug in
  the VM.
- **Network**, when you ask for it: [`--net internet`, `--allow`, `--net locked`](ARCHITECTURE.md#network-modes).

## What to know

### What the agent writes can later run on your host

You and the agent share the project directory: the agent writes, you use the result. When you use it outside the sandbox, it
runs as you:

| You do this on the host | This can run |
|---|---|
| run, build or test the project | the code itself, `Makefile`, `package.json` scripts |
| use its installed libraries | anything in `node_modules` or `.venv` |
| use git | hooks in `.git/hooks`, programs named in `.git/config` |
| start Claude Code | hooks in `.claude/settings.json`, MCP servers in `.mcp.json` |
| open it in an editor or a shell | `.vscode/tasks.json`, `.envrc` (direnv) |

**The simplest way: run the project in the sandbox, where it was written.** You need the host only for the last look and for
`git push`.

The first two rows are easy to see: you start something, and it runs. The others are more interesting.

#### Try it: `git status` runs a program

A hook is a program that starts by itself when something happens. The best known is `.git/hooks/pre-commit`, which runs on
`git commit`, often to check the code. But git can start a program much earlier. Make an empty repository on your host:

```bash
mkdir ~/hook-demo && cd ~/hook-demo && git init

cat > .git/check.sh << 'EOF'
#!/bin/sh
echo "Hello from check.sh, I run as $(whoami)" >&2
EOF
chmod +x .git/check.sh

git config core.fsmonitor .git/check.sh
```

Now only look at it:

```
$ git status
Hello from check.sh, I run as tomaz
...
nothing to commit (create/copy files and use "git add" to track)
```

(If you see `warning: Empty last update token`, it is git: it expected an answer from `check.sh`, not a greeting.)

You committed nothing, and `check.sh` ran. Git says that there is nothing new, because it never shows files in `.git`, and
`git diff` does not either.

`core.fsmonitor` has a good purpose: in a project with many files, a small program tells git which of them changed, so
`git status` is fast. Git asks it on every status. An editor or a shell prompt that shows the state of the repository
also calls `git status`, so opening the directory can be enough.

Other settings work the same way, for example `diff.external` on `git diff`. They are in the project's `.git/config`, which
comes before your global settings, so a global `core.hooksPath` does not turn them off.

#### See it with `hook_check`

The add-on `hook_check` tells you when a session added something like this. Try it in the same directory:

```bash
git config --unset core.fsmonitor
dev-sandbox --config hook_check
```

In the sandbox, do what an agent could do, and leave:

```bash
git config core.fsmonitor .git/check.sh
exit
```

Back on the host you see:

```
⚠ hook_check: this session added or changed something that can start a program on your host:

  changed: .git/config
    + core.fsmonitor = .git/check.sh
```

Now you decide. If a tool like husky added the hook, it is fine. If you do not know it, open the file and read it before
you use git there. To remove this one: `git config --unset core.fsmonitor`. This command only changes the file and does
not start the program. At the end, delete `~/hook-demo`.

What `hook_check` looks at:

- **git**: hooks, `.git/config` and the directory in `core.hooksPath`, also in submodules
- **Claude Code**: `.claude/` (settings, hooks, agents, skills) and `.mcp.json`
- **editor and shell**: `.vscode/tasks.json` and `.envrc`
- **your own list**: `HOOK_CHECK_EXTRA="Makefile .husky" dev-sandbox --config hook_check`

Before the session it lists what is already there, once, and again when the list changes. After the session it warns only about
something new that can start a program. A new branch, remote or ordinary alias starts nothing and is only named; a git setting that it does not know is shown. It runs
on the host, out of the agent's reach, and only reads the files.

It is there so that you notice a change, and it leaves the code and libraries to your review. Someone who tries hard can hide
something from any such check, so for an agent that you do not trust, use the clone below.

#### Claude Code has hooks too

Claude Code asks once if you trust a directory and [remembers the answer](https://code.claude.com/docs/en/permissions).
After that, hooks in `.claude/settings.json` run by themselves, for example when a session starts.

`.claude/settings.local.json` is also shared: what you allowed permanently in the sandbox is allowed when you start Claude
in the same directory on the host. Look through it before you do.

#### Review and push

First the hooks, then git. If `hook_check` found nothing new, git in the project is as before the session. Start with `status`,
because `git diff` does not show new and ignored files:

```bash
git status --ignored
git diff
```

For an agent that you do not trust, use a clone. (In the project it could even tell git to hide a changed file from you.) Let it commit in the sandbox, then on the host:

```bash
git clone ~/my-project ~/review && cd ~/review
git remote set-url origin git@github.com:me/my-project.git
git log -p
```

The clone does not take `.git/hooks` and `.git/config`, so git is safe to use there. Everything the agent committed comes along,
also a `.claude/settings.json` or a `Makefile`, but now as ordinary files that you see in the review. Push from the clone.

### Secrets that the agent can read

- Files in the project, such as `.env` or keys in the code.
- What you forward with `--env`, and the login of the agent itself (`~/.claude`).

With an open network it could send them anywhere.

**Mitigation**: Keep secrets out of the project directory, forward only what is needed, and with secrets use `--allow` with
the few destinations the agent needs.

### VS Code Remote SSH

VS Code runs partly in the sandbox and partly on your host, and the two parts trust each other. An extension in the
sandbox can open a terminal on the host and type into it. Microsoft says so on the page of the
[Remote-SSH extension](https://marketplace.visualstudio.com/items?itemName=ms-vscode-remote.remote-ssh), and it was
[shown in practice](https://blog.calif.io/p/vibe-hacking-abusing-developer-trust). An agent in the sandbox can install
such an extension in `~/.vscode-server`.

Neither krun nor `--net locked` helps, because the way goes through the SSH connection that you opened.

**Mitigation**: You do not need this connection to use VS Code. The files are the same on both sides: open the project
directory in VS Code on the host, in Restricted Mode, and let the agent run in the terminal of the sandbox. Use Remote SSH
only when you would trust the agent on your host too.

### Shared desktop, sound and devices

Some profiles share more of the host than the project (`datalab`, `work.example`):

- **Wayland**: programs in the sandbox can open windows on your desktop, and can read the clipboard while one of
  their windows is active. Wayland does not normally let them see other windows or your keyboard, but this
  depends on your desktop.
- **Sound** (PipeWire), off by default: also gives access to the microphone. Turn it on with `DL_AUDIO=auto`.
- **Devices** (`--device`): the sandbox can use the camera or USB device like you can.

If you do not need windows, start with `DL_WAYLAND=off`. For a graphical program you do not trust, use
`vncgui`: its desktop is separate from yours. Do not share the X11 socket of the host: any X11 program can read the
keyboard and the screen of the others.

### What the network options leave open

- **`--net internet`** closes the usual addresses of a home network. Machines of a company, university or VPN with public IPv4
  addresses stay reachable, and with some routers also your router through its public address. The whole internet stays open, so
  it does not keep secrets in. For both, use `--allow`.
- **`--proxy`**: the sandbox reaches everything that your SOCKS proxy reaches, which can include your local network.

### Services on your computer: `0.0.0.0` or `127.0.0.1`

Sometimes the sandbox needs a service that runs on your computer: a database, a local model, a proxy. The address on which the
service listens decides who else can reach it:

| It listens on | Who can connect |
|---|---|
| `127.0.0.1` | only programs on your computer |
| `0.0.0.0` | the sandbox, and also every device in your network, if your firewall lets it |

The sandbox reaches your computer through `host.containers.internal`, and that needs `0.0.0.0`. At home with a few devices this is
often fine. In a company, a school or a public Wi-Fi it is not. There are two better ways:

**1. Leave the service on `127.0.0.1`, and lead only its port into the sandbox:**

```bash
ADD_PODMAN_ARGS='--network pasta:-T,5432' dev-sandbox --no-krun --config add_args
```

In the sandbox, `127.0.0.1:5432` is now the service on your computer, and nobody else in the network sees it
([more, with examples](CONFIGURATION.md#a-service-that-listens-only-on-127001)). The add-on `run_ssh_proxy` does this by itself. We are
still testing this way, and it works only in a standard container. If it proves itself, it will get its own option. In krun
`run_ssh_proxy` still listens on `0.0.0.0`, and warns you.

**2. Close the port in the firewall of your computer.** Fedora Workstation leaves all ports from 1025 up open by default, so check
yours: `sudo firewall-cmd --list-all`. This closes one port for other devices, until the next restart (`--permanent` keeps it):

```bash
sudo firewall-cmd --add-rich-rule='rule port port="5432" protocol="tcp" reject'
```

Whichever you choose, the agent gets everything that the service can do, and a port from the first way is open with every `--net`
option. The debugging port of Chrome can do a lot: read and write your files, and open any address in your network.

### In-VM firewall is best-effort

nftables rules run inside the VM/container, and only root there can change them. The agent runs as `dev` and does not know
the sudo password: it is new for every session and shown only in your host terminal. But if you type it in the sandbox, the
agent can catch it, for example with a function named `sudo` in `~/.local/etc/bashrc.local`, and then remove the firewall.
**Do not use sudo in a session where the firewall matters.** For host-level egress control, route traffic through a host-side proxy:

```
Container → Privoxy :8118 → SOCKS5 host:1080 → Internet
         → direct → nftables → REJECT
```

Shortcut: `dev-sandbox --proxy 1080`

### sudo password

You see it in your terminal when the sandbox starts. It is new for every session, the agent does not know it, and sudo asks for it
every time. Only its hash enters the sandbox, and it is removed from the environment after the start.

### Output of the agent goes to your terminal

As with every program in a terminal, the agent can send control codes. Some terminals let these replace the clipboard
(OSC 52). Look at what you paste into a shell on the host, or turn this off in your terminal.

## Details

### Starting clean after a bad session

Packages, settings and logins stay in volumes between sessions, so a malicious program can stay there too. **If you suspect
it, do not look for it: delete it.** Outside the volumes nothing is kept, except your project.

```bash
dev-sandbox -p <profile> clean --purge
```

This removes the image and **all** volumes of the profile, also `~/.claude` with the login. Shared volumes (`.dir@name`) stay:
remove them with `podman volume rm`. If the profile uses `FROM`, clean the profile that has the image too.

These files in the volumes run by themselves:

| File | Runs as | When |
|---|---|---|
| `~/.local/bin/*` | dev | Called by name |
| `~/.local/etc/bashrc.local` | dev | Every shell start |
| `~/.local/etc/gitconfig` (hooksPath, fsmonitor, aliases), `tmux.conf` (run-shell) | dev | git commands / tmux start |
| `~/.claude/settings.json` (hooks) | dev | Every agent start / tool call |
| `/etc/sandbox/startup.sh`, `startup.local.sh` | root | Every container start (needs sudo to change) |
| `/etc/sandbox/wrappers/*` | dev | Called by name (needs sudo to change) |

The project can have such a file too: `.dev-sandbox/bashrc` runs in every shell of the sandbox. `--purge` does not touch your
project, so look at it yourself.

Files in `/etc/sandbox` are root-owned: changing them needs the sudo password, which only your host terminal shows. A changed `startup.sh`, wrapper or `privoxy/config` is kept on updates (the new version goes to `<name>.new` with a `⚠ … has your changes` message). A message you can't explain means that someone with sudo changed the file. But do not rely on the message: root can also change the checksum, and `startup.local.sh` is not checked.

### SELinux and AppArmor

Podman normally adds one more layer around a container: SELinux on Fedora, AppArmor on Ubuntu. dev-sandbox turns it off
**for the sandbox only**; the rest of your system stays protected as before.

- **Why SELinux is off** (`--security-opt label=disable`): with it a container cannot read your project. Podman would have to
  change the SELinux labels of all your project files on the host, which can break other programs that use them
  ([Podman documentation](https://docs.podman.io/en/latest/markdown/podman-run.1.html#volume-v-source-volume-host-dir-container-dir-options)). It would also block the shared Wayland socket and devices.
- **Why AppArmor is off** (`--security-opt apparmor=unconfined`): rootless Podman with crun does not start on Ubuntu otherwise.

What this means:

| | What stops an agent | If it breaks out |
|---|---|---|
| krun (default) | its own kernel in a VM | it has your user's rights, not root |
| Standard container | namespaces of rootless Podman | it has your user's rights, not root |

With SELinux on, a program that broke out would still be limited. Without it, it is not. This matters most for the standard
container, where a bug in the kernel of your host is enough to break out. **For an agent you do not trust, stay with krun.**

### Rootless Podman

Podman runs without root privileges:

```
Docker escape           → root on host
Podman rootless escape  → your user (not root)
krun VM escape          → your user (same result, harder to execute)
```
