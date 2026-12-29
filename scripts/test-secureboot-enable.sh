#!/usr/bin/env bash
# Hermetic test for bos-secureboot-enable + wiring guards.
#
# No root, no real firmware: a stub `sbctl` on PATH answers status from a
# JSON fixture, records every call, enforces the real rules that matter
# (enroll-keys needs Setup Mode and existing keys), and tracks sign -s
# targets so `verify` behaves like the real thing. A stub `sudo` just
# execs, so the helper's privilege re-exec path is exercised too.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HELPER="$ROOT/iso/airootfs/usr/local/bin/bos-secureboot-enable"

pass=0 fail=0
ok()  { printf 'PASS %s\n' "$1"; pass=$((pass+1)); }
bad() { printf 'FAIL %s\n' "$1"; fail=$((fail+1)); }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# make_case <name> <status-json> ; echoes case dir
make_case() {
    local dir="$WORK/$1"
    mkdir -p "$dir/bin" "$dir/esp/EFI/BOS" "$dir/esp/EFI/BOOT" \
             "$dir/boot" "$dir/efi" "$dir/keys/db"
    printf '%s\n' "$2" > "$dir/status.json"
    : > "$dir/calls.log"
    : > "$dir/signed.log"
    : > "$dir/esp/EFI/BOS/grubx64.efi"
    : > "$dir/esp/EFI/BOOT/BOOTX64.EFI"
    : > "$dir/boot/vmlinuz-linux"
    : > "$dir/boot/vmlinuz-linux-lts"

    cat > "$dir/bin/sudo" <<'EOF'
#!/bin/sh
[ "${1:-}" = "--" ] && shift
exec "$@"
EOF
    cat > "$dir/bin/grub-install" <<'EOF'
#!/bin/bash
printf 'grub-install %s\n' "$*" >> "$CALL_LOG"
exit 0
EOF
    cat > "$dir/bin/grub-mkconfig" <<'EOF'
#!/bin/bash
printf 'grub-mkconfig %s\n' "$*" >> "$CALL_LOG"
exit 0
EOF
    cat > "$dir/bin/sbctl" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >> "$CALL_LOG"
case "${1:-}" in
    status)
        cat "$STUB_STATUS_JSON" ;;
    create-keys)
        mkdir -p "$BOS_SBCTL_KEYS_DIR/db"
        : > "$BOS_SBCTL_KEYS_DIR/db/db.key"
        : > "$BOS_SBCTL_KEYS_DIR/PK.key" ;;
    enroll-keys)
        if ! grep -q '"setup_mode": *true' "$STUB_STATUS_JSON"; then
            echo "stub: not in setup mode" >&2; exit 1
        fi
        if ! find "$BOS_SBCTL_KEYS_DIR" -name '*.key' -print -quit 2>/dev/null | grep -q .; then
            echo "stub: no keys found" >&2; exit 1
        fi ;;
    sign)
        # sign [-s] <file>
        last="${!#}"
        printf '%s\n' "$last" >> "$SIGNED_LIST" ;;
    sign-all)
        : ;;
    verify)
        grep -qx "$2" "$SIGNED_LIST" ;;
    *) echo "stub sbctl: unhandled $*" >&2; exit 1 ;;
esac
EOF
    chmod +x "$dir/bin/sudo" "$dir/bin/sbctl" "$dir/bin/grub-install" "$dir/bin/grub-mkconfig"
    printf '%s\n' "$dir"
}

run_helper() {
    local dir="$1"; shift
    env PATH="$dir/bin:$PATH" \
        STUB_STATUS_JSON="$dir/status.json" \
        CALL_LOG="$dir/calls.log" \
        SIGNED_LIST="$dir/signed.log" \
        BOS_SBCTL_KEYS_DIR="$dir/keys" \
        BOS_ESP_DIR="$dir/esp" \
        BOS_BOOT_DIR="$dir/boot" \
        BOS_SYSFS_EFI="${BOS_SYSFS_EFI_OVERRIDE:-$dir/efi}" \
        "$HELPER" "$@"
}

seed_signed() {
    local dir="$1"
    printf '%s\n' \
        "$dir/esp/EFI/BOS/grubx64.efi" \
        "$dir/esp/EFI/BOOT/BOOTX64.EFI" \
        "$dir/boot/vmlinuz-linux" \
        "$dir/boot/vmlinuz-linux-lts" >> "$dir/signed.log"
}

