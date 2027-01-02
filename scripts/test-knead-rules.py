#!/usr/bin/env python3
"""Check the skel Knead window rules and the live installer rule merge."""

import json
import pathlib
import re
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
RULES = ROOT / "iso/airootfs/etc/skel/.config/knead/rules.json"
LIVE_SETUP = ROOT / "iso/airootfs/usr/local/bin/bos-live-setup"


def fail(message: str) -> None:
    print(f"FAIL: {message}")
    sys.exit(1)


def find(rules: list, app: str) -> dict:
    for rule in rules:
        if "app" in rule and re.fullmatch(rule["app"], app):
            return rule
    fail(f"no rule matches {app}")
    return {}


rules = json.loads(RULES.read_text())
if not isinstance(rules, list):
    fail("rules.json is not a list")

breadhelp = find(rules, "com.breadway.breadhelp")
if breadhelp.get("float") is not True or breadhelp.get("size") != [1040, 680]:
    fail("breadhelp is not a 1040x680 floating window")
if breadhelp.get("pin") is not True or breadhelp.get("border_size") != 0:
    fail("breadhelp lost its pinned, borderless setup")

picker = find(rules, "breadbin-picker")
if picker.get("float") is not True or picker.get("size") != [1000, 660]:
    fail("breadbin-picker is not a 1000x660 floating window")

network = find(rules, "bos-netsetup")
if network.get("float") is not True or network.get("size") != [700, 560]:
    fail("bos-netsetup is not a 700x560 floating window")

script = LIVE_SETUP.read_text()
start = script.index("python3 - ")
start = script.index("<<'PY'\n", start) + len("<<'PY'\n")
end = script.index("\nPY\n", start)
snippet = script[start:end]

with tempfile.TemporaryDirectory() as tmp:
    hypr = pathlib.Path(tmp) / "hypr"
    hypr.mkdir()
    (hypr / "autostart.json").write_text('{"extra": []}\n')
    (hypr / "binds.json").write_text('{"bindings": []}\n')
    knead = pathlib.Path(tmp) / "knead"
    knead.mkdir()
    (knead / "rules.json").write_text(RULES.read_text())
    subprocess.run([sys.executable, "-c", snippet, str(hypr)], check=True)
    merged = json.loads((knead / "rules.json").read_text())
    installer = find(merged, "com.breadway.installer")
    if installer.get("float") is not True or installer.get("size") != [980, 700]:
        fail("the live installer rule was not added")
    find(merged, "com.breadway.breadhelp")

print("PASS: skel Knead window rules and the live installer rule merge")
