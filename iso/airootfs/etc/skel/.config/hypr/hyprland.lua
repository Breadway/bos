-- BOS Hyprland configuration: native Lua config (Hyprland 0.55+).
-- hyprlang (.conf) is deprecated; this uses the built-in `hl` API.
-- Mostly single-file by design (reference: https://wiki.hypr.land/); the
-- exceptions are keybinds, appearance settings, monitor layout, and the
-- extra autostart list, each loaded from a JSON file (binds.json,
-- settings.json, monitors.json, autostart.json) so bread* apps can read/edit
-- them as structured data instead of parsing this Lua file.
--
-- Every loader below is wrapped in `pcall`: this file is loaded as a single
-- Lua chunk, so an uncaught error partway through would abort everything
-- *after* it too (no keybinds, no window rules, no autostart); a bad or
-- hand-edited JSON file must degrade to that one section's hardcoded
-- defaults, never take down the rest of the session.
-- Config dir: the rule lives in scripts/lib/paths.lua (XDG_CONFIG_HOME when
-- absolute, else $HOME/.config). The helper is found from the directory this
-- file was loaded from. Loading it is guarded: if it is missing, fails to
-- parse or throws, or this file was not loaded from a file path, the same rule
-- is applied inline by hypr_dir_inline(), so this file never aborts here.
-- Every loader then reads BOS_HYPR_DIR instead of its own $HOME string.
-- hypr_dir_inline() must stay identical to paths.lua; the test checks that.
local function hypr_dir_inline()
    local xdg = os.getenv("XDG_CONFIG_HOME")
    if xdg and xdg:sub(1, 1) == "/" then
        return (xdg:gsub("/+$", "")) .. "/hypr/"
    end
    return (os.getenv("HOME") or "") .. "/.config/hypr/"
end

-- chunk_source is this file's debug source, read at top level (level 1 here is
-- the caller, not this function). Returns nil when no helper dir is usable.
local function hypr_dir_from_helper(chunk_source)
    if type(chunk_source) ~= "string" or chunk_source:sub(1, 1) ~= "@" then
        return nil -- loaded from a string, not a file: no path to search from
    end
    local dir = chunk_source:sub(2):match("^(.*)/[^/]*$") or "."
    local chunk = loadfile(dir .. "/scripts/lib/paths.lua")
    if not chunk then return nil end
    local loaded_ok, paths = pcall(chunk)
    if not loaded_ok or type(paths) ~= "table" or type(paths.hypr_dir) ~= "function" then
        return nil
    end
    local dir_ok, value = pcall(paths.hypr_dir)
    if dir_ok and type(value) == "string" and value ~= "" then
        return value
    end
    return nil
end

local source_info = debug and debug.getinfo and debug.getinfo(1, "S")
local helper_ok, helper_dir = pcall(hypr_dir_from_helper, source_info and source_info.source)
BOS_HYPR_DIR = (helper_ok and helper_dir) or hypr_dir_inline()

local script_dir = BOS_HYPR_DIR .. "scripts/"
local config_home = BOS_HYPR_DIR

-- ---------------------------------------------------------------------------
-- Window dispatcher action shim. Hyprland's Lua float dispatcher documents
-- action = "set"/"unset", but its parser treats every unrecognised string as
-- "toggle", so set and unset were not idempotent (BOS-91). Install the shim
-- before any loader, keybind or later hyprctl eval can build a float
-- dispatcher. A failure here leaves the stock behaviour in place, the same
-- fail-safe pattern as the loaders below.
-- ---------------------------------------------------------------------------
pcall(function()
    dofile(script_dir .. "lib/window.lua")(hl)
end)

-- ---------------------------------------------------------------------------
-- Monitors: from monitors.json, always falls back to a generic
-- any-hardware default (see scripts/display/monitors.lua).
-- ---------------------------------------------------------------------------
pcall(dofile, script_dir .. "display/monitors.lua")

-- ---------------------------------------------------------------------------
-- Core appearance/input settings: from settings.json (see
-- scripts/ui/settings.lua).
-- ---------------------------------------------------------------------------
pcall(dofile, script_dir .. "ui/settings.lua")

