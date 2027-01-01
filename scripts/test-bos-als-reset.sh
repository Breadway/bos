#!/usr/bin/env bash
# Exercise the BOS suspend/resume brightness save and restore helpers from
# 90-bos-als-reset.sh without touching real backlight or sysfs state.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOK="${HERE}/iso/airootfs/usr/lib/systemd/system-sleep/90-bos-als-reset.sh"

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

mkdir -p "$T/stub" "$T/home/.config/bos-auto-brightness"
cat > "$T/stub/brightnessctl" <<'STUB'
#!/bin/sh
echo "$*" >> "$FAKE_LOG"
case " $* " in
    *" -m info "*)
        printf '%s,backlight,%s,50%%,%s\n' \
            "$(cat "$FAKE_DEVICE")" "$(cat "$FAKE_CURRENT")" "$(cat "$FAKE_MAX")"
        ;;
    *" set "*)
        exit "${FAKE_SET_RC:-0}"
        ;;
esac
exit 0
STUB
chmod +x "$T/stub/brightnessctl"

# Load only the helper functions and replace the production paths with scratch
# paths so the test cannot read or write /run or real backlight controls.
awk '/^USER_NAME=/{exit} {print}' "$HOOK" \
    | sed -e "s|^STATE_DIR=/run/bos-auto-brightness\$|STATE_DIR=$T/state|" \
          -e "s|^BRIGHTNESSCTL=/usr/bin/brightnessctl\$|BRIGHTNESSCTL=$T/stub/brightnessctl|" \
    > "$T/funcs.sh"
grep -q "STATE_DIR=$T/state" "$T/funcs.sh" || fail "could not isolate STATE_DIR"
grep -q "BRIGHTNESSCTL=$T/stub/brightnessctl" "$T/funcs.sh" || fail "could not isolate brightnessctl"
. "$T/funcs.sh"

export FAKE_LOG="$T/calls.log"
export FAKE_DEVICE="$T/fake.device"
export FAKE_CURRENT="$T/fake.current"
export FAKE_MAX="$T/fake.max"
MODE="$T/mode"
USER_NAME=""
HOME_DIR="$T/home"
export XDG_RUNTIME_DIR="$T/rt"

printf 'card0-backlight\n' > "$FAKE_DEVICE"
printf '400000\n' > "$FAKE_CURRENT"
printf '400000\n' > "$FAKE_MAX"
printf 'auto\n' > "$MODE"
: > "$FAKE_LOG"

# Auto pre: save device/raw level root-privately and dim through the same device.
pre_suspend || fail "auto pre_suspend failed"
SAVE="$T/state/suspend-brightness"
[ -f "$SAVE" ] || fail "save file missing"
grep -qx 'device=card0-backlight' "$SAVE" || fail "device not saved"
grep -qx 'current=400000' "$SAVE" || fail "current not saved"
grep -qx 'max=400000' "$SAVE" || fail "max not saved"
[ "$(stat -c '%a' "$T/state")" = "700" ] || fail "state dir mode is not 700"
[ "$(stat -c '%a' "$SAVE")" = "600" ] || fail "save file mode is not 600"
grep -q -- '-c backlight -d card0-backlight set 10%' "$FAKE_LOG" || fail "dim call missing"

# Post fallback: root restores the exact saved raw level on the saved device.
: > "$FAKE_LOG"
printf 'auto\n' > "$MODE"
restore_after_suspend
grep -q -- '-c backlight -d card0-backlight set 400000' "$FAKE_LOG" || fail "root restore call missing"
[ ! -e "$SAVE" ] || fail "save not cleared after restore"

# Manual pre: no save is made, and a stale save is cleared without dimming.
mkdir -p "$T/state"
chmod 700 "$T/state"
printf 'stale\n' > "$SAVE"
chmod 600 "$SAVE"
printf 'manual\n' > "$MODE"
: > "$FAKE_LOG"
pre_suspend || fail "manual pre_suspend failed"
[ ! -e "$SAVE" ] || fail "manual pre did not clear stale save"
[ ! -s "$FAKE_LOG" ] || fail "manual pre called brightnessctl"

# Manual post with no save from this suspend must not touch brightness.
: > "$FAKE_LOG"
restore_after_suspend
[ ! -s "$FAKE_LOG" ] || fail "manual post with no save called brightnessctl"

# A symlink at the save path is replaced, never written through.
printf 'SENTINEL\n' > "$T/victim"
rm -rf "$T/state"
mkdir -p "$T/state"
chmod 700 "$T/state"
ln -s "$T/victim" "$SAVE"
printf 'auto\n' > "$MODE"
: > "$FAKE_LOG"
pre_suspend || fail "pre_suspend with symlink save path failed"
grep -qx 'SENTINEL' "$T/victim" || fail "symlink target was overwritten"
[ ! -L "$SAVE" ] || fail "save path is still a symlink"
grep -qx 'device=card0-backlight' "$SAVE" || fail "save content wrong after symlink test"

# A symlinked state directory is refused and the target is untouched.
rm -rf "$T/state"
mkdir -p "$T/attack"
printf 'untouched\n' > "$T/attack/suspend-brightness"
ln -s "$T/attack" "$T/state"
: > "$FAKE_LOG"
if pre_suspend; then :; fi
grep -qx 'untouched' "$T/attack/suspend-brightness" || fail "symlinked state dir was written"
if grep -q -- ' set ' "$FAKE_LOG"; then fail "symlinked state dir caused brightness set"; fi
rm -f "$T/state"

# Tampered device names are rejected before any brightnessctl call.
mkdir -p "$T/state"
chmod 700 "$T/state"
printf 'device=../../evil\nclass=backlight\ncurrent=1\nmax=10\n' > "$SAVE"
chmod 600 "$SAVE"
: > "$FAKE_LOG"
if restore_suspend_brightness; then fail "invalid device was restored"; fi
[ ! -s "$FAKE_LOG" ] || fail "invalid save reached brightnessctl"

# The hook must never use brightnessctl's shared save flag.
if grep -q -- ' -s ' "$FAKE_LOG"; then fail "unexpected brightnessctl -s call"; fi

echo "PASS: 90-bos-als-reset save/restore helpers"
