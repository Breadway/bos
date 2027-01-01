#!/usr/bin/env bash
# Local BOS ISO build for hermes (native Arch, no container needed).
#
# Builds straight from the working tree in ./iso. Two speedups vs the CI
# container build:
#   * runs natively (hermes is Arch; CI needs a dockerised Arch)
#   * no 2 GB scp afterwards: the ISO lands here, where we test it
#
#   FAST_BUILD=1   zstd squashfs instead of xz -9e: compresses many times
#                  faster at the cost of a slightly larger image. Dev only.
#
# Usage:  sudo ./build-local.sh            # release-quality xz
#         sudo FAST_BUILD=1 ./build-local.sh   # fast dev iteration
set -euo pipefail

REPO="$(cd "$(dirname "$0")" && pwd)"
# WORK defaults to /tmp, but on hermes /tmp is a 16 GB tmpfs; a full xz build
# (uncompressed rootfs + squashfs + work copies) can exhaust it mid-build. Allow
# pointing it at the NVMe instead: WORK=/home/.../bos-work sudo ./build-local.sh
WORK="${WORK:-/tmp/bos-work}"
OUT="${OUT:-$REPO/out}"

# --- Signal-safe cleanup (BOS-121): installed before anything that can mount.
# mkarchiso bind-mounts proc, sys, dev, dev/pts, dev/shm, run and tmp inside
# WORK while it assembles the image. Killing this script mid-bake used to leave
# those mounts behind, and a follow-up plain removal of WORK then walked into
# the still-mounted host devtmpfs and deleted host device nodes (/dev/null,
# /dev/kvm, ...). Every exit path therefore unmounts first and only removes a
# tree proven free of mounts. Residual risk: SIGKILL cannot be trapped, so a
# kill -9 mid-bake still needs a manual unmount before removing WORK;
# safe_rmtree fails closed with that exact hint instead of deleting.
# BOS-121-CLEANUP-BEGIN
BAKERY_TMP_HOME=""
BUILD_GPG_DIR=""
CLEANUP_DONE=0

# Unmount every mount under $1, deepest first. Never fails: it runs in the
# EXIT/INT/TERM trap where a failure must not mask the build's exit status.
unmount_tree() {
  local root="$1" mnt
  [ -n "$root" ] || return 0
  [ -d "$root" ] || return 0
  while IFS= read -r mnt; do
    [ -n "$mnt" ] || continue
    umount -R -- "$mnt" 2>/dev/null \
      || umount -- "$mnt" 2>/dev/null \
      || umount -l -- "$mnt" 2>/dev/null || true
  done < <(findmnt -R -n -o TARGET -- "$root" 2>/dev/null \
    | awk '{ print length($0), $0 }' | sort -rn | cut -d' ' -f2-)
  return 0
}

# Remove $1 only when it holds no mounts (fail closed). Uses --one-file-system
# as defense in depth so rm can never cross into a surviving mount.
safe_rmtree() {
  local dir="$1" mounts
  [ -e "$dir" ] || [ -L "$dir" ] || return 0
  mounts="$(findmnt -R -n -o TARGET -- "$dir" 2>/dev/null || true)"
  if [ -n "$mounts" ]; then
    echo "ERROR: refusing to remove $dir: it still contains mounts:" >&2
    printf '  still mounted: %s\n' "$mounts" >&2
    echo "Unmount first (deepest first, or: umount -R $dir) then retry." >&2
    echo "After kill -9 this is expected: SIGKILL cannot be trapped." >&2
    return 1
  fi
  rm -rf --one-file-system -- "$dir"
}

# EXIT/INT/TERM handler. Order is the fix: unmount before remove. Idempotent:
# INT/TERM run it and exit, which fires EXIT and runs it again harmlessly.
cleanup_build() {
  [ "${CLEANUP_DONE:-0}" = "1" ] && return 0
  CLEANUP_DONE=1
  if [ -n "${WORK:-}" ]; then
    unmount_tree "$WORK"
    safe_rmtree "$WORK" \
      || echo "WARN: keeping $WORK: mounts still present, unmount manually then remove" >&2
  fi
  [ -z "${BAKERY_TMP_HOME:-}" ] || rm -rf -- "$BAKERY_TMP_HOME"
  [ -z "${BUILD_GPG_DIR:-}" ] || rm -rf -- "$BUILD_GPG_DIR"
  return 0
}
# BOS-121-CLEANUP-END
trap cleanup_build EXIT
trap 'cleanup_build; exit 130' INT
trap 'cleanup_build; exit 143' TERM

