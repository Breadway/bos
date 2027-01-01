-- bos-battery: battery percentage and a battery-with-lightning glyph for the Knead bar.
--
-- Replaces the built-in battery cell (hidden via bar_hidden in
-- ~/.config/knead/look.json), whose plugged-in label is the text "AC".
-- This shows the percentage with a charging-battery glyph when a charger is
-- plugged in. On battery the icon is hidden and only the percentage is shown.
-- Glyph paths live in look.json's "glyphs" table as "battery-bolt".

local M = bread.module({ name = "bos-battery", version = "1.0.0" })

local EVERY_MS = 5000
local WIDGET_ID = "battery"

local function read(path)
    return bread.fs.read(path) or ""
end

local function trim(text)
    return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function find_battery()
    for _, name in ipairs({ "BAT0", "BAT1", "BAT2" }) do
        local base = "/sys/class/power_supply/" .. name
        local capacity = tonumber(trim(read(base .. "/capacity")))
        if capacity then
            return {
                percent = capacity,
                status = trim(read(base .. "/status")),
            }
        end
    end
    return nil
end

local function draw()
    local battery = find_battery()
    if not battery then
        bread.widget.update(WIDGET_ID, { visible = false })
        return
    end
    local plugged = battery.status ~= "Discharging"
    local percent = math.floor(battery.percent + 0.5)
    local text = string.format("%d%%", percent)
    local state = plugged and "plugged in" or "on battery"
    local color = (percent <= 15 and not plugged) and "red" or nil
    local label_node = { type = "label", text = text }
    if color then
        label_node.style = { color = color }
    end
    -- Show the percentage always. Show the charging-bolt icon only when a
    -- charger is connected; on battery the plain battery icon is removed.
    local children = { label_node }
    if plugged then
        local icon_node = { type = "icon", name = "battery-bolt" }
        children[#children + 1] = icon_node
    end
    bread.widget.update(WIDGET_ID, {
        visible = true,
        tooltip = string.format("Battery, %d%%, %s", percent, state),
        root = {
            type = "box",
            on_click = "system",
            children = children,
        },
    })
end

function M.on_load()
    bread.widget.register({
        id = WIDGET_ID,
        placement = "right_of_clock",
        visible = false,
        root = { type = "label", text = "" },
    })
    bread.on("bread.bar.widget_clicked", function(event)
        if event.data.widget_id == "bos-battery." .. WIDGET_ID and event.data.action == "system" then
            bread.exec([[knead msg '{"request":"do","action":"panel","open":"system"}' >/dev/null 2>&1]])
        end
    end)
    draw()
    bread.every(EVERY_MS, draw)
end

return M
