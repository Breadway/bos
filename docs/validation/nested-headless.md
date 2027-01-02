# Testing the Hyprland fallback in a nested session (BOS-90)

This procedure isolates a renderer failure in the fallback compositor.
To test Knead and the BOS Installer together, [boot the ISO in a VM](../../README.md#testing-in-a-vm).

## Failure

Running Hyprland nested inside a private headless Weston or Sway host aborts
during startup:

```text
wl_registry#2: error 0: invalid version for global wl_compositor (1): expected at most 5, got 6
terminate called after throwing an instance of 'std::runtime_error'
  what():  CBackend::create() failed!
```

The Sway host variant names xdg_wm_base instead of wl_compositor. Both were
reproduced on 2026-12-18 with Hyprland 0.57.2 and Aquamarine 0.16.0 against
Weston 15.0.1 and Sway 1.12 headless hosts, with no live desktop involved.

## Root cause

Aquamarine's Wayland backend hardcodes the bind versions it requests
(wl_compositor 6, xdg_wm_base 6, wl_seat 9) instead of clamping to the
advertised global version and its own compiled interface descriptors, which
cap wl_compositor and xdg_wm_base at version 5 in the packaged build. The
bind request therefore asks for version 6 against a version 5 global, and
the connection is rejected before Hyprland can create its first output.
Weston advertises wl_compositor version 5 (its bind rejection is what
surfaces first there); Sway advertises xdg_wm_base version 6 with
wl_compositor version 5, so the xdg bind is the one that fails. The durable
fix belongs upstream in Aquamarine: clamp each bind version to the compiled
interface version.

BOS ships the Arch hyprland and aquamarine packages unpinned
(`iso/packages.x86_64`), so the bos repo cannot patch the backend. What it
can ship is a supported way to run the nested tests anyway.

## Workaround shipped in this repo

`scripts/wayland-compat-proxy.py` is a test-only Unix socket proxy placed
between the headless host and the nested Hyprland. It rewrites
wl_registry.global announcements and wl_registry.bind requests so
wl_compositor and xdg_wm_base are never bound above version 5, and forwards
everything else, including SCM_RIGHTS file descriptors, unchanged. It
handles both libwayland bind layouts (the older name first layout and the
current global id first layout); see the unit check at
`scripts/tests/test-wayland-compat-proxy.py`.

`scripts/test-nested-headless.sh` is the smoke harness. Per phase it starts
a private headless host (Weston GL or Sway, each in its own runtime
directory), the proxy, and a nested Hyprland with a sandboxed config, then
proves the nested instance up by creating a headless TEST-1 output and
mapping a Kitty window inside it:

```text
scripts/test-nested-headless.sh          # both phases, skipping missing hosts
scripts/test-nested-headless.sh weston   # one phase
python3 scripts/tests/test-wayland-compat-proxy.py
```

Safety rules the harness follows, and any manual variant of it must too:

- Private `XDG_RUNTIME_DIR`, `HOME`, and `XDG_CONFIG_HOME` per phase, with
  every live session variable unset (`HYPRLAND_INSTANCE_SIGNATURE`,
  `WAYLAND_DISPLAY`, `DBUS_SESSION_BUS_ADDRESS`, and friends).
- Short runtime paths: nested Hyprland IPC socket paths are length limited,
  so the scratch directory uses a short mktemp prefix.
- The live instance signature is compared before any hyprctl call; a match
  aborts the run.
- Cleanup kills only the process groups the harness started.

The existing Mutter based harness, `scripts/test-window-float-headless.sh`,
does not need the proxy (Mutter advertises versions Aquamarine accepts) and
is unchanged.

## X11 socket isolation (BOS-131)

Nested Hyprland also starts Xwayland when Xwayland is enabled. Xwayland uses
the global `/tmp/.X11-unix/X<display>` and `/tmp/.X[0-9]*-lock` paths even
with a private `XDG_RUNTIME_DIR`; on exit (including SIGTERM) it unlinks the
socket for its display. On 2026-12-18 a manual nested run on hermes started
Xwayland on `:0`, the live display, and its teardown removed the live
session's `/tmp/.X11-unix/X0`, so every new X11 client failed with ENOENT.

The harnesses disable Xwayland in their nested Hyprland config. Any manual
variant must also do one of these, and must never signal a nested Xwayland
that shares a display number with the live session:

- Set `xwayland = { enabled = false }` in the nested Hyprland Lua config, or
- isolate `/tmp/.X11-unix` and `/tmp/.X[0-9]*-lock` in a private mount
  namespace, or
- verify the nested display number is not `:0` (or any live display) before
  starting any X11 client and before stopping the nested compositor.