# Build against a throwaway copy of the profile so the working tree stays clean
# when FAST_BUILD / the registry rewrite mutate profile files.
STAGE=/tmp/bos-iso-stage
safe_rmtree "$STAGE" && cp -a "$REPO/iso" "$STAGE"

# Build package trust only in this staged config, never in the host keyring.
# mkarchiso reuses the same GPGDir for package operations while assembling the
# live image. The cleanup trap removes this keyring on success or failure.
BUILD_GPG_DIR="$STAGE/pacman-gnupg"
sed -i "/^\[options\]$/a GPGDir = $BUILD_GPG_DIR" "$STAGE/pacman.conf"
install -d -m 0700 "$BUILD_GPG_DIR"

# LOCAL_REPO=/path/to/dir splices a local pacman repo in front of [breadway],
# so an uncommitted breadlock (or AUR-republish) build can be tested in the
# ISO without tagging a release and running the signed-repo publish. The dir
# must hold a repo-add'd <name>.db (+ the .pkg.tar.zst files). Dev only:
# packages are pulled SigLevel = Never. Give the package a high pkgrel so
# pacman prefers it over the published [breadway] copy.
if [ -n "${LOCAL_REPO:-}" ]; then
  LOCAL_DB="$(find "$LOCAL_REPO" -maxdepth 1 -name '*.db' | head -1)"
  [ -n "$LOCAL_DB" ] || { echo "ERROR: LOCAL_REPO=$LOCAL_REPO has no *.db (run repo-add)" >&2; exit 1; }
  LOCAL_NAME="$(basename "${LOCAL_DB%.db}")"
  echo "=== splicing local repo [$LOCAL_NAME] ($LOCAL_REPO) ahead of [breadway] ==="
  python3 - "$STAGE/pacman.conf" "$LOCAL_NAME" "$LOCAL_REPO" <<'PY'
import sys
conf, name, path = sys.argv[1:]
text = open(conf).read()
block = f"[{name}]\nSigLevel = Never\nServer = file://{path}\n\n"
i = text.index("[breadway]")
open(conf, "w").write(text[:i] + block + text[i:])
PY
fi

# [breadway] now points at the signed public repo https://dl.breadway.dev/arch
# (SigLevel = Required), no Forgejo-registry URL rewrite needed anymore.
#
# Populate this build's temporary pacman keyring with Arch's trusted keys and
# the [breadway] repo key so `pacstrap` can verify both repositories while
# assembling the airootfs.
# The same key is baked into the image at etc/pacman.d/breadway-repo.asc and
# re-trusted on the live medium / installed target (bos-install).
BREADWAY_KEY_FPR="56203B86A110695AE7F310934AF3323D678EB5E2"
BREADWAY_KEY_SRC="$REPO/iso/airootfs/etc/pacman.d/breadway-repo.asc"
# Dev and beta tracks add [breadway-dev] / [breadway-beta], which the test key
# signs. It is trusted only on those tracks, never on a stable build.
BREADWAY_TEST_KEY_FPR="784821D1E0558F0195C55E3354897ACC6428255C"
BREADWAY_TEST_KEY_SRC="$REPO/iso/airootfs/etc/pacman.d/breadway-test-repo.asc"
if ! pacman-key --config "$STAGE/pacman.conf" --list-keys "$BREADWAY_KEY_FPR" &>/dev/null; then
  echo "=== trusting [breadway] repo key ($BREADWAY_KEY_FPR) in the temporary build keyring ==="
  # Fresh containers (CI archlinux:latest) have no master key; --lsign-key needs one.
  pacman-key --config "$STAGE/pacman.conf" --init
  pacman-key --config "$STAGE/pacman.conf" --populate archlinux
  pacman-key --config "$STAGE/pacman.conf" --add "$BREADWAY_KEY_SRC"
  pacman-key --config "$STAGE/pacman.conf" --lsign-key "$BREADWAY_KEY_FPR"
fi

if [ "${FAST_BUILD:-0}" = "1" ]; then
  echo "=== FAST_BUILD: squashfs -> zstd level 6 ==="
  sed -i "s#^airootfs_image_tool_options=.*#airootfs_image_tool_options=('-comp' 'zstd' '-Xcompression-level' '6' '-b' '1M')#" "$STAGE/profiledef.sh"
