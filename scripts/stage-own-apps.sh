#!/usr/bin/env bash
# Let BOS's own calculator and text editor take the place of GNOME's in an image
# that has them. An image without them keeps GNOME's, so there always is one.
# Usage: stage-own-apps.sh AIROOTFS PACKAGE_LIST
set -euo pipefail
root=$1 packages=$2
skel=$root/etc/skel/.config

# swap PROGRAM GNOME_PACKAGE [PACKAGE...]: the rest are what the program needs.
swap() {
  local own=$1 gnome=$2
  shift 2
  [[ -x "$root/usr/local/bin/$own" ]] || return 1
  if [[ ! -f "$root/usr/local/share/applications/$own.desktop" ]]; then
    echo "ERROR: $own is in $root without its desktop entry" >&2
    exit 1
  fi
  grep -qx "$gnome" "$packages" || { echo "ERROR: no $gnome in $packages" >&2; exit 1; }
  sed -i "/^$gnome\$/d" "$packages"
  for package in "$@"; do
    grep -qx "$package" "$packages" || echo "$package" >> "$packages"
  done
  echo "  $own takes the place of $gnome"
}

if swap breadcalc gnome-calculator fontconfig gmp mpfr libmpc wl-clipboard curl; then
  sed -i 's/"command": "gnome-calculator"/"command": "breadcalc"/' "$skel/hypr/binds.json"
fi
if swap breadedit gnome-text-editor fontconfig wl-clipboard xdg-desktop-portal hunspell-en_us; then
  sed -i 's/=org\.gnome\.TextEditor\.desktop$/=breadedit.desktop/' "$skel/mimeapps.list"
fi