-- ---------------------------------------------------------------------------
-- Animations: snappy curves + per-leaf speeds (matches the reference laptop;
-- the hl.config default above is much slower).
-- ---------------------------------------------------------------------------
local curves = {
    easeOutQuint   = { type = "bezier", points = { { 0.23, 1 },    { 0.32, 1 } } },
    easeInOutCubic = { type = "bezier", points = { { 0.65, 0.05 }, { 0.36, 1 } } },
    almostLinear   = { type = "bezier", points = { { 0.5,  0.5 },  { 0.75, 1 } } },
    quick          = { type = "bezier", points = { { 0.15, 0 },    { 0.1,  1 } } },
}
for name, curve in pairs(curves) do
    hl.curve(name, curve)
end

local animations = {
    { leaf = "global",     enabled = true, speed = 10,   bezier = "default" },
    { leaf = "border",     enabled = true, speed = 5.39, bezier = "easeOutQuint" },
    { leaf = "windows",    enabled = true, speed = 4.79, bezier = "easeOutQuint" },
    { leaf = "windowsIn",  enabled = true, speed = 4.1,  bezier = "easeOutQuint", style = "popin 87%" },
    { leaf = "windowsOut", enabled = true, speed = 1.49, bezier = "linear",       style = "popin 87%" },
    { leaf = "fade",       enabled = true, speed = 3.03, bezier = "quick" },
    { leaf = "layers",     enabled = true, speed = 3.81, bezier = "easeOutQuint" },
    { leaf = "workspaces", enabled = true, speed = 1.94, bezier = "almostLinear", style = "fade" },
}
for _, animation in ipairs(animations) do
    hl.animation(animation)
end

-- ---------------------------------------------------------------------------
-- Window rules: float + centre the onboarding/help popups.
-- breadhelp replaces the old bos-welcome/bos-keybinds kitty+less popups.
-- bos-netsetup (nmtui, from bos-netcheck) is unrelated to breadhelp and
-- still floats the same way.
-- ---------------------------------------------------------------------------
hl.window_rule({ name = "breadhelp",    match = { class = "^(com\\.breadway\\.breadhelp)$" }, float = true, size = { 1040, 680 } })
hl.window_rule({ name = "breadbin-picker", match = { class = "^(breadbin-picker)$" }, float = true, center = true, size = { 1000, 660 } })
hl.window_rule({ name = "bos-netsetup", match = { class = "^(bos-netsetup)$" }, float = true, size = { 700, 560 } })

-- ---------------------------------------------------------------------------
-- Layer-shell rules: blur / ignore-alpha / per-namespace motion for the
-- bread shell (breadbar island + osd + notif + panel, breadbox launcher,
-- breadclip popup). Theme-driven via ~/.config/hypr/layerrules.json (written
-- by `bread-theme layerrules` in the bootstrap below), with a hardcoded
-- fallback so a missing/broken theme file can never leave the shell
-- unblurred. Without these the launcher and popups get no compositor blur.
-- ---------------------------------------------------------------------------
pcall(dofile, script_dir .. "ui/rules.lua")

-- ---------------------------------------------------------------------------
-- Environment (vendor-neutral; no GPU-specific vars so it works on Intel/AMD).
-- ---------------------------------------------------------------------------
hl.env("XCURSOR_SIZE", "24")
hl.env("HYPRCURSOR_SIZE", "24")
hl.env("XCURSOR_THEME", "Bibata-Modern-Ice")
hl.env("MOZ_ENABLE_WAYLAND", "1")
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("QT_QPA_PLATFORMTHEME", "qt5ct")
hl.env("QT_WAYLAND_DISABLE_WINDOWDECORATION", "1")
hl.env("SDL_VIDEODRIVER", "wayland")
hl.env("ELECTRON_OZONE_PLATFORM_HINT", "auto")
hl.env("_JAVA_AWT_WM_NONREPARENTING", "1")
-- GTK4's default renderer (ngl/vulkan on GTK 4.14+) renders transparent
-- layer-shell surfaces as opaque black on wlroots; the whole bread shell
-- (breadbox launcher, breadclip popup, breadbar, breadhelp, bos-settings)
-- goes black-on-black, and it's worse under a VM's virtio-gpu where no real
-- GL/Vulkan context is available. cairo (software) always composites
-- transparency correctly; the shell is flat colour/text/icons so there's no
-- visible perf cost, and idle memory drops (~40%, no Mesa driver resident).
-- Set GSK_RENDERER=gl in the session to override for a GPU-heavy GTK4 app.
hl.env("GSK_RENDERER", "cairo")

