-- Behaviour of the pure modules. Expected values are worked out by hand from the
-- request or from the game's own rules, never from the code under test.
--   lua5.1 tests/run.lua [path to the game's media folder]
package.path = "Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
local failed, passed, current = 0, 0, ""
local function test(name, fn)
    current = name
    local ok, why = xpcall(fn, debug.traceback)
    if ok then passed = passed + 1 else failed = failed + 1 io.write("FAIL " .. name .. "\n     " .. tostring(why) .. "\n") end
end
local function eq(got, want, what)
    if got ~= want then error((what or "value") .. ": got " .. tostring(got) .. ", want " .. tostring(want), 2) end
end
local function near(got, want, tolerance, what)
    if not got or math.abs(got - want) > (tolerance or 1e-6) then error((what or "value") .. ": got " .. tostring(got) .. ", want " .. tostring(want), 2) end
end

local Util = require "KnoxAtlas/Util"
local Json = require "KnoxAtlas/Json"
local Log = require "KnoxAtlas/Log"
Log.sink = function() end
local Restock = require "KnoxAtlas/Restock"
local Loot = require "KnoxAtlas/Loot"
local Roads = require "KnoxAtlas/Roads"
local Memory = require "KnoxAtlas/Memory"
local World = require "KnoxAtlas/World"
local Items = require "KnoxAtlas/Items"
local Search = require "KnoxAtlas/Search"
local Route = require "KnoxAtlas/Route"
local Trip = require "KnoxAtlas/Trip"
local Names = require "KnoxAtlas/Names"
local Places = require "KnoxAtlas/Places"
local Store = require "KnoxAtlas/Store"

-- Utilities ------------------------------------------------------------------
test("compass: +x is east, +y is south, every octant", function()
    local want = { { 1, 0, "E" }, { 1, 1, "SE" }, { 0, 1, "S" }, { -1, 1, "SW" }, { -1, 0, "W" }, { -1, -1, "NW" }, { 0, -1, "N" }, { 1, -1, "NE" }, { 0, 0, "E" } }
    for _, w in ipairs(want) do eq(Util.compass(0, 0, w[1], w[2]), w[3]) end
end)
test("project clamps to the segment ends", function()
    local d, x, y, t = Util.project(5, 3, 0, 0, 10, 0)
    eq(d, 3) eq(x, 5) eq(y, 0) eq(t, 0.5)
    d, x = Util.project(13, 4, 0, 0, 10, 0)
    eq(d, 5) eq(x, 10)
end)
test("distances and durations read naturally", function()
    eq(Util.distance(322, false), "320 m") eq(Util.distance(1499, false), "1.5 km")
    eq(Util.duration(42), "42 s") eq(Util.duration(150), "3 min") eq(Util.duration(4620), "1 h 17 min")
end)
test("sortBy keeps ties in order", function()
    local l = Util.sortBy({ { 1, "a" }, { 0, "b" }, { 1, "c" }, { 0, "d" } }, function(v) return v[1] end)
    eq(l[1][2] .. l[2][2] .. l[3][2] .. l[4][2], "bdac")
end)

-- JSON -------------------------------------------------------------------------
test("json encodes to the documented text", function()
    eq(Json.encode({ b = true, a = { 1, 2.5, -3 }, c = 'q"\\\n' }), '{"a":[1,2.5,-3],"b":true,"c":"q\\"\\\\\\n"}')
    eq(Json.encode({}), "{}")
    eq(Json.encode({ x = 1 / 0 }), '{"x":null}') eq(Json.encode({ 0.000024 }), "[0.000024]", "small numbers survive")
end)
test("json survives a round trip", function()
    local v = Json.decode(Json.encode({ list = { "x", "y" }, n = -12.25, t = { k = { deep = "v\tw" } } }))
    eq(v.list[2], "y") eq(v.n, -12.25) eq(v.t.k.deep, "v\tw")
end)
test("json rejects damaged text instead of guessing", function()
    for _, bad in ipairs({ "", "{", '{"a":1', "[1,]", '{"a" 1}', '"open', "nope", "{} x" }) do
        local v, why = Json.decode(bad)
        eq(v, nil, bad) assert(why, "no reason for " .. bad)
    end
end)

-- Files --------------------------------------------------------------------------
local files = {}
function getFileWriter(path) local buf = {} return { write = function(_, s) buf[#buf + 1] = s end, close = function() files[path] = table.concat(buf) end } end
function getFileReader(path)
    local text = files[path]
    if not text then return nil end
    local lines, i = {}, 0
    for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
    return { readLine = function() i = i + 1 return lines[i] end, close = function() end }
end
function isClient() return false end
local resetId = "7"
function getServerOptions() return { getOptionByName = function(_, name) return name == "ResetID" and { getValue = function() return resetId end } or nil end } end
local worldName = "Test"
modData = {}
ModData = { getOrCreate = function(tag) modData[tag] = modData[tag] or {} return modData[tag] end }
function getTimestamp() return 1700000000 + math.random(1e6) end
function ZombRand(n) return math.random(n) - 1 end
function getWorld() return { getGameMode = function() return "Sandbox" end, getWorld = function() return worldName end } end

test("a save cut short falls back to the other copy", function()
    files = {} Store.open(10)
    Store.save("places", { { name = "one" }, { name = "two" } })
    local path = "KnoxAtlas/" .. Store.world .. "/places.txt"
    files[path] = files[path]:sub(1, 20)
    local rows = Store.load("places")
    eq(#rows, 2) eq(rows[2].name, "two")
end)
test("saving again after a cut-off save never risks the only good copy", function()
    local realWriter = getFileWriter
    local cut = nil -- characters that still reach the disk
    getFileWriter = function(path)
        files[path] = ""
        return { write = function(_, s)
            if cut then s = s:sub(1, cut) cut = cut - #s end
            files[path] = files[path] .. s
        end, close = function() end }
    end
    local realPrint = print print = function() end
    for first = 0, 60, 3 do
        for second = 0, 60, 3 do
            files = {} cut = nil Store.open(1)
            Store.save("places", { { name = "kept" } })
            cut = first Store.save("places", { { name = "kept" }, { name = "b" } })
            -- The game is restarted, and the next save is cut off as well.
            cut = nil Store.open(1) Store.load("places")
            cut = second Store.save("places", { { name = "kept" }, { name = "c" } })
            cut = nil Store.open(1)
            local rows = Store.load("places")
            eq(rows and rows[1] and rows[1].name, "kept", "cut at " .. first .. " then " .. second)
        end
    end
    getFileWriter, print = realWriter, realPrint
end)
test("a save that cannot be written stays pending and keeps the old copy", function()
    files = {} Store.open(1) Memory.reset()
    Memory.observe({ key = "k", x = 1, y = 1, z = 0, type = "crate", items = { Axe = 1 }, count = 1, at = 1 }, true) Memory.save()
    Memory.observe({ key = "k", x = 1, y = 1, z = 0, type = "crate", items = { Axe = 2 }, count = 2, at = 2 }, true)
    local realWriter, realPrint = getFileWriter, print
    print = function() end
    getFileWriter = function() return { write = function() end, close = function() end } end
    Memory.save()
    getFileWriter = function() return nil end
    Memory.save()
    getFileWriter, print = realWriter, realPrint
    local rows = Store.load("seen-0_0") eq(rows[1].count, 1, "old copy intact")
    Memory.save() eq(Store.load("seen-0_0")[1].count, 2, "written once possible")
end)
test("a wiped server starts a separate history; a restored backup does not", function()
    isClient = function() return true end
    files = {} Store.open(500) Store.save("places", { { name = "old", x = 1, y = 1 } })
    Store.open(300) eq(Store.load("places")[1].name, "old", "older backup")
    Store.open(90)
    eq(Store.load("places"), nil)
    Store.save("places", { { name = "new" } })
    Store.open(91)
    eq(Store.load("places")[1].name, "new")
    isClient = function() return false end
end)
test("a server's reset number tells worlds apart whatever the clock says", function()
    isClient = function() return true end
    local realPrint = print print = function() end
    files = {} resetId = "7" Store.open(500) Store.save("places", { { name = "old" } })
    Store.open(501) eq(Store.load("places")[1].name, "old")
    resetId = "8" Store.open(502) eq(Store.load("places"), nil, "reset, with a clock that looks fine")
    Store.open(503) eq(Store.load("places"), nil, "and only once")
    Store.save("places", { { name = "new" } }) Store.startOver(504) eq(Store.load("places"), nil) Store.open(505) eq(Store.load("places"), nil)
    print = realPrint resetId = "7" isClient = function() return false end
end)
test("in singleplayer the id kept in the save decides, not its name or clock", function()
    files = {} modData = {} Store.open(500) Store.save("places", { { name = "mine" } })
    Store.open(1) eq(Store.load("places")[1].name, "mine", "backup")
    modData = {} Store.newGame = true Store.open(400) eq(Store.load("places"), nil, "new world, same name")
    Store.newGame = nil
end)
test("a crash before the first full save keeps the history", function()
    files = {} modData = {} Store.newGame = true Store.open(2) Store.save("places", { { name = "mine" } })
    modData = {} Store.newGame = nil Store.open(2) eq(Store.load("places")[1].name, "mine")
end)

-- Restock: zombie.LootRespawn.checkChunk / respawnInChunk / respawnInContainer -----
local rules = { interval = 168, maxItems = 5, seenHours = 0, construction = true }
local town = { zone = "TownZone", seenHours = 999, built = false }
local function status(c, place, now, r) return Restock.status(r or rules, c, place or town, now) end
test("restock is off when the sandbox interval is 0", function() eq(status({ at = 0, items = 0 }, nil, 999, { interval = 0, maxItems = 5, seenHours = 0 }).state, "off") end)
test("restock check passes at each multiple of the interval", function()
    eq(status({ at = 100, items = 2, looted = true }, nil, 167.9).state, "waiting")
    near(status({ at = 100, items = 2, looted = true }, nil, 150).hours, 18)
    eq(status({ at = 100, items = 2, looted = true }, nil, 168).state, "possible")
    eq(status({ at = 170, items = 2, looted = true }, nil, 300).state, "waiting", "seen after the last check")
end)
test("a container holding the limit does not restock, one fewer does", function()
    eq(status({ at = 0, items = 5, looted = true }, nil, 200).state, "blocked")
    eq(status({ at = 0, items = 4, looted = true }, nil, 200).state, "possible")
end)
test("only town zones and trailer parks restock", function()
    for _, zone in ipairs({ "TownZone", "TownZones", "TrailerPark" }) do eq(status({ at = 0, items = 0, looted = true }, { zone = zone }, 200).state, "possible", zone) end
    for _, zone in ipairs({ "Forest", "Nav", "Vegitation" }) do eq(status({ at = 0, items = 0, looted = true }, { zone = zone }, 200).state, "never", zone) end
    eq(Restock.status(rules, { at = 0, items = 0 }, nil, 200).state, "never")
end)
test("a claimed safehouse does not restock when the server says so", function()
    local r = { interval = 168, maxItems = 5, seenHours = 0, safehouse = true }
    eq(status({ at = 0, items = 0, looted = true }, { zone = "TownZone", safehouse = true }, 200, r).why, "safehouse")
    r.safehouse = false
    eq(status({ at = 0, items = 0, looted = true }, { zone = "TownZone", safehouse = true }, 200, r).state, "possible")
end)
test("untouched, player-built and construction containers are excluded", function()
    eq(status({ at = 0, items = 0, looted = false }, nil, 200).why, "untouched")
    eq(status({ at = 0, items = 0, looted = true, playerMade = true }, nil, 200).why, "playerMade")
    eq(status({ at = 0, items = 0, looted = true }, { zone = "TownZone", built = true }, 200).why, "construction")
end)
test("with a seen-hours rule a passed check is only ever a maybe", function()
    local r = { interval = 168, maxItems = 5, seenHours = 24, construction = false }
    eq(status({ at = 100, items = 0, looted = true }, nil, 150, r).state, "waiting")
    local s = status({ at = 100, items = 0, looted = true }, nil, 200, r)
    eq(s.state, "possible") eq(s.unsure, true)
    eq(status({ at = 100, items = 0, looted = true }, nil, 200).unsure, nil)
end)
test("a rule the game does not have is unknown, not off", function()
    eq(status({ at = 0, items = 0 }, nil, 999, { maxItems = 5, seenHours = 0 }).state, "unknown")
    eq(status({ at = 0, items = 0 }, nil, 999, { interval = 168, seenHours = 0 }).state, "unknown")
end)
test("a client that cannot know about looting does not call it untouched", function()
    eq(status({ at = 0, items = 0 }, nil, 200).state, "possible")
end)

-- Versioned restock mechanics (RSP-02): the table of what 42.22.2's zombie.LootRespawn does, checked against the build --
test("the restock rules are verified on the build they were read from, and unverified on any other", function()
    local options = { HoursForLootRespawn = 168, MaxItemsForLootRespawn = 5, SeenHoursPreventLootRespawn = 0, ConstructionPreventsLootRespawn = true }
    local function check(build, client, drop)
        return Restock.verify({ build = build, client = client, option = function(name) if name == drop then return nil end return options[name] end,
            serverOption = function(name) return name == "SafehousePreventsLootRespawn" and true or nil end })
    end
    -- "42.22.2 3d39148846" is what the game gave in this build (docs/capabilities.json); anything may follow it.
    eq(check("42.22.2 3d39148846", false).state, "verified")
    eq(check("42.22.2 3d39148846 something else", true).state, "verified")
    local other = check("42.23.0 3d39148846", false)
    eq(other.state, "unverified") eq(other.why[1], "build 42.23.0 3d39148846")
    eq(check("42.22.21 3d39148846", false).state, "unverified", "a longer number that starts with the same digits is another build")
    eq(check("42.22.2 ffffffffff", false).why[1], "revision of 42.22.2", "the same number from another revision")
    eq(check("42.22", false).state, "unverified")
    local lacking = check("42.22.2 3d39148846", false, "MaxItemsForLootRespawn")
    eq(lacking.state, "unverified") eq(lacking.why[1], "option MaxItemsForLootRespawn", "a build without an option it reads is not this build")
    local noServer = Restock.verify({ build = "42.22.2 3d39148846", client = true, option = function(name) return options[name] end, serverOption = function() return nil end })
    eq(noServer.why[1], "server option SafehousePreventsLootRespawn", "a multiplayer client reads the server's safehouse rule")
    eq(Restock.verify({ build = "42.22.2 3d39148846", client = false, option = function(name) return options[name] end, serverOption = function() error("single player has no server options") end }).state, "verified")
end)
test("on an unverified build nothing is claimed about restocking, not even that it is off", function()
    local r = { interval = 168, maxItems = 5, seenHours = 0, construction = true, unverified = true }
    eq(status({ at = 0, items = 0, looted = true }, nil, 999, r).state, "unverified")
    r.interval = 0
    eq(status({ at = 0, items = 0, looted = true }, nil, 999, r).state, "unverified", "an interval of 0 is only 'off' where the table says so")
    r.unverified = nil
    eq(status({ at = 0, items = 0, looted = true }, nil, 999, r).state, "off")
end)
test("the table names exactly the options the code reads, and every fact says where it was read from", function()
    local asked = {}
    local realOptions = getSandboxOptions
    getSandboxOptions = function() return { getOptionByName = function(_, name) asked[#asked + 1] = name return { getValue = function() return 1 end } end } end
    local realClient = isClient
    isClient = function() return false end
    Restock.verdict = nil
    Restock.rules()
    getSandboxOptions, isClient = realOptions, realClient
    table.sort(asked)
    local declared = {}
    for _, o in ipairs(Restock.MECHANICS.options) do declared[#declared + 1] = o.name end
    table.sort(declared)
    eq(table.concat(asked, ","), table.concat(declared, ","), "what Restock.rules reads against what the table declares")
    local ids = {}
    for _, f in ipairs(Restock.MECHANICS.facts) do
        assert(f.id and #f.rule > 20 and #f.where > 10, "a fact without its rule or its source: " .. tostring(f.id))
        ids[#ids + 1] = f.id
    end
    -- The facts read from the class (javap -c zombie.LootRespawn, 42.22.2), in the order of the code.
    eq(table.concat(ids, ","), "side,off,schedule,zone,construction,seen,safehouse,container,comparator,yield")
    eq(Restock.MECHANICS.build, "42.22.2")
end)
test("the comparator in the table is the one the code applies: fewer than the limit, not at most", function()
    -- respawnInContainer: `if (size >= max) return;`, so 4 of 5 may refill and 5 of 5 may not.
    eq(Restock.MECHANICS.facts[9].id, "comparator")
    eq(status({ at = 0, items = 4, looted = true }, nil, 200).state, "possible")
    eq(status({ at = 0, items = 5, looted = true }, nil, 200).state, "blocked")
end)

-- Loot: zombie.inventory.ItemPickerJava.doRollItemInternal -------------------------
local function build(env)
    env.modifier = env.modifier or function() return 1 end
    local step = Loot.builder(env)
    while not step() do end
end
test("a roll succeeds weight in 100, each roll independently", function()
    build({ suburbs = { kitchen = { counter = { rolls = 2, items = { "Pan", 10 } } } } })
    near(Loot.sources({ "Base.Pan" }).rooms.kitchen.containers.counter, 1 - 0.9 * 0.9)
end)
test("sandbox loot modifier scales items and 0 removes them", function()
    build({ suburbs = { kitchen = { counter = { rolls = 1, items = { "Pan", 10, "Knife", 10 } } } }, modifier = function(i) return i == "Base.Pan" and 0.5 or 0 end })
    near(Loot.sources({ "Base.Pan" }).rooms.kitchen.chance, 0.05)
    eq(Loot.byItem["Base.Knife"], nil)
end)
test("junk ignores the modifier and uses 1.4 times the weight", function()
    build({ suburbs = { kitchen = { counter = { rolls = 1, items = {}, junk = { rolls = 1, items = { "Cork", 10 } } } } }, modifier = function() return 0.2 end })
    near(Loot.sources({ "Base.Cork" }).rooms.kitchen.chance, 0.14)
end)
test("procedural lists share a container by weight; forced ones stand alone", function()
    build({ procedural = { A = { rolls = 1, items = { "Axe", 50 } }, B = { rolls = 1, items = { "Saw", 50 } }, C = { rolls = 1, items = { "Gun", 50 } } },
        suburbs = { garage = { crate = { procedural = true, procList = { { name = "A", min = 0, max = 99, weightChance = 30 }, { name = "B", min = 0, max = 99, weightChance = 10 }, { name = "C", min = 0, max = 99, forceForRooms = "armory" } } } } } })
    near(Loot.sources({ "Base.Axe" }).rooms.garage.chance, 0.5 * 0.75)
    near(Loot.sources({ "Base.Saw" }).rooms.garage.chance, 0.5 * 0.25)
    local gun = Loot.sources({ "Base.Gun" }).rooms.garage
    eq(gun.chance, 0, "not in an ordinary garage") near(gun.needs[1].chance, 0.5) eq(gun.needs[1].rooms[1], "armory")
end)
test("loot forced by another room is only offered where that room exists", function()
    local step = World.builder((function(rows) return { size = function() return #rows end, get = function(_, i) return rows[i + 1] end } end)({
        (function() local rooms = { "garage" } return { getRooms = function() return { size = function() return 1 end, get = function() return { getName = function() return rooms[1] end, getZ = function() return 0 end } end } end, getX = function() return 0 end, getY = function() return 0 end, getX2 = function() return 9 end, getY2 = function() return 9 end } end)(),
        (function() local rooms = { "garage", "armory" } return { getRooms = function() return { size = function() return 2 end, get = function(_, i) return { getName = function() return rooms[i + 1] end, getZ = function() return 0 end } end } end, getX = function() return 50 end, getY = function() return 0 end, getX2 = function() return 59 end, getY2 = function() return 9 end } end)() }))
    while not step() do end
    Memory.reset()
    local w = Search.where({ name = "Gun", types = { "Base.Gun" } }, 0, 0, nil, 5)
    eq(w.total, 1) eq(w.likely[1].building.x, 50)
    -- There it replaces the ordinary draw, so ordinary loot is only in the other one.
    w = Search.where({ name = "Axe", types = { "Base.Axe" } }, 0, 0, nil, 5)
    eq(w.total, 1) eq(w.likely[1].building.x, 0)
end)
test("what could be here says when only some fixtures hold it", function()
    build({ procedural = { S = { rolls = 1, items = { "Mag", 80 } }, P = { rolls = 1, items = { "Comb", 60 } } },
        suburbs = { garage = { shelf = { procedural = true, procList = { { name = "S", forceForTiles = "salon_1" }, { name = "P", weightChance = 10 } } } } } })
    local by = {}
    for _, row in ipairs(Loot.inRoom("garage", 10)) do by[row.item] = row end
    eq(by["Base.Mag"].special, true) eq(by["Base.Comb"].special, nil) near(by["Base.Comb"].chance, 0.6)
end)
test("loot tied to a particular fixture is offered as such", function()
    build({ procedural = { S = { rolls = 1, items = { "Mag", 80 } }, P = { rolls = 1, items = { "Comb", 80 } } },
        suburbs = { garage = { shelf = { procedural = true, procList = { { name = "S", forceForTiles = "salon_1;salon_2" }, { name = "P", weightChance = 10 } } } } } })
    local w = Search.where({ name = "Mag", types = { "Base.Mag" } }, 0, 0, nil, 5)
    eq(w.likely[1].special, true) near(w.likely[1].top, 0.8 * 0.25)
    eq(Search.where({ name = "Comb", types = { "Base.Comb" } }, 0, 0, nil, 5).likely[1].special, false)
end)
test("zombies, bags, vehicles and any-room containers are told apart", function()
    build({ suburbs = { all = { crate = { rolls = 1, items = { "Nail", 20 } }, inventorymale = { rolls = 1, items = { "Nail", 20 } }, Outfit_Police = { rolls = 1, items = { "Nail", 20 } } }, Bag_School = { rolls = 1, items = { "Nail", 20 } } },
        vehicles = { { Van = { Normal = { TruckBed = { rolls = 1, items = { "Nail", 20 } } } } } } })
    local s = Loot.sources({ "Base.Nail" })
    near(s.anywhere.crate, 0.2) near(s.zombies.any, 0.2) near(s.zombies.Police, 0.2) near(s.bags.Bag_School, 0.2) near(s.vehicles.Van, 0.2)
    eq(Util.isEmpty(s.rooms), true)
end)

-- Roads ------------------------------------------------------------------------------
local function street(name, width, ...) return { name = name, width = width, pts = { ... } } end
-- Main St runs west-east; A and B join it from the north ending at its edge (y=96,
-- half of width 8 short of y=100); Back St joins A and B in the north.
local function town2()
    Roads.build({ street("Main St", 8, 0, 100, 400, 100), street("A St", 6, 100, 0, 100, 96), street("B St", 6, 300, 0, 300, 96), street("Back St", 6, 97, 0, 303, 0),
        street("Old Railroad", 4, 0, 50, 400, 50), street("Island Rd", 4, 900, 900, 1000, 900) })
end
test("street ends join the street whose edge they touch", function()
    town2()
    local r = Roads.route(100, 10, 300, 10, { objective = "short" })
    near(r.length, 10 + 200 + 10, 0.5) eq(r.roads[2].street.name, "Back St")
end)
test("avoiding a stretch takes the other way round", function()
    town2()
    local avoid = {}
    for _, e in ipairs(Roads.edges) do if e.street.name == "Back St" then avoid[e.id] = true end end
    local r = Roads.route(100, 10, 300, 10, { objective = "short", avoid = avoid })
    near(r.length, 90 + 200 + 90, 0.5) eq(r.roads[2].street.name, "Main St")
end)
test("a chosen road is driven end to end, in the cheaper direction", function()
    town2()
    local main
    for _, e in ipairs(Roads.edges) do if e.street.name == "Main St" and e.a.x >= 99 and e.b.x <= 301 then main = e end end
    local r = Roads.route(100, 10, 300, 10, { objective = "short" }, { main })
    near(r.length, 90 + 200 + 90, 0.5) eq(r.edges[main.id], true)
end)
test("railways are not roads and islands are not shortcuts", function()
    town2()
    for _, s in ipairs(Roads.streets) do assert(s.name ~= "Old Railroad") end
    local r = Roads.route(100, 10, 950, 880, { objective = "short" })
    assert(r, "should still end on the main network") assert(r.endGap > 400)
end)
test("both ends on one stretch of road go straight along it", function()
    town2()
    local r = Roads.route(120, 102, 180, 98, { objective = "short" })
    near(r.length, 60, 0.5) near(r.startGap, 2, 0.1)
end)
test("avoiding highways accepts a detour, but not any detour", function()
    Roads.build({ street("KY-60", 16, 0, 0, 1000, 0), street("Side Rd", 6, 0, 200, 1000, 200), street("W", 6, 0, 8, 0, 197), street("E", 6, 1000, 8, 1000, 197) })
    eq(Roads.route(2, 0, 998, 0, { objective = "short" }).roads[1].street.name, "KY-60")
    local used = {}
    for _, road in ipairs(Roads.route(2, 0, 998, 0, { objective = "short", avoidHighways = true }).roads) do used[road.street.name] = true end
    eq(used["Side Rd"], true)
end)
test("fewest zombies goes round a dangerous street", function()
    town2()
    local r = Roads.route(100, 60, 300, 60, { objective = "quiet", risk = function(x, y) return y > 90 and 1 or 0 end })
    local names = {}
    for _, road in ipairs(r.roads) do names[road.street.name] = true end
    eq(names["Back St"], true) eq(names["Main St"], nil)
end)
test("a place whose danger cannot be read is not preferred as safe", function()
    town2()
    local r = Roads.route(100, 60, 300, 60, { objective = "quiet", risk = function(x, y) if y > 90 then return nil end return 0.1 end })
    local used = {}
    for _, road in ipairs(r.roads) do used[road.street.name] = true end
    eq(used["Main St"], nil) eq(used["Back St"], true)
end)
test("a stretch of road is found again after a restart", function()
    town2()
    for _, e in ipairs(Roads.edges) do
        if e.street.name ~= "Island Rd" then
            local key = Json.decode(Json.encode(Roads.keyOf(e)))
            eq(Roads.fromKey(key), e)
        end
    end
end)
test("the shortest route matches an exhaustive search on random towns", function()
    math.randomseed(7)
    for _ = 1, 25 do
        local raw = {}
        for i = 0, 4 do
            raw[#raw + 1] = street("H" .. i, 6, 0, i * 100 + math.random(0, 30), 400, i * 100 + math.random(0, 30))
            raw[#raw + 1] = street("V" .. i, 6, i * 100 + math.random(0, 30), 0, i * 100 + math.random(0, 30), 430)
        end
        Roads.build(raw)
        -- Floyd-Warshall over junctions as the independent answer.
        local n, d = #Roads.nodes, {}
        for i = 1, n do d[i] = {} for j = 1, n do d[i][j] = i == j and 0 or math.huge end end
        for _, e in ipairs(Roads.edges) do d[e.a.id][e.b.id] = math.min(d[e.a.id][e.b.id], e.length) d[e.b.id][e.a.id] = d[e.a.id][e.b.id] end
        for k = 1, n do for i = 1, n do for j = 1, n do if d[i][k] + d[k][j] < d[i][j] then d[i][j] = d[i][k] + d[k][j] end end end end
        for _ = 1, 6 do
            local a, b = Roads.nodes[math.random(n)], Roads.nodes[math.random(n)]
            if a ~= b and d[a.id][b.id] < math.huge then near(Roads.route(a.x, a.y, b.x, b.y, { objective = "short" }).length, d[a.id][b.id], 0.01) end
        end
    end
end)

-- Guidance ---------------------------------------------------------------------------
local px, py, now, driving = 0, 0, 0, true
Route.env = { position = function() return px, py end, driving = function() return driving end }
Trip.env = { now = function() return now end, arrive = function() return 15 end }
test("turns are named from the driver's point of view", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 40 })
    local turns = Trip.maneuvers(Route.legs[1])
    -- North on A St, then east: a right turn. East then south: another right.
    eq(turns[1].kind, "right") eq(turns[1].street, "Back St") eq(turns[2].kind, "right") eq(turns[2].street, "B St")
    px, py = 300, 10
    Route.goTo({ name = "Goal", x = 100, y = 40 })
    turns = Trip.maneuvers(Route.legs[1])
    eq(turns[1].kind, "left") eq(turns[2].kind, "left")
end)
test("a chosen road counts once: recalculating after driving it goes on, not back", function()
    town2() px, py = 100, 10 now = 0
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    local edge = Roads.at(200, 100, 10) Route.chooseRoad(edge, "use")
    for _, p in ipairs({ { 100, 60 }, { 100, 99 }, { 200, 100 }, { 298, 100 }, { 300, 90 } }) do now = now + 1000 px, py = p[1], p[2] Trip.update(px, py) end
    Route.calculate("test") near(Route.legs[1].length, 80, 1)
    Route.plan.stops[1].done = true Route.start() eq(Route.plan.vias[1].passed, nil, "a new trip uses it again")
end)
test("a chosen road that was skipped is not counted as driven", function()
    town2() px, py = 100, 10 now = 0
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Trip.update(px, py) px, py = 300, 80 now = 1000 Trip.update(px, py)
    eq(Route.plan.vias[1].passed, nil)
end)
test("following a route counts down, arrives and moves to the next stop", function()
    town2() px, py = 100, 60 now = 0
    Route.goTo({ name = "One", x = 300, y = 60 }) Route.addStop({ name = "Two", x = 10, y = 100 }, "last")
    local seen, last = {}, 1e9
    for _, p in ipairs({ { 100, 80 }, { 100, 98 }, { 200, 100 }, { 299, 100 }, { 300, 80 } }) do
        now = now + 1000 px, py = p[1], p[2]
        local v = Trip.update(px, py)
        assert(v.remaining < last, "remaining must fall") last = v.remaining
        eq(v.off, false) seen[#seen + 1] = v.turn and v.turn.street or "-"
    end
    eq(seen[1], "Main St") eq(seen[3], "B St") eq(seen[5], "-")
    local reached
    Trip.onArrive = function(stop, following) reached = stop.name .. ">" .. (following and following.name or "end") end
    px, py = 300, 64 now = now + 1000
    eq(Trip.update(px, py).stop.name, "Two") eq(reached, "One>Two")
    px, py = 12, 100
    eq(Trip.update(px, py), nil) eq(reached, "Two>end") eq(Route.plan.active, false)
end)
test("leaving the road reroutes after a moment, not at once", function()
    town2() px, py = 100, 20 now = 0
    Route.goTo({ name = "Goal", x = 300, y = 60 })
    Trip.update(px, py)
    px, py = 180, 50 now = 100 Trip.update(px, py)
    local version = Route.version
    now = 1500 Trip.update(px, py) eq(Route.version, version, "too soon")
    now = 9000 Trip.update(px, py) eq(Route.version, version + 1, "rerouted")
end)
test("inside the destination building counts as arriving", function()
    town2() px, py = 100, 20
    Route.goTo({ name = "Mall", x = 300, y = 300, box = { 240, 120, 360, 480 } })
    px, py = 250, 130
    eq(Trip.update(px, py), nil)
end)

-- Planning ---------------------------------------------------------------------------
local function names()
    local out = {}
    for _, s in ipairs(Route.plan and Route.plan.stops or {}) do out[#out + 1] = s.name end
    return table.concat(out, ",")
end
test("stops can be added next, last or where they fit", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "C", x = 300, y = 100 }, "last")
    Route.addStop({ name = "B", x = 200, y = 100 }, "best") eq(names(), "A,B,C")
    Route.addStop({ name = "Z", x = 350, y = 100 }, "next") eq(names(), "Z,A,B,C")
end)
test("best order untangles a crossed list and undo restores it", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "D", x = 400, y = 100 })
    for _, s in ipairs({ { "B", 200 }, { "C", 300 }, { "A", 100 } }) do Route.addStop({ name = s[1], x = s[2], y = 100 }, "last") end
    eq(Route.optimise(), true) eq(names(), "A,B,C,D")
    Route.undoLast() eq(names(), "D,B,C,A")
end)
test("reached stops keep their place when the rest is reversed", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last") Route.addStop({ name = "C", x = 300, y = 100 }, "last")
    Route.setDone(Route.plan.stops[1], true) Route.reverse() eq(names(), "A,C,B")
end)
local function stopNamed(name) for _, s in ipairs(Route.plan.stops) do if s.name == name then return s end end end
test("a locked stop keeps its place through best order, reverse and moves", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "D", x = 400, y = 100 })
    for _, s in ipairs({ { "B", 200 }, { "C", 300 }, { "A", 100 } }) do Route.addStop({ name = s[1], x = s[2], y = 100 }, "last") end
    eq(Route.setRule(stopNamed("C"), "locked", true), true)
    -- C stays third; the rest are ordered around it: A, B before it, D after.
    eq(Route.optimise(), true) eq(names(), "A,B,C,D")
    Route.reverse() eq(names(), "D,B,C,A", "reverse turns the others round C")
    local ok, why = Route.moveStop(stopNamed("C"), 1) eq(ok, false) eq(why, "locked")
    ok, why = Route.moveStop(stopNamed("D"), 3) eq(ok, false, "nor can another take its place") eq(why, "locked")
end)
test("a stop that has to come after another is never put before it", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "Far", x = 400, y = 100 }) Route.addStop({ name = "Near", x = 100, y = 100 }, "last")
    Route.addStop({ name = "Mid", x = 200, y = 100 }, "last")
    eq(Route.setRule(stopNamed("Near"), "after", stopNamed("Far").id), true)
    -- Nearest first would be Near, Mid, Far; Near must wait for Far.
    Route.optimise()
    local at = {}
    for i, st in ipairs(Route.plan.stops) do at[st.name] = i end
    eq(at.Near > at.Far, true, "Near comes after Far")
    local ok, why = Route.moveStop(stopNamed("Near"), 1) eq(ok, false) eq(why, "after")
    ok, why = Route.setRule(stopNamed("Far"), "after", stopNamed("Near").id) eq(ok, false, "a rule the order breaks is refused") eq(why, "after")
end)
test("optional stops are skipped together; the way back stays last", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    Route.setRule(stopNamed("B"), "optional", true)
    eq(Route.setReturn(true), true) eq(names(), "A,B,Back")
    Route.addStop({ name = "C", x = 300, y = 100 }, "last") eq(names(), "A,B,C,Back", "a stop added last goes before the way back")
    eq(Route.plan.stops[4].x, 0, "back where the trip was planned from")
    eq(Route.skipOptional(), 1) eq(stopNamed("B").skipped, true) eq(stopNamed("A").done, nil)
    eq(Route.setReturn(false), true) eq(names(), "A,B,C")
end)
test("a vehicle goes to where it is left for a stop; on foot the leg goes to the stop", function()
    town2() px, py = 100, 10
    driving = true
    local stop = Route.goTo({ name = "Goal", x = 300, y = 40 })
    Route.setRule(stop, "approach", { x = 300, y = 10 })
    local leg = Route.legs[1]
    eq(leg.pts[#leg.pts - 1], 300) eq(leg.pts[#leg.pts], 10, "the drive ends at the approach")
    driving = false
    Route.calculate("on foot")
    leg = Route.legs[1]
    eq(leg.pts[#leg.pts], 40, "walking goes to the stop")
    driving = true
end)
test("saved routes keep the stop rules, and refuse ones that make no sense", function()
    local row = { stops = { { id = 2, name = "C", x = 7, y = 8 }, { id = 1, name = "A", x = 1, y = 2, locked = true, optional = true, after = 2, z = 2, approach = { x = 3, y = 4 } }, { id = 3, name = "B", x = 5, y = 6, back = true } } }
    local ok = Places.aRoute(row) eq(ok ~= nil, true) eq(ok.stops[2].approach.x, 3)
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 2, after = 2 }, { id = 2, name = "B", x = 5, y = 6, back = true } } }), nil, "nothing comes after the way back")
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 2, after = 2 }, { id = 2, name = "B", x = 5, y = 6, after = 1 } } }), nil, "no loop of rules")
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 2, locked = "yes" } } }), nil)
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 2, z = 1.5 } } }), nil)
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 2, approach = { x = -1, y = 2 } } } }), nil)
end)
test("a road choice changes the route, belongs to its stop and goes with it", function()
    town2() px, py = 100, 10
    local stop = Route.goTo({ name = "Goal", x = 300, y = 10 })
    local edge = Roads.at(200, 100, 10)
    Route.chooseRoad(edge, "use") eq(Route.roadChoice(edge), "use") eq(Route.legs[1].edges[edge.id], true)
    Route.chooseRoad(edge, "avoid") eq(Route.roadChoice(edge), "avoid") eq(Route.legs[1].edges[edge.id], nil)
    Route.chooseRoad(edge, "use") Route.addStop({ name = "End", x = 10, y = 100 }, "last") Route.removeStop(stop)
    eq(#Route.plan.vias, 0)
end)
test("avoid if possible is a cost, never is a rule, prefer is a pull", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    local back, main = Roads.at(200, 0, 10), Roads.at(200, 100, 10)
    Route.setObjective("short")
    eq(Route.legs[1].edges[back.id], true, "Back St is the short way")
    Route.chooseRoad(back, "soft") eq(Route.roadChoice(back), "soft")
    eq(Route.legs[1].edges[main.id], true, "four times dearer, Back St loses to Main St (380 against 800)")
    Route.chooseRoad(main, "avoid")
    eq(Route.legs[1].edges[back.id], true, "with Main St never driven, Back St is used after all") eq(Route.legs[1].direct, nil)
    Route.clearRoads()
    -- Half price on Main, A and B St: 45 + 100 + 45 = 190 against 220 by Back St.
    for _, at in ipairs({ { 200, 100 }, { 100, 50 }, { 300, 50 } }) do Route.chooseRoad(Roads.at(at[1], at[2], 10), "prefer") end
    eq(Route.roadChoice(main), "prefer") eq(Route.legs[1].edges[main.id], true, "the preferred roads are taken")
    Route.setObjective("fast")
end)
test("a road to be driven one way is entered from the end that way", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.setObjective("short")
    local main = Roads.at(200, 100, 10)
    local h1, h2 = Route.headings(main)
    local east = h1 == "E" and h1 or h2
    eq((h1 == "E" and h2 == "W") or (h1 == "W" and h2 == "E"), true, "Main St runs east and west")
    Route.chooseRoad(main, "use", "E")
    local l = Route.legs[1]
    near(l.length + l.startGap + l.endGap, 380, 1, "east is on the way: down A St, along Main, up B St")
    Route.chooseRoad(main, "use", "W")
    l = Route.legs[1]
    eq(l.edges[main.id], true) eq(l.length > 600, true, "west means going round to enter it from its east end")
    local choice, heading = Route.roadChoice(main) eq(choice, "use") eq(heading, "W")
    Route.setObjective("fast")
end)
test("a chosen road that never-driven roads cut off is shown, and the player chooses what gives way", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    local main = Roads.at(200, 100, 10)
    Route.chooseRoad(main, "use")
    Route.chooseRoad(Roads.at(100, 50, 10), "avoid") Route.chooseRoad(Roads.at(300, 50, 10), "avoid")
    eq(Route.legs[1].direct, true) eq(Route.legs[1].why, "the chosen road cannot be reached", "nothing is dropped to make it work")
    eq(#Route.plan.vias, 1) eq(#Route.plan.avoid, 2)
    eq(Route.softenAvoided(), true)
    eq(Route.legs[1].direct, nil) eq(Route.legs[1].edges[main.id], true, "once the player softens them the chosen road is reached")
    eq(Route.roadChoice(Roads.at(100, 50, 10)), "soft")
end)
test("no-go areas: never entered shuts the roads through them, if possible makes them dearer", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.setObjective("short")
    local back, main = Roads.at(200, 0, 10), Roads.at(200, 100, 10)
    eq(Route.legs[1].edges[back.id], true)
    eq(Route.addArea(200, 0, 20, false), true)
    eq(Route.legs[1].edges[main.id], true, "Back St through an area avoided if possible: 800 against 380")
    Route.undoLast()
    eq(Route.addArea(200, 0, 20, true), true)
    eq(Route.legs[1].edges[main.id], true, "never entered: Main St")
    eq(Route.addArea(200, 100, 20, true), true)
    eq(Route.legs[1].direct, true, "both ways shut: no way by road, and nothing relaxed") eq(Route.legs[1].why, "avoided roads")
    eq(#Route.areasAt(200, 100), 1)
    eq(Route.removeArea(Route.areasAt(200, 100)[1]), true) eq(Route.legs[1].edges[main.id], true)
    Route.addArea(300, 10, 30, true)
    eq(Route.legs[1].why, "inside a no-go area", "a stop inside an area never entered is said to be")
    Route.setObjective("fast")
end)
test("least fuel is the shortest way; balanced weighs time and distance alike", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.setObjective("fuel")
    local back = Roads.at(200, 0, 10)
    eq(Route.legs[1].edges[back.id], true, "the shortest way")
    Route.setObjective("balanced") eq(Route.plan.objective, "balanced") eq(Route.legs[1].direct, nil)
    eq(Places.aRoute({ stops = {}, objective = "fuel" }).objective, "fuel")
    eq(Places.aRoute({ stops = {}, areas = { { x = 1, y = 1, r = -5 } } }), nil, "an area with no size is refused")
    Route.setObjective("fast")
end)
test("a preview works out a change on a copy; applied only if the route has not changed since", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "D", x = 400, y = 100 })
    for _, s in ipairs({ { "B", 200 }, { "C", 300 }, { "A", 100 } }) do Route.addStop({ name = s[1], x = s[2], y = 100 }, "last") end
    local before, undos = names(), #Route.undo
    local got = nil
    eq(Route.preview(Route.optimise, function(p) got = p end), true)
    eq(names(), before, "the route itself is untouched") eq(#Route.undo, undos, "and nothing is remembered for undo")
    local order = {}
    for i, st in ipairs(got.plan.stops) do order[i] = st.name end
    eq(table.concat(order, ","), "A,B,C,D") eq(got.length < got.before, true, "it is shorter")
    eq(Route.apply(got), true) eq(names(), "A,B,C,D") eq(Route.length, got.length)
    Route.undoLast() eq(names(), before, "one undo takes it back")
    Route.redoLast() eq(names(), "A,B,C,D", "and redo puts it back")
    -- A preview made before another change is refused.
    Route.undoLast()
    Route.preview(Route.optimise, function(p) got = p end)
    Route.addStop({ name = "E", x = 50, y = 100 }, "last")
    local ok, why = Route.apply(got) eq(ok, false) eq(why, "gone", "the change dropped the preview")
    eq(#Route.redo, 0, "a new change ends what could be redone")
end)
test("working out one leg again keeps every other leg as it was", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "One", x = 300, y = 10 }) Route.addStop({ name = "Two", x = 300, y = 90 }, "last")
    local first, second = Route.legs[1], Route.legs[2]
    -- The player has moved; a full calculation would redo the first leg.
    px, py = 100, 60
    Route.recalculate(Route.plan.stops[2], false)
    eq(Route.legs[1], first, "the first leg is kept as it was, though the player moved")
    eq(Route.legs[2] ~= second, true, "the second is worked out again")
    Route.calculate("moved")
    eq(Route.legs[1] ~= first, true, "a full calculation does redo it")
end)
test("a saved route is a plan, not a trip: progress is left out and can be taken up again", function()
    files = {} Store.open(1) Places.load()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last") Route.addStop({ name = "C", x = 300, y = 100 }, "last")
    Route.setReturn(true)
    Route.setDone(Route.plan.stops[1], true)
    Places.saveRoute("Loop", Route.export())
    local saved = Places.findRoute("Loop")
    eq(saved.stops[1].done, nil, "what was reached is not part of the plan") eq(saved.active, nil)
    Route.plan.name, Route.plan.from = "Loop", saved.rid -- as the Save route action does
    -- Another route is loaded: the trip on Loop is kept.
    Places.saveRoute("Other", { stops = { { id = 1, name = "Z", x = 5, y = 5 } }, vias = {}, avoid = {} })
    Route.load(Places.findRoute("Other"))
    eq(Places.progress.Loop.done[1], 1, "stop A was reached on the trip left")
    px, py = 50, 100
    Route.load(saved, { resume = Places.progress.Loop })
    eq(names(), "A,B,C,Back") eq(Route.plan.stops[1].done, true, "taken up where it was left") eq(Route.plan.stops[2].done, nil)
    eq(Route.plan.stops[4].x, 50, "the way back comes back to where this trip starts")
    Route.load(saved, { from = 3 })
    eq(Route.plan.stops[1].skipped, true) eq(Route.plan.stops[2].skipped, true) eq(Route.plan.stops[3].done, nil, "starting from C") eq(Route.plan.stops[4].done, nil)
    Route.load(saved)
    eq(Route.plan.stops[1].done, nil, "a new trip starts from nothing")
end)
test("saved routes are renamed without taking a used name, duplicated under a free one, and tagged", function()
    files = {} Store.open(1) Places.load()
    Places.saveRoute("Run", { stops = { { id = 1, name = "Z", x = 5, y = 5 } }, vias = {}, avoid = {} })
    Places.saveRoute("Walk", { stops = { { id = 1, name = "Y", x = 6, y = 6 } }, vias = {}, avoid = {} })
    local ok, why = Places.renameRoute("Run", "Walk") eq(ok, false) eq(why, "taken")
    eq(Places.renameRoute("Run", "Jog"), true) eq(Places.findRoute("Run"), nil) eq(Places.findRoute("Jog").stops[1].name, "Z")
    eq(Places.duplicateRoute("Jog"), "Jog (2)") eq(Places.duplicateRoute("Jog"), "Jog (3)")
    Places.findRoute("Jog (2)").stops[1].name = "changed"
    eq(Places.findRoute("Jog").stops[1].name, "Z", "a duplicate is a copy, not the same route")
    eq(Places.tagRoute("Jog", { "night", "fuel" }), true)
    Places.load()
    eq(Places.findRoute("Jog").tags[2], "fuel", "kept") eq(#Places.routes, 4)
    local rows = Search.run("kind:route tag:night", 0, 0, 10, {}) eq(#rows, 1) eq(rows[1].title, "Jog")
end)
test("review: a chosen road inside an area never entered is a conflict, not a way through", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    local main = Roads.at(200, 100, 10)
    Route.chooseRoad(main, "use", "E")
    Route.addArea(200, 100, 15, true)
    eq(Route.legs[1].direct, true) eq(Route.legs[1].why, "the chosen road cannot be reached")
    eq(Route.softenAvoided(), true, "the way out offered softens the area too") eq(Route.legs[1].edges[main.id], true)
end)
test("review: on foot, a short straight line through an area never entered is not taken", function()
    town2() driving = false px, py = 150, 100
    Route.goTo({ name = "Near", x = 250, y = 100 })
    eq(Route.legs[1].why, "close")
    Route.addArea(200, 100, 10, true)
    eq(Route.legs[1].why ~= "close", true, "not the straight line through it")
    driving = true
end)
test("review: a heading the road no longer runs is lost, not driven any way", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use", "E")
    -- The same street rebuilt running north to south through the same middle.
    Roads.build({ street("Main St", 8, 200, 0, 200, 300), street("A St", 6, 100, 0, 100, 96), street("B St", 6, 300, 0, 300, 96), street("Back St", 6, 97, 0, 303, 0) })
    Route.calculate("map changed")
    eq(#Route.lostRoads(), 1, "kept and shown as lost") eq(Route.legs[1].missing, true) eq(#Route.plan.vias, 1)
end)
test("review: best order never breaks a lock or an order rule; reopening and removing keep the rules", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "P", x = 100, y = 100 }) Route.addStop({ name = "L", x = 101, y = 100 }, "last")
    Route.addStop({ name = "X", x = 0, y = 100 }, "last") Route.addStop({ name = "Y", x = 102, y = 100 }, "last")
    Route.setRule(stopNamed("L"), "locked", true) Route.setRule(stopNamed("L"), "after", stopNamed("P").id)
    Route.optimise()
    eq(Route.orderProblem(Route.plan.stops), nil, "whatever it does, the rules hold") eq(Route.plan.stops[2].name, "L", "L keeps its place")
    -- B after A; A reached; B moved first; reopening A would put B before it.
    town2()
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    Route.setRule(stopNamed("B"), "after", stopNamed("A").id)
    Route.setDone(stopNamed("A"), true) Route.moveStop(stopNamed("B"), 1)
    local ok, why = Route.setDone(stopNamed("A"), false) eq(ok, false) eq(why, "after")
    Route.removeStop(stopNamed("A")) eq(stopNamed("B").after, nil, "a rule about a removed stop ends with it")
    Route.setReturn(true) Route.addMany({ { name = "C", x = 300, y = 100 } })
    eq(names(), "B,C,Back", "stops added together go before the way back")
end)
test("review: applying a preview keeps the trip paused if it was paused meanwhile", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    eq(Route.plan.active, true)
    local got
    Route.preview(Route.reverse, function(p) got = p end)
    Route.pause()
    eq(Route.apply(got), true) eq(Route.plan.active, false, "still paused")
end)
test("review: saved routes with duplicate ids, rules pointing nowhere or an unknown objective are refused", function()
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 1 }, { id = 1, name = "B", x = 2, y = 2 } } }), nil)
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 1, after = 9 } } }), nil)
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 1 } }, vias = { { key = { x = 1, y = 1 }, stop = 7 } } }), nil)
    eq(Places.aRoute({ stops = {}, objective = "scenic" }), nil)
    local r = Places.aRoute({ stops = { { id = 1, name = "Back", x = 1, y = 1, back = true } } })
    eq(r.stops[1].locked, true, "the way back is always kept last")
