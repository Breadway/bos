#!/usr/bin/env bash
# The file picker is only staged together with breadbin.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
if bash "$here/stage-file-picker.sh" "$root" 2>/dev/null; then
  echo "FAIL: staged without breadbin"; exit 1
fi
[ -z "$(ls -A "$root")" ] || { echo "FAIL: left files without breadbin"; exit 1; }
install -Dm755 /bin/true "$root/usr/local/bin/breadbin"
bash "$here/stage-file-picker.sh" "$root" >/dev/null
bus=$(sed -n 's/^DBusName=//p' "$root/usr/share/xdg-desktop-portal/portals/breadbin.portal")
exec=$(sed -n 's/^Exec=\([^ ]*\).*/\1/p' "$root/usr/share/dbus-1/services/$bus.service")
[ -x "$root$exec" ] || { echo "FAIL: $exec is not in the image"; exit 1; }
grep -qx 'org.freedesktop.impl.portal.FileChooser=breadbin;gtk' "$root/etc/xdg-desktop-portal/hyprland-portals.conf"
echo "PASS: the file picker comes and goes with breadbin"
