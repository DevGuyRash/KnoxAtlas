-- A preview is read-only. Identity belongs to the currently imported file only.
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq
local Places = require "KnoxAtlas/Places"
local Store = require "KnoxAtlas/Store"
T.quietLog()

local function garage()
    T.installGame()
    Store.open(1) Places.load()
    return Places.add("Garage", 50, 60, 0)
end

local function plan(name, ...)
    local rows = { { t = "knoxatlas", format = 1 }, ... }
    assert(Store.writeFile(name, rows))
    local decoded, _, bad = Store.readFile(name)
    return Places.importPlan(assert(decoded), bad)
end

local function collection(name, id, title, x, y)
    return { t = "collection", name = name, total = 1, members = {
        { kind = "saved", key = "saved:" .. id, id = id, title = title, x = x, y = y } } }
end

test("a cancelled import preview does not bind a later foreign collection's saved marker", function()
    local localPlace = garage()
    local preview = plan("preview.txt", { t = "place", name = "Garage", x = 50, y = 60, z = 0, id = 17 })
    eq(#preview.places, 0) eq(preview.already, 1)
    -- Closing the confirmation leaves importApply uncalled. A different export uses the same old id.
    local incoming = plan("different.txt", collection("Their trip", 17, "Cabin", 450, 470))
    assert(Places.importApply(incoming))
    local member = Places.collections[1].members[1]
    eq(member.title, "Cabin", "the later collection must not turn a foreign marker into our Garage")
    eq(member.x, 450) eq(member.y, 470) eq(member.id, nil)
    eq(Places.list[1], localPlace) eq(#Places.list, 1)
end)

test("an accepted import still resolves a member matched to an existing marker in that file", function()
    local localPlace = garage()
    local incoming = plan("matching.txt", { t = "place", name = "Garage", x = 50, y = 60, z = 0, id = 17 },
        collection("Their garage", 17, "Garage", 50, 60))
    eq(incoming.already, 1) eq(#incoming.places, 0)
    assert(Places.importApply(incoming))
    local member = Places.collections[1].members[1]
    eq(member.id, localPlace.id) eq(member.key, "saved:" .. localPlace.id)
    eq(member.title, "Garage") eq(#Places.list, 1)
end)

test("an accepted import still points at a newly imported marker under its new local id", function()
    local localPlace = garage()
    local incoming = plan("new-place.txt", { t = "place", name = "Shed", x = 150, y = 160, z = 1, id = 17 },
        collection("The shed", 17, "Shed", 150, 160))
    eq(incoming.already, 0) eq(#incoming.places, 1)
    assert(Places.importApply(incoming))
    local marker = Places.list[2]
    eq(marker.name, "Shed") eq(marker.id, localPlace.id + 1) eq(marker.z, 1)
    local member = Places.collections[1].members[1]
    eq(member.id, marker.id) eq(member.key, "saved:" .. marker.id)
end)

T.finish()
