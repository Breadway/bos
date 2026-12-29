#!/usr/bin/env bash
# GNOME's calculator and text editor only go when BOS's own are there.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
fresh() {
  rm -rf "$dir/root"
  mkdir -p "$dir/root/etc/skel"
  cp -r "$here/../iso/airootfs/etc/skel/.config" "$dir/root/etc/skel/"
  cp "$here/../iso/packages.x86_64" "$dir/packages"
}
own() {
  install -Dm755 /bin/true "$dir/root/usr/local/bin/$1"
  install -Dm644 /dev/null "$dir/root/usr/local/share/applications/$1.desktop"
}
stage() { bash "$here/stage-own-apps.sh" "$dir/root" "$dir/packages" >/dev/null; }
gnome() { grep -rhoE 'gnome-calculator"|org\.gnome\.TextEditor\.desktop|^gnome-(calculator|text-editor)$' "$dir/packages" "$dir/root/etc/skel" | sort -u | wc -l; }

fresh; stage
cmp -s "$dir/packages" "$here/../iso/packages.x86_64" || fail "packages changed without the programs"
diff -r "$dir/root/etc/skel/.config" "$here/../iso/airootfs/etc/skel/.config" >/dev/null || fail "skel changed without the programs"

fresh; own breadcalc; stage
[ "$(gnome)" = 2 ] || fail "the calculator changed more than itself"
own breadedit
fresh; own breadcalc; own breadedit; stage
[ "$(gnome)" = 0 ] || fail "something still points at GNOME's programs"
[ "$(grep -c '=breadedit.desktop$' "$dir/root/etc/skel/.config/mimeapps.list")" = 6 ] || fail "not all text files open in breadedit"
python3 - "$dir/root/etc/skel/.config/hypr/binds.json" <<'PY'
import json, sys
text = json.dumps(json.load(open(sys.argv[1])))
assert '"command": "breadcalc"' in text, "the calculator key does not open breadcalc"
PY
[ -z "$(grep -vE '^\s*(#|$)' "$dir/packages" | sort | uniq -d)" ] || fail "a package is listed twice"

fresh; own breadedit; rm "$dir/root/usr/local/share/applications/breadedit.desktop"
if stage 2>/dev/null; then fail "went on without a desktop entry"; fi
echo "PASS: GNOME's programs go only when BOS's own are there"
