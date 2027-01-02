# Changelog

For installation and recovery, see the [BOS overview](README.md). For builds
and verification, see the [maintainer notes](docs/release-notes.md).

This log starts at 0.6.2. See [earlier tags](https://git.breadway.dev/Breadway/bos/tags)
for older releases. Package versions come from each tag’s [lockfile](iso/bread-lockfile.toml).

<a id="toc"></a>

## Contents

- [Latest release at a glance: 0.6.3](#latest-at-a-glance):
  what changed, and how it affects you
- [Unreleased](#unreleased-section)
- [0.6.3 - 2026-11-12](#release-063)
  - [Upgrade notes for 0.6.3](#release-063-upgrade-notes)
  - [Individual app updates in 0.6.3](#release-063-package-updates)
- [0.6.2 - 2026-09-19](#release-062)
  - [0.6.2 in plain terms](#release-062-plain-terms)
  - [Individual app updates in 0.6.2](#release-062-package-updates)
- [Maintainer release notes](docs/release-notes.md)

<a id="latest-at-a-glance"></a>

## Latest release at a glance: 0.6.3

0.6.3 is the latest release: what changed since 0.6.2. This
is the short version; the [full 0.6.3 notes](#release-063)
below have the detail, and
[individual app updates](#release-063-package-updates) list
every updated app with its old and new version.

### What changed

- The live USB now behaves like an installed system:
  Bluetooth and printing work right away, and there is enough
  writable space for a normal session.
- Locking works for the first time: the screen locks when
  you press Super+Escape, when idle, and before the display
  turns off after eight minutes.
- Reporting a broken app is built in. Super+Shift+B shows you
  exactly what a report would contain before anything is
  sent.
- BOS Settings is more reliable across the board: Wi-Fi stays
  connected, software counts agree, and printers, snapshots,
  Users, firewall, Bluetooth, and About report properly.
- Installing is smoother: encrypted installs boot with a
  single password, Secure Boot installs keep working after
  updates, and a failed install says so and logs why.
- breadmon is gone (breadpad's breadman replaces it), and
  `python-pywal` is no longer installed on new systems.

### How it affects you

- New install or live USB: nothing to do. Everything above
  is included.
- Existing install: update as usual, then check
  [Upgrade notes for 0.6.3](#release-063-upgrade-notes).
  Two small manual steps may apply to you (terminal color
  sequences in `~/.zshrc`, and removing `python-pywal`),
  and the idle-lock fix arrives the next time you save
  Power settings.
- Nothing is sent automatically: bug reports go nowhere
  unless you choose to send them.

<a id="unreleased-section"></a>

## [Unreleased]

### Added

- Knead manages windows and workspaces. The rebuilt Bread apps integrate
  with bread-shell for the panel, launcher and system controls.
- The BOS Installer works offline and previews disk changes before you
  confirm. On UEFI systems it can use free space alongside Windows.
- When available, bread-auth explains which app is asking for administrator
  rights. The live session retains a fallback password prompt.

- UEFI computers now start with rEFInd, and encrypted ones ask for
  the password on the splash screen.
- breadbug, breadbug-gui, and breadbug-launch are now baked into
  the ISO, so the bug reporter behind Super+Shift+B and crash or
  freeze reports is present on the live medium and fresh installs.
- `bos-secureboot-enable` turns Secure Boot on after install in one
  guided command: it creates keys if needed, enrolls them plus
  Microsoft's, signs GRUB and both kernels, and verifies every boot
  file. `--status` shows the live state and `--dry-run` previews the
  plan. See [docs/secure-boot.md](docs/secure-boot.md), including
  why the unsigned installer USB needs Secure Boot off (or keys
  cleared) on a factory machine.

### Fixed

- Live-session X11 sockets (`.X11-unix`, `.ICE-unix`, `.XIM-unix`,
  `.font-unix`) are no longer removed by the stock 1-hour tmpfiles
  age cleanup. Boot-time stale-socket removal is kept.
- Secure Boot no longer fails silently: the installer records its
  outcome, first boot tells you when BOS installed with Secure Boot
  off or signing failed, and `bos-rescue` rebuilds GRUB signed and
  re-signs it on enrolled machines instead of stranding them
  unsigned.
- With an external monitor, BOS Settings display choices are no
  longer ignored: the stock `external-monitors` module now leaves every
  screen that has an entry in `monitors.json` alone, and still arranges
  screens that nobody set up. `bos-refresh-user-config` runs at login
  and replaces an unmodified old copy of the module (and other stock
  config files fixed in a later release) from `/etc/skel`; a file you
  changed is left alone. Existing accounts: see Upgrade notes.

### Security

- Provisioned a dedicated ISO signing identity (expires
  2027-11-12). The legacy signing key is retained so older
  releases stay verifiable; see
  [docs/signed-repo.md](docs/signed-repo.md).

### Upgrade notes

- Display settings with an external monitor: the fixed
  `external-monitors` module is in `/etc/skel` for new accounts, and
  existing accounts keep their own copy. If BOS Settings choices are
  ignored with an external screen, replace
  `~/.config/bread/modules/external-monitors.lua` with the version
  from this release
  (`iso/airootfs/etc/skel/.config/bread/modules/external-monitors.lua`)
  or delete it, then run `bread reload`. At login,
  `bos-refresh-user-config` does this when the old copy is unmodified.

Maintainer-only changes since 0.6.3 are listed in
[docs/release-notes.md](docs/release-notes.md).

<a id="release-063"></a>

## [0.6.3] - 2026-11-12

Plain-language version: [Latest release at a glance](#latest-at-a-glance)
at the top of this file.

### Highlights

- The live image now behaves like the installed system: Bluetooth
  and printing work in the live session, and the live overlay no
  longer runs out of space in ordinary use.
- Encrypted installs boot without a second passphrase prompt, and
  a failed install reports the failure instead of showing success.
- Idle lock actually locks, and the session locks before the
  display turns off after eight minutes idle.
- Super+Shift+B opens a bug reporter that shows exactly what
  would be sent; nothing is sent unless you choose to send it.
- BOS Settings has a large correctness pass: Wi-Fi, package
  counts, printers, snapshots, Users, firewall, Bluetooth, About,
  and power.
- breadmon is removed (breadpad provides breadman), and
  `python-pywal` is dropped for fresh installs. Existing installs:
  see Upgrade notes.

### Added

- Bug reporting for bread apps: Super+Shift+B opens
  breadbug-launch (windowed reporter with a display, terminal
  client otherwise), and a crash or freeze offers to review a
  report via breadbug-notify. Reports are scrubbed of personal
  data, and sending is off by default.
- breadhelp-tour, the GTK4 first-run tour overlay shipped with
  breadhelp 0.3.0. The bake fails if the tour binary is missing,
  so onboarding cannot silently never appear.
- Signed `linux-lts` package staged in the ISO for offline
  installs: installed before mkinitcpio and GRUB generation, and
  saved with sbctl when Secure Boot keys are enrolled.
- `sof-firmware` and `alsa-firmware` for laptop speakers and
  microphones that need Sound Open Firmware or legacy ALSA
  firmware.
- Intel VA-API decoding and Intel/AMD Vulkan drivers, plus
  `vainfo` and `vulkaninfo` for hardware checks.
- `pacman-contrib` with weekly `paccache` cleanup keeping the
  three newest cached versions of each package.
- `bos-restore-snapshot`, to make a selected GRUB snapshot boot
  the installed root while preserving the previous root.
  Snapshot boots get a temporary writable overlay.
- Hyprland settings, monitors, keybinds, autostart, and layer
  rules are read from `$XDG_CONFIG_HOME/hypr` when
  `XDG_CONFIG_HOME` is an absolute path. No change when unset.

### Changed

- Live medium: the writable overlay is 25% of RAM instead of
  256 MiB, Downloads lives on the `/tmp` tmpfs, and core dumps
  stay capped in the live session only. Installed systems keep
  systemd's default coredump policy.
- Live session enables Bluetooth (a no-op without an adapter)
  and the printing service, and generates `en_US.UTF-8` so
  Language and Formats offer a real locale.
- Fresh installs get a clean breadcrumbs default with no pinned
  `connect_wait`, so first-connection timing comes from
  NetworkManager, not the build machine.
- Installer offers only zram swap (no disk swap file or
  partition), reserves UID 1000 for the installed account (the
  live user is 60001), and requires passwords of at least 8
  characters, warning below 12 for encrypted installs.
- Default palette moved from `.cache/wal/colors.json` to
  `.cache/bread/palette.json`, and `.zshrc` imports
  `.cache/bread/sequences` instead of the wal path (honors
  `$XDG_CACHE_HOME`). Fresh installs only; see Upgrade notes.
- Skel seeds `.config/breadpaper/current.json` with the `"*"`
  output set to the default background, so `breadpaper get`
  and the BOS Settings Wallpaper page have something to read
  on fresh installs.
- Keybinds: arrows and H/J/K/L move focus, Shift moves windows,
  Ctrl resizes. Lock is Super+Escape; log out is
  Super+Shift+Escape.
- Snapper keeps 2-20 normal and 4-10 important snapshots,
  pruning older ones at filesystem space thresholds.
- Installer firewall setup persists UFW policy and the enabled
  state without applying rules to the live session;
  `ufw.service` applies them on first boot.
- breadhelp opens at its designed 1040x680 floating size.
- `hl.dsp.window.float` set/unset actions now keep a window
  floating or tiled on repeat calls instead of toggling.

### Fixed

- Idle lock never locked: it checked `pidof breadlock`, which
  is always true because `breadlock listen` runs from login.
  It now matches only a real locker, so Super+L, idle lock,
  and lock-before-suspend work.
- Encrypted installs register a boot keyfile and configure the
  mkinitcpio unlock hook, so GRUB passes the LUKS parameters
  and boot needs no second passphrase prompt.
- Installer finalization failures are recorded and returned to
  Calamares instead of showing the success page, with a full
  log at `/var/log/bos-install.log`.
- BOS Settings: Wi-Fi keeps the connected network connected,
  package counts agree across badge, Home, and Updates, and
  shortcut labels are readable.
- BOS Settings: printers report an empty list instead of a
  dead scheduler, snapshots explain live-session
  unavailability, Users lists the logged-in account, firewall
  renders without a password prompt, Bluetooth refreshes after
  starting, and About reports failed or looping services.
- Bar launcher no longer freezes or loses its grid on resize,
  and notification preferences persist.

### Removed

- breadmon 0.1.5: deprecated and no longer baked into the
  image. Use breadman, provided by breadpad.
- `python-pywal`: dropped from fresh installs now that
  bread-theme extracts palettes natively. Existing installs
  keep it until removed manually; see Upgrade notes.

### Security

- UEFI Secure Boot Setup Mode: the installer builds GRUB with
  shim-lock disabled and SBAT metadata, then enrolls and saves
  signatures for GRUB and the kernel so sbctl can re-sign them
  after updates.
- Repository signing requires a protected exact
  version/SHA-256 policy before signing registry downloads or
  local overrides.

<a id="release-063-upgrade-notes"></a>

### Upgrade notes

- Skel changes apply to new accounts only; existing accounts
  keep their own files. If your `~/.zshrc` still reads
  `~/.cache/wal/sequences`, edit that line to:
  `cat ~/.cache/bread/sequences 2>/dev/null`
  (or the `$XDG_CACHE_HOME` equivalent). Nothing writes the
  wal path any more, so live color sequences stop until this
  is changed.
- `python-pywal` is not removed by upgrading, and it will not
  appear in `pacman -Qtdq` because it was installed explicitly,
  not as a dependency. Check `Required By` in
  `pacman -Qi python-pywal`, then remove it with
  `sudo pacman -Rns python-pywal`. It no longer receives
  updates from `[breadway]`.
- The idle-lock fix reaches existing installs the next time
  Power settings are saved in BOS Settings.

<a id="release-063-package-updates"></a>

### Package updates

Every bread-ecosystem app whose pinned version changed since
v0.6.2, from `iso/bread-lockfile.toml`, with old and new
versions. `breadlock` is a pacman package, not bakery, and
has no pin here.

- **bakery** 0.7.12 -> 0.8.2: release tooling fixes, full
  systemd unit set in index generation.
- **bread-theme** 0.7.12 -> 0.8.2: lockstep with bakery; fixes
  the bar launcher freeze and observer leak.
- **bread** 0.9.0 -> 0.10.1: power-event and battery fixes,
  quieter IPC failure handling, breadbug snapshots and
  launcher.
- **breadbar** 0.4.0 -> 0.4.1: launcher resize/focus fixes,
  persistent notification preferences, live Bluetooth state.
- **breadbox** 0.4.0 -> 0.4.1: launcher freeze fix, persistent
  input and main-loop diagnostics.
- **breadcrumbs** 2.2.0 -> 2.2.1: NetworkManager DNS, profile,
  and exit-node correctness fixes.
- **breadpad** 0.6.0 -> 0.6.1: breadman `--help`/`--version`
  before Tauri starts; theme watcher leaves the retired
  pywal path.
- **breadpaper** 0.1.15 -> 0.2.1: wallpaper tiles keep their
  height; library folder alignment fix.
- **breadclip** 0.3.0 -> 0.4.0: crash and freeze reports go
  to breadbug; `--version` supported.
- **breadshot** 0.1.3 -> 0.1.4: documentation and comment
  cleanup only.
- **bos-settings** 0.9.0 -> 0.10.0: correctness batch across
  Wi-Fi, counts, printers, snapshots, Users, firewall,
  Bluetooth, About, and power.
- **breadhelp** 0.2.7 -> 0.3.0: first stable with
  breadhelp-tour; help content matches current keybinds and
  bug reporter.

Back to [contents](#toc).

<a id="release-062"></a>

## [0.6.2] - 2026-09-19

<a id="release-062-plain-terms"></a>

### In plain terms

**What changed**

- The `[breadway]` software repository became signed and
  verified, boot and session switching stopped flashing a
  bare console, and the shell got a theming overhaul
  (vertical bar, new themes, per-monitor colors).
- breadman was rebuilt, breadclip learned pinning, and
  breadcrumbs talks to NetworkManager directly. Docking a
  laptop into external monitors needs no setup.

**How it affects you**

- Update as usual. If you used semantic search, install it
  again with `bakery install breadsearch`.
- Wi-Fi passwords are no longer exposed in process lists
  or shell history.

### Highlights

- breadsearch and its breadmill indexer are no longer
  installed by default. Semantic search is opt-in with
  `bakery install breadsearch`.
- The `[breadway]` pacman repository is signed and
  GPG-verified end to end.
- Boot and session switching no longer flash a bare text
  console, and the UEFI splash renders.
- Shell theming overhaul: declarative theme manifests,
  per-monitor palettes, a vertical side-docked bar, four new
  built-in themes, and an embedded launcher capsule in the bar.
- breadman rebuilt from GTK4 onto Tauri 2 and Svelte.
- breadclip gained history pinning and config, and pasting
  from history works again. breadcrumbs talks to
  NetworkManager over D-Bus instead of shelling out to
  `nmcli`.
- Docking into external monitors is now zero-config.

### Added

- Vertical (side-docked) bar layout with an embedded launcher
  capsule: keyboard open, query modes, and search-state
  geometry.
- Four built-in shell themes: Loaf, Daylight,
  glass-workbench, and spotlight.
- breadclip clipboard-history pinning and user config,
  watch-driven capture, and a copied-secret ignore heuristic.
- breadcrumbs features: captive-portal detection, scheduled
  profiles, exit-node failover, 802.1x, and per-network DNS.
- External-monitors bread module for zero-config docking.
- `bread init` Hyprland layer-rule integration in the bread
  package.

### Changed

- breadman (in the breadpad package) rebuilt from GTK4 onto
  Tauri 2 and Svelte; breadpad and breadman windows bind
  per-output CSS instead of one shared stylesheet.
- bos-settings redesigned around hub navigation, with
  per-monitor wallpaper and a shell-theme picker; the window
  titlebar is gone.
- `bread-emit` and `bread-module-host` moved from optional to
  required in the BOS lockfile. bread 0.9.0 already shipped
  both.
- `python-pywal` republished to `[breadway]` after Arch
  dropped it from `[extra]`, which had broken ISO builds.
  Removed again in 0.6.3; see there.

### Fixed

- Console flash at boot and session handoff eliminated:
  `plymouth-quit` retains the splash frame, `getty@tty1` is
  masked, and tty1 is blanked around the Hyprland handoff.
- UEFI plymouth splash now renders: GRUB entries carry
  `quiet splash`, matching the BIOS boot path.
- GTK4 transparent layer-shell surfaces no longer draw as
  opaque black: the cairo renderer workaround is set, and
  the shell layer rules bread-theme generates (blur,
  ignore-alpha, per-namespace motion) are now applied.
- breadclip history popup returns keyboard focus, so pasting
  from history has somewhere to go; its overlay and the
  breadbox launcher overlay are no longer opaque.
- breadbox re-reads its theme on each popup open instead of
  once per process.
- bos-settings accent color no longer silently falls back to
  a stale global palette on multi-monitor setups.
- breadbar no longer leaks a zombie process when it restarts
  itself; workspace-pill and chip animation fixes included.
- bakery: a failed data-archive download no longer aborts
  the whole install.
- Post-install audit: the target UID is resolved after the
  live user is deleted (Snapper and skel hit the right
  account), and the Calamares internet check no longer
  blocks.
- `breadlock listen` autostarts after install,
  `bakery update` runs through `sudo -n`/`pkexec`, and
  the avahi socket is smoke-tested.

### Removed

- breadsearch and breadmill dropped from the default
  install (lockfile, systemd preset, autostart, launcher).
  Install with `bakery install breadsearch` if wanted.

### Security

- Wi-Fi passwords no longer leak into argv or shell
  history: breadcrumbs feeds the PSK to `nmcli --ask` on
  stdin and can join networks password-free, and breadbar
  stopped passing passwords on its command line.
- `bread-module-host` canonicalizes path grants and execs
  without a shell.
- bos-settings hardens privileged command operands against
  injection.
- `[breadway]` flipped to the signed, GPG-verified
  `dl.breadway.dev/arch` endpoint, trusted by the ISO, the
  live medium, and Calamares installs.

<a id="release-062-package-updates"></a>

### Package updates

Every bread-ecosystem app whose pinned version changed since
v0.6.1, from `iso/bread-lockfile.toml` at both tags, with old
and new versions. `breadlock` is a pacman package, not
bakery, and has no pin here.

- **bakery** 0.7.3 -> 0.7.12: lockstep with bread-theme;
  failed data-archive downloads no longer abort installs.
- **bread-theme** 0.7.3 -> 0.7.12: declarative shell-theme
  manifests, per-output palettes, vertical bar, four new
  themes.
- **bread** 0.8.0 -> 0.9.0: `bread init` layer rules;
  module-host security fix (see Security).
- **breadbar** 0.3.2 -> 0.4.0: vertical layout, embedded
  launcher capsule, notification/OSD polish, password-leak
  fix.
- **breadbox** 0.3.2 -> 0.4.0: shared launcher crate;
  opaque-overlay and theme-refresh fixes.
- **breadcrumbs** 2.1.8 -> 2.2.0: NetworkManager over
  D-Bus, PSK handling fix, captive-portal/schedule/
  exit-node batch.
- **breadclip** 0.2.3 -> 0.3.0: pinning and config; history
  focus and opaque-overlay fixes.
- **bos-settings** 0.8.1 -> 0.9.0: command-injection
  hardening, hub navigation, per-monitor wallpaper and
  theme picker.
- **breadpad** 0.5.2 -> 0.6.0: breadman rebuilt on Tauri 2
  and Svelte; per-output CSS binding.
- **breadpaper** 0.1.13 -> 0.1.15: per-monitor wallpaper
  state sync and pruning.
- **breadmon** 0.1.4 -> 0.1.5: unsaved-edit guards and
  coalesced undo.
- **breadhelp** 0.2.5 -> 0.2.7: copy matches live keybinds
  and opt-in breadsearch; silent autostart skips the
  window.
- **breadshot** 0.1.3: unchanged since v0.6.1.
- **bread-emit**, **bread-module-host**: optional to
  required (see Changed).
- **breadsearch** 0.3.2: dropped from the lockfile and
  default install (see Removed).

Back to [contents](#toc).

[Unreleased]: https://github.com/Breadway/bos/compare/v0.6.3...main
[0.6.3]: https://github.com/Breadway/bos/compare/v0.6.2...v0.6.3
[0.6.2]: https://github.com/Breadway/bos/compare/v0.6.1...v0.6.2
