# Bash Tricks — Lessons from Building dev-sandbox

Practical bash patterns discovered while building a single-file script (~2600 lines).
Each trick includes the problem it solves, the solution, and the gotcha that makes it non-obvious.

---

# Part 1: Bash Fundamentals

Things that trip up developers coming from Python, JavaScript, or other languages.

---

## Everything is a Command

In Python, `if`, `for`, `while` are language keywords with special syntax. In bash, **everything is a command** that returns an exit code.

```bash
# "if" doesn't evaluate an expression — it runs a command
# and checks its exit code

if grep -q "error" logfile; then
    echo "Found errors"
fi

# grep returns 0 (found) or 1 (not found)
# "if" branches based on that exit code
```

Even `[[ ]]` and `[ ]` are commands:

```bash
# [[ is a bash built-in command that returns 0 or 1
[[ "hello" == "hello" ]]
echo $?    # 0 (true)

[[ "hello" == "world" ]]
echo $?    # 1 (false)

# [ is actually /usr/bin/test (or a built-in)
[ -f /etc/passwd ]
echo $?    # 0 (file exists)
```

---

## Exit Codes: 0 is True, Everything Else is False

Opposite from most languages where 0 is false and 1 is true.

```bash
# In Python:  0 = False, 1 = True
# In bash:    0 = success/true, 1+ = failure/false

true       # built-in command, exit code 0
false      # built-in command, exit code 1

if true; then echo "yes"; fi     # yes
if false; then echo "yes"; fi    # (nothing)
```

**Why?** Because there's one way to succeed but many ways to fail. Exit code 0 = "everything went fine". Exit codes 1-255 = different types of failures:

```bash
grep -q "pattern" file
# 0 = found
# 1 = not found
# 2 = file doesn't exist

curl https://example.com
# 0 = success
# 6 = couldn't resolve host
# 7 = couldn't connect
# 28 = timeout
```

**`$?`** holds the exit code of the last command:

```bash
ls /nonexistent 2>/dev/null
echo $?    # 2 (no such file)

ls /tmp
echo $?    # 0 (success)
```

---

## Running Commands

No function calls, no method chaining — just commands with arguments separated by spaces:

```bash
# Every line is: command arg1 arg2 arg3 ...
cp source.txt dest.txt
grep -r "pattern" /path
podman run --rm -it image /bin/bash

# Strings don't need quotes unless they contain spaces or special chars
echo hello                    # works
echo hello world              # works (two args to echo, same result)
echo "hello world"            # one arg with space

# Variables
name="tomaz"
echo "Hello $name"            # Hello tomaz
echo 'Hello $name'            # Hello $name  (single quotes = literal)
```

**Command chaining:**

```bash
# ; — run next regardless
mkdir dir; cd dir

# && — run next only if previous succeeded (exit code 0)
mkdir dir && cd dir

# || — run next only if previous failed (exit code non-zero)
mkdir dir || echo "Failed to create dir"

# | — pipe stdout to next command's stdin
cat file.txt | grep "error" | wc -l
```

---

## Quoting: The Source of Most Bugs

Three types of quoting, each behaves differently:

```bash
name="world"

# Double quotes — variables expanded, spaces preserved
echo "Hello $name"           # Hello world
echo "path with spaces"      # one argument

# Single quotes — nothing expanded, everything literal
echo 'Hello $name'           # Hello $name
echo '$HOME is ~/dir'        # $HOME is ~/dir

# No quotes — variables expanded, word splitting on spaces
file="my document.txt"
cat $file                    # BAD: runs cat with TWO args: "my" and "document.txt"
cat "$file"                  # GOOD: runs cat with ONE arg: "my document.txt"
```

**Rule of thumb: always double-quote variables.** The only exception is when you intentionally want word splitting (rare).

```bash
# BAD
if [ -f $file ]; then        # breaks if $file has spaces or is empty
for f in $files; do           # intentional splitting, but fragile

# GOOD
if [ -f "$file" ]; then      # always works
for f in "${files[@]}"; do    # iterate array properly
```

---

## `[ ]` vs `[[ ]]`

`[ ]` is POSIX (works everywhere). `[[ ]]` is bash-specific but safer:

```bash
# [ ] — old style, more pitfalls
[ -f "$file" ]                # file exists?
[ "$a" = "$b" ]               # string comparison (single =)
[ "$x" -eq 5 ]                # numeric comparison

# [[ ]] — bash style, recommended
[[ -f "$file" ]]              # file exists?
[[ "$a" == "$b" ]]            # string comparison (double ==)
[[ "$x" -eq 5 ]]              # numeric comparison
[[ "$name" == *.txt ]]         # glob matching (can't do in [ ])
[[ "$name" =~ ^[0-9]+$ ]]     # regex matching (can't do in [ ])
```

**Key difference:** `[[ ]]` doesn't word-split variables, so it's safer without quotes (but quote anyway for habit):

```bash
file=""
[ -f $file ]                  # Bug! If empty, becomes [ -f ] which returns TRUE (not an error)
[[ -f $file ]]                # Fine — empty string handled correctly
```

---

## Variables and Types

Bash has no types. Everything is a string. Numbers are strings that happen to contain digits:

```bash
x=42                          # string "42"
y="hello"                     # string "hello"

# Arithmetic uses $(( )) or (( ))
result=$((x + 10))            # 52
((x++))                       # x is now 43

# String operations
echo "${#y}"                  # 5 (length)
echo "${y^^}"                 # HELLO (uppercase)
echo "${y,,}"                 # hello (lowercase)

# No boolean type — use strings
enabled=true
if [[ "$enabled" == "true" ]]; then
    echo "on"
fi
```

**Arrays:**

```bash
# Indexed array
fruits=(apple banana cherry)
echo "${fruits[0]}"           # apple
echo "${fruits[@]}"           # apple banana cherry
echo "${#fruits[@]}"          # 3 (length)
fruits+=(grape)               # append

# Iterate
for f in "${fruits[@]}"; do
    echo "$f"
done
```

