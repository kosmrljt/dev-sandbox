# Automated tests

```bash
bash tests/run.sh              # all tests (a few seconds)
bash tests/run.sh t_cli.sh     # one file
```

These are **level 1** tests: no root, no real podman, no container is started and
nothing on your machine changes. `dev-sandbox.sh` runs against a fake podman
(`fake/podman`) in a throwaway `HOME`; the fake records every call, so a test can
check what would have been passed to `podman run`. Run them as a normal user.

| File | Checks |
|---|---|
| `t_syntax.sh` | `bash -n` and `shellcheck` of every script in the repository, and `bash -n` of the entrypoint generated from every config |
| `t_entrypoint.sh` | the generated `entrypoint.sh` of each profile is valid bash and has no host values leaked into it (escaping in the generator) |
| `t_config.sh` | `--config`: a bare name only from `~/.dev-sandbox`, never from the project; not taken from the arguments of a command |
| `t_args.sh` | unknown arguments, invalid profile values and bad `--allow` are refused |
| `t_build.sh` | `build`: both steps shown, names of the tools, failure stops the build, `CTX`, image version |
| `t_from.sh` | `FROM` (image of another profile) and `.dir@name` (shared volumes): run, build, purge, mistakes refused |
| `t_clean.sh` | `clean` / `--purge`: the right profile, staged `ctx/`, failures reported |
| `t_session.sh` | active session and `--force`, `exec` with krun, failed start, options without effect |
| `t_start.sh` | refused start directories, symlinked name, crun version check, `research` network |
| `t_hook_check.sh` | `hook_check`: hooks and settings, existing and changed, are shown; nothing of the project is run |
| `t_cli.sh` | options → `podman run` arguments: exit status of `-- cmd`, secrets by name only, `--allow-dns`, warnings |

Not covered at any level (manual, see [docs/TESTING.md](../docs/TESTING.md)): the
real profiles and their agents, VNC, Privoxy with a real SOCKS proxy.

## Level 2: real podman (local)

```bash
bash tests/podman/run.sh                          # all, standard container
bash tests/podman/run.sh --krun                   # the same tests in a krun microVM
bash tests/podman/run.sh p_firewall.sh            # one file
bash tests/podman/run.sh -v --rebuild p_start.sh  # show everything, from the Dockerfile on
bash tests/podman/run.sh --help                   # all options
```

What `run.sh` does:

```
dev-sandbox.sh build  (with test-profile.sh)
    build/base/Dockerfile        → image dstest-base            packages, user dev, sudo, SSH
    build/dstest/Dockerfile      → image dstest-sandbox-image   base + entrypoint.sh
p_*.sh, one after the other
    step → start a sandbox → run a small script in it → check its output
cleanup
    containers, volumes and generated files are removed, the images stay
```

The Dockerfiles are generated into a temporary directory; in normal use the same
files are in `~/.dev-sandbox/base/` and `~/.dev-sandbox/<profile>/`. `--verbose` prints
them, `--keep` leaves the directory in place.

| File | Checks |
|---|---|
| `p_start.sh` | user, project, host files hidden, exit status, what survives a restart; krun: own kernel |
| `p_firewall.sh` | `--allow` and `--net locked` against two real servers on the host; allowed names, order of firewall and startup hooks |
| `p_session.sh` | SSH, sudo password, `ls`, `exec`, second start refused |
| `p_clean.sh` | `clean` / `--purge` with real images and volumes |

Needed: podman, `script` (util-linux; on newer Fedora the package `util-linux-script`),
python3 and an SSH client. Everything is named `dstest*`: your images, volumes and
`~/.dev-sandbox` profiles are not touched. After changing the base image part of
`dev-sandbox.sh` use `--rebuild`. `run.sh` in this directory (level 1) does not start
these tests.

## Writing a test

```bash
#!/bin/bash
source "$(dirname "$0")/lib.sh"
setup                                   # temp HOME + project dir + fake podman

out=$(ds --net locked -- true)          # run dev-sandbox.sh, capture its output
contains "locked mode is passed on" "$(podman_run_args)" "SANDBOX_FIREWALL=locked"

teardown
summary                                 # prints totals, fails if anything failed
```

Helpers (`lib.sh`): `check`, `contains`, `not_contains` (assertions), `ds` (run
the script), `started`, `refused` (run it and expect a start / an error without
any change), `podman_run_args` (last `podman run` call), `script_lib` (the
script's functions without its main part, e.g. for `generate_entrypoint`).
Name new files `t_*.sh`; `run.sh` picks them up.
