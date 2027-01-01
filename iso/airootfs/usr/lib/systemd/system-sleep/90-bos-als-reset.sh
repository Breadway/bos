#!/bin/sh
# BOS light sensor fix for SunplusIT Integrated RGB Camera (5986:2177).
#
# The USB HID light sensor stops sending new readings after suspend/resume.
# pre:  when Auto brightness is on, save the current backlight device and raw
#       level in a root-only runtime file, then dim to 10% on that same device.
# post: power-cycle the USB camera/sensor, restart the sensor proxy, and ask
#       the user daemon to apply a fresh light level. If it cannot, restore the
#       exact saved level as root.

STATE_DIR=/run/bos-auto-brightness
SAVE_FILE=$STATE_DIR/suspend-brightness
BRIGHTNESSCTL=/usr/bin/brightnessctl

find_user() {
    name=$(getent passwd 1000 | cut -d: -f1)
    if [ -n "$name" ] && [ -d /run/user/1000 ]; then
        echo "$name"
        return 0
    fi
    for dir in /run/user/*; do
        uid=${dir##*/}
        [ "$uid" = 0 ] && continue
        name=$(getent passwd "$uid" | cut -d: -f1)
        if [ -n "$name" ]; then
            echo "$name"
            return 0
        fi
    done
    return 1
}

valid_uint() {
    case "$1" in
        ''|*[!0-9]*) return 1 ;;
    esac
    return 0
}

valid_device_name() {
    case "$1" in
        ''|*[!A-Za-z0-9._-]*) return 1 ;;
    esac
    return 0
}

prepare_state_dir() {
    [ -L "$STATE_DIR" ] && return 1
    umask 077
    mkdir -p "$STATE_DIR" 2>/dev/null || return 1
    [ -L "$STATE_DIR" ] && return 1
    [ -d "$STATE_DIR" ] || return 1
    [ "$(stat -c '%u' "$STATE_DIR" 2>/dev/null)" = "$(id -u)" ] || return 1
    chmod 700 "$STATE_DIR" || return 1
    return 0
}

clear_suspend_save() {
    [ -L "$STATE_DIR" ] && return 1
    [ -d "$STATE_DIR" ] || return 0
    [ "$(stat -c '%u' "$STATE_DIR" 2>/dev/null)" = "$(id -u)" ] || return 1
    rm -f "$SAVE_FILE" 2>/dev/null || true
    return 0
}

save_suspend_brightness() {
    info=$("$BRIGHTNESSCTL" -c backlight -m info 2>/dev/null | head -n 1) || return 1
    [ -n "$info" ] || return 1
    old_ifs=$IFS
    IFS=,
    # shellcheck disable=SC2086
    set -- $info
    IFS=$old_ifs
    device=${1:-}
    class=${2:-}
    current=${3:-}
    max=${5:-}
    valid_device_name "$device" || return 1
    [ "$class" = "backlight" ] || return 1
    valid_uint "$current" || return 1
    valid_uint "$max" || return 1
    [ "$max" -gt 0 ] || return 1
    [ "$current" -le "$max" ] || return 1

    prepare_state_dir || return 1
    tmp=$(mktemp "$STATE_DIR/.suspend.XXXXXX") || return 1
    chmod 600 "$tmp" || { rm -f "$tmp"; return 1; }
    if ! printf 'device=%s\nclass=%s\ncurrent=%s\nmax=%s\n' \
        "$device" "$class" "$current" "$max" > "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    if ! mv -f "$tmp" "$SAVE_FILE"; then
        rm -f "$tmp"
        return 1
    fi
    [ -L "$SAVE_FILE" ] && { rm -f "$SAVE_FILE"; return 1; }
    chmod 600 "$SAVE_FILE" || return 1
    SAVED_DEVICE=$device
    SAVED_CURRENT=$current
    SAVED_MAX=$max
    return 0
}

