-- Private files under Zomboid/Lua/KnoxAtlas/<world>/. A file is written twice,
-- first beside the old copy and then over it, and ends with a marker, so a crash
-- while saving loses at most the newest change. Reading and writing long files are jobs,
-- a row per step. Lines that cannot be read are set aside in a .damaged file before
-- anything is written over them.
local Json = require "KnoxAtlas/Json"
local Log = require "KnoxAtlas/Log"
local Store = { root = "KnoxAtlas/", world = nil, FORMAT = 2, readOnly = false }

local END = "#end"

-- Returns the lines, and whether the file is complete. nil when there is no file.
local function readAll(path)
    local reader = getFileReader(path, false)
    if not reader then return nil, false end
    local lines = {}
    while true do
        local line = reader:readLine()
        if line == nil then break end
        lines[#lines + 1] = line
    end
    reader:close()
    if #lines == 0 then return nil, false end
    if lines[#lines] ~= END then return lines, false end
    lines[#lines] = nil
    return lines, true
end

local function readLines(path)
    local lines, whole = readAll(path)
    return whole and lines or nil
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

-- Identifies the save. In singleplayer an id is kept inside the save itself, so a
-- restored backup finds its history and a new world with an old name does not. The
-- game writes that only on a full save, so a copy is kept beside it: after a crash in
-- a world's first session it is the copy that still knows the id. On a server the
-- game's own folder name holds the address, port and a hash of the account.
function Store.worldKey()
    if isClient() then return safe("mp-" .. tostring(getWorld():getWorld())) end
    local data = ModData.getOrCreate("KnoxAtlas")
    local name = safe("sp-" .. tostring(getWorld():getWorld()))
    local copy = Store.root .. "ids/" .. name .. ".txt"
    if not data.world then
        local known = not Store.newGame and readLines(copy)
        data.world = known and known[1] or string.format("%d%04d", getTimestamp(), ZombRand(10000))
    end
    writeLines(copy, { data.world })
    return name .. "-" .. data.world
end

local function path(name) return Store.root .. Store.world .. "/" .. name .. ".txt" end

-- PrintWriter hides write errors (a full disk, say), so the copy is read back
-- before the good one is replaced.
local function writeChecked(target, lines)
    if not writeLines(target, lines) then return false end
    local back = readLines(target)
    if not back or #back ~= #lines then return false end
    for i = 1, #lines do if back[i] ~= lines[i] then return false end end
    return true
end

-- Keeps unreadable lines where the player (or a later version) can get at them. The
-- first damaged copy is the one worth keeping; it is never written over.
local function setAside(name, lines)
    local at, n = path(name .. ".damaged"), 1
    while readAll(at) and n < 20 do
        n = n + 1
        at = path(name .. ".damaged" .. tostring(n))
    end
    writeLines(at, lines)
    Log.error("store", { what = "damaged lines set aside", file = name, lines = #lines })
end

function Store.exists(name)
    return readAll(path(name)) ~= nil or readAll(path(name .. ".new")) ~= nil
end

-- A list of JSON lines as a job: step, and a table that then holds `rows` (nil when
-- there is no file) and `damaged`.
function Store.loadJob(name)
    local out = { damaged = false }
    local lines, used, i, bad = nil, "main", 1, {}
    local rows = nil
    return function()
        if not rows then
            local main, whole = readAll(path(name))
            if whole then lines = main
            else
                local spare, spareWhole = readAll(path(name .. ".new"))
                if spareWhole then lines, used = spare, "backup"
                else
                    if not main and not spare then return true end
                    -- Neither copy is complete. Each line stands alone, so whatever can
                    -- still be read is used and the rest is kept.
                    lines, used = main or spare, "partial"
                    if main and spare and #spare > #main then lines = spare end
                    out.damaged = true
                    setAside(name, lines)
                end
            end
            rows = {}
            return false
        end
        local line = lines[i]
        if line then
            i = i + 1
            local value = Json.decode(line)
            if value ~= nil then rows[#rows + 1] = value elseif line ~= END then bad[#bad + 1] = line end
            return false
        end
        if #bad > 0 and not out.damaged then setAside(name, bad) end
        out.rows = rows
        Log.info("store", { what = "loaded", file = name, rows = #rows, bad = #bad, copy = used })
        return true
    end, out
end

function Store.load(name)
    local step, out = Store.loadJob(name)
    while not step() do end
    return out.rows, out.damaged
end

-- Writes rows as a job: step, and a table that then holds `ok`. `encode(row)` may give
-- a different table to store.
function Store.saveJob(name, rows, encode)
    local out, lines, stage = { ok = false }, {}, 0
    return function()
        if Store.readOnly then return true end
        if #lines < #rows then
            local row = rows[#lines + 1]
            lines[#lines + 1] = Json.encode(encode and encode(row) or row)
            return false
        end
        stage = stage + 1
        if stage == 1 then
            if writeChecked(path(name .. ".new"), lines) then return false end
        elseif writeChecked(path(name), lines) then
            out.ok = true
            Log.debug("store", { what = "saved", file = name, rows = #rows })
            return true
        end
        Log.error("store", { what = "could not save", file = name, rows = #rows })
        return true
    end, out
end

function Store.save(name, rows, encode)
    local step, out = Store.saveJob(name, rows, encode)
    while not step() do end
    return out.ok
end

-- The number by which the game itself decides that a server was reset and clears the
-- player's own map of it (GameClient.setResetID). nil when not on a server.
function Store.resetId()
    if not isClient() then return nil end
    local o = getServerOptions():getOptionByName("ResetID")
    local v = o and o:getValue()
    return v ~= nil and tostring(v) or nil
end

-- A wiped server keeps its address. A different reset number is a different world.
-- Failing that its clock is the tell: less than half the age it had is taken as a wipe
-- and gets a separate history, anything closer as a restored backup. A server wiped
-- without either changing cannot be told apart; Store.startOver is for that.
function Store.open(worldAgeHours)
    Store.readOnly = false
    local base = Store.worldKey()
    Store.world = base
    local meta = Store.load("world")
    meta = meta and meta[1]
    local generation = meta and meta.generation or 0
    local reset = Store.resetId()
    if meta and (meta.format or 1) > Store.FORMAT then
        Store.readOnly = true
        Log.error("store", { what = "saved by a newer version; nothing will be written", format = meta.format })
    end
    if isClient() and meta and not Store.readOnly then
        local why = nil
        if reset and meta.reset and reset ~= meta.reset then why = "reset number"
        elseif meta.age and worldAgeHours < meta.age - 24 and worldAgeHours < meta.age / 2 then why = "clock" end
        if why then
            generation = generation + 1
            Log.warn("store", { what = "world restarted", by = why, before = meta.age, now = worldAgeHours, generation = generation })
        end
    end
    Store.base, Store.generation, Store.reset = base, generation, reset
    Store.stamp(worldAgeHours)
    if generation > 0 then Store.world = base .. "-" .. tostring(generation) end
    -- On a server the folder name holds the address, which does not belong in a log.
    Log.info("store", { what = "open", world = not isClient() and Store.world or nil, generation = generation })
end

-- Puts this world's history away and begins an empty one. The old files stay.
function Store.startOver(worldAgeHours)
    if not Store.base or Store.readOnly then return false end
    Store.generation = Store.generation + 1
    Store.stamp(worldAgeHours)
    Store.world = Store.base .. "-" .. tostring(Store.generation)
    Log.info("store", { what = "started over", generation = Store.generation })
    return true
end

function Store.stamp(worldAgeHours)
    if not Store.base then return end
    local active = Store.world
    Store.world = Store.base
    Store.save("world", { { age = worldAgeHours, generation = Store.generation, reset = Store.reset, format = Store.FORMAT } })
    Store.world = active
end

return Store