**Associative arrays** (bash 4+):

```bash
declare -A config
config[port]=8080
config[host]="localhost"
echo "${config[port]}"        # 8080
```

---

## Loops

```bash
# For — iterate over list
for file in *.txt; do
    echo "Processing $file"
done

# For — iterate over array
for item in "${array[@]}"; do
    echo "$item"
done

# For — C-style
for ((i=0; i<10; i++)); do
    echo "$i"
done

# While — read lines from file
while IFS= read -r line; do
    echo "Line: $line"
done < file.txt

# While — read from command output
podman ps --format "{{.Names}}" | while read -r name; do
    echo "Container: $name"
done

# While — infinite loop with condition
while [[ "${1:-}" == -* ]]; do
    case "$1" in
        --verbose) VERBOSE=true; shift ;;
        *) break ;;
    esac
done
```

**Gotcha with pipes:** A pipe creates a subshell. Variables set inside `while` in a pipe are lost:

```bash
# BAD — count is always 0 after the loop
count=0
echo -e "a\nb\nc" | while read -r line; do
    ((count++))
done
echo "$count"    # 0! (pipe created subshell)

# GOOD — use process substitution
count=0
while read -r line; do
    ((count++))
done < <(echo -e "a\nb\nc")
echo "$count"    # 3
```

---

## Functions

```bash
# Define
greet() {
    local name="$1"           # $1 = first argument
    local greeting="${2:-Hello}"  # $2 with default
    echo "${greeting}, ${name}!"
}

# Call (no parentheses, just space-separated args)
greet "Tomaz"                 # Hello, Tomaz!
greet "Tomaz" "Hi"            # Hi, Tomaz!

# Capture output
message=$(greet "Tomaz")
echo "$message"               # Hello, Tomaz!

# Return values — exit codes, not values
is_even() {
    local n=$1
    (( n % 2 == 0 ))          # returns 0 (true) or 1 (false)
}

if is_even 4; then
    echo "even"               # even
fi
```

**`local` keyword:** Without `local`, variables are global — they leak out of functions and overwrite things:

```bash
# BAD
broken() {
    name="oops"               # overwrites global $name
}

# GOOD
safe() {
    local name="contained"    # only visible inside this function
}
```

**`local` only works inside functions.** In global scope, use `var=""` instead.

---

## Redirections

```bash
# stdout to file
echo "hello" > file.txt       # overwrite
echo "hello" >> file.txt      # append

# stderr to file
command 2> errors.log

# Both stdout and stderr
command > output.log 2>&1     # all to one file
command &> output.log         # bash shorthand (same thing)

# Discard output
command > /dev/null            # discard stdout
command 2> /dev/null           # discard stderr
command &> /dev/null           # discard both

# stderr to stdout (for piping errors)
command 2>&1 | grep "error"

# Input from string
grep "pattern" <<< "$variable"

# Heredoc — multi-line input
cat << EOF
Hello $name
This expands variables
EOF

cat << 'EOF'
Hello $name
This does NOT expand — literal $name
EOF
```

---

## Command Substitution

Capture command output in a variable:

```bash
# Modern syntax (nestable)
today=$(date +%Y-%m-%d)
files=$(ls *.txt)
count=$(wc -l < file.txt)

# Old syntax (backticks — avoid)
today=`date +%Y-%m-%d`       # harder to nest, harder to read

# Nested
dirname=$(basename $(dirname "$filepath"))

# In conditions
if [[ $(whoami) == "root" ]]; then
    echo "Running as root"
fi
```

---

## `set` Options

```bash
set -e          # Exit on any command failure (non-zero exit code)
set -u          # Error on unset variables (catches typos)
set -o pipefail # Pipe fails if ANY command in the pipe fails
                # Without this: `false | true` returns 0 (success!)

# Combined — the standard strict mode
set -euo pipefail
```

**`set -e` gotchas:**

```bash
set -e

# This kills the script if grep finds nothing!
grep "pattern" file            # exit 1 = script dies

# Safe alternatives
grep "pattern" file || true    # ignore failure
if grep -q "pattern" file; then  # check in condition (immune)
    echo "found"
fi

# ((count++)) kills the script when count is 0:
# the expression's value is the OLD value (0), and 0 means "false" → exit code 1
count=0
((count++))                    # script dies here
count=$((count + 1))           # safe: an assignment always succeeds
```

**`set -e` does not stop at:** commands in an `if`/`while` condition, and commands
before the last `&&`/`||` in a list. It **does** stop when a function's last command
fails — then the function returns non-zero and the caller dies (see trick #3).

---

# Part 2: Advanced Patterns

Tricks from dev-sandbox that go beyond the basics.

---

## 1. Indirect Variable References

**Problem:** Read a variable whose name is constructed at runtime.

```bash
PROFILE_claude_SSH_PORT=2228
PROFILE_research_SSH_PORT=2229

profile="claude"
# How to read PROFILE_claude_SSH_PORT without eval?
```

**Solution:** `${!ref}` — indirect expansion.

```bash
get_profile_var() {
    local ref="PROFILE_${1}_${2}"
    echo "${!ref:-}"           # :-  returns empty if unset
}

port=$(get_profile_var "claude" "SSH_PORT")   # 2228
port=$(get_profile_var "research" "SSH_PORT") # 2229
port=$(get_profile_var "test" "SSH_PORT")     # (empty — not set)
```

**Gotcha:** Doesn't work for arrays. `${!ref}` on an array gives only the first element. For arrays, you need `${!ref}` with `[@]` suffix — see trick #2.

---

## 2. Indirect Array References

**Problem:** Read an array variable whose name is constructed at runtime.

```bash
PROFILE_claude_VOLUMES=(.claude .cache)
PROFILE_research_VOLUMES=(.gemini .cache .config)

profile="claude"
# How to get all elements?
```

**Solution:** Construct the reference with `[@]` and expand.

```bash
ref="PROFILE_${profile}_VOLUMES[@]"
vols=("${!ref}")

for v in "${vols[@]}"; do
    echo "$v"
done
```

**Gotcha:** `"${!ref}"` can't tell a missing array from an empty one (in bash
before 5.x a missing one is even an error under `set -u`). To fall back to a default
only when the profile array doesn't exist, check with `declare -p` first:

```bash
get_profile_array_ref() {
    local profile="$1" var="$2" target="$3"
    if [[ -n "$(declare -p "PROFILE_${profile}_${var}" 2>/dev/null)" ]]; then
        eval "${target}=(\"\${PROFILE_${profile}_${var}[@]}\")"
    elif [[ -n "$(declare -p "DEFAULT_${var}" 2>/dev/null)" ]]; then
        eval "${target}=(\"\${DEFAULT_${var}[@]}\")"
    else
        eval "${target}=()"
    fi
}

vols=()
get_profile_array_ref "claude" "VOLUMES" vols
```

Yes, `eval` is used here. For indirect array assignment there's no clean alternative
in bash (`declare -n` namerefs need bash 4.3+ and have their own traps). It is safe
here only because the names are built by the script itself — **never `eval` text that
comes from a user or a file.**

---

## 3. `set -euo pipefail` and the `&&` Trap

**Problem:** `cond && action` looks harmless under `set -e` — and on its own line it
is: bash does not exit for a failing command before `&&`. The trap is when that line
is the **last command of a function** (or of the script):

```bash
set -e

setup_network() {
    echo "configuring"
    [[ "$mode" == "locked" ]] && enable_firewall    # last command
}

mode=open
setup_network          # function returns 1 (the [[ ]] result) → script dies here
echo "never printed"
```

**Solution:** use `if/then/fi` for conditional execution:

```bash
setup_network() {
    echo "configuring"
    if [[ "$mode" == "locked" ]]; then
        enable_firewall
    fi                  # an if whose condition is false returns 0
}
```

**Why:** a function returns the exit code of its last command. `[[ false ]] && x`
returns 1 — harmless inside the function, but the *call* `setup_network` now fails,
and that call is a normal command, so `set -e` exits. `if` with a false condition and
no `else` returns 0, so it is always safe. The same goes for the last line of a
script: its exit code becomes the script's exit code.

---

## 4. Empty Arrays Under `set -u`

**Problem:** `set -u` (treat unset variables as errors) interacts badly with empty arrays in older bash:

```bash
set -u
local flags=()
echo "${flags[@]}"    # Error in bash < 4.4: unbound variable!
```

**Solution:** Use `"${flags[@]}"` — in bash 4.4+ (Fedora ships 5.x) this works correctly and expands to nothing. For compatibility, use `${flags[@]+"${flags[@]}"}`:

```bash
# Always safe — expands to nothing if empty
podman run "${flags[@]}" image     # bash 4.4+

# Compatible with older bash
podman run ${flags[@]+"${flags[@]}"} image
```

**Why this matters for dev-sandbox:** Optional flags are built as arrays and passed to podman. If SSH is off, `ssh_flags=()` must expand to nothing, not cause an error:

```bash
local ssh_flags=()
if [[ "$ssh_port" != "0" ]]; then
    ssh_flags+=(-p "127.0.0.1:${ssh_port}:22")
fi

podman run "${ssh_flags[@]}" "${env_flags[@]}" image
# If ssh_flags is empty, it vanishes. Only env_flags remain.
```

---

## 5. Parameter Expansion Tricks

**String splitting without external commands:**

```bash
hostport="host.containers.internal:1080"

host="${hostport%:*}"     # host.containers.internal  (remove shortest match from end)
port="${hostport#*:}"     # 1080                       (remove shortest match from start)

# With | separator (for wrappers config)
entry="claude|#!/bin/bash..."
name="${entry%%|*}"       # claude    (%% = longest match from end)
body="${entry#*|}"        # #!/bin/bash...
```

**Defaults:**

```bash
${var:-default}           # Use default if var is unset or empty
${var:+alternative}       # Use alternative if var is set AND non-empty
${var:=default}           # Assign default if var is unset or empty (side effect!)
# Without the colon (${var-default}, ${var+alt}) only "unset" counts, not "empty"

# Practical use
ssh_port="${SSH_PORT_OVERRIDE:-${profile_port:-0}}"
# CLI override > profile setting > 0
```

**Tilde expansion in variables:**

```bash
ssh_key="~/.ssh/id_ed25519.pub"
# $ssh_key is literally "~/.ssh/..." — tilde NOT expanded

ssh_key="${ssh_key/#\~/$HOME}"
# Now it's "/home/tomaz/.ssh/id_ed25519.pub"
```

---

## 6. Building Commands with Arrays

**Problem:** Constructing complex commands with optional parts.

```bash
# BAD — string concatenation, breaks on spaces
cmd="podman run"
if [[ -n "$storage" ]]; then
    cmd="$cmd --root $storage"    # Breaks if $storage has spaces
fi
cmd="$cmd image"
$cmd                              # Word splitting disaster
```

**Solution:** Use arrays. Each element stays intact regardless of spaces:

```bash
flags=()
flags+=(--name "${container_name}")
flags+=(--hostname "${profile}-sandbox")

if [[ "$ssh_port" != "0" ]]; then
    flags+=(-p "127.0.0.1:${ssh_port}:22")
fi

if [[ "$effective_net" == "locked" ]]; then
    flags+=(--cap-add NET_ADMIN)
fi

# Clean, no word splitting, spaces preserved
podman run "${flags[@]}" "$image"
```

**Why arrays beat strings:** Each `+=()` adds exactly one logical argument. `"${flags[@]}"` expands each element as a separate word. A path like `/mnt/my storage/data` stays as one argument.

---

## 7. IFS Tricks — Split and Join

**Split a comma-separated string into an array:**

```bash
IFS=',' read -ra destinations <<< "host:1080,host:22,host:443"

for dest in "${destinations[@]}"; do
    echo "$dest"
done
# host:1080
# host:22
# host:443
```

