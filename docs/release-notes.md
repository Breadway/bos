# BOS maintainer release notes

Release-engineering detail behind [CHANGELOG.md](../CHANGELOG.md):
build and CI internals, verification scripts, and known
release-time issues. User-facing change belongs in the
changelog; detail that only affects how releases are built or
verified belongs here.

## Updating the changelog

Refresh the `[Unreleased]` section of `CHANGELOG.md` as
user-facing work lands, in Keep a Changelog categories, then
rename it to the release tag (with date) at tag time. At tag
time, also replace the top Latest-release-at-a-glance block in
`CHANGELOG.md` with the new release's plain-language summary,
and update the Contents links and their anchors. Package
version pairs come from `iso/bread-lockfile.toml` at the two
tags being compared; check them against both tags, not from
memory. Keep bullets short, state each fact once, and put
build, CI, and test-harness detail here instead.

## Unreleased (after v0.6.3)

- Nested headless test harness (BOS-90, `02b7f39`): nested
  Hyprland runs against private Weston and Sway headless
  hosts again. `scripts/test-nested-headless.sh` drives both
  through the test-only `scripts/wayland-compat-proxy.py`,
  which caps wl_compositor and xdg_wm_base registry versions
  at 5 (unit check:
  `scripts/tests/test-wayland-compat-proxy.py`). Rationale
  and usage: `docs/validation/nested-headless.md`.
- CI container pin (`d4a7877`, `3dea36b`, merge `57dd2b1`):
  all six container workflows moved from the mutable `archlinux:latest`
  selector to `archlinux:base-20261213.0.638843` with its
  manifest digest (BVUS-001).
- ISO signing identity (`e0b744b`): dedicated ISO key
  `D8DC95F54E98E10F1CE1B6216BC0A8175D877835` (expires
  2027-11-12) provisioned as `KEYS.asc`; the legacy shared
  key is kept at `KEYS-legacy-56203B86.asc` so older releases
  stay verifiable. The repository identity
  (`breadway-repo.asc`) is untouched. Activation status,
  including the still-open repository key isolation step, is
  recorded in `docs/signed-repo.md`.
- Live X11 tmpfiles (BOS-131, `527f055`): the stock
  `/usr/lib/tmpfiles.d/x11.conf` is overridden in airootfs
  (`iso/airootfs/etc/tmpfiles.d/x11.conf`) with `D` rules
  that keep boot-time stale-socket removal and drop the
  1-hour age cleanup. Nested harnesses disable Xwayland
  because nested teardown unlinked the live X0 socket;
  rationale in `docs/validation/nested-headless.md`. Check
  with `scripts/test-live-x11-tmpfiles.py`.

## 0.6.3 engineering notes

- `build-local.sh` signal safety: interrupting a bake used
  to leave mkarchiso chroot bind mounts behind, and a
  follow-up work-dir removal walked into the mounted host
  devtmpfs and deleted device nodes (`/dev/null`,
  `/dev/kvm`). Every exit path now unmounts first and only
  removes a tree proven free of mounts, refusing loudly
  otherwise. A `kill -9` still needs a manual unmount.
  Check with `scripts/test-build-cleanup.sh`.
- breadhelp content resolution: breadhelp 0.2.7 resolves
  guides from `/usr/share/breadhelp/content` while the bake
  installed them under `/usr/local/share`; the old
  existence-only check passed with zero readable guides.
  The image now carries a compatibility path, and bake/CI
  resolve the merged guide list and require one readable
  body. Check with
  `python3 scripts/tests/test-breadhelp-content-check.py`.
- Coredump scope: the live medium's coredump-disable
  drop-in was copied to installed systems by unpackfs, so
  installs silently stopped writing cores and hid crashes
  from breadbug. The live session still caps cores to
  protect its RAM overlay. Check with
  `python3 scripts/test-live-coredump-scope.py`.
- Live locale: the live session generates `en_US.UTF-8`
  and sets `LANG=en_US.UTF-8`; Calamares still appends the
  install-time choice. Check with
  `python3 scripts/test-live-locale.py`.
