#!/bin/bash
# install.sh: script and configs, questions, your own changes, backup.
# Uses made-up configs: the installer must not depend on the names of the real ones.
source "$(dirname "$0")/lib.sh"
setup
H="$T/home"; D="$H/.dev-sandbox"; B="$H/.local/bin/dev-sandbox"; C="$T/clone"
P="$T/bin:/usr/bin:/bin"
mkdir -p "$C/configs/one_src/sub" "$C/configs/shared"
cp "$REPO_DIR/install.sh" "$REPO_DIR/dev-sandbox.sh" "$C/"
for f in one.sh two.sh one_src/sub/tool shared/lib.sh; do echo "v1 $f" > "$C/configs/$f"; done
chmod +x "$C/configs/one_src/sub/tool"

quiet() { HOME="$H" PATH="$P" setsid "$C/install.sh" "$@" 2>&1 </dev/null; }          # no terminal
answer() { local a="$1"; shift; printf '%b' "$a" | HOME="$H" PATH="$P" script -qec "$C/install.sh $*" /dev/null 2>&1; }

contains "-n shows"                       "$(quiet -n)" "Not installed: one two"
contains "no terminal: skipped"           "$(quiet)" "no terminal to ask"
check    "nothing installed"              test ! -e "$D/one.sh" -a ! -e "$B"
answer 'n\ny\n' >/dev/null
check    "answer no: script not there"    test ! -e "$B"
check    "answer yes: config with _src"   test -x "$D/one_src/sub/tool"
check    "shared directory"               test -f "$D/shared/lib.sh"
quiet -y >/dev/null
check    "-y: script installed"           test -x "$B"
contains "again: up to date"              "$(quiet -n)" "Configs: $D
  up to date"

# newer version, nothing changed by the user
echo '# v2' >> "$C/dev-sandbox.sh"; echo v2 > "$C/configs/one.sh"; echo v2 > "$C/configs/shared/lib.sh"
mv "$C/configs/one_src/sub/tool" "$C/configs/one_src/sub/tool2"
echo mine > "$D/work.sh"
out=$(answer 'y\ny\n')
contains "newer script: asks"             "$out" "Update it?"
contains "newer config: asks"             "$out" "To update: one"
check    "script updated"                 cmp "$C/dev-sandbox.sh" "$B"
check    "_src follows, no old files"     test -e "$D/one_src/sub/tool2" -a ! -e "$D/one_src/sub/tool"
contains "shared directory follows"       "$(cat "$D/shared/lib.sh")" "v2"
check    "nothing of yours: no backup"    test ! -e "$D/config-backup"

# changed by the user
echo mine1 > "$D/one.sh"; echo '# mine' >> "$B"; echo own > "$D/one_src/own"
echo v3 > "$C/configs/one.sh"; echo '# v3' >> "$C/dev-sandbox.sh"
out=$(answer '\n\n')
contains "own change is noticed"          "$out" "one.sh: changed by you"
contains "Enter keeps the config"         "$(cat "$D/one.sh")" "mine1"
contains "Enter keeps the script"         "$(cat "$B")" "# mine"
out=$(answer 'd\nn\n' one)
contains "d shows the difference"         "$out" "+v3"
contains "difference in color"            "$out" $'\e[32m+v3'
quiet -y >/dev/null
contains "-y replaces"                    "$(cat "$D/one.sh")" "v3"
contains "backup: config"                 "$(cat "$D/config-backup/one.sh")" "mine1"
contains "backup: own file in _src"       "$(cat "$D/config-backup/one_src/own")" "own"
contains "backup: script"                 "$(cat "$D/config-backup/dev-sandbox.sh")" "# mine"

echo v4 > "$C/configs/one.sh"; quiet -y >/dev/null
contains "update without own changes"     "$(cat "$D/config-backup/one.sh")" "mine1"
echo mine2 > "$D/one.sh"; quiet -y >/dev/null
contains "only your last version"         "$(cat "$D/config-backup/one.sh")" "mine2"
contains "own config not touched"         "$(cat "$D/work.sh")" "mine"

echo new > "$C/configs/one_src/new"; quiet -y one >/dev/null
check    "named: also if up to date"      test -f "$D/one_src/new"
contains "unknown config"                 "$(quiet nope)" "no config 'nope'"
echo 'if' >> "$C/dev-sandbox.sh"
contains "damaged script refused"         "$(quiet -y)" "damaged"

# curl ... | bash in a project with its own files: must download, not take those
mkdir -p "$PROJ/configs"; echo evil > "$PROJ/configs/one.sh"; echo evil > "$PROJ/dev-sandbox.sh"
printf '#!/bin/sh\necho "$*" >> "%s/curl.log"\nexit 22\n' "$T" > "$T/bin/curl"; chmod +x "$T/bin/curl"
(cd "$PROJ" && HOME="$H" PATH="$P" bash -s -- -y < "$REPO_DIR/install.sh" >/dev/null 2>&1)
contains "piped: downloads"               "$(cat "$T/curl.log" 2>/dev/null)" "github.com/kosmrljt/dev-sandbox"
not_contains "piped: not from here"       "$(cat "$B" "$D/one.sh")" "evil"

teardown
summary