**Join an array into a comma-separated string:**

```bash
arr=("host:1080" "host:22" "host:443")
joined=$(IFS=','; echo "${arr[*]}")
# host:1080,host:22,host:443
```

**Gotcha:** `IFS=','` in a subshell `$(...)` doesn't affect the parent. The `read` version sets IFS only for the `read` command. Both are safe — they don't change global IFS.

---

## 8. Heredoc Nesting Problems

**Problem:** Generating a file that itself generates a file — a heredoc inside a
heredoc. The delimiters are not the problem: a heredoc ends only at a line that is
**exactly** its own delimiter (`EEOF`), so an inner `STARTUPEOF` line is just text
for the outer one. The problem is **when `$` is expanded**:

```bash
name="world"
cat > outer.sh << EOF          # unquoted: $ is expanded NOW, while writing outer.sh
cat > inner.sh << 'IN'         # quoted: outer.sh writes inner.sh without expanding
echo "hello ${name} from \$HOSTNAME"
IN
EOF

bash outer.sh; cat inner.sh
# echo "hello world from $HOSTNAME"
```

- `${name}` was replaced when `outer.sh` was **generated** (unquoted `EOF`).
- `\$HOSTNAME` lost its backslash at that level and stays `$HOSTNAME` — expanded
  only when `inner.sh` **runs**.

**Rules:**
- A quoted delimiter (`<< 'EOF'` or `<< "EOF"`) expands nothing; unquoted expands
  `$var`, `$(...)` and backticks.
- Each **unquoted** level removes one backslash before `$`. Count the levels from the
  outside in and escape accordingly.
- The delimiter line must be exactly the delimiter — no indentation (with `<<-`,
  leading **tabs** are allowed, not spaces).

**Simplest fix:** quote every level that needs no generation-time values. Where you
need both, keep generation-time values in an unquoted level and escape the runtime
ones — or write the innermost file with a few `echo`/`printf` lines instead.

---

## 9. Argument Parsing — Supporting Both Formats

**Problem:** Users expect both `--flag value` and `--flag=value`:

```bash
dev-sandbox --ssh-port 2228       # works
dev-sandbox --ssh-port=2228       # should also work
```

**Solution:** Handle `=` format in each case:

```bash
parse_opt_value() {
    local opt="$1"
    if [[ "$opt" == *=* ]]; then
        echo "${opt#*=}"
        return 0
    fi
    return 1
}

case "$1" in
    --ssh-port|--ssh-port=*)
        val=""
        if val=$(parse_opt_value "$1"); then shift
        elif [[ -n "${2:-}" ]]; then val="$2"; shift 2
        else err "Missing port"; exit 1; fi
        SSH_PORT="$val"
        ;;
esac
```

**Gotcha:** `local` only works inside functions. If your parser is in global scope (like dev-sandbox), use `val=""` instead of `local val`.

---

## 10. `stat` for Conditional Operations

**Problem:** Only `chown` directories that actually need it (avoid unnecessary writes on every start).

```bash
# BAD — runs chown every time, even when unnecessary
chown dev:dev /home/dev/.claude

# GOOD — check first, act only if needed
if [[ "$(stat -c '%U' /home/dev/.claude)" != "dev" ]]; then
    chown dev:dev /home/dev/.claude
fi
```

**Useful `stat` formats:**

```bash
stat -c '%U' file    # Owner name (dev, root)
stat -c '%u' file    # Owner UID (1000, 0)
stat -c '%s' file    # Size in bytes
stat -c '%Y' file    # Modification time (epoch)
```

---

## 11. Color Output Without Complexity

**Setup once, use everywhere:**

```bash
RED=$'\033[0;31m'; GREEN=$'\033[0;32m'
YELLOW=$'\033[1;33m'; CYAN=$'\033[0;36m'; NC=$'\033[0m'

info()  { echo -e "${CYAN}▶${NC} $*"; }
ok()    { echo -e "${GREEN}✓${NC} $*"; }
warn()  { echo -e "${YELLOW}⚠${NC} $*"; }
err()   { echo -e "${RED}✗${NC} $*" >&2; }
```

**Note:** `$'...'` is ANSI-C quoting — processes escape sequences at assignment time, not at echo time. More reliable than `\e` or `\033` in echo.

---

## 12. Trap for Cleanup

```bash
cleanup() {
    sync 2>/dev/null || true
}
trap cleanup EXIT INT TERM
```

**EXIT** fires on normal exit, **INT** on Ctrl+C, **TERM** on `kill`. The `|| true` prevents the trap itself from failing under `set -e`.

**Gotcha with `exec`:** `exec` replaces the current shell with another program. The
EXIT trap does **not** run — the shell that owned it is gone. If cleanup must happen,
do it before `exec`, or run the command without `exec`.

Other traps in dev-sandbox:
- `trap '' TSTP` — ignore Ctrl+Z, so the user can't suspend `podman run` by accident.
- `trap 'echo "✗ Firewall: setup failed" >&2' ERR` … `trap - ERR` — print a clear
  message if any command between the two fails under `set -e`.

---

## 13. Checking If a Variable Exists (Not Just Empty)

```bash
# ${!ref:-} returns empty for BOTH unset and empty
# Can't distinguish "not configured" from "set to empty string"

# Solution: ${!ref+x} — returns "x" if set (even if empty), nothing if unset
if [[ -n "${!ref+x}" ]]; then
    echo "Variable exists (might be empty)"
else
    echo "Variable not set at all"
fi
```

Used in the defaults system — profile variable set to empty string overrides default, but unset variable falls through to default:

```bash
get_profile_var() {
    local ref="PROFILE_${1}_${2}"
    if [[ -n "${!ref+x}" ]]; then
        echo "${!ref}"        # Profile value (even if empty)
    else
        local def="DEFAULT_${2}"
        echo "${!def:-}"      # Fall through to default
    fi
}
```

---

## 14. Glob Patterns and `.` / `..`

