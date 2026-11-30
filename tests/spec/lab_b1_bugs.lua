-- Bugs found by game test batch 1 (tools/trace.py rows DAT-09, UX-04, UX-08, QRY-08). Expected values are worked out by hand
-- from the request, never from the code under test: a search says when a source not in use could have given a result; the
-- `pins` setting is the bound of every kind of pin; the undo of Skip optional stops puts the stops back (in
-- route_planning.lua); a listed place says how old its data is, or that that is not known.
--   lua5.1 tests/run.lua [path to the game's media folder] lab_b1_bugs
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

local Json = require "KnoxAtlas/Json"
local Search = require "KnoxAtlas/Search"
local Packs = require "KnoxAtlas/Packs"
local Why = require "KnoxAtlas/Why"
local Options = require "KnoxAtlas/Options"
T.quietLog()
local files = {}
T.installGame({ files = function() return files end })
T.installFonts()
-- The text of a key with what was put in it: "UI_KnoxAtlas_sourcesProblem:1".
getText = function(key, ...) return key .. (select("#", ...) > 0 and (":" .. table.concat({ ... }, "|")) or "") end
local function none() return nil end
local root = setmetatable({}, { __index = function() return none end })
root.__index = root
function root.new(cls, x, y, w, h) return setmetatable({ x = x, y = y, width = w, height = h }, cls) end
function root.derive(cls, name)
    local d = setmetatable({ Type = name }, { __index = cls })
    d.__index = d
    return d
end
for _, name in ipairs({ "ISPanelJoypad", "ISPanel", "ISTextEntryBox", "ISButton" }) do
    package.preload["ISUI/" .. name] = function() _G[name] = root:derive(name) end
end
getTexture = function() return {} end
Keyboard = { KEY_ESCAPE = 1, KEY_INSERT = 210, KEY_APPS = 221, KEY_F10 = 68, KEY_RETURN = 28, KEY_NUMPADENTER = 156, KEY_UP = 200, KEY_DOWN = 208 }
Joypad = { AButton = 1, BButton = 2, XButton = 3, YButton = 4 }
isShiftKeyDown = function() return false end
isCtrlKeyDown = function() return false end
getTimestampMs = function() return 1000 end
getCore = function() return { getOptionMeasurementFormat = function() return "Metric" end } end
T.loadKeepingEnv("KnoxAtlas/Game")
local SearchBox = require "KnoxAtlas/ui/SearchBox"
local Select = require "KnoxAtlas/ui/Select"
local Targets = require "KnoxAtlas/ui/Targets"
local Work = require "KnoxAtlas/Work"
local World = require "KnoxAtlas/World"
local Game = require "KnoxAtlas/Game"

local function lines(list)
    local i = 0
    return { readLine = function() i = i + 1 return list[i] end, close = function() end }
end
local function manifestLine(id, extra)
    local m = { pack = 1, providerId = id, lineageId = "up-" .. id, version = 1, license = "CC-BY-4.0", attribution = "Mapped by " .. id,
        domains = { "places" }, builds = { "42" }, maps = { "Muldraugh, KY" }, access = "owner-published test data" }
    for k, v in pairs(extra or {}) do m[k] = v end
    return Json.encode(m)
end
local function loadPacks(packs)
    Packs.reset()
    Packs.applySettings({})
    local mods = {}
    for mod in pairs(packs) do mods[#mods + 1] = mod end
    table.sort(mods)
    local step = Packs.loadJob({ mods = mods, build = "42.22.2", maps = { "Muldraugh, KY" },
        open = function(mod) return packs[mod] and lines(packs[mod]) end,
        load = function() return function() return true end, { rows = nil, damaged = false } end, now = 1700000000 })
    for _ = 1, 10000 do if step() then break end end
end

-- DAT-09 -----------------------------------------------------------------------------
-- The field with its list, made as the game makes it; shows the answer to `text` as SearchBox:show does.
local function rowsFor(text)
    local box = SearchBox:new(setmetatable({ width = 1200, height = 900 }, { __index = function() return none end }))
    box:createChildren()
    local shown
    box.list.setRows = function(_, rows) shown = rows end
    box.entry.getInternalText = function() return text end
    local job = Search.job(text, 0, 0, 10, {})
    for _ = 1, 10000 do if job.step() then break end end
    box:show(text, job, 0)
    local titles = {}
    for _, row in ipairs(shown) do titles[#titles + 1] = row.title end
    return titles, job
end
local function has(titles, wanted)
    for _, title in ipairs(titles) do if title == wanted then return true end end
    return false
end

test("a result that a source not in use would have given may be missing: the search says sources are off, with results too", function()
    T.index()
    -- Alpha is in use and lists nothing about nails; Beta lists a place named Nails Depot and is turned off.
    loadPacks({ A = { manifestLine("alpha"), '{"id":"1","name":"Quiet Pond","x":100,"y":200,"cat":"water"}', '{"end":1}' },
        B = { manifestLine("beta"), '{"id":"9","name":"Nails Depot","x":300,"y":400}', '{"end":1}' } })
    local step = Packs.setOn("beta", false)
    while not step() do end
    eq(#Packs.problems(), 1, "one source is not in use")
    local titles = rowsFor("nails")
    local nails = false
    for _, title in ipairs(titles) do if string.find(title, "Nails", 1, true) then nails = true end end
    eq(nails, true, "the search found nails (items), none of them listed places")
    eq(has(titles, "UI_KnoxAtlas_sourcesProblem:1"), true, "and says that one source is off")
    -- A query a listed place cannot answer (only items are asked for) has nothing missing to say.
    titles = rowsFor("kind:item nails")
    eq(has(titles, "UI_KnoxAtlas_sourcesProblem:1"), false, "kind:item cannot have listed places among its answers")
    -- Nothing found: still said.
    titles = rowsFor("zzzzqq")
    eq(has(titles, "UI_KnoxAtlas_sourcesProblem:1"), true, "nothing found: said")
    -- Every source in use: nothing to say.
    step = Packs.setOn("beta", true)
    while not step() do end
    eq(#Packs.problems(), 0)
    titles = rowsFor("nails")
    eq(has(titles, "UI_KnoxAtlas_sourcesProblem:1"), false, "all sources in use: not said")
    Packs.reset()
end)

-- UX-04 ------------------------------------------------------------------------------
-- 130 tool stores 20 tiles apart, each holding nails in the loot tables, all known to the player.
local function worldOfStores()
    local Items, Memory, Places = require "KnoxAtlas/Items", require "KnoxAtlas/Memory", require "KnoxAtlas/Places"
    local step = Items.builder(T.list({ T.item("Nails", "Base.Nails", "Material") }))
    while not step() do end
    local stores = {}
    for i = 1, 130 do stores[i] = T.building(i * 20, 0, "toolstore") end
    step = World.builder(T.list(stores))
    while not step() do end
    T.build({ suburbs = { toolstore = { shelves = { rolls = 1, items = { "Nails", 40 } } } } })
    Memory.reset() Places.list, Places.routes = {}, {}
end
local function selectAndWait(fn)
    local clock, player, visited = getTimestampMs, getSpecificPlayer, WorldMapVisited
    local t = 0
    getSpecificPlayer = function() return nil end
    WorldMapVisited = { getInstance = function() return { isKnown = function() return true end } end }
    getTimestampMs = function() t = t + 1 return t end
    local ok, why = pcall(function() fn() for _ = 1, 400 do Work.tick(3, 3) end end)
    getTimestampMs, getSpecificPlayer, WorldMapVisited = clock, player, visited
    if not ok then error(why, 0) end
end

test("the pins setting is the bound of the pins of an item and of a kind of room, above 40 and 60 too", function()
    worldOfStores()
    local Items = require "KnoxAtlas/Items"
    for _, most in ipairs({ 10, 40, 100, 120 }) do
        Options.world.pins = most
        selectAndWait(function() Select.item(Items.byName["Nails"]) end)
        -- 130 stores could hold nails and none was seen, so every pin is a likely place: as many as the setting allows.
        eq(#Select.pins, most, "item pins with the setting at " .. most)
        selectAndWait(function() Select.rooms("Tool stores", { "toolstore" }, "map_building") end)
        eq(#Select.pins, most, "room pins with the setting at " .. most)
    end
    Options.world.pins = nil
    Select.clear()
end)

test("the pins setting also bounds the pins of what is picked", function()
    worldOfStores()
    local Picked = require "KnoxAtlas/Picked"
    Picked.clear()
    local entries = {}
    for i = 1, 130 do entries[i] = Picked.entry({ kind = "building", title = "Store " .. i, building = World.buildings[i], x = i * 20, y = 0 }) end
    Picked.addAll(entries)
    Options.world.pins = 30
    selectAndWait(function() Select.picked() end)
    eq(#Select.pins, 30, "130 picked buildings, the setting at 30 (not the constant 120)")
    Options.world.pins = 120
    selectAndWait(function() Select.picked() end)
    eq(#Select.pins, 120, "the setting at its most")
    Options.world.pins = nil
    Picked.clear()
    Select.clear()
end)

-- QRY-08 -----------------------------------------------------------------------------
local DAY = 86400
-- 2026-11-20 00:00 UTC in Unix seconds, as `date -u -d 2026-11-20 +%s` gives it (not worked out by the code under test).
local NOV20 = 1795132800

test("the age of a source's data from the date it gives: whole days, none made up when it gives none or a bad one", function()
    eq(Why.dateDays("2026-11-20", NOV20 + 9 * DAY + 3600), 9)
    eq(Why.dateDays("2026-11-20", NOV20 + 3600), 0, "the same day")
    eq(Why.dateDays("2026-11-20", NOV20 + DAY), 1)
    eq(Why.dateDays("2024-02-29", NOV20), 995, "a leap day is a real day: 2024-02-29 to 2026-11-20 is 995 days")
    eq(Why.dateDays("2025-02-29", NOV20), nil, "2025 has no 29 February")
    eq(Why.dateDays("2026-13-01", NOV20), nil) eq(Why.dateDays("last week", NOV20), nil) eq(Why.dateDays(nil, NOV20), nil)
    eq(Why.dateDays("2026-11-20", nil), nil, "no clock: not known")
    eq(Why.dateDays("2030-01-01", NOV20), nil, "a date in the future is not an age")
end)

test("a listed place says the age of its source's data, or that its age is not known, in its tag and in Why this result", function()
    T.index()
    loadPacks({ A = { manifestLine("alpha", { updated = "2026-11-20", name = "Alpha Atlas" }), '{"id":"1","name":"Knox Gas","x":100,"y":200,"cat":"fuel"}', '{"end":1}' },
        B = { manifestLine("beta", { name = "Beta Places" }), '{"id":"9","name":"Big Oak","x":300,"y":400,"cat":"tree"}', '{"end":1}' } })
    eq(Packs.view("alpha", 1).updated, "2026-11-20") eq(Packs.view("beta", 1).updated, nil, "beta gives no date")
    local say = function(key, ...) return key .. (select("#", ...) > 0 and (":" .. table.concat({ ... }, "|")) or "") end
    local function why(name, now)
        local rows = Search.run("kind:listed " .. name, 0, 0, 10, {})
        eq(#rows, 1, name)
        return table.concat(Why.lines(rows[1], { say = say, now = now, ago = function() return "" end, chance = function() return "" end,
            source = function(id) return id end }), ";")
    end
    local dated = why("knox", NOV20 + 9 * DAY)
    eq(string.find(dated, "why_listedAge:alpha|2026-11-20|daysAgo:9", 1, true) ~= nil, true, dated)
    eq(string.find(dated, "why_listedAgeNone", 1, true), nil)
    local undated = why("oak", NOV20 + 9 * DAY)
    eq(string.find(undated, "why_listedAgeNone", 1, true) ~= nil, true, undated)
    eq(string.find(undated, "why_listedAge:", 1, true), nil)
    -- The row's tag.
    local titles = {}
    local box = SearchBox:new(setmetatable({ width = 1200, height = 900 }, { __index = function() return none end }))
    box:createChildren()
    local shown
    box.list.setRows = function(_, rows) shown = rows end
    getTimestamp = function() return NOV20 + 9 * DAY end
    for _, name in ipairs({ "knox", "oak" }) do
        box.entry.getInternalText = function() return name end
        local job = Search.job("kind:listed " .. name, 0, 0, 10, {})
        for _ = 1, 10000 do if job.step() then break end end
        box:show(name, job, 0)
        local sub
        for _, row in ipairs(shown) do if row.sub and string.find(row.sub, "kind_listed", 1, true) then sub = row.sub end end
        titles[name] = sub
    end
    eq(string.find(titles.knox or "", "UI_KnoxAtlas_listedAge:UI_KnoxAtlas_daysAgo:9", 1, true) ~= nil, true, tostring(titles.knox))
    eq(string.find(titles.oak or "", "UI_KnoxAtlas_listedAgeNone", 1, true) ~= nil, true, tostring(titles.oak))
    Packs.reset()
end)

T.finish()
