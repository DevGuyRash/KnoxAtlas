-- Gas stations near the route still to go, and what is known of their pumps.
--
-- Where the game has fuel pumps, from what the engine and the index hold (read from the engine,
-- see docs/developing.md):
--   a station is a building with a room of a kind the game names for one (Names.categories, the
--   "Gas station" kind), from the index, loaded or not;
--   a pump is an object whose sprite has the property `fuelAmount` (what IsoObject.getPipedFuelAmount
--   asks), found only on loaded squares, outside the building as well as in it.
-- A pump's fuel is what the game keeps in the object's own mod data under `fuelAmount`. The game
-- rolls that number the first time anything asks `getPipedFuelAmount`: with power it draws random
-- numbers, may add a sign object (addTileObject) to a neighbouring square, writes the level into
-- the mod data and transmits it (javap). That call is never made here: a pump with no number kept
-- is a pump whose fuel is NOT KNOWN, not empty and not full. Only the sandbox's "pumps never run
-- dry" (FuelStationGasInfinite) makes every pump known to have fuel.
--
-- Only what is left of the route counts: the line from where the player is on the leg being
-- followed (Route.remainingLine) to the end. A station is measured against that line, how far off
-- it (`off`) and how far along it (`ahead`); one behind the player is left out. With the range
-- the tank reaches (Fuel.assess `reach`), each station says whether it lies past the low end.
--
-- It is a job in steps: the distance of each station from the route (as Search does for `along`),
-- the survivors measured against the line left to go, then the nearest few looked at square by
-- square. A step is a count of units (one station measured, 8 segments, one square looked at) so
-- a step costs about the same wherever it lands. If the route changes while it works it starts
-- again; Gas.valid says whether a finished answer is still for the route as it is.
local Names = require "KnoxAtlas/Names"
local World = require "KnoxAtlas/World"
local Util = require "KnoxAtlas/Util"
local Gas = {
    -- The game and the route, set by Game.lua: the square at x, y, z (nil when not loaded), whether
    -- every pump has fuel, how far a point is from the whole route (and the work that took), the
    -- line still to go as flat points, and a number that changes when the route does.
    env = { square = function() return nil end, infinite = function() return false end, along = function() return nil end,
        line = function() return {} end, version = function() return nil end },
    PROP = "fuelAmount",
    SCAN = 6,       -- tiles round a station's building that are looked at for pumps
    REACH = 1500,   -- tiles from the route beyond which a station is not offered
    LIMIT = 8,      -- stations offered
    REFINE = 12,    -- stations nearest the route (by the whole route) that are measured against the line left to go
    UNITS = 40,     -- units of work a step
    COST = { station = 1, along = 1, alongWork = 16, segments = 8, square = 1 },
}

local function stationRooms()
    for _, category in ipairs(Names.categories) do
        if category.id == "fuel" then return category.rooms end
    end
    return {}
end