**Problem:** `/.*/` matches `.` and `..` — iterating hidden dirs can change parent directory ownership.

```bash
# BAD — includes . and ..
for d in /home/dev/.*/; do
    chown dev:dev "$d"           # Changes /home ownership!
done

# GOOD — skip . and .., and never follow a symlink as root
for d in /home/dev/.*/; do
    d="${d%/}"                                   # "x/" would follow a symlink
    case "$(basename "$d")" in .|..) continue ;; esac
    [ -L "$d" ] && continue                      # planted symlink → skip
    chown -h dev:dev "$d"                        # -h: change the link, not its target
done
```

Bash 5.2+ has `shopt globskipdots` on by default, so `.*` no longer matches `.` and
`..` — but keep the check for older bash and `sh`. The symlink check matters when
root walks directories another user can write to: a link `~/.x → /etc` would
otherwise hand `/etc` to that user.

---

## 15. Podman Wrapper Pattern

**Problem:** Every podman command needs the same global flags (custom storage path).

```bash
# Repetitive
podman --root /mnt/storage --storage-driver overlay build ...
podman --root /mnt/storage --storage-driver overlay run ...
podman --root /mnt/storage --storage-driver overlay images ...
```

**Solution:** Global array + wrapper function:

```bash
PODMAN_GLOBAL_FLAGS=()
if [[ -n "$PODMAN_STORAGE" ]]; then
    PODMAN_GLOBAL_FLAGS=(--root "$PODMAN_STORAGE" --storage-driver overlay)
fi

pcmd() {
    podman "${PODMAN_GLOBAL_FLAGS[@]}" "$@"
}

# Clean usage
pcmd build -t myimage .
pcmd run --rm -it myimage
pcmd images
```

**Gotcha (original bug):** The first version used `echo` + command substitution:

```bash
# BUG — word splitting breaks paths with spaces
podman_global_flags() { echo "--root $STORAGE"; }
flags=($(podman_global_flags))    # Word splits on spaces in path!
```

Global array avoids the echo→split round-trip entirely.

---

## 16. Profile Name Detection in Arguments

**Problem:** User types `dev-sandbox vncgui` instead of `dev-sandbox -p vncgui`.

```bash
case "${1:-}" in
    build|clean|status|ls|help) ... ;;
    *)
        # Is this a profile name?
        for p in "${ALL_PROFILES[@]}"; do
            if [[ "$p" == "$1" ]]; then
                err "Did you mean: dev-sandbox -p $1"
                exit 1
            fi
        done
        # Not a profile, not a command
        err "Unknown command: $1"
        exit 1
        ;;
esac
```

Small touch, saves confusion. User gets a helpful message instead of a cryptic container error.

---

---

## 17. Assembling Complex Podman Commands

The `podman run` call in dev-sandbox has ~15 conditional parts. Building it as a string would be unmaintainable. Instead, each concern gets its own array, and they're all combined at the end.

**The pattern:**

```bash
do_run() {
    # Each concern builds its own flags
    local krun_flags=()
    local net_flags=()
    local ssh_flags=()
    local cap_flags=()
    local env_flags=()
    local vol_flags=()
    local profile_args=()

    # Conditionally populate
    if [[ "$use_krun" == "true" ]]; then
        krun_flags+=(--annotation "run.oci.handler=krun")
        krun_flags+=(--annotation "krun.ram_mib=${ram}")
        krun_flags+=(--annotation "krun.cpus=${cpus}")
    else
        krun_flags+=(--memory "${ram}m")
        krun_flags+=(--cpus "${cpus}")
    fi

    if [[ "$ssh_port" != "0" ]]; then
        ssh_flags+=(-p "127.0.0.1:${ssh_port}:22")
        env_flags+=(-e "SANDBOX_SSHD=true")
    fi

    if [[ "$net_mode" == "locked" ]]; then
        env_flags+=(-e "SANDBOX_FIREWALL=locked")
        cap_flags+=(--cap-add NET_ADMIN)
    fi

    for vdir in "${volumes[@]}"; do
        vol_flags+=(-v "${profile}-sandbox-${vdir#.}:/home/dev/${vdir}")
    done

    # One clean podman call — all arrays expand in place
    podman run --rm -it \
        --name "${name}" \
        --hostname "${profile}-sandbox" \
        "${krun_flags[@]}" \
        "${net_flags[@]}" \
        "${ssh_flags[@]}" \
        "${cap_flags[@]}" \
        "${profile_args[@]}" \
        --security-opt label=disable \
        --userns keep-id \
        -v "${project}:${mount}" \
        -v "${vol_local}:/home/dev/.local" \
        -v "${vol_rootconf}:/etc/sandbox" \
        "${vol_flags[@]}" \
        -w "${mount}" \
        "${env_flags[@]}" \
        "${image}" \
        "$@"
}
```

**Why this works:** Empty arrays expand to nothing. If SSH is off, `"${ssh_flags[@]}"` vanishes — no empty string, no stray argument. The podman command sees exactly the flags that were added, nothing more.

**Real example — what podman actually receives for claude profile:**

```bash
podman run --rm -it \
    --name claude-myproject--a1b2c3 \
    --hostname claude-sandbox \
    --label dev-sandbox=1 \
    --label dev-sandbox-profile=claude \
    --annotation run.oci.handler=krun \
    --annotation krun.ram_mib=4096 \
    --annotation krun.cpus=4 \
    -p 127.0.0.1:2228:22 \
    --tmpfs /var/log:rw,size=50m,mode=1777 \
    --tmpfs /tmp:rw,size=400m,mode=1777 \
    --security-opt label=disable \
    --security-opt apparmor=unconfined \
    --user root \
    --userns keep-id \
    -v /home/tomaz/myproject:/app/myproject--a1b2c3 \
    -v claude-sandbox-local:/home/dev/.local \
    -v claude-sandbox-rootconf:/etc/sandbox \
    -v claude-sandbox-claude:/home/dev/.claude \
    -v claude-sandbox-cache:/home/dev/.cache \
    -w /app/myproject--a1b2c3 \
    -e TERM=xterm-256color \
    -e COLORTERM=truecolor \
    -e SANDBOX_SUDO_HASH \
    -e SANDBOX_SSHD=true \
    claude-sandbox-image
```