fi
grep airootfs_image_tool_options "$STAGE/profiledef.sh"

# --- Bake bakery binaries and data into the image -----------------------------
# The bread desktop apps are bakery-managed (release binaries from
# dl.breadway.dev / GitHub), not pacman. bakery needs DNS at install time,
# which the live/installed image doesn't have, so instead of running bakery
# on the target, we stage the pinned binaries and copy them + their manifest.
# Builder state stays temporary by default; the *image* is system-prefix
# /usr/local so apps live on @ and ride snapper/grub-btrfs snapshots.
# installed.json + index cache stay per-user in skel. Copied at build time
# so the binaries never bloat the git repo.
#
# CI and default local builds stage pinned packages from the signed stable
# index. BAKE_FROM_HOME=1 opts into the builder's current bakery installation.
# required_bins fail the bake if missing; optional_bins are skipped with a
# warning (a hollow ISO is worse than a failed build). A flat `bins` list is
# treated as all-required.
LOCKFILE="$REPO/iso/bread-lockfile.toml"
if [[ ! -f "$LOCKFILE" ]]; then
  echo "ERROR: bakery lockfile missing: $LOCKFILE" >&2
  exit 1
fi
eval "$(python3 - "$LOCKFILE" <<'PY'
import sys, tomllib
path = sys.argv[1]
with open(path, "rb") as f:
    data = tomllib.load(f)
required = data.get("required_bins")
optional = data.get("optional_bins") or []
if required is None:
    required = data.get("bins") or data.get("binaries")
if not isinstance(required, list) or not required:
    sys.exit(f"{path}: missing non-empty required_bins (or bins) list")
if not isinstance(optional, list):
    sys.exit(f"{path}: optional_bins must be a list")
blocked = {"breadcast", "breadarr"}
for label, names in (("required_bins", required), ("optional_bins", optional)):
    for b in names:
        if not isinstance(b, str) or not b or "/" in b or b in (".", ".."):
            sys.exit(f"{path}: invalid {label} name {b!r}")
        if b in blocked:
            sys.exit(f"{path}: {b} is not shipped on the ISO")
def emit(name, values):
    print(f"{name}=(")
    for v in values:
        print(f"  {v!r}")
    print(")")
