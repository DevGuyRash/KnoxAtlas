-- What an export holds and what an import keeps: a route or collection is rebuilt from the fields the mod uses, so a field from
-- someone else's file is neither kept nor written again, and every field the mod uses survives a round trip. Expected values are written
-- out by hand from the fields of a plan (Route.lua), its stops, road choices and areas, and of a picked result (Picked.lua), never from
-- the code under test.
--   lua5.1 tests/run.lua [path to the game's media folder] export_whitelist
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

local Json = require "KnoxAtlas/Json"
local Places = require "KnoxAtlas/Places"
local Store = require "KnoxAtlas/Store"
T.quietLog()

local files, worldName = {}, "Test"
T.installGame({ files = function() return files end, worldName = function() return worldName end })
T.index()

-- The names of a table's fields, sorted and joined: what a record holds, without its values.
local function names(t)
    local out = {}
    for k in pairs(t) do out[#out + 1] = tostring(k) end
    table.sort(out)
    return table.concat(out, ",")
end
-- Two values that say the same, by field, deeply.
local function same(a, b, path)
    path = path or "value"
    if type(a) ~= "table" or type(b) ~= "table" then eq(a, b, path) return end
    eq(names(a), names(b), path .. " fields")
    for k, v in pairs(a) do same(v, b[k], path .. "." .. tostring(k)) end
end

-- A saved route with every field a plan carries that a saved route keeps (a saved route is a template: what was reached or skipped, the
-- roads driven and whether it was being followed are left out of it).
local function everything()
    return {
        stops = {
            { id = 1, name = "Depot", x = 10, y = 20, z = 1, box = { 8, 18, 14, 24 }, building = "8:18:b0", locked = true, optional = false, after = nil, dwell = 15 },
            { id = 2, name = "Farm", x = 300, y = 40, z = nil, after = 1, approach = { x = 290, y = 44 }, optional = true },
            { id = 3, name = "Back", x = 12, y = 22, back = true, locked = true },
        },
        vias = { { key = { street = "Main St", x = 150, y = 100 }, stop = 2, heading = "NE", part = { x1 = 120, y1 = 100, x2 = 180, y2 = 100 } },
            { key = { street = "A St", x = 100, y = 40 }, stop = 1 } },
        avoid = { { street = "Old Railroad", x = 200, y = 50 }, { street = "B St", x = 300, y = 40, soft = true } },
        prefer = { { street = "Back St", x = 200, y = 0 } },
        areas = { { x = 500, y = 500, r = 60, hard = true }, { x = 600, y = 600, r = 30 } },
        objective = "quiet", avoidHighways = true, nextId = 4, floorsKnown = true,
        trip = "1700000000123-1-42", from = "1700000000000-1-7",
    }
end

-- The route as exported in full: the same, with the name and the saving's id the mod gave it, and the tags.
local function expectedRoute(rid)
    local r = everything()
    r.name, r.rid, r.tags, r.t = "Run", rid, { "food", "north" }, "route"
    -- optional = false is a rule that is off: it is kept as the plan had it.
    return r
end

local function collection()
    return { name = "Tools", query = "kind:item cat:tool", total = 12, t = "collection",
        members = { { key = "item:Base.Hammer", kind = "item", id = "Base.Hammer", title = "Hammer", x = 10, y = 20 },
            { key = "saved:3", kind = "saved", id = 3, title = "Stash", x = 11, y = 21 } } }
end

local function route(rows) for _, r in ipairs(rows) do if r.t == "route" then return r end end end
local function collectionOf(rows) for _, r in ipairs(rows) do if r.t == "collection" then return r end end end

-- The file as written and read back, in another world.
local function throughAFile(rows)
    files = {}
    worldName = "Written"
    Store.open(1) Places.load()
    assert(Store.writeFile("export.txt", rows), "written")
    local written = files["KnoxAtlas/export.txt"]
    files = {}
    worldName = "Read"
    Store.open(1) Places.load()
    files["KnoxAtlas/import.txt"] = written
    return Places.importPlan((Store.readFile("import.txt"))), written
end

test("every field a route and a collection use survives an export and an import", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    Places.saveRoute("Run", everything())
    eq(Places.tagRoute("Run", { "food", "north" }), true)
    Places.saveCollection("Tools", collection().members, "kind:item cat:tool", 12)
    local rows = Places.exportRows(true)
    local rid = Places.routes[1].rid
    assert(rid, "the saving has an id")
    same(route(rows), expectedRoute(rid), "the exported route")
    same(collectionOf(rows), collection(), "the exported collection")
    local plan, written = throughAFile(rows)
    eq(plan.bad, 0) eq(#plan.routes, 1) eq(#plan.collections, 1)
    same(plan.routes[1], (function() local r = expectedRoute(rid) r.t = nil return r end)(), "the imported route")
    local c = collection()
    c.t = nil
    same(plan.collections[1], c, "the imported collection")
    -- And it exports again as it came in.
    Places.importApply(plan)
    local again = Places.exportRows(true)
    same(route(again), expectedRoute(rid), "the route exported again")
    same(collectionOf(again), collection(), "the collection exported again")
    assert(string.find(written, "Main St", 1, true) and string.find(written, "8:18:b0", 1, true), "the file holds the fields")
    worldName = "Test"
end)

test("a plain export keeps every field of a route but its tags and the ids of its saving and trip, and of a collection but its search", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    Places.saveRoute("Run", everything())
    eq(Places.tagRoute("Run", { "food" }), true)
    Places.saveCollection("Tools", collection().members, "kind:item cat:tool", 12)
    local rows = Places.exportRows(false)
    local want = everything()
    want.name, want.t, want.trip, want.from = "Run", "route", nil, nil
    same(route(rows), want, "the plain route")
    -- A saved place that is not among the places exported (this one is not) is not given away by a collection either.
    local c = collection()
    c.query, c.members = nil, { c.members[1] }
    same(collectionOf(rows), c, "the plain collection")
    worldName = "Test"
end)

test("a field the mod does not use, in a route or collection read from another file, is neither kept nor exported", function()
    local foreign = everything()
    foreign.name, foreign.t = "Theirs", "route"
    foreign.secret = "SECRET-ROUTE"
    foreign.account = "SECRET-ACCOUNT"
    foreign.active = true
    foreign.draftWhy = "SECRET-DRAFT"
    foreign.stops[1].extra = "SECRET-STOP"
    foreign.stops[1].done = true
    foreign.stops[2].approach.note = "SECRET-APPROACH"
    foreign.stops[3].owner = "SECRET-OWNER"
    foreign.vias[1].extra = "SECRET-VIA"
    foreign.vias[1].lost = true
    foreign.vias[1].key.extra = "SECRET-KEY"
    foreign.vias[1].part.extra = "SECRET-PART"
    foreign.avoid[1].extra = "SECRET-AVOID"
    foreign.prefer[1].extra = "SECRET-PREFER"
    foreign.areas[1].extra = "SECRET-AREA"
    local theirs = collection()
    theirs.name = "Theirs"
    theirs.secret = "SECRET-COLLECTION"
    theirs.members[1].extra = "SECRET-MEMBER"
    local plan, written = throughAFile({ { t = "knoxatlas", format = 1 }, foreign, theirs })
    assert(string.find(written, "SECRET-ROUTE", 1, true), "the foreign file does carry the fields")
    eq(plan.bad, 0) eq(#plan.routes, 1) eq(#plan.collections, 1)
    -- What is kept: the fields the mod uses (done, being one of a stop's, stays; active, a trip's, does not).
    local kept = plan.routes[1]
    eq(names(kept), "areas,avoid,avoidHighways,floorsKnown,from,name,nextId,objective,prefer,stops,trip,vias")
    eq(names(kept.stops[1]), "box,building,done,dwell,id,locked,name,optional,x,y,z")
    eq(names(kept.stops[2]), "after,approach,id,name,optional,x,y")
    eq(names(kept.stops[2].approach), "x,y")
    eq(names(kept.stops[3]), "back,id,locked,name,x,y")
    eq(names(kept.vias[1]), "heading,key,part,stop")
    eq(names(kept.vias[1].key), "street,x,y") eq(names(kept.vias[1].part), "x1,x2,y1,y2")
    eq(names(kept.avoid[1]), "street,x,y") eq(names(kept.prefer[1]), "street,x,y") eq(names(kept.areas[1]), "hard,r,x,y")
    eq(names(plan.collections[1]), "members,name,query,total")
    eq(names(plan.collections[1].members[1]), "id,key,kind,title,x,y")
    -- Applied and exported again, nothing of it is in the file.
    Places.importApply(plan)
    local out = Json.encode(Places.exportRows(true))
    assert(not string.find(out, "SECRET", 1, true), "an unknown field was exported again: " .. out)
    local saved = Json.encode(Places.routes) .. Json.encode(Places.collections)
    assert(not string.find(saved, "SECRET", 1, true), "an unknown field was kept: " .. saved)
    worldName = "Test"
end)

test("a field a newer version wrote to the player's own routes is kept for them and is not exported", function()
    files = {} worldName = "One" Store.open(1) Places.load()
    Places.saveRoute("Run", everything())
    Places.saveCollection("Tools", collection().members, nil, 2)
    -- As if read from a file a newer version wrote.
    Places.routes[1].future = "FUTURE-ROUTE"
    Places.routes[1].stops[1].future = "FUTURE-STOP"
    Places.collections[1].future = "FUTURE-COLLECTION"
    Places.collections[1].members[1].future = "FUTURE-MEMBER"
    assert(string.find(Json.encode(Places.routes), "FUTURE-STOP", 1, true), "kept in memory, as the player's data")
    for _, full in ipairs({ true, false }) do
        local out = Json.encode(Places.exportRows(full))
        assert(not string.find(out, "FUTURE", 1, true), "exported (full = " .. tostring(full) .. "): " .. out)
    end
    worldName = "Test"
end)

test("a value of the wrong type in a field the mod uses is left out, not turned into something else", function()
    local row = everything()
    row.name, row.t = "Odd", "route"
    row.stops[1].building = 7
    row.stops[1].box = { 1, 2, "x", 4 }
    row.vias[1].key.street = { "table" }
    local plan = throughAFile({ { t = "knoxatlas", format = 1 }, row })
    local kept = plan.routes[1]
    eq(kept.stops[1].building, nil) eq(kept.stops[1].box, nil) eq(kept.vias[1].key.street, nil)
    eq(kept.stops[1].name, "Depot") eq(kept.stops[1].dwell, 15)
    worldName = "Test"
end)

T.finish()