-- The pumps on one loaded square, added to `found` as { x, y, level }: level is the number the
-- game keeps for it, nil when none is kept (not known).
function Gas.pumpsOn(square, found)
    local list = square:getObjects()
    if not list then return end
    for i = 0, list:size() - 1 do
        local object = list:get(i)
        local sprite = object:getSprite()
        local props = sprite and sprite:getProperties()
        if props and props:has(Gas.PROP) then
            local level = nil
            -- hasModData first: getModData() makes the table on an object that has none.
            if object:hasModData() then
                local kept = object:getModData()[Gas.PROP]
                if type(kept) == "number" and kept >= 0 then level = kept end
            end
            found[#found + 1] = { x = square:getX(), y = square:getY(), level = level }
        end
    end
end

-- How far past the end of the tank's reach a station lies: nil when it is within it, "low" past the
-- low end of the range (it may not be reached), "range" past even the high end, "estimate" past the
-- one estimate there is when there is no range. `reach` = { lo, est, hi } tiles, or nil (not known).
function Gas.past(ahead, reach)
    if not reach then return nil end
    if reach.hi and ahead > reach.hi then return "range" end
    if reach.lo then
        if ahead > reach.lo then return "low" end
        return nil
    end
    if reach.est and ahead > reach.est then return "estimate" end
    return nil
end

-- The job: Gas.job(known, reach) returns the step function and a table that fills in. `known(b)` says
-- whether the player knows the building (an undiscovered place is not offered). When the step
-- returns true, out.list is { { building, off (tiles from the route still to go), ahead (tiles
-- along it), past, loaded, squares, skipped, pumps = { {x, y, level} } } } nearest along the route
-- first, at most Gas.LIMIT, out.found how many of the nearest Gas.REFINE were within reach and ahead, out.within how many were within reach of the whole route, out.behind how many
-- lay behind, and out.version the route's number when the answer was begun.
function Gas.job(known, reach)
    local out = { list = {}, found = 0, within = 0, behind = 0, restarts = 0 }
    local C = Gas.COST
    local rooms, r, i, seen, near, phase, look, sx, sy, line, cum, k, c
    local function begin()
        out.list, out.found, out.within, out.behind, out.version = {}, 0, 0, 0, Gas.env.version()
        rooms, r, i, seen, near, phase, look, sx, sy = stationRooms(), 1, 1, {}, {}, "measure", 0, nil, nil
        line, cum, k, c = nil, nil, 1, 1
    end
    begin()
    local function measure(units)
        while units < Gas.UNITS do
            local list = rooms[r] and World.byRoom[rooms[r]]
            if not rooms[r] then
                phase = "line"
                return units
            end
            if not list or not list[i] then r, i = r + 1, 1
            else
                local index = list[i]
                i = i + 1
                if not seen[index] then
                    seen[index] = true
                    local b = World.buildings[index]
                    units = units + C.station
                    if b and (not known or known(b)) then
                        local d, work = Gas.env.along(b.cx, b.cy)
                        units = units + C.along + math.floor((work or 0) / C.alongWork)
                        if d and d <= Gas.REACH then near[#near + 1] = { building = b, off = d, loaded = false, pumps = {}, squares = 0, skipped = 0 } end
                    end
                end
            end
        end
        return units
    end
    -- The line left to go and the length along it to each point.
    local function prepare(units)
        -- The nearest few by the whole route are the ones measured against what is left (Gas.REFINE).
        table.sort(near, function(a, b)
            if a.off ~= b.off then return a.off < b.off end
            return tostring(a.building.id) < tostring(b.building.id)
        end)
        out.within = #near
        for n = #near, Gas.REFINE + 1, -1 do near[n] = nil end
        line = Gas.env.line() or {}
        cum = { 0 }
        for p = 2, #line / 2 do cum[p] = cum[p - 1] + Util.dist(line[p * 2 - 3], line[p * 2 - 2], line[p * 2 - 1], line[p * 2]) end
        units = units + math.floor((#line / 2) / C.segments)
        phase, c, k = "refine", 1, 1
        for _, s in ipairs(near) do s.best = nil end
        return units
    end
    -- Each survivor against the line: the nearest point of it, how far along that is, and whether
    -- the station lies behind the start of it.
    local function refine(units)
        local points = #line / 2
        while units < Gas.UNITS do
            local s = near[c]
            if not s then
                local kept = {}
                for _, n in ipairs(near) do
                    if n.drop then out.behind = out.behind + 1
                    elseif n.best and n.best <= Gas.REACH then
                        n.off, n.ahead = n.best, n.aheadAt
                        n.past = Gas.past(n.ahead, reach)
                        kept[#kept + 1] = n
                    end
                end
                table.sort(kept, function(a, b)
                    if a.ahead ~= b.ahead then return a.ahead < b.ahead end
                    return tostring(a.building.id) < tostring(b.building.id)
                end)
                out.found = #kept
                for n = 1, math.min(#kept, Gas.LIMIT) do out.list[n] = kept[n] end
                phase, look = "look", 1
                return units
            end
            if points < 2 then
                -- A route with no line left (a single point): nothing is ahead.
                s.drop = false
                c = c + 1
            else
                local px, py = s.building.cx, s.building.cy
                local last = math.min(k + C.segments - 1, points - 1)
                for p = k, last do
                    local ax, ay, bx, by = line[p * 2 - 1], line[p * 2], line[p * 2 + 1], line[p * 2 + 2]
                    local d, _, _, t = Util.project(px, py, ax, ay, bx, by)
                    if not s.best or d < s.best then
                        s.best, s.aheadAt = d, cum[p] + t * (cum[p + 1] - cum[p])
                        -- Behind: nearest to the very start of the line, on the side away from where it goes.
                        s.drop = p == 1 and t == 0 and ((px - ax) * (bx - ax) + (py - ay) * (by - ay)) < 0
                    end
                end
                units = units + 1
                k = last + 1
                if k >= points then k, c = 1, c + 1 end
            end
        end
        return units
    end
    local function scan(units)
        while units < Gas.UNITS do
            local s = out.list[look]
            if not s then phase = "done" return units end
            local b = s.building
            if not sx then
                -- A station whose middle is not on a loaded square is not looked at: its pumps are not known.
                units = units + C.square
                if Gas.env.square(math.floor(b.cx), math.floor(b.cy), 0) == nil then look = look + 1
                else s.loaded, sx, sy = true, b.x - Gas.SCAN, b.y - Gas.SCAN end
            else
                local square = Gas.env.square(sx, sy, 0)
                units = units + C.square
                s.squares = s.squares + 1
                -- A square that is not there (outside what is loaded, or empty) is counted, not passed over.
                if square then Gas.pumpsOn(square, s.pumps) else s.skipped = s.skipped + 1 end
                sx = sx + 1
                if sx >= b.x2 + Gas.SCAN then
                    sx, sy = b.x - Gas.SCAN, sy + 1
                    if sy >= b.y2 + Gas.SCAN then sx, sy, look = nil, nil, look + 1 end
                end
            end
        end
        return units
    end
    local function step()
        -- The route changed under it: what was measured is of the old one.
        if out.version ~= Gas.env.version() then
            out.restarts = out.restarts + 1
            begin()
        end
        if phase == "measure" then measure(0)
        elseif phase == "line" then prepare(0)
        elseif phase == "refine" then refine(0)
        elseif phase == "look" then scan(0) end
        if phase == "look" and not out.list[look] then phase = "done" end
        return phase == "done"
    end
    return step, out
end

-- Whether a finished answer is still for the route as it is.
function Gas.valid(out) return out.version == Gas.env.version() end

-- What is known of a station's pumps, counted: { pumps = n, fuel = with fuel, empty, unknown }.
-- Where the sandbox says pumps never run dry every pump seen has fuel.
function Gas.count(station)
    local c = { pumps = #station.pumps, fuel = 0, empty = 0, unknown = 0 }
    local infinite = Gas.env.infinite()
    for _, p in ipairs(station.pumps) do
        if infinite or (p.level and p.level > 0) then c.fuel = c.fuel + 1
        elseif p.level == 0 then c.empty = c.empty + 1
        else c.unknown = c.unknown + 1 end
    end
    return c
end

-- The words for what is known of the pumps, nothing claimed that was not seen. Squares that were
-- not there are said: pumps on them were not counted.
function Gas.pumpsText(station, say)
    local infinite = Gas.env.infinite()
    if not station.loaded then
        if infinite then return say("gasNotLoadedInfinite") end
        return say("gasNotLoaded")
    end
    local c = Gas.count(station)
    local text
    if c.pumps == 0 then text = say("gasNoPumps")
    else text = say("gasPumps", tostring(c.pumps), tostring(c.fuel), tostring(c.empty), tostring(c.unknown)) end
    if station.skipped and station.skipped > 0 then text = text .. "; " .. say("gasPartly", tostring(station.skipped), tostring(station.squares)) end
    return text
end

-- Where a station lies along the route and against the tank's reach, in words: how far ahead, and
-- past which end of the range it is (nothing said when it is within reach or the reach is not known).
function Gas.aheadText(station, say, distance)
    local text = say("gasAhead", distance(station.ahead))
    if station.past == "range" then return text .. ", " .. say("gasPastRange") end
    if station.past == "low" then return text .. ", " .. say("gasPastLow") end
    if station.past == "estimate" then return text .. ", " .. say("gasPastEstimate") end
    return text
end

return Gas