end)
test("undo brings back the plan, not the trip: a stop reached since stays reached", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "One", x = 100, y = 100 }) Route.addStop({ name = "Two", x = 200, y = 100 }, "last")
    Route.addArea(350, 350, 10, false)
    px, py = 100, 100
    Trip.update(px, py)
    eq(stopNamed("One").done, true, "reached")
    Route.undoLast()
    eq(#(Route.plan.areas or {}), 0, "the area is undone") eq(stopNamed("One").done, true, "the stop stays reached")
end)
test("review: undo after loading another route does not mark that route's stops reached", function()
    files = {} Store.open(1) Places.load()
    town2() px, py = 0, 100
    Route.goTo({ name = "A1", x = 100, y = 100 })
    Places.saveRoute("B", { stops = { { id = 1, name = "B1", x = 300, y = 100 } }, vias = {}, avoid = {} })
    Route.load(Places.findRoute("B"))
    px, py = 300, 100
    Trip.update(px, py) Route.start() Trip.update(px, py)
    eq(Route.plan.stops[1].done, true, "B1 reached")
    Route.undoLast()
    eq(Route.plan.stops[1].name, "A1", "the load undone") eq(Route.plan.stops[1].done, nil, "A1 was never reached")
end)
test("review: a detour where no road was worked out says it is a straight line", function()
    Roads.build({}) px, py = 0, 0
    Route.goTo({ name = "A", x = 500, y = 0 })
    local got
    Route.preview(function() return Route.addStop({ name = "B", x = 250, y = 300 }, "best") end, function(p) got = p end)
    eq(got.straight, true)
end)
test("two time estimates: expected at the learned pace with turns, and at a steady speed only", function()
    driving = true
    local expected, steady = Route.estimates(1100, 2, nil)
    near(expected, 1100 / Route.pace.drive + 2 * Route.TURN_SECONDS, 0.01) eq(steady, nil, "no steady speed, no second estimate")
    expected, steady = Route.estimates(1100, 2, 10) near(steady, 110, 0.01)
    expected, steady = Route.estimates(1100, 2, 1) eq(steady, nil, "barely moving is not a speed to promise")
end)
test("along: how far a place is from the route still to go, and nothing when there is no route", function()
    town2() px, py = 100, 10
    Route.clear()
    eq(Route.along(200, 50), nil)
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    near(Route.along(200, 50), 50, Route.ALONG_TOLERANCE, "Back St runs along y = 0; the line is kept to within 10 tiles")
    files = {} Store.open(1) Places.load()
    Places.add("Near", 200, 20, 0, "map_star") Places.add("Far", 200, 300, 0, "map_star")
    local rows = Search.run("kind:saved along<100", 0, 0, 10, { along = Route.along })
    eq(#rows, 1) eq(rows[1].title, "Near")
    Route.clear()
    local job = Search.job("kind:saved along<100", 0, 0, 10, { along = Route.along })
    while not job.step() do end
    eq(#job.results, 0) eq(job.unknown, 0, "without a route the distance does not apply; it is not unknown")
end)
test("a preview made while legs are still worked out says it is rough", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 300, y = 100 }, "last") Route.addStop({ name = "C", x = 200, y = 100 }, "last")
    local got
    Route.busy = true
    Route.preview(Route.optimise, function(p) got = p end)
    eq(got.unsure, true)
    Route.busy = false
    Route.preview(Route.optimise, function(p) got = p end)
    eq(got.unsure, false)
end)
test("saved routes keep road choices and refuse ones that make no sense", function()
    local ok = Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 2 } }, vias = { { key = { x = 1, y = 1 }, heading = "NE", stop = 1 } }, avoid = { { x = 2, y = 2, soft = true } }, prefer = { { x = 3, y = 3 } } })
    eq(ok ~= nil, true) eq(#ok.prefer, 1)
    eq(Places.aRoute({ stops = {}, vias = { { key = { x = 1, y = 1 }, heading = "up" } } }), nil)
    eq(Places.aRoute({ stops = {}, avoid = { { x = 1, y = 1, soft = "yes" } } }), nil)
end)
test("a destination straight across from the car has no road to follow", function()
    town2() driving = true px, py = 200, 100
    Route.goTo({ name = "Field", x = 200, y = 160 }) eq(Route.legs[1].direct, true)
    local v = Trip.update(px, py) near(v.remaining, 60, 0.1)
end)
test("a road choice that no longer matches is kept and reported, not dropped", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use") Route.chooseRoad(Roads.at(950, 900, 10), "avoid")
    eq(#Route.lostRoads(), 0)
    Roads.build({ street("Main St", 8, 0, 400, 400, 400), street("A St", 6, 100, 0, 100, 396), street("B St", 6, 300, 0, 300, 396), street("Back St", 6, 97, 0, 303, 0) })
    Route.calculate("map changed")
    eq(Route.legs[1].missing, true, "the leg says it goes without it")
    eq(#Route.lostRoads(), 2) eq(#Route.plan.vias, 1) eq(#Route.plan.avoid, 1)
    Route.dropRoad(Route.lostRoads()[1]) eq(#Route.lostRoads(), 1)
    town2() Route.calculate("map back") eq(#Route.lostRoads(), 0)
end)
test("a stop no road may reach says why", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    for _, e in ipairs(Roads.edges) do if e.street.name ~= "Island Rd" then Route.plan.avoid[#Route.plan.avoid + 1] = Roads.keyOf(e) end end
    Route.calculate("test") eq(Route.legs[1].direct, true) eq(Route.legs[1].why, "avoided roads")
end)
test("only what changed is worked out again, and the result is the same", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 10 }) Route.addStop({ name = "B", x = 300, y = 10 }, "last") Route.addStop({ name = "C", x = 390, y = 100 }, "last")
    local kept, b, c = {}, Route.legs[2], Route.legs[3]
    px, py = 20, 100 Route.calculate("moved") eq(Route.legs[2], b) eq(Route.legs[3], c)
    local length = Route.length
    Route.legs = {} Route.calculate("from nothing") near(Route.length, length)
    Route.setObjective("short") assert(Route.legs[2] ~= b, "another preference is another route")
end)
test("worked out over frames: the old way shows until the new one is ready, a newer change wins", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    local first, jobs = Route.legs[1], {}
    Route.env.later = function(step, done) jobs[#jobs + 1] = { step = step, done = done } end
    local function finish(j) while not j.step() do end j.done() end
    px, py = 100, 60 Route.calculate("moved") eq(Route.legs[1], first) eq(Route.busy, true)
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    finish(jobs[1]) eq(Route.busy, true, "the first answer is out of date") eq(Route.legs[1], first)
    finish(jobs[2]) eq(Route.busy, false) eq(Route.legs[1].roads[2].street.name, "Main St")
    Route.goTo({ name = "Elsewhere", x = 10, y = 100 }) eq(Route.legs[1].pending, true, "never another destination's way")
    eq(Trip.update(px, py).off, false)
    finish(jobs[3]) eq(Route.legs[1].pending, nil) eq(Route.legs[1].stop.name, "Elsewhere")
    Route.env.later = nil
end)
test("a stop passed over is not a stop reached", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 300, y = 100 }, "last")
    Route.setDone(Route.nextStop(), true, true) eq(Route.plan.stops[1].skipped, true)
    Route.setDone(Route.plan.stops[1], false) eq(Route.plan.stops[1].skipped, nil)
    Route.setDone(Route.plan.stops[1], true) eq(Route.plan.stops[1].skipped, nil)
end)
test("on foot, choosing a road beats the straight line", function()
    town2() driving = false px, py = 150, 60
    Route.goTo({ name = "Near", x = 250, y = 60 }) eq(Route.legs[1].direct, true)
    local edge = Roads.at(200, 100, 10) Route.chooseRoad(edge, "use")
    eq(Route.legs[1].direct, nil) eq(Route.legs[1].edges[edge.id], true)
    driving = true
end)
test("on foot a close stop is a straight line", function()
    town2() driving = false px, py = 150, 50
    Route.goTo({ name = "Near", x = 200, y = 60 }) eq(Route.legs[1].direct, true)
    driving = true
end)
test("a saved route is a copy and reloads unstarted", function()
    town2() px, py = 0, 100 files = {} Store.open(1) Places.load()
    Route.goTo({ name = "A", x = 100, y = 100 }) Places.saveRoute("Run", Route.export())
    Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    Places.load() Route.load(Places.routes[1]) eq(names(), "A") eq(Route.plan.active, false)
end)

-- Memory -----------------------------------------------------------------------------
local function seen(items, at, extra)
    local n = 0
    for _, v in pairs(items) do n = n + v end
    local r = { key = "10,10,0:crate:0", x = 10, y = 10, z = 0, type = "crate", building = "b1", items = items, count = n, at = at }
    for k, v in pairs(extra or {}) do r[k] = v end
    return r
end
test("a difference on a new visit is a change; during a visit it is the player", function()
    Memory.reset() Memory.observe(seen({ Axe = 1 }, 1), true)
    local r, change = Memory.observe(seen({ Axe = 2 }, 2), false) eq(change, nil)
    r, change = Memory.observe(seen({ Axe = 1, Nail = 5 }, 30), true)
    eq(change.added.Nail, 5) eq(change.removed.Axe, 1) eq(change.since, 2)
end)
test("remembered items are found, nearest first, and ignored ones are not", function()
    Memory.reset() Memory.observe(seen({ Axe = 1 }, 1), true) Memory.observe(seen({ Axe = 3 }, 1, { key = "k2", x = 900, y = 10 }), true)
    local rows = Memory.holding({ "Axe" }, 800, 10) eq(rows[1].count, 3) eq(#rows, 2)
    Memory.setFlag(rows[1].record, "ignored", true) eq(#Memory.holding({ "Axe" }, 800, 10), 1)
    Memory.observe(seen({ Axe = 3 }, 5, { key = "k2", x = 900, y = 10 }), true) eq(#Memory.holding({ "Axe" }, 800, 10), 1, "still ignored after another look")
end)
test("a building is done when every counted container was seen", function()
    Memory.reset() local b = { id = "b1", x = 0, y = 0, x2 = 20, y2 = 20 }
    eq(Memory.progress(b), nil) Memory.markBuilding("b1", "entered", 1) eq(Memory.progress(b), "entered")
    Memory.markBuilding("b1", "known", 2) Memory.observe(seen({}, 1), true) eq(Memory.progress(b), "partial")
    Memory.observe(seen({}, 1, { key = "k2" }), true) eq(Memory.progress(b), "partial", "counted with part of it not loaded")
    Memory.markBuilding("b1", "whole", true) eq(Memory.progress(b), "done")
    Memory.forget(Memory.find("k2", 10, 10)) eq(Memory.progress(b), "partial")
    eq(#Memory.inBuilding(b), 1)
    Memory.markBuilding("b1", "done", true) eq(Memory.progress(b), "marked", "the player's word is told apart")
end)
test("a container that is gone stops counting and being offered, until it is seen again", function()
    Memory.reset() local b = { id = "b1", x = 0, y = 0, x2 = 20, y2 = 20 }
    Memory.markBuilding("b1", "known", 1) Memory.markBuilding("b1", "whole", true)
    local record = Memory.observe(seen({ Axe = 1 }, 1), true) eq(Memory.progress(b), "done")
    Memory.setGone(record) Memory.setGone(record)
    eq(Memory.buildings.b1.seen, 0) eq(#Memory.holding({ "Axe" }, 0, 0), 0) eq(Memory.progress(b), nil)
    files = {} Store.open(1) Memory.save() Memory.load()
    eq(Memory.buildings.b1.seen, 0, "still gone after a restart") eq(#Memory.holding({ "Axe" }, 0, 0), 0)
    Memory.observe(seen({ Axe = 2 }, 5), true) eq(Memory.buildings.b1.seen, 1) eq(Memory.holding({ "Axe" }, 0, 0)[1].count, 2)
end)
test("making room does not undo a searched building, nor finish one early", function()
    Memory.reset() local limit, b = Memory.LIMIT, { id = "b1", x = 0, y = 0, x2 = 20, y2 = 20 }
    Memory.markBuilding("b1", "known", 4) Memory.markBuilding("b1", "whole", true)
    for i = 1, 3 do Memory.observe(seen({ Axe = i }, i * 24, { key = "k" .. i }), true) end
    Memory.LIMIT = 1
    local step = Memory.tidyJob() while not step() do end
    Memory.LIMIT = limit
    eq(Memory.total, 1) eq(Memory.looked(Memory.buildings.b1), 3) eq(Memory.progress(b), "partial")
    Memory.observe(seen({ Axe = 1 }, 99, { key = "k1" }), true) eq(Memory.progress(b), "partial", "the same one again")
    Memory.observe(seen({ Axe = 1 }, 99, { key = "k2" }), true) Memory.observe(seen({ Axe = 1 }, 99, { key = "k4" }), true) eq(Memory.progress(b), "done")
end)
test("vehicles that are not the player's are let go of, oldest first", function()
    Memory.reset() local others = Memory.OTHERS
    Memory.OTHERS = 2
    for i = 1, 5 do Memory.rememberVehicle({ key = tostring(i), script = "Van", x = i, y = i, at = i, own = i == 1 or nil }) end
    local step = Memory.tidyJob() while not step() do end
    Memory.OTHERS = others
    eq(Memory.vehicles["1"].own, true) eq(Memory.vehicles["2"], nil) eq(Memory.vehicles["3"], nil) assert(Memory.vehicles["5"])
end)
test("rows that make no sense are kept aside and do not stop the rest", function()
    local realPrint = print print = function() end
    files = {} Store.open(1) local dir = "KnoxAtlas/" .. Store.world .. "/"
    files[dir .. "buildings.txt"] = '5\n{"id":"b1","entered":1}\n#end'
    files[dir .. "cells.txt"] = 'true\n{"cell":"0_0"}\n#end'
    files[dir .. "vehicles.txt"] = '{"key":"k","cargo":7}\n{"key":"8","x":1,"y":1}\n#end'
    files[dir .. "seen-0_0.txt"] = '{"key":"a","items":{"Axe":1}}\n{"at":1,"key":"k","x":1,"y":1,"z":0,"type":"crate","items":{"Axe":1},"count":1}\n#end'
    files[dir .. "places.txt"] = '7\n{"name":"one","x":1,"y":1}\n{"name":"no x"}\n#end'
    files[dir .. "routes.txt"] = '{"name":"bad","stops":[{"name":"s"}]}\n{"name":"good","stops":[{"id":1,"name":"s","x":1,"y":1}]}\n#end'
    for _ = 1, 3 do Memory.load() Places.load() end
    print = realPrint
    eq(Memory.total, 1) assert(Memory.buildings.b1 and Memory.vehicles["8"]) eq(#Places.list, 1) eq(#Places.routes, 1)
    assert(files[dir .. "seen-0_0.damaged.txt"]:find('"a"', 1, true) and files[dir .. "places.damaged.txt"]:find("no x", 1, true))
    eq(files[dir .. "places.damaged2.txt"], nil, "kept once, not once a session")
end)
test("past the limit the containers looked into longest ago go, never the player's own", function()
    Memory.reset() local limit = Memory.LIMIT
    Memory.LIMIT = 3
    for i = 1, 6 do Memory.observe(seen({ Axe = i }, i * 24, { key = "k" .. i, x = i * 400 }), true) end
    Memory.setFlag(Memory.find("k1", 400, 10), "mine", true)
    local step = Memory.tidyJob() while not step() do end
    Memory.LIMIT = limit
    eq(Memory.total, 3) assert(Memory.find("k1", 400, 10), "the player's own stays")
    eq(Memory.find("k2", 800, 10), nil) eq(Memory.find("k4", 1600, 10), nil) assert(Memory.find("k6", 2400, 10)) assert(Memory.find("k5", 2000, 10))
    -- Within one day any may go, but never one from a later day.
    Memory.reset() Memory.LIMIT = 2
    for i, at in ipairs({ 100, 101, 10, 11 }) do Memory.observe(seen({ Axe = i }, at, { key = "d" .. i, x = i * 400 }), true) end
    step = Memory.tidyJob() while not step() do end
    Memory.LIMIT = limit
    eq(Memory.total, 2) assert(Memory.find("d1", 400, 10)) assert(Memory.find("d2", 800, 10))
end)
test("a save spread over frames that is stopped halfway loses nothing", function()
    files = {} Store.open(1) Memory.reset()
    for i = 1, 4 do Memory.observe(seen({ Axe = i }, 1, { key = "k" .. i, x = i * 400 }), true) end
    for stop = 1, 40 do
        files = {} Store.open(1)
        for i = 1, 4 do Memory.setFlag(Memory.find("k" .. i, i * 400, 10), "note", "n" .. stop) end
        Memory.dirty = true
        local step, result = Memory.saveJob()
        local finished = false
        for _ = 1, stop do if step() then finished = true break end end
        if not finished then result.abandon() end
        Memory.save()
        local total = 0
        for i = 1, 4 do for _, row in ipairs(Store.load("seen-" .. math.floor(i * 400 / 300) .. "_0") or {}) do if row.note == "n" .. stop then total = total + 1 end end end
        eq(total, 4, "stopped after " .. stop) eq(#Store.load("cells"), 4)
        for i = 1, 4 do Memory.find("k" .. i, i * 400, 10).note = nil end
    end
end)
test("what 2.0 saved is still read", function()
    files = {} Store.open(1) local dir = "KnoxAtlas/" .. Store.world .. "/"
    files[dir .. "cells.txt"] = '{"cell":"0_0"}\n#end'
    files[dir .. "seen-0_0.txt"] = '{"at":12,"building":"b1","count":3,"key":"10,10,0:crate:0","items":{"Base.Axe":1,"Base.Nails":2},"type":"crate","x":10,"y":10,"z":0}\n#end'
    Memory.load() eq(Memory.total, 1) eq(Memory.holding({ "Base.Nails" }, 0, 0)[1].count, 2)
    Memory.setFlag(Memory.find("10,10,0:crate:0", 10, 10), "mine", true) Memory.save() Memory.load()
    local r = Memory.find("10,10,0:crate:0", 10, 10) eq(r.items["Base.Axe"], 1) eq(r.mine, true) eq(r.count, 3)
end)
test("unreadable files are kept aside and what can be read is used", function()
    files = {} Store.open(1) local dir = "KnoxAtlas/" .. Store.world .. "/"
    files[dir .. "places.txt"] = '{"id":1,"name":"one","x":1,"y":1}\n{"id":2,"name":"two","x":2,"y":2}\n{"id":3,"na'
    local realPrint = print print = function() end
    Places.load() eq(#Places.list, 2) eq(Places.list[2].name, "two")
    Places.add("three", 5, 5) Places.load() eq(#Places.list, 3)
    assert(files[dir .. "places.damaged.txt"]:find('"na', 1, true), "the cut line is still there")
    -- The list of cells lost altogether: the cells are found again.
    Memory.reset() Memory.observe(seen({ Axe = 1 }, 1, { x = 650, y = 1300 }), true) Memory.save()
    files[dir .. "cells.txt"], files[dir .. "cells.new.txt"] = "{bro", "{bro"
    Memory.load() print = realPrint eq(Memory.total, 1) eq(#Memory.holding({ "Axe" }, 0, 0), 1)
end)
test("files from a newer version are read and left alone", function()
    files = {} Store.open(1) Store.save("places", { { name = "kept", x = 1, y = 1 } })
    local base = "KnoxAtlas/" .. Store.world .. "/"
    files[base .. "world.txt"] = files[base .. "world.txt"]:gsub('"format":%d+', '"format":99')
    local realPrint = print print = function() end
    Store.open(2) print = realPrint
    local before = files[base .. "places.txt"]
    eq(Store.save("places", {}), false) eq(files[base .. "places.txt"], before) eq(Store.load("places")[1].name, "kept")
    Store.readOnly = false
end)
test("memory is the same after saving and loading", function()
    files = {} Store.open(1) Memory.reset()
    Memory.observe(seen({ Axe = 2 }, 1), true) Memory.observe(seen({ Saw = 1 }, 2, { key = "far", x = 5000, y = 10 }), true)
    Memory.markBuilding("b1", "known", 1)
    local v = Memory.rememberVehicle({ key = "77", script = "Van", x = 5, y = 5, own = true })
    Memory.observeCargo(v, "TruckBed", { key = "v77:TruckBed", type = "TruckBed", x = 5, y = 5, vehicle = "77", items = { Axe = 4 }, count = 4, at = 3 })
    Memory.save() Memory.load()
    eq(Memory.total, 2) eq(#Memory.holding({ "Saw" }, 0, 0), 1) eq(Memory.buildings.b1.seen, 2, "recounted")
    eq(Memory.holding({ "Axe" }, 0, 0)[1].count, 4, "trunk") 
    Memory.rememberVehicle({ key = "77", script = "Van", x = 800, y = 800 })
    eq(Memory.vehicles["77"].own, true) eq(Memory.holding({ "Axe" }, 800, 800)[1].record.x, 800, "cargo moved with the van")
    Memory.forgetVehicle("77") eq(#Memory.holding({ "Axe" }, 0, 0), 1)
end)

test("a save job that fails leaves what it had taken on still to be saved", function()
    files = {} Store.open(1) Memory.reset()
    Memory.observe(seen({ Axe = 1 }, 1), true)
    local real = getFileReader
    local step, result = Memory.saveJob()
    getFileReader = function() error("disk gone") end
    eq(pcall(function() while not step() do end end), false)
    getFileReader = real
    result.abandon() Memory.save() Memory.load() eq(Memory.total, 1)
end)
test("a catalogue with a bad row, or an empty one, does not hide what it listed", function()
    local realPrint = print print = function() end
    for _, text in ipairs({ "", '{"cell":5x}\n#end' }) do
        files = {} Store.open(1) Memory.reset()
        Memory.observe(seen({ Axe = 1 }, 1, { x = 650, y = 1300 }), true) Memory.save()
        local dir = "KnoxAtlas/" .. Store.world .. "/"
        files[dir .. "cells.txt"], files[dir .. "cells.new.txt"] = text, nil
        Memory.load() eq(Memory.total, 1, text)
    end
    print = realPrint
end)
test("a new history that cannot be recorded is not begun", function()
    isClient = function() return true end
    local realPrint, realWriter = print, getFileWriter print = function() end
    files = {} Store.open(500) Store.save("places", { { name = "old" } })
    getFileWriter = function() return nil end
    eq(Store.startOver(501), false) eq(Store.load("places")[1].name, "old")
    Store.open(10) eq(Store.readOnly, true, "wiped, but it cannot be told next time")
    getFileWriter, print = realWriter, realPrint
    isClient = function() return false end Store.readOnly = false
end)

-- Basements: BuildingDef.isBasement() is "the first room is below ground" and a basement is a building of its
-- own placed under another (javap -c zombie.basements.Basements.createBasementBuildingDefs) ----------------------
local function list(rows) return { size = function() return #rows end, get = function(_, i) return rows[i + 1] end } end
local function defAt(x, y, z, ...)
    local rooms = {}
    for _, n in ipairs({ ... }) do rooms[#rooms + 1] = { getName = function() return n end, getZ = function() return z end } end
    return { getRooms = function() return list(rooms) end, getX = function() return x end, getY = function() return y end, getX2 = function() return x + 10 end, getY2 = function() return y + 10 end }
end
test("a building's totals stay 'at least' until the basement under it was counted too", function()
    Memory.reset()
    Memory.under = { b1 = { "b1x" } }
    Memory.markBuilding("b1", "known", 3) Memory.markBuilding("b1", "whole", true)
    for i = 1, 3 do Memory.observe(seen({ Axe = i }, 1, { key = "k" .. i }), true) end
    local b = { id = "b1" }
    local total = Memory.totals("b1")
    eq(total.complete, false, "the whole building was counted, its basement never")
    eq(total.missing, 1) eq(total.known, 3) eq(total.looked, 3)
    eq(Memory.progress(b), "partial", "all three looked into is not done while a basement is unknown")
    eq(Memory.isSearched("b1"), false)
    -- The basement is entered and counted with part of it not loaded: still not whole.
    Memory.markBuilding("b1x", "entered", 2) Memory.markBuilding("b1x", "known", 2)
    eq(Memory.totals("b1").missing, 1, "a basement counted part-loaded is still not counted") eq(Memory.totals("b1").known, 5, "but what was counted adds up, as at least")
    Memory.markBuilding("b1x", "whole", true)
    total = Memory.totals("b1")
    eq(total.complete, true) eq(total.known, 5) eq(total.looked, 3, "none of the two in the basement looked into")
    eq(Memory.progress(b), "partial")
    Memory.observe(seen({ Axe = 1 }, 1, { key = "u1", building = "b1x" }), true) Memory.observe(seen({ Axe = 1 }, 1, { key = "u2", building = "b1x" }), true)
    eq(Memory.progress(b), "done") eq(Memory.isSearched("b1"), true) eq(Memory.totals("b1").looked, 5)
    Memory.markBuilding("b1", "below", 1)
    eq(Memory.totals("b1").complete, false, "rooms below ground in its own definition that were not loaded") eq(Memory.progress(b), "partial")
    Memory.markBuilding("b1", "below", nil)
    eq(Memory.progress(b), "done")
    Memory.markBuilding("b1", "done", true) eq(Memory.progress(b), "marked", "the player's word needs no count")
    Memory.under = {}
    Memory.reset()
end)
test("basements are found as buildings with their first room below ground and linked to the building above them", function()
    -- Listed as the game lists them: a basement may come before the house it is under, and a neighbour's box
    -- may hold one of its corners. The house is at 0 to 10, its basement at 2 to 12, the neighbour at 11 to 21.
    local defs = { defAt(2, 2, -1, "basement"), defAt(0, 0, 0, "bedroom", "kitchen"), defAt(11, 0, 0, "grocery"), defAt(500, 500, -1, "basement"), defAt(100, 0, 0, "bedroom") }
    local step = World.builder(list(defs))
    while not step() do end
    eq(World.basements, 2)
    local house = World.fromDef(defs[2])
    -- IsoMetaGrid.getBuildingAt(x, y, 0) in 42.22.2: the building with a room on that level at the tile; rooms are
    -- the whole box here (all rooms of a def are on one level in this fixture).
    local asked = 0
    local function at(x, y)
        asked = asked + 1
        for _, d in ipairs(defs) do
            if d:getRooms():get(0):getZ() == 0 and x >= d:getX() and x < d:getX2() and y >= d:getY() and y < d:getY2() then return d end
        end
        return nil
    end
    local link = World.linker(at)
    while not link() do end
    eq(#World.under[house.id], 1) eq(World.under[house.id][1], World.fromDef(defs[1]).id) eq(World.fromDef(defs[1]).over, house.id)
    eq(World.fromDef(defs[4]).over, nil, "a basement with nothing above any of its points stays unlinked: no building is qualified by it")
    eq(World.under[World.fromDef(defs[3]).id], nil, "the neighbour holding one corner is not given it: the middle and two corners are the house's")
    eq(World.under[World.fromDef(defs[5]).id], nil, "a building with no basement has none listed")
    eq(asked, 10, "five points for each of the two basements, and nothing is asked about a building above ground")
end)
test("a basement counted whole with nothing in it is counted; one part's extra looks do not stand in for another's", function()
    Memory.reset()
    Memory.under = { b1 = { "b1x" } }
    Memory.markBuilding("b1", "known", 2) Memory.markBuilding("b1", "whole", true)
    Memory.markBuilding("b1x", "known", 0) Memory.markBuilding("b1x", "whole", true)
    local b = { id = "b1" }
    -- Two containers above and an empty basement: when both are looked into, that is everything there is.
    for i = 1, 2 do Memory.observe(seen({ Axe = i }, 1, { key = "k" .. i }), true) end
    eq(Memory.totals("b1").missing, 0) eq(Memory.progress(b), "done")
    -- The main floor was counted at 2 and has 3 looks (a container was added meanwhile); its basement has 2 containers, one looked into:
    -- 4 of 4 added up is not "done".
    Memory.reset() Memory.under = { b1 = { "b1x" } }
    Memory.markBuilding("b1", "known", 2) Memory.markBuilding("b1", "whole", true)
    Memory.markBuilding("b1x", "known", 2) Memory.markBuilding("b1x", "whole", true)
    for i = 1, 3 do Memory.observe(seen({ Axe = i }, 1, { key = "k" .. i }), true) end
    Memory.observe(seen({ Axe = 1 }, 1, { key = "u1", building = "b1x" }), true)
    eq(Memory.totals("b1").known, 4) eq(Memory.totals("b1").looked, 4)
    eq(Memory.progress(b), "partial", "4 looks of 4 counted, but the basement's own are 1 of 2")
    eq(Memory.isSearched("b1"), false)
    -- Until the basements have been linked to their buildings nothing is complete, and it says 'at least'.
    Memory.observe(seen({ Axe = 1 }, 1, { key = "u2", building = "b1x" }), true)
    eq(Memory.progress(b), "done", "with the basement counted and looked into, 5 of 5")
    Memory.under, Memory.underKnown = {}, false
    eq(Memory.totals("b1").complete, false) eq(Memory.progress(b), "partial")
    Memory.underKnown = true
    Memory.under = {}
    Memory.reset()
end)

-- Work -------------------------------------------------------------------------------
local Work = require "KnoxAtlas/Work"
test("a job that replaces or cancels itself is neither finished nor run on", function()
    local log, clock2 = {}, 0
    getTimestampMs = function() clock2 = clock2 + 0.25 return clock2 end
    local ran = 0
    Work.now("a", function()
        ran = ran + 1
        if ran == 1 then Work.now("a", function() return true end, function() log[#log + 1] = "new" end) end
        return false
    end, function() log[#log + 1] = "old" end)
    for _ = 1, 5 do Work.tick(3, 3) end
    eq(ran, 1) eq(table.concat(log, ","), "new") eq(Work.busy(), false)
end)
test("a job that throws tells its owner and does not block the next", function()
    local realPrint = print print = function() end
    local told, after = false, false
    Work.add("bad", function() error("boom") end, function() told = "done" end, function() told = "failed" end)
    Work.add("good", function() return true end, function() after = true end)
    for _ = 1, 5 do Work.tick(3, 3) end
    print = realPrint getTimestampMs = nil
    eq(told, "failed") eq(after, true)
end)

-- Search -----------------------------------------------------------------------------
local function list(rows) return { size = function() return #rows end, get = function(_, i) return rows[i + 1] end } end
local function item(name, full, category, obsolete)
    return { getDisplayName = function() return name end, getFullName = function() return full end, getDisplayCategory = function() return category end,
        getObsolete = function() return obsolete or false end, isHidden = function() return false end }
end
local function room(name) return { getName = function() return name end, getZ = function() return 0 end } end
local function building(x, y, ...)
    local rooms = {}
    for _, n in ipairs({ ... }) do rooms[#rooms + 1] = room(n) end
    return { getRooms = function() return list(rooms) end, getX = function() return x end, getY = function() return y end, getX2 = function() return x + 10 end, getY2 = function() return y + 10 end }
end
local function index()
    local step = Items.builder(list({ item("Claw Hammer", "Base.Hammer", "Tool"), item("Hammer", "Base.HammerX", "Tool"), item("Sledgehammer", "Base.Sledge", "Tool"), item("Nails", "Base.Nails", "Material"),
        item("Nails", "Base.NailsBox", "Material"), item("Old", "Base.Old", "Tool", true) }))
    while not step() do end
    step = World.builder(list({ building(0, 0, "bedroom", "kitchen"), building(1000, 0, "toolstore", "storage", "office"), building(100, 0, "grocerystorage", "grocery", "bathroom"), building(50, 0, "toolstore") }))
    while not step() do end
    build({ suburbs = { toolstore = { shelves = { rolls = 1, items = { "Nails", 40, "HammerX", 20 } } }, kitchen = { counter = { rolls = 1, items = { "Nails", 1 } } } } })
    town2() Memory.reset() Places.list, Places.routes = {}, {}
end
local function titles(text)
    local out = {}
    for _, r in ipairs((Search.run(text, 0, 0, 20))) do out[#out + 1] = r.title end
    return out
end
test("exact beats prefix beats inside a word", function()
    index()
    local r = titles("hammer")
    eq(r[1], "Hammer") eq(r[2], "Claw Hammer") eq(r[3], "Sledgehammer")
end)
test("words, exclusions, alternatives, categories and rooms narrow it down", function()
    index()
    eq(#titles("claw hammer"), 1) eq(titles("hammer -claw")[2], "Sledgehammer") eq(#titles("nails | sledge"), 2)
    eq(titles("cat:material")[1], "Nails") eq(#titles("cat:material"), 1)
    local r = titles("in:toolstore") eq(#r, 2)
    eq(#titles("hammer is:seen"), 0)
end)
test("a typo still finds it, but only when nothing else does", function()
    index()
    eq(titles("sledgehamer")[1], "Sledgehammer") eq(titles("nials")[1], "Nails")
    eq(#titles("qwertyuiop"), 0)
end)
test("places, streets and saved places are found too", function()
    index() Places.list = { { name = "Hammer stash", x = 5, y = 5 } }
    eq(titles("hammer st")[1], "Hammer stash") eq(titles("hammer")[1], "Hammer", "exact name first") eq(titles("hardware")[1], "Hardware store") eq(titles("main st")[1], "Main St")
end)
test("a broken pattern or filter is reported, not run", function()
    index()
    for _, bad in ipairs({ "/[/", "/a(/", "/*a/", "/a{99}/", "/(?=a)/", "/\\1/", "hammer /a[/" }) do
        local rows, problem = Search.run(bad, 0, 0, 5)
        eq(#rows, 0, bad) eq(problem, "pattern", bad)
    end
    local rows, problem = Search.run("is:bogus", 0, 0, 5) eq(#rows, 0) eq(problem, "value")
    eq(select(2, Search.run("hammer is:se", 0, 0, 5)), "unfinished")
    eq(titles("/^nail/")[1], "Nails")
end)
test("patterns are regular expressions, case ignored, classes kept apart", function()
    index()
    eq(titles("/CLAW\\shammer/")[1], "Claw Hammer") eq(#titles("/claw\\Shammer/"), 0)
    eq(#titles("/^(nails|hammer)$/"), 2) eq(titles("/sl.dge|xyz/")[1], "Sledgehammer") eq(#titles("/a{3}/"), 0) eq(#titles("/a$^/"), 0)
end)
test("a pattern too slow for some names gives no answer rather than half of one", function()
    local Regex = require "KnoxAtlas/Regex"
    eq(Regex.compile("\\b(\\w*\\w*){10}!"):matches(string.rep("abc def ", 8)), nil)
    index()
    local step = Items.builder(list({ item(string.rep("abc def ", 8), "Base.Long", "Tool"), item("Hammer", "Base.HammerX", "Tool") }))
    while not step() do end
    local rows, problem = Search.run("/\\b(\\w*\\w*){10}!/", 0, 0, 5)
    eq(problem, "slow") eq(#rows, 0)
end)
test("a pattern built to explode is still quick", function()
    local Regex = require "KnoxAtlas/Regex"
    local began = os.clock()
    for _, p in ipairs({ "(a*)*b", "(a|aa)+$b", ".*.*.*.*.*z", "(a?){30}a{30}", "(((((){50}){50}){50}){50})", "[aeiou][a-z ]{24}q", "(.*)(.*)(.*)(.*)[^ab]c", "\\b(a*)*\\bz" }) do
        local r = Regex.compile(p) -- too complex is an answer too
        if r then r:matches(string.rep("a", 60)) end
    end
    assert(os.clock() - began < 2, "took " .. (os.clock() - began))
end)
test("streets and counts follow what has been discovered", function()
    index()
    local function run(text, known) return (Search.run(text, 0, 0, 20, { known = function(x) return known and x < 150 end, knownBuilding = function(b) return known and b.x < 100 end })) end
    eq((Search.run("main st", 0, 0, 20, { known = function(x) return x > 60 and x < 110 end })[1] or {}).title, "Main St", "only a stretch between its ends discovered")
    eq(#run("island", true), 0) eq(run("main st", true)[1].title, "Main St") eq(#run("main st", false), 0)
    eq(run("hardware", true)[1].count, 1, "one of two discovered") eq(run("hardware", false)[1].count, 0)
end)
test("where: likely buildings by chance and distance, seen ones first", function()
    index()
    Memory.observe({ key = "k", x = 3, y = 3, z = 0, type = "crate", items = { ["Base.NailsBox"] = 2 }, count = 2, at = 1 }, true)
    local w = Search.where(Items.byName["Nails"], 0, 0, nil, 10)
    eq(w.seen[1].count, 2) eq(w.total, 3)
    eq(w.likely[1].building.x, 50, "near shop") eq(w.likely[2].building.x, 1000, "far shop at 40% beats a near kitchen at 1%")
    local hidden = Search.where(Items.byName["Nails"], 0, 0, function(b) return b.x == 0 end, 10)
    eq(#hidden.likely, 1) eq(hidden.hidden, 2)
end)
test("buildings are named for what they are", function()
    index()
    eq(World.title(World.buildings[1]), "House") eq(World.title(World.buildings[2]), "Hardware store") eq(World.title(World.buildings[3]), "Grocery store")
    eq(World.nearest({ "toolstore" }, 0, 0).x, 50)
    eq(Names.room("jewelrystorage"), "Jewelry storage") eq(Names.room("bedroom"), "Bedroom") eq(Names.room("guestbedroom"), "Guestbedroom") eq(Names.room("Some_mod_room"), "Some mod room")
end)

-- Query model -------------------------------------------------------------------------
local Query = require "KnoxAtlas/Query"
local function same(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do if k ~= "regex" and not same(v, b[k]) then return false end end
    for k in pairs(b) do if k ~= "regex" and a[k] == nil then return false end end
    return true
end
test("text and tree turn into each other without loss", function()
    for _, text in ipairs({ "claw hammer", "hammer -claw", "a | b c", "(a | b) c", "NOT (a b)", "-(a | b)", 'cat:tool,weapon age<48 "big axe"', "seen>=2 weight<=1.5 has:age", "age:? kind:item",
        "/^a(b|c)$/ x", "a (b c)", "ALL_OF(axe, saw) WITHIN building", "ALL_OF(cat:tool hammer, nails) WITHIN container", '"cat:tool"', "in:kitchen | in:garage" }) do
        local tree = assert(Query.parse(text), text)
        local printed = Query.print(tree)
        assert(same(Query.parse(printed), tree), text .. " -> " .. printed)
        eq(Query.print(Query.parse(printed)), printed, "printing is stable for " .. text)
    end
    eq(Query.print(Query.parse("a AND b OR c")), "a b | c")
    eq(Query.print(Query.parse("age<2d")), "age<48", "days are hours")
end)
test("a wrong query says what is wrong and is not run", function()
    local cases = { ["has:"] = "unfinished", ["ALL_OF(a, b) WITH"] = "unfinished", ["("] = "unfinished", ["a )"] = "syntax", ["colour:red"] = "field", ["age:old"] = "value", ["cat<3"] = "value", ["is:bogus"] = "value", ["is:se"] = "unfinished",
        ['"open'] = "unfinished", ["/a(/"] = "pattern", ["ALL_OF(a) WITHIN building"] = "syntax", ["ALL_OF(a, b) WITHIN town"] = "value", ["x ALL_OF(a, b) WITHIN building"] = "syntax", ["age<"] = "unfinished" }
    for text, want in pairs(cases) do
        local tree, problem = Query.parse(text)
        eq(tree, nil, text) eq(problem, want, text)
    end
end)
test("unknown is neither yes nor no", function()
    local function record(age) return { text = "axe", field = function(f) if f == "age" then return age end end } end
    eq(Query.eval(Query.parse("age<10"), record(5)), true)
    eq(Query.eval(Query.parse("age<10"), record(20)), false)
    eq(Query.eval(Query.parse("age<10"), record(nil)), nil, "a comparison with nothing")
    eq(Query.eval(Query.parse("-age<10"), record(nil)), nil, "and its opposite")
    eq(Query.eval(Query.parse("age<10 | axe"), record(nil)), true, "either: the other side is enough")
    eq(Query.eval(Query.parse("age<10 hammer"), record(nil)), false, "both: one definite no is enough")
    eq(Query.eval(Query.parse("age:?"), record(nil)), true) eq(Query.eval(Query.parse("has:age"), record(nil)), false)
end)
test("filters picked from a list edit the same tree", function()
    local tree = Query.parse("hammer")
    tree = Query.toggle(tree, "cat", "tool") eq(Query.print(tree), "hammer cat:tool")
    tree = Query.toggle(tree, "cat", "weapon") eq(Query.print(tree), "hammer cat:tool,weapon")
    eq(Query.hasFilter(tree, "cat", "weapon"), true)
    tree = Query.toggle(tree, "cat", "tool") eq(Query.print(tree), "hammer cat:weapon")
    eq(#Query.filters(tree), 1) eq(Query.print(Query.without(tree, Query.filters(tree)[1].index)), "hammer")
end)
test("searching by ID, module, unknown values and with counts per filter", function()
    index()
    eq(titles("base.hammerx")[1], "Hammer", "an item's ID") eq(#titles("mod:base cat:material"), 1)
    local rows, _, total, job = Search.run("cat:tool", 0, 0, 20, { now = 10 })
    eq(total, 3) eq(job.facets.kind.item, 3) eq(job.facets.cat.Tool, 3)
    rows, _, total, job = Search.run("age<5", 0, 0, 20, { now = 10 }) eq(total, 0) eq(job.unknown, 4, "four kinds of item, none seen, so none known")
    Memory.observe({ key = "k", x = 3, y = 3, z = 0, type = "crate", items = { ["Base.Nails"] = 2 }, count = 2, at = 8 }, true)
    rows, _, total = Search.run("age<5", 0, 0, 20, { now = 10 }) eq(rows[1].title, "Nails") eq(rows[1].why[1], "age")
    eq(titles("kind:item hammer")[1], "Hammer") eq(#titles("kind:street main"), 1) eq(#titles("-kind:item hammer"), 0)
    eq(titles("claw | /^sledge/")[1], "Claw Hammer")
end)
test("found again after the review of the query model", function()
    index() Places.list = { { name = "Stash", x = 5, y = 5, id = 1 } }
    eq(#titles("kind:item | stash"), 5, "four kinds of item, and the stash: a kind inside OR limits nothing") eq(titles("kind:item | stash")[1], "Stash")
    eq(titles("base.sledge | claw")[1], "Claw Hammer") eq(#titles("base.sledge | claw"), 2, "an ID is found next to a name")
    for _, text in ipairs({ "NOT /^nails$/", 'NOT "claw hammer"', '"nials"', "weight<0.0004", "cat:survival_gear" }) do
        local tree = Query.parse(text)
        assert(same(Query.parse(Query.print(tree)), tree), text .. " -> " .. Query.print(tree))
    end
    eq(#titles("NOT /^nails$/ kind:item"), 3) eq(#titles('"nials"'), 0, "quoted means as written")
    eq(#titles("kind:place count>0"), 8, "eight kinds of room, each counted before it is judged") eq(#titles("kind:place count>1"), 1, "only the hardware store is in two buildings")
    eq(titles("toolstore")[1], "Hardware store", "room IDs as well as names")
    eq(select(2, Query.parse("has:in")), "value") eq(select(2, Query.parse("ALL_OF(ALL_OF(a, b) WITHIN building, c) WITHIN building")), "syntax")
    local rows, _, _, job = Search.run("-age<5", 0, 0, 20, { now = 10 }) eq(#rows, 0, "a street has no age to be young or old")
    rows = Search.run("ALL_OF(in:toolstore, nails) WITHIN building", 0, 0, 10) assert(#rows > 0, "in: is worked out for ALL_OF too")
    eq(#Search.run("ALL_OF(cat:tool, nails) WITHIN building", 0, 0, 10), 2, "a part is every item it matches, not the first")
    eq(#Search.run("ALL_OF(claw | hammer, nails) WITHIN building", 0, 0, 10), 2)
    rows, _, _, job = Search.run("ALL_OF(nails, hammer) WITHIN container", 0, 0, 10) eq(job.facets.kind.fixture, #rows)
    local step = Items.builder(list({ item(string.rep("abc def ", 8), "Base.Long", "Tool"), item("Hammer", "Base.HammerX", "Tool") }))
    while not step() do end
    eq(select(2, Search.run("ALL_OF(/\\b(\\w*\\w*){10}!/, hammer) WITHIN container", 0, 0, 10)), "slow")
end)
test("a container drawing on two lists is one row, with the chances combined", function()
    index()
    build({ procedural = { A = { rolls = 1, items = { "Nails", 50, "HammerX", 50 } }, B = { rolls = 1, items = { "Nails", 50, "HammerX", 50 } } },
        suburbs = { toolstore = { crate = { procedural = true, procList = { { name = "A", weightChance = 10 }, { name = "B", weightChance = 10 } } } } } })
    local rows = Search.run("ALL_OF(nails, hammer) WITHIN container", 0, 0, 10)
    eq(#rows, 1) near(rows[1].chance, 1 - (1 - 0.25 * 0.5) ^ 2, 1e-6, "each list: half of the draws, then a quarter for both")
end)
test("ALL_OF over thousands of remembered containers stays in small steps", function()
    index()
    for i = 1, 3000 do Memory.observe({ key = "k" .. i, x = i % 900, y = math.floor(i / 900), z = 0, type = "crate", building = World.buildings[i % 4 + 1].id, items = { ["Base.Nails"] = 1, ["Base.HammerX"] = 1 }, count = 2, at = 1 }, true) end
    for _, scope in ipairs({ "building", "container" }) do
        local job = Search.job("ALL_OF(nails, hammer) WITHIN " .. scope, 0, 0, 10, {})
        local worst = 0
        repeat
            local began = os.clock()
            local done = job.step()
            worst = math.max(worst, os.clock() - began)
        until done
        assert(worst < 0.01, scope .. " step took " .. worst)
        assert(#job.results > 0)
    end
end)
test("ALL_OF finds buildings where each could be, and remembered containers holding each", function()
    index()
    local rows, problem = Search.run("ALL_OF(nails, hammer) WITHIN building", 0, 0, 10)
    eq(problem, nil) eq(#rows, 2, "the two tool stores, not the kitchen with nails only") eq(rows[1].building.x, 50)
    near(rows[1].chance, 0.4 * 0.2, 1e-6, "both rolled in its one shelf list: 40% nails times 20% hammer")
    Memory.observe({ key = "k", x = 3, y = 3, z = 0, type = "crate", items = { ["Base.Nails"] = 2, ["Base.HammerX"] = 1 }, count = 3, at = 8 }, true)
    rows = Search.run("ALL_OF(nails, hammer) WITHIN container", 0, 0, 10)
    eq(rows[1].kind, "container") eq(rows[1].record.key, "k") eq(rows[2].kind, "fixture") eq(#rows, 2, "one row per kind of container")
    eq(select(2, Search.run("ALL_OF(nails, zzzz) WITHIN building", 0, 0, 10)), "nothing")
end)

-- Picking and keeping ------------------------------------------------------------------
local Picked = require "KnoxAtlas/Picked"
test("picks survive other searches, and say how many a search hides", function()
    index() Picked.clear()
    local hammers = Search.run("hammer", 0, 0, 20)
    Picked.toggle(Picked.entry(hammers[1])) Picked.toggle(Picked.entry(hammers[2]))
    eq(Picked.count(), 2)
    local nails = Search.run("nails", 0, 0, 20)
    eq(Picked.hiddenBy(nails), 2, "both are hidden by a search for nails") eq(Picked.hiddenBy(hammers), 0)
    Picked.toggle(Picked.entry(hammers[1])) eq(Picked.count(), 1, "ticking again lets it go")
    eq(Picked.addAll({ Picked.entry(nails[1]), Picked.entry(hammers[2]) }, { query = "x", total = 2 }), 1, "no doubles")
    eq(Picked.snapshot, nil, "added to picks made by hand, they are not one search's results")
    Picked.clear() eq(Picked.count(), 0) eq(Picked.bringBack(), 2, "a clear can be taken back") Picked.clear() Picked.cleared = nil
    Picked.addAll({ Picked.entry(nails[1]) }, { query = "nails", total = 1 }) eq(Picked.snapshot.query, "nails")
    Picked.toggle(Picked.entry(hammers[1])) eq(Picked.snapshot, nil, "and stop being them once changed by hand")
    Picked.clear() eq(Picked.snapshot, nil)
end)
test("collections and saved searches are kept, found and replaced by name", function()
    index() files = {} Store.open(1) Places.load() Picked.clear()
    local rows = Search.run("hammer", 0, 0, 20)
    for i = 1, 3 do Picked.toggle(Picked.entry(rows[i])) end
    Places.saveCollection("Tools", Picked.copy(), "hammer") Places.saveSearch("Hammers", "hammer cat:tool", { "A", "B" })
    Places.saveSearch("Hammers", "hammer", { "A" })
    Places.load()
    eq(#Places.collections, 1) eq(#Places.collections[1].members, 3) eq(Places.collections[1].members[1].kind, "item")
    eq(#Places.searches, 1) eq(Places.searches[1].query, "hammer", "the newer one replaced it")
    eq(Search.run("tools", 0, 0, 20)[1].kind, "collection") eq(Search.run("kind:search hammers", 0, 0, 20)[1].search.query, "hammer")
    Places.removeCollection("Tools") Places.removeSearch("Hammers") Places.load() eq(#Places.collections, 0) eq(#Places.searches, 0)
end)

test("a save that fails changes nothing and says so", function()
    index() files = {} Store.open(1) Places.load()
    local realWriter, realPrint = getFileWriter, print
    getFileWriter, print = function() return nil end, function() end
    eq(Places.saveSearch("x", "hammer", {}), nil) eq(#Places.searches, 0, "not kept in memory either")
    getFileWriter, print = realWriter, realPrint
    eq(Places.saveSearch("x", "hammer", {}).name, "x")
end)
test("a route made from many is planned, not started, and one undo brings back the old one", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "Old", x = 100, y = 100 }) Route.start()
    local targets = {}
    for i = 1, 30 do targets[i] = { name = "S" .. i, x = 10 * i, y = 100 } end
    eq(Route.addMany(targets, true), 30) eq(#Route.plan.stops, 30) eq(Route.plan.active, false, "planned only")
    Route.undoLast() eq(names(), "Old") eq(Route.plan.active, true)
    local many = {}
    for i = 1, 150 do many[i] = { name = "M" .. i, x = i, y = 100 } end
    eq(Route.addMany(many, false), 99, "a route holds at most 100 stops")
end)
test("a picked saved place is not mistaken for another made since with the same id", function()
    index() files = {} Store.open(1) Places.load() Picked.clear()
    Places.add("A", 1, 1) local b = Places.add("B", 2, 2)
    local e = Picked.entry({ kind = "saved", title = "B", place = b, x = 2, y = 2 })
    Places.remove(b) Places.load() local c = Places.add("C far away", 900, 900)
    assert(c.id ~= e.id, "ids are not given twice")
end)
test("a picked item is kept by its ID, not its name, which changes with the language", function()
    index() eq(Picked.entry(Search.run("sledgehammer", 0, 0, 5)[1]).key, "item:Base.Sledge")
end)

-- Saved places ---------------------------------------------------------------------------
test("saved places keep notes, tags, folders and floors, and are found by them", function()
    index() files = {} Store.open(1) Places.load()
    local p = Places.add("Main base", 10, 10, 0)
    Places.change(p, "note", "Generator in the shed") Places.change(p, "tags", Places.tagsFrom(" Base, food ,base,  ")) Places.change(p, "folder", "Homes") Places.change(p, "z", 1)
    eq(table.concat(p.tags, ","), "base,food", "lower case, trimmed, each once")
    Places.load() local q = Places.list[1]
    eq(q.note, "Generator in the shed") eq(q.folder, "Homes") eq(q.z, 1) eq(#q.tags, 2)
    eq(titles("tag:food")[1], "Main base") eq(titles("folder:homes")[1], "Main base") eq(titles("generator")[1], "Main base")
    eq(Search.run("generator", 0, 0, 5)[1].why[1], "note")
    Places.setFolderShown("Homes", false) eq(Places.shown(q), false) Places.load() eq(Places.shown(Places.list[1]), false, "remembered")
    Places.setFolderShown("Homes", true) Places.change(Places.list[1], "hidden", true) eq(Places.shown(Places.list[1]), false)
    Places.setFolderShown("Homes", false) Places.change(Places.list[1], "folder", nil)
    eq(Places.hiddenFolders.Homes, nil, "an emptied folder is not kept hidden for the next one of that name")
end)
test("a saved place that makes no sense is left out; one with a bad extra keeps the rest", function()
    eq(Places.aPlace({ name = "x" }), nil) eq(Places.aPlace({ name = "", x = 1, y = 1 }), nil) eq(Places.aPlace({ name = "x", x = -5, y = 1 }), nil)
    local p = Places.aPlace({ name = string.rep("n", 300), x = 1, y = 2, z = 99, tags = { "a", 7, "b" }, note = 5, folder = "" })
    eq(#p.name, 200) eq(p.z, nil, "a floor that makes no sense is not known, not the ground floor") eq(table.concat(p.tags, ","), "a,b") eq(p.note, nil) eq(p.folder, nil)
    local q = Places.aPlace({ name = "x", x = 1, y = 1, z = 4.5, tags = { "Food", " " }, icon = "../../../../x", extra = string.rep("y", 1000) })
    eq(q.z, 4) eq(table.concat(q.tags, ","), "food") eq(q.icon, "map_star") eq(q.extra, nil, "nothing that a saved place does not have")
    local r = Places.aRoute({ name = "R", stops = { { id = 3, name = "s", x = 1, y = 1 } } })
    eq(r.objective, "fast") eq(r.nextId, 4) eq(#r.vias, 0)
end)
test("an export can be imported elsewhere, says what it adds, and adds nothing twice", function()
    index() files = {} Store.open(1) Places.load()
    Places.add("Stash", 10, 10, 0) Places.saveRoute("Run", { stops = { { id = 1, name = "Stash", x = 10, y = 10 } }, vias = {}, avoid = {} })
    Places.saveCollection("Tools", { { key = "item:Hammer", kind = "item", id = "Hammer", title = "Hammer" } })
    eq(Store.writeFile("export.txt", Places.exportRows()), true)
    worldName = "Other" files["KnoxAtlas/import.txt"] = string.gsub(files["KnoxAtlas/export.txt"], "#end$", '{"t":"place","name":"broken"}\n#end')
    Store.open(1) Places.load() eq(#Places.list, 0)
    local plan = Places.importPlan((Store.readFile("import.txt")))
    eq(#plan.places, 1) eq(#plan.routes, 1) eq(#plan.collections, 1) eq(plan.bad, 1)
    eq(Store.writeFile("export.txt", {}), false, "an export is never written over")
    Places.importApply(plan) Places.load()
    eq(#Places.list, 1) eq(#Places.routes, 1) eq(#Places.collections, 1)
    plan = Places.importPlan((Store.readFile("import.txt"))) eq(plan.already, 3) eq(#plan.places, 0, "nothing twice")
    eq(Places.importPlan({ { name = "x" } }).notOurs, true) eq(Places.importPlan({ { t = "knoxatlas", format = 2 } }).newer, true)
    files["KnoxAtlas/cut.txt"] = '{"t":"knoxatlas","format":1}\n{"t":"place","name":"a","x":1,"y":1}'
    eq(select(2, Store.readFile("cut.txt")), "cut short", "a file without its end is not used")
    worldName = "Test"
end)
test("an imported collection points at the imported places, under their new ids", function()
    index() files = {} worldName = "One" Store.open(1) Places.load()
    local p = Places.add("Stash", 10, 10, 0)
    Places.saveCollection("Mine", { Picked.entry({ kind = "saved", title = "Stash", place = p, x = 10, y = 10 }) })
    Store.writeFile("export.txt", Places.exportRows(true))
    worldName = "Two" Store.open(1) Places.load()
    Places.add("Other", 50, 50, 0) Places.add("Another", 60, 60, 0)
    files["KnoxAtlas/import.txt"] = files["KnoxAtlas/export.txt"]
    Places.importApply(Places.importPlan((Store.readFile("import.txt"))))
    local member = Places.collections[1].members[1]
    local stash = Places.list[3]
    eq(stash.name, "Stash") eq(member.id, stash.id) eq(member.key, "saved:" .. tostring(stash.id))
    worldName = "Test"
end)
test("a plain export leaves out notes, tags, folders, hidden places and searches", function()
    index() files = {} Store.open(1) Places.load()
    local a = Places.add("Open", 1, 1) Places.change(a, "note", "secret") Places.change(a, "tags", { "x" })
    local b = Places.add("Hidden", 2, 2) Places.change(b, "hidden", true)
    Places.saveCollection("C", { Picked.entry({ kind = "saved", title = "Hidden", place = b, x = 2, y = 2 }) }, "secret query")
    local rows = Places.exportRows(false)
    local text = require("KnoxAtlas/Json").encode(rows)
    eq(string.find(text, "secret", 1, true), nil) eq(string.find(text, "Hidden", 1, true), nil, "neither the place nor its pick")
    assert(string.find(require("KnoxAtlas/Json").encode(Places.exportRows(true)), "secret", 1, true), "everything means everything")
end)

-- Settings ---------------------------------------------------------------------------------
local Options = require "KnoxAtlas/Options"
test("a setting is this world's value, else the page's, else its default; bad values are refused", function()
    files = {} Store.open(1) Options.world = {} Options.worldLoaded = true
    eq(Options.get("arrive"), 15) eq(Options.source("arrive"), "default")
    eq(Options.set("arrive", 30, "world"), true) eq(Options.get("arrive"), 30) eq(Options.source("arrive"), "world")
    eq(Options.set("arrive", 31, "world"), false, "between the steps") eq(Options.set("arrive", 99, "world"), false, "past the end")
    eq(Options.set("delay", 200, "world"), true) eq(Options.world.delay, nil, "a setting for every world is never kept for one")
    Options.loadWorld() eq(Options.get("arrive"), 30, "kept with the world")
    files["KnoxAtlas/" .. Store.world .. "/settings.txt"] = '{"id":"arrive","value":"x"}\n{"id":"nope","value":1}\n{"id":"voice","value":false}\n#end'
    Options.loadWorld() eq(Options.get("arrive"), 15, "a bad value is ignored") eq(Options.get("voice"), false)
    Options.reset("voice") eq(Options.get("voice"), true) eq(Options.source("voice"), "world", "a value kept for this world is reset for this world only")
    eq(Options.unsetWorld("voice"), true) eq(Options.source("voice"), "default", "and it can follow the shared value again")
    Options.world = {}
end)
test("every default is a value its setting can hold, so each can be reset", function()
    for _, s in ipairs(Options.schema) do eq(Options.valid(s, s.default), true, s.id) end
end)
test("a value for this world that could not be saved is not taken", function()
    files = {} Store.open(1) Options.world = {} Options.worldLoaded = true
    Store.readOnly = true
    eq(Options.set("arrive", 30, "world"), false, "the write failed") eq(Options.get("arrive"), 15) eq(Options.source("arrive"), "default")
    Store.readOnly = false Options.world = {}
end)
test("a setting, a saved search or a collection cannot be picked", function()
    local Picked = require "KnoxAtlas/Picked"
    eq(Picked.entry({ kind = "setting", title = "Chime", setting = "voice" }), nil)
    eq(Picked.entry({ kind = "search", title = "x" }), nil)
end)
test("settings are found by their names and the words that explain them", function()
    index()
    local env = { settings = { { id = "voice", name = "Chime before turns", tip = "A short sound when a turn is coming up." }, { id = "arrive", name = "Arrival distance", tip = "How close counts as arriving." } } }
    local rows = Search.run("chime", 0, 0, 10, env) eq(rows[1].kind, "setting") eq(rows[1].setting, "voice")
    rows = Search.run("sound", 0, 0, 10, env) eq(rows[1].setting, "voice") eq(rows[1].why[1], "explanation")
    eq(#Search.run("kind:setting", 0, 0, 10, env), 2)
end)

-- Log ----------------------------------------------------------------------------------
test("an interaction is logged from intent to outcome with one id", function()
    local lines = {}
    Log.sink = function(text) lines[#lines + 1] = Json.decode(text) end
    local trace = Log.begin("test.action", { ctx = 1 })
    Log.step("did something", { detail = 5 })
    trace:finish(true, "done")
    Log.sink = function() end
    eq(lines[1].ev, "intent") eq(lines[2].what, "did something") eq(lines[3].ev, "outcome") eq(lines[3].ok, true)
    eq(lines[1].tr, lines[2].tr) eq(lines[2].tr, lines[3].tr) eq(Log.current, nil)
end)
test("an interaction that ends after its parent does not revive it", function()
    local parent = Log.begin("menu") local child = Log.begin("map.open")
    Log.current = parent parent:finish(true, "done") eq(Log.current, nil)
    Log.current = child child:finish(true, "open") eq(Log.current, nil)
end)
test("a failing hook is reported with state, closes its interaction, rests and is tried again", function()
    local lines = {}
    Log.sink = function(text) lines[#lines + 1] = Json.decode(text) end
    local realPrint = print
    print = function() end
    local calls = 0
    for _ = 1, 20 do Log.guard("bad", function() calls = calls + 1 Log.begin("inner") error("boom") end) end
    print = realPrint
    Log.sink = function() end
    eq(calls, 8) eq(Log.current, nil)
    local fault, reports
    for _, l in ipairs(lines) do if l.ev == "fault" then fault, reports = l, (reports or 0) + 1 end end
    eq(fault.resting, true) assert(fault.message:find("boom")) assert(reports <= 12)
end)
test("failures with successes in between never switch a hook off, nor flood the log", function()
    local lines = 0
    Log.sink = function(text) if text:find('"fault"', 1, true) then lines = lines + 1 end end
    local realPrint = print print = function() end
    local calls = 0
    for i = 1, 200 do Log.guard("sometimes", function() calls = calls + 1 if i % 2 == 0 then error("odd") end end) end
    print = realPrint Log.sink = function() end
    eq(calls, 200) assert(lines <= 12, lines)
end)

-- The real map, when the game is installed -----------------------------------------------
local media = arg and arg[1]
if media then
    test("the game's own streets form one network that reaches everywhere", function()
        local f = assert(io.open(media .. "/maps/Muldraugh, KY/streets.xml"))
        local text, raw = f:read("*a"), {}
        f:close()
        for name, w, body in text:gmatch('<street name="(.-)" width="(%d+)">(.-)</street>') do
            local p = {}
            for x, y in body:gmatch('x="([%d%.]+)" y="([%d%.]+)"') do p[#p + 1] = tonumber(x) p[#p + 1] = tonumber(y) end
            raw[#raw + 1] = { name = name, width = tonumber(w), pts = p }
        end
        Roads.build(raw)
        local all, main = 0, 0
        for _, e in ipairs(Roads.edges) do
            all = all + e.length
            if e.a.part == Roads.main then main = main + e.length end
        end
        assert(main / all > 0.99, "connected share " .. main / all)
        math.randomseed(3)
        for _ = 1, 60 do
            local a, b = Roads.edges[math.random(#Roads.edges)], Roads.edges[math.random(#Roads.edges)]
            if a.a.part == Roads.main and b.a.part == Roads.main then
                local r = assert(Roads.route(a.a.x, a.a.y, b.a.x, b.a.y, { objective = "fast" }))
                assert(r.length >= Util.dist(a.a.x, a.a.y, b.a.x, b.a.y) - 1, "shorter than a straight line")
                for i = 2, #r.pts / 2 do
                    local d = Roads.near(r.pts[i * 2 - 1], r.pts[i * 2], 1)[1].d
                    assert(d < 0.5, "left the road by " .. d)
                end
            end
        end
    end)
end

-- Snapshot packs ---------------------------------------------------------------------------
local Packs = require "KnoxAtlas/Packs"
local function lines(list)
    local i = 0
    return { readLine = function() i = i + 1 return list[i] end, close = function() end }
end
local function manifestLine(id, lineage, version, extra)
    local m = { pack = 1, providerId = id, lineageId = lineage, version = version, license = "CC-BY-4.0", attribution = "Mapped by " .. id,
        domains = { "places" }, builds = { "42" }, maps = { "Muldraugh, KY" }, access = "owner-published test data" }
    for k, v in pairs(extra or {}) do m[k] = v end
    -- `access = false` leaves the statement out.
    if m.access == false then m.access = nil end
    return Json.encode(m)
end
local function readAll(list)
    local step, out = Packs.readJob(lines(list))
    for _ = 1, 1000 do if step() then break end end
    return out
end
test("a pack is taken whole, or refused with the reason and the line", function()
    local good = { manifestLine("a", "la", 1), '{"id":"p1","name":"Gas station","x":10650,"y":9800,"z":0,"cat":"Fuel"}', '{"id":"p2","name":"Pond","x":10700,"y":9850}', '{"end":2}' }
    local out = readAll(good)
    eq(out.problem, nil) eq(out.cols.n, 2) eq(out.cols.cat[1], "fuel", "categories are compared in lower case")
    eq(out.cols.z[2], false, "no floor given is not the ground floor")
    local function refused(list, why, line)
        local o = readAll(list)
        eq(o.cols, nil, why) eq(o.problem, why) if line then eq(o.line, line, why) end
    end
    refused({ good[1], good[2], good[3] }, "cut short", 4)
    refused({ good[1], good[2], '{"end":2}' }, "count")
    refused({ good[1], '{"end":0}' }, "empty")
    refused({ manifestLine("a", "la", 1, { license = "" }), good[2], '{"end":1}' }, "manifest: license", 1)
    refused({ good[1], '{"id":"p1","name":"X","x":10.5,"y":3}', '{"end":1}' }, "place: position", 2)
    refused({ good[1], good[2], good[2], '{"end":2}' }, "place: same id twice", 3)
    refused({ good[1], '{"id":"p1","name":"' .. string.rep("x", 2100) .. '","x":1,"y":1}', '{"end":1}' }, "line too long")
    refused({ good[1], 'print("hi")', '{"end":1}' }, "not JSON")
end)
test("a pack is for a build and maps; one for another is not used", function()
    local m = Packs.manifest(Json.decode(manifestLine("a", "la", 1)))
    eq(Packs.misfit(m, "42.22.2", { "Muldraugh, KY" }), nil)
    eq(Packs.misfit(m, "41.78", { "Muldraugh, KY" }), "build")
    eq(Packs.misfit(m, "420.1", { "Muldraugh, KY" }), "build", "42 is not the start of 420")
    eq(Packs.misfit(m, "42.22.2", { "Other" }), "map")
    local any = Packs.manifest(Json.decode(manifestLine("b", "lb", 1, { maps = { "*" }, domains = { "places", "loot" } })))
    eq(Packs.misfit(any, "42.1", { "Other" }), nil) eq(any.unsupported[1], "loot", "a domain this version cannot read is named")
end)
test("a newer good pack replaces the kept copy; a bad, older or missing one does not", function()
    local function fresh(v) return { manifest = { version = v }, cols = { n = 1 } } end
    local kept = { manifest = { version = 2 }, cols = { n = 1 } }
    eq(Packs.decide(fresh(3), kept), "pack")
    local use, state = Packs.decide(fresh(1), kept) eq(use, "cache") eq(state, "older")
    use, state = Packs.decide({ problem = "count", line = 9 }, kept) eq(use, "cache") eq(state, "stale")
    use, state = Packs.decide({ problem = "count", line = 9 }, nil) eq(use, nil) eq(state, "error")
    use, state = Packs.decide(nil, kept) eq(use, nil, "an uninstalled pack gives nothing") eq(state, "absent")
end)
local function loadPacks(packs, kept, known, damaged, extra)
    Packs.reset()
    Packs.applySettings(known)
    local mods = {}
    for mod in pairs(packs) do mods[#mods + 1] = mod end
    table.sort(mods)
    local env = { mods = mods, build = "42.22.2", maps = { "Muldraugh, KY" },
        open = function(mod) return packs[mod] and lines(packs[mod]) end,
        load = function(id)
            local out = { rows = kept[id], damaged = damaged and damaged[id] or false }
            return function() return true end, out
        end }
    for k, v in pairs(extra or {}) do env[k] = v end
    local step = Packs.loadJob(env)
    for _ = 1, 10000 do if step() then break end end
end
test("places several providers list are one; each field from the provider first for it; mirrors are not corroboration", function()
    loadPacks({
        A = { manifestLine("alpha", "up-a", 1), '{"id":"1","name":"Knox Gas","x":100,"y":200,"cat":"fuel","key":"g1"}', '{"end":1}' },
        B = { manifestLine("beta", "up-b", 1), '{"id":"9","name":"Gas Station","x":104,"y":200,"cat":"fuel","key":"g1"}', '{"end":1}' },
        C = { manifestLine("mirror", "up-a", 1), '{"id":"1","name":"Knox Gas","x":100,"y":200,"key":"g1"}', '{"end":1}' },
    }, {}, {})
    eq(#Packs.list, 3)
    local v = Packs.view("alpha", 1)
    eq(v.name, "Knox Gas", "the first provider found comes first") eq(v.x, 100) eq(#v.sources, 3)
    eq(v.independent, 1, "alpha and its mirror are one upstream")
    local other = nil
    for _, o in ipairs(v.others) do if o.field == "name" then other = o end end
    eq(other.value, "Gas Station", "a disagreement is kept") eq(other.from, "beta")
    Packs.prefer("beta", "name")
    v = Packs.view("alpha", 1) eq(v.name, "Gas Station") eq(v.x, 100, "the position still comes from the first for positions")
    Packs.setOn("beta", false)
    v = Packs.view("alpha", 1) eq(v.name, "Knox Gas", "turning a source off takes away only what it gave") eq(#v.sources, 2)
    eq(Packs.find(v.key).name, "Knox Gas", "found again by its key")
    Packs.setOn("beta", true)
end)
test("a bad pack keeps the copy kept of it; one for another map or no longer installed is listed but not used", function()
    local keptRows = { Json.decode(manifestLine("alpha", "up-a", 1, { n = 1 })), { "1", "Kept", 5, 6, false, false, false } }
    loadPacks({
        A = { manifestLine("alpha", "up-a", 2), '{"id":"1","name":"New","x":1,"y":1}', '{"end":5}' },
        M = { manifestLine("elsewhere", "up-e", 1, { maps = { "Other Map" } }), '{"id":"1","name":"Far","x":1,"y":1}', '{"end":1}' },
    }, { alpha = keptRows }, { { id = "gone" } })
    local a = Packs.providers.alpha
    eq(a.state, "stale") eq(a.from, "cache") eq(a.cols.name[1], "Kept") eq(a.why, "count at line 3")
    eq(Packs.providers.elsewhere.state, "quarantined") eq(Packs.providers.elsewhere.cols, nil)
    eq(Packs.providers.gone.state, "absent")
    eq(#Packs.problems(), 3, "every source not giving what it has is reported")
end)
test("the copy kept of a pack reads back as it was", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 4), '{"id":"1","name":"Shop","x":7,"y":8,"z":1,"cat":"food","key":"k"}', '{"id":"2","name":"Hut","x":9,"y":9}', '{"end":2}' } }, {}, {})
    local p = Packs.providers.alpha
    eq(p.save, true, "a pack not kept before is kept")
    local rows, encode = Packs.cacheRows(p)
    local decoded = {}
    for i, r in ipairs(rows) do decoded[i] = Json.decode(Json.encode(encode(r))) end
    local function back(rowsIn)
        local step, out = Packs.fromCacheJob(rowsIn)
        while not step() do end
        return out
    end
    local out = back(decoded)
    local m, c = out.manifest, out.cols
    eq(m.version, 4) eq(c.n, 2) eq(c.z[1], 1) eq(c.z[2], false) eq(c.cat[1], "food") eq(c.key[2], false) eq(out.sum, p.sum, "with its fingerprint")
    local dup = { decoded[1], decoded[2], decoded[2] }
    eq(back(dup).cols, nil, "a kept copy with an id twice is not used")
    decoded[3] = nil
    eq(back(decoded).cols, nil, "a kept copy missing a place is not used")
end)
test("a pack with text after its end, or one key twice, is refused", function()
    local o = readAll({ manifestLine("a", "la", 1), '{"id":"1","name":"A","x":1,"y":1}', '{"end":1}', '{"id":"2","name":"B","x":1,"y":1}' })
    eq(o.cols, nil) eq(o.problem, "text after the end")
    o = readAll({ manifestLine("a", "la", 1), '{"id":"1","name":"A","x":1,"y":1}', '{"end":1}', '   ' })
    eq(o.problem, nil, "blank lines after the end are fine") eq(o.cols.n, 1)
    o = readAll({ manifestLine("a", "la", 1), '{"id":"1","name":"A","x":1,"y":1,"key":"k"}', '{"id":"2","name":"B","x":500,"y":500,"key":"k"}', '{"end":2}' })
    eq(o.problem, "place: same key twice")
end)
test("a pack whose manifest broke falls back to its kept copy, found by the mod it came in", function()
    local keptRows = { Json.decode(manifestLine("alpha", "up-a", 2, { n = 1 })), { "1", "Kept", 5, 6, false, false, false } }
    loadPacks({ A = { manifestLine("alpha", "up-a", 3, { license = "" }), '{"id":"1","name":"New","x":1,"y":1}', '{"end":1}' } },
        { alpha = keptRows }, { { id = "alpha", mod = "A" } })
    local a = Packs.providers.alpha
    eq(a.state, "stale") eq(a.from, "cache") eq(a.cols.name[1], "Kept") eq(a.why, "manifest: license at line 1")
    eq(Packs.providers["?A"], nil, "not listed a second time under no name")
end)
test("a newer pack for another map does not replace a kept copy for this one; a damaged copy is not used", function()
    local keptRows = { Json.decode(manifestLine("alpha", "up-a", 1, { n = 1 })), { "1", "Kept", 5, 6, false, false, false } }
    loadPacks({ A = { manifestLine("alpha", "up-a", 2, { maps = { "Elsewhere" } }), '{"id":"1","name":"New","x":1,"y":1}', '{"end":1}' } }, { alpha = keptRows }, {})
    eq(Packs.providers.alpha.state, "stale") eq(Packs.providers.alpha.cols.name[1], "Kept") eq(Packs.providers.alpha.why, "the pack is for another map")
    loadPacks({ A = { manifestLine("alpha", "up-a", 2), '{"id":"1","name":"New","x":1,"y":1}', '{"end":3}' } }, { alpha = keptRows }, {}, { alpha = true })
    eq(Packs.providers.alpha.state, "error", "a kept copy pieced together from what could be read is not a fallback")
end)
test("a changed pack with the same version is kept again; floors that differ are disagreements", function()
    local first = { manifestLine("alpha", "up-a", 1), '{"id":"1","name":"Shop","x":7,"y":8,"key":"s"}', '{"end":1}' }
    loadPacks({ A = first }, {}, {})
    local p = Packs.providers.alpha
    local rows, encode = Packs.cacheRows(p)
    local kept = {}
    for i, r in ipairs(rows) do kept[i] = Json.decode(Json.encode(encode(r))) end
    loadPacks({ A = first }, { alpha = kept }, {})
    eq(Packs.providers.alpha.save, nil, "the same pack is not written again")
    loadPacks({ A = { first[1], '{"id":"1","name":"Shop!","x":7,"y":8,"key":"s"}', '{"end":1}' } }, { alpha = kept }, {})
    eq(Packs.providers.alpha.save, true, "a pack changed under the same version is kept again")
    loadPacks({ A = { manifestLine("alpha", "up-a", 1), '{"id":"1","name":"Shop","x":7,"y":8,"key":"s"}', '{"end":1}' },
        B = { manifestLine("beta", "up-b", 1), '{"id":"9","name":"Shop","x":7,"y":8,"z":2,"key":"s"}', '{"end":1}' } }, {}, {})
    local v = Packs.view("alpha", 1)
    eq(v.z, nil, "the first for positions gave no floor") eq(v.others[1] and v.others[1].field, "place", "the floor beta gives is a disagreement")
end)
test("a merged place is searched on what its providers say together; a missing category is unknown", function()
    index()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1), '{"id":"1","name":"Knox Gas","x":100,"y":200,"key":"g"}', '{"id":"2","name":"Hut","x":120,"y":200}', '{"end":2}' },
        B = { manifestLine("beta", "up-b", 1), '{"id":"9","name":"Fuel Stop","x":100,"y":200,"cat":"fuel","key":"g"}', '{"end":1}' } }, {}, {})
    local rows = Search.run("kind:listed fuel stop", 0, 0, 10, {})
    eq(#rows, 1, "found by the name beta gives") eq(rows[1].title, "Knox Gas", "shown by the name first for names")
    rows = Search.run("kind:listed source:alpha source:beta", 0, 0, 10, {}) eq(#rows, 1, "listed by both")
    rows = Search.run("kind:listed cat:fuel", 0, 0, 10, {}) eq(#rows, 1, "the category beta gives")
    local step, rowsOut = nil, nil
    local job = Search.job("kind:listed cat:fuel", 0, 0, 10, {})
    while not job.step() do end
    eq(job.unknown, 1, "Hut has no category: not known, not none")
    rows = Search.run("kind:listed", 0, 0, 10, { known = function(x) return x < 110 end })
    eq(#rows, 1, "a listed place where the player has not been is not shown")
    eq(Packs.find("p:alpha:2").name, "Hut", "a place without a key is found again by provider and id")
    eq(Packs.find("k:g").name, "Knox Gas")
    Packs.reset()
end)
test("turning a source off takes it out of the shared keys once the index is rebuilt", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1), '{"id":"1","name":"A","x":1,"y":1,"key":"g"}', '{"end":1}' },
        B = { manifestLine("beta", "up-b", 1), '{"id":"1","name":"B","x":1,"y":1,"key":"g"}', '{"end":1}' } }, {}, {})
    local step = Packs.setOn("alpha", false)
    eq(Packs.first("name"), "beta", "the first in use for names")
    while not step() do end
    eq(Packs.byKey.g, "beta\t1", "only beta holds the key") eq(Packs.indexing, nil)
    Packs.reset()
end)
test("listed places are found by name and by source; sources by name", function()
    index()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { name = "Alpha Atlas" }), '{"id":"1","name":"Knox Gas","x":100,"y":200,"cat":"fuel"}', '{"end":1}' } }, {}, {})
    local rows = Search.run("knox gas", 0, 0, 10, {})
    local found = nil
    for _, r in ipairs(rows) do if r.kind == "listed" then found = r end end
    eq(found and found.title, "Knox Gas") eq(found.x, 100)
    rows = Search.run("kind:listed source:alpha", 0, 0, 10, {}) eq(#rows, 1)
    rows = Search.run("kind:listed source:beta", 0, 0, 10, {}) eq(#rows, 0)
    rows = Search.run("kind:source atlas", 0, 0, 10, {}) eq(rows[1] and rows[1].source, "alpha")
    Packs.reset()
end)

test("review: a pack changed in one character has another fingerprint", function()
    local a = readAll({ manifestLine("a", "la", 1), '{"id":"1","name":"ABCD","x":1,"y":1}', '{"end":1}' })
    local b = readAll({ manifestLine("a", "la", 1), '{"id":"1","name":"ABCE","x":1,"y":1}', '{"end":1}' })
    eq(a.sum ~= b.sum, true)
end)

-- The access ledger, schema and retention of a source (SRC-03) ------------------------------------------------------
local function keptOf(id)
    -- What Game keeps of a provider read well, as the rows the file would hold.
    local p = Packs.providers[id]
    local rows, encode = Packs.cacheRows(p)
    local out = {}
    for i, r in ipairs(rows) do out[i] = Json.decode(Json.encode(encode(r))) end
    return out
end
local DAY = 86400
local place = '{"id":"1","name":"Shop","x":7,"y":8}'
test("a manifest's schema, access statement and retention are checked, never guessed", function()
    local function parse(extra) return Packs.manifest(Json.decode(manifestLine("a", "la", 1, extra))) end
    local m = parse({ schema = 1, retention = 30 })
    eq(m.schema, 1) eq(m.retention, 30) eq(m.access, "owner-published test data")
    m = parse({}) eq(m.schema, 1, "no schema stated is the one this version reads") eq(m.retention, nil, "no retention stated is not zero") eq(Packs.keepDays(m), Packs.KEEP_DAYS)
    eq(Packs.keepDays(parse({ retention = 0 })), 0)
    eq(select(2, parse({ schema = 0 })), "schema") eq(select(2, parse({ schema = 1.5 })), "schema")
    eq(select(2, parse({ retention = -1 })), "retention") eq(select(2, parse({ retention = 4000 })), "retention") eq(select(2, parse({ access = "  " })), "access")
    eq(parse({ access = false }).access, nil, "an access statement may be left out")
end)
test("a source is refused for a schema this version cannot read, or without a basis for using its data", function()
    local function m(extra) return Packs.manifest(Json.decode(manifestLine("a", "la", 1, extra))) end
    eq(Packs.refuse(m({}), nil), nil)
    local state, why = Packs.refuse(m({ schema = Packs.SCHEMA + 1 }), nil)
    eq(state, "incompatible") assert(why:find("schema 2", 1, true), why)
    eq(Packs.refuse(m({ schema = Packs.SCHEMA + 1, access = false }), { approved = 5 }), "incompatible", "allowing a source does not make its data readable")
    state = Packs.refuse(m({ access = false }), nil) eq(state, "unapproved")
    eq(Packs.refuse(m({ access = false }), {}), "unapproved")
    eq(Packs.refuse(m({ access = false }), { approved = 123 }), nil, "allowed by the player")
    eq(Packs.refuse(m({ access = false }), { approved = "earlier" }), nil)
end)
test("a pack in a newer schema is not used, and the kept copy of its older one is", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { schema = 1 }), place, '{"end":1}' } }, {}, {})
    local kept = keptOf("alpha")
    loadPacks({ A = { manifestLine("alpha", "up-a", 2, { schema = 2 }), place, '{"end":1}' } }, { alpha = kept }, {})
    local p = Packs.providers.alpha
    eq(p.state, "stale") eq(p.from, "cache") eq(p.manifest.version, 1) assert(p.why:find("schema 2", 1, true), p.why)
    loadPacks({ A = { manifestLine("alpha", "up-a", 2, { schema = 2 }), place, '{"end":1}' } }, {}, {})
    p = Packs.providers.alpha
    eq(p.state, "incompatible") eq(p.cols, nil) eq(Packs.usable("alpha"), false) eq(#Packs.problems(), 1, "said among the sources not giving what they have")
end)
test("a source whose provider does not say how its data may be used waits for the player, and the choice is kept", function()
    local pack = { A = { manifestLine("alpha", "up-a", 1, { access = false }), place, '{"end":1}' } }
    loadPacks(pack, {}, {}, nil, { now = 1000, workshop = function() return 777 end })
    local p = Packs.providers.alpha
    eq(p.state, "unapproved") eq(p.cols, nil) eq(Packs.usable("alpha"), false)
    eq(Packs.ledger.alpha.approved, nil)
    -- The player allows it; it is read again with the choice and the ledger as saved.
    Packs.approve("alpha", 1500)
    local rows = Packs.settingsRows()
    local saved
    for _, r in ipairs(rows) do if r.id == "alpha" then saved = r end end
    eq(saved.approved, 1500) eq(saved.since, 1000) eq(saved.workshop, "777") eq(saved.mod, "A")
    eq(Packs.acceptSetting(saved), saved, "what is saved reads back as valid")
    loadPacks(pack, {}, rows, nil, { now = 2000 })
    eq(Packs.providers.alpha.state, "ok") eq(Packs.usable("alpha"), true)
    eq(Packs.ledger.alpha.since, 1000, "first seen stays first seen") eq(Packs.ledger.alpha.read, 2000, "last read moves") eq(Packs.ledger.alpha.firstVersion, 1)
end)
test("a source in use before sources had a ledger counts as allowed, and says so", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { access = false }), place, '{"end":1}' } }, {}, { { id = "alpha", mod = "A", version = 1 } }, nil, { now = 5000 })
    eq(Packs.providers.alpha.state, "ok") eq(Packs.ledger.alpha.approved, "earlier") eq(Packs.ledger.alpha.since, 5000)
    eq(Packs.acceptSetting({ id = "x", approved = "later" }), nil) eq(Packs.acceptSetting({ id = 5 }), nil) eq(Packs.acceptSetting({ id = "x", schema = 0 }), nil)
    eq(Packs.acceptSetting({ id = "x", retention = 5000 }), nil) eq(Packs.acceptSetting({ first = "name", ids = { "a", 3 } }), nil)
    eq(Packs.acceptSetting({ first = "name", ids = { "a", "b" } }) ~= nil, true)
end)
test("a provider that allows no copy has none kept, and one that exists is not used and is emptied", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { retention = 0 }), place, '{"end":1}' } }, {}, {}, nil, { now = 100 })
    local p = Packs.providers.alpha
    eq(p.state, "ok") eq(p.save, nil, "nothing is written") eq(p.purge, nil)
    -- A copy from before the provider said so: not used while the pack is broken, and let go.
    local kept = keptOf("alpha")
    kept[1].retention = nil
    loadPacks({ A = { manifestLine("alpha", "up-a", 2, { retention = 0 }), place, '{"end":9}' } }, { alpha = kept }, {}, nil, { now = 100 })
    p = Packs.providers.alpha
    eq(p.purge, true) eq(p.state, "error", "the pack is broken and the copy may not be used") eq(p.cols, nil)
end)
test("a kept copy is let go once its pack has been away longer than the provider allows, the source and the choices stay", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { retention = 10 }), place, '{"end":1}' } }, {}, {}, nil, { now = 1000 })
    local kept = keptOf("alpha")
    eq(kept[1].retention, 10, "the copy carries the provider's retention")
    local rows = Packs.settingsRows()
    -- Ten days and a second later: past it. The pack is not installed any more.
    loadPacks({}, { alpha = kept }, rows, nil, { now = 1000 + 10 * DAY + 1 })
    local p = Packs.providers.alpha
    eq(p.state, "absent") eq(p.purge, true) eq(p.cols, nil) assert(p.why:find("dropped after 10 days", 1, true), p.why)
    eq(Packs.ledger.alpha.expired, 1000 + 10 * DAY + 1)
    -- On the tenth day exactly it is still kept.
    loadPacks({}, { alpha = kept }, rows, nil, { now = 1000 + 10 * DAY })
    eq(Packs.providers.alpha.purge, nil)
    -- With nothing stated the limit is the default; a copy kept before the ledger starts its clock at the ledger.
    loadPacks({ A = { manifestLine("beta", "up-b", 1), place, '{"end":1}' } }, {}, {}, nil, { now = 0 })
    local keptBeta = keptOf("beta")
    loadPacks({}, { beta = keptBeta }, { { id = "beta", mod = "A", version = 1 } }, nil, { now = 50 * DAY })
    eq(Packs.providers.beta.purge, nil, "a ledger that begins now has not run out")
    eq(Packs.ledger.beta.read, 50 * DAY)
    loadPacks({}, { beta = keptBeta }, { { id = "beta", mod = "A", version = 1, since = 0, read = 0 } }, nil, { now = Packs.KEEP_DAYS * DAY + 1 })
    eq(Packs.providers.beta.purge, true)
end)
test("the schema, access and retention a provider states are kept in the copy and in the ledger", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 3, { schema = 1, access = "own survey", retention = 45 }), place, '{"end":1}' } }, {}, {}, nil, { now = 9 })
    local l = Packs.ledger.alpha
    eq(l.access, "own survey") eq(l.schema, 1) eq(l.retention, 45) eq(l.since, 9) eq(l.read, 9)
    local m = Packs.manifest(keptOf("alpha")[1])
    eq(m.access, "own survey") eq(m.schema, 1) eq(m.retention, 45)
end)

test("a source whose copy was let go keeps its ledger and the player's choices, now and in later sessions", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { retention = 10 }), place, '{"end":1}' } }, {}, { { id = "alpha", mod = "A", off = true, since = 1000, read = 1000 } }, nil, { now = 1000 })
    local kept = keptOf("alpha")
    local rows = Packs.settingsRows()
    eq(rows[1].off, true)
    loadPacks({}, { alpha = kept }, rows, nil, { now = 1000 + 11 * DAY })
    eq(Packs.providers.alpha.purge, true)
    rows = Packs.settingsRows()
    local saved
    for _, r in ipairs(rows) do if r.id == "alpha" then saved = r end end
    assert(saved, "the row of the source is still saved")
    eq(saved.off, true, "turned off stays off") eq(saved.since, 1000) eq(saved.expired, 1000 + 11 * DAY) eq(saved.mod, "A") eq(Packs.acceptSetting(saved), saved)
    -- A later session: nothing kept, no pack. Still known, still off, still not forgotten.
    loadPacks({}, {}, rows, nil, { now = 1000 + 20 * DAY })
    rows = Packs.settingsRows()
    saved = nil
    for _, r in ipairs(rows) do if r.id == "alpha" then saved = r end end
    assert(saved and saved.off == true and saved.since == 1000, "kept across sessions")
    -- The pack comes back: its choices are as they were.
    loadPacks({ A = { manifestLine("alpha", "up-a", 2, { retention = 10 }), place, '{"end":1}' } }, {}, rows, nil, { now = 1000 + 30 * DAY })
    eq(Packs.settings.off.alpha, true) eq(Packs.ledger.alpha.since, 1000)
end)
test("a pack that is installed but cannot be read does not keep serving a copy past what the provider allows", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { retention = 10 }), place, '{"end":1}' } }, {}, {}, nil, { now = 1000 })
    local kept, rows = keptOf("alpha"), Packs.settingsRows()
    local broken = { A = { manifestLine("alpha", "up-a", 2, { retention = 10 }), place, '{"end":9}' } }
    loadPacks(broken, { alpha = kept }, rows, nil, { now = 1000 + 5 * DAY })
    eq(Packs.providers.alpha.state, "stale") eq(Packs.providers.alpha.cols ~= nil, true, "within the ten days the copy stands in")
    loadPacks(broken, { alpha = kept }, rows, nil, { now = 1000 + 11 * DAY })
    eq(Packs.providers.alpha.state, "error") eq(Packs.providers.alpha.cols, nil) eq(Packs.providers.alpha.purge, true, "past them it is not used and is emptied")
end)
test("what a source's pack stops saying is said: a copy that stands in for a pack with no access statement can still be allowed", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1), place, '{"end":1}' } }, {}, {}, nil, { now = 1 })
    local kept = keptOf("alpha")
    loadPacks({ A = { manifestLine("alpha", "up-a", 2, { access = false }), place, '{"end":1}' } }, { alpha = kept }, {}, nil, { now = 2 })
    local p = Packs.providers.alpha
    eq(p.state, "stale") eq(p.refused, "unapproved", "the newer pack was refused, and the source says so")
end)
test("a source the player had turned off before the ledger is not counted as allowed", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1, { access = false }), place, '{"end":1}' } }, {}, { { id = "alpha", mod = "A", version = 1, off = true } }, nil, { now = 5 })
    eq(Packs.ledger.alpha.approved, nil) eq(Packs.providers.alpha.state, "unapproved")
end)

-- Journal ---------------------------------------------------------------------------------
local Journal = require "KnoxAtlas/Journal"
test("the journal keeps changes between visits as intervals, lets old ones go, and reads back", function()
    Journal.reset()
    local rec = { key = "c1", x = 5, y = 6, z = 0, name = "Crate" }
    Journal.add(rec, { at = 100, since = 40, added = { ["Base.Axe"] = 1 }, removed = { ["Base.Nails"] = 3, ["Base.Saw"] = 1 } }, 100, 28)
    local e = Journal.recent(1)[1]
    eq(e.since, 40) eq(e.at, 100, "between the visit before and the one that found it") eq(e.gained, 1) eq(e.lost, 4)
    Journal.add(rec, { at = 900, since = 100, added = {}, removed = { ["Base.Axe"] = 1 } }, 900, 28)
    eq(#Journal.entries, 1, "28 days is 672 hours: the change at hour 100 is let go at hour 900") eq(Journal.entries[1].at, 900)
    Journal.reset()
    for i = 1, Journal.MOST + 5 do Journal.add(rec, { at = i, since = i - 1, added = {}, removed = {} }, i, nil) end
    eq(#Journal.entries, Journal.MOST, "never more than the most kept") eq(Journal.entries[1].at, 6, "the oldest go first")
    local rows = Journal.rows()
    rows[#rows + 1] = { t = "change", at = "soon", since = 1, key = "x", x = 1, y = 1, added = {}, removed = {} }
    Journal.load(rows)
    eq(#Journal.entries, Journal.MOST, "a row that makes no sense is not read") eq(Journal.recent(1)[1].at, Journal.MOST + 5)
    Journal.reset()
end)
test("a reminder is told once when it comes due, and can be dismissed", function()
    Journal.reset()
    local r = Journal.remind("Shed", 10.6, 20.2, 48)
    eq(r.x, 10) eq(#Journal.due(47), 0, "not yet")
    eq(#Journal.due(48), 1) eq(#Journal.due(60), 0, "told once")
    Journal.load(Journal.rows())
    eq(Journal.reminders[1].told, true, "kept as told") eq(Journal.remind("Hut", 1, 1, 5).id, 2, "ids are not given twice")
    eq(Journal.dismiss(Journal.reminders[1]), true) eq(#Journal.reminders, 1)
    Journal.reset()
end)

-- Transformations and gaps, apart from net changes (PRD 9: "Observable changes") ---------------------------------
test("what the game turns into something else by itself is not counted as one thing removed and another added", function()
    -- Three ice creams before; two melted ones, nails and the axe now. Food.updateRotting swaps a rotten item for its
    -- ReplaceOnRotten type, so two of the three are the melted ones; the third was taken.
    local added, removed, became = Memory.settle({ Ice = 3, Axe = 1 }, { Melted = 2, Axe = 1, Nail = 4 }, { Ice = "Melted" })
    eq(became["Ice>Melted"], 2) eq(removed.Ice, 1) eq(added.Melted, nil) eq(added.Nail, 4) eq(Util.count(became), 1)
    -- The target must really have arrived: a removal alone is only a removal.
    added, removed, became = Memory.settle({ Ice = 3 }, {}, { Ice = "Melted" })
    eq(removed.Ice, 3) eq(Util.isEmpty(became), true)
    -- More melted ones than ice creams that went: only as many as went are transformations.
    added, removed, became = Memory.settle({ Ice = 1, Melted = 1 }, { Melted = 4 }, { Ice = "Melted" })
    eq(became["Ice>Melted"], 1) eq(added.Melted, 2) eq(removed.Ice, nil)
    -- Nothing declared, nothing claimed.
    added, removed, became = Memory.settle({ Ice = 1 }, { Melted = 1 }, nil)
    eq(removed.Ice, 1) eq(added.Melted, 1) eq(Util.isEmpty(became), true)
end)
test("a visit that finds only melted food is a transformation, with no new contents for the revisit model", function()
    Memory.reset() Journal.reset()
    Memory.observe(seen({ Ice = 2 }, 10, { becomes = { Ice = "Melted" } }), true)
    local r, change = Memory.observe(seen({ Melted = 2 }, 50), true)
    eq(Util.isEmpty(change.added), true) eq(Util.isEmpty(change.removed), true) eq(change.became["Ice>Melted"], 2)
    local e = Journal.add(r, change, 50, nil)
    eq(#Journal.entries, 1, "no change entry beside it: nothing was added or removed") eq(e.kind, "transform") eq(e.turned, 2) eq(e.since, 10) eq(e.at, 50)
    -- A change that is both: two entries, each of its own kind.
    Memory.observe(seen({ Ice = 1, Melted = 2 }, 60, { becomes = { Ice = "Melted" } }), true)
    r, change = Memory.observe(seen({ Melted = 3, Nail = 1 }, 90), true)
    Journal.add(r, change, 90, nil)
    eq(#Journal.entries, 3) eq(Journal.entries[2].kind, "change") eq(Journal.entries[2].gained, 1) eq(Journal.entries[3].kind, "transform")
    Journal.load(Journal.rows())
    eq(#Journal.entries, 3, "all kinds are read back") eq(Journal.entries[3].became["Ice>Melted"], 1)
    Memory.reset() Journal.reset()
end)
test("what the game declared a container's food becomes is kept with it and read back checked", function()
    files = {} Store.open(1) Memory.reset()
    Memory.observe(seen({ Ice = 2 }, 1, { becomes = { Ice = "Melted" } }), true)
    Memory.save() Memory.load()
    eq(Memory.find("10,10,0:crate:0", 10, 10).becomes.Ice, "Melted")
    local row = { key = "k", x = 1, y = 1, type = "crate", items = { Ice = 1 }, becomes = { Ice = 5 }, at = 1 }
    local dir = "KnoxAtlas/" .. Store.world .. "/"
    files[dir .. "cells.txt"] = '{"cell":"0_0"}\n#end'
    files[dir .. "seen-0_0.txt"] = Json.encode(row) .. "\n#end"
    Memory.load()
    eq(Memory.find("k", 1, 1).becomes, nil, "a declaration that is not type to type is not kept")
end)
test("a span nobody saw is a gap of its own, once, and only when it is long enough to matter", function()
    Journal.reset()
    eq(Journal.session(100, 100.5, true), nil, "half an hour is not a gap") eq(Journal.session(nil, 50, true), nil, "nothing stamped before: nothing known")
    local g = Journal.session(100, 172, true)
    eq(g.kind, "gap") eq(g.why, "away") eq(g.since, 100) eq(g.at, 172)
    eq(Journal.session(100, 172, true), g, "the same span is not told twice")
    eq(Journal.session(200, 400, false).why, "unrecorded", "in single player the world did not go on without you: the game ended without a save")
    eq(Journal.gap({ why = "because", since = 1, at = 2 }, 2, nil), nil, "only the reasons the journal knows")
    eq(Journal.gap({ why = "away", since = 5, at = 2 }, 2, nil), nil)
    local u = Journal.gap({ why = "unsynced", since = 300, at = 305, key = "1,1,0:crate:0", x = 1, y = 1, z = 0, name = "crate" }, 305, nil)
    eq(u.key, "1,1,0:crate:0")
    eq(Journal.gap({ why = "unsynced", since = 300, at = 310, key = "1,1,0:crate:0", x = 1, y = 1, z = 0 }, 310, nil), u, "the same container from the same last sight is one gap")
    -- A change whose interval spans 90 to 180 holds the first gap (100 to 172) but not the one of one container.
    eq(#Journal.gapsWithin(90, 180), 1) eq(Journal.gapsWithin(90, 180)[1].since, 100) eq(#Journal.gapsWithin(172, 180), 0, "a gap that ended when the interval began does not touch it")
    Journal.load(Journal.rows())
    eq(#Journal.entries, 3, "kept") eq(Journal.entries[1].why, "away") eq(Journal.entries[2].key, "1,1,0:crate:0")
    local rows = Journal.rows()
    rows[#rows + 1] = { t = "gap", at = 5, since = 1, why = "nonsense" }
    rows[#rows + 1] = { t = "transform", at = 5, since = 1, key = "k", x = 1, y = 1, became = { a = "text" } }
    eq(Journal.accept(rows[#rows]), nil, "a transformation whose count is not a number is set aside") eq(Journal.accept(rows[#rows - 1]), nil)
    Journal.reset()
end)

-- Revisits ---------------------------------------------------------------------------------
local Revisit = require "KnoxAtlas/Revisit"
test("revisit groups: a Beta(1,1) mean, one outcome per building and window, rules generations apart", function()
    Revisit.reset()
    local key = Revisit.groupKey(Revisit.generation({ interval = 0, maxItems = 5, seenHours = 0 }), false, "kitchen", 30)
    eq(Revisit.estimate(key), 0.5, "no evidence: the prior's half")
    eq(Revisit.observe(key, "b1", 100, true), "counted")
    eq(Revisit.observe(key, "b1", 110, true), "correlated", "the same building in the same day is the same evidence")
    eq(Revisit.observe(key, "b1", 130, false), "counted", "the next day is another window")
    eq(Revisit.observe(Revisit.groupKey(Revisit.generation({ interval = 0, maxItems = 5, seenHours = 0 }), false, "bedroom", 30), "b1", 135, true), "correlated",
        "another room in the same building and day is the same refill")
    local p, n = Revisit.estimate(key)
    near(p, 2 / 4, 1e-9, "(1 + 1) / (2 + 2)") eq(n, 2)
    local other = Revisit.groupKey(Revisit.generation({ interval = 24, maxItems = 5, seenHours = 0 }), false, "kitchen", 30)
    eq(other ~= key, true) eq(select(2, Revisit.estimate(other)), 0, "a new rules generation starts with nothing")
    eq(Revisit.groupKey("g", false, "kitchen", 30) ~= Revisit.groupKey("g", true, "kitchen", 30), true, "single player and multiplayer apart")
    eq(Revisit.bucket(23), 1) eq(Revisit.bucket(24), 2) eq(Revisit.bucket(5000), 5)
end)
test("revisit advice is words until enough outcomes, buildings and windows, and forecasts beating a half", function()
    Revisit.reset()
    local key = "g|sp|kitchen|2"
    eq(Revisit.advice(key).text, "revisit_sparse")
    -- 120 outcomes, 30 buildings, 12 windows, new contents 4 times in 5: forecasts learn it.
    for i = 1, 120 do Revisit.observe(key, "b" .. (i % 30), i * 24, i % 5 ~= 0) end
    local a = Revisit.advice(key)
    eq(a.text, "revisit_likely") eq(Revisit.calibrated(key), true)
    near(a.p, 80, 1, "about 4 in 5, as a percentage now")
    local other = "h|sp|kitchen|2"
    for i = 1, 10 do Revisit.observe(other, "z", 10000 + i * 24, i % 2 == 0) end
    eq(Revisit.calibrated(other), false, "outcomes under other rules do not calibrate these")
    Revisit.reset()
    for i = 1, 120 do Revisit.observe(key, "only", i * 24, i % 5 ~= 0) end
    eq(Revisit.calibrated(key), false, "one building is not enough, however many visits") eq(Revisit.advice(key).p, nil)
    local rows = Revisit.rows()
    Revisit.load(rows)
    eq(select(2, Revisit.estimate(key)), 120, "kept") eq(Revisit.scope(key).nb, 1)
    eq(Revisit.observe(key, "only", 120 * 24, true), "correlated", "a building and day already counted is not counted again after a reload")
    Revisit.reset()
end)

-- Pooling across groups, world generations and rules followed during play (RSP-09, RSP-12, DAT-02) ----------------
-- A scope with enough evidence across buildings and windows, and groups of given outcomes, as saved rows.
local function pooled(groups, scope)
    local rows = { { t = "scope", id = scope or "g|sp", n = 100, brier = 0, base = 0, buildings = { "a", "b", "c", "d" }, windows = { 1, 2, 3 } } }
    for key, sf in pairs(groups) do rows[#rows + 1] = { t = "group", key = key, s = sf[1], f = sf[2] } end
    Revisit.load(rows)
end
test("a sparse group borrows from compatible groups beside it, with a prior worth a few outcomes only", function()
    -- Three kinds of room at the same elapsed time found new contents 8, 6 and 7 times in 10. Together 21 in 30:
    -- a Beta(1, 1) prior makes their mean (1 + 21) / (2 + 30) = 22/32 = 0.6875, worth 30 / 5 = 6 outcomes.
    pooled({ ["g|sp|kitchen|2"] = { 8, 2 }, ["g|sp|bedroom|2"] = { 6, 4 }, ["g|sp|store|2"] = { 7, 3 } })
    local pool = Revisit.pool("g|sp|garage|2")
    eq(pool.state, "pooled") near(pool.mean, 0.6875, 1e-9) near(pool.strength, 6, 1e-9) eq(pool.outcomes, 30) eq(pool.groups, 3)
    -- Agreement check: Q = 2 * (8 - 7)^2 / (10 * 0.7 * 0.3) = 0.952 against 5.991 (chi-square, 2 degrees of freedom).
    near(pool.q, 2 / 2.1, 1e-9)
    local p, n = Revisit.estimate("g|sp|garage|2")
    near(p, 0.6875, 1e-9, "no outcomes of its own: the prior's mean") eq(n, 0)
    Revisit.groups["g|sp|garage|2"] = { s = 1, f = 1 }
    Revisit.members["g|sp|*|2"]["g|sp|garage|2"] = true
    -- (6 * 0.6875 + 1) / (6 + 2) = 5.125 / 8, not the (1 + 1) / (2 + 2) = 0.5 of a Beta(1, 1) prior.
    p, n = Revisit.estimate("g|sp|garage|2")
    near(p, 0.640625, 1e-9) eq(n, 2)
    -- The group's own outcomes are not also the prior's: asking about a member leaves it out.
    eq(Revisit.pool("g|sp|kitchen|2").outcomes, 22)
    -- A group in another time bucket, mode or rules generation is not a sibling.
    eq(Revisit.pool("g|sp|garage|3").state, "own") eq(Revisit.pool("g|mp|garage|2").state, "own") eq(Revisit.pool("h|sp|garage|2").state, "own")
    Revisit.reset()
end)
test("a group that agrees with the others is pooled with them; one that does not is split off and the answer widened", function()
    -- Siblings 8, 6 and 7 in 10 and this group 9 in 10: p-bar = 30 / 40 = 0.75, Q = (0.25 + 2.25 + 0.25 + 2.25) / 1.875 = 2.667 against 7.815.
    pooled({ ["g|sp|kitchen|2"] = { 8, 2 }, ["g|sp|bedroom|2"] = { 6, 4 }, ["g|sp|store|2"] = { 7, 3 }, ["g|sp|garage|2"] = { 9, 1 } })
    local pool = Revisit.pool("g|sp|garage|2")
    eq(pool.state, "pooled") near(pool.q, 2.6667, 1e-3)
    near((Revisit.estimate("g|sp|garage|2")), (6 * 0.6875 + 9) / (6 + 10), 1e-9, "(6 * 22/32 + 9) / 16")
    -- Siblings 9, 1 and 5 in 10: p-bar = 0.5, Q = (16 + 16 + 0) / 2.5 = 12.8 against 5.991: they are not one model.
    pooled({ ["g|sp|kitchen|2"] = { 9, 1 }, ["g|sp|bedroom|2"] = { 1, 9 }, ["g|sp|store|2"] = { 5, 5 } })
    pool = Revisit.pool("g|sp|garage|2")
    eq(pool.state, "split") near(pool.q, 12.8, 1e-9)
    near((Revisit.estimate("g|sp|garage|2")), 0.5, 1e-9, "a split group borrows nothing")
    eq(Revisit.advice("g|sp|garage|2").text, "revisit_conflict", "and has no estimate of its own to give yet")
    Revisit.groups["g|sp|garage|2"] = { s = 12, f = 0 }
    Revisit.members["g|sp|*|2"]["g|sp|garage|2"] = true
    local a = Revisit.advice("g|sp|garage|2")
    eq(a.conflict, true) eq(a.p, nil, "no percentage while the groups disagree, however well calibrated") eq(a.text, "revisit_likely")
    Revisit.reset()
end)
test("pooling needs enough groups, outcomes, buildings and windows, and says words, never a percentage, for what it borrowed", function()
    -- One sibling only: nothing is borrowed.
    pooled({ ["g|sp|kitchen|2"] = { 8, 2 } })
    eq(Revisit.pool("g|sp|garage|2").state, "own")
    -- Two siblings with 4 outcomes between them: not enough.
    pooled({ ["g|sp|kitchen|2"] = { 3, 1 }, ["g|sp|bedroom|2"] = { 0, 0 } })
    eq(Revisit.pool("g|sp|garage|2").state, "own")
    -- Enough outcomes from one building and one window: a crowd in one place is one piece of evidence.
    pooled({ ["g|sp|kitchen|2"] = { 8, 2 }, ["g|sp|bedroom|2"] = { 6, 4 }, ["g|sp|store|2"] = { 7, 3 } })
    Revisit.scores["g|sp"].buildings, Revisit.scores["g|sp"].nb, Revisit.scores["g|sp"].nw = { a = true }, 1, 1
    eq(Revisit.pool("g|sp|garage|2").state, "own")
    Revisit.scores["g|sp"].nb, Revisit.scores["g|sp"].nw = 4, 3
    local a = Revisit.advice("g|sp|garage|2")
    eq(a.text, "revisit_pooled_likely") eq(a.pooled, true) eq(a.n, 30) eq(a.p, nil, "words only: the numbers are the others'")
    -- What a group borrowed is there only while it has little of its own: its own ten outcomes speak for themselves.
    Revisit.groups["g|sp|garage|2"] = { s = 8, f = 2 }
    Revisit.members["g|sp|*|2"]["g|sp|garage|2"] = true
    eq(Revisit.advice("g|sp|garage|2").text, "revisit_likely")
    Revisit.reset()
end)
test("pooled groups are the same after saving and loading, and a let-go group leaves its parent", function()
    pooled({ ["g|sp|kitchen|2"] = { 8, 2 }, ["g|sp|bedroom|2"] = { 6, 4 }, ["g|sp|store|2"] = { 7, 3 } })
    local rows = Revisit.rows()
    Revisit.load(rows)
    near(Revisit.pool("g|sp|garage|2").mean, 0.6875, 1e-9)
    local most = Revisit.MOST_GROUPS
    Revisit.MOST_GROUPS = 3
    -- A fourth group under other rules makes room by letting go of one of those: the other-scope one first.
    Revisit.observe("h|sp|kitchen|2", "bx", 1, true)
    Revisit.MOST_GROUPS = most
    local left = 0
    for _ in pairs(Revisit.members["g|sp|*|2"] or {}) do left = left + 1 end
    eq(left, 2, "the group that was let go is no longer anyone's sibling")
    Revisit.reset()
end)
test("a changed world starts a new generation, apart from the old, and unknown is not a change", function()
    Revisit.reset()
    local rules = { interval = 168, maxItems = 5, seenHours = 0 }
    eq(Revisit.generation(rules), "168/5/0", "generation 0 keeps the key evidence was kept under before")
    eq((Revisit.noteWorld({ maps = "Muldraugh, KY", seed = "abc", cells = "0,0,5,5" })), "first")
    Revisit.observe(Revisit.groupKey(Revisit.generation(rules), false, "kitchen", 30), "b1", 100, true)
    local old = Revisit.groupKey(Revisit.generation(rules), false, "kitchen", 30)
    eq((Revisit.noteWorld({ maps = "Muldraugh, KY", seed = "abc", cells = "0,0,5,5" })), "same")
    eq((Revisit.noteWorld({ maps = "Muldraugh, KY" })), "same", "a multiplayer client cannot read the seed: not known is not changed")
    eq(Revisit.world.seed, "abc", "and what was known stays known")
    local result, changed = Revisit.noteWorld({ maps = "Muldraugh, KY;Riverside, KY", seed = "abc" })
    eq(result, "changed") eq(table.concat(changed, ","), "maps") eq(Revisit.worldEpoch, 1)
    eq(Revisit.generation(rules), "168/5/0/w1")
    local new = Revisit.groupKey(Revisit.generation(rules), false, "kitchen", 30)
    eq(select(2, Revisit.estimate(new)), 0, "the new generation starts with nothing") eq(select(2, Revisit.estimate(old)), 1, "and the old one is kept, not deleted")
    result, changed = Revisit.noteWorld({ maps = "Muldraugh, KY;Riverside, KY", seed = "other" })
    eq(result, "changed") eq(changed[1], "seed") eq(Revisit.generation(rules), "168/5/0/w2")
    Revisit.load(Revisit.rows())
    eq(Revisit.worldEpoch, 2, "kept") eq(Revisit.world.seed, "other") eq(select(2, Revisit.estimate(old)), 1)
    eq(Revisit.accept({ t = "world", epoch = -1 }), nil) eq(Revisit.accept({ t = "world", epoch = 1, maps = 5 }), nil)
    Revisit.reset()
    eq(Revisit.worldEpoch, 0, "starting over is a new history")
end)
test("a container seen under another world generation is a new baseline, not a change", function()
    Memory.reset()
    Memory.observe(seen({ Axe = 1 }, 10), true)
    local r, change, old, rebased = Memory.observe(seen({ Nail = 5 }, 50, { epoch = 1 }), true)
    eq(change, nil) eq(rebased, true) eq(r.epoch, 1) eq(r.change, nil) eq(old.items.Axe, 1)
    r, change, old, rebased = Memory.observe(seen({ Nail = 7 }, 90, { epoch = 1 }), true)
    eq(rebased, false) eq(change.added.Nail, 2, "compared again from the visit after")
    Memory.reset()
end)
test("a change in the loot rules, during play or between sessions, is noticed and separates evidence", function()
    Revisit.reset()
    local rules = { interval = 168, maxItems = 5, seenHours = 0, construction = true, safehouse = false }
    eq((Revisit.noteRules(rules)), "first")
    eq((Revisit.noteRules(rules)), "same")
    eq((Revisit.noteRules({ interval = 168, maxItems = 5, seenHours = 0, safehouse = false })), "same", "an option that cannot be read now is not a change")
    local result, changed = Revisit.noteRules({ interval = 72, maxItems = 5, seenHours = 0, construction = true, safehouse = false })
    eq(result, "changed") eq(table.concat(changed, ","), "interval") eq(Revisit.rulesEpoch, 0, "the interval is in a group's key already")
    eq(Revisit.generation({ interval = 72, maxItems = 5, seenHours = 0 }), "72/5/0")
    result, changed = Revisit.noteRules({ interval = 72, maxItems = 5, seenHours = 0, construction = false, safehouse = false })
    eq(result, "changed") eq(changed[1], "construction") eq(Revisit.rulesEpoch, 1, "what the construction rule says is not in the key: a generation of its own")
    eq(Revisit.generation({ interval = 72, maxItems = 5, seenHours = 0 }), "72/5/0/r1")
    Revisit.load(Revisit.rows())
    eq(Revisit.rulesEpoch, 1) eq(Revisit.rulesSeen.construction, false) eq((Revisit.noteRules({ interval = 72, maxItems = 5, seenHours = 0, construction = false, safehouse = false })), "same", "a change between sessions is noticed against what was kept")
    eq((Revisit.noteRules({ interval = 72, maxItems = 5, seenHours = 0, construction = false, safehouse = true })), "changed")
    eq(Revisit.rulesEpoch, 2)
    eq(Revisit.accept({ t = "rules", epoch = 1, construction = "yes" }), nil)
    Revisit.reset()
end)
test("every change of the loot rules, A to B and back to A, is a new serial; a changed world does not throw away what was weighed about the interval", function()
    Revisit.reset()
    local a = { interval = 168, maxItems = 5, seenHours = 0, construction = true, safehouse = false }
    local b = { interval = 72, maxItems = 5, seenHours = 0, construction = true, safehouse = false }
    eq((Revisit.noteRules(a)), "first") eq(Revisit.rulesSerial, 0)
    eq((Revisit.noteRules(b)), "changed") eq(Revisit.rulesSerial, 1)
    eq((Revisit.noteRules(a)), "changed") eq(Revisit.rulesSerial, 2, "the same numbers again are not the same time")
    eq((Revisit.noteRules(a)), "same") eq(Revisit.rulesSerial, 2)
    Revisit.load(Revisit.rows())
    eq(Revisit.rulesSerial, 2, "kept")
    Revisit.reset()
    Revisit.weigh(100, true) Revisit.weigh(100, true)
    local n = Revisit.hypo.n
    Revisit.noteWorld({ maps = "A" }) Revisit.noteWorld({ maps = "B" })
    eq(Revisit.hypo.n, n, "what was weighed is kept: the interval is a rule of the server, not of how the world was generated")
    Revisit.reset()
end)
test("a generation that is no longer used does not leave its scores behind, nor an empty parent", function()
    Revisit.reset()
    local most = Revisit.MOST_GROUPS
    Revisit.MOST_GROUPS = 2
    Revisit.observe("old|sp|kitchen|2", "b1", 1, true)
    Revisit.observe("new|sp|kitchen|2", "b1", 30, true)
    eq(Revisit.scores["old|sp"] ~= nil, true) eq(Revisit.members["old|sp|*|2"] ~= nil, true)
    -- A third group: past the most, the one of the other generation goes, and with it its scope and parent.
    Revisit.observe("new|sp|bedroom|2", "b2", 60, false)
    Revisit.MOST_GROUPS = most
    eq(Revisit.groups["old|sp|kitchen|2"], nil) eq(Revisit.scores["old|sp"], nil) eq(Revisit.members["old|sp|*|2"], nil)
    eq(Revisit.scores["new|sp"] ~= nil, true, "the scope being used keeps its scores") eq(Revisit.scores["new|sp"].n, 3 - 1)
    -- A scope with scores but no group left in a saved file is not read back.
    local rows = Revisit.rows()
    rows[#rows + 1] = { t = "scope", id = "stray|sp", n = 5, brier = 1, base = 1, buildings = { "x" }, windows = { 1 } }
    Revisit.load(rows)
    eq(Revisit.scores["stray|sp"], nil) eq(Revisit.scores["new|sp"] ~= nil, true)
    Revisit.reset()
end)

-- Travel statistics ------------------------------------------------------------------------
local Travel = require "KnoxAtlas/Travel"
test("running mean and spread match the plain formulas, and forget past the cap", function()
    local s = Travel.new()
    for _, x in ipairs({ 2, 4, 4, 4, 5, 5, 7, 9 }) do Travel.add(s, x) end
    -- Mean 5; sample variance 32 / 7.
    near(s.mean, 5, 1e-9) near(Travel.sd(s), math.sqrt(32 / 7), 1e-9)
    local c = Travel.new()
    for _ = 1, Travel.CAP do Travel.add(c, 1) end
    Travel.add(c, 1 + Travel.CAP)
    eq(c.n, Travel.CAP, "the count stops at the cap") near(c.mean, 2, 1e-9, "a new sample weighs 1/CAP: 1 + 50/50")
end)
test("fuel is learned per context and falls back to the vehicle; the range has two ends", function()
    Travel.load({})
    eq(Travel.context("Car", true, 150), "Car|tow|heavy") eq(Travel.context("Car", false, 10), "Car")
    Travel.addFuel("Car", 0.002)
    eq(Travel.fuelFor("Car", true, 0), nil, "towing costs more: driving alone does not stand in for it")
    local s, from = Travel.fuelFor("Car", false, 0) eq(from, "vehicle") near(s.mean, 0.002, 1e-12)
    for _, per in ipairs({ 0.004, 0.005, 0.006 }) do Travel.addFuel("Car|tow", per) end
    s, from = Travel.fuelFor("Car", true, 0) eq(from, "context") near(s.mean, 0.005, 1e-12)
    local est, lo, hi = Travel.range(10, s)
    near(est, 2000, 1e-6) near(lo, 10 / 0.006, 1e-6, "one spread (0.001) dearer") near(hi, 10 / 0.004, 1e-6)
    Travel.load(Travel.rows())
    eq(Travel.fuel["Car|tow"].n, 3, "kept")
end)
test("legs timed make an interval around the expected time only after five", function()
    Travel.load({})
    for _ = 1, 4 do Travel.addLeg(100, 120) end
    eq(Travel.interval(100), nil, "four legs say nothing yet")
    Travel.addLeg(100, 120)
    local lo, hi = Travel.interval(100)
    -- Every leg took a fifth longer; the spread is held at 0.1 at least, and the next leg's
    -- interval is t(4 df) = 2.132 times that times sqrt(1 + 1/5).
    local w = 2.132 * 0.1 * math.sqrt(1 + 1 / 5)
    near(lo, 120 * math.exp(-w), 1e-6) near(hi, 120 * math.exp(w), 1e-6)
end)
test("leaving the planned way three times near one place becomes a proposal, never a change", function()
    Travel.load({})
    Travel.leftRoute(105, 205) Travel.leftRoute(110, 210)
    eq(#Travel.proposals(), 0)
    Travel.leftRoute(100, 230)
    local p = Travel.proposals()
    eq(#p, 1) eq(p[1].n, 3)
    eq(Travel.dismiss(p[1].key), true) eq(#Travel.proposals(), 0, "dismissed stays dismissed")
    Travel.load({})
end)

test("review: a deleted route's trip is not taken up by a new route of that name; rename keeps it", function()
    files = {} Store.open(1) Places.load()
    Places.saveRoute("Run", { stops = { { id = 1, name = "Q1", x = 5, y = 5 } }, vias = {}, avoid = {} })
    Places.progress.Run = { done = { 1 }, skipped = {} }
    eq(Places.renameRoute("Run", "Jog"), true)
    Places.load() eq(Places.progress.Jog ~= nil, true, "kept under the new name after a reload")
    Places.removeRoute("Jog") eq(Places.progress.Jog, nil)
    Places.load() eq(Places.progress.Jog, nil, "and stays gone")
end)
test("review: saved journal, revisit and travel rows that make no sense are set aside", function()
    eq(Journal.accept({ t = "change", at = 10, since = 20, key = "k", x = 1, y = 1, added = {}, removed = {} }), nil, "a change before its visit")
    eq(Travel.accept({ t = "fuel", key = "Car", n = 3, mean = 1 / 0, m2 = 0 }), nil, "an infinite mean")
    eq(Travel.accept({ t = "fuel", key = "Car", n = 3, mean = 0.004, m2 = 0 }) ~= nil, true)
    eq(Revisit.accept({ t = "group", key = "g", s = -1, f = 0 }), nil)
end)
test("review: a journal entry for a container without a name of its own is named by its kind", function()
    Journal.reset()
    Journal.add({ key = "c", x = 1, y = 1, type = "crate" }, { at = 2, since = 1, added = {}, removed = {} }, 2, nil)
    eq(Journal.recent(1)[1].name, "crate")
    Journal.reset()
end)

-- Trips, not legs, are the samples (TEL-07) -------------------------------------------------------------------
test("the legs of one trip count once: their totals, as the log of the ratio", function()
    Travel.load({})
    -- Two legs: 100 s expected and 120 taken, 200 expected and 260 taken. The trip: 300 expected, 380 taken.
    Travel.addLeg(100, 120, "T1") Travel.addLeg(200, 260, "T1")
    eq(Travel.eta, nil, "nothing is a sample until the trip is over")
    local s = Travel.finishTrip()
    eq(s.n, 1, "two correlated legs are one piece of evidence") near(s.mean, math.log(380 / 300), 1e-12)
    eq(Travel.finishTrip(), nil, "and it counts once")
    -- A leg of another trip finishes the one before it, with the legs it had.
    Travel.addLeg(100, 110, "T2") Travel.addLeg(100, 130, "T3")
    eq(Travel.eta.n, 2) near(Travel.eta.mean, (math.log(380 / 300) + math.log(110 / 100)) / 2, 1e-12)
    eq(Travel.pending.trip, "T3")
    -- A leg with no trip is a trip of its own (and ends the one waiting), and a leg that is no reading is not added to any.
    Travel.addLeg(50, 60, nil) eq(Travel.eta.n, 4) eq(Travel.pending, nil)
    eq(Travel.addLeg(1, 1000, "T4"), nil, "a leg 1000 times longer than expected") eq(Travel.pending, nil)
    Travel.load({})
end)
test("an interval needs five trips, not five legs, and is from the trips' totals", function()
    Travel.load({})
    -- Four trips of three legs each (twelve legs) that all ran a fifth long.
    for trip = 1, 4 do for _ = 1, 3 do Travel.addLeg(100, 120, "T" .. trip) end end
    Travel.finishTrip()
    eq(Travel.eta.n, 4) eq(Travel.interval(300), nil, "four trips say nothing yet, however many legs")
    for _ = 1, 3 do Travel.addLeg(100, 120, "T5") end
    Travel.finishTrip()
    local lo, hi = Travel.interval(300)
    -- Each trip: 300 expected, 360 taken, log(1.2); the spread is held at a tenth at least; t(4) = 2.132; sqrt(1 + 1/5).
    local w = 2.132 * 0.1 * math.sqrt(1 + 1 / 5)
    near(lo, 300 * math.exp(math.log(1.2) - w), 1e-6) near(hi, 300 * math.exp(math.log(1.2) + w), 1e-6)
    Travel.load({})
end)
test("trips driven after an interval was shown are held against it, and it widens when they leave it too often", function()
    Travel.load({})
    Travel.eta = { n = 5, mean = 0, m2 = 0 }
    -- The interval for 100 s is 100 * exp(+-0.2335): 79.2 to 126.3. A trip of 100 is in it, one of 300 is not.
    Travel.commit(100, 100)
    eq(Travel.cover.n, 1) eq(Travel.cover.hit, 1)
    Travel.commit(100, 300)
    eq(Travel.cover.n, 2) eq(Travel.cover.hit, 1)
    eq(Travel.widening(), 1, "two trips are too few to judge by")
    -- Ten held-out trips of which six were inside: 0.9 / 0.6 = 1.5 times as wide.
    Travel.eta, Travel.cover = { n = 5, mean = 0, m2 = 0 }, { n = 10, hit = 6 }
    near(Travel.widening(), 1.5, 1e-12)
    local lo, hi = Travel.interval(100)
    local w = 2.132 * 0.1 * math.sqrt(1 + 1 / 5)
    near(lo, 100 * math.exp(-1.5 * w), 1e-9) near(hi, 100 * math.exp(1.5 * w), 1e-9)
    -- Eight in ten is as good as it is meant to be (nine in ten, not less than eight); two in ten is widened at most twofold.
    Travel.cover = { n = 10, hit = 8 } eq(Travel.widening(), 1)
    Travel.cover = { n = 10, hit = 2 } eq(Travel.widening(), 2)
    -- Only the latest forty are held: at the limit a new one makes room by fading the rest.
    Travel.eta, Travel.cover = { n = 5, mean = 0, m2 = 0 }, { n = 40, hit = 36 }
    Travel.commit(100, 300)
    eq(Travel.cover.n, 40) near(Travel.cover.hit, 36 * 39 / 40, 1e-9)
    Travel.load({})
end)
test("what was kept before trips were told apart from legs is kept, not used, and a trip being driven survives a restart", function()
    Travel.load({ { t = "eta", n = 7, mean = 0.1, m2 = 0.2 } })
    eq(Travel.eta, nil, "samples that were legs are not trips") eq(Travel.interval(100), nil)
    local rows = Travel.rows()
    local legacy = nil
    for _, r in ipairs(rows) do if r.t == "eta" then legacy = r end end
    eq(legacy.n, 7) eq(legacy.by, nil, "written back as it was")
    Travel.addLeg(100, 120, "T9") Travel.addLeg(100, 150, "T9")
    Travel.cover = { n = 9, hit = 7 }
    Travel.eta = { n = 6, mean = 0.2, m2 = 0.05 }
    Travel.load(Travel.rows())
    eq(Travel.pending.trip, "T9") eq(Travel.pending.legs, 2) eq(Travel.pending.a, 270) eq(Travel.eta.n, 6) eq(Travel.cover.hit, 7) eq(Travel.legacy.n, 7)
    eq(Travel.accept({ t = "pending", trip = "T", e = 0, a = 5, legs = 1 }), nil, "a trip that expected nothing") eq(Travel.accept({ t = "cover", n = 3, hit = 4 }), nil)
    eq(Travel.accept({ t = "eta", by = "legs", n = 3, mean = 0, m2 = 0 }), nil)
    Travel.load({})
end)

test("the widening of an interval is judged by the interval it widened, not by its own result", function()
    Travel.load({})
    -- Ten held-out trips, six inside: widened 1.5 times. A trip of 135 s against 100 s expected is outside the plain
    -- interval (100 * exp(0.2335) = 126.3 s) and inside the widened one (100 * exp(0.3503) = 141.95 s): it is a miss.
    Travel.eta, Travel.cover = { n = 5, mean = 0, m2 = 0 }, { n = 10, hit = 6 }
    local lo, hi = Travel.interval(100)
    near(hi, 141.95, 0.01) near(select(2, Travel.interval(100, true)), 126.3, 0.05)
    Travel.commit(100, 135)
    eq(Travel.cover.n, 11) eq(Travel.cover.hit, 6, "a miss of the plain interval, so the widening is not talked out of by itself")
    Travel.load({})
end)
test("a gap still going on is extended, and a gap row naming a container without its place is not read", function()
    Journal.reset()
    local g = Journal.gap({ why = "unsynced", since = 300, at = 305, key = "1,1,0:crate:0", x = 1, y = 1, z = 0 }, 305, nil)
    eq(Journal.gap({ why = "unsynced", since = 300, at = 400, key = "1,1,0:crate:0", x = 1, y = 1, z = 0 }, 400, nil), g)
    eq(g.at, 400, "the span runs to the latest time it could still not be seen") eq(#Journal.entries, 1)
    eq(Journal.accept({ t = "gap", at = 9, since = 1, why = "unsynced", key = "k" }), nil, "no place: not a gap of the whole world")
    eq(Journal.accept({ t = "gap", at = 9, since = 1, why = "unsynced", key = "k", x = 1, y = 1 }) ~= nil, true)
    eq(Journal.accept({ t = "gap", at = 9, since = 1, why = "away" }) ~= nil, true, "the whole world: no key")
    Journal.reset()
end)

-- Respawn interval hypotheses -------------------------------------------------------------------
local Hypotheses = require "KnoxAtlas/Hypotheses"
test("hypotheses: revisits narrow the interval to a range; beyond every candidate is something else, not the largest", function()
    local h = Hypotheses.new()
    eq(Hypotheses.range(h), nil, "no revisits, nothing to say")
    -- True interval two days: nothing new after a day, something new after three days.
    for _ = 1, 8 do Hypotheses.observe(h, 30, false) Hypotheses.observe(h, 80, true) end
    local r = Hypotheses.range(h, 0.8, 10)
    eq(r[1], 48) eq(r[2], 72, "two to three days")
    -- True interval past every candidate: nothing new even after six weeks.
    local g = Hypotheses.new()
    for _ = 1, 12 do Hypotheses.observe(g, 1000, false) end
    local none, why = Hypotheses.range(g, 0.8, 10)
    eq(none, nil) eq(why, "never", "no respawn fits best (0.95 a revisit against 0.5 for 30 days); the largest candidate is not offered")
    -- No respawn, revisits from 6 to 120 hours, nothing new: never beats every interval.
    local n = Hypotheses.new()
    for k = 1, 30 do Hypotheses.observe(n, 6 + (k % 20) * 6, false) end
    eq(select(2, Hypotheses.range(n, 0.8, 10)), "never")
    local sum = 0
    for _, w in ipairs(g.w) do sum = sum + w end
    near(sum, 1, 1e-9, "shares add up to one")
end)

test("review: a detour is compared with the route as it is from where the player is now", function()
    Roads.build({}) px, py = 0, 0
    Route.goTo({ name = "A", x = 500, y = 0 })
    Route.pause()
    px, py = 250, 0
    local got
    Route.preview(function() return Route.addStop({ name = "B", x = 375, y = 100 }, "best") end, function(p) got = p end)
    near(got.before, 250, 1e-6, "250 left, not the 500 planned from the start")
    near(got.length - got.before, math.sqrt(125 ^ 2 + 100 ^ 2) * 2 - 250, 1e-6, "the detour by straight lines")
end)
test("review: a route deleted and saved again under its name does not take up the old trip", function()
    files = {} Store.open(1) Places.load()
    Places.saveRoute("Run", { stops = { { id = 1, name = "Q1", x = 5, y = 5 } }, vias = {}, avoid = {} })
    Route.load(Places.findRoute("Run"))
    Route.plan.stops[1].done = true
    Places.removeRoute("Run")
    Places.saveRoute("Run", { stops = { { id = 1, name = "New", x = 9, y = 9 } }, vias = {}, avoid = {} })
    Places.keepProgress(Route.plan)
    eq(Places.progress.Run, nil, "the old trip is not the new route's")
end)
test("review: the time interval uses t for 11 degrees; a new rules generation can learn when groups are full", function()
    Travel.load({})
    for _ = 1, 12 do Travel.addLeg(100, 120) end
    local lo = Travel.interval(100)
    near(lo, 120 * math.exp(-1.796 * 0.1 * math.sqrt(1 + 1 / 12)), 1e-6)
    Revisit.reset()
    local saved = Revisit.MOST_GROUPS
    Revisit.MOST_GROUPS = 3
    for i = 1, 3 do Revisit.observe("old|sp|r" .. i .. "|1", "b" .. i, i * 24, true) end
    Revisit.observe("new|sp|kitchen|1", "z", 9999, true)
    eq(select(2, Revisit.estimate("new|sp|kitchen|1")), 1, "it learns; the smallest old group made room")
    Revisit.MOST_GROUPS = saved
    Revisit.reset()
    Travel.load({})
end)

test("explore seed 7: the way back stays last when it was reached and the order is shortened", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 300, y = 100 }) Route.addStop({ name = "B", x = 100, y = 100 }, "last") Route.addStop({ name = "C", x = 200, y = 100 }, "last")
    Route.setReturn(true)
    Route.setDone(stopNamed("Back"), true)
    Route.optimise()
    eq(Route.plan.stops[#Route.plan.stops].back, true, "still last")
    Route.reverse()
    eq(Route.plan.stops[#Route.plan.stops].back, true)
end)

test("explore seed 3: a saved route whose order held only because a stop was reached is put right on load", function()
    files = {} Store.open(1) Places.load()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    Route.setRule(stopNamed("B"), "after", stopNamed("A").id)
    Route.setDone(stopNamed("A"), true) Route.moveStop(stopNamed("B"), 1)
    eq(names(), "B,A", "allowed while A is reached")
    Places.saveRoute("Loop", Route.export())
    Route.load(Places.findRoute("Loop"))
    eq(Route.orderProblem(Route.plan.stops), nil, "the rule holds on the new trip") eq(names(), "A,B") eq(Route.lastRepair, 1)
end)

test("explore seed 11: two stops cannot each come after the other, even while one is reached", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    Route.setDone(stopNamed("B"), true)
    eq(Route.setRule(stopNamed("A"), "after", stopNamed("B").id), true, "allowed: B is reached")
    local ok, why = Route.setRule(stopNamed("B"), "after", stopNamed("A").id)
    eq(ok, false, "a loop is refused") eq(why, "after")
    Route.setReturn(true)
    ok = Route.setRule(stopNamed("A"), "after", stopNamed("Back").id) eq(ok, false, "nothing comes after the way back")
end)
test("review: the interval model counts a tick inside a gap shorter than the interval", function()
    local h = Hypotheses.new()
    -- Revisits every 30 hours under a 72-hour rule: 30/72 of them straddle a tick and half
    -- of those refill, about 1 in 4 (7 of 30 here). Worked by hand from the likelihoods,
    -- the shortest range holding 80% of the belief in intervals is 2 to 7 days.
    for k = 1, 30 do Hypotheses.observe(h, 30, k % 4 == 0) end
    local r = Hypotheses.range(h, 0.8, 10)
    eq(r and r[1], 48) eq(r and r[2], 168, "the real interval, 72, is inside")
end)

test("repairing a loaded order never moves a locked stop, and says when a rule is left broken", function()
    local A = { id = 1, name = "A" }
    local B = { id = 2, name = "B", after = 1 }
    local L = { id = 3, name = "L", locked = true }
    local stops = { B, L, A }
    local moves, kept = Route.repairOrder(stops)
    eq(moves, 0) eq(kept, false, "B would have to cross L") eq(stops[2], L, "L where it was")
    stops = { B, A, L }
    moves, kept = Route.repairOrder(stops)
    eq(moves, 1) eq(kept, true) eq(stops[1], A) eq(stops[3], L)
end)
test("renaming a saved route renames the trip being followed on it, for saving and undo", function()
    files = {} Store.open(1) Places.load()
    town2() px, py = 0, 100
    Places.saveRoute("Run", { stops = { { id = 1, name = "Q", x = 100, y = 100 }, { id = 2, name = "R", x = 200, y = 100 } }, vias = {}, avoid = {} })
    Route.load(Places.findRoute("Run"))
    Route.moveStop(Route.plan.stops[2], 1)
    Route.dirty = false
    Places.renameRoute("Run", "Jog")
    eq(Route.plan.name, "Jog") eq(Route.dirty, true, "saved with the new name")
    Route.undoLast()
    eq(Route.plan.name, "Jog", "undo keeps the name it has now")
end)

test("revisit pairs past the most kept: the first counted go first, never the window being counted", function()
    Revisit.reset()
    local saved = Revisit.MOST_SEEN
    Revisit.MOST_SEEN = 3
    Revisit.observe("g|sp|k|1", "a", 0, true) Revisit.observe("g|sp|k|1", "b", 24, true) Revisit.observe("g|sp|k|1", "c", 48, true)
    Revisit.observe("g|sp|k|1", "d", 72, true)
    eq(Revisit.seenCount, 3, "kept to the most") eq(Revisit.seen["a@0"], nil, "the first counted went") eq(Revisit.seen["d@3"], true)
    for _, b in ipairs({ "e", "f", "g" }) do Revisit.observe("g|sp|k|1", b, 72, true) end
    eq(Revisit.observe("g|sp|k|1", "e", 73, true), "correlated", "pairs of the window being counted are kept, past the most if need be")
    Revisit.MOST_SEEN = saved
    Revisit.reset()
end)

test("nothing is saved while saved places are still being read", function()
    files = {} Store.open(1) Places.load()
    Places.saveRoute("Jog", { stops = { { id = 1, name = "Q", x = 1, y = 1 } }, vias = {}, avoid = {} })
    local step = Places.loadJob()
    step() -- part way
    eq(Places.loading, true)
    Places.add("Mid-load", 5, 5, 0, "map_star")
    while not step() do end
    eq(Places.findRoute("Jog") ~= nil, true, "the route not yet read was not written over")
    eq(Places.loading, false)
end)
test("revisit pairs survive many windows past the most kept and read back", function()
    Revisit.reset()
    local saved = Revisit.MOST_SEEN
    Revisit.MOST_SEEN = 5
    for w = 0, 30 do Revisit.observe("g|sp|k|1", "b", w * 24, true) end
    eq(Revisit.seenCount, 5)
    local seen = 0
    for _, r in ipairs(Revisit.rows()) do if r.t == "seen" then seen = seen + 1 end end
    eq(seen, 5, "all kept pairs are written")
    Revisit.load(Revisit.rows())
    eq(Revisit.observe("g|sp|k|1", "b", 30 * 24, true), "correlated", "and read back")
    Revisit.MOST_SEEN = saved
    Revisit.reset()
end)

test("revisit pairs at the real limit: more than three times over, all kept pairs are saved and eviction keeps going", function()
    Revisit.reset()
    for k = 0, 6499 do Revisit.observe("g|sp|k|1", "b" .. (k % 50), math.floor(k / 50) * 24, true) end
    eq(Revisit.seenCount <= Revisit.MOST_SEEN + 50, true, "bounded")
    local seen = 0
    for _, r in ipairs(Revisit.rows()) do if r.t == "seen" then seen = seen + 1 end end
    eq(seen, Revisit.seenCount, "every kept pair is written")
    Revisit.reset()
end)

test("coordinates typed in any common way are read; anything else is not", function()
    local function c(text) return { Util.parseCoords(text) } end
    local r = c("10835, 10144") eq(r[1], 10835) eq(r[2], 10144) eq(r[3], nil)
    r = c("10835 10144 1") eq(r[3], 1, "a third number is the floor")
    r = c("x:10835 y:10144 z:-1") eq(r[1], 10835) eq(r[3], -1)
    r = c("(10835,10144)") eq(r[2], 10144)
    eq(Util.parseCoords("axe 2"), nil, "words are not coordinates")
    eq(Util.parseCoords("10835"), nil, "one number is not a point")
    eq(Util.parseCoords("10835, 10144, 1, 2"), nil)
    eq(Util.parseCoords("10835.5, 10144"), nil, "squares are whole numbers")
    eq(Util.parseCoords("200000, 1"), nil, "off any map")
    eq(Util.parseCoords("10835, 10144, 99"), nil, "no such floor")
    r = c("y:10144 x:10835 z:1") eq(r[1], 10835, "labels in any order") eq(r[2], 10144) eq(r[3], 1)
    eq(Util.parseCoords("x:1 x:2 y:3"), nil, "a label twice")
    eq(Util.parseCoords("10835,10144--1"), nil, "a stray minus")
    eq(Util.parseCoords("10835 10144 1-2"), nil)
end)

-- Filters by clicking ---------------------------------------------------------------------------
test("clicked edits say what typing would: leave out, either, add, all in one place, and back", function()
    local tree = Query.parse("hammer cat:tool")
    eq(Query.print(Query.negate(tree, 2)), "hammer -cat:tool")
    eq(Query.print(Query.negate(Query.negate(tree, 2), 2)), "hammer cat:tool", "and back")
    eq(Query.print(Query.orPrevious(tree, 2)), "hammer | cat:tool")
    eq(Query.print(Query.splitOr(Query.orPrevious(tree, 2), 1)), "hammer cat:tool")
    eq(Query.print(Query.add(tree, "age<48")), "hammer cat:tool age<48")
    eq(Query.add(tree, "cat:"), nil, "what does not read as a filter is not added")
    eq(Query.print(Query.allOf(tree, "building")), "ALL_OF(hammer, cat:tool) WITHIN building")
    eq(Query.print(Query.unAllOf(Query.allOf(tree, "building"))), "hammer cat:tool")
    eq(Query.allOf(Query.parse("hammer"), "building"), nil, "one condition is not all of several")
    eq(Query.print(Query.without(Query.parse("axe"), 1)), "", "the last one removed leaves an empty search")
    eq(#Query.parts(tree), 2) eq(Query.parts(tree)[1].text, "hammer")
end)
test("every choice in the + Filter menu adds a filter the search reads", function()
    -- The menu module loads Theme, which asks the game for fonts.
    UIFont = UIFont or { Small = 1, Medium = 2, Large = 3 }
    getTextManager = getTextManager or function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * 7 end } end
    getText = getText or function(k) return k end
    -- Loading the menu loads Game, which sets the game's own Route.env and Trip.env; the
    -- tests' ones are put back.
    local routeEnv, tripEnv = Route.env, Trip.env
    local FilterMenu = require "KnoxAtlas/ui/FilterMenu"
    Route.env, Trip.env = routeEnv, tripEnv
    local tree = Query.parse("axe")
    local job = { facets = { cat = { tool = 3, weapon = 1 }, mod = { base = 4 } }, labels = { tool = "Tools" } }
    local applied, current = {}, nil
    -- Every prompt answered with a sample: two numbers for a range, else "5".
    local Ask = require "KnoxAtlas/ui/Ask"
    local realText = Ask.text
    Ask.text = function(_, _, _, fn) fn(string.find(current, "Between") and "1 to 5" or "5") end
    local Game = require "KnoxAtlas/Game"
    local realTell, told = Game.tell, 0
    Game.tell = function() told = told + 1 end
    local rows = FilterMenu.add(tree, job, function(t2) applied[#applied + 1] = Query.print(t2) end)
    local function run(rs)
        for _, r in ipairs(rs) do
            local ok = (not r.when) or r.when()
            if ok and r.children then run(r.children())
            elseif ok and r.run and not string.find(r.id, "allof") then
                current = r.id
                r.run()
            end
        end
    end
    run(rows)
    Ask.text, Game.tell = realText, realTell
    eq(told, 0, "no choice was refused")
    eq(#applied > 60, true, "every choice ran, typed ones too")
    local seenText = {}
    for _, text in ipairs(applied) do seenText[text] = true end
    eq(seenText["axe (age>=1 age<=5)"], true, "a range is one group") eq(seenText["axe /5/"], true) eq(seenText["axe in:5"], true)
    for _, text in ipairs(applied) do
        local parsed, why = Query.parse(text)
        eq(parsed ~= nil, true, text .. " " .. tostring(why))
    end
    local found = {}
    for _, text in ipairs(applied) do found[text] = true end
    eq(found["axe cat:tool"], true) eq(found["axe age<24"], true) eq(found["axe weight>10"], true) eq(found["axe seen>=2"], true)
    eq(found["axe kind:listed"], true) eq(found["axe cat:?"], true) eq(found["axe has:weight"], true) eq(found["axe is:seen"], true)
end)

test("menu values are one condition each, whatever they hold; a second kind widens", function()
    local FilterMenu = require "KnoxAtlas/ui/FilterMenu"
    local function one(text) local tree = Query.parse(text) return tree and tree.op == "has" end
    eq(one(FilterMenu.term("folder", "Base (north)")), true, "brackets stay inside the value")
    eq(one(FilterMenu.term("folder", "my_stuff")), true)
    eq(Query.parse(FilterMenu.term("folder", "my_stuff")).values[1], "my_stuff", "an underscore of its own is kept")
    eq(one(FilterMenu.term("source", "Alpha,Atlas")), true, "a comma does not make a list")
    local record = { field = function(f) if f == "folder" then return "base (north)" end return false end }
    eq((Query.eval(Query.parse(FilterMenu.term("folder", "Base (north)")), record)), true, "and it matches the folder")
    eq(Query.print(Query.toggle(Query.parse("axe kind:item"), "kind", "place")), "axe kind:item,place")
    local t2 = Query.parse("axe NOT \"baseball bat\"")
    eq(t2 ~= nil, true) eq(Query.print(t2), 'axe NOT "baseball bat"', "a phrase is left out whole")
end)

-- Remaining features, batch 2 ---------------------------------------------------------------
test("a stop on a floor is reached only on that floor; reaching it without its chosen road is said", function()
    town2() px, py = 100, 10
    local stop = Route.goTo({ name = "Upstairs", x = 300, y = 10, z = 2 })
    Trip.update(300, 10, 0)
    eq(Route.plan.stops[1].done, nil, "the right spot on the wrong floor is not arrival")
    Trip.update(300, 10, 2)
    eq(Route.plan.stops[1].done, true)
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Route.start()
    Trip.update(300, 10, nil)
    eq(Route.plan.stops[1].done, true) eq(Route.plan.stops[1].withoutRoad, true, "Main St was never driven")
end)
test("planned stays add to the time, and are checked when saved", function()
    town2() px, py = 0, 100
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    Route.setRule(stopNamed("A"), "dwell", 15) Route.setRule(stopNamed("B"), "dwell", 30)
    eq(Route.dwellSeconds(), 45 * 60)
    Route.setDone(stopNamed("A"), true)
    eq(Route.dwellSeconds(), 30 * 60, "stays at stops reached are over")
    eq(Places.aRoute({ stops = { { id = 1, name = "A", x = 1, y = 1, dwell = 0 } } }), nil, "a stay of nothing is not a stay")
end)
test("a plan replaced or cleared can be taken back from recent plans", function()
    town2() px, py = 0, 100
    Route.clear()
    Route.drafts = {}
    Route.goTo({ name = "First", x = 100, y = 100 })
    Route.goTo({ name = "Second", x = 200, y = 100 })
    eq(#Route.drafts, 1) eq(Route.drafts[1].stops[1].name, "First")
    Route.clear()
    eq(#Route.drafts, 2) eq(Route.drafts[1].stops[1].name, "Second", "newest first")
    eq(Route.restoreDraft(2), true) eq(Route.plan.stops[1].name, "First")
    for k = 1, 10 do Route.goTo({ name = "p" .. k, x = k, y = 1 }) end
    eq(#Route.drafts, Route.DRAFTS, "only the last few")
end)
test("revisit forecasts are scored in fifths, with what was found in each", function()
    Revisit.reset()
    local key = "g|sp|kitchen|2"
    for i = 1, 40 do Revisit.observe(key, "b" .. i, i * 24, i % 4 ~= 0) end
    local r = Revisit.reliability(key)
    eq(r.n, 40) eq(#r.bins > 0, true)
    local total = 0
    for _, b in ipairs(r.bins) do total = total + b.n eq(b.forecast >= b.from and b.forecast <= b.to, true, "each forecast falls in its fifth") end
    eq(total, 40, "every outcome is in one fifth")
    Revisit.load(Revisit.rows())
    eq(Revisit.reliability(key).n, 40, "kept")
    Revisit.reset()
end)
test("floor is a field: a saved place on a floor is found by it", function()
    files = {} Store.open(1) Places.load()
    Places.add("Attic", 5, 5, 2, "map_star") Places.add("Porch", 6, 6, 0, "map_star")
    local rows = Search.run("kind:saved floor=2", 0, 0, 10, {}) eq(#rows, 1) eq(rows[1].title, "Attic")
    rows = Search.run("kind:saved floor<1", 0, 0, 10, {}) eq(#rows, 1) eq(rows[1].title, "Porch")
end)
test("forgetting a source drops it and the choices about it", function()
    loadPacks({ A = { manifestLine("alpha", "up-a", 1), '{"id":"1","name":"A","x":1,"y":1}', '{"end":1}' } }, {}, { { id = "alpha" } })
    Packs.prefer("alpha", "name")
    Packs.forget("alpha")
    eq(Packs.providers.alpha, nil) eq(#Packs.list, 0) eq(#Packs.settings.first.name, 0) eq(#(Packs.known or {}), 0)
    Packs.reset()
end)

test("second review: values, patterns and numbers read back exactly as they were built", function()
    local FilterMenu = require "KnoxAtlas/ui/FilterMenu"
    local function back(text) local t1 = Query.parse(text) return t1 and Query.print(Query.parse(Query.print(t1))) end
    local q = Query.parse(FilterMenu.term("name", "?"))
    eq(q.op, "has", "a value of ? is a value, not 'unknown'") eq(Query.parse(Query.print(q)).op, "has")
    eq(Query.parse(Query.print(Query.parse(FilterMenu.term("name", ":foo")))).values[1], ":foo")
    eq(Query.parse("weight:,,"), nil, "an empty list is unfinished, not an error")
    eq(Query.parse("/" .. FilterMenu.pattern([[a\\/,b]]) .. "/").op, "regex", "two backslashes then a slash: the slash is escaped")
    eq(Query.parse("/" .. FilterMenu.pattern([[a\/b]]) .. "/").op, "regex")
    local tiny = Query.parse("weight=0.00000000001")
    eq(tiny ~= nil, true) eq(Query.parse(Query.print(tiny)).value, tiny.value, "a tiny number reads back the same")
    local big = Query.parse("count=123456789012345678901")
    eq(Query.parse(Query.print(big)).value, big.value, "and a huge one")
    eq(back('name:a,"b"'), 'name:a,b', "a quoted value in a list stands for itself")
    local g = Query.addGroup(Query.parse(""), "weight>=1 weight<=5")
    eq(#Query.parts(g), 1, "a range added to an empty search is one chip")
    eq(Util.parseCoords("10835,10144][1"), nil, "stray brackets")
    local r = { Util.parseCoords("(10835, 10144)") } eq(r[1], 10835, "one pair around the whole is fine")
end)

test("third review: quoted lists stay one filter; ranges read dashes; ranges and groups can be changed back", function()
    local FilterMenu = require "KnoxAtlas/ui/FilterMenu"
    -- Mod ids with an underscore: picking two and then the first again leaves the second only.
    local q = Query.toggle(Query.parse(""), "mod", "brita_2")
    q = Query.parse(Query.print(Query.toggle(q, "mod", "authenticz")))
    eq(Query.print(q), 'mod:"brita_2",authenticz', "one filter with two values")
    eq(Query.hasFilter(q, "mod", "brita_2"), true, "the first is still ticked")
    eq(Query.print(Query.toggle(q, "mod", "brita_2")), "mod:authenticz", "clicking it again takes it away")
    eq(Query.parse('mod:"a,b",c').values[1], "a,b", "a comma inside quotes is part of the value")
    eq(#Query.parse('mod:"a,b",c').values, 2)
    eq(Query.parse('mod:"a" x').op, "and", "a quoted value then a word")
    eq(Query.parse('mod:"a",'), nil, "a list ending in a comma is unfinished")
    eq(Query.print(Query.parse('cat:a"b')), 'cat:a"b', "a quote inside a plain value stays")
    -- Ranges: a dash is a separator; a unit written once counts for both ends.
    eq(FilterMenu.rangeText("weight", "1-5"), "weight>=1 weight<=5")
    eq(FilterMenu.rangeText("weight", "5 to 1"), "weight>=1 weight<=5", "smaller end first")
    eq(FilterMenu.rangeText("age", "1d-12"), "age>=1d age<=12d", "a unit written once is the unit of both ends")
    eq(FilterMenu.rangeText("age", "30h-1d"), "age>=1d age<=30h", "30 hours is more than 1 day: smaller first")
    eq(FilterMenu.rangeText("age", "2-5d"), "age>=2d age<=5d")
    eq(FilterMenu.rangeText("weight", "2-5kg"), "weight>=2kg weight<=5kg")
    eq(FilterMenu.rangeText("weight", "1--5"), nil, "two dashes are not a range")
    eq(FilterMenu.rangeText("weight", "1 5 9"), nil)
    eq(FilterMenu.rangeText("weight", "a to b"), nil)
    -- A range chip offers to change the range; a group chip offers to take it apart.
    local Ask = require "KnoxAtlas/ui/Ask"
    local saved = Ask.text
    Ask.text = function(_, _, _, cb) cb("3-7") end
    local tree = Query.addGroup(Query.parse("axe"), "weight>=1 weight<=5")
    local out
    local rows = FilterMenu.part(tree, Query.parts(tree)[2], function(t2) out = Query.print(t2) end)
    local function find(id) for _, r in ipairs(rows) do if r.id == id then return r end end end
    find("changeRange").run()
    eq(out, "axe (weight>=3 weight<=7)", "the range replaced in its place")
    find("ungroup").run()
    eq(out, "axe weight>=1 weight<=5", "taken apart into its conditions")
    Ask.text = saved
    eq(Query.replace(Query.parse("axe saw"), 1, "ALL_OF(a, b) WITHIN building"), nil, "ALL_OF cannot replace one part")
end)

test("best order is worked out in steps and previewed only if the route did not change", function()
    Route.clear()
    px, py = 0, 0
    -- On a line east of the player, listed out of order: the shortest order is by distance.
    local xs = { 50, 10, 90, 30, 70, 20, 80, 40, 60, 100 }
    local stops = {}
    for k, x in ipairs(xs) do stops[k] = { name = "s" .. x, x = x, y = 0 } end
    Route.addMany(stops, true)
    local step, out = Route.orderJob(Route.plan.stops, { x = 0, y = 0 })
    local steps = 1
    while not step() do steps = steps + 1 end
    local got = {}
    for k, s in ipairs(out.order) do got[k] = s.name end
    eq(table.concat(got, ","), "s10,s20,s30,s40,s50,s60,s70,s80,s90,s100")
    eq(out.after, 100, "100 m out along the line") eq(steps > 1, true, "more than one step")
    -- 100 stops: no step compares more pairs than allowed.
    local many = {}
    for k = 1, 100 do many[k] = { name = "m" .. k, x = (k * 37) % 101, y = (k * 53) % 97 } end
    Route.addMany(many, true)
    local calls, most, count = 0, 0, 0
    local real = math.sqrt
    math.sqrt = function(v) count = count + 1 return real(v) end
    local step2 = Route.orderJob(Route.plan.stops, { x = 0, y = 0 })
    local finished = false
    while not finished do
        count = 0
        finished = step2()
        calls = calls + 1
        if count > most then most = count end
    end
    math.sqrt = real
    -- Each pair compared asks for at most four new distances.
    eq(most <= 4 * Route.ORDER_PAIRS + 100, true, "bounded step: " .. most) eq(calls > 10, true)
    -- Already in order: nothing shorter.
    Route.addMany({ { name = "a", x = 10, y = 0 }, { name = "b", x = 20, y = 0 }, { name = "c", x = 30, y = 0 } }, true)
    local s3, o3 = Route.orderJob(Route.plan.stops, { x = 0, y = 0 })
    while not s3() do end
    eq(o3.why, "same") eq(o3.order, nil)
    -- In the background: the route changed before the job ended, so nothing is shown.
    Route.addMany(stops, true)
    local pending, finish
    Route.env.background = function(st, fin) pending, finish = st, fin end
    local got2, why2 = "none", nil
    Route.previewOrder(function(p, why) got2, why2 = p, why end)
    Route.setReturn(true)
    while not pending() do end
    finish()
    eq(got2, nil) eq(why2, "changed")
    -- Unchanged: the preview comes, and the route is not touched until it is applied.
    Route.setReturn(false)
    local before = Route.plan.stops[1].name
    got2 = "none"
    Route.previewOrder(function(p, why) got2, why2 = p, why end)
    -- Two jobs: the order, then the preview's legs.
    for _ = 1, 2 do
        if got2 == "none" then while not pending() do end finish() end
    end
    Route.env.background = nil
    eq(type(got2), "table") eq(Route.plan.stops[1].name, before, "a preview changes nothing")
    eq(Route.apply(got2), true) eq(Route.plan.stops[1].name, "s10")
    Route.clear()
end)

-- Fourth review (Claude and GPT) -----------------------------------------------------------
test("fourth review: the ground floor is a floor; a floor not known is any floor", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Ground", x = 300, y = 10, z = 0 }) Route.start()
    Trip.update(300, 10, 2)
    eq(Route.plan.stops[1].done, nil, "upstairs is not the ground floor")
    Trip.update(300, 10, 0)
    eq(Route.plan.stops[1].done, true)
    Route.goTo({ name = "Anywhere", x = 300, y = 10 }) Route.start()
    Trip.update(300, 10, 2)
    eq(Route.plan.stops[1].done, true, "no floor known: reached on any")
end)
test("fourth review: driving the chosen road to a stop just past its end is driving it", function()
    town2() px, py = 100, 10 now = 0
    Route.goTo({ name = "End", x = 300, y = 110 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Route.start()
    Route.calculate("test")
    for _, p in ipairs({ { 100, 60 }, { 100, 99 }, { 130, 100 }, { 160, 100 }, { 190, 100 }, { 220, 100 }, { 250, 100 }, { 280, 100 }, { 289, 100 } }) do
        now = now + 1000 px, py = p[1], p[2] Trip.update(px, py, 0)
    end
    eq(Route.plan.stops[1].done, true, "reached at (289, 100), 14.9 tiles away")
    eq(Route.plan.vias[1].passed, true) eq(Route.plan.stops[1].withoutRoad, nil)
end)
test("fourth review: 'reached without its road' belongs to one trip", function()
    town2() px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Route.start()
    Trip.update(300, 10, nil)
    eq(Route.plan.stops[1].withoutRoad, true)
    local saved = Places.template(Route.export())
    eq(saved.stops[1].withoutRoad, nil, "not in a saved route")
    Route.start()
    eq(Route.plan.stops[1].done, nil) eq(Route.plan.stops[1].withoutRoad, nil, "a new trip starts clean")
end)
test("fourth review: recent plans keep a plan once, and come back as they were", function()
    town2() px, py = 0, 100
    Route.clear() Route.drafts = {}
    Route.goTo({ name = "A", x = 100, y = 100 })
    Route.goTo({ name = "B", x = 200, y = 100 })
    Route.undoLast()
    eq(Route.plan.stops[1].name, "A")
    Route.goTo({ name = "B", x = 200, y = 100 })
    local count = 0
    for _, d in ipairs(Route.drafts) do if d.stops[1].name == "A" then count = count + 1 end end
    eq(count, 1, "A once, after go to, undo and go to again")
    Route.goTo({ name = "C", x = 300, y = 100 }) Route.addStop({ name = "D", x = 350, y = 100 }, "last")
    Route.setDone(stopNamed("C"), true)
    Route.clear()
    eq(Route.drafts[1].stops[1].name, "C")
    eq(Route.restoreDraft(1), true)
    eq(Route.plan.stops[1].name, "C") eq(Route.plan.stops[1].done, true, "a reached stop stays reached")
    -- Kept as a file of their own, a line per draft and per stop, each draft put together
    -- and checked like a saved route.
    local before, names = #Route.drafts, {}
    for i, d in ipairs(Route.drafts) do names[i] = #d.stops .. ":" .. d.stops[1].name end
    local rows = Route.Drafts.rows()
    local back = {}
    for _, r in ipairs(rows) do back[#back + 1] = Route.Drafts.accept(r) end
    eq(#back, #rows) eq(Route.Drafts.accept({ stops = "nonsense" }), nil)
    eq(#rows > before, true, "a stop a line")
    Route.Drafts.load(back) eq(#Route.drafts, before)
    for i, d in ipairs(Route.drafts) do eq(#d.stops .. ":" .. d.stops[1].name, names[i]) end
    -- A draft whose stops do not read as a route is left out, not loaded half.
    Route.Drafts.load({ { t = "draft", i = 1, plan = {} }, { t = "stop", i = 1, s = { name = "x" } } })
    eq(#Route.drafts, 0)
    Route.clear() Route.drafts = {}
end)
test("fourth review: a range on its own stays a range; ranges with signs and dots; numbers that read back", function()
    local FilterMenu = require "KnoxAtlas/ui/FilterMenu"
    local alone = Query.parse(Query.print(Query.addGroup(Query.parse(""), "weight>=1 weight<=5")))
    eq(#Query.parts(alone), 1, "one chip after printing and reading back")
    local rows = FilterMenu.part(alone, Query.parts(alone)[1], function() end)
    local ids = {}
    for _, r in ipairs(rows) do ids[r.id] = true end
    eq(ids.changeRange, true) eq(ids.ungroup, true)
    eq(Query.print(alone), "(weight>=1 weight<=5)")
    eq(FilterMenu.rangeText("floor", "1 to -1"), "floor>=-1 floor<=1", "a basement is below zero")
    eq(FilterMenu.rangeText("floor", "-2 to 0"), "floor>=-2 floor<=0")
    eq(FilterMenu.rangeText("floor", "1-3"), "floor>=1 floor<=3", "a dash between numbers is still a separator")
    eq(FilterMenu.rangeText("weight", "1..5"), "weight>=1 weight<=5")
    eq(FilterMenu.rangeText("weight", "1 to -1"), nil, "a weight is never below zero: two dashes or a sign is refused")
    eq(Query.parse("weight=1e999"), nil, "too big to compare with")
    eq(FilterMenu.term("cat", ""), nil) eq(FilterMenu.term("cat", '""'), nil)
    eq(Util.parseCoords("(10835,10144]"), nil, "brackets that do not match")
    eq(Util.parseCoords("[10835, 10144]"), 10835)
end)

test("fifth review: distinct plans stay distinct; a preview made stale while its legs are worked out is dropped; a route holds 100 stops", function()
    town2() px, py = 0, 100
    Route.clear() Route.drafts = {}
    Route.goTo({ name = "A", x = 100, y = 100 }) Route.addStop({ name = "B", x = 200, y = 100 }, "last")
    Route.keepDraft(Route.plan, "test")
    Route.setRule(stopNamed("A"), "approach", { x = 110, y = 100 })
    Route.keepDraft(Route.plan, "test")
    eq(#Route.drafts, 2, "a changed place to leave the vehicle is another plan")
    Route.keepDraft(Route.plan, "test")
    eq(#Route.drafts, 2, "the same plan again is kept once")
    -- The order is worked out, then the route changes while the preview's legs are.
    local xs = { 50, 10, 90, 30, 70 }
    local stops = {}
    for k, x in ipairs(xs) do stops[k] = { name = "s" .. x, x = x, y = 0 } end
    Route.addMany(stops, true)
    local pending, finish
    Route.env.background = function(st, fin) pending, finish = st, fin end
    local got, why = "none", nil
    Route.previewOrder(function(p, w) got, why = p, w end)
    while not pending() do end
    finish()
    Route.setReturn(true)
    while not pending() do end
    finish()
    Route.env.background = nil
    eq(got, nil) eq(why, "changed")
    Route.setReturn(false)
    local many = {}
    for k = 1, 100 do many[k] = { name = "m" .. k, x = k, y = 0 } end
    Route.addMany(many, true)
    local ok, full = Route.addStop({ name = "one more", x = 5, y = 5 }, "last")
    eq(ok, false) eq(full, "full") eq(#Route.plan.stops, 100)
    -- A thousand stops: the nearest-first part looks at a bounded number of stops a step.
    local big = {}
    for k = 1, 1000 do big[k] = { id = k, name = "b" .. k, x = (k * 37) % 1009, y = (k * 53) % 997 } end
    local real, count, most = math.sqrt, 0, 0
    math.sqrt = function(v) count = count + 1 return real(v) end
    local step = Route.orderJob(big, { x = 0, y = 0 })
    for _ = 1, 50 do count = 0 step() if count > most then most = count end end
    math.sqrt = real
    eq(most <= 4 * Route.ORDER_PAIRS, true, "bounded: " .. most)
    Route.clear() Route.drafts = {}
end)
test("fifth review: signs after a dash, numbers too long to be numbers, one pair of brackets", function()
    local FilterMenu = require "KnoxAtlas/ui/FilterMenu"
    eq(FilterMenu.rangeText("floor", "-2--1"), "floor>=-2 floor<=-1")
    eq(FilterMenu.rangeText("weight", "1--5"), nil)
    eq(Query.parse("weight=" .. string.rep("9", 309)), nil, "infinity is not a weight")
    eq(Util.parseCoords("([10835,10144])"), nil, "brackets inside brackets")
end)

test("sixth review: coming from beside the road is not driving it; old plans' floor 0; the newest preview wins; blank phrases", function()
    town2() px, py = 100, 10 now = 0
    Route.goTo({ name = "End", x = 300, y = 110 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Route.start() Route.calculate("test")
    for _, p in ipairs({ { 292, 135 }, { 292, 116 } }) do now = now + 1000 px, py = p[1], p[2] Trip.update(px, py, 0) end
    eq(Route.plan.stops[1].done, true) eq(Route.plan.vias[1].passed, nil, "came from the south, off any road")
    eq(Route.plan.stops[1].withoutRoad, true)
    local old = Places.aRoute({ name = "Old", stops = { { id = 1, name = "a", x = 1, y = 1, z = 0 }, { id = 2, name = "b", x = 2, y = 2, z = 2 } } })
    eq(old.stops[1].z, nil, "an old plan's 0 was the default for not known") eq(old.stops[2].z, 2)
    local new = Places.aRoute({ name = "New", floorsKnown = true, stops = { { id = 1, name = "a", x = 1, y = 1, z = 0 } } })
    eq(new.stops[1].z, 0, "a plan made since: 0 is the ground floor")
    -- Shorter order asked for, then Reverse: the order's preview is dropped, Reverse is shown.
    local xs = { 50, 10, 90, 30, 70 }
    local stops = {}
    for k, x in ipairs(xs) do stops[k] = { name = "s" .. x, x = x, y = 0 } end
    Route.addMany(stops, true)
    local jobs = {}
    Route.env.background = function(st, fin) jobs[#jobs + 1] = { st, fin } end
    local orderGot, orderWhy, revGot = "none", nil, "none"
    Route.previewOrder(function(p, w) orderGot, orderWhy = p, w end)
    Route.preview(Route.reverse, function(p) revGot = p end)
    local function run(j) while not j[1]() do end j[2]() end
    run(jobs[2]) run(jobs[1])
    if jobs[3] then run(jobs[3]) end
    Route.env.background = nil
    eq(type(revGot), "table", "the newer question is answered") eq(orderGot, nil) eq(orderWhy, "superseded")
    local FilterMenu = require "KnoxAtlas/ui/FilterMenu"
    eq(FilterMenu.rangeText("floor", "-3--1"), "floor>=-3 floor<=-1")
    eq(FilterMenu.rangeText("floor", "2--1"), "floor>=-1 floor<=2")
    local Ask = require "KnoxAtlas/ui/Ask"
    local saved, Game, told = Ask.text, require "KnoxAtlas/Game", {}
    local savedTell = Game.tell
    Game.tell = function(k) told[#told + 1] = k end
    Ask.text = function(_, _, _, cb) cb("   ") end
    local applied = 0
    local rows = FilterMenu.add(Query.parse("axe"), { facets = {}, labels = {} }, function() applied = applied + 1 end)
    for _, r in ipairs(rows) do
        if r.id == "words" then for _, c in ipairs(r.children()) do if c.id == "exact" or c.id == "leaveOut" or c.id == "word" then c.run() end end end
    end
    Ask.text, Game.tell = saved, savedTell
    eq(applied, 0, "nothing but spaces is not a phrase") eq(told[1], "filterBad", "and the player is told")
    Route.clear()
end)

test("noticed: a whole query in brackets keeps its kind and filters for menus and search", function()
    local q = Query.parse("(kind:item axe)")
    eq(#Query.kinds(q), 1) eq(table.concat(Query.kinds(q)[1], ","), "item", "the search still looks at items only")
    eq(Query.hasFilter(q, "kind", "item"), true, "and the menu shows it ticked")
    eq(Query.print(Query.toggle(q, "kind", "place")), "(kind:item,place axe)", "another kind widens it where it is")
    eq(Query.print(Query.toggle(q, "kind", "item")), "(axe)", "clicking it again takes it out of the group")
    eq(#Query.kinds(Query.parse("kind:item (kind:item,place axe)")), 2, "both conditions must hold")
    eq(Query.kinds(Query.parse("kind:item | axe")), nil, "an either does not restrict the kind")
    -- Through a real search: values match as parts of the kind, as when a result is judged.
    index()
    local found = titles("(kind:item kind:it) hammer")
    eq(found[1], "Hammer", "kind:it is items too")
    eq(#titles("(kind:item hammer)"), #titles("kind:item hammer"), "brackets around the whole change nothing")
    eq(#titles("kind:item kind:place hammer"), 0, "nothing is both an item and a place")
    eq(Query.hasFilter(Query.parse("NOT (kind:item axe)"), "kind", "item"), false, "left out is not asked for")
end)
test("noticed: undoing a restored draft keeps the draft; applying a preview keeps roads driven meanwhile", function()
    town2() px, py = 0, 100
    Route.clear() Route.drafts = {}
    Route.goTo({ name = "A", x = 100, y = 100 })
    Route.goTo({ name = "B", x = 200, y = 100 })
    eq(Route.drafts[1].stops[1].name, "A")
    Route.restoreDraft(1)
    eq(Route.plan.stops[1].name, "A")
    Route.undoLast()
    eq(Route.plan.stops[1].name, "B")
    local kept = false
    for _, d in ipairs(Route.drafts) do if d.stops[1].name == "A" then kept = true end end
    eq(kept, true, "A is still a recent plan after the undo")
    -- A road ticked off while a preview is worked out stays ticked off once it is applied.
    px, py = 100, 10
    Route.goTo({ name = "Goal", x = 300, y = 10 }) Route.addStop({ name = "Two", x = 300, y = 60 }, "last")
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    local pending, finish
    Route.env.background = function(st, fin) pending, finish = st, fin end
    local got
    Route.preview(Route.reverse, function(p) got = p end)
    Route.plan.vias[1].passed = true
    while not pending() do end
    finish()
    Route.env.background = nil
    eq(type(got), "table") eq(Route.apply(got), true)
    eq(Route.plan.vias[1].passed, true, "driven before the preview was applied")
    Route.clear() Route.drafts = {}
end)

test("noticed, review: a preview's reused legs tick off the plan's roads; the oldest draft restored survives an undo; off-screen lines do not thin the dashes", function()
    town2() px, py = 100, 10 now = 0
    Route.clear() Route.drafts = {}
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Route.calculate("test")
    local pending, finish
    Route.env.background = function(st, fin) pending, finish = st, fin end
    local got
    Route.preview(function() return Route.addStop({ name = "Later", x = 10, y = 100 }, "last") end, function(p) got = p end)
    while not pending() do end
    finish()
    Route.env.background = nil
    eq(Route.apply(got), true)
    local leg = Route.legs[1]
    eq(leg.vias and leg.vias[1], Route.plan.vias[1], "the reused leg's road is the plan's own")
    -- Five drafts and a plan of its own: the fifth restored, then undone, is still a draft.
    Route.clear() Route.drafts = {}
    for k = 1, 6 do Route.goTo({ name = "P" .. k, x = k * 10, y = 100 }) end
    eq(#Route.drafts, 5) eq(Route.drafts[5].stops[1].name, "P1")
    Route.restoreDraft(5)
    eq(Route.plan.stops[1].name, "P1")
    Route.undoLast()
    local kept = false
    for _, d in ipairs(Route.drafts) do if d.stops[1].name == "P1" then kept = true end end
    eq(kept, true, "P1 is still a recent plan")
    Route.clear() Route.drafts = {}
end)

test("noticed, second review: restoring a draft loses none, undo and redo move it back and forth; a road driven after a preview is applied is ticked off", function()
    town2() px, py = 0, 100
    Route.clear() Route.drafts = {}
    for k = 1, 6 do Route.goTo({ name = "P" .. k, x = k * 10, y = 100 }) end
    local function names()
        local out = {}
        for i, d in ipairs(Route.drafts) do out[i] = d.stops[1].name end
        return table.concat(out, ",")
    end
    eq(names(), "P5,P4,P3,P2,P1")
    local at
    for i, d in ipairs(Route.drafts) do if d.stops[1].name == "P3" then at = i end end
    Route.restoreDraft(at)
    eq(Route.plan.stops[1].name, "P3") eq(names(), "P6,P5,P4,P2,P1", "none lost, and the plan on show is not listed")
    Route.undoLast()
    eq(Route.plan.stops[1].name, "P6") eq(names(), "P5,P4,P3,P2,P1", "the list exactly as before the restore")
    Route.redoLast()
    eq(Route.plan.stops[1].name, "P3") eq(names(), "P6,P5,P4,P2,P1")
    -- Drive the chosen road after a detour preview was applied.
    Route.clear() Route.drafts = {}
    px, py = 100, 10 now = 0
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "use")
    Route.start() Route.calculate("test")
    local pending, finish
    Route.env.background = function(st, fin) pending, finish = st, fin end
    local got
    Route.preview(function() return Route.addStop({ name = "Later", x = 10, y = 100 }, "last") end, function(p) got = p end)
    while not pending() do end
    finish()
    Route.env.background = nil
    eq(Route.apply(got), true)
    for _, p in ipairs({ { 100, 60 }, { 100, 99 }, { 200, 100 }, { 298, 100 }, { 300, 90 }, { 300, 12 } }) do now = now + 1000 px, py = p[1], p[2] Trip.update(px, py, 0) end
    eq(stopNamed("Goal").done, true) eq(Route.plan.vias[1].passed, true) eq(stopNamed("Goal").withoutRoad, nil)
    Route.clear() Route.drafts = {}
end)

test("noticed, third review: restores undone one after another; dashes kept to a budget for the view on show, off-screen lines not counted, none past the end", function()
    town2() px, py = 0, 100
    Route.clear() Route.drafts = {} Route.resetUndo()
    for k = 1, 6 do Route.goTo({ name = "P" .. k, x = k * 10, y = 100 }) end
    local function names()
        local out = {}
        for i, d in ipairs(Route.drafts) do out[i] = d.stops[1].name end
        return table.concat(out, ",")
    end
    local function restore(name) for i, d in ipairs(Route.drafts) do if d.stops[1].name == name then return Route.restoreDraft(i) end end end
    restore("P5") restore("P4")
    eq(Route.plan.stops[1].name, "P4") eq(names(), "P5,P6,P3,P2,P1")
    Route.undoLast() Route.undoLast()
    eq(Route.plan.stops[1].name, "P6") eq(names(), "P5,P4,P3,P2,P1", "as before both restores")
    Route.redoLast()
    eq(Route.plan.stops[1].name, "P5") eq(names(), "P6,P4,P3,P2,P1")
    Route.clear() Route.drafts = {} Route.resetUndo()
    -- The map layer's route drawing, on a panel that records what reaches the game.
    local MapLayer = require "KnoxAtlas/ui/MapLayer"
    local Game = require "KnoxAtlas/Game"
    local savedPos, savedLegs, savedClock = Game.position, Route.legs, getTimestampMs
    Game.position = function() return 0, 0, 0 end
    getTimestampMs = function() return 5000 end
    local function panel(w, h)
        local calls = {}
        local jo = { DrawLine = function(_, _, x1, y1, x2, y2) calls[#calls + 1] = { x1, y1, x2, y2 } end, DrawTextureScaledColor = function() end }
        return { width = w, height = h, javaObject = jo }, calls
    end
    local function to(x, y) return x, y end
    local function straight(x1, y1, x2, y2) return { direct = true, pts = { x1, y1, x2, y2 }, stop = { x = x2, y = y2 } } end
    -- A hundred 500-pixel dashed lines in view: about DASHES dashes on the first frame, not 3,600.
    local legs = {}
    for k = 1, 100 do legs[k] = straight(10, k * 7, 510, k * 7) end
    Route.legs = legs
    local map, calls = panel(1600, 900)
    MapLayer.drawRoute(map, to, 1, false, nil)
    eq(#calls <= 600 + 100, true, "bounded on the first frame: " .. #calls)
    -- One 140-pixel line: 11 dashes 14 apart, with or without lines passing outside.
    Route.legs = { straight(100, 100, 240, 100) }
    map, calls = panel(400, 400)
    MapLayer.drawRoute(map, to, 1, false, nil)
    eq(#calls, 11)
    local many = { straight(100, 100, 240, 100) }
    for k = 1, 100 do many[#many + 1] = straight(-500, -10 * k, -100, -10 * k) end
    Route.legs = many
    map, calls = panel(400, 400)
    MapLayer.drawRoute(map, to, 1, false, nil)
    eq(#calls, 11, "lines off the panel do not thin the dashes on it")
    -- No dash goes past the end of its line.
    Route.legs = { straight(50, 200, 1436, 200) }
    map, calls = panel(1700, 400)
    MapLayer.drawRoute(map, to, 1, false, nil)
    local furthest = 0
    for _, c in ipairs(calls) do furthest = math.max(furthest, c[1], c[3]) end
    eq(furthest <= 1436, true, "ends at " .. furthest)
    -- The same view again: kept from its second frame (the first may be a moving view's),
    -- then drawn from what was kept.
    map, calls = panel(1700, 400)
    MapLayer.drawRoute(map, to, 1, false, "view")
    local first = #calls
    eq(map.kaRouteKey, nil, "not kept on the first frame of a view")
    MapLayer.drawRoute(map, to, 1, false, "view")
    eq(map.kaRouteKey ~= nil, true, "kept on the second")
    MapLayer.drawRoute(map, to, 1, false, "view")
    eq(#calls, first * 3, "and replayed on the third: the same calls")
    Game.position, Route.legs, getTimestampMs = savedPos, savedLegs, savedClock
end)

test("noticed, fourth review: undo gives back the list of recent plans exactly; a refused change keeps redo", function()
    town2() px, py = 0, 100
    local function names()
        local out = {}
        for i, d in ipairs(Route.drafts) do out[i] = d.stops[1].name end
        return table.concat(out, ",")
    end
    local function restore(name) for i, d in ipairs(Route.drafts) do if d.stops[1].name == name then return Route.restoreDraft(i) end end end
    Route.clear() Route.drafts = {} Route.resetUndo()
    for k = 1, 6 do Route.goTo({ name = "P" .. k, x = k * 10, y = 100 }) end
    restore("P3") Route.clear()
    Route.undoLast() Route.undoLast()
    eq(Route.plan.stops[1].name, "P6") eq(names(), "P5,P4,P3,P2,P1", "P1, pushed out by the clear, is back")
    -- No plan on show and a full list.
    Route.clear() Route.drafts = {} Route.resetUndo()
    for k = 2, 6 do Route.goTo({ name = "P" .. k, x = k * 10, y = 100 }) end
    Route.clear()
    eq(Route.plan, nil) eq(names(), "P6,P5,P4,P3,P2")
    restore("P4") Route.goTo({ name = "X", x = 5, y = 100 })
    Route.undoLast() Route.undoLast()
    eq(Route.plan, nil) eq(names(), "P6,P5,P4,P3,P2", "as before, none twice, none pushed out")
    -- A change refused after all leaves redo as it was.
    Route.clear() Route.drafts = {} Route.resetUndo()
    Route.goTo({ name = "A", x = 10, y = 100 }) Route.addStop({ name = "B", x = 20, y = 100 }, "last")
    Route.undoLast()
    eq(#Route.redo, 1)
    eq(Route.setRule(Route.plan.stops[1], "nonsense", true), false)
    eq(#Route.redo, 1, "still there") eq(Route.redoLast(), true) eq(#Route.plan.stops, 2)
    Route.clear() Route.drafts = {} Route.resetUndo()
end)

test("noticed, final review: a preview's origin goes in with its legs; a leg off the panel costs no drawing; a change in what is known of a leg is never replayed over", function()
    town2() px, py = 100, 10
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Goal", x = 300, y = 10 }) Route.addStop({ name = "Two", x = 300, y = 60 }, "last")
    Route.calculate("test")
    px, py = 120, 10
    local got
    Route.preview(Route.reverse, function(p) got = p end)
    eq(Route.apply(got), true)
    eq(Route.originX, 120, "the connector starts where the preview measured it from") eq(Route.originY, 10)
    Route.clear() Route.resetUndo()
    local MapLayer = require "KnoxAtlas/ui/MapLayer"
    local Game = require "KnoxAtlas/Game"
    local savedPos, savedLegs, savedClock, savedKnown = Game.position, Route.legs, getTimestampMs, Game.known
    local savedAll = Options.get("unexplored")
    Game.position = function() return 0, 0, 0 end
    getTimestampMs = function() return 5000 end
    local calls = {}
    local map = { width = 400, height = 400, javaObject = { DrawLine = function(_, _, x1, y1, x2, y2) calls[#calls + 1] = { x1, y1 } end, DrawTextureScaledColor = function() end } }
    local function to(x, y) return x, y end
    -- A road leg wholly to the left of the panel: nothing drawn, and its stretches are
    -- not worked out while it is out of sight.
    Game.known = function() return true end
    local road = { pts = { -900, 50, -700, 50, -500, 80 }, stop = { x = -500, y = 80 }, startGap = 0, endGap = 0 }
    Route.legs = { road }
    MapLayer.drawRoute(map, to, 1, false, nil)
    eq(#calls, 0)
    -- A leg partly undiscovered, kept and replayed; once its refresh is due and the rest
    -- has been found, the next frames draw it as road rather than replaying the dashes.
    local widths = {}
    map.javaObject.DrawLine = function(_, _, x1, y1, x2, y2, width) widths[#widths + 1] = width end
    Game.known = function(x) return x < 150 end
    local visible = { pts = { 50, 50, 200, 50, 350, 80 }, stop = { x = 350, y = 80 }, startGap = 0, endGap = 0 }
    Route.legs = { visible }
    for _ = 1, 3 do MapLayer.drawRoute(map, to, 1, false, "view") end
    eq(map.kaRouteKey ~= nil, true, "kept") eq(visible.runsDone, false)
    local function dashes() local n = 0 for _, wd in ipairs(widths) do if wd == 3 then n = n + 1 end end return n end
    eq(dashes() > 0, true, "the undiscovered part is dashed")
    local rev = MapLayer.runsRev
    Game.known = function() return true end
    getTimestampMs = function() return 5000 + 4000 + 350 + 1 end
    MapLayer.drawRoute(map, to, 1, false, "view")
    eq(MapLayer.runsRev > rev, true, "what is known of it changed")
    widths = {}
    MapLayer.drawRoute(map, to, 1, false, "view")
    eq(dashes(), 0, "drawn as road now, not replayed as before")
    Game.position, Route.legs, getTimestampMs, Game.known = savedPos, savedLegs, savedClock, savedKnown
end)

test("noticed, last review: widening honours every condition on the field; a refused road choice changes nothing; two maps never replay a leg the other has learned more of", function()
    eq(Query.print(Query.toggle(Query.parse("kind:item (kind:item axe)"), "kind", "building")), "kind:item,building (kind:item,building axe)")
    -- "Use this road" on a route with no leg to give it to: refused, and the road's other
    -- choice stays as it was.
    town2() px, py = 100, 10
    Route.clear() Route.resetUndo()
    Route.goTo({ name = "Goal", x = 300, y = 10 })
    Route.chooseRoad(Roads.at(200, 100, 10), "avoid")
    eq(#Route.plan.avoid, 1)
    local savedLegs, savedNext = Route.legs, Route.nextStop
    Route.legs, Route.nextStop = {}, function() return nil end
    local undos = #Route.undo
    eq(Route.chooseRoad(Roads.at(200, 100, 10), "use"), false)
    Route.legs, Route.nextStop = savedLegs, savedNext
    eq(#Route.plan.avoid, 1, "still avoided") eq(#Route.undo, undos, "and no undo step")
    Route.clear() Route.resetUndo()
    -- Two maps drawing the same legs: what one learns of a leg makes the other draw afresh.
    local MapLayer = require "KnoxAtlas/ui/MapLayer"
    local Game = require "KnoxAtlas/Game"
    local sp, sl, sc, sk = Game.position, Route.legs, getTimestampMs, Game.known
    Game.position = function() return 0, 0, 0 end
    getTimestampMs = function() return 5000 end
    Game.known = function(x) return x < 150 end
    local function panel() return { width = 400, height = 400, javaObject = { DrawLine = function() end, DrawTextureScaledColor = function() end } } end
    local leg = { pts = { 50, 50, 200, 50, 350, 80 }, stop = { x = 350, y = 80 }, startGap = 0, endGap = 0 }
    Route.legs = { leg }
    local big, mini = panel(), panel()
    local function to(x, y) return x, y end
    for _ = 1, 3 do MapLayer.drawRoute(big, to, 1, false, "big") end
    local keyBefore = big.kaRouteKey
    eq(keyBefore ~= nil, true)
    -- Within the same second: the leg is due, the rest of it has been found, and the
    -- minimap is the one that works it out.
    Game.known = function() return true end
    leg.runsAt = 5000 - 4000 - 350 - 1
    MapLayer.drawRoute(mini, to, 1, true, "mini")
    MapLayer.drawRoute(big, to, 1, false, "big")
    eq(big.kaRouteKey == keyBefore, false, "the big map did not replay its old drawing")
    Game.position, Route.legs, getTimestampMs, Game.known = sp, sl, sc, sk
end)

test("noticed, last delta: legs off the panel are not even looked at; an either whose every branch asks for a kind is widened in each branch", function()
    local q = Query.toggle(Query.parse("(kind:item axe) | (kind:item hammer)"), "kind", "building")
    eq(Query.print(q), "kind:item,building axe | kind:item,building hammer", "each branch widened, nothing added beside")
    eq(Query.hasFilter(q, "kind", "building"), true, "and shown ticked")
    eq(Query.print(Query.toggle(q, "kind", "building")), "kind:item axe | kind:item hammer", "clicked again: back")
    eq(Query.hasFilter(Query.parse("kind:item axe | hammer"), "kind", "item"), false, "a branch without it: not asked for")
    local MapLayer = require "KnoxAtlas/ui/MapLayer"
    local Game = require "KnoxAtlas/Game"
    local sp, sl, sc, sk = Game.position, Route.legs, getTimestampMs, Game.known
    Game.position = function() return 0, 0, 0 end
    getTimestampMs = function() return 5000 end
    local asked = 0
    Game.known = function() asked = asked + 1 return true end
    local map = { width = 400, height = 400, javaObject = { DrawLine = function() end, DrawTextureScaledColor = function() end } }
    Route.legs = { { pts = { -900, 50, -700, 50, -500, 80 }, stop = { x = -500, y = 80 }, startGap = 0, endGap = 0 } }
    for _ = 1, 3 do MapLayer.drawRoute(map, function(x, y) return x, y end, 1, false, "v") end
    eq(asked, 0, "nothing worked out for a leg out of sight")
    Game.position, Route.legs, getTimestampMs, Game.known = sp, sl, sc, sk
end)

test("the game checks the rules and the world, says so once, and a changed mod folder or version is a change of the manifest", function()
    local Game = require "KnoxAtlas/Game"
    Revisit.reset()
    local value = { HoursForLootRespawn = 168, MaxItemsForLootRespawn = 5, SeenHoursPreventLootRespawn = 0, ConstructionPreventsLootRespawn = true }
    local told = {}
    local s1, s2, s3, s4 = getSandboxOptions, getSpecificPlayer, HaloTextHelper, getText
    getSandboxOptions = function() return { getOptionByName = function(_, name) return value[name] ~= nil and { getValue = function() return value[name] end } or nil end } end
    getSpecificPlayer = function() return {} end
    HaloTextHelper = { addBadText = function(_, text) told[#told + 1] = text end }
    getText = function(key, ...) return key end
    eq(Game.checkRules("test"), "first") eq(Game.checkRules("test"), "same") eq(#told, 0)
    value.MaxItemsForLootRespawn = 8
    eq(Game.checkRules("test"), "changed") eq(#told, 1) eq(told[1], "UI_KnoxAtlas_rulesChanged")
    eq(Game.checkRules("test"), "same") eq(#told, 1, "told once, not on every check")
    getSandboxOptions, getSpecificPlayer, HaloTextHelper, getText = s1, s2, s3, s4
    Revisit.reset()
    -- A manifest from before the layout was kept: that part is not a change.
    local now = { game = "42.22.2 x", atlas = "2.2.1", mods = "A;B", layout = "A:42:1.0;B:common:2" }
    eq(#Game.manifestChanges({ game = "42.22.2 x", atlas = "2.2.1", mods = "A;B" }, now), 0)
    eq(table.concat(Game.manifestChanges({ game = "42.22.2 x", atlas = "2.2.1", mods = "A;B", layout = "A:42:1.0;B:42:2" }, now), ","), "layout", "a mod now read from another version folder")
    eq(table.concat(Game.manifestChanges({ game = "42.22.2 x", atlas = "2.2.1", mods = "B;A", layout = now.layout }, now), ","), "mods", "the same mods in another load order")
    eq(#Game.manifestChanges(nil, now), 0)
end)

io.write(string.format("%d passed, %d failed\n", passed, failed))
os.exit(failed == 0 and 0 or 1)
