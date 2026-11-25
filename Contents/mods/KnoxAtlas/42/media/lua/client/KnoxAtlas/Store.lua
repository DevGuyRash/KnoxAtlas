-- Private files under Zomboid/Lua/KnoxAtlas/<world>/. A file is written twice,
-- first beside the old copy and then over it, and ends with a marker, so a crash
-- while saving loses at most the newest change.
local Json = require "KnoxAtlas/Json"
local Log = require "KnoxAtlas/Log"
local Store = { root = "KnoxAtlas/", world = nil }

local END = "#end"

local function readLines(path)
    local reader = getFileReader(path, false)
    if not reader then return nil end
    local lines = {}
    while true do
        local line = reader:readLine()
        if line == nil then break end
        lines[#lines + 1] = line
    end
    reader:close()
    if #lines == 0 or lines[#lines] ~= END then return nil, #lines end
    lines[#lines] = nil
    return lines
end

local function writeLines(path, lines)
    local writer = getFileWriter(path, true, false)
    if not writer then return false end
    for i = 1, #lines do writer:write(lines[i] .. "\n") end
    writer:write(END)
    writer:close()
    return true
end

local function safe(s)
    return (string.gsub(tostring(s), "[^%w%-_]", "_"))
end

-- Identifies the save, or the server and account.
function Store.worldKey()
    if isClient() then
        local player = getPlayer()
        return safe("mp-" .. tostring(getServerIP()) .. "-" .. tostring(getServerPort()) .. "-" .. tostring(player and player:getUsername() or "player"))
    end
    return safe("sp-" .. tostring(getWorld():getGameMode()) .. "-" .. tostring(getWorld():getWorld()))
end

local function path(name) return Store.root .. Store.world .. "/" .. name .. ".txt" end

-- A list of JSON lines, or nil when there is nothing usable.
function Store.load(name)
    local lines, partial = readLines(path(name))
    local used = "main"
    if not lines then
        lines = readLines(path(name .. ".new"))
        used = "backup"
    end
    if not lines then
        if partial and partial > 0 then Log.error("store", { what = "unreadable", file = name, lines = partial }) end
        return nil
    end
    local out, bad = {}, 0
    for i = 1, #lines do
        local value = Json.decode(lines[i])
        if value ~= nil then out[#out + 1] = value else bad = bad + 1 end
    end
    Log.info("store", { what = "loaded", file = name, rows = #out, bad = bad, copy = used })
    return out
end

function Store.save(name, rows)
    local lines = {}
    for i = 1, #rows do lines[i] = Json.encode(rows[i]) end
    local ok = writeLines(path(name .. ".new"), lines) and writeLines(path(name), lines)
    Log.debug("store", { what = "saved", file = name, rows = #rows, ok = ok })
    return ok
end

-- A wiped server or recreated save can reuse a name. Its clock is the tell: if
-- the world is younger than it was when last saved, start a separate history.
function Store.open(worldAgeHours)
    local base = Store.worldKey()
    Store.world = base
    local meta = Store.load("world")
    meta = meta and meta[1]
    local generation = meta and meta.generation or 0
    if meta and meta.age and worldAgeHours < meta.age - 24 then
        generation = generation + 1
        Log.warn("store", { what = "world restarted", before = meta.age, now = worldAgeHours, generation = generation })
    end
    Store.base, Store.generation = base, generation
    Store.stamp(worldAgeHours)
    if generation > 0 then Store.world = base .. "-" .. tostring(generation) end
    Log.info("store", { what = "open", world = Store.world })
end

function Store.stamp(worldAgeHours)
    if not Store.base then return end
    local active = Store.world
    Store.world = Store.base
    Store.save("world", { { age = worldAgeHours, generation = Store.generation } })
    Store.world = active
end

return Store
