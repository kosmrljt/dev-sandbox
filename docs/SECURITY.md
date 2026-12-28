# Security Model

dev-sandbox provides host isolation through Podman containers (optionally with krun microVMs) and best-effort network policy through in-VM nftables. For host-level egress control, use a host-side proxy ([sockLight](https://github.com/kosmrljt/socklight)) outside the VM.

## What is isolated

- **Filesystem**: Only the project directory is mounted. Agent cannot see `~/.ssh/`, `~/.aws/`, `~/Documents/`, or any other host directory.
- **Credentials**: Each profile has separate volumes. A compromised package in one profile cannot read credentials from another, unless you share a volume (`.dir@name`).
- **Kernel** (krun): The VM runs its own Linux kernel. Container escape requires a VM escape, not just a namespace escape.
- **Network** (when configured): nftables blocks outbound traffic except allowed destinations.

## Disabled host security modules

The script disables two host-level security mechanisms for compatibility:

- **SELinux** (`--security-opt label=disable`) — disabled to allow bind mounts without relabeling. On Fedora/RHEL systems, this removes SELinux type enforcement on the container.
- **AppArmor** (`--security-opt apparmor=unconfined`) — disabled for Ubuntu compatibility (rootless podman + crun requires it). On Ubuntu systems, this removes AppArmor confinement from the container process.

Both are applied unconditionally to all profiles. The primary isolation boundaries remain: filesystem (bind mount scoping), user namespace (rootless podman), and optionally the VM boundary (krun). These settings trade MAC-level confinement for broad compatibility.

## What is NOT isolated

### Project directory is writable

An agent can write files that execute on the host:

- `.git/hooks/pre-commit` → runs on `git commit`
- `.envrc` → runs with direnv
- `Makefile` targets → runs on `make`
- `package.json` scripts → runs on `npm run`
- `.vscode/tasks.json` → runs in VS Code

**Mitigation**: Review project directory changes after sessions (`git diff`).

**Disable git hooks on the host** to prevent execution of agent-planted hooks:

```bash
# Per-repo — disable hooks in this project
git config core.hooksPath /dev/null

# Global — disable hooks everywhere
git config --global core.hooksPath /dev/null

# Per-command — skip hooks for one operation
git -c core.hooksPath=/dev/null commit -m "message"

# Re-enable
git config --unset core.hooksPath
```

### Persistent volumes contain executable paths

| File | Runs as | When |
|---|---|---|
| `~/.local/bin/*` | dev | Called by name |
| `~/.local/etc/bashrc.local` | dev | Every shell start |
| `~/.local/etc/gitconfig` (hooksPath, fsmonitor, aliases), `tmux.conf` (run-shell) | dev | git commands / tmux start |
| `~/.claude/settings.json` (hooks) | dev | Every agent start / tool call |
| `/etc/sandbox/startup.sh`, `startup.local.sh` | root | Every container start (needs sudo to change) |
| `/etc/sandbox/wrappers/*` | dev | Called by name (needs sudo to change) |

Files in `/etc/sandbox` are root-owned: changing them needs the sudo password, which only your host terminal shows. A changed `startup.sh`, wrapper or `privoxy/config` is kept on updates (the new version goes to `<name>.new` with a `⚠ … has your changes` message). A message you can't explain means someone with sudo changed the file. No message does not prove the files are clean: root can also update the checksum, and `startup.local.sh` is not checked at all.

A compromised session can plant persistent code.

**Mitigation**: For a clean start: `dev-sandbox -p <profile> clean --purge`, then run again. This removes the image and **all** volumes of the profile — including `~/.claude` (agent login and settings), because hooks there run code too. Shared volumes (`.dir@name`) are kept: remove them with `podman volume rm`. If the profile uses `FROM`, clean the profile that has the image too.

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

### VS Code Remote SSH

VS Code runs partly in the sandbox and partly on your host, and the two parts trust each other. An extension in the
sandbox can open a terminal on the host and type into it. Microsoft says so on the page of the
[Remote-SSH extension](https://marketplace.visualstudio.com/items?itemName=ms-vscode-remote.remote-ssh), and it was
[shown in practice](https://blog.calif.io/p/vibe-hacking-abusing-developer-trust). An agent in the sandbox can install
such an extension in `~/.vscode-server`.

Neither krun nor `--net locked` helps, because the way goes through the SSH connection that you opened.

**Mitigation**: Connect VS Code only to a sandbox you trust. For an agent you do not trust, open the project directory in
VS Code on the host in Restricted Mode, and use the sandbox through its terminal or plain `ssh`.

### sudo password

- Generated on the host, only hash enters the container
- Hash unset after `usermod` — not in dev environment
- `timestamp_timeout=0` — no credential caching
- `~/.local/bin` at end of PATH — agent cannot shadow system binaries

### In-VM firewall is best-effort

nftables rules run inside the VM/container. With sudo access, they could theoretically be modified. For host-level egress control, route traffic through a host-side proxy:

```
Container → Privoxy :8118 → SOCKS5 host:1080 → Internet
         → direct → nftables → REJECT
```

Shortcut: `dev-sandbox --proxy 1080`

## Rootless Podman

Podman runs without root privileges:

```
Docker escape           → root on host
Podman rootless escape  → your user (not root)
krun VM escape          → your user (same result, harder to execute)
```

## Recommendations

| Scenario | Setup |
|---|---|
| Daily work with trusted agent | Default profile; `--net internet` keeps it out of your local network |
| Testing unknown agent | krun, SSH off, `--proxy 1080` |
| Running untrusted packages | `--net locked` |
| Maximum control | `--proxy 1080`, review project after session |
