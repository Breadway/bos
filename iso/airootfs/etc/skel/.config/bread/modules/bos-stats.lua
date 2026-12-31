-- bos-stats: CPU and memory readout for the Knead bar.
--
-- Replaces the built-in "4%  RAM 53%" system cell (hidden via
-- bar_hidden in ~/.config/knead/look.json) with a widget that draws the
-- memory percentage beside a DIMM glyph. The glyph path is supplied by
-- look.json's "glyphs" table under the name "dimm", so no shell binary
-- changes are needed.

local M = bread.module({ name = "bos-stats", version = "1.0.0" })

local EVERY_MS = 3000
local WIDGET_ID = "stats"
local last_total, last_idle

local function read(path)
    return bread.fs.read(path) or ""
end

local function cpu_sample()
    local line = read("/proc/stat"):match("^cpu%s+([^\n]+)")
    if not line then
        return nil
    end
    local ticks = {}
    for word in line:gmatch("%S+") do
        ticks[#ticks + 1] = tonumber(word) or 0
    end
    local total, idle = 0, 0
    for i = 1, math.min(#ticks, 8) do
        total = total + ticks[i]
    end
    idle = (ticks[4] or 0) + (ticks[5] or 0)
    local busy
    if last_total and total > last_total then
        busy = (1 - (idle - last_idle) / (total - last_total)) * 100
    end
    last_total, last_idle = total, idle
    return busy
end

local function memory_percent()
    local info = read("/proc/meminfo")
    local function field(name)
        return tonumber(info:match(name .. ":%s+(%d+)")) or 0
    end
    local total = field("MemTotal")
    if total <= 0 then
        return nil
    end
    return (total - field("MemAvailable")) / total * 100
end

local function memory_label(percent)
    if percent >= 90 then
        return "Full"
    elseif percent >= 75 then
        return "Busy"
    end
    return string.format("%d%%", math.floor(percent + 0.5))
end

local function draw()
    local busy = cpu_sample() or 0
    local memory = memory_percent() or 0
    local cpu_text = string.format("%d%%", math.floor(busy + 0.5))
    local memory_text = memory_label(memory)
    bread.widget.update(WIDGET_ID, {
        visible = true,
        tooltip = string.format("System, %s CPU, %s RAM", cpu_text, memory_text),
        root = {
            type = "box",
            on_click = "system",
            children = {
                { type = "icon", name = "cpu" },
                { type = "label", text = cpu_text },
                { type = "icon", name = "dimm" },
                { type = "label", text = memory_text },
            },
        },
    })
end

function M.on_load()
    cpu_sample()
    bread.widget.register({
        id = WIDGET_ID,
        placement = "left_of_stats",
        visible = false,
        root = { type = "label", text = "" },
    })
    bread.on("bread.bar.widget_clicked", function(event)
        if event.data.widget_id == "bos-stats." .. WIDGET_ID then
            bread.exec([[knead msg '{"request":"do","action":"panel","open":"system"}']])
        end
    end)
    bread.after(1000, function()
        draw()
        bread.every(EVERY_MS, draw)
    end)
end

return M
