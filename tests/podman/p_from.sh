#!/bin/bash
# FROM: two profiles with one image, own volumes and one shared volume
source "$(dirname "$0")/lib.sh"
cat > "$DSTEST_DIR/two.sh" << 'EOF'
PROFILE_dstesta_FROM=dstest
PROFILE_dstesta_VOLUMES=(.config .cache@dstestshared)
PROFILE_dstestb_FROM=dstest
PROFILE_dstestb_VOLUMES=(.config .cache@dstestshared)
ALL_PROFILES+=(dstesta dstestb)
EOF
a() { inside --config "$DSTEST_DIR/two.sh" -p dstesta; }
b() { inside --config "$DSTEST_DIR/two.sh" -p dstestb; }

step "Two profiles, one image: own and shared volumes"
out=$(a <<< 'for d in config cache local; do echo a > ~/.$d/from-a; done')
contains "a new shared volume is reported"        "$out" "New shared volume: dstestshared-sandbox-cache"
out=$(b <<< 'for d in config cache local; do [ -e ~/.$d/from-a ] && echo "$d=seen" || echo "$d=own"; done; touch ~/.cache/b && echo "cache=writable"')
not_contains "… only the first time"              "$out" "New shared volume"
contains "image of the other profile"             "$out" "dstest-sandbox-image (from dstest)"
contains ".config is separate"                    "$out" "config=own"
contains ".local is separate"                     "$out" "local=own"
contains ".cache is shared"                       "$out" "cache=seen"
contains "… and writable"                         "$out" "cache=writable"
check    "no second image"                        test "$(pm images -q dstestb-sandbox-image | wc -l)" -eq 0

step "Shared .local: programs yes, history and git config no"
sed 's/^PROFILE_dstesta_VOL.*/PROFILE_dstesta_VOLUMES=(.config .local@dstest)/' "$DSTEST_DIR/two.sh" > "$DSTEST_DIR/loc.sh"
HIST='[ -n "$PS1" ]; . /etc/profile.d/zz-sandbox.sh; echo "git=${GIT_CONFIG_GLOBAL##*/} hist=${HISTFILE##*/}"; cat "$HISTFILE"; echo "used-by-$SANDBOX_PROFILE" >> "$HISTFILE"; ls ~/.local/bin'
echo "$HIST" > "$PROJ/hist.sh"
ds -- bash -ic 'echo > ~/.local/bin/tool; . ./hist.sh' > /dev/null
out=$(ds --config "$DSTEST_DIR/loc.sh" -p dstesta -- bash -ic '. ./hist.sh')
contains     "program of the other profile"       "$out" "tool"
contains     "own names"                          "$out" "git=gitconfig-dstesta hist=.bash_history-dstesta"
not_contains "history of the other one not used"  "$out" "used-by-dstest"
out=$(ds --config "$DSTEST_DIR/loc.sh" -p dstesta -- bash -ic '. ./hist.sh')
contains     "own history is kept"                "$out" "used-by-dstesta"
out=$(ds -- bash -ic '. ./hist.sh')
contains     "the owner keeps the usual names"    "$out" "git=gitconfig hist=.bash_history"
not_contains "… and its own history"              "$out" "used-by-dstesta"

step "While one of them runs"
session_start --config "$DSTEST_DIR/two.sh" -p dstesta
out=$(ds --config "$DSTEST_DIR/two.sh" -p dstesta exec bash -c 'echo "in=$SANDBOX_PROFILE"')
if [ "$DSTEST_KRUN" = true ]; then
    # exec needs SSH with krun; the message shows that the right sandbox was found
    contains "exec -p finds that profile (krun: needs SSH)" "$out" "was started without SSH"
else
    contains "exec -p enters that profile"        "$out" "in=dstesta"
fi
out=$(ds --config "$DSTEST_DIR/two.sh" -p dstestb exec true); rc=$?
check    "exec -p of the other one is refused"    test "$rc" -ne 0
contains "ls shows the profile"                   "$(ds ls)" "dstesta-proj"
out=$(ds clean --purge)
contains "clean of the image's profile is refused" "$out" "is in use"
check    "… and nothing is removed"               test -f "$DSTEST_DIR/build/dstest/Dockerfile"
session_stop
pm run -d --rm --name dstest-user -v dstest-sandbox-local:/x --entrypoint sleep dstest-base 60 > /dev/null
out=$(ds clean --purge)
contains "purge is refused while a volume is used" "$out" "close first: dstest-user"
check    "… and the image is kept"                pm image exists dstest-sandbox-image
pm rm -f -t 0 dstest-user > /dev/null

step "clean --purge"
ds --config "$DSTEST_DIR/two.sh" -p dstesta clean --purge > /dev/null
check    "own volume removed"                     test -z "$(pm volume ls -q --filter name=dstesta-sandbox)"
check    "shared volume kept"                     pm volume exists dstestshared-sandbox-cache
check    "image kept"                             pm image exists dstest-sandbox-image
ds --config "$DSTEST_DIR/two.sh" -p dstestb clean --purge > /dev/null
pm volume rm dstestshared-sandbox-cache > /dev/null
summary
