-- DAT-03 (the rest of the game's definitions: fluids, traits, professions and skills) and TEL-05 (fuel learned per vehicle
-- context and class of road). Expected values come from the game's own files and classes as read (javap of the jar, the
-- game's script files and translations), from the PRD, and from arithmetic written out here, never from running the code
-- under test:
--   - the registries and the calls that read them: Fluid.getAllFluids() (getFluidTypeString, getDisplayName),
--     CharacterTraitDefinition.getTraits() (getType():toString(), getLabel), CharacterProfessionDefinition.getProfessions()
--     (getType():toString(), getUIName), PerkFactory.PerkList (getId, getName); a fluid with no script says "<unknown_fluid>";
--   - the names are the game's translations: media/lua/shared/Translate/EN (Fluid_Name_Water "Water", Fluid_Name_TaintedWater
--     "Water", Fluid_Name_Petrol "Gasoline", UI_trait_athletic "Athletic", UI_trait_AdrenalineJunkie "Adrenaline Junkie",
--     IGUI_perks_Woodwork "Carpentry", UI_prof_securityguard "Security Guard");
--   - the road classes are the four speeds of Roads.speed (width 13 and over 22, 8 and over 16, 5 and over 12, else 8).
--   lua5.1 tests/run.lua [path to the game's media folder] catalog_context
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq, near = T.test, T.eq, T.near

local Json = require "KnoxAtlas/Json"
local Roads = require "KnoxAtlas/Roads"
local Route = require "KnoxAtlas/Route"
local Memory = require "KnoxAtlas/Memory"
local Search = require "KnoxAtlas/Search"
local Work = require "KnoxAtlas/Work"
local Index = require "KnoxAtlas/Index"
local Defs = require "KnoxAtlas/Defs"
local Travel = require "KnoxAtlas/Travel"
local Fuel = require "KnoxAtlas/Fuel"
local Vehicles = require "KnoxAtlas/Vehicles"
local Why = require "KnoxAtlas/Why"
T.quietLog()
local list = T.list

T.installGame({})
T.installFonts()
local Game = T.loadKeepingEnv("KnoxAtlas/Game")
local Actions = T.loadKeepingEnv("KnoxAtlas/ui/Actions")

local english
do
    local file = assert(io.open("Contents/mods/KnoxAtlas/42/media/lua/shared/Translate/EN/UI.json", "r"))
    english = Json.decode(file:read("*a"))
    file:close()
end
-- The key and its arguments, as the tests read a sentence.
local function say(key, ...) return key .. "(" .. table.concat({ ... }, ",") .. ")" end
-- The mod's own English, as getText puts the arguments in.
local function words(key, ...)
    local args = { ... }
    return (string.gsub(assert(english["UI_KnoxAtlas_" .. key], key), "%%(%d)", function(n) return args[tonumber(n)] end))
end

-- DAT-03: fluids, traits, professions and skills ----------------------------------------------------------------------

-- The objects as the game gives them: a fluid (getFluidTypeString, getDisplayName), a trait or profession definition (getType
-- is the registry's entry, which prints as its ID; getLabel and getUIName), a skill (getId, getName).
local function fluid(id, name) return { getFluidTypeString = function() return id end, getDisplayName = function() return name end } end
local function trait(id, name) return { getType = function() return { toString = function() return id end } end, getLabel = function() return name end } end
local function profession(id, name) return { getType = function() return { toString = function() return id end } end, getUIName = function() return name end } end
local function skill(id, name) return { getId = function() return id end, getName = function() return name end } end
local function broken(what) return setmetatable({}, { __index = function() error("unreadable " .. what) end }) end

local function sources()
    return {
        fluid = list({ fluid("Water", "Water"), fluid("TaintedWater", "Water"), fluid("Petrol", "Gasoline"), fluid("FuelBlend", "Fuel Blend") }),
        trait = list({ trait("base:adrenalinejunkie", "Adrenaline Junkie"), trait("base:athletic", "Athletic"), trait("mymod:fanatic", "Fanatic") }),
        profession = list({ profession("base:carpenter", "Carpenter"), profession("base:securityguard", "Security Guard") }),
        skill = list({ skill("None", "None"), skill("Woodwork", "Carpentry"), skill("Fitness", "Fitness"), skill("Combat", "Combat") }),
    }
end

local function names(text, env)
    local out = {}
    for _, r in ipairs((Search.run(text, 0, 0, 20, env or { now = 10 }))) do out[#out + 1] = r.title end
    table.sort(out)
    return table.concat(out, ",")
end
local function idsOf(text)
    local out = {}
    for _, r in ipairs((Search.run(text, 0, 0, 20, { now = 10 }))) do out[#out + 1] = r.def.id end
    table.sort(out)
    return table.concat(out, ",")
end

test("the definitions are read a few at a time from the game's lists, named as the game names them", function()
    Defs.reset()
    -- 45 skills and 45 traits: the most a step may read is PER_STEP objects of the lists.
    local reads = 0
    local function counted(n, make)
        local rows = {}
        for i = 1, n do rows[i] = make(i) end
        return { size = function() return #rows end, get = function(_, i) reads = reads + 1 return rows[i + 1] end }
    end
    local step, most = Defs.builder({ trait = counted(45, function(i) return trait("base:t" .. i, "Trait " .. i) end), skill = counted(45, function(i) return skill("S" .. i, "Skill " .. i) end),
        fluid = list({}), profession = list({}) }), 0
    repeat
        local before = reads
        local done = step()
        if reads - before > most then most = reads - before end
        if not done then eq(Defs.ready, false, "a half-read set is not put in place") end
    until done
    eq(most, Defs.PER_STEP, "a step reads PER_STEP objects") eq(#Defs.list.trait, 45) eq(#Defs.list.skill, 45) eq(Defs.ready, true) eq(Defs.failed, 0)
    Defs.load(sources())
    eq(#Defs.list.fluid, 4) eq(#Defs.list.trait, 3) eq(#Defs.list.profession, 2) eq(#Defs.list.skill, 3, "the skill group None is not a definition to look up")
    eq(Defs.failed, 0, "None is left out, not a failure")
    eq(Defs.byKey["trait:base:athletic"].name, "Athletic") eq(Defs.byKey["fluid:petrol"].name, "Gasoline", "the name, not the ID")
    eq(Defs.byKey["skill:woodwork"].name, "Carpentry")
    eq(Defs.missing("trait"), false)
end)

test("what cannot be read is counted and said, not skipped silently: a fluid with no script, an object that throws, no list, a name that is not there", function()
    Defs.reset()
    local s = sources()
    s.fluid = list({ fluid("Water", "Water"), fluid("Lost", "<unknown_fluid>"), broken("fluid") })
    s.trait = list({ trait("base:athletic", "Athletic"), trait("base:nameless", "") })
    s.profession = nil
    Defs.load(s)
    eq(#Defs.list.fluid, 1) eq(#Defs.list.trait, 1) eq(Defs.failed, 3, "the fluid with no script, the one that threw and the trait with no name")
    eq(Defs.unread.profession, true, "no list from the game") eq(Defs.missing("profession"), true) eq(Defs.missing("fluid"), true)
    eq(Defs.ready, true, "the rest is still put in place")
    -- A list the game gives empty is not read either: the game defines some of every kind.
    Defs.load({ fluid = list({}), trait = list({ trait("base:a", "A") }), profession = list({ profession("base:p", "P") }), skill = list({ skill("Fitness", "Fitness") }) })
    eq(Defs.failed, 0) eq(Defs.missing("fluid"), true, "an empty list is not 'no fluids'") eq(Defs.missing("trait"), false)
    -- Past the most of a kind (a mod adding thousands) is counted too.
    local was = Defs.MOST
    Defs.MOST = 2
    Defs.load({ fluid = list({}), trait = list({ trait("base:a", "A"), trait("base:b", "B"), trait("base:c", "C"), trait("base:a", "A again") }), profession = list({}), skill = list({}) })
    Defs.MOST = was
    eq(#Defs.list.trait, 2) eq(Defs.failed, 1, "the third was not kept; the repeat of an ID is the same definition, not a failure") eq(Defs.missing("trait"), true)
end)

test("fluids, traits, professions and skills are searched as kind:<name>, by name and by ID, with nothing known of where", function()
    T.index()
    Memory.reset()
    Defs.load(sources())
    eq(names("kind:fluid"), "Fuel Blend,Gasoline,Water,Water") eq(names("kind:trait"), "Adrenaline Junkie,Athletic,Fanatic", "a trait search looks at no fluid")
    eq(names("kind:profession"), "Carpenter,Security Guard") eq(names("kind:skill"), "Carpentry,Combat,Fitness")
    eq(names("kind:fluid gasoline"), "Gasoline", "by the name the game shows") eq(names("kind:fluid petrol"), "Gasoline", "and by its ID")
    eq(idsOf("kind:fluid water"), "TaintedWater,Water", "two fluids the game calls Water are two results")
    eq(names("kind:trait athletic"), "Athletic") eq(names("kind:trait id:athletic"), "Athletic", "a registry ID is also found without its namespace")
    eq(names('kind:trait id:"base:athletic"'), "Athletic", "and with it") eq(names("kind:trait id:fanatic"), "Fanatic")
    eq(names("kind:profession security"), "Security Guard") eq(names("kind:skill carpentry"), "Carpentry") eq(names("kind:skill woodwork"), "Carpentry", "the skill's ID")
    eq(names("athletic"), "Athletic", "no kind asked: found among the rest, though no item or place has the name")
    eq(names("kind:trait evidence:definition"), "Adrenaline Junkie,Athletic,Fanatic") eq(names("kind:trait evidence:seen"), "")
    eq(names("kind:fluid kind:trait"), "", "a result is of one kind")
    local rows, _, _, job = Search.run("kind:trait athletic", 0, 0, 10, { now = 10 })
    eq(#rows, 1) eq(rows[1].kind, "trait") eq(rows[1].def.id, "base:athletic") eq(rows[1].evidence[1], "definition")
    eq(rows[1].x, nil, "no place") eq(rows[1].y, nil) eq(rows[1].d, nil)
    eq(job.facets.kind.trait, 1) eq(job.defsMissing, nil, "everything read: nothing missing")
    -- All of them are found with the nothing-known-of-where kinds together, and a kind that is asked is the one looked at.
    local _, _, _, both = Search.run("kind:fluid,trait", 0, 0, 20, { now = 10 })
    eq(both.facets.kind.fluid, 4) eq(both.facets.kind.trait, 3)
    -- A search for loot is not asked about these kinds: items are looked at only as far as the query says.
    eq(names("kind:item kind:trait"), "")
end)

test("a search says when fluids, traits and skills may be missing: not read yet, a list not given, an object that would not read", function()
    T.index()
    Defs.load(sources())
    eq(select(4, Search.run("kind:trait", 0, 0, 10, { now = 10 })).defsMissing, nil)
    Defs.reset()
    eq(select(4, Search.run("kind:trait", 0, 0, 10, { now = 10 })).defsMissing, true, "not read yet is said")
    local s = sources()
    s.skill = list({ skill("Fitness", "Fitness"), broken("skill") })
    Defs.load(s)
    eq(select(4, Search.run("kind:skill", 0, 0, 10, { now = 10 })).defsMissing, true, "one that would not read")
    eq(select(4, Search.run("kind:model", 0, 0, 10, { now = 10 })).defsMissing, nil, "a search that looks at no definition says nothing of them")
    s.skill = nil
    s.fluid = list({ fluid("Water", "Water") })
    Defs.load(s)
    eq(select(4, Search.run("kind:skill", 0, 0, 10, { now = 10 })).defsMissing, true, "a list not given: that kind may be missing")
    eq(select(4, Search.run("kind:fluid", 0, 0, 10, { now = 10 })).defsMissing, nil, "the kinds that were read are not in doubt")
end)

test("Why this result says what it is and that no place is known", function()
    T.index()
    Defs.load(sources())
    local rows = Search.run("athletic", 0, 0, 10, { now = 10 })
    local function plain(key, ...) if select("#", ...) == 0 then return key end return key .. ":" .. table.concat({ ... }, "|") end
    local env = { say = plain, ago = function() return "ago" end, chance = function() return "Common" end, source = function(id) return id end }
    eq(table.concat(Why.lines(rows[1], env), ";"), "why_kind:kind_trait;why_matched:why_name:athletic;why_definedNoPlace:kind_trait;why_evidence:ev_definition",
        "its kind, what matched, the line that it is the game's definition in no place, the evidence; no 'never seen'")
    eq(words("why_definedNoPlace", words("kind_trait")), "Trait as the game defines it: not in any place, so no place is known")
    eq(words("kind_fluid"), "Fluid") eq(words("kind_profession"), "Profession") eq(words("kind_skill"), "Skill")
    -- Other kinds say nothing of the sort.
    eq(table.concat(Why.lines({ kind = "recipe", why = { "name=a" }, evidence = { "definition" } }, env), ";"):find("why_definedNoPlace", 1, true), nil)
end)

test("a definition's menu says what it is and that no place is known, and offers nothing to go to", function()
    T.index()
    Defs.load(sources())
    getText = function(key, a, b)
        local text = english[key]
        if not text then return key end
        local args = { a, b }
        return (string.gsub(text, "%%(%d)", function(n) return args[tonumber(n)] end))
    end
    local rows = Search.run("kind:fluid gasoline", 0, 0, 10, { now = 10 })
    local menu = Actions.definitionMenu(rows[1])
    eq(#menu, 2) eq(menu[1].label, "Fluid as the game defines it (Petrol)") eq(menu[2].label, "No place is known: it is a definition, not something in a place")
    for _, row in ipairs(menu) do eq(row.run, nil, "nothing to run") eq(row.info, true) end
    getText = function(k) return k end
end)

test("the definitions are an index partition of their own, built by the game's lists in steps and failing nothing when a list is missing", function()
    eq(table.concat(Index.affected({ "mods" }), ","):find("definitions", 1, true) ~= nil, true, "a change of the mods builds them again")
    eq(table.concat(Index.affected({ "loot" }), ","):find("definitions", 1, true), nil, "the loot does not")
    Game.registerPartitions()
    local live = sources()
    Fluid = { getAllFluids = function() return live.fluid end }
    CharacterTraitDefinition = { getTraits = function() return live.trait end }
    CharacterProfessionDefinition = { getProfessions = function() return live.profession end }
    PerkFactory = { PerkList = live.skill }
    local finished, failed = 0, 0
    local clock = 0
    getTimestampMs = function() clock = clock + 1 return clock end
    Defs.reset()
    Index.starters.definitions(function() finished = finished + 1 end, function() failed = failed + 1 end)
    for _ = 1, 50 do Work.tick(3, 3) end
    eq(finished, 1) eq(failed, 0) eq(#Defs.list.fluid, 4) eq(#Defs.list.trait, 3) eq(#Defs.list.profession, 2) eq(#Defs.list.skill, 3) eq(Defs.ready, true)
    -- A registry the game would not give: that kind is unread, the others are read, and the partition does not fail.
    Fluid = { getAllFluids = function() error("no such class") end }
    Defs.reset() finished = 0
    Index.starters.definitions(function() finished = finished + 1 end, function() failed = failed + 1 end)
    for _ = 1, 50 do Work.tick(3, 3) end
    eq(finished, 1) eq(failed, 0) eq(Defs.unread.fluid, true) eq(#Defs.list.trait, 3) eq(Defs.missing("fluid"), true) eq(Defs.missing("trait"), false)
    Fluid, CharacterTraitDefinition, CharacterProfessionDefinition, PerkFactory, getTimestampMs = nil, nil, nil, nil, nil
end)

-- TEL-05: fuel learned per vehicle context and class of road -------------------------------------------------------------

test("the class of road under a vehicle is one of the four speeds the router prices roads by", function()
    -- Roads.speed: width 13 and over 22, 8 and over 16, 5 and over 12, narrower 8.
    local function classOf(width) return Travel.roadClass(Roads.speed({ width = width })) end
    eq(classOf(13), "wide") eq(classOf(12.9), "main") eq(classOf(8), "main") eq(classOf(7.9), "ordinary") eq(classOf(5), "ordinary") eq(classOf(4.9), "narrow") eq(classOf(2), "narrow")
    eq(Travel.roadClass(10), nil, "a number that is no class of road is none")
end)

test("a sample is of a road class only when one class carries four fifths of the run, the unknown counting against it", function()
    -- A run of 250 tiles: four fifths is 200.
    eq(Travel.dominantRoad({ wide = 210, main = 40 }, 250), "wide")
    eq(Travel.dominantRoad({ wide = 200 }, 250), "wide", "exactly four fifths")
    eq(Travel.dominantRoad({ wide = 199 }, 250), nil, "51 tiles where no road was found are not 'wide'")
    eq(Travel.dominantRoad({ wide = 130, main = 120 }, 250), nil, "two classes: neither")
    eq(Travel.dominantRoad({}, 250), nil) eq(Travel.dominantRoad({ wide = 10 }, 0), nil) eq(Travel.dominantRoad(nil, 250), nil)
end)

test("the rate is the vehicle context's on this class of road once it has three drives, else the context's, then the vehicle's", function()
    Travel.load({}) Travel.RoadFuel.reset()
    for _ = 1, 5 do Travel.addFuel("Car", 0.002) end
    -- Two drives on wide roads: too few (three are asked, as for any spread).
    Travel.RoadFuel.add("Car", "wide", 0.004) Travel.RoadFuel.add("Car", "wide", 0.004)
    local s, from, roadN = Travel.fuelFor("Car", false, 0, "wide")
    eq(from, "context") near(s.mean, 0.002, 1e-12) eq(roadN, 2, "how many drives the class has, for the line that says it has too few")
    Travel.RoadFuel.add("Car", "wide", 0.004)
    s, from, roadN = Travel.fuelFor("Car", false, 0, "wide")
    eq(from, "road") near(s.mean, 0.004, 1e-12) eq(s.n, 3) eq(roadN, 3)
    s, from, roadN = Travel.fuelFor("Car", false, 0, "narrow")
    eq(from, "context") near(s.mean, 0.002, 1e-12) eq(roadN, 0, "none on narrow roads")
    s, from, roadN = Travel.fuelFor("Car", false, 0, nil)
    eq(from, "context") near(s.mean, 0.002, 1e-12) eq(roadN, nil, "the road not known: no class was asked")
    -- With nothing under the context the vehicle alone stands in, as before, and only when nothing is towed.
    Travel.load({}) Travel.RoadFuel.reset()
    Travel.addFuel("Car", 0.003)
    s, from = Travel.fuelFor("Car", false, 200, "main") eq(from, "vehicle") near(s.mean, 0.003, 1e-12)
    eq(Travel.fuelFor("Car", "Trailer", 0, "main"), nil, "towing costs more: driving alone does not stand in for it, on any road")
    -- A context with its own road drives (a heavy load) is not the light one's.
    for _ = 1, 3 do Travel.RoadFuel.add("Car|heavy", "main", 0.006) end
    s, from = Travel.fuelFor("Car", false, 150, "main") eq(from, "road") near(s.mean, 0.006, 1e-12)
    s, from = Travel.fuelFor("Car", false, 0, "main") eq(from, "vehicle", "the light context has no main-road drives")
    near(s.mean, 0.003, 1e-12)
end)

-- A car on two roads (Roads.build as the router tests do), one after the other along y = 100: Wide Rd (width 13) up to x = 1500
-- and Narrow St (width 4) from there; and no road at y = 900.
local function world()
    Roads.build({ T.street("Wide Rd", 13, 0, 100, 1500, 100), T.street("Narrow St", 4, 1500, 100, 3000, 100) })
    Route.clear() Route.resetUndo()
    Route.env = { position = function() return 0, 0 end, driving = function() return true end }
end

-- A vehicle with a tank the test drains, at the position the test sets. Each tick is a second at 22 tiles a second.
local function car()
    local c = { x = 0, y = 100, fuel = 10, capacity = 20 }
    local tank = { getContainerContentAmount = function() return c.fuel end, getContainerCapacity = function() return c.capacity end }
    function c.getPartById(_, id) if id == "GasTank" then return tank end return nil end
    function c.getVehicleTowing() return nil end
    function c.getVehicleTowedBy() return nil end
    function c.getPartCount() return 0 end
    function c.getScriptName() return "Base.Car" end
    function c.getKeyId() return 7 end
    c.getDriver = function() return c.driver end
    c.driver = { getVehicle = function() return c end, getX = function() return c.x end, getY = function() return c.y end }
    return c
end
-- The car is somewhere else, not driven there (a jump of more than 60 tiles a second is not driving): no run goes on from before.
local function place(c, x, y)
    c.x, c.y = x, y
    Vehicles.sample, Vehicles.run, Vehicles.hint, Vehicles.road = nil, nil, nil, nil
end
-- One second driven along the x axis at the given y, using `used` units of fuel.
local function drive(c, secs, y, used)
    for _ = 1, secs do
        c.x, c.y, c.fuel = c.x + 22, y, c.fuel - used
        c.now = (c.now or 0) + 1000
        Vehicles.tick(c.driver, c.now)
    end
end

local function driving(fn)
    local was = { speed = getGameSpeed, ts = getTimestampMs }
    getGameSpeed = function() return 1 end
    local clock = 0
    getTimestampMs = function() clock = clock + 20000 return clock end
    local ok, why = pcall(fn)
    getGameSpeed, getTimestampMs = was.speed, was.ts
    Vehicles.sample, Vehicles.run, Vehicles.hint, Vehicles.road, Vehicles.capped = nil, nil, nil, nil, nil
    if not ok then error(why, 0) end
end

test("fuel is learned in the class of road it was driven on, besides its context, only when one class carried the drive", function()
    driving(function()
        world() Travel.load({}) Travel.RoadFuel.reset()
        -- 14 seconds of 22 tiles on Wide Rd, 0.1 units a second: the first tick has nothing to compare with, the second starts the run, the
        -- next twelve add 264 tiles (the least is 250) and 1.2 units: 0.1 / 22 = 0.0045454... a tile, once.
        local c = car()
        drive(c, 14, 100, 0.1)
        eq(Vehicles.road, "wide", "the road under the car, as the last look found it")
        eq(Travel.fuel["Base.Car"].n, 1) near(Travel.fuel["Base.Car"].mean, 0.1 / 22, 1e-9)
        local r = Travel.RoadFuel.get("Base.Car", "wide")
        eq(r ~= nil and r.n, 1, "and on wide roads") near(r.mean, 0.1 / 22, 1e-9)
        -- Half on Wide Rd and half on Narrow St: from x = 1314 the twelve steps counted end at 1380 to 1490 (six on Wide Rd) and
        -- 1512 to 1622 (six on Narrow St): 132 tiles each, neither four fifths of 264: the context learns it, no class does.
        c = car()
        place(c, 1314, 100)
        drive(c, 14, 100, 0.1)
        eq(Travel.fuel["Base.Car"].n, 2, "the mixed run is in the context")
        eq(Travel.RoadFuel.get("Base.Car", "wide").n, 1, "and in no class of road")
        eq(Travel.RoadFuel.get("Base.Car", "narrow"), nil)
        -- Where no road is found (y = 900) the road is not known: the context learns, no class does.
        c = car()
        place(c, 0, 900)
        drive(c, 14, 900, 0.1)
        eq(Vehicles.road, nil, "no road found is not known")
        eq(Travel.fuel["Base.Car"].n, 3) eq(Travel.RoadFuel.get("Base.Car", "wide").n, 1)
        -- What an older version reads, the file of the contexts, holds no class of road: it only sees contexts.
        for _, row in ipairs(Travel.rows()) do eq(string.find(row.key or "", "|road:", 1, true), nil, "no road row in travel.txt") end
        local rows = Travel.RoadFuel.rows()
        eq(#rows, 1) eq(rows[1].key, "Base.Car|road:wide") eq(rows[1].t, "fuel")
    end)
end)

-- The sentence the Fuel row says, as the player reads it.
local function lines(a) return Fuel.lines(a, say, tostring) end
local function has(l, piece) for _, line in ipairs(l) do if line == piece then return true end end return false end

test("the estimate comes from the road class under the car and says so; with too few drives there the context stands in and says that", function()
    driving(function()
        world() Travel.load({}) Travel.RoadFuel.reset()
        -- The context has five drives at 0.01 a tile before; then three drives on a wide road at 0.10, 0.12 and 0.14 units a second of
        -- 22 tiles: 0.1 / 22, 0.12 / 22 and 0.14 / 22 a tile. Their mean is 0.12 / 22 = 0.0054545 and their spread (n - 1) 0.02 / 22.
        Travel.fuel["Base.Car"] = { n = 5, mean = 0.01, m2 = 0 }
        local c = car()
        c.fuel = 100 c.capacity = 100
        -- The first sample takes 14 seconds (see above), each after it twelve.
        drive(c, 14, 100, 0.10) drive(c, 12, 100, 0.12) drive(c, 12, 100, 0.14)
        eq(Travel.RoadFuel.get("Base.Car", "wide").n, 3) eq(Travel.fuel["Base.Car"].n, 8)
        local p = c.driver
        local a = Vehicles.assess(p, 1000)
        eq(a.from, "road") eq(a.road, "wide") eq(a.n, 3)
        near(a.mean, 0.12 / 22, 1e-9, "the wide-road rate, not the context's")
        near(a.need.est, 1000 * 0.12 / 22, 1e-6)
        -- The context's own rate: five drives at 0.01 and three at 0.0054545: (0.05 + 0.0163636) / 8 = 0.00829545.
        local context = Travel.fuel["Base.Car"]
        near(context.mean, (5 * 0.01 + 3 * 0.12 / 22) / 8, 1e-9)
        local l = lines(a)
        eq(l.lines[#l.lines], "fuelScopeRoad(roadClass_wide())") eq(has(l.why, "fuelWhyScopeRoad(3,roadClass_wide())"), true)
        eq(words("fuelScopeRoad", words("roadClass_wide")), "From drives on wide roads")
        -- On a narrow road (none driven there) the context stands in and the line says why.
        place(c, 2000, 100)
        drive(c, 2, 100, 0.1)
        eq(Vehicles.road, "narrow")
        a = Vehicles.assess(p, 1000)
        eq(a.from, "context") eq(a.road, "narrow") eq(a.roadN, 0) near(a.mean, context.mean, 1e-12)
        l = lines(a)
        eq(l.lines[#l.lines], "fuelScopeFew(roadClass_narrow())") eq(has(l.why, "fuelWhyScopeFew(0,3,roadClass_narrow())"), true)
        eq(words("fuelScopeFew", words("roadClass_narrow")), "Too few drives on narrow roads: from any road")
        eq(words("fuelWhyScopeFew", "0", "3", words("roadClass_narrow")), "This vehicle and load has 0 of the 3 drives needed on narrow roads, the kind of road under the car now, so the rate learned on any road is used until it has them.")
        -- The road under the car not known: the context's rate, as before this change, with no scope claimed.
        place(c, 0, 900)
        drive(c, 2, 900, 0.1)
        eq(Vehicles.road, nil)
        a = Vehicles.assess(p, 1000)
        eq(a.from, "context") eq(a.road, nil) near(a.mean, context.mean, 1e-12)
        l = lines(a)
        for _, line in ipairs(l.lines) do eq(string.find(line, "fuelScope", 1, true), nil) end
        for _, line in ipairs(l.why) do eq(string.find(line, "fuelWhyScope", 1, true), nil) end
        -- The panels are drawn again when the class of road changes: it is in the stamp.
        eq(Vehicles.stamp(p), "7:" .. tostring(math.floor((c.fuel / c.capacity) * 100 + 0.5)) .. ":?")
        Travel.fuel["Base.Car"] = nil
    end)
end)

test("the cold start keeps its wording: one estimate and unsure, counted by the drives the scope has", function()
    driving(function()
        world() Travel.load({}) Travel.RoadFuel.reset()
        local c = car()
        -- One drive on a wide road (0.0045454 a tile): one estimate in the context (the vehicle alone, since no load is carried).
        drive(c, 14, 100, 0.1)
        local a = Vehicles.assess(c.driver, 1000)
        eq(a.sd, nil, "one drive has no spread") eq(a.from, "vehicle") eq(a.road, "wide") eq(a.roadN, 1) eq(a.n, 1)
        local l = lines(a)
        -- Needs 1000 * 0.1 / 22 = 4.545 units of the 20; the tank holds 10 - 14 * 0.1 = 8.6: enough for the one estimate, no verdict.
        eq(a.state, "estimate") eq(l.title, "fuelTitleEstimate()") eq(l.lines[2], "fuelNoRange(1,3)", "the cold-start line is as it was")
        eq(l.lines[3], "fuelScopeFew(roadClass_wide())", "and the scope after it")
        -- The tank under the estimate is unsure, never may-not-reach.
        c.fuel = 3
        a = Vehicles.assess(c.driver, 1000)
        eq(a.state, "unsure") eq(lines(a).title, "fuelTitleUnsure()") eq(lines(a).tone, "maybe")
    end)
end)

test("the road classes' fuel is saved in a file of its own, rows that are only ever read as road rows, within a limit", function()
    Travel.load({}) Travel.RoadFuel.reset()
    local RoadFuel = Travel.RoadFuel
    for _, per in ipairs({ 0.004, 0.005, 0.006 }) do RoadFuel.add("Car|tow:Trailer|heavy", "main", per) end
    eq(RoadFuel.dirty, true)
    local rows = RoadFuel.rows()
    eq(#rows, 1) eq(rows[1].key, "Car|tow:Trailer|heavy|road:main") eq(rows[1].n, 3) near(rows[1].mean, 0.005, 1e-12) near(rows[1].m2, 0.000002, 1e-12, "sum of squares: 1e-6 + 1e-6")
    RoadFuel.load(rows)
    eq(RoadFuel.dirty, false) eq(RoadFuel.get("Car|tow:Trailer|heavy", "main").n, 3)
    eq(RoadFuel.accept({ t = "fuel", key = "Car", n = 3, mean = 0.001, m2 = 0 }), nil, "a context row of travel.txt is not a road row")
    eq(RoadFuel.accept({ t = "fuel", key = "Car|road:wide", n = 3, mean = -1, m2 = 0 }), nil) eq(RoadFuel.accept({ t = "fuel", key = "Car|road:wide", n = 99, mean = 1, m2 = 0 }), nil)
    eq(RoadFuel.accept({ t = "eta", key = "Car|road:wide", n = 3, mean = 1, m2 = 0 }), nil) eq(RoadFuel.accept({ t = "fuel", key = 5, n = 3, mean = 1, m2 = 0 }), nil)
    -- The Game keeps it with the world, in the file "roadfuel".
    local found
    for _, k in ipairs(Game.KEPT) do if k.name == "roadfuel" then found = k end end
    eq(found ~= nil and found.module, RoadFuel) eq(type(found.module.accept), "function") eq(type(found.module.reset), "function")
    -- At most ROAD_CONTEXTS: past that a new one is not learned, one there still is.
    RoadFuel.reset()
    for i = 1, Travel.ROAD_CONTEXTS do RoadFuel.add("C" .. i, "wide", 0.001) end
    eq(RoadFuel.add("Extra", "wide", 0.001), nil) eq(RoadFuel.add("C1", "wide", 0.002).n, 2)
    local big = {}
    for i = 1, Travel.ROAD_CONTEXTS + 5 do big[i] = { t = "fuel", key = "D" .. i .. "|road:wide", n = 1, mean = 0.001, m2 = 0 } end
    RoadFuel.load(big)
    eq(#RoadFuel.rows(), Travel.ROAD_CONTEXTS, "loading keeps no more than the limit")
    RoadFuel.reset()
    eq(#RoadFuel.rows(), 0)
end)

T.finish()