-- Optional NVIDIA env from bos-nvidia-setup. Mesa machines have no file.
-- bos-nvidia-setup: optional proprietary env; no-op when the file is absent
do
    local nvidia = BOS_HYPR_DIR .. "nvidia.lua"
    local f = io.open(nvidia, "r")
    if f then
        f:close()
        pcall(dofile, nvidia)
    end
end

-- kitty sets its own background_opacity (see kitty.conf), so the global blur
-- above blurs behind the terminal while keeping text fully opaque.

-- ---------------------------------------------------------------------------
-- Standard BOS keybinds: data-driven from binds.json (apps, windows,
-- screenshots, focus/move/resize, workspaces, mouse, media keys), loaded via
-- scripts/input/{binds,keybinds}.lua. breadhelp's keybind viewer reads
-- binds.json directly as its source of truth (no separately-maintained
-- cheatsheet to keep in sync), and a future bos-settings editor can
-- read/write the same file.
pcall(function()
    local binds = dofile(script_dir .. "input/binds.lua")(config_home .. "binds.json")
    dofile(script_dir .. "input/keybinds.lua")({
        default_mods = binds.default_mods,
        bindings     = binds.bindings,
    })
end)
-- 3-finger horizontal trackpad swipe → workspace switch (1:1 gesture)
hl.gesture({
    fingers   = 3,
    direction = "horizontal",
    action    = "workspace",
})