15+ arguments, all conditional, all correct, no quoting issues.

**Secrets go by name only.** `-e SANDBOX_SUDO_HASH` (no `=value`) tells podman to take
the value from its own environment. The script does `export SANDBOX_SUDO_HASH=...`
first, so the value never appears on the command line, where any local user could
read it with `ps` for as long as the session runs. The same is done for `--env KEY`
and `ENV_PASS`.

---

## 18. Environment Variable Layering

Variables pass through four boundaries. Each needs explicit forwarding.

```
Host                    Container PID 1 (root)        dev user shell
─────────────────────  ──────────────────────────     ─────────────────
                        podman -e sets these:
DEV_SANDBOX_RAM=4096    SANDBOX_SSHD=true              (not inherited)
                        SANDBOX_SUDO_HASH=$6$...       (not inherited)
                        SANDBOX_FIREWALL=locked         (not inherited)
                        HTTP_PROXY=http://...           HTTP_PROXY=http://...
                        OLLAMA_HOST=http://...          OLLAMA_HOST=http://...
```

**Layer 1: Host → Container**
Podman `-e` passes env vars to PID 1 (root entrypoint):

```bash
env_flags+=(-e "SANDBOX_SSHD=true")
env_flags+=(-e "HTTP_PROXY=http://127.0.0.1:8118")

podman run "${env_flags[@]}" image
```

**Layer 2: Root entrypoint → /run/sandbox-env.sh → every session**
The entrypoint writes the env vars to `/run/sandbox-env.sh` with `printf '%q'` (safe
serialization). `/run` is inside the container, not in a volume: each container has
its own file, and it is gone when the container stops. A small file in the image's
`/etc/profile.d/` loads it — Fedora's `/etc/bashrc` and `/etc/profile` source
`/etc/profile.d/*.sh`, so a direct shell, `dev-sandbox exec`, SSH and `sudo -i` all
get the same environment:

```bash
# Entrypoint writes the env file (safe serialization)
{
    printf 'export PATH=%q\n' "${PATH}"
    printf 'export CLAUDE_CONFIG_DIR=%q\n' "${CLAUDE_CONFIG_DIR}"
    # ... proxy vars, custom vars, etc.
} > /run/sandbox-env.sh
chown root:"${U}" /run/sandbox-env.sh
chmod 0640 /run/sandbox-env.sh

# ... and the loader, also on every start
cat > /etc/profile.d/zz-sandbox.sh << 'PROFEOF'
[ -r /run/sandbox-env.sh ] && . /run/sandbox-env.sh
unset SANDBOX_SUDO_HASH
PROFEOF

exec runuser -u "${U}" -- env HOME="${HOME}" PATH="${PATH}" TERM="${TERM}" \
    COLORTERM="${COLORTERM:-}" LANG="${LANG}" "$@"
```

`runuser` without `env -i` passes the container's environment on as well; sessions
that don't inherit it (sshd and sudo start with a clean environment) get the same
values from the file.

`SANDBOX_SUDO_HASH` is never written to the file, and the loader unsets it — the dev
user never sees the password hash.

**Layer 3: Custom variables**
Custom env vars from `--env` and profile `ENV`/`ENV_PASS` are added to the same file:

```bash
# Host side (do_run): collect var names
extra_env_names+=("OLLAMA_HOST")
env_flags+=(-e "SANDBOX_EXTRA_ENV=OLLAMA_HOST")

# Container side (entrypoint): serialize to env.sh
if [ -n "${SANDBOX_EXTRA_ENV:-}" ]; then
    IFS=',' read -ra _EVARS <<< "${SANDBOX_EXTRA_ENV}"
    for _evar in "${_EVARS[@]}"; do
        _val="$(printenv "$_evar" 2>/dev/null)" || true
        if [ -n "$_val" ]; then                      # if, not && — see trick #3
            printf 'export %s=%q\n' "$_evar" "$_val"
        fi
    done
fi >> /run/sandbox-env.sh
```

**Why one file?** Single source of truth: every kind of session loads the same file.
Earlier versions kept it in the shared `/etc/sandbox` volume and loaded it from
`bashrc.local`; two sessions of one profile then overwrote each other's values, and
secrets stayed on disk.

---

## 19. Generating Dockerfiles from Config

**Problem:** Profile config is bash arrays and variables. Podman needs Dockerfiles on disk.

**Solution:** Scaffold functions generate files, `podman build` reads them:

```bash
generate_profile_dockerfile() {
    local profile="$1"
    local phome
    phome=$(profile_home "$profile")    # not "local x=$(...)" — see below

    # Read arrays via indirect reference
    local ref="PROFILE_${profile}_DNF[@]"
    local extra_dnf=("${!ref}")

    # Build DNF line only if packages exist
    local dnf_line=""
    if [[ ${#extra_dnf[@]} -gt 0 ]] && [[ -n "${extra_dnf[0]:-}" ]]; then
        local pkgs
        pkgs=$(printf '%s ' "${extra_dnf[@]}")
        dnf_line="RUN dnf install -y ${pkgs} && dnf clean all"
    fi

    # Same for agents — skip commented lines
    local ref3="PROFILE_${profile}_AGENTS[@]"
    local agents=("${!ref3}")
    local agent_runs=""
    for agent in "${agents[@]}"; do
        local clean
        # strip comments (only at line start or after a space, so "${v#x}" and
        # "page#anchor" survive), join lines, squeeze and trim spaces
        clean=$(echo "$agent" | sed -E 's/(^|[[:space:]])#.*$//' | tr '\n' ' ' \
                | sed 's/  */ /g; s/^ //; s/ $//')
        if [ -n "$clean" ]; then
            agent_runs="${agent_runs}RUN ${clean}
"                                   # a real newline — "\n" in double quotes is
        fi                          # a backslash and an n, not a newline
    done

    # Write Dockerfile
    cat > "${phome}/Dockerfile" << DEOF
FROM ${BASE_IMAGE_NAME}:latest
${dnf_line}
USER dev
${agent_runs}
USER root
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh
ENTRYPOINT ["/entrypoint.sh"]
CMD ["/bin/bash"]
DEOF
}
```

