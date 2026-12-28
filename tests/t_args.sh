#!/bin/bash
# Mistakes on the command line or in a profile are refused, not silently ignored
source "$(dirname "$0")/lib.sh"
setup

# arguments after a command ("clean --purge -p agy" must not purge claude)
for a in "clean --purge -p agy" "clean -p agy --purge" "build -p agy" "build -f agy" "build --help" \
         "status -p agy" "info agy" "ls x" "profiles x" "exec -p agy"; do
    read -ra words <<< "$a"
    refused "$a" "Options go before the command" "${words[@]}"
done
contains "help still works" "$(ds help)" "Syntax:"

# typos in a profile
for v in NET_MODE=lokced USE_KRUN=True RUN_PRIVOXY=yes; do
    echo "PROFILE_claude_$v" > "$T/home/.dev-sandbox/typo.sh"
    refused "profile $v refused" "Invalid ${v%%=*}" --config typo -- true
done
for v in NET_MODE=locked USE_KRUN=false RUN_PRIVOXY=true; do
    echo "PROFILE_claude_$v" > "$T/home/.dev-sandbox/good.sh"
    started "profile $v accepted" --config good -- true
done

# --allow format
for a in https://github.com https://github.com:443 github.com '*.github.com:443' --no-krun \
         a.b:0 a.b:70000 a.b:90-80 a.b:x a.b:443,evil a.b:443/x; do
    refused "--allow $a refused" "Invalid --allow" --allow "$a" -- true
done
for a in github.com:443 10.0.0.1:22 :443 443 a.b:8000-8010 a.b:443,c.d:80; do
    started "--allow $a accepted" --allow "$a" -- true
    contains "--allow $a: firewall on" "$(podman_run_args)" "SANDBOX_FIREWALL=filtered"
done
refused "--net open --allow refused" "mutually exclusive" --net open --allow a.b:443 -- true
started "--net open --proxy accepted" --net open --proxy 1080 -- true
contains "--allow-dns with an open network warns" "$(ds --allow-dns -- true)" "has no effect"

teardown
summary
