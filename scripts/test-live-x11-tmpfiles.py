#!/usr/bin/env python3
"""Regression checks for X11 session socket directory tmpfiles rules (BOS-131).

systemd's stock /usr/lib/tmpfiles.d/x11.conf cleans /tmp/.X11-unix and its
sibling session socket directories by age (1h). A live Xwayland socket keeps
its creation mtime while listening, so a daily systemd-tmpfiles --clean run
unlinks the live socket on a session older than 1h and new X11 clients fail
with ENOENT until Xwayland restarts.

Pins:
1. The image overrides stock x11.conf by same basename in /etc/tmpfiles.d.
2. Every session socket directory is created with mode 1777 root:root and no
   cleanup age, while boot-only lock rules remain.
3. Calamares post-install keeps the override on installed systems (unpackfs
   copies airootfs, so it must not be in the live-only removals).
4. If systemd-tmpfiles is installed, cat-config confirms /etc wins over
   /usr/lib, --clean keeps sockets, and --remove --boot still removes stale
   sockets and locks.

Run from the repository root:
    python3 scripts/test-live-x11-tmpfiles.py
"""

from __future__ import annotations

import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

OVERRIDE = ROOT / "iso/airootfs/etc/tmpfiles.d/x11.conf"
POST_INSTALL = ROOT / "iso/airootfs/etc/calamares/post-install.sh"
OVERRIDE_PATH = "/etc/tmpfiles.d/x11.conf"

NESTED_HARNESSES = (
    ROOT / "scripts/test-nested-headless.sh",
    ROOT / "scripts/test-window-float-headless.sh",
)

SOCKET_DIRS = (
    "/tmp/.X11-unix",
    "/tmp/.ICE-unix",
    "/tmp/.XIM-unix",
    "/tmp/.font-unix",
)

STOCK_X11_CONF = """\
D /tmp/.X11-unix 1777 root root 1h
D /tmp/.ICE-unix 1777 root root 1h
D /tmp/.XIM-unix 1777 root root 1h
D /tmp/.font-unix 1777 root root 1h
r! /tmp/.X[0-9]*-lock
x /tmp/.X[0-9]*-lock
"""


def active_lines(text: str) -> list[list[str]]:
    lines: list[list[str]] = []
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        lines.append(line.split())
    return lines


def check_config(text: str) -> list[str]:
    problems: list[str] = []
    entries = active_lines(text)
    by_path: dict[str, list[list[str]]] = {}
    for fields in entries:
        if len(fields) >= 2:
            by_path.setdefault(fields[1], []).append(fields)

    for directory in SOCKET_DIRS:
        rules = by_path.get(directory, [])
        if not rules:
            problems.append(f"{OVERRIDE.relative_to(ROOT)}: no entry for {directory}")
            continue
        for fields in rules:
            if len(fields) < 5:
                problems.append(
                    f"{OVERRIDE.relative_to(ROOT)}: malformed entry for {directory}: "
                    + " ".join(fields)
                )
                continue
            kind, _, mode, user, group = fields[:5]
            age = fields[5] if len(fields) > 5 else "-"
            if kind != "D":
                problems.append(
                    f"{OVERRIDE.relative_to(ROOT)}: {directory} uses type {kind!r}, "
                    "expected D to keep boot removal"
                )
            if (mode, user, group) != ("1777", "root", "root"):
                problems.append(
                    f"{OVERRIDE.relative_to(ROOT)}: {directory} has "
                    f"mode/user/group {mode}/{user}/{group}, expected 1777/root/root"
                )
            if age != "-":
                problems.append(
                    f"{OVERRIDE.relative_to(ROOT)}: {directory} has cleanup age "
                    f"{age!r}; a live socket would be unlinked after that age"
                )

    lock_rules = {tuple(fields[:2]) for fields in entries}
    if ("r!", "/tmp/.X[0-9]*-lock") not in lock_rules:
        problems.append(
            f"{OVERRIDE.relative_to(ROOT)}: missing boot removal "
            "'r! /tmp/.X[0-9]*-lock'"
        )
    if ("x", "/tmp/.X[0-9]*-lock") not in lock_rules:
        problems.append(
            f"{OVERRIDE.relative_to(ROOT)}: missing lock exclusion "
            "'x /tmp/.X[0-9]*-lock'"
        )
    return problems