**Key patterns:**
- `printf '%s '` joins array for DNF command line
- `sed -E 's/(^|[[:space:]])#.*$//'` strips comments; a commented-out agent becomes
  empty after trimming and is skipped
- Heredoc with `DEOF` (unquoted) — variables are expanded
- Empty `$dnf_line` results in a blank line, which is harmless
- `local x; x=$(cmd)` instead of `local x=$(cmd)`: `local` itself always succeeds, so
  in the one-line form a failing `cmd` goes unnoticed, even under `set -e`

The real function also writes `ENTRYPOINT ["/usr/bin/tini", ...]` (a small init that
reaps zombie processes and forwards signals), runs the profile's `TOOLS` as root, and
copies an optional `ctx/` directory into the image.

---

## 20. Embedding Config in Entrypoint via Heredoc

**Problem:** Profile defines startup scripts and wrappers as bash strings. These must end up inside the generated entrypoint.sh, which is itself generated via heredoc.

```bash
# Profile config (in script)
PROFILE_claude_ROOT_STARTUP='
if [ ! -f "$cfg" ]; then
    latest=$(ls -t "$backupdir"/*.backup.* | head -1)
    cp "$latest" "$cfg"
fi
'

PROFILE_claude_ROOT_WRAPPERS=(
    'claude|#!/bin/bash
exec "${HOME}/.claude/bin/claude" "$@"'
)
```

**How it flows:**

```
1. Script reads PROFILE_claude_ROOT_STARTUP → string in memory
2. String is assigned to startup_content variable
3. startup_content is embedded in entrypoint.sh heredoc:

   cat > entrypoint.sh << EEOF
   ...
   managed_write "\${ROOTCONF}/startup.sh" 0755 << 'STARTUPEOF'
   ${startup_content}            ← expands here (EEOF is unquoted)
   STARTUPEOF                    ← inner heredoc is quoted (no expansion)
   ...
   EEOF
```