load_suspend_brightness() {
    [ -L "$STATE_DIR" ] && return 1
    [ -d "$STATE_DIR" ] || return 1
    [ "$(stat -c '%u' "$STATE_DIR" 2>/dev/null)" = "$(id -u)" ] || return 1
    [ "$(stat -c '%a' "$STATE_DIR" 2>/dev/null)" = "700" ] || return 1
    [ -L "$SAVE_FILE" ] && return 1
    [ -f "$SAVE_FILE" ] || return 1
    [ "$(stat -c '%u' "$SAVE_FILE" 2>/dev/null)" = "$(id -u)" ] || return 1
    [ "$(stat -c '%a' "$SAVE_FILE" 2>/dev/null)" = "600" ] || return 1

    device=""
    class=""
    current=""
    max=""
    while IFS='=' read -r key value; do
        case "$key" in
            device) device=$value ;;
            class) class=$value ;;
            current) current=$value ;;
            max) max=$value ;;
        esac
    done < "$SAVE_FILE"
    valid_device_name "$device" || return 1
    [ "$class" = "backlight" ] || return 1
    valid_uint "$current" || return 1
    valid_uint "$max" || return 1
    [ "$max" -gt 0 ] || return 1
    [ "$current" -le "$max" ] || return 1
    SAVED_DEVICE=$device
    SAVED_CURRENT=$current
    SAVED_MAX=$max
    return 0
}

dim_for_suspend() {
    save_suspend_brightness || return 1
    "$BRIGHTNESSCTL" -c backlight -d "$SAVED_DEVICE" set 10% >/dev/null 2>&1 || return 1
    return 0
}

restore_suspend_brightness() {
    load_suspend_brightness || return 1
    "$BRIGHTNESSCTL" -c backlight -d "$SAVED_DEVICE" set "$SAVED_CURRENT" >/dev/null 2>&1 || return 1
    clear_suspend_save || true
    return 0
}

pre_suspend() {
    if [ "$(cat "$MODE" 2>/dev/null)" = "auto" ]; then
        if ! dim_for_suspend; then
            clear_suspend_save || true
        fi
    else
        clear_suspend_save || true
    fi
}

restore_after_suspend() {
    restored=1
    mode_now=$(cat "$MODE" 2>/dev/null || true)
    if [ "$mode_now" = "auto" ] && [ -n "$USER_NAME" ]; then
        uid=$(id -u "$USER_NAME" 2>/dev/null || true)
        if [ -n "$uid" ] && runuser -u "$USER_NAME" -- env HOME="$HOME_DIR" \
            XDG_RUNTIME_DIR="/run/user/$uid" \
            /usr/local/bin/bos-auto-brightness restore --wake >/dev/null 2>&1; then
            restored=0
        fi
    fi
    if [ "$restored" -ne 0 ]; then
        restore_suspend_brightness || true
    fi
    clear_suspend_save || true
}

USER_NAME=$(find_user) || USER_NAME=$(getent passwd 1000 | cut -d: -f1)
HOME_DIR=""
if [ -n "$USER_NAME" ]; then
    HOME_DIR=$(getent passwd "$USER_NAME" | cut -d: -f6)
fi
MODE="$HOME_DIR/.config/bos-auto-brightness/mode"

find_camera() {
    for d in /sys/bus/usb/devices/*; do
        [ -f "$d/idVendor" ] || continue
        [ -f "$d/idProduct" ] || continue
        if [ "$(cat "$d/idVendor" 2>/dev/null)" = "5986" ] && \
           [ "$(cat "$d/idProduct" 2>/dev/null)" = "2177" ]; then
            basename "$d"
            return 0
        fi
    done
    return 1
}

case "$1" in
    pre)
        pre_suspend
        ;;
    post)
        DEV=$(find_camera) || DEV=""
        if [ -n "$DEV" ]; then
            echo "$DEV" > /sys/bus/usb/drivers/usb/unbind 2>/dev/null || true
            sleep 1
            echo "$DEV" > /sys/bus/usb/drivers/usb/bind 2>/dev/null || true
            sleep 2
        fi
        systemctl restart iio-sensor-proxy >/dev/null 2>&1 || true
        # Tell the user daemon to forget the old level and re-read the sensor.
        touch "$HOME_DIR/.config/bos-auto-brightness/refresh" 2>/dev/null || true
        if [ -n "$USER_NAME" ]; then
            chown "$USER_NAME:$USER_NAME" "$HOME_DIR/.config/bos-auto-brightness/refresh" 2>/dev/null || true
        fi
        chmod 644 "$HOME_DIR/.config/bos-auto-brightness/refresh" 2>/dev/null || true

        restore_after_suspend
        ;;
esac
exit 0
