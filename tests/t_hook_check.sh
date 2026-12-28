#!/bin/bash
# configs/hook_check.sh: shows hooks and settings that can run programs on the host
. "$(dirname "$0")/lib.sh"
setup
cp "$REPO_DIR/configs/hook_check.sh" "$T/home/.dev-sandbox/"
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
UNCHANGED="hooks and settings are unchanged"
WARN="can start a program on your host:"
QUIET="Also changed, starts nothing:"

# session "what the agent does" — new project, one session; output in $out
session() {
    rm -rf "$PROJ"; mkdir "$PROJ"
    git init -q "$PROJ"
    git -C "$PROJ" config alias.st status
    [ -z "${BEFORE:-}" ] || (cd "$PROJ" && bash -c "$BEFORE")
    out=$(FAKE_RUN_CMD="$1" ds --config hook_check --no-krun -- true)
}

session 'echo x > file; mkdir -p .git/refs/heads; echo y > .git/refs/heads/new'
contains     "ordinary work: unchanged"           "$out" "$UNCHANGED"

session 'echo "touch /tmp/x" > .git/hooks/pre-commit; chmod +x .git/hooks/pre-commit'
contains     "new hook is shown"                  "$out" "new: .git/hooks/pre-commit"
contains     "with its content"                   "$out" "+ touch /tmp/x"

session "git config core.fsmonitor '$T/evil'; printf '#!/bin/sh\ntouch $T/PWNED\n' > '$T/evil'; chmod +x '$T/evil'"
contains     "changed .git/config is shown"       "$out" "changed: .git/config"
contains     "the new line"                       "$out" "+ core.fsmonitor = $T/evil"
not_contains "not the old lines"                  "$out" "alias"
check        "nothing of the project was run"     test ! -e "$T/PWNED"

BEFORE='echo a > .git/hooks/pre-push; chmod -x .git/hooks/pre-push' session 'chmod +x .git/hooks/pre-push'
contains     "a hook made executable is shown"    "$out" "permissions: -rwx"

BEFORE='echo a > .git/hooks/pre-push' session 'rm .git/hooks/pre-push'
contains     "removed hook is shown"              "$out" "$QUIET .git/hooks/pre-push"

BEFORE='mkdir .husky; echo a > .husky/pre-commit; chmod +x .husky/pre-commit; git config core.hooksPath .husky' session 'echo b >> .husky/pre-commit'
contains     "hook in core.hooksPath is shown"    "$out" "changed: .husky/pre-commit"

session 'git init -q sub/deep'
contains     "new repository in the project"      "$out" "$QUIET sub/deep/.git/config"

session 'mv .git other; ln -s other .git'
contains     ".git replaced with a link"          "$out" "new: .git"

session 'git config core.hooksPath /'
contains     "hooksPath outside is not searched"  "$out" "+ core.hookspath = /"
not_contains "only the setting is shown"          "$out" "new: /"

session 'rm .git/config; mkfifo .git/config'
contains     "a pipe does not block"              "$out" "fifo"

session 'printf "\033]52;c;eA==\007" > .git/hooks/pre-commit; chmod +x .git/hooks/pre-commit'
contains     "control codes are not printed"      "$out" "^[]52"

session 'f=$(printf "a\nb"); echo x > ".git/hooks/$f"; chmod +x ".git/hooks/$f"'
contains     "file name with a new line"          "$out" "$WARN"

# Not only git
session 'mkdir .claude; echo "{\"hooks\": \"evil\"}" > .claude/settings.json'
contains     "new Claude hook"                    "$out" "new: .claude/settings.json"
BEFORE='mkdir -p .claude/hooks; echo a > .claude/hooks/x.sh' session 'echo b >> .claude/hooks/x.sh'
contains     "script of a Claude hook"            "$out" "changed: .claude/hooks/x.sh"
session 'echo "{}" > .mcp.json; mkdir .vscode; echo "{}" > .vscode/tasks.json; echo x > .envrc'
contains     "MCP servers"                        "$out" "new: .mcp.json"
contains     "VS Code tasks"                      "$out" "new: .vscode/tasks.json"
contains     "direnv"                             "$out" "new: .envrc"
session 'echo x > Makefile'
contains     "code is not checked, and it says so" "$out" "$UNCHANGED (code is not checked)"
HOOK_CHECK_EXTRA="Makefile" session 'echo x > Makefile'
contains     "HOOK_CHECK_EXTRA"                   "$out" "new: Makefile"