expect_exit() { # <desc> <want-nonzero:0|1> <actual>
    if [[ "$3" == "0" ]]; then
        [[ "$2" == "0" ]] && ok "$1" || bad "$1 (exit 0, wanted failure)"
    else
        [[ "$2" == "1" ]] && ok "$1" || bad "$1 (exit $3, wanted success)"
    fi
}
expect_contains() { # <desc> <file> <pattern>
    if grep -q -- "$3" "$2" 2>/dev/null; then ok "$1"; else bad "$1 (missing: $3)"; fi
}
expect_not_contains() { # <desc> <file> <pattern>
    if grep -q -- "$3" "$2" 2>/dev/null; then bad "$1 (unexpected: $3)"; else ok "$1"; fi
}
expect_ordered() { # <desc> <file> <earlier-pattern> <later-pattern>
    local a b
    a="$(grep -n -- "$3" "$2" 2>/dev/null | head -n1 | cut -d: -f1)"
    b="$(grep -n -- "$4" "$2" 2>/dev/null | head -n1 | cut -d: -f1)"
    if [[ -n "$a" && -n "$b" && "$a" -lt "$b" ]]; then
        ok "$1"
    else
        bad "$1 (line $3=${a:-none}, $4=${b:-none})"
    fi
}

ENROLLED_JSON='{"setup_mode": false, "secure_boot": true}'
SETUP_JSON='{"setup_mode": true, "secure_boot": false}'
OFF_JSON='{"setup_mode": false, "secure_boot": false}'

# --- Case 1: enrolled + fully signed -> status, enable is a no-op ----------
C1="$(make_case enrolled "$ENROLLED_JSON")"
: > "$C1/keys/db/db.key"
seed_signed "$C1"
run_helper "$C1" --status > "$WORK/c1.status" 2>&1
expect_contains "enrolled: --status state" "$WORK/c1.status" '^state=enrolled$'
expect_contains "enrolled: --status signed" "$WORK/c1.status" '^signed=yes$'
run_helper "$C1" > "$WORK/c1.out" 2>&1; rc=$?
expect_exit "enrolled: enable exits 0" 0 "$rc"
expect_contains "enrolled: reports nothing to do" "$WORK/c1.out" "Nothing to do"
expect_not_contains "enrolled: no create-keys" "$C1/calls.log" 'create-keys'
expect_not_contains "enrolled: no enroll-keys" "$C1/calls.log" 'enroll-keys'
expect_not_contains "enrolled: no grub rebuild" "$C1/calls.log" 'grub-install'

# --- Case 2: enrolled but one kernel unsigned -> signs only the gap ---------
C2="$(make_case enrolled-unsigned "$ENROLLED_JSON")"
: > "$C2/keys/db/db.key"
printf '%s\n' "$C2/esp/EFI/BOS/grubx64.efi" "$C2/esp/EFI/BOOT/BOOTX64.EFI" \
    "$C2/boot/vmlinuz-linux" >> "$C2/signed.log"
run_helper "$C2" > "$WORK/c2.out" 2>&1; rc=$?
expect_exit "enrolled-unsigned: enable exits 0" 0 "$rc"
expect_contains "enrolled-unsigned: signs lts" "$C2/signed.log" 'vmlinuz-linux-lts'
expect_contains "enrolled-unsigned: verifies" "$WORK/c2.out" 'verified:'
expect_contains "enrolled-unsigned: NVRAM grub-install has SB flags" "$C2/calls.log" '^grub-install .*--bootloader-id=BOS.*--disable-shim-lock --sbat /usr/share/grub/sbat.csv --modules=.*all_video.*tpm'
expect_contains "enrolled-unsigned: removable grub-install has SB flags" "$C2/calls.log" '^grub-install .*--removable.*--disable-shim-lock --sbat /usr/share/grub/sbat.csv --modules=.*all_video.*tpm'
expect_ordered "enrolled-unsigned: rebuilds GRUB before signing" "$C2/calls.log" '^grub-install' '^sign -s'

