#!/bin/bash
# start: user, project, isolation from the host, what survives a restart
source "$(dirname "$0")/lib.sh"

# One file in the project (visible in the sandbox) and one next to it (hidden)
echo "from host" > "$PROJ/host.txt"
echo "secret"    > "$DSTEST_DIR/outside.txt"
export DSTEST_SECRET=s3cret

step "Start a sandbox and look around in it"
out=$(inside --env DSTEST_SECRET --env OUTSIDE="$DSTEST_DIR/outside.txt" --env HOST_HOME="$HOME" << 'EOF'
echo "user=$(id -un)"
echo "homes=$(ls /home | xargs)"
echo "kernel=$(uname -r)"

# project files, both directions
echo "host.txt=$(cat host.txt)"
echo "from sandbox" > sandbox.txt

# files of the host
[ -e "$OUTSIDE" ] && echo "outside=visible" || echo "outside=hidden"
[ "$HOST_HOME" != /home/dev ] && [ -d "$HOST_HOME" ] && echo "hosthome=visible" || echo "hosthome=hidden"

# environment and rights
echo "secret=$DSTEST_SECRET"
echo "gitconfig=$(bash -lc 'echo $GIT_CONFIG_GLOBAL')"
sudo -n true 2>/dev/null && echo "sudo=open" || echo "sudo=password"

# for step 2: one file in the volume, one outside
echo keep > ~/.local/etc/marker
echo lost > ~/marker
exit 7
EOF
); rc=$?
check    "exit status of the command comes back"  test "$rc" -eq 7
contains "runs as dev"                            "$out" "user=dev"
contains "project files are visible"              "$out" "host.txt=from host"
check    "files from the sandbox are on the host" grep -q "from sandbox" "$PROJ/sandbox.txt"
check    "… and belong to you"                    test -O "$PROJ/sandbox.txt"
contains "only dev in /home"                      "$out" "homes=dev"
contains "files outside the project are hidden"   "$out" "outside=hidden"
contains "your home directory is hidden"          "$out" "hosthome=hidden"
contains "--env KEY arrives"                      "$out" "secret=s3cret"
contains "login shells get the sandbox settings"  "$out" "gitconfig=/home/dev/.local/etc/gitconfig"
contains "sudo needs a password"                  "$out" "sudo=password"
if [ "$DSTEST_KRUN" = true ]; then
    not_contains "krun: own kernel"               "$out" "kernel=$(uname -r)"
else
    contains "container: kernel of the host"      "$out" "kernel=$(uname -r)"
fi

step "Start again: ~/.local is a volume and stays, the rest of the home is new"
out=$(inside << 'EOF'
echo "local=$(cat ~/.local/etc/marker)"
[ -e ~/marker ] && echo "home=kept" || echo "home=fresh"
EOF
)
contains "file in .local is still there"          "$out" "local=keep"
contains "file outside the volume is gone"        "$out" "home=fresh"

echo; summary