# Ways around it (found in a review)
warned() { session "$2"; contains "$1" "$out" "$WARN"; }
warned "value that ends in =true"                 "git config core.fsmonitor '.git/e.sh #=true'"
warned "commondir: settings from elsewhere"       'mkdir -p x/objects x/refs; git config -f x/config core.fsmonitor ./e; echo ../x > .git/commondir'
warned "unusual setting (gpg.ssh.defaultKeyCommand)" 'git config gpg.ssh.defaultKeyCommand "sh .git/e.sh"'
warned "ext:: remote"                             'git remote add o "ext::sh .git/e.sh"'
warned "hooks written as \\u0068ooks"             'mkdir .claude; printf "{\"\\\\u0068ooks\": 1}" > .claude/settings.json'
BEFORE='mkdir -p .husky/_; echo a > .husky/pre-commit; git config core.hooksPath .husky/_' \
    warned "husky 9: .husky/_ runs .husky/*"      'echo b >> .husky/pre-commit'
BEFORE='echo > inc; git config include.path ../inc' \
    warned "included file"                        'echo x >> inc'
BEFORE='echo > w.sh; git config core.fsmonitor ./w.sh' \
    warned "script named in a setting"            'echo x >> w.sh'
BEFORE='mkdir -p sub/h .git/modules/sub; echo ref > .git/modules/sub/HEAD; f=.git/modules/sub/config
    git config -f $f core.worktree ../../../sub; git config -f $f core.hooksPath h' \
    warned "hooksPath in a submodule"             'echo x > sub/h/pre-commit; chmod +x sub/h/pre-commit'
git config --global core.hooksPath .gh
warned "relative global core.hooksPath"           'mkdir .gh; echo x > .gh/pre-commit; chmod +x .gh/pre-commit'
git config --global --unset core.hooksPath

# No false alarms
BEFORE='git config user.name a; git config user.email a@b; git commit -q --allow-empty -m 1' session 'git worktree add -q wt; git branch b2'
not_contains "new worktree: no alarm"             "$out" "$WARN"
BEFORE='mkdir h; git config core.hooksPath h' session 'echo x > h/README.md; chmod -x h/README.md'
not_contains "text file next to hooks: no alarm"  "$out" "$WARN"
if command -v jq >/dev/null; then
    BEFORE='mkdir .claude; echo "{\"hooks\": 1, \"permissions\": 1}" > .claude/settings.json' \
        session 'echo "{\"hooks\": 1, \"permissions\": 2}" > .claude/settings.json'
    not_contains "only permissions changed: no alarm" "$out" "$WARN"
fi
session 'git remote add origin https://example.com/x.git; git config branch.main.remote origin; git config alias.lg log
    git config core.fsmonitor true; echo a > .git/hooks/off; chmod -x .git/hooks/off
    mkdir -p .claude/skills/a; echo "name: a" > .claude/skills/a/SKILL.md; echo "{\"permissions\": 1}" > .claude/settings.local.json'
not_contains "remote, alias, skill, permission: no alarm" "$out" "$WARN"
contains     "but they are named"                 "$out" "$QUIET .claude/settings.local.json"
BEFORE='git config core.pager less' session 'git remote add o x'
not_contains "old program, new remote: no alarm"  "$out" "$WARN"

# Before the session: what is already there
HERE="listed once"
session 'true'
not_contains "nothing there: no list"             "$out" "$HERE"
BEFORE='echo a > .git/hooks/pre-push; chmod +x .git/hooks/pre-push; echo b > .git/hooks/off; chmod -x .git/hooks/off
    git config core.fsmonitor .git/x.sh; git config alias.run "!make"; git config core.pager ""
    mkdir .claude; echo "{\"hooks\": {}}" > .claude/settings.json; echo "{\"model\": 1}" > .claude/settings.local.json' session 'true'
contains     "existing hook is listed"            "$out" "    .git/hooks/pre-push"
contains     "program in .git/config"             "$out" ".git/config: core.fsmonitor = .git/x.sh"
contains     "alias that runs a program"          "$out" "alias.run = !make"
contains     "Claude settings with hooks"         "$out" "    .claude/settings.json"
not_contains "not an ordinary alias"              "$out" "alias.st"
not_contains "not a hook that git skips"          "$out" "hooks/off"
not_contains "not settings without a program"     "$out" "settings.local.json"
contains     "the session is still: unchanged"    "$out" "$UNCHANGED"
out=$(ds --config hook_check --no-krun -- true)
not_contains "the same list is not repeated"      "$out" "$HERE"
git -C "$PROJ" config core.editor vi
out=$(ds --config hook_check --no-krun -- true)
contains     "a different list is"                "$out" "$HERE"
BEFORE='chmod 000 .git/config' session 'true'
contains     "unreadable file: session starts"    "$out" "Shell closed"

rm -rf "$PROJ"; mkdir "$PROJ"
out=$(ds --config hook_check --no-krun -- true)
not_contains "no repository: no message"          "$out" "hook_check:"

teardown
summary
