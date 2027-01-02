# BOS: Bread Operating System

An Arch-based desktop distribution built on **Knead**, Bread's Wayland
compositor, that ships the [bread
ecosystem](https://git.breadway.dev/Breadway) preconfigured. One install
produces a themed, bootable Wayland desktop: no manual Arch bootstrap, no
wiring up dotfiles, no per-tool bakery installs.

> This file is the product as the tree ships it. [DESIGN.md](DESIGN.md) is the
> original plan, kept as history; several of its sections (in-tree GTK
> bos-settings, bakery-at-post-install, A/B as if it were current) are not
> how the ISO works today.

## What you get

- **Compositor**: **Knead**, Bread's own Wayland compositor, configured from
  `~/.config/knead/` (`settings.json`, `binds.json`, `rules.json`,
  `monitors.json`, `autostart.json`, `look.json`, plus optional Lua): curated
  keybinds, smooth animations, blur, rounded corners, and bread-theme colours
  (native palette extraction from the wallpaper) on a black base.
- **Desktop shell**: `bread-shell`, built into Knead, provides the bar,
  launcher and search, panels, notifications, clipboard history, notes and
  tasks, screenshots, screen recording, scenes, automations, widgets,
  wallpaper and look settings, and the drop shelf. See
  [Desktop shell](#desktop-shell) for everything it does.
- **bread ecosystem**, baked into `/usr/local` from bakery-managed binaries
  (no network needed at install time; per-user bakery state is seeded in
  `/etc/skel`): the `bread`/`breadd` automation daemon
  (`bread-emit` / `bread-module-host` when the stable bread release publishes
  them), `bread-shell` (the Knead desktop shell), `breadclip` (clipboard
  history), `breadcrumbs` (Wi-Fi profiles), `breadpad`/`breadman` (notes),
  `bread-theme` (the shared palette engine), `breadhelp` (onboarding +
  cheatsheet), `bos-settings` (control panel), and the `bakery` package
  manager. Most of those apps are zero-config on first boot; breadcrumbs
  networks are user-filled after install. Semantic file search (`breadsearch`
  / `breadmill`) is not installed by default: add it with
  `bakery install breadsearch`. See
  [below](#the-bread-ecosystem).
- **First-class apps**: `breadedit` (text editor), `breadweb` (web browser),
  `breadbin` (files), `breadview` (image viewer) and `breadcalc`
  (calculator). See [First-class apps](#first-class-apps).
- **breadlock** (lock screen + greeter) is the one bread\* app that ships as
  **pacman**, not bakery; it needs a root-owned PAM service.
- **bos-settings**: a **Slint** control panel (standalone bakery product, not
  a member of this repo). Configures every bread\* app non-destructively, plus
  snapshots, bakery/pacman updates, and day-to-day machine administration.
- **Login**: greetd + `breadgreet` (under `cage`) → Knead session.
- **Terminal shell**: Zsh with the Powerlevel10k prompt. Upstream reports
  limited maintenance and says most bugs may not be fixed. BOS knowingly keeps
  its pinned in-house package as the shipped default; review upstream support
  before updating the pin or choosing a replacement.
- **Boot splash**: Plymouth `bos` theme (logo + spinner, black background).
- **Theming**: global dark across GTK3 (Adwaita-dark), GTK4/libadwaita
  (`color-scheme: prefer-dark`), and Qt (qt5ct/qt6ct Fusion dark); Papirus-Dark
  icons; Bibata cursor.
- **Apps**: kitty, nautilus (+ gvfs), Zen browser, VLC, loupe, file-roller, and a
  text editor and calculator: breadedit and breadcalc in images that have them,
  otherwise GNOME's. File associations are wired in `mimeapps.list`.
  `yay` ships for AUR access beyond bakery + `[breadway]`.
- **Hardware**: pipewire audio, NetworkManager, BlueZ + blueman, CUPS printing
  with avahi mDNS discovery, TLP power management, fwupd firmware updates.
  Mesa only; **NVIDIA proprietary drivers are not included** and NVIDIA is
  unsupported out of the box (see [docs/hardware.md](docs/hardware.md)).
- **Resilience**: btrfs + snapper + snap-pac + grub-btrfs snapshots on every
  pacman transaction (**root `@` only**; snapper does not cover `@home`);
  snapshots boot writable through a temporary overlay, and
  `bos-restore-snapshot <number>` makes a chosen snapshot the new `@` root.
  Home backup is **Settings → Backup** (restic, local path or SFTP); zram
  swap; ufw firewall (deny-incoming, mDNS allowed). See
  [docs/hardware.md](docs/hardware.md).
- **Security**: optional full-disk encryption is **LUKS2** on UEFI and **LUKS1** on
  BIOS (GRUB cannot unlock LUKS2 + Argon2id). Secure Boot is **self-signed** via `sbctl`, not a
  Microsoft-signed shim: the installer enrolls keys automatically when the
  firmware is in Setup Mode, and first boot tells you when BOS
  installed with Secure Boot off. Either way, `sudo bos-secureboot-enable`
  finishes enrollment later. See [docs/secure-boot.md](docs/secure-boot.md).

## What ships vs what does not

| Channel | What |
|---------|------|
| **Bakery, required** | `bakery`, `bread` / `breadd`, `breadcrumbs`, `breadpad` / `breadman`, `bread-theme`, `breadclip` / `breadclipd`, `bos-settings`, `breadhelp` (+ breadhelp content under `/usr/local/share/breadhelp/`) |
| **Compositor and shell** | `knead` (includes the `bread-shell` desktop shell) |
| **Bakery, optional** | `breadweb`, `breadedit`, `breadbin`, `breadcalc`, `bread-emit`, `bread-module-host`: baked when the verified stable index publishes them; skipped (not a failed bake) until bread ships them |
| **pacman (`packages.x86_64`)** | `breadlock`, plus the rest of the distro (Zen, kitty, …) |
| **Not shipped (installable)** | `breadsearch` / `breadmill` (semantic file search): not baked, add it after install with `bakery install breadsearch` |
| **Not shipped** | `breadcast`, `breadarr` |
| **Deprecated** | `breadmon`: removed from the image; use BOS Settings → Displays for monitor layout |

The baked name list is [`iso/bread-lockfile.toml`](iso/bread-lockfile.toml)
(plus optional `[versions]` / `[[pin]]` so CI fetches
`https://dl.breadway.dev/<pkg>/<ver>/...`). `build-local.sh` fails if any
**required** binary is missing from the staging home.

## Repo layout

This is an **ISO + installer + skel** repo. The only Cargo workspace is
`installer/`. There is no `bos-settings/` member; bos-settings and breadhelp live in their own
repos and arrive via bakery.

```
bos/
├── iso/                           # archiso profile
│   ├── bread-lockfile.toml        # bakery bins + optional version pins
│   ├── profiledef.sh
│   ├── packages.x86_64            # live + installed pacman set
│   └── airootfs/                  # files overlaid onto the image
│       └── etc/
│           └── skel/              # live user defaults (knead, kitty, gtk, …)
├── installer/                     # the installer: engine (bos-install) + Slint window (bos-installer)
├── packaging/                     # in-house PKGBUILDs for AUR-only deps
│   ├── bibata/
│   ├── powerlevel10k/
│   └── yay-bin/
├── dotfiles/                      # STALE, not the live skel; see its README
├── scripts/
│   ├── ci-stage-bakery.py     # CI: minisign-verified index → $LAPTOP_HOME
│   ├── ci-verify-bake.sh      # CI: read-only checks before mkarchiso
│   ├── ci-publish-signed-repo.sh  # CI: signed [breadway] repo → /srv/breadway-dl/arch
│   └── smoke-test.sh
├── docs/
│   ├── hardware.md                # Mesa only, NVIDIA, grub-btrfs recovery
│   └── signed-repo.md             # dl.breadway.dev/arch signing
├── .forgejo/workflows/            # CI: AUR republish + signed repo + tagged ISO
├── build-local.sh                 # native ISO build for this machine
├── README.md
└── DESIGN.md                      # historical plan
```

Live binds and session settings are the skel desktop JSON (`binds.json`,
`settings.json`, `monitors.json`, `autostart.json`); Knead imports them into
`~/.config/knead/` on first start. Knead's window rules live in
`iso/airootfs/etc/skel/.config/knead/rules.json`, and breadhelp uses the same
entries for its cheatsheet.
`Super+Escape` locks the session; `Super+Shift+Escape` logs out, matching the
modifier pattern used for directional window actions. `Super+Shift+B` opens
breadbug-launch to report a problem with a bread app (windowed when a display
is available, terminal otherwise).

## Branches and remotes

Single-trunk: work on **`main`** via short-lived `feature/*` / `fix/*`
branches. **`stable`** is a marker branch CI fast-forwards to the latest
non-RC release tag; do not land work there by hand.

Dual remotes:

- **`origin`**: GitHub (`https://github.com/Breadway/bos.git`), authoritative
- **`forgejo`**: `git.breadway.dev`, a copy that is made from GitHub on a timer

Push `origin` only.

## Building the ISO

`build-local.sh` builds the image natively (no container). By default it
downloads the lockfile-pinned bakery binaries into a temporary home, checking
the signed index and artifact hashes before copying the binaries + breadhelp
content into the image at `/usr/local` (bins, share/data, desktop files,
licenses) and `/usr/lib/systemd/user` (units). Per-user bakery state
(`installed.json` + index cache) is seeded in `/etc/skel`. To bake your
currently installed bakery versions for local development, set
`BAKE_FROM_HOME=1`.
The `[breadway]` repository key is trusted in a temporary build keyring; the
host pacman keyring is left unchanged.
User units are `systemctl --global enable`'d so a later `useradd -m`
starts them on first login. BOS opts in via `/etc/bakery/config.toml`
(`prefix = "/usr/local"`); default bakery without that file is still
`~/.local`. Snapper `@` snapshots include `/usr/local`; recovery is
still grub-btrfs, not `snapper rollback`.

```sh
sudo ./build-local.sh              # release-quality (xz squashfs)
sudo FAST_BUILD=1 ./build-local.sh # fast dev iteration (zstd squashfs)
sudo BAKE_FROM_HOME=1 ./build-local.sh # use this user's installed versions
```

The ISO lands in `out/bos-<date>-x86_64.iso`. The script pins
`SOURCE_DATE_EPOCH` (reproducible UUIDs), rewrites the `[breadway]` repo URL
to the Tailscale-reachable Forgejo registry for the build, and **exits
non-zero** if any **required** lockfile binary (or breadhelp content) is
missing. Optional bins are skipped with a warning.

CI and default local builds stage a temporary home from the **minisign-verified**
stable bakery index (`index.json` + `index.json.minisig`) and prefer lockfile
`[versions]` URLs (`https://dl.breadway.dev/<pkg>/<ver>/...`) when set, so two
bakes of the same commit fetch the same bits. The temporary local staging home
is removed when the build exits. `BAKE_FROM_HOME=1` opts into copying the
builder's existing installation instead.

### Why some packages are in-house

`zen-browser-bin`, `bibata-cursor-theme`, and `yay-bin` are AUR-only. BOS keeps a PKGBUILD for each under `packaging/` and republishes
the built package to the `[breadway]` repo via a Forgejo Actions workflow
(built on the self-hosted runner, published with a scoped registry
token). Zen stable releases are checked every six hours and published to
`[breadway]` when the signed repository is behind; the watcher checks the
archive against GitHub's release-asset digest before building it.
`[breadway]` is **not** where bakery/the desktop shell/bos-settings live.

### Verifying a release

ISOs from 0.6.3 on include `SHA256SUMS` and `SHA256SUMS.asc` signed by
`D8DC95F54E98E10F1CE1B6216BC0A8175D877835`, the ISO-only key at
[`KEYS.asc`](KEYS.asc) (expires 2027-11-12). Releases before 0.6.3 were signed
by the legacy shared key `56203B86A110695AE7F310934AF3323D678EB5E2`, preserved
at [`KEYS-legacy-56203B86.asc`](KEYS-legacy-56203B86.asc). The repository public
key is separately installed at `/etc/pacman.d/breadway-repo.asc`.

ISO builds prepare unsigned **draft candidates**; publication requires a
signature from the separate offline ISO identity. Signing scripts refuse to
reuse the repository identity. See [signing activation and rotation](docs/signed-repo.md).

For a published release, import its matching public key, then verify both the
checksum signature and the downloaded bytes:

```sh
gpg --import KEYS.asc
gpg --verify SHA256SUMS.asc SHA256SUMS
sha256sum -c SHA256SUMS
```

## Testing in a VM

A reusable, GPU-accelerated launcher lives at `~/bos-vm/run.sh`:

```sh
~/bos-vm/run.sh install   # boot the ISO installer (target disk attached)
~/bos-vm/run.sh           # boot the installed system from the disk
```

It uses KVM + `-cpu host`, 8 GiB / 8 vCPU, and `virtio-vga-gl` with
`-display gtk,gl=on` (virgl); 3D acceleration is essential for a smooth
Knead session in QEMU. The disk lives on NVMe (not the tmpfs `/tmp`) to
avoid memory pressure.

Post-install, `scripts/smoke-test.sh` (run as the installed user) checks
subvolumes, services, bakery bins on PATH, breadhelp content under
`/usr/local/share/breadhelp/content`, and that bakery user units are
`--global` enabled (or the preset / wants files exist).

## Second account

Bakery desktop apps live in `/usr/local`, shared, already on PATH. A later
account does **not** get a private copy of those binaries.

`/etc/default/useradd` keeps `SKEL=/etc/skel`. Stock `useradd -m` is enough:

```sh
sudo useradd -m alice
sudo passwd alice
```

- **Apps**: `/usr/local/bin` (and `/usr/local/share`), already there.
- **Session files**: `useradd -m` copies `/etc/skel` (Knead, bread
  config, bakery `installed.json` + index cache) so first login has a
  session. Skel does not contain bakery binaries.
- **Daemons**: `breadd`, `breadclipd`, `breadcrumbs`,
  … are `systemctl --global enable`'d at install (and on
  the live image). Creating a user starts them on first login.
  (`bakery install breadsearch` adds and enables `breadmill.service` too.)
- **Login**: greetd/breadgreet lists any local user with a login shell
  (`SHELL=/usr/bin/zsh` is the useradd default).

`breadclipd` is WantedBy=`graphical-session.target`. BOS does not activate
that target (no uwsm), so Knead still `systemctl --user start`s it after
the compositor is up. `--global enable` still records it for every account.

Rollback is still the GRUB snapshots submenu (grub-btrfs), not
`snapper rollback`. `/usr/local` rides the `@` snapshot.

## bos-settings

Standalone bakery product: **Tauri 2 + Svelte**, not GTK4, and not built
from this repo. Install/update with `bakery`; the ISO just bakes whatever
binary the builder has.

It aims for GNOME-Settings-style parity: live system state and control, so
day-to-day administration doesn't require a terminal. Bread-ecosystem
configs are edited **non-destructively** (comments and unmodeled keys stay).
Panels with a daemon (bread, breadcrumbs, breadclip)
also get live systemd status + Start/Stop/Restart/Logs.

| Panel | What it does |
|-------|--------------|
| About | System info (OS/kernel/CPU/GPU/memory/disk/uptime) + hostname |
| Network | Wi-Fi scan/connect, Ethernet status, radio toggle |
| Wi-Fi Profiles (breadcrumbs) | `breadcrumbs.toml`: settings, saved networks, profiles |
| Firewall | ufw rules: enable/disable, add/remove, view active rules |
| Sound | PipeWire output/input device + volume via `pactl` |
| Power | Battery status/health, brightness, charge limits (hardware-dependent), TLP profile (read-only) |
| Date & Time | Timezone, NTP sync toggle |
| Display (Knead) | Connected monitors, resolution, scale, rotation, arrangement and night light |
| Users | Add/remove accounts, change passwords |
| Wallpaper & theme (Knead shell) | Choose wallpaper, accent palette, light/dark theme, icon and pointer themes |
| Desktop & bar (Knead shell) | Bar position and widgets, launcher app visibility and sync, screenshots, desktop guide |
| Clipboard (breadclip) | breadclipd service control + "open history" |
| Notes (breadpad) | `breadpad/breadpad.toml`: settings, model + ollama, reminders, calendar |
| File Search (breadsearch) | `breadsearch/config.toml`: index/search/model + breadmill service (needs `bakery install breadsearch`; not shipped by default) |
| Daemon (bread) | `breadd.toml`: daemon, lua, modules, adapters, events, notifications |
| Packages | `bakery` installed list + updates, pacman system update |
| AUR | Search via `yay`; installing opens a terminal (AUR build scripts need review) |
| Firmware | `fwupd` device list + updates |
| Snapshots | `snapper` list (number / date / description); reboot to pick in GRUB (grub-btrfs); delete: **root (`@`) only**; retain 2-20 normal and 4-10 important snapshots, constrained by filesystem space |
| Backup | restic of `$HOME` (`@home`) via Settings → Backup; snapper does not cover home |

Source and build live in the [bos-settings](https://git.breadway.dev/Breadway/bos-settings)
repo, not here.

## The bread ecosystem

Everything below is a separate bakery-distributed project with its own repo
and release cadence, baked into `/usr/local` at ISO build time so a fresh
install has them all with no network round-trip. Some ship more than one
binary from a single package; that's noted where it applies. Most have a
corresponding **bos-settings** panel; this table is about *using* the app
directly.

**Desktop shell**

| Tool | Role | Launch |
|------|------|--------|
| `bread` / `breadd` | Reactive automation daemon: normalises hardware/compositor/power/network signals into events dispatched to Lua modules (`~/.config/bread/`). `bread-emit` is the fire-and-forget helper hooks/CLIs use; `bread-module-host` is the sandboxed out-of-process module runtime breadd spawns. Both extra bins are **optional** on the ISO until a stable bread release publishes them. | runs at login (`breadd.service`) |
| `bread-shell` (in Knead) | The desktop shell: bar, launcher and search, panels, notifications, clipboard history, notes and tasks, screenshots, screen recording, scenes, automations, widgets, drop shelf, wallpaper and look settings. See [Desktop shell](#desktop-shell). | runs with the Knead session |
| `breadlock` | Idle lock screen. Also provides `breadgreet`, the login greeter hosted under `cage` via greetd (same project, two binaries, one visual identity from login to lock). **pacman**, not bakery. | `SUPER+L` (via `loginctl lock-session`); `breadgreet` runs automatically at boot |
| `bread-theme` | The shared palette engine every bread app renders through: fixed dark base colors, with only the accent slots following the current wallpaper's extracted palette. `bread-theme generate` regenerates the stylesheet; the desktop session calls it automatically on wallpaper change. | invoked automatically, rarely run by hand |

**Productivity**

| Tool | Role | Launch |
|------|------|--------|
| `breadpad` | Quick-capture scratchpad/notes popup with AI classification and optional CalDAV calendar sync | `SUPER+U` |
| `breadman` | The fuller notes manager view (browse/organize); ships from the same `breadpad` package as a second binary | `SUPER+M` |
| `breadclip` | Clipboard history. `breadclipd` is the background daemon that actually records history; the Knead shell shows the history in its panel | `SUPER+V` / `SUPER+Shift+V` |
| `breadsearch` | Semantic system-wide search (indexes files/notes, embeds locally; CPU/ROCm/CUDA backend configurable). `breadmill` is its indexing daemon. Not installed by default: `bakery install breadsearch`. | `SUPER+Space` search, or BOS Settings → File Search |
| `breadhelp` | Onboarding + in-session help/cheatsheet. Content lives at `/usr/local/share/breadhelp/content` (bakery `content.tar.gz`, baked into the image). | `SUPER+/` |

**System**

| Tool | Role | Launch |
|------|------|--------|
| `breadcrumbs` | Location-aware Wi-Fi profile state machine, with optional Tailscale integration: switches network behavior based on which saved network you're on | CLI, or BOS Settings → Wi-Fi Profiles |
| `breadpaper` | Legacy wallpaper entry point: the Knead shell's wallpaper and colour panel handles wallpaper, accent palette and bread-theme reload | BOS Settings → Wallpaper & theme |
| `breadshot` | Legacy screenshot entry point; Knead routes it to the shell's screenshot tools | `breadshot`, or `SUPER+Shift+S/C/P` |

**Tooling**

| Tool | Role | Launch |
|------|------|--------|
| `bakery` | CLI package manager for the whole ecosystem: install/update/list, tracks installed binaries + versions independently of pacman | `bakery` |
| `bos-settings` | Unified Slint control panel: live system state + control (network, power, firewall, users, packages, firmware, AUR, snapshots) plus non-destructive config editing for every app above | `SUPER+,` |

## Desktop shell

BOS runs `bread-shell`, the shell built into Knead (`crates/bread-shell` in
the Knead repo). It provides everything the desktop does around your windows:

- **Top bar**: dock it to any edge, with configurable widgets, the workspace
  switcher, search, the clock, media controls, live activities (timers and
  reminders), held items, the drop shelf, the automation indicator, the system
  tray, and status indicators for Wi-Fi, Bluetooth, battery, sound and
  brightness, plus the control panel trigger.
- **Launcher and search** (`SUPER+Space`): applications with their icons,
  open windows, semantic file search (when `breadsearch` is installed), inline
  arithmetic, timers, and commands prefixed with `>`, with keyboard
  navigation throughout.
- **Panels**: the control panel, Wi-Fi (scan, join, password), Bluetooth
  (toggle, pair, connect), sound output and volume, media playback,
  notifications, calendar and agenda, clipboard history (`SUPER+V`), notes and
  tasks (`SUPER+M`), Scenes, and About.
- **Notifications**: the Freedesktop notification daemon, with a notification
  list, per-notification and per-app dismissal, clear all, Do Not Disturb,
  toasts, and urgency icons.
- **Clipboard history**: text and image history recorded by `breadclipd` and
  shown in the shell panel, ready to paste back into the focused app.
- **Notes and tasks**: the `breadpad` quick pad (`SUPER+U`), notes and to-do
  tasks in the panel (`SUPER+M`), and reminders.
- **Screenshots** (`SUPER+Shift+S` region to file, `SUPER+Shift+C` region to
  clipboard, `SUPER+Shift+P` whole screen): click a window or drag a region,
  annotate, copy text, pin above windows, drag or scroll the result, and
  double-click to open it. Saved under `~/Pictures/Screenshots`.
- **Screen recording** (`SUPER+Shift+R`): records the screen to
  `~/Videos/Recordings`.
- **Scenes** (`SUPER+D`): save and restore named sets of open windows and
  workspaces.
- **Automations** (`SUPER+A`): breadd rules in plain words, what ran today and
  why, and suggestions when you keep doing the same thing by hand.
- **Widgets**: breadd Lua modules displayed on the bar, plus long-running
  commands shown as live activities.
- **Drop shelf** (`SUPER+Y`) and **held items**: drag files onto the bar to keep
  them handy across windows.
- **Wallpaper and look**: choose the wallpaper and colours, light and dark
  themes, icon theme, pointer theme and size, sound theme and volume, Do Not
  Disturb, contrast, and touch target size.
- **Screen sharing**: the `xdg-desktop-portal-knead` picker for sharing
  screens and windows.
- **OSD and toasts**: volume, brightness and notification overlays.
- **Agent desks**: virtual desktops inside Knead with their own windows,
  pointer, keyboard, clipboard and D-Bus, controllable from the CLI and Lua.
- **Keyboard hints** (`SUPER+/`) and the first-boot welcome tour.

## First-class apps

BOS's own desktop apps are Rust and Slint, follow the Bread UI Standard, and
take their colours and motion from Knead:

- **`breadedit`** (Text Editor): keeps unsaved changes as drafts across crashes,
  leaves files' encoding, line endings, permissions and links alone, lays out
  only the visible lines so large files stay fast, coloured code, matching
  brackets, find and replace (with patterns), Hunspell spelling, line
  operations, and go to line.
- **`breadweb`** (Web Browser): tabs, spaces and private spaces, history,
  bookmarks, downloads, ad blocking, screen sharing, a Bitwarden panel with
  passkeys, and a dark SEQTA theme option. Still early: BOS keeps Zen for now
  and continues to ship it alongside.
- **`breadbin`** (Files): browsing, copying, moving, renaming, trashing and
  undo, archive handling with `bsdtar`, image/video/PDF thumbnails, a
  configurable column/controls/menu/sidebar layout, and a command and socket
  API. Still early: BOS keeps Nautilus for now and continues to ship it
  alongside.
- **`breadview`** (Image Viewer): PNG, JPEG, GIF, WebP, BMP, TIFF and ICO,
  EXIF orientation, previous/next in the folder, zoom around the pointer, fit
  or 100%, rotate and flip, file and EXIF details, copy or save as PNG, set as
  wallpaper, and breadd events.
- **`breadcalc`** (Calculator): exact fractions and high-precision roots and
  logarithms, natural-language sums (`2(3+4)`, `100 + 20%`, `20% of 80`,
  `sin²45`, `√2`, `|3−5|`, `5!`), trig in degrees/radians/gradians, complex
  numbers, statistics, combinations, primes and factors, bases 2/8/10/16 and
  bit editing, financial functions, unit and currency conversion, user-defined
  names and functions, history and `ans`.

## Keyboard shortcuts

`SUPER` is the Windows/Cmd key. Press **`SUPER+/`** at any time for this
cheatsheet in-session; first boot shows a short welcome (once).

| Keys | Action |
|------|--------|
| `SUPER+Return` | Terminal (kitty) |
| `SUPER+Space` | Launcher and search (Knead shell) |
| `SUPER+E` / `SUPER+B` | Files (nautilus) / Browser (zen) |
| `SUPER+U` / `SUPER+M` | Quick note (breadpad) / notes and tasks panel |
| `SUPER+,` / `SUPER+/` | BOS Settings / keybind cheatsheet |
| `SUPER+Escape` / `SUPER+Shift+Escape` | Lock / log out |
| `SUPER+Backspace` | Close window |
| `SUPER+F` | Fullscreen |
| `SUPER+I` | Toggle floating |
| `SUPER+P` | Toggle pseudotile |
| `SUPER+R` | Resize mode |
| `SUPER+T` | Toggle split direction |
| `SUPER+V` / `SUPER+Shift+V` | Clipboard history (Knead shell) |
| `SUPER+Tab` | Last window |
| `SUPER+Shift+S/C/P` | Screenshot region→file / region→clipboard / screen→file (Knead shell) |
| `SUPER+Shift+R` | Start or stop screen recording |
| `SUPER+D` | Scenes: save or restore workspace layouts |
| `SUPER+A` | Automations |
| `SUPER+Y` | Drop shelf |
| `SUPER+Shift+N` | Notifications and calendar |
| `SUPER+arrows` / `SUPER+h/j/k/l` | Move focus |
| `SUPER+Shift+arrows` / `SUPER+Shift+h/j/k/l` | Move window |
| `SUPER+Ctrl+arrows` / `SUPER+Ctrl+h/j/k/l` | Resize window |
| `SUPER+1..0` | Switch to workspace 1–10 |
| `SUPER+Shift+1..0` | Move window to workspace |
| `SUPER+[ / ]` | Previous / next workspace |
| `SUPER+Shift+[ / ]` | Move window to previous / next workspace |
| `SUPER+scroll` | Cycle workspaces |
| `SUPER+left/right-drag` | Move / resize window with the mouse |
| Volume / brightness / play-pause / next / prev | Media keys, work even on the lock screen |
| Calculator key | Opens the calculator |

## Known limitations

See [docs/hardware.md](docs/hardware.md) (GPUs, NVIDIA, recovery) and
[docs/signed-repo.md](docs/signed-repo.md) (`[breadway]` stays unsigned
until `dl.breadway.dev/arch` exists).

- **GPUs**: ships the generic Mesa stack; AMD and Intel work out of the box.
  NVIDIA is **unsupported** (no proprietary driver, no NVIDIA firmware). See
  [docs/hardware.md](docs/hardware.md).
- **Virtual machines**: Knead needs GPU acceleration to be smooth. Use
  `virtio-vga-gl` + `-display gtk,gl=on` (virgl); plain software rendering is
  noticeably laggy.
- **Wayland-first**: X11-only apps run through XWayland; a few may misbehave.
- **Secure Boot**: self-signed only, via `sbctl`; BOS can't ship a
  Microsoft-signed shim (that needs going through Microsoft's own paid UEFI
  CA process). The live ISO is unsigned, so a machine with factory Secure
  Boot on must turn it off (or clear its keys) before the USB will boot.
  The installer enrolls BOS's own keys automatically when the firmware is
  already in Setup Mode (no vendor keys installed yet); otherwise BOS
  installs with Secure Boot off, records that outcome, and first boot
  shows a notice. To enable it later: clear the Secure Boot keys in
  firmware setup, boot BOS, run `sudo bos-secureboot-enable` (creates
  keys if needed, enrolls them plus Microsoft's, signs the boot menu and both
  kernels, and verifies each file), then enable Secure Boot in firmware.
  `bos-secureboot-enable --status` prints the live state at any time;
  full walkthrough in [docs/secure-boot.md](docs/secure-boot.md). UEFI
  systems start with rEFInd. Older installs that use GRUB and were
  done outside Setup Mode have GRUB built without the Secure Boot flags
  (`--disable-shim-lock`, `--sbat`, explicit modules), so
  `bos-secureboot-enable` rebuilds both GRUB copies with those flags before
  signing. The installer writes both an NVRAM entry and the removable
  `EFI/BOOT/BOOTX64.EFI` fallback either way.
- **Disk encryption**: "Encrypt BOS" in the installer encrypts everything but the
  boot partition. UEFI systems ask for the password on the splash screen and use
  LUKS2. BIOS systems ask in GRUB and use LUKS1.
- **Snapshots assume btrfs**: the snapper/grub-btrfs tooling expects the default
  btrfs subvolume layout the installer creates. Recovery is the snapshots
  entry of the boot menu, not `snapper rollback`; [docs/hardware.md](docs/hardware.md).
- **`[breadway]` signatures**: `SigLevel = Required`; the signed repo at
  `dl.breadway.dev/arch` is live (db + every package `.sig`ned with the BOS
  release key). See [docs/signed-repo.md](docs/signed-repo.md).

## Recovery

**An update broke something (system still boots):** reboot → **the
snapshots entry of the boot menu**, then boot the one you want.

BOS Settings → Snapshots lists each snapshot’s number, date, and
description so you know which entry to pick. Booting one runs it
as a temporary writable overlay, and its changes disappear at reboot.
To make it permanent, run `sudo bos-restore-snapshot <number>` from the
booted snapshot. Snapper is root only. Home files are
**Settings → Backup** (restic restore into `~/bos-restore-<id>`, not
over `$HOME`).

Automatic root snapshot cleanup keeps 2-20 normal snapshots and 4-10
important snapshots. Cleanup also tries to keep at least 20% of the
filesystem free and snapshots below 50% of filesystem space. These are
space thresholds, so fewer snapshots may remain when the filesystem is full.

Do **not** run `snapper rollback`. The boot menu pins `rootflags=subvol=@`;
`bos-restore-snapshot` preserves the old `@` and installs the selected
snapshot at that path before rebooting. Details:
[docs/hardware.md](docs/hardware.md).

A/B root swapping (SteamOS-style) is a **future** idea in DESIGN.md; it is
not shipped.

**The system won't boot (broken boot menu / lost EFI entry):**

1. Boot the BOS ISO and open a terminal (`SUPER+Return`).
2. Run `sudo bos-rescue`. It finds the installed btrfs `@` and the ESP,
   prints the devices it will use, and asks `YES` before writing. On UEFI it runs
   `bos-refind-install`, which writes rEFInd, the kernels, the menu and the
   firmware entry again, and signs them if the target has sbctl keys. On BIOS,
   and on older installs without rEFInd, it installs GRUB again.
3. Manual equivalent on UEFI, if you would rather type it:
   ```sh
   mount -o subvol=@ /dev/sdXN /mnt
   mount /dev/sdXP /mnt/boot/efi      # the partition called BOSBOOT
   arch-chroot /mnt
   bos-refind-install
   ```

**Firmware shows “no boot device”:** select `EFI/BOOT/BOOTX64.EFI` from the
firmware boot menu; the installer always writes that removable fallback.

## Boot architecture notes

`installer/crates/engine` makes the whole list of steps before anything is
changed, and `bos-install plan` prints it. `bos-install run` carries it out as
root and stops at the first step that fails. `bos-installer` is the window: it
asks the questions, runs `bos-install`, and has no administrator rights itself.

On UEFI, BOS gets a 1 GiB boot partition of its own and never writes to the one
Windows uses. rEFInd and copies of the kernels are on it, because rEFInd has to
read them before an encrypted disk is opened. `bos-refind-kernel-sync` copies
them again after every kernel update. On BIOS, GRUB is used and BOS takes the
whole disk.

## License

The source code in this repository is licensed under the MIT License; see
[LICENSE](LICENSE).

Third-party components and their licences are listed in
[THIRD_PARTY.md](THIRD_PARTY.md).