- Live Bluetooth: bluez's unit is conditional on
  `/sys/class/bluetooth`, so enabling it in the live
  session is a no-op without an adapter. Check with
  `python3 scripts/test-live-bluetooth.py`.
- `hl.dsp.window.float` shim: Hyprland's Lua binding only
  understands toggle/enable/disable, so the documented
  set/unset actions silently toggled. BOS installs a small
  action shim at config load. Check with
  `scripts/test-window-float.lua` or
  `scripts/test-window-float-headless.sh`.
- Live overlay incident: archiso's 256 MiB overlay was
  exhausted in under an hour by one download, a browser
  cache, and 192 crash dumps. Check with
  `python3 scripts/test-live-overlay-config.py`.
- The bake trusts the `[breadway]` repository key in a
  temporary pacman keyring removed on exit; the build
  host's keyring is unchanged. Local builds stage
  lockfile-pinned binaries from the signed index by
  default; `BAKE_FROM_HOME=1` is the opt-in development
  override.
- Signing policy mechanics: a protected exact
  version/SHA-256 policy is required before signing
  registry downloads or local overrides. Packaging
  workflows emit unapproved build provenance for review;
  registry writers cannot advance trust. Actions prepare
  unsigned ISO draft and repository candidates; private
  signing keys stay on separate offline hosts with
  distinct expiring identities and pinned-fingerprint
  checks. See `docs/signed-repo.md`.
- NVIDIA setup: exact supported PCI IDs are classified,
  legacy/unknown GPUs are refused, open modules or DKMS
  are chosen with kernel headers, and a read-only dry-run
  plan is recorded at first boot for Settings.
- Bakery Snapper pairing: numbered bakery pre/post
  snapshots are paired including failed updates instead of
  orphaning pre snapshots. Bakery transaction snapshots
  for direct and Packages updates turn on once bakery's
  Snapper support ships; bos-update keeps a paired
  fallback for older bakery builds.
- breadhelp-tour enforcement (BOS-105): the bake installs
  `breadhelp-tour` alongside breadhelp 0.3.0, and
  `scripts/ci-stage-bakery.py` turns a missing tour into a
  hard bake error from that pin on.
- Follow-up idea, not implemented: BOS has no
  post-upgrade hook mechanism that could rewrite a user's
  `.zshrc` safely (bakery `post_install` runs on every
  install with no upgrade concept). A real fix would be a
  one-time, opt-in migration (for example a pacman
  `post_upgrade` action on the meta-package) that edits
  `.zshrc` only if it still contains the exact stock
  `~/.cache/wal/sequences` line, skipping customized
  files silently and logging the change.

## 0.6.2 engineering notes

- CI hardening: the `[breadway]` repo is signed as the
  runner user instead of root (fixing an
  unreadable-signature publish failure), signed-repo
  publish no longer fails on a signature chmod, and the
  internal runner hostname is scrubbed from public
  workflow files.
- Known issue at release time (ECO-28): the self-hosted
  CI runner's release-track workflows had a concurrency
  bug where a fixed, non-`mktemp` temp path could be
  wiped by a concurrent job's cleanup. Tracked upstream
  and not yet fixed at release time; it did not affect
  what shipped because every promotion in that release
  was individually verified live before being pinned.
- Version-pair correction: the previous changelog listed
  seven wrong 0.6.2 from-versions (breadbar, breadbox,
  breadclip, bos-settings, breadpad, breadpaper, and
  breadhelp, each one patch version high) and one wrong
  0.6.3 from-version (breadpaper `0.2.0`, actually
  `0.1.15`). All pairs in the rewritten changelog were
  verified against `iso/bread-lockfile.toml` at the
  `v0.6.1`, `v0.6.2`, and `v0.6.3` tags.
- Traceability refs from the previous changelog, not
  carried into the new one: BAR-58 (bread-theme launcher
  freeze, 0.6.3), and #12 (breadsearch drop), #13 (console
  flash), #17 (UEFI splash) for 0.6.2. See git history.
- `python-pywal` context: at 0.6.2 bread-theme still
  shelled out to `wal` for palette extraction, so
  `python-pywal` was republished to `[breadway]` after
  Arch dropped it from `[extra]`. 0.6.3 removed it once
  bread-theme extracted palettes natively.
