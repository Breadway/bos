-- bos-autobright: a bar button that shows and toggles Auto brightness.
--
-- Click the sun to turn Auto brightness on or off. The state lives in
-- ~/.config/bos-auto-brightness/mode, the same file Settings uses.

local M = bread.module({ name = "bos-autobright", version = "1.0.0" })

local WIDGET_ID = "autobright"
local HOME = os.getenv("HOME") or "/home/user"
local MODE_FILE = HOME .. "/.config/bos-auto-brightness/mode"
local TOGGLE = "/usr/local/bin/bos-auto-brightness toggle"

local function auto_on()
    return (bread.fs.read(MODE_FILE) or ""):gsub("%s+$", "") == "auto"
end

local function draw()
    if auto_on() then
        bread.widget.update(WIDGET_ID, {
            visible = true,
            tooltip = "Auto brightness is on. Click to turn it off.",
            root = {
                type = "box",
                on_click = "toggle",
                children = {
                    { type = "icon", name = "sun", style = { color = "yellow" } },
                    { type = "label", text = "Auto", style = { color = "yellow" } },
                },
            },
        })
    else
        bread.widget.update(WIDGET_ID, {
            visible = true,
            tooltip = "Auto brightness is off. Click to turn it on.",
            root = {
                type = "box",
                on_click = "toggle",
                children = {
                    { type = "icon", name = "sun", class = "dim" },
                },
            },
        })
    end
end

function M.on_load()
    bread.widget.register({
        id = WIDGET_ID,
        placement = "left_of_clock",
        visible = false,
        root = { type = "label", text = "" },
    })
    bread.on("bread.bar.widget_clicked", function(event)
        if event.data.widget_id == "bos-autobright." .. WIDGET_ID and event.data.action == "toggle" then
            bread.exec(TOGGLE)
            bread.after(400, draw)
        end
    end)
    draw()
    bread.every(2000, draw)
end

return M
