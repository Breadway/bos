-- Runs the external-monitors module against made-up screens and settings.
-- Usage: lua scripts/test-external-monitors.lua
local path = "iso/airootfs/etc/skel/.config/bread/modules/external-monitors.lua"

local function run(files, plugged)
    local set, evaluate = {}, nil
    bread = {
        module = function() return {} end,
        fs = {
            expand = function(p) return (p:gsub("^~", "/home/me")) end,
            read = function(p)
                local name = p:match("^/sys/class/drm/card0%-(.+)/status$")
                if name then return plugged[name] and "connected\n" or nil end
                return files[p]
            end,
            exists = function() return true end,
        },
        -- The settings are given as tables already.
        json = { decode = function(value) return type(value) == "table" and value or nil end },
        exec = function() end, log = function() end, warn = function(text) error(text) end,
        notify = function() end, on = function() end,
        exec_capture = function()
            local names = {}
            for name in pairs(plugged) do names[#names + 1] = "card0-" .. name end
            return true, table.concat(names, "\n")
        end,
        debounce = function(_, f) return f end,
        every = function(_, f) evaluate = f end,
        hyprland = { on_raw = function() end },
        compositor = { set_monitor = function(m) set[m.output] = m end },
    }
    dofile(path).on_load()
    return set, evaluate
end

local function check(what, ok)
    if not ok then error("FAIL: " .. what, 0) end
    print("ok    " .. what)
end

local both = { ["eDP-1"] = true, ["HDMI-A-1"] = true }
local knead, hypr = "/home/me/.config/knead/monitors.json", "/home/me/.config/hypr/monitors.json"
local any = { monitors = { { output = "", mode = "preferred" } } }
local own = function(name) return { monitors = { any.monitors[1], { output = name, scale = "1.25" } } } end

local set = run({ [hypr] = any }, both)
check("screens nobody set up are arranged", set["eDP-1"] and set["HDMI-A-1"].mirror == "eDP-1")
set = run({ [hypr] = own("HDMI-A-1") }, both)
check("an external screen that was set up is left alone", set["eDP-1"] and not set["HDMI-A-1"])
set = run({ [hypr] = own("eDP-1") }, both)
check("so is the laptop's own", not set["eDP-1"] and set["HDMI-A-1"])
set = run({ [knead] = own("HDMI-A-1"), [hypr] = any }, both)
check("Knead's copy comes first", not set["HDMI-A-1"])
set = run({ [knead] = "broken", [hypr] = own("HDMI-A-1") }, both)
check("a broken file is passed over", not set["HDMI-A-1"])
set = run({}, both)
check("no settings at all still works", set["eDP-1"] and set["HDMI-A-1"])

-- Pulled out again, with the laptop's screen set up in the meantime.
local files, plugged = { [hypr] = any }, { ["eDP-1"] = true, ["HDMI-A-1"] = true }
local later, evaluate = run(files, plugged)
later["eDP-1"], plugged["HDMI-A-1"], files[hypr] = nil, nil, own("eDP-1")
evaluate()
check("unplugging does not undo what was chosen", not later["eDP-1"])
