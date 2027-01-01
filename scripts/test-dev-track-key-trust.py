#!/usr/bin/env python3
"""Regression checks for dev-track repository key trust (BOS-177).

A dev or beta track adds [breadway-dev] / [breadway-beta], signed by the
Breadway test key (784821D1E0558F0195C55E3354897ACC6428255C). That key is
trusted only when a test-track repo is configured; stable builds keep
trusting only the stable [breadway] key.

Pins:
1. The test public key is baked into the ISO and is public-only.
2. build-local.sh trusts it only in the non-stable track branch.
3. customize_airootfs.sh and finish.sh trust it only for dev/beta repos.

Run from the repository root:
    python3 scripts/test-dev-track-key-trust.py
"""

from __future__ import annotations

import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

TEST_FPR = "784821D1E0558F0195C55E3354897ACC6428255C"
GUARD = "grep -Eq '^\\[breadway-(dev|beta)\\]' /etc/pacman.conf"
KEY = ROOT / "iso/airootfs/etc/pacman.d/breadway-test-repo.asc"
BUILD_LOCAL = ROOT / "build-local.sh"
CUSTOMIZE = ROOT / "iso/airootfs/root/customize_airootfs.sh"
FINISH = ROOT / "installer/crates/engine/src/finish.sh"


def failures() -> list[str]:
    problems: list[str] = []

    if not KEY.is_file():
        problems.append(f"{KEY.relative_to(ROOT)}: missing")
    else:
        armored = KEY.read_text(encoding="utf-8")
        if "BEGIN PGP PUBLIC KEY BLOCK" not in armored:
            problems.append(f"{KEY.relative_to(ROOT)}: not an armored public key")
        if "PRIVATE KEY" in armored:
            problems.append(f"{KEY.relative_to(ROOT)}: contains private key material")
        if shutil.which("gpg"):
            result = subprocess.run(
                [
                    "gpg",
                    "--batch",
                    "--with-colons",
                    "--import-options",
                    "show-only",
                    "--import",
                    str(KEY),
                ],
                capture_output=True,
                text=True,
            )
            fingerprints = [
                line.split(":")[9]
                for line in result.stdout.splitlines()
                if line.startswith("fpr:")
            ]
            if result.returncode != 0:
                problems.append(f"{KEY.relative_to(ROOT)}: gpg cannot parse key")
            elif TEST_FPR not in fingerprints:
                problems.append(
                    f"{KEY.relative_to(ROOT)}: fingerprint is not {TEST_FPR}"
                )
        else:
            problems.append(
                "gpg is unavailable; cannot verify the test key fingerprint"
            )

    build = BUILD_LOCAL.read_text(encoding="utf-8")
    track_guard = 'if [[ "$BAKERY_TRACK" != stable ]]; then'
    add_line = 'pacman-key --config "$STAGE/pacman.conf" --add "$BREADWAY_TEST_KEY_SRC"'
    sign_line = (
        'pacman-key --config "$STAGE/pacman.conf" --lsign-key "$BREADWAY_TEST_KEY_FPR"'
    )
    guard_at = build.find(track_guard)
    add_at = build.find(add_line)
    sign_at = build.find(sign_line)
    if guard_at < 0 or add_at < 0 or sign_at < 0:
        problems.append(
            "build-local.sh: missing test key trust in the non-stable track branch"
        )
    elif not (guard_at < add_at and guard_at < sign_at):
        problems.append(
            "build-local.sh: test key trust is not inside the non-stable track branch"
        )
    elif build.count(sign_line) != 1:
        problems.append("build-local.sh: test key must be signed in exactly one place")

    customize = CUSTOMIZE.read_text(encoding="utf-8")
    c_guard = customize.find(GUARD)
    c_add = customize.find('pacman-key --add "$TEST_KEY_FILE"')
    c_sign = customize.find('pacman-key --lsign-key "$BREADWAY_TEST_KEY_FPR"')
    if c_guard < 0:
        problems.append(
            "customize_airootfs.sh: missing dev/beta guard for test key trust"
        )
    if c_add < 0 or c_sign < 0 or "$TEST_KEY_FILE" not in customize:
        problems.append("customize_airootfs.sh: missing test key add/sign")
    if c_guard >= 0 and (c_add < c_guard or c_sign < c_guard):
        problems.append(
            "customize_airootfs.sh: test key trust is not inside the dev/beta guard"
        )

    finish = FINISH.read_text(encoding="utf-8")
    f_guard = finish.find(GUARD)
    f_add = finish.find("pacman-key --add /etc/pacman.d/breadway-test-repo.asc")
    f_sign = finish.find(f"pacman-key --lsign-key {TEST_FPR}")
    if f_guard < 0:
        problems.append("finish.sh: missing dev/beta guard for test key trust")
    if f_add < 0 or f_sign < 0:
        problems.append("finish.sh: missing test key trust in installed target")
    if f_guard >= 0 and (f_add < f_guard or f_sign < f_guard):
        problems.append("finish.sh: test key trust is not inside the dev/beta guard")

    return problems


def main() -> int:
    problems = failures()
    for problem in problems:
        print(f"FAIL: {problem}", file=sys.stderr)
    if problems:
        return 1
    print("PASS: test-track key is baked and trusted only for dev/beta repos")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
