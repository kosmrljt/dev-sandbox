# Architecture

## System overview

```mermaid
graph TB
    Script[dev-sandbox.sh] -->|build| Base[Base Image — fedora:44]
    Base --> Profiles[Profile Images]
    Script -->|run| Container
    subgraph Container [krun microVM or standard container]
        Entry[entrypoint.sh] --> Services[sshd / Privoxy / nftables]
        Entry --> Shell[dev user → bash]
    end
    Project[Project dir] -->|bind mount| Container
    Volumes[Named volumes] -.->|persist| Container
```

Base image is built once and shared. Profile images add agent-specific packages on top. Layers are deduplicated.

## Network modes

| Mode | Effect |
|---|---|
| `--net open` (default) | Full internet access |
| `--net locked` | No outbound traffic, loopback only |
| `--allow [host:]port` | Only specified destinations, everything else blocked |
| `--proxy PORT` | All traffic through SOCKS proxy on host |

With `--allow`, nftables rejects all outbound except loopback and allowed destinations (a blocked connection fails at once — "Connection refused" — instead of hanging; names other than the allowed ones fail with "Could not resolve host" unless `--allow-dns` is used). When Privoxy is enabled with `forward-socks5t`, DNS queries also go through the SOCKS proxy. Use `--allow-dns` to optionally allow direct DNS.

- Host names are resolved once at start, to all their IPv4 addresses, and written to `/etc/hosts` in the sandbox: an allowed name always leads to an address the firewall allows. If a CDN changes its IPs during a long session, restart the sandbox. There are no IPv6 rules: IPv6 is blocked.
- **Privoxy is not limited by `--allow`.** Through `127.0.0.1:8118` the sandbox reaches whatever the SOCKS proxy reaches. With `--proxy` that is the point; next to your own `--allow` list it is a second way out (a warning is printed).

- The firewall is set up before the startup hooks and SSH. A hook (`ROOT_STARTUP`, `startup.local.sh`) that downloads something only works if the destination is allowed.

### Allow formats

```
--allow host.containers.internal:1080   Host + port
--allow :8000                           Port only (any destination, also services on the host)
--allow 8000                            Port only (short form)
--proxy 1080                            Shortcut: --allow + --run-privoxy + --privoxy-socks
```

## krun networking

Two networking modes are available with krun:

**TSI (Transparent Socket Impersonation)** — default when SSH is on. VMM intercepts socket system calls and proxies through the host. Fast, but nftables rules inside the VM have no effect. Stalls under many concurrent connections (~3 conn/s).

**Passt** — enabled automatically when SSH is off or firewall is active. Creates a virtual network interface (eth0) inside the VM. Traffic flows through the kernel's netfilter, so nftables works. Podman `-p` port mapping does not work with passt.

The script selects automatically:

| Condition | Networking |
|---|---|
| SSH off | passt |
| SSH on + open net | TSI |
| SSH on + firewall | passt (SSH disabled for this session) |
| `--tsi` flag | TSI (forced) |

## krun microVM vs standard container

| | krun microVM | Standard container |
|---|---|---|
| Isolation | Own kernel (VM boundary) | Shared kernel (namespaces) |
| nftables firewall | Works with passt | Works natively |
| SSH terminal | TSI | Works |
| VS Code Remote SSH | Not supported | Works |
| `podman exec` | Not supported | Works |
| Overhead | ~200ms startup, fixed RAM | Minimal |

## Entrypoint sequence

1. Set sudo password from host-provided hash (unset hash after)
2. Fix ownership of the top-level `~/.*` volume dirs (symlinks skipped)
3. Write generated files in rootconf volume: startup.sh, wrappers — created if missing, updated if you have not changed them, otherwise kept (new version as `<name>.new`); see [generated files](CONFIGURATION.md#generated-files-in-the-rootconf-volume)
4. Run root startup hooks (`/etc/sandbox/startup.sh`, then `startup.local.sh` if present)
5. Install command wrappers to `/usr/local/bin/` (`*.bak` / `*.new` skipped)
6. Generate dev dotfiles in `~/.local/etc/` as dev (only if missing): bashrc.local, tmux.conf
7. SSH (if configured): host keys, public key, `AllowTcpForwarding yes`, start sshd
8. Privoxy (if configured): base config (as in 3), running config assembled in `/run/sandbox-privoxy.conf`, start
9. Configure nftables firewall with conntrack (if configured)
10. Write `/run/sandbox-env.sh` (env for all sessions: direct, `exec`, SSH, `sudo -i` / `sudo -s`) and `/etc/profile.d/zz-sandbox.sh` (loads it, sets prompt and `GIT_CONFIG_GLOBAL`)
11. Switch to dev user → bash

## Key Podman parameters

| Parameter | Purpose |
|---|---|
| `--annotation run.oci.handler=krun` | Use krun microVM |
| `--annotation krun.use_passt=1` | Passt networking |
| `--userns keep-id` | Map host UID to container UID |
| `--security-opt label=disable` | Disable SELinux labeling |
| `--cap-add NET_ADMIN` | Allow nftables (only when firewall needed) |
| `-v name:/path` | Named volume (persists) |
| `-v /host:/container` | Bind mount (project directory) |
| `-p 127.0.0.1:host:container` | Port mapping (SSH, localhost only) |

---

## Choosing a runtime

| Need | Runtime |
|---|---|
| VM isolation + firewall | krun, SSH off (auto-passt) |
| VM isolation + SSH terminal | krun (auto-TSI) or `--tsi` |
| VS Code Remote SSH | `--no-krun` |
| Firewall + SSH | `--no-krun` |

krun runs its own Linux kernel inside a microVM — a different isolation boundary than container namespaces. Standard container shares the host kernel but has full support for SSH tunneling and firewall.

## krun limitations

- **krun networking on Fedora (2026-10-25)**: after an update, passt can fail (`start passt` error) because of a crun-krun ↔ passt version mismatch. Workaround: `sudo dnf downgrade passt`, or run with `--tsi`. To test whether an update fixed it: `podman run --rm --annotation run.oci.handler=krun --annotation krun.use_passt=1 fedora:44 echo ok`
- **krun + SSH port mapping**: Does not work with passt networking. The script uses passt when firewall is active or SSH is off, TSI otherwise; with a firewall, SSH is turned off for that session.
- **TSI connection bottleneck**: TSI stalls under many concurrent connections (e.g. loading a portal with many resources). This is why passt is preferred. Use `--tsi` only for testing.
- **No `podman exec` with krun**: `dev-sandbox exec` connects through the session's SSH port instead (start with `--ssh-port`); otherwise use tmux for additional terminals.
