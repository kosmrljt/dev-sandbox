#!/usr/bin/env bash
# check-versions.sh — pinned versions of datalab and the newest ones. Changes nothing.
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
python3 - <<'PY'
import json, re, urllib.request

def get(url):
    with urllib.request.urlopen(url, timeout=15) as r:
        return json.load(r)

pins = re.findall(r"^([A-Za-z0-9_.-]+)==([^\s#]+)", open("requirements.txt").read(), re.M)
names = {"SERENA": "serena-agent"}
for key, version in re.findall(r'^([A-Z_]+)_VER="([^"]+)"', open("versions.env").read(), re.M):
    pins.append((names.get(key, key.lower().replace("_", "-")), version))

for name, pinned in pins:
    try:
        if name == "chrome-devtools-mcp":
            newest, date = get(f"https://registry.npmjs.org/{name}/latest")["version"], ""
        else:
            d = get(f"https://pypi.org/pypi/{name}/json")
            newest, date = d["info"]["version"], d["urls"][0]["upload_time"][:10]
    except Exception as e:
        print(f"  {name:26} {pinned:12} cannot check: {e}")
        continue
    if newest == pinned:
        print(f"  {name:26} {pinned:12} ok")
    else:
        print(f"* {name:26} {pinned:12} -> {newest}  {date}")
PY
