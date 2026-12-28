#!/bin/bash
# clean and clean --purge: what is removed and what stays
source "$(dirname "$0")/lib.sh"

# exists KIND NAME / missing KIND NAME   (KIND: image, volume)
exists()  { pm "$1" exists "$2"; }
missing() { ! pm "$1" exists "$2"; }

# A volume of another profile, it must survive
OTHER=dstestother-sandbox-local
trap 'pm volume rm "$OTHER" >/dev/null 2>&1' EXIT
pm volume create "$OTHER" >/dev/null

step "clean --purge while a sandbox is running: refused"
session_start || { summary; exit 1; }
out=$(ds clean --purge); rc=$?
check    "stops with an error"                    test "$rc" -ne 0
contains "says why"                               "$out" "in use"
check    "image is still there"                   exists image dstest-sandbox-image
session_stop

step "clean: removes the image, keeps the data"
ds clean >/dev/null
check    "profile image removed"                  missing image dstest-sandbox-image
check    "build files removed"                    test ! -e "$DSTEST_DIR/build/dstest"
check    "volumes kept"                           exists volume dstest-sandbox-local

step "clean --purge: also removes the volumes of this profile"
out=$(ds clean --purge); rc=$?
check    "succeeds"                               test "$rc" -eq 0
check    "volumes removed"                        missing volume dstest-sandbox-local
check    "all of them"                            test -z "$(pm volume ls -q | grep '^dstest-sandbox-')"
check    "volume of another profile kept"         exists volume "$OTHER"
check    "base image kept"                        exists image dstest-base

echo; summary