-- ---------------------------------------------------------------------------
-- Autostart. Core bootstrap sequence (polkit agent, dark theme, wallpaper
-- daemon, breadd's Wayland-env fix, breadclipd) stays hardcoded here; it's
-- timing/order-sensitive infrastructure, not something a settings UI should
-- expose for a user to disable or reorder. The extra, genuinely toggleable
-- apps (breadbar, hypridle, bos-netcheck, breadhelp, breadpaper/breadshot
-- listen) come from autostart.json via scripts/system/autostart.lua,
-- appended after. listen is wrapped with `command -v` so a missing
-- binary does not brick login (Hyprland exec is already fire-and-forget).
-- (bos-live-setup appends the live-installer launch below this on the ISO.)
-- ---------------------------------------------------------------------------
hl.on("hyprland.start", function()
    local core_startup = {
        -- Generate the shared bread GUI stylesheet first, so breadbar/breadbox/
        -- bos-settings load it on start (they also live-reload if it changes).
        "bread-theme generate",
        -- Write ~/.config/hypr/layerrules.json from the active shell theme's
        -- [compositor] table. scripts/ui/rules.lua (loaded above) already ran
        -- with the hardcoded fallback; this refreshes the JSON for the next
        -- `hyprctl reload` / theme switch. Harmless if bread-theme lacks the
        -- verb on an older build.
        "sh -c 'bread-theme layerrules 2>/dev/null || true'",
        -- Global dark theme: GTK4/libadwaita + GTK3 theme + icon + cursor.
        "gsettings set org.gnome.desktop.interface color-scheme prefer-dark",
        "gsettings set org.gnome.desktop.interface gtk-theme Adwaita-dark",
        "gsettings set org.gnome.desktop.interface icon-theme Papirus-Dark",
        "gsettings set org.gnome.desktop.interface cursor-theme Bibata-Modern-Ice",
        "gsettings set org.gnome.desktop.interface cursor-size 24",
        -- Clipboard history is breadclipd, a bakery-managed systemd --user
        -- service (auto-started from /usr/lib/systemd/user, see
        -- build-local.sh's service bake) rather than an exec-once here.
        -- Prefer our own agent (bread-auth, then the older bread-polkit) if it
        -- is on PATH, then the ISO's polkit-gnome agent. command -v so a
        -- missing binary does not leave the session without an auth agent.
        "sh -c 'if command -v bread-auth >/dev/null; then exec bread-auth; elif command -v bread-polkit >/dev/null; then exec bread-polkit; else exec /usr/lib/polkit-gnome/polkit-gnome-authentication-agent-1; fi'",
        "awww-daemon",
        -- Set the default wallpaper once the daemon is up (retry until ready).
        -- Raw `awww img`, NOT `breadpaper set`; breadpaper set also runs real
        -- palette extraction against the image, which would clobber the
        -- curated black-base palette baked into skel (.cache/bread/palette.json:
        -- #0c0c0c bg, bread-toned browns reserved for accent slots only) with
        -- colors actually extracted from bread-background.png, which is an
        -- all-beige photo, so every bread-theme app (breadbar included) turns
        -- brown. Extraction only runs for real once the user picks a
        -- wallpaper themselves.
        -- (Once bread-theme's native extractor is confirmed to leave a
        -- first-boot-safe palette in place, revisit whether this step can
        -- just call `breadpaper set` directly; not done here since that is
        -- not yet verified.)
        [[bash -c 'until awww img /usr/share/backgrounds/bos/bread-background.png 2>/dev/null; do sleep 0.3; done']],
        -- breadd runs as a systemd user service (/usr/lib/systemd/user/breadd.service,
        -- enabled --global so every account starts it). It autostarts at login
        -- but before Hyprland exists, so
        -- push the compositor's Wayland env into the user manager and restart breadd
        -- to pick it up; that's how it gets HYPRLAND_INSTANCE_SIGNATURE to talk to Hyprland.
        "dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP HYPRLAND_INSTANCE_SIGNATURE",
        "systemctl --user restart breadd",
        -- graphical-session.target ships with RefuseManualStart=yes (systemd
        -- convention; only a session manager like uwsm is meant to activate
        -- it), confirmed on real hardware: `systemctl --user start
        -- graphical-session.target` fails outright ("Operation refused").
        -- BOS doesn't use uwsm, and nothing else activates that target, so
        -- breadclipd (WantedBy=graphical-session.target) never started.
        -- Start it directly instead. If more graphical-session.target
        -- services show up later, add them here too.
        "systemctl --user start breadclipd.service",
    }
    for _, cmd in ipairs(core_startup) do
        hl.dispatch(hl.dsp.exec_cmd(cmd))
    end

    -- breadbox-sync is a Type=oneshot systemd --user service
    -- (WantedBy=default.target, no Hyprland IPC dependency); it already
    -- runs on login via the unit baked into /usr/lib/systemd/user,
    -- independent of this list.
    local ok, extra = pcall(function()
        return dofile(script_dir .. "system/autostart.lua")()
    end)
    if not ok or type(extra) ~= "table" then
        -- autostart.json/its loader broke; fall back to the same apps BOS
        -- has always started, so a bad JSON edit degrades to "normal
        -- desktop" rather than "no bar, no idle lock, no onboarding".
        extra = {
            "breadbar",
            "hypridle",
            "bos-netcheck",
            "bash -c 'command -v bos-first-boot >/dev/null && exec bos-first-boot'",
            "breadhelp --autostart",
            "bash -c 'command -v breadpaper >/dev/null && exec breadpaper listen'",
            "bash -c 'command -v breadshot >/dev/null && exec breadshot listen'",
            "bash -c 'command -v breadlock >/dev/null && exec breadlock listen'",
            "bash -c 'command -v breadbox >/dev/null && exec breadbox listen'",
            "bash -c 'command -v breadhelp >/dev/null && exec breadhelp listen'",
            "bash -c 'command -v breadpad >/dev/null && exec breadpad listen'",
        }
    end
    for _, cmd in ipairs(extra) do
        hl.dispatch(hl.dsp.exec_cmd(cmd))
    end
end)
