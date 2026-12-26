#!/usr/bin/env bash
# Make breadbin the file picker in an image that has it.
# Usage: scripts/stage-file-picker.sh AIROOTFS
set -euo pipefail
root=${1:?is the airootfs}
name=org.freedesktop.impl.portal.desktop.breadbin
[[ -x "$root/usr/local/bin/breadbin" ]] || { echo "ERROR: no breadbin in $root" >&2; exit 1; }
install -d -m 0755 "$root/usr/share/xdg-desktop-portal/portals" \
  "$root/usr/share/dbus-1/services" "$root/etc/xdg-desktop-portal"
cat > "$root/usr/share/xdg-desktop-portal/portals/breadbin.portal" <<EOF
[portal]
DBusName=$name
Interfaces=org.freedesktop.impl.portal.FileChooser;
EOF
cat > "$root/usr/share/dbus-1/services/$name.service" <<EOF
[D-BUS Service]
Name=$name
Exec=/usr/local/bin/breadbin --portal
EOF
# This hides the file of the same name in /usr/share, so it says the rest too.
cat > "$root/etc/xdg-desktop-portal/hyprland-portals.conf" <<EOF
[preferred]
default=hyprland;gtk
org.freedesktop.impl.portal.FileChooser=breadbin;gtk
EOF
echo "  breadbin is the file picker"
