#!/bin/bash
# Syntax and lint of dev-sandbox.sh
source "$(dirname "$0")/lib.sh"

check "bash -n dev-sandbox.sh" bash -n "$SCRIPT"

if command -v shellcheck >/dev/null; then
    out=$(shellcheck -S warning "$SCRIPT" 2>&1)
    if [ -z "$out" ]; then pass "shellcheck: no warnings"; else fail "shellcheck: warnings" "$(echo "$out" | head -5)"; fi
else
    echo "  - shellcheck not installed, skipped"
fi

summary
