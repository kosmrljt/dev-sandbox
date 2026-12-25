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
| `t_syntax.sh` | `bash -n` and `shellcheck` of the script |
| `t_entrypoint.sh` | the generated `entrypoint.sh` of each profile is valid bash and has no host values leaked into it (escaping in the generator) |
| `t_config.sh` | `--config`: a bare name only from `~/.dev-sandbox`, never from the project; not taken from the arguments of a command |
| `t_args.sh` | unknown arguments, invalid profile values and bad `--allow` are refused |
| `t_clean.sh` | `clean` / `--purge`: the right profile, staged `ctx/`, failures reported |
| `t_start.sh` | refused start directories, symlinked name, crun version check, `research` network |
| `t_cli.sh` | options → `podman run` arguments: exit status of `-- cmd`, secrets by name only, `--allow-dns`, warnings |

Not covered here (manual, see [docs/TESTING.md](../docs/TESTING.md)): building
images, krun, SSH, VNC, Privoxy with a real SOCKS proxy.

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