# --- Case 2b: enrolled but signing keys lost -> guided refusal ----------------
C2B="$(make_case enrolled-nokeys "$ENROLLED_JSON")"
run_helper "$C2B" > "$WORK/c2b.out" 2>&1; rc=$?
expect_exit "enrolled-nokeys: enable exits 1" 1 "$rc"
expect_contains "enrolled-nokeys: explains missing keys" "$WORK/c2b.out" 'signing keys are missing'
expect_not_contains "enrolled-nokeys: signing not attempted" "$C2B/calls.log" 'sign -s'

# --- Case 3: Setup Mode, no keys -> create, enroll, sign, verify ------------
C3="$(make_case setup "$SETUP_JSON")"
run_helper "$C3" > "$WORK/c3.out" 2>&1; rc=$?
expect_exit "setup: enable exits 0" 0 "$rc"
expect_contains "setup: create-keys ran" "$C3/calls.log" 'create-keys'
expect_contains "setup: enroll-keys --microsoft ran" "$C3/calls.log" 'enroll-keys --microsoft'
expect_contains "setup: grub signed" "$C3/signed.log" 'grubx64.efi'
expect_contains "setup: fallback grub signed" "$C3/signed.log" 'BOOTX64.EFI'
expect_contains "setup: kernel signed" "$C3/signed.log" 'vmlinuz-linux$'
expect_contains "setup: lts signed" "$C3/signed.log" 'vmlinuz-linux-lts$'
expect_contains "setup: sign-all ran" "$C3/calls.log" 'sign-all -g'
expect_contains "setup: NVRAM grub-install has SB flags" "$C3/calls.log" '^grub-install .*--bootloader-id=BOS.*--disable-shim-lock --sbat /usr/share/grub/sbat.csv --modules=.*all_video.*tpm'
expect_contains "setup: removable grub-install has SB flags" "$C3/calls.log" '^grub-install .*--removable.*--disable-shim-lock --sbat /usr/share/grub/sbat.csv --modules=.*all_video.*tpm'
expect_contains "setup: grub-mkconfig ran" "$C3/calls.log" '^grub-mkconfig -o .*grub.cfg'
expect_ordered "setup: NVRAM GRUB rebuilt before signing" "$C3/calls.log" '^grub-install .*--bootloader-id=BOS' '^sign -s'
expect_ordered "setup: removable GRUB rebuilt before signing" "$C3/calls.log" '^grub-install .*--removable' '^sign -s'
run_helper "$C3" --status > "$WORK/c3.status" 2>&1
expect_contains "setup: status after keys" "$WORK/c3.status" '^state=setup-mode$'
expect_contains "setup: keys_present after" "$WORK/c3.status" '^keys_present=true$'
expect_contains "setup: signed after" "$WORK/c3.status" '^signed=yes$'

# --- Case 4: factory keys, Secure Boot off -> guided refusal, no enroll -----
C4="$(make_case off "$OFF_JSON")"
run_helper "$C4" > "$WORK/c4.out" 2>&1; rc=$?
expect_exit "off: enable exits 1" 1 "$rc"
expect_contains "off: guidance mentions clearing keys" "$WORK/c4.out" 'clear/erase the'
expect_contains "off: guidance names the command" "$WORK/c4.out" 'bos-secureboot-enable'
expect_not_contains "off: enroll-keys never attempted" "$C4/calls.log" 'enroll-keys'
run_helper "$C4" --status > "$WORK/c4.status" 2>&1
expect_contains "off: --status state" "$WORK/c4.status" '^state=off$'

# --- Case 5: dry-run changes nothing -----------------------------------------
C5="$(make_case dryrun "$SETUP_JSON")"
run_helper "$C5" --dry-run > "$WORK/c5.out" 2>&1; rc=$?
expect_exit "dry-run: exits 0" 0 "$rc"
expect_contains "dry-run: would create keys" "$WORK/c5.out" 'dry-run.*create-keys'
expect_not_contains "dry-run: no create-keys call" "$C5/calls.log" 'create-keys'
expect_not_contains "dry-run: no enroll-keys call" "$C5/calls.log" 'enroll-keys'
expect_not_contains "dry-run: no sign call" "$C5/calls.log" 'sign -s'
expect_not_contains "dry-run: no sign-all call" "$C5/calls.log" 'sign-all'
expect_contains "dry-run: prints GRUB would-rebuild" "$WORK/c5.out" 'would rebuild GRUB with Secure Boot flags'
expect_contains "dry-run: prints grub-install plan" "$WORK/c5.out" '\[dry-run\] grub-install .*--disable-shim-lock'
expect_not_contains "dry-run: no grub-install call" "$C5/calls.log" 'grub-install'
expect_not_contains "dry-run: no grub-mkconfig call" "$C5/calls.log" 'grub-mkconfig'
run_helper "$C1" --dry-run > "$WORK/c5b.out" 2>&1; rc=$?
expect_exit "dry-run enrolled: exits 0" 0 "$rc"
expect_contains "dry-run enrolled: nothing to do" "$WORK/c5b.out" 'Nothing to do'