emit("REQUIRED_BINS", required)
emit("OPTIONAL_BINS", optional)
PY
)"
if [[ ${#REQUIRED_BINS[@]} -eq 0 ]]; then
  echo "ERROR: $LOCKFILE produced an empty required bins list" >&2
  exit 1
fi

if [[ "${BAKE_FROM_HOME:-0}" == "1" ]]; then
  LAPTOP_HOME="${LAPTOP_HOME:-$(getent passwd "${SUDO_USER:-$USER}" | cut -d: -f6)}"
  echo "=== using builder bakery installation from $LAPTOP_HOME (BAKE_FROM_HOME=1) ==="
elif [[ "${CI_BUILD:-0}" == "1" && -n "${LAPTOP_HOME:-}" ]]; then
  # CI has already staged and verified this temporary home in its own step.
  echo "=== using pre-staged bakery home $LAPTOP_HOME ==="
else
  BAKERY_TMP_HOME="$(mktemp -d "${TMPDIR:-/tmp}/bos-bakery-home.XXXXXXXX")"
  LAPTOP_HOME="$BAKERY_TMP_HOME"
  echo "=== staging pinned bakery binaries into temporary home $LAPTOP_HOME ==="
  python3 "$REPO/scripts/ci-stage-bakery.py" --home "$LAPTOP_HOME"
fi

BAKERY_BIN="$LAPTOP_HOME/.local/bin"
BAKERY_STATE="$LAPTOP_HOME/.local/state/bakery"
BAKERY_CACHE="$LAPTOP_HOME/.cache/bakery"
# bakery keeps a per-track index cache: index.json (stable), index-beta.json,
# index-dev.json. Bake the one that matches the track this build's
# installed.json follows; baking the stale stable cache into a dev-track
# image leaves `bakery list/info` reporting ancient versions offline.
BAKERY_TRACK="$(python3 -c "import json,sys; print(json.load(open(sys.argv[1])).get('track','stable'))" "$BAKERY_STATE/installed.json" 2>/dev/null || echo stable)"
case "$BAKERY_TRACK" in
  stable) BAKERY_INDEX="$BAKERY_CACHE/index.json" ;;
  *)      BAKERY_INDEX="$BAKERY_CACHE/index-${BAKERY_TRACK}.json" ;;
esac
# breadlock comes from pacman, so it has to follow the same track as the bakery
# apps, or an image of the newest apps gets the last stable login screen. The
# installed system keeps the track too.
if [[ "$BAKERY_TRACK" != stable ]]; then
  python3 - "$BAKERY_TRACK" "$STAGE/pacman.conf" "$STAGE/airootfs/etc/pacman.conf" <<'PY'
import sys
track, *files = sys.argv[1:]
block = f"[breadway-{track}]\nSigLevel = Required\nServer = https://dl.breadway.dev/arch-{track}/$arch\n\n"
for name in files:
    text = open(name).read()
    at = text.index("\n[breadway]\n") + 1
    open(name, "w").write(text[:at] + block + text[at:])
PY
  echo "=== taking breadlock from [breadway-$BAKERY_TRACK] ==="
  if ! pacman-key --config "$STAGE/pacman.conf" --list-keys "$BREADWAY_TEST_KEY_FPR" &>/dev/null; then
    echo "=== trusting [breadway-$BAKERY_TRACK] test repo key ($BREADWAY_TEST_KEY_FPR) in the temporary build keyring ==="
    pacman-key --config "$STAGE/pacman.conf" --add "$BREADWAY_TEST_KEY_SRC"
    pacman-key --config "$STAGE/pacman.conf" --lsign-key "$BREADWAY_TEST_KEY_FPR"
  fi
fi
BAKERY_SHARE="$LAPTOP_HOME/.local/share"
AIROOTFS="$STAGE/airootfs"
IMAGE_BIN="$AIROOTFS/usr/local/bin"
IMAGE_SHARE="$AIROOTFS/usr/local/share"
IMAGE_UNITS="$AIROOTFS/usr/lib/systemd/user"
SKEL="$AIROOTFS/etc/skel"
echo "=== baking bakery bread ecosystem from $LAPTOP_HOME ==="
echo "lockfile: $LOCKFILE (${#REQUIRED_BINS[@]} required, ${#OPTIONAL_BINS[@]} optional)"
echo "image prefix: /usr/local  (bins $IMAGE_BIN, share $IMAGE_SHARE, units $IMAGE_UNITS)"

missing=()
for b in "${REQUIRED_BINS[@]}"; do
  if [[ ! -x "$BAKERY_BIN/$b" ]]; then
    missing+=("$BAKERY_BIN/$b")
  fi
done
if [[ ${#missing[@]} -gt 0 ]]; then
  echo "ERROR: bakery lockfile requires binaries that are missing on the builder:" >&2
  printf '  %s\n' "${missing[@]}" >&2
  echo "Install them with bakery (or stage them under $BAKERY_BIN) before baking." >&2
  echo "A hollow ISO is worse than a failed build." >&2
  exit 1
fi

BREAD_BINS=("${REQUIRED_BINS[@]}")
for b in "${OPTIONAL_BINS[@]}"; do
  if [[ -x "$BAKERY_BIN/$b" ]]; then
    BREAD_BINS+=("$b")
  else
    echo "WARN: optional lockfile bin missing, skipping: $BAKERY_BIN/$b" >&2
  fi
done

install -d -m 0755 "$IMAGE_BIN" "$SKEL/.local/state/bakery" "$SKEL/.cache/bakery"
for b in "${BREAD_BINS[@]}"; do
  install -m 0755 "$BAKERY_BIN/$b" "$IMAGE_BIN/$b"
done

# breadweb is a CEF app: libcef and its resources live next to the binary.
if [[ -x "$IMAGE_BIN/breadweb" ]]; then
  for sidecar in libcef.so libEGL.so libGLESv2.so libvk_swiftshader.so libvulkan.so.1 icudtl.dat chrome_100_percent.pak chrome_200_percent.pak resources.pak v8_context_snapshot.bin chrome-sandbox vk_swiftshader_icd.json; do
    if [[ -e "$BAKERY_BIN/$sidecar" ]]; then
      install -m 0755 "$BAKERY_BIN/$sidecar" "$IMAGE_BIN/$sidecar"
    fi
  done
  if [[ -d "$BAKERY_BIN/locales" ]]; then
    cp -a "$BAKERY_BIN/locales" "$IMAGE_BIN/locales"
  fi
  if [[ ! -e "$IMAGE_BIN/libcef.so" ]]; then
    echo "ERROR: breadweb baked without libcef.so: a browser that cannot start is a hollow ISO." >&2
    exit 1
  fi
  echo "  baked breadweb CEF sidecars"
fi

# breadbin is also the window that other programs choose files with. Its portal
# files are only there together with it: without the program behind them, no
# program would get a file dialog at all.
if [[ -x "$IMAGE_BIN/breadbin" ]]; then
  bash "$REPO/scripts/stage-file-picker.sh" "$AIROOTFS"
fi

# BAKE_OVERRIDE=/path/to/dir drops locally-built binaries over the baked
# bakery ones, for testing an unmerged bread-app fix in the ISO without
# clobbering ~/.local/bin or waiting for a dev-track publish. Only files whose
# name is already in the lockfile bin set are copied. Dev only.
if [ -n "${BAKE_OVERRIDE:-}" ]; then
  for b in "${BREAD_BINS[@]}"; do
    if [ -x "$BAKE_OVERRIDE/$b" ]; then
      echo "=== BAKE_OVERRIDE: $b <- $BAKE_OVERRIDE/$b ==="
      install -m 0755 "$BAKE_OVERRIDE/$b" "$IMAGE_BIN/$b"
    fi
  done
fi

# Drop packages that are not in the lockfile (breadcast/breadarr must not
# appear installed when their binaries were deliberately left out).
python3 - "$BAKERY_STATE/installed.json" "$SKEL/.local/state/bakery/installed.json" "${BREAD_BINS[@]}" <<'PY'
import json, sys
src, dest, *bins = sys.argv[1:]
wanted = set(bins)
with open(src) as f:
    data = json.load(f)
pkgs = data.get("packages", data)
if not isinstance(pkgs, dict):
    sys.exit(f"{src}: expected packages object")
kept = {}
for name, pkg in pkgs.items():
    pbins = pkg.get("binaries") or []
    if name in wanted or any(b in wanted for b in pbins):
        kept[name] = pkg
out = {"packages": kept}
if "track" in data:
    out["track"] = data["track"]
with open(dest, "w") as f:
    json.dump(out, f, indent=2)
    f.write("\n")
print("installed.json packages:", ", ".join(sorted(kept)) or "(none)")
PY

# bakery fetches its package index from dl.breadway.dev (then a GitHub fallback),
# but falls back to a cached index when both are unreachable. With no network/DNS
# in the live/installed image, even `bakery list` errors unless that cache exists,
# so bake it in too, then bakery works fully offline (list/info from cache;
# install/update still need network, as expected).
if [[ ! -f "$BAKERY_INDEX" ]]; then
  echo "ERROR: bakery index cache missing: $BAKERY_INDEX (track $BAKERY_TRACK). Run 'bakery list' once to populate it" >&2
  exit 1
fi
echo "baking bakery index for track '$BAKERY_TRACK' from $BAKERY_INDEX"
install -m 0644 "$BAKERY_INDEX" "$SKEL/.cache/bakery/index.json"
[[ "$BAKERY_TRACK" != stable ]] && install -m 0644 "$BAKERY_INDEX" "$SKEL/.cache/bakery/index-${BAKERY_TRACK}.json"
echo "baked bins: $(ls "$IMAGE_BIN")"

# --- Bake bakery data dirs the apps need offline ------------------------------
# bakery extracts data_archive (breadhelp's content.tar.gz) to
# $prefix/share/<pkg>/ and writes desktop entries + licenses next to it.
# Builder home is still ~/.local/share; copy into the image at
# /usr/local/share. Never laptop-local state (clipboard history, WebKit
# cache, bread sync-repo, models).
echo "=== baking bakery share/data into /usr/local/share ==="
BREADHELP_CONTENT="$BAKERY_SHARE/breadhelp/content"
if [[ ! -d "$BREADHELP_CONTENT" ]]; then
  echo "ERROR: breadhelp content missing: $BREADHELP_CONTENT" >&2
  echo "bakery installs this from content.tar.gz into ~/.local/share/breadhelp/content on the builder" >&2
  echo "A breadhelp binary without content is a hollow ISO." >&2
  exit 1
fi
install -d -m 0755 "$IMAGE_SHARE"
cp -a "$BAKERY_SHARE/breadhelp" "$IMAGE_SHARE/breadhelp"
echo "  baked $IMAGE_SHARE/breadhelp/content"

# breadhelp 0.2.7 resolves guides from /usr/share/breadhelp/content; the
# committed airootfs carries that compatibility path as a symlink into
# /usr/local/share. A directory-existence check passed while the Learn tab
# listed zero guides (BOS-112), so resolve the content the way the runtime
# does and require a non-empty guide list plus one readable body.
if ! python3 "$REPO/scripts/check-breadhelp-content.py" "$AIROOTFS"; then
  echo "ERROR: baked breadhelp content does not resolve at /usr/share/breadhelp/content" >&2
  echo "A breadhelp binary whose Learn tab lists no guides is a hollow ISO." >&2
  exit 1
fi

python3 - "$BAKERY_INDEX" "$SKEL/.local/state/bakery/installed.json" "$BAKERY_SHARE" "$IMAGE_SHARE" <<'PY'
import json, os, shutil, sys
index_path, installed_path, src_share, dest_share = sys.argv[1:]
try:
    with open(index_path) as f:
        idx = json.load(f)
    packages = idx.get("packages", {})
except (OSError, json.JSONDecodeError):
    packages = {}

# Package names we ship come from the installed snapshot. The index only
# supplies metadata (data_archive, desktop, license) for those packages; a
# newer cached index must not add a package the snapshot does not have.
with open(installed_path) as f:
    installed = json.load(f)
pkg_names = set((installed.get("packages", installed) or {}).keys())

os.makedirs(os.path.join(dest_share, "applications"), exist_ok=True)
os.makedirs(os.path.join(dest_share, "licenses"), exist_ok=True)

for name in sorted(pkg_names):
    pkg = packages.get(name) or {}
    if pkg.get("data_archive"):
        src = os.path.join(src_share, name)
        dest = os.path.join(dest_share, name)
        if name == "breadhelp":
            continue  # already copied above, required
        if os.path.isdir(src):
            if os.path.exists(dest):
                shutil.rmtree(dest)
            shutil.copytree(src, dest, symlinks=True)
            print(f"  baked data dir {dest}")
        else:
            sys.exit(f"ERROR: bakery data_archive for {name} missing at {src}")

    desktop_src = os.path.join(src_share, "applications", f"{name}.desktop")
    desktop_dest = os.path.join(dest_share, "applications", f"{name}.desktop")
    if os.path.isfile(desktop_src) and not os.path.isfile(desktop_dest):
        shutil.copy2(desktop_src, desktop_dest)
        print(f"  baked desktop {desktop_dest}")

    lic_src = os.path.join(src_share, "licenses", name)
    lic_dest = os.path.join(dest_share, "licenses", name)
    if os.path.isdir(lic_src) and not os.path.isdir(lic_dest):
        shutil.copytree(lic_src, lic_dest, symlinks=True)
        print(f"  baked license {lic_dest}")
PY

# Needs the programs and their desktop entries, so it comes after both.
bash "$REPO/scripts/stage-own-apps.sh" "$AIROOTFS" "$STAGE/packages.x86_64"

# --- Bake systemd user services for bakery-managed bread packages -----------
# Historically only breadd.service was hand-committed to skel; every other
# bakery package's service (breadbox-sync, breadmill, breadclipd, ...) was
# silently left out, so those daemons never start on a fresh install/live
# boot until the user re-runs `bakery install` (which needs network).
# Units come from installed.json plus local unit files whose ExecStart is a
# lockfile binary (installed.json has omitted breadcrumbs.service before).
# The cached bakery index is metadata only: it must not add services the
# installed snapshot does not have. A newer index next to an older installed
# snapshot used to inject breadbug-status.service and abort the bake because
# no local unit file existed. Units go to /usr/lib/systemd/user with
# ExecStart rewritten to /usr/local/bin. Recreate whichever
# *.target.wants enable symlink bakery created locally (or that skel
# already ships), and write /etc/systemd/user/*.wants/ (--global).
# Hand-committed skel units (breadd.service carries a
# RuntimeDirectoryPreserve=yes fix not yet upstreamed) are the source
# for that unit and also get their ExecStart rewritten in skel.
echo "=== baking bakery service units into /usr/lib/systemd/user ==="
SYSTEMD_USER_DIR="$LAPTOP_HOME/.config/systemd/user"
SKEL_SYSTEMD="$SKEL/.config/systemd/user"
install -d -m 0755 "$IMAGE_UNITS"
# installed.json on the builder can omit a service even when a local unit file
# exists (breadcrumbs has done this). Add those lockfile units so every baked
# daemon can be --global enabled, but never take services from the index.
mapfile -t SERVICE_UNITS < <(python3 "$REPO/scripts/select-bakery-user-units.py" \
  "$SKEL/.local/state/bakery/installed.json" \
  "$BAKERY_INDEX" \
  "$SYSTEMD_USER_DIR" \
  "${BREAD_BINS[@]}"
)
if [[ ! " ${SERVICE_UNITS[*]} " =~ " breadd.service " ]]; then
  echo "ERROR: breadd.service not in the bakery unit list: refusing to bake" >&2
  exit 1
fi
rewrite_exec_start() {
  local src="$1" dest="$2"
  python3 - "$src" "$dest" <<'PY'
import os, sys
src, dest = sys.argv[1], sys.argv[2]
text = open(src).read()
lines = []
for line in text.splitlines():
    if line.lstrip().startswith("ExecStart="):
        key, rest = line.split("=", 1)
        argv = rest.split()
        if argv:
            name = os.path.basename(argv[0])
            argv[0] = "/usr/local/bin/" + name
            line = key + "=" + " ".join(argv)
    lines.append(line)
out = "\n".join(lines)
if text.endswith("\n"):
    out += "\n"
os.makedirs(os.path.dirname(dest), exist_ok=True)
with open(dest, "w") as f:
    f.write(out)
PY
}
for unit in "${SERVICE_UNITS[@]}"; do
  [[ -n "$unit" ]] || continue
  if [[ -f "$SKEL_SYSTEMD/$unit" ]]; then
    src="$SKEL_SYSTEMD/$unit"
    echo "  $unit using committed skel unit as source"
  else
    src="$SYSTEMD_USER_DIR/$unit"
    if [[ ! -f "$src" ]]; then
      echo "ERROR: $unit listed as a bakery service but not found at $src" >&2
      echo "Refusing to bake an image whose daemons will never start." >&2
      exit 1
    fi
  fi
  rewrite_exec_start "$src" "$IMAGE_UNITS/$unit"
  if [[ -f "$SKEL_SYSTEMD/$unit" ]]; then
    rewrite_exec_start "$src" "$SKEL_SYSTEMD/$unit"
  fi
  for base in "$SYSTEMD_USER_DIR" "$SKEL_SYSTEMD"; do
    [[ -d "$base" ]] || continue
    for wants_dir in "$base"/*.target.wants; do
      [[ -e "$wants_dir" || -L "$wants_dir" ]] || continue
      [[ -L "$wants_dir/$unit" ]] || continue
      target_name="$(basename "$wants_dir")"
      install -d -m 0755 "$IMAGE_UNITS/$target_name"
      ln -sf "../$unit" "$IMAGE_UNITS/$target_name/$unit"
    done
  done
  # systemctl --global enable equivalent: /etc/systemd/user/<WantedBy>.wants/
  # so the live image and a later useradd inherit the unit without a per-home
  # enable. Vendor wants above are extra; this is what --global writes.
  python3 - "$IMAGE_UNITS/$unit" "$AIROOTFS/etc/systemd/user" "$unit" <<'PY'
import os, sys
unit_path, etc_user, unit = sys.argv[1:]
in_install = False
targets = []
for line in open(unit_path):
    s = line.strip()
    if s.startswith("[") and s.endswith("]"):
        in_install = s == "[Install]"
        continue
    if in_install and s.startswith("WantedBy="):
        targets.extend(t for t in s.split("=", 1)[1].split() if t)
for target in targets:
    wants = os.path.join(etc_user, f"{target}.wants")
    os.makedirs(wants, exist_ok=True)
    dest = os.path.join(wants, unit)
    if os.path.lexists(dest):
        os.remove(dest)
    os.symlink(f"/usr/lib/systemd/user/{unit}", dest)
    print(f"  global enable {unit} -> {dest}")
PY
  echo "  baked $unit -> $IMAGE_UNITS/$unit"
done

# Document the baked set. The committed preset is the fallback; the staged
# copy lists whatever this bake actually shipped.
preset_dest="$AIROOTFS/usr/lib/systemd/user-preset/90-bos-bakery.preset"
install -d -m 0755 "$(dirname "$preset_dest")"
{
  echo "# Bakery systemd --user units baked into this image."
  echo "# Applied by systemctl --global enable (post-install + live setup)"
  echo "# so a later useradd starts them on first login."
  echo "# breadclipd is also started from hyprland.lua: WantedBy="
  echo "# graphical-session.target is not reached on BOS (no uwsm)."
  for unit in "${SERVICE_UNITS[@]}"; do
    [[ -n "$unit" ]] || continue
    printf 'enable %s\n' "$unit"
  done
} >"$preset_dest"
echo "  wrote $preset_dest"

# mkarchiso resets every airootfs file to 0644, so executables must be declared
# in profiledef.sh's file_permissions array or they ship non-executable and the
# exec-once launches fail with "permission denied". Inject a 0755 entry for each
# baked bakery binary right after the array opener (bos-* bins are already
# listed; keeps the bakery list in one place, the lockfile).
perm_file="$(mktemp)"
for b in "${BREAD_BINS[@]}"; do
  printf '    ["/usr/local/bin/%s"]="0:0:755"\n' "$b" >>"$perm_file"
done
sed -i "/^file_permissions=(/r $perm_file" "$STAGE/profiledef.sh"
rm -f "$perm_file"
echo "=== file_permissions after injection ==="; grep -A40 '^file_permissions=(' "$STAGE/profiledef.sh"

# Pin one timestamp for the whole build. Without this, mkarchiso derives the
# boot-config UUID (%ARCHISO_UUID%) when it starts and the iso9660 volume UUID
# when xorriso writes the image at the end; on a slow build these diverge by
# the build duration, so the initramfs searches /dev/disk/by-uuid/<wrong-uuid>,
# never finds the medium, and drops to a recovery shell. Fixing the epoch makes
# both derive from the same instant (and makes builds reproducible).
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(date +%s)}"
echo "SOURCE_DATE_EPOCH=$SOURCE_DATE_EPOCH ($(date -u -d "@$SOURCE_DATE_EPOCH" +%Y-%m-%d-%H-%M-%S-00))"

# The installer is part of this repo. It is built as the user who called sudo, so
# that its build folder does not end up belonging to root.
echo "=== building the installer ==="
as_builder=(env)
[ -z "${SUDO_USER:-}" ] || as_builder=(sudo -u "$SUDO_USER" -H env)
(cd "$REPO/installer" && "${as_builder[@]}" cargo build --release --locked)
install -m 0755 "$REPO"/installer/target/release/{bos-install,bos-installer} "$IMAGE_BIN/"
if [[ -f "$REPO/THIRD_PARTY_NOTICES.txt" ]]; then
  install -Dm644 "$REPO/THIRD_PARTY_NOTICES.txt" "$IMAGE_SHARE/licenses/bos/THIRD_PARTY_NOTICES.txt"
fi

echo "=== running mkarchiso ==="
# Fail closed: a previous kill -9 (untrappable, mounts left behind) aborts here
# with the unmount hint instead of deleting across mounts.
safe_rmtree "$WORK"
mkdir -p "$OUT"
mkarchiso -v -w "$WORK" -o "$OUT" "$STAGE"

# A prebuilt installer can fall behind the libraries Arch ships, and then the
# ISO boots and cannot install. Check that it and Knead can load what they need.
unresolved="$(chroot "$WORK/x86_64/airootfs" bash -c \
  'ldd /usr/local/bin/bos-install /usr/local/bin/bos-installer /usr/local/bin/knead /usr/local/bin/bread-shell 2>&1' \
  | grep 'not found' | sort -u || true)"
if [[ -n "$unresolved" ]]; then
  echo "ERROR: the installer or Knead cannot load a library (rebuild it):" >&2
  printf '%s\n' "$unresolved" >&2
  rm -f -- "$OUT"/*.iso
  exit 1
fi

echo "=== RESULT ==="
if ls -lh "$OUT"/*.iso 2>/dev/null; then echo "ISO BUILT OK -> $OUT"; else echo "ISO BUILD FAILED"; exit 1; fi
