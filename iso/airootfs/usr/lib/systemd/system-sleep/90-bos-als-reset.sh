#!/bin/sh
# BOS light sensor fix for SunplusIT Integrated RGB Camera (5986:2177).
#
# The USB HID light sensor stops sending new readings after suspend/resume.
# pre:  when Auto brightness is on, save brightness and dim to 10% so the
#       screen does not wake bright in a dark room.
# post: power-cycle the USB camera/sensor, restart the sensor proxy, and apply
#       the fresh light level (or restore the saved brightness if that fails).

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
        if [ "$(cat "$MODE" 2>/dev/null)" = "auto" ]; then
            /usr/bin/brightnessctl -c backlight -s set 10% >/dev/null 2>&1 || true
        fi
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
        if [ "$(cat "$MODE" 2>/dev/null)" = "auto" ] && [ -n "$USER_NAME" ]; then
            if ! runuser -u "$USER_NAME" -- env HOME="$HOME_DIR" /usr/local/bin/bos-auto-brightness restore >/dev/null 2>&1; then
                # Fall back to the root brightnessctl save from the pre hook so
                # the screen cannot stay at 10% after resume.
                /usr/bin/brightnessctl -c backlight -r >/dev/null 2>&1 || true
            fi
        fi
        ;;
esac
exit 0