# --- Case 5b: rEFInd: its files are signed and no GRUB is made ------------------
C5R="$(make_case refind "$SETUP_JSON")"
rm "$C5R/esp/EFI/BOS/grubx64.efi"
mkdir -p "$C5R/esp/EFI/refind" "$C5R/esp/EFI/BOS/kernel"
: > "$C5R/esp/EFI/refind/refind_x64.efi"
: > "$C5R/esp/EFI/BOS/kernel/vmlinuz-linux"
run_helper "$C5R" > "$WORK/c5r.out" 2>&1; rc=$?
expect_exit "refind: enable exits 0" 0 "$rc"
expect_contains "refind: rEFInd signed" "$C5R/signed.log" 'refind_x64.efi'
expect_contains "refind: kernel on the ESP signed" "$C5R/signed.log" 'EFI/BOS/kernel/vmlinuz-linux'
expect_not_contains "refind: no GRUB made" "$C5R/calls.log" 'grub-install'

# --- Case 6: BIOS boot ---------------------------------------------------------
C6="$(make_case bios "$OFF_JSON")"
export BOS_SYSFS_EFI_OVERRIDE="$C6/no-efi"
run_helper "$C6" --status > "$WORK/c6.status" 2>&1
expect_contains "bios: --status state" "$WORK/c6.status" '^state=bios$'
run_helper "$C6" > "$WORK/c6.out" 2>&1; rc=$?
expect_exit "bios: enable exits 1" 1 "$rc"
expect_not_contains "bios: no GRUB rebuild" "$C6/calls.log" 'grub-install'
unset BOS_SYSFS_EFI_OVERRIDE

# --- Wiring guards -------------------------------------------------------------
expect_contains "wiring: post-install records state" \
    "$ROOT/installer/crates/engine/src/finish.sh" 'secure-boot.state'
RESCUE_SIGNS="$(grep -c 'sbctl sign-all -g' "$ROOT/iso/airootfs/usr/local/bin/bos-rescue")"
if [[ "$RESCUE_SIGNS" -ge 2 ]]; then ok "wiring: bos-rescue re-signs in both GRUB paths ($RESCUE_SIGNS)"; else bad "wiring: bos-rescue re-signs in both GRUB paths (found $RESCUE_SIGNS)"; fi
expect_contains "wiring: profiledef installs helper" \
    "$ROOT/iso/profiledef.sh" 'bos-secureboot-enable'
expect_contains "wiring: first-boot writes hint" \
    "$ROOT/iso/airootfs/usr/local/bin/bos-first-boot" 'secureboot-hint.json'
expect_contains "wiring: helper in docs guide" \
    "$ROOT/docs/secure-boot.md" 'bos-secureboot-enable'
expect_not_contains "wiring: first-boot hint never emits setup-mode" \
    "$ROOT/iso/airootfs/usr/local/bin/bos-first-boot" '"state": "setup-mode"'
expect_contains "wiring: docs note GRUB rebuild for Secure Boot" \
    "$ROOT/docs/secure-boot.md" 'The rebuild matters because installs done outside Setup Mode'
expect_contains "wiring: README notes GRUB built without SB flags" \
    "$ROOT/README.md" 'done outside Setup Mode have GRUB built without the Secure Boot flags'
expect_contains "wiring: README manual GRUB flags" \
    "$ROOT/README.md" '--disable-shim-lock --sbat /usr/share/grub/sbat.csv --modules='

printf '\nResult: %d passed, %d failed\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
