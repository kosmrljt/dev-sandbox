# Architecture

How dev-sandbox works, from the general idea to the details. You do not need it to use dev-sandbox. What to write in a config is in
[Configuration](CONFIGURATION.md).

- [Overview](#overview)
- [Images and volumes](#images-and-volumes)
- [Choosing a runtime](#choosing-a-runtime)
- [Network modes](#network-modes)
- [What happens at start](#what-happens-at-start)
- [Generated files in the rootconf volume](#generated-files-in-the-rootconf-volume)
- [krun networking](#krun-networking)
- [krun limitations](#krun-limitations)
- [Podman parameters](#podman-parameters)

---

## Overview

```mermaid
graph TB
    Script[dev-sandbox] -->|build| Image[Image: system and tools]
    Script -->|start| Sandbox
    Image --> Sandbox[Sandbox: the agent runs here]
    Project[Your project directory] <-->|same files| Sandbox
    Volumes[Volumes: logins, settings, history] <-->|kept| Sandbox
```

A sandbox is put together from three parts:

- **Image**: the operating system with the tools. It is built once and can be built again at any time.
- **Volumes**: storage managed by Podman, for everything that must be kept, such as logins,
  settings and history.
- **Your project directory**: the same files as on the host, not a copy.

When you leave, the sandbox is deleted. The volumes and the project stay, so the next start continues
where you were.

A **profile** is a named combination: which tools are in the image, which volumes belong to it, and
how it starts. Every profile has its own volumes, so its logins are separate from the others.

---

## Images and volumes

`dev-sandbox build` makes two images, one on top of the other:

| Image | Contains |
|---|---|
| **Base** `dev-sandbox-base` | Fedora, common packages and tools, the user `dev`. Shared by all profiles and stored once. |
| **Profile** `<profile>-sandbox-image` | The packages, tools and agents of one profile |

You work as `dev`, who has the same user ID as you on the host. Files that the agent makes in the
project are therefore yours.

Every profile has two volumes, and more for its agents:

| Volume | In the sandbox | Contains |
|---|---|---|
| `<profile>-sandbox-local` | `~/.local` | Programs you install, shell settings, history |
| `<profile>-sandbox-rootconf` | `/etc/sandbox` | What root needs at start: scripts, SSH host keys |
| `<profile>-sandbox-claude`, … | `~/.claude`, … | Login and settings of an agent, caches |

**A volume wins over the image.** The build installs the agent into `~/.local` of the image. The first
start copies it into the new, empty volume, and from then on the copy in the volume is used. A new image
therefore does not bring a newer agent. The agent updates itself, or you run
`install_agent` in the sandbox.

**Several profiles can use one image.** Each has its own volumes, for example a second login. The image
is not built or stored again. See [Same image, other volumes](CONFIGURATION.md#same-image-other-volumes-from).

---

## Choosing a runtime

A session runs in one of two ways:

- **krun microVM** (default): a small virtual machine with its own Linux kernel. An agent would have to
  break out of the VM. Needs `crun-krun`.
- **Standard container** (`--no-krun`): shares the kernel with the host. Starts faster and can use
  devices of the host. Works wherever Podman works.

| You need | krun | Standard container |
|---|---|---|
| The strongest isolation | ✓ own kernel | shared kernel |
| Firewall (`--net locked`, `--allow`) | ✓ | ✓ |
| SSH into the sandbox | ✓, but [not with the firewall](#krun-networking) | ✓ |
| A second shell with `dev-sandbox exec` | only with SSH on | ✓ |
| Camera, USB, GPU, [windows on your desktop](CONFIGURATION.md#windows-and-desktop) | — | ✓ |
| Open a port of the sandbox on your host | only with [`--tsi`](#krun-networking), without the firewall | ✓ |
| VS Code Remote SSH | — use `--no-krun` | ✓ |
| Memory (`--ram`) | size of the VM | a limit |

A profile sets its own runtime: `vncgui` and `datalab` use a standard container, because they need
devices, or a desktop. The options `--krun` and `--no-krun` change it for one session.

---

## Network modes

| Option | The sandbox can reach |
|---|---|
| `--net open` (default) | everything |
| `--net locked` | nothing, only itself |
| `--allow [host:]port` | only what you list; can be repeated |
| `--proxy PORT` | only through a SOCKS proxy on your host |

```
--allow example.com:443                 host and port
--allow host.containers.internal:1080   a service on your host
--allow 8000                            port 8000 on any address, also on your host
--allow :8000                           the same
```

**Blocked means refused at once**, not a long wait: `Connection refused`, or `Could not resolve host`
for a name you did not allow.

**`--proxy`** starts [Privoxy](https://www.privoxy.org/) in the sandbox, a small HTTP proxy that passes
everything to the SOCKS proxy on your host, name lookups too. Programs find it through the usual
variables (`HTTPS_PROXY`). A program that ignores them gets no connection. `--proxy` is a
shortcut for three options: `--allow`, `--run-privoxy` and `--privoxy-socks`.

Details of the firewall (nftables, inside the sandbox):

- **Names** are resolved once at start, to all their IPv4 addresses, and written to `/etc/hosts`. If a
  service changes its addresses during a long session, restart the sandbox.
- **IPv6** is blocked, except for a port allowed without a host (`--allow 8000`).
- **DNS** is blocked too, except for the allowed names. `--allow-dns` opens it.
- **Privoxy is not limited by `--allow`.** If you use both, the sandbox also reaches everything that
  your SOCKS proxy reaches. A warning is printed.
- **The firewall is active before** your startup scripts and SSH start. A script that downloads something needs its
  destination allowed.

What the firewall cannot stop: [security model](SECURITY.md#in-vm-firewall-is-best-effort).

---

## What happens at start

The script `entrypoint.sh` in the image first prepares the sandbox as root, then hands it to `dev`:

1. Set the sudo password. It is new for every session and shown in your host terminal; the sandbox gets
   only its hash.
2. Give new volumes to `dev` (`▶ Fixing ownership …`, only the first time).
3. Write the [generated files](#generated-files-in-the-rootconf-volume) to `/etc/sandbox`.
4. Set up the firewall, if there is one. If this fails, the sandbox stops.
5. Run `/etc/sandbox/startup.sh`, then your `startup.local.sh`. Link the
   [wrappers](#generated-files-in-the-rootconf-volume) into `/usr/local/bin`.
6. Write the shell settings `~/.local/etc/bashrc.local` and `tmux.conf`, only if they do not exist.
7. Start the SSH server, if it is on.
8. Start Privoxy, if it is on.
9. Write `/run/sandbox-env.sh`, so that every shell (first terminal, `exec`, SSH, `sudo -i`) gets the
   same environment.
10. Switch to `dev` and open the shell.

---

## Generated files in the rootconf volume

Three kinds of files in `/etc/sandbox` come from the image, but you can change them:

- `startup.sh`: runs as root at every start
- `wrappers/*`: small scripts that run instead of a program of the same name, and usually start it at the end
- `privoxy/config`

They are updated like the config files of an RPM package:

| The file is … | At the next start |
|---|---|
| missing | created |
| not changed by you | updated (`▶ Updated …`) |
| changed by you | **kept**; the new version is next to it as `<name>.new` (`⚠ … has your changes`) |

**Your own additions belong in separate files**, which are never generated, so there is nothing to
merge later: `/etc/sandbox/startup.local.sh` (runs after `startup.sh`) and
`/etc/sandbox/privoxy/config.local` (added to the config).

To take over a `.new`, in the sandbox (with the sudo password from your host terminal):

```bash
cd /etc/sandbox                      # wrappers: /etc/sandbox/wrappers
diff startup.sh startup.sh.new
sudo mv startup.sh.new startup.sh    # used from the next start
```

To keep your version, leave the `.new` where it is: the message then does not come back.

- **A wrapper you no longer want** (for example, you stopped loading `_git-guard`) stays in the volume:
  `sudo rm /etc/sandbox/wrappers/<name> /etc/sandbox/wrappers/.<name>.sha256`
- **How a change is noticed:** the checksum of the last generated version is in `.<name>.sha256`.
- **From version 1.1.3 or older:** there were no checksums, so every file is updated once and the old one
  saved as `<name>.bak`. If you had changed it, copy your changes to the `.local` file.

---

## krun networking

A standard container has one kind of network, and everything works with it. For a krun VM there are two, **and
neither can do everything**:

| | passt | TSI |
|---|---|---|
| Firewall (`--allow`, `--net locked`, `--proxy`) | ✓ | — connections bypass it |
| Many connections at once, such as a browser | ✓ | — they stall |
| A server in the sandbox: SSH, open ports (`-p`) | — | ✓ |

**You do not have to choose: the script does.** It takes passt, unless you need SSH:

| You start | Network | |
|---|---|---|
| `dev-sandbox` | passt | |
| with `--allow`, `--net locked` or `--proxy` | passt | |
| with `--ssh-port 2222` | TSI | no firewall, few connections |
| with SSH and a firewall | passt | SSH is turned off, with a warning |
| with `--tsi` | TSI | you force it |

The first lines at start show which one is used: `Starting krun microVM (passt)` or `(TSI)`.

**When to use `--tsi`:**

- You want to open a port of the sandbox with `-p`. The script does not notice this by itself, for example:
  `ADD_PODMAN_ARGS='-p 127.0.0.1:8080:8080' dev-sandbox --tsi --config add_args`
- passt does not work, for example after an update ([below](#krun-limitations)).

Together with `--allow` or `--net locked` it is refused, because the firewall would do nothing. A standard container
ignores `--tsi`.

**You need more than one of these at the same time?** Use `--no-krun`: a firewall, SSH, ports and many connections
all work in a standard container, but it shares the kernel with your host.

How they work:

- **passt** gives the VM its own network interface. The connections go through the kernel of the VM, where the
  firewall is.
- **TSI** (Transparent Socket Impersonation): the VM has no interface, the host opens every connection for it. So the
  firewall in the VM never sees them. Many at once can block everything, for example a browser that opens a page with
  many files.

---

## krun limitations

- **No second shell without SSH.** `podman exec` cannot enter a VM. Start with `--ssh-port 2222`, and
  `dev-sandbox exec` connects through SSH. Or use tmux in the first terminal.
- **`start passt` error on Fedora** (seen 2026-10-25): after an update the versions of crun-krun and
  passt may not match. Use `--tsi` or `sudo dnf downgrade passt` until the next update. To test it:
  `podman run --rm --annotation run.oci.handler=krun --annotation krun.use_passt=1 fedora:44 echo ok`
- **Firewall needs crun 1.27.1 or newer.** An older one ignores passt; this is checked at start.

---

## Podman parameters

The main ones that the script passes to `podman run`:

| Parameter | Purpose |
|---|---|
| `--annotation run.oci.handler=krun` | krun microVM |
| `--annotation krun.use_passt=1` | passt instead of TSI |
| `--userns keep-id` | `dev` has your user ID |
| `--security-opt label=disable` | No SELinux labels, so the project needs no relabeling ([more](SECURITY.md#disabled-host-security-modules)) |
| `--security-opt apparmor=unconfined` | No AppArmor profile, needed on Ubuntu |
| `--cap-add NET_ADMIN` | Lets root in the sandbox set up the firewall; only when there is one |
| `-v name:/path` | Volume |
| `-v /host:/container` | Project directory |
| `-p 127.0.0.1:host:container` | A port, such as SSH, reachable only from your computer |

`dev-sandbox info` shows the settings of a profile.
