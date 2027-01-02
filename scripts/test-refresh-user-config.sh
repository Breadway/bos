#!/usr/bin/env bash
# Checks bos-refresh-user-config: an untouched old stock copy is replaced
# from /etc/skel, an edited copy is left alone. No root needed.
#
#   scripts/test-refresh-user-config.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HELPER="$ROOT/iso/airootfs/usr/local/bin/bos-refresh-user-config"
MANIFEST="$ROOT/iso/airootfs/usr/local/lib/bos/user-config.tsv"
MODULE="iso/airootfs/etc/skel/.config/bread/modules/external-monitors.lua"
REL=".config/bread/modules/external-monitors.lua"

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
pass=0
fail=0
ok() { echo "ok: $*"; pass=$((pass + 1)); }
bad() { echo "FAIL: $*" >&2; fail=$((fail + 1)); }

# Stub bread: record what it is asked to do.
mkdir -p "$T/stubs"
cat > "$T/stubs/bread" <<EOF
#!/bin/sh
echo "\$*" >> "$T/bread.log"
EOF
chmod +x "$T/stubs/bread"

fresh_case() {
    rm -rf "$T/home" "$T/skel" "$T/bread.log" "$T/manifest"
    mkdir -p "$T/home/$(dirname "$REL")" "$T/skel/$(dirname "$REL")"
    printf 'old stock module\n' > "$T/old"
    printf 'new stock module\n' > "$T/skel/$REL"
    printf '%s\t%s\n' "$REL" "$(sha256sum "$T/old" | cut -d' ' -f1)" > "$T/manifest"
    cp "$T/old" "$T/home/$REL"
    chmod 640 "$T/home/$REL"
}

run_helper() {
    HOME="$T/home" BOS_SKEL_DIR="$T/skel" BOS_USER_CONFIG_MANIFEST="$T/manifest" \
        PATH="$T/stubs:$PATH" "$HELPER"
}

# 1. Old stock copy: replaced from skel, mode kept, bread reloaded once.
fresh_case
out="$(run_helper)" || bad "helper exit status for old copy"
if [[ "$(cat "$T/home/$REL")" == "new stock module" ]]; then ok "old stock copy replaced"; else bad "old stock copy replaced"; fi
if [[ "$out" == *"updated $REL"* ]]; then ok "prints what it updated"; else bad "prints what it updated ($out)"; fi
if [[ "$(stat -c %a "$T/home/$REL")" == "640" ]]; then ok "file mode kept"; else bad "file mode kept"; fi
if [[ "$(cat "$T/bread.log" 2>/dev/null)" == "reload" ]]; then ok "bread reload called"; else bad "bread reload called"; fi

# 2. Second run: nothing to do, no reload, no output.
out="$(run_helper)" || bad "helper exit status for second run"
if [[ -z "$out" && "$(wc -l < "$T/bread.log")" -eq 1 ]]; then ok "second run is a no-op"; else bad "second run is a no-op"; fi

# 3. Edited copy: left alone, no reload.
fresh_case
printf 'my own module\n' > "$T/home/$REL"
out="$(run_helper)" || bad "helper exit status for edited copy"
if [[ "$(cat "$T/home/$REL")" == "my own module" && -z "$out" && ! -e "$T/bread.log" ]]; then
    ok "edited copy left alone"
else
    bad "edited copy left alone"
fi

# 4. Already-new copy: left alone, no reload.
fresh_case
cp "$T/skel/$REL" "$T/home/$REL"
out="$(run_helper)" || bad "helper exit status for new copy"
if [[ -z "$out" && ! -e "$T/bread.log" ]]; then ok "new copy left alone"; else bad "new copy left alone"; fi

# 5. Missing user file: not created.
fresh_case
rm "$T/home/$REL"
out="$(run_helper)" || bad "helper exit status for missing file"
if [[ ! -e "$T/home/$REL" && -z "$out" ]]; then ok "missing file not created"; else bad "missing file not created"; fi

# 6. Missing skel file: old copy kept.
fresh_case
rm "$T/skel/$REL"
out="$(run_helper)" || bad "helper exit status for missing skel file"
if [[ "$(cat "$T/home/$REL")" == "old stock module" && -z "$out" ]]; then ok "missing skel file keeps copy"; else bad "missing skel file keeps copy"; fi

# 7. Old and new stock bytes equal: no rewrite.
fresh_case
cp "$T/old" "$T/skel/$REL"
out="$(run_helper)" || bad "helper exit status for equal files"
if [[ -z "$out" && ! -e "$T/bread.log" ]]; then ok "equal stock bytes not rewritten"; else bad "equal stock bytes not rewritten"; fi

# 8. Manifest entries outside $HOME and comments are ignored.
fresh_case
printf '../outside\n' > "$T/outside"
printf '\n# comment\n%s\t%s\n' "../outside" "$(sha256sum "$T/outside" | cut -d' ' -f1)" >> "$T/manifest"
out="$(run_helper)" || bad "helper exit status with unsafe entry"
if [[ "$(cat "$T/outside")" == "../outside" && "$(cat "$T/home/$REL")" == "new stock module" ]]; then
    ok "unsafe manifest entry ignored"
else
    bad "unsafe manifest entry ignored"
fi

# 9. Missing home: quiet exit 0.
rm -rf "$T/home"
out="$(HOME="$T/home" BOS_SKEL_DIR="$T/skel" BOS_USER_CONFIG_MANIFEST="$T/manifest" PATH="$T/stubs:$PATH" "$HELPER")" \
    || bad "helper exit status for missing home"
[[ -z "$out" ]] && ok "missing home is quiet" || bad "missing home is quiet"

# --- Wiring guards -------------------------------------------------------------
if [[ -x "$HELPER" ]]; then ok "helper is executable"; else bad "helper is executable"; fi
grep -q 'bos-refresh-user-config' "$ROOT/iso/profiledef.sh" \
    && ok "profiledef sets helper permissions" || bad "profiledef sets helper permissions"
grep -q 'bos-refresh-user-config' "$ROOT/iso/airootfs/usr/local/bin/bos-session" \
    && ok "bos-session runs helper" || bad "bos-session runs helper"
grep -q 'bos-refresh-user-config' "$ROOT/iso/airootfs/usr/local/bin/knead-session" \
    && ok "knead-session runs helper" || bad "knead-session runs helper"
grep -q "^${REL}"$'\t' "$MANIFEST" \
    && ok "manifest lists external-monitors.lua" || bad "manifest lists external-monitors.lua"
new_hash="$(sha256sum "$ROOT/$MODULE" | cut -d' ' -f1)"
if grep -q "$new_hash" "$MANIFEST"; then
    bad "manifest must not list the current stock hash as old"
else
    ok "manifest does not list current stock hash as old"
fi
if git -C "$ROOT" rev-parse --verify -q '57bb59a^' >/dev/null 2>&1; then
    old_hash="$(git -C "$ROOT" show "57bb59a^:$MODULE" | sha256sum | cut -d' ' -f1)"
    grep -q "$old_hash" "$MANIFEST" \
        && ok "manifest hash matches old stock module" || bad "manifest hash matches old stock module"
else
    echo "skip: git history for the old module is not available"
fi

printf '\nResult: %d passed, %d failed\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
