-- The memory's tidy (Memory.tidyJob) runs over many frames while the player plays. Things the player does meanwhile must
-- not make it let go of what it should keep: a limit raised, a container marked theirs and unmarked, a vehicle claimed, and
-- a row read from another cell's file must never take a protected record with it. Each case was reproduced against 2.4.1's
-- tidy by the reviews of the optimization pass; the expected values are worked out by hand from the scenario of each test.
--   lua5.1 tests/run.lua "" tidy_defects
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq
T.quietLog()

local files = {}
T.installGame({ files = function() return files end })
local Store = require "KnoxAtlas/Store"
local Memory = require "KnoxAtlas/Memory"

local function fresh()
    files = {}
    Store.root = "KnoxAtlas/"
    Store.open(100)
    Memory.reset()
end

-- A container at a square, looked into at hour `at`.
local function crate(key, x, y, at, extra)
    local c = { key = key, x = x, y = y, z = 0, type = "crate", building = "b1", room = "kitchen", rid = "r-" .. key,
        items = { ["Base.Nails"] = 1 }, count = 1, at = at, looted = false }
    for k, v in pairs(extra or {}) do c[k] = v end
    return c
end

-- Runs the job to its end, calling `between(n)` before each call n.
local function run(job, between)
    local n = 0
    repeat
        n = n + 1
        if between then between(n) end
        assert(n < 100000, "a tidy that does not end")
    until job()
    return n
end

local savedLimit, savedOthers = Memory.LIMIT, Memory.OTHERS

test("the limit raised while the tidy runs: nothing more goes once all that is left fits", function()
    fresh()
    Memory.LIMIT = 1000
    -- 1,201 containers, one to a cell (300 tiles), container i looked into at hour 24i (day i): 201 are over the limit.
    for i = 1, 1201 do Memory.observe(crate("c" .. i, (i % 60) * 300 + 5, math.floor(i / 60) * 300 + 5, i * 24), true) end
    eq(Memory.total, 1201)
    -- Control: left alone, it lets go of exactly the 201 oldest.
    run(Memory.tidyJob())
    eq(Memory.total, 1000, "the 201 over the limit")
    eq(Memory.find("c201", (201 % 60) * 300 + 5, math.floor(201 / 60) * 300 + 5), nil, "day 201 went")
    eq(Memory.find("c202", (202 % 60) * 300 + 5, math.floor(202 / 60) * 300 + 5) ~= nil, true, "day 202 stayed")
    -- Again, but once 15 have gone the player raises the limit to 2,000: the 1,186 left all fit, so none more goes.
    fresh()
    Memory.LIMIT = 1000
    for i = 1, 1201 do Memory.observe(crate("c" .. i, (i % 60) * 300 + 5, math.floor(i / 60) * 300 + 5, i * 24), true) end
    run(Memory.tidyJob(), function() if Memory.total <= 1201 - 15 then Memory.LIMIT = 2000 end end)
    eq(Memory.total, 1186, "15 went before the limit was raised, none after")
    Memory.LIMIT = savedLimit
end)

test("a container marked the player's while the days were counted and unmarked after: never more go than are over the limit", function()
    fresh()
    Memory.LIMIT = 3
    -- Four containers in one cell, looked into on days 0, 1, 2 and 3: one is over the limit.
    for d = 0, 3 do Memory.observe(crate("d" .. d, 10 + d, 10, d * 24 + 1), true) end
    local zero = Memory.find("d0", 10, 10)
    zero.mine = true
    -- The job, worked out from Memory.tidyJob: call 1 lists the vehicles, call 2 counts the cell (day 0 is the player's, so
    -- not counted: the day to go to is day 1, one of it), call 3 finds that day, call 4 lets go. Day 0 is unmarked after
    -- the count, so it is loose again, and older than the day found.
    run(Memory.tidyJob(), function(n) if n == 3 then zero.mine = nil end end)
    eq(Memory.total, 3, "exactly the one over the limit went")
    eq(Memory.find("d2", 12, 10) ~= nil, true, "day 2 stayed") eq(Memory.find("d3", 13, 10) ~= nil, true, "day 3 stayed")
    local gone = (Memory.find("d0", 10, 10) == nil and 1 or 0) + (Memory.find("d1", 11, 10) == nil and 1 or 0)
    eq(gone, 1, "one of days 0 and 1 went, not both")
    Memory.LIMIT = savedLimit
end)

test("a container marked the player's while the tidy runs stays", function()
    fresh()
    Memory.LIMIT = 2
    for d = 0, 3 do Memory.observe(crate("m" .. d, 10 + d, 10, d * 24 + 1), true) end
    -- Days 0 and 1 are to go. Day 0 is marked the player's after the count (call 3), before anything goes.
    run(Memory.tidyJob(), function(n) if n == 3 then Memory.find("m0", 10, 10).mine = true end end)
    eq(Memory.find("m0", 10, 10) ~= nil, true, "the player's own stays")
    eq(Memory.find("m1", 11, 10), nil, "day 1 went")
    Memory.LIMIT = savedLimit
end)

test("a row read from another cell's file never takes the protected record in its place with it", function()
    fresh()
    Memory.LIMIT = 1
    -- The player's own container at (301, 1), in cell 1_0, and a newer loose one far away so that one is over the limit.
    Memory.observe(crate("x", 301, 1, 50, { mine = true }), true)
    Memory.observe(crate("y", 4000, 4000, 900), true)
    local own = Memory.find("x", 301, 1)
    eq(own.mine, true)
    -- An older, loose copy of the same container as a row of cell 0_0's file would be read in (Memory.loadJob files a row
    -- under the cell of the file it was read from, whatever its coordinates).
    local copy = crate("x", 301, 1, 10)
    Memory.cells["0_0"] = Memory.cells["0_0"] or {}
    Memory.cells["0_0"]["x"] = copy
    Memory.total = Memory.total + 1
    run(Memory.tidyJob())
    eq(Memory.find("x", 301, 1), own, "the player's own is still in its slot")
    eq(Memory.forget(copy), false, "the copy is not what is in that slot, so it cannot be let go in its place")
    eq(Memory.find("x", 301, 1), own)
    Memory.LIMIT = savedLimit
end)

test("a vehicle claimed while the tidy runs stays, with what it carries", function()
    fresh()
    Memory.OTHERS = 1
    -- Two vehicles not the player's, seen at hours 10 and 20: one more than the one allowed.
    local function vehicle(key, at, own) return { key = key, x = 100, y = 100, z = 0, script = "Base.CarNormal", at = at, own = own } end
    -- Control: left alone, the older goes and the newer stays.
    Memory.rememberVehicle(vehicle("old", 10)) Memory.rememberVehicle(vehicle("new", 20))
    run(Memory.tidyJob())
    eq(Memory.vehicles["old"], nil, "the older went") eq(Memory.vehicles["new"] ~= nil, true, "the newer stayed")
    -- Again; after the vehicles are listed (call 1) the player claims the older one: then one only is not theirs, which is
    -- allowed, so none goes.
    fresh()
    Memory.rememberVehicle(vehicle("old", 10)) Memory.rememberVehicle(vehicle("new", 20))
    run(Memory.tidyJob(), function(n) if n == 2 then Memory.rememberVehicle(vehicle("old", 30, true)) end end)
    eq(Memory.vehicles["old"] ~= nil and Memory.vehicles["old"].own, true, "the claimed one stays, the player's")
    eq(Memory.vehicles["new"] ~= nil, true, "and the other, the one allowed")
    Memory.OTHERS = savedOthers
end)

T.finish()