def check_scope(problems: list[str]) -> None:
    if POST_INSTALL.is_file():
        text = POST_INSTALL.read_text(encoding="utf-8")
        if re.search(rf"rm\s+-f\s+{re.escape(OVERRIDE_PATH)}\b", text):
            problems.append(
                f"{POST_INSTALL.relative_to(ROOT)}: removes {OVERRIDE_PATH}; installed "
                "systems would regain the stock 1h socket cleanup"
            )
    for harness in NESTED_HARNESSES:
        if not harness.is_file():
            problems.append(f"{harness.relative_to(ROOT)}: missing")
            continue
        text = harness.read_text(encoding="utf-8")
        if not re.search(r"xwayland\s*=\s*\{\s*enabled\s*=\s*false\s*\}", text):
            problems.append(
                f"{harness.relative_to(ROOT)}: nested Hyprland does not disable "
                "Xwayland; its exit can unlink the live /tmp/.X11-unix/X0 socket"
            )


def check_systemd(tmp: Path, text: str) -> list[str]:
    if not shutil.which("systemd-tmpfiles"):
        print("SKIP: systemd-tmpfiles not installed; static config checks only")
        return []

    problems: list[str] = []
    vendor = tmp / "usr/lib/tmpfiles.d/x11.conf"
    vendor.parent.mkdir(parents=True)
    vendor.write_text(STOCK_X11_CONF, encoding="utf-8")
    etc = tmp / "etc/tmpfiles.d/x11.conf"
    etc.parent.mkdir(parents=True)
    etc.write_text(text, encoding="utf-8")

    cat = subprocess.run(
        ["systemd-tmpfiles", "--root", str(tmp), "--cat-config"],
        capture_output=True,
        text=True,
    )
    if cat.returncode != 0:
        problems.append(
            f"systemd-tmpfiles --cat-config failed rc={cat.returncode}: {cat.stderr}"
        )
        return problems
    if str(etc) not in cat.stdout:
        problems.append(
            "systemd-tmpfiles --cat-config did not include the /etc override"
        )
    active_cat = [
        line.strip()
        for line in cat.stdout.splitlines()
        if line.strip() and not line.strip().startswith("#")
    ]
    if "D /tmp/.X11-unix 1777 root root 1h" in active_cat:
        problems.append(
            "systemd-tmpfiles --cat-config still includes stock 1h .X11-unix rule"
        )
    if "D /tmp/.X11-unix 1777 root root -" not in active_cat:
        problems.append(
            "systemd-tmpfiles --cat-config missing overridden .X11-unix rule"
        )

    for directory in SOCKET_DIRS:
        target = tmp / directory.lstrip("/")
        target.mkdir(parents=True, exist_ok=True)
        (target / "socket").write_text("", encoding="utf-8")
    lock = tmp / "tmp/.X0-lock"
    lock.write_text("1234\n", encoding="utf-8")

    clean = subprocess.run(
        ["systemd-tmpfiles", "--root", str(tmp), "--clean"],
        capture_output=True,
        text=True,
    )
    if clean.returncode != 0:
        problems.append(
            f"systemd-tmpfiles --clean failed rc={clean.returncode}: {clean.stderr}"
        )
    for directory in SOCKET_DIRS:
        if not (tmp / directory.lstrip("/") / "socket").exists():
            problems.append(
                f"systemd-tmpfiles --clean removed {directory}/socket under the override"
            )

    boot_remove = subprocess.run(
        ["systemd-tmpfiles", "--root", str(tmp), "--remove", "--boot"],
        capture_output=True,
        text=True,
    )
    if boot_remove.returncode != 0:
        problems.append(
            "systemd-tmpfiles --remove --boot failed "
            f"rc={boot_remove.returncode}: {boot_remove.stderr}"
        )
    for directory in SOCKET_DIRS:
        if (tmp / directory.lstrip("/") / "socket").exists():
            problems.append(
                f"systemd-tmpfiles --remove --boot kept stale {directory}/socket"
            )
        if not (tmp / directory.lstrip("/")).is_dir():
            problems.append(f"systemd-tmpfiles --remove --boot removed {directory}")
    if lock.exists():
        problems.append("systemd-tmpfiles --remove --boot kept stale /tmp/.X0-lock")
    return problems


def failures() -> list[str]:
    problems: list[str] = []
    if not OVERRIDE.is_file():
        problems.append(f"{OVERRIDE.relative_to(ROOT)}: missing")
        return problems
    text = OVERRIDE.read_text(encoding="utf-8")
    problems.extend(check_config(text))
    check_scope(problems)
    if not problems:
        with tempfile.TemporaryDirectory(prefix="bos-x11-tmpfiles.") as tmp:
            problems.extend(check_systemd(Path(tmp), text))
    return problems


def main() -> int:
    problems = failures()
    for problem in problems:
        print(f"FAIL: {problem}", file=sys.stderr)
    if problems:
        return 1
    print(
        "PASS: x11 tmpfiles override keeps live session socket dirs out of "
        "age cleanup while preserving boot removal"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
