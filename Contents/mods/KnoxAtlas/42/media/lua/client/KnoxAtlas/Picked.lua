-- Results the player has ticked, kept across searches until they are cleared. Each is a
-- small record that can be saved, so a collection keeps working in a later session:
--   { key, kind, title, x?, y?, id? }
-- kind = item | place | street | saved | vehicle | route | building | container | fixture
local Util = require "KnoxAtlas/Util"
local Log = require "KnoxAtlas/Log"
local Picked = { list = {}, byKey = {}, version = 0, snapshot = nil, clears = 0 }

-- The record for a search result.
function Picked.entry(result)
    local kind = result.kind
    local e = { kind = kind, title = result.title, x = result.x and Util.round(result.x), y = result.y and Util.round(result.y) }
    -- An item by its ID, which does not change with the language as its name does.
    if kind == "item" then e.id = result.group.types[1]
    elseif kind == "place" then e.id = result.room
    elseif kind == "street" then e.id = result.title
    elseif kind == "saved" then e.id = result.place.id
    elseif kind == "vehicle" then e.id = result.vehicle.key
    elseif kind == "route" then e.id = result.route.name
    elseif kind == "building" then e.id = result.building.id
    elseif kind == "container" then e.id = result.record.key
    elseif kind == "fixture" then e.id = result.room .. "/" .. result.container
    elseif kind == "search" then e.id = result.search.name
    elseif kind == "collection" then e.id = result.collection.name end
    e.key = kind .. ":" .. tostring(e.id)
    return e
end

function Picked.has(key) return Picked.byKey[key] ~= nil end
function Picked.count() return #Picked.list end

local function changed(what, n)
    Picked.version = Picked.version + 1
    Log.step("picked " .. what, { count = n, total = #Picked.list })
    if Picked.onChange then Picked.onChange() end
end

local function put(e)
    if Picked.byKey[e.key] then return false end
    Picked.list[#Picked.list + 1] = e
    Picked.byKey[e.key] = e
    return true
end

function Picked.toggle(e)
    if Picked.byKey[e.key] then
        Picked.remove(e.key)
        return false
    end
    put(e)
    changed("added", 1)
    return true
end

function Picked.remove(key)
    local e = Picked.byKey[key]
    if not e then return false end
    Picked.byKey[key] = nil
    table.remove(Picked.list, Util.indexOf(Picked.list, e))
    changed("removed", 1)
    return true
end

-- Many at once. `snapshot` says what they came from ({ query, total }), so a later
-- change in the data cannot quietly swap what was chosen.
function Picked.addAll(entries, snapshot)
    local n = 0
    for _, e in ipairs(entries) do if put(e) then n = n + 1 end end
    if snapshot then Picked.snapshot = snapshot end
    changed("added", n)
    return n
end

function Picked.clear()
    local n = #Picked.list
    Picked.list, Picked.byKey, Picked.snapshot = {}, {}, nil
    Picked.clears = Picked.clears + 1
    changed("cleared", n)
end

-- Of the picked ones, how many are not among `results` (left out by the search now shown).
function Picked.hiddenBy(results)
    local shown = {}
    for _, r in ipairs(results or {}) do shown[Picked.entry(r).key] = true end
    local n = 0
    for _, e in ipairs(Picked.list) do if not shown[e.key] then n = n + 1 end end
    return n
end

-- A copy of the list, for saving.
function Picked.copy()
    local out = {}
    for i, e in ipairs(Picked.list) do
        local c = {}
        for k, v in pairs(e) do c[k] = v end
        out[i] = c
    end
    return out
end

return Picked