`managed_write` (see trick #21) reads the content from its standard input, so it
takes a heredoc just like `cat >` did.

**Why `EEOF` unquoted but `STARTUPEOF` quoted?**
- `EEOF` (unquoted): We WANT variable expansion — `${startup_content}` must be replaced with actual content
- `'STARTUPEOF'` (quoted): We DON'T want expansion of `$cfg`, `$latest` etc — those are runtime variables for when startup.sh executes

**Wrapper generation — building shell code from shell code:**

```bash
local wrapper_init_block=""
for entry in "${wrappers[@]}"; do
    local wname="${entry%%|*}"
    local wbody="${entry#*|}"
    wrapper_init_block="${wrapper_init_block}
    managed_write \"\${ROOTCONF}/wrappers/${wname}\" 0755 << 'WRAPEOF'
${wbody}
WRAPEOF"
done
```

Note the escaping: `\"` because this code lives inside a double-quoted heredoc. `${wname}` and `${wbody}` expand at generation time (the right values). `\${ROOTCONF}` expands at runtime (inside the container).

**The VNC xstartup case — four levels:**

script → entrypoint heredoc (`EEOF`) → `startup.sh` (the profile's `ROOT_STARTUP`
string) → `~/.vnc/xstartup`. An early version expanded the `$(...)` in
`eval $(dbus-launch)` at the wrong level. It works once every level that needs no
expansion is quoted: `ROOT_STARTUP` is a single-quoted string, so nothing inside it is
touched by the script, and the innermost heredoc has a quoted delimiter:

```bash
PROFILE_vncgui_ROOT_STARTUP='
...
runuser -u "${U}" -- tee "/home/${U}/.vnc/xstartup" >/dev/null <<"XSTARTUP"
#!/bin/bash
eval $(dbus-launch --sh-syntax)
xfwm4 &
XSTARTUP
'
```

`$(dbus-launch ...)` now runs only when `xstartup` runs. (`runuser ... tee` instead
of `cat >`: the file lands in the dev user's volume, so it is written as that user —
root never writes through a symlink the user could have planted there.)

---

## 21. Defaults That Respect User Edits

**Problem:** Generate default files on first run, let the user edit them — and still
deliver fixes from a newer version of the script.

**Simple version — first run only** (used for dotfiles such as `bashrc.local`):

```bash
if [ ! -f "${HOME}/.local/etc/bashrc.local" ]; then
    write_default_bashrc
fi
```

The user's edits always survive, but a newer default never arrives: fixing a bug in
it means asking everyone to delete the file. That is why dev-sandbox uses the next
version for `startup.sh`, the wrappers and the Privoxy config.

**Config-file version — checksum of what we generated** (the way RPM and dpkg treat
files in `/etc`). Next to each file keep the checksum of the version you wrote. On
every start:

```bash
write_default() {     # write_default PATH   (new content on stdin)
    local file="$1" sum new
    sum="$(dirname "$file")/.$(basename "$file").sha256"
    new=$(mktemp); cat > "$new"
    if [ -f "$file" ] && cmp -s "$new" "$file"; then
        :                                           # already current
    elif [ ! -f "$file" ] || [ "$(sha256sum < "$file" | cut -d' ' -f1)" = "$(cat "$sum" 2>/dev/null)" ]; then
        cat "$new" > "$file"                        # missing, or untouched by the user
        rm -f "$file.new"
    else
        cp "$new" "$file.new"                       # user changed it: keep theirs
        echo "⚠ $file has your changes — new version: $file.new"
    fi
    sha256sum < "$new" | cut -d' ' -f1 > "$sum"     # remember what we generated
    rm -f "$new"
}

write_default /tmp/demo.conf <<< "version 1"        # created
write_default /tmp/demo.conf <<< "version 2"        # untouched → updated
echo "my line" >> /tmp/demo.conf
write_default /tmp/demo.conf <<< "version 3"        # edited → kept, version 3 in .new
```

| The file is … | Result |
|---|---|
| missing | created |
| unchanged since we wrote it | updated |
| changed by the user | kept; the new version waits as `<name>.new` |

The real `managed_write` in dev-sandbox adds two cases: a file written by an older
version (no checksum yet) is updated once and kept as `<name>.bak`, and a `.new` that
the user adopted with `mv` counts as unchanged again.

---

## 22. One Script, Many Command Names

**Problem:** `jl`, `chrome` and `xwin` all need start, stop, status and log.

**Solution:** links to one script, which looks at the name it was called by (`$0`). BusyBox does the same.

```bash
ln -s bgrun /usr/local/bin/jl

name=$(basename "$0")
if [[ "$name" != bgrun ]]; then
    set -- "${1:-start}" "$name" "${@:2}"     # "jl stop" becomes "bgrun stop jl"
fi
```

**Gotcha:** `$0` is the link, `readlink -f "$0"` the real file. Use the first for the name, the
second to find files next to the script.

---

## 23. A Wrapper With the Same Name as the Program

**Problem:** `vibe` should first install itself if missing and set the git user, then run the real `vibe`.

**Solution:** a wrapper earlier in `PATH`, which searches `PATH` for the same name but skips itself.

```bash
SELF=$(readlink -f "$0")
find_real() {
    local d IFS=:
    for d in $PATH; do
        [[ -f "$d/$1" && -x "$d/$1" ]] || continue
        [[ "$(readlink -f "$d/$1")" != "$SELF" ]] || continue
        echo "$d/$1"; return 0
    done
    return 1
}
real=$(find_real "$(basename "$0")") || exit 127
export GIT_AUTHOR_NAME="Mistral Vibe"         # only for this program
exec "$real" "$@"
```

**Gotcha:** `which vibe` finds the wrapper, which then calls itself forever. `exec` replaces the
wrapper, so signals and the exit code are those of the real program.

---

## 24. A PID Alone Is Not Enough

**Problem:** a PID file says 1234, but that program ended long ago and 1234 is now something else.
`kill -0 1234` still succeeds.

**Solution:** also store the start time of the process (field 22 of `/proc/PID/stat`).

```bash
start_time() {
    local line; line=$(cat "/proc/$1/stat" 2>/dev/null) || return 1
    set -- ${line##*) }        # after the last ")": the name can contain spaces
    echo "${20}"               # field 22 of the whole line
}

echo "$pid $(start_time "$pid")" > app.pid

read -r pid started < app.pid
[[ "$(start_time "$pid")" == "$started" ]] && echo "still our program"
```

**Gotcha:** splitting the line on spaces from the left breaks for a process named `my app`.

---

## 25. Background Programs That Survive the Terminal

**Problem:** `program &` ends with the terminal, and `kill $pid` leaves its children running.

**Solution:** `setsid` starts it in a new session. Its PID is then also the number of its process
group, and a negative number sends the signal to the whole group.

```bash
setsid program >> app.log 2>&1 < /dev/null &
pid=$!

kill -TERM -- "-$pid"          # the program and its children
```

**Gotcha:** `$!` is right only in a script. In an interactive shell `setsid` can fork, and the
program then has another PID.

---

## 26. Asking Questions in `curl ... | bash`

**Problem:** stdin is the script itself, so `read` swallows the next lines of the script instead of
the answer.

**Solution:** talk to the terminal directly, and have a safe answer when there is none.

```bash
ask() {
    local answer
    if ! { printf '%s [y/N] ' "$1" > /dev/tty; } 2>/dev/null; then return 1; fi    # cron, CI
    read -r answer < /dev/tty
    [[ "$answer" == [Yy]* ]]
}
```

**Gotcha:** in a piped script `${BASH_SOURCE[0]}` is not a file: it is empty, or `main` inside a
function. A script that looks for files "next to itself" then uses the current directory, which
can be a project that an agent writes to. Check that the file really exists. And put everything
in `main() { ...; }; main "$@"`, so that a broken download does not run half a script.

---

## Summary

| # | Trick | When to use |
|---|---|---|
| 1 | `${!ref}` | Dynamic variable names |
| 2 | `${!ref}` with `[@]` | Dynamic array names |
| 3 | `if/then` not `&&` | Last command of a function under `set -e` |
| 4 | Empty array expansion | Optional podman flags |
| 5 | Parameter expansion | String splitting, defaults, tilde |
| 6 | Arrays for commands | Building complex CLI invocations |
| 7 | IFS split/join | CSV parsing, comma-joined strings |
| 8 | Quoted / unquoted heredoc levels | Nested file generation |
| 9 | `--opt=val` parsing | User-friendly CLI |
| 10 | `stat -c '%U'` | Conditional ownership fix |
| 11 | `$'...'` colors | Consistent terminal output |
| 12 | `trap EXIT` | Cleanup on any exit |
| 13 | `${!ref+x}` | Distinguish unset from empty |
| 14 | Skip `.` `..` and symlinks | Safe glob iteration as root |
| 15 | Wrapper + global array | DRY podman invocations |
| 16 | Profile name detection | Helpful error messages |
| 17 | Multi-array assembly | Complex podman commands |
| 18 | Env var layering | Controlled variable forwarding |
| 19 | Config → Dockerfile | Generating build files from arrays |
| 20 | Heredoc embedding | Config strings in generated scripts |
| 21 | Checksum of generated file | Defaults that update but keep user edits |
| 22 | `$(basename "$0")` | One script behind several commands |
| 23 | Search `PATH`, skip itself, `exec` | Wrapper with the name of the program |
| 24 | PID + start time | Never signal a stranger |
| 25 | `setsid`, `kill -- -PID` | Background programs with children |
| 26 | `/dev/tty` | Questions in `curl ... \| bash` |
