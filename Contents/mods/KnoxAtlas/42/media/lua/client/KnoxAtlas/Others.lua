-- Where and when other players were, as far as this client could tell (RSP-05). Plain Lua, tested
-- outside the game; Game reads the players the engine has loaded for this client (getOnlinePlayers
-- on a client: the local players and the remote ones the server is still sending, see
-- docs/developing.md) and gives each one here. Only in multiplayer.
--
-- What is kept is the place, not the player: no name, no id. A place is an area of CELL tiles,
-- and also the building the player stood in, so a big building counts as one place wherever in it
-- they were. Each place holds a few spans of world hours in which someone was seen there, as one
-- flat list { from1, to1, from2, to2, ... }; a sighting within GAP hours of the last one in that
-- place lengthens that span. A place's spans are only what was seen.
--
-- What has to go is not forgotten as if it never was: it is kept, coarsely, as let go. Past SPANS
-- spans a place's oldest goes to its region (REGION tiles); past MOST places the one seen longest
-- ago goes there whole; past MOST_REGIONS regions the one let go into longest ago goes to a few
-- spans for the whole world. Spans of what was let go may be merged (wider: "not known" more often,
-- never "seen" for time nobody saw).
--
-- What it answers is whether another player was seen in or near a place within an interval:
-- "seen", or "unseen", which is not "no one was there" (a player beyond the area the server sends,
-- or any time this client was not in the world, cannot be ruled out), or "lost" when nothing kept
-- says so but what was seen near there then was let go.
local Others = {}

Others.CELL = 16          -- tiles; two of the game's 8-tile chunks
Others.NEAR = 24          -- tiles around a container that count as near (the cells that reach that far)
Others.REGION = 128       -- tiles; where what was let go is kept
Others.GAP = 0.25         -- world hours: seen again in a place within this is the same span
Others.SPANS = 8          -- spans kept a place, a region, and for the whole world, at most
Others.MOST = 600         -- places kept at most
Others.MOST_REGIONS = 200 -- regions of what was let go kept at most

local floor, abs, min, max = math.floor, math.abs, math.min, math.max

-- As whole numbers whatever the number type prints as (Json.lua writes whole numbers the same way).
local function cellKey(cx, cy) return string.format("c%d,%d", cx, cy) end
local function regionKey(x, y) return string.format("r%d,%d", floor(x / Others.REGION), floor(y / Others.REGION)) end
local function buildingKey(id) return "b" .. tostring(id) end

local function bump() Others.dirty = true Others.version = (Others.version or 0) + 1 end

-- A level of places: { places = { [key] = spans }, count, most, and a queue of keys in the order
-- they were last renewed }. A place's own entry is the one whose time is its `q`; others are stale
-- and skipped. Letting go looks at the head and puts back at the tail a place renewed since (its
-- latest end is later than its entry): usually a few entries, at worst once round the queue when
-- every place was renewed since it was queued.
local function level(most) return { places = {}, count = 0, most = most, qk = {}, qa = {}, qh = 1, qt = 0 } end

local function latestOf(spans)
    local latest = spans[2]
    for i = 4, #spans, 2 do if spans[i] > latest then latest = spans[i] end end
    return latest
end

local function compact(L)
    local qk, qa, n = {}, {}, 0
    for i = L.qh, L.qt do
        local k, a = L.qk[i], L.qa[i]
        local s = k and L.places[k]
        if s and s.q == a then n = n + 1 qk[n], qa[n] = k, a end
    end
    L.qk, L.qa, L.qh, L.qt = qk, qa, 1, n
end

local function enqueue(L, key, at)
    L.qt = L.qt + 1
    L.qk[L.qt], L.qa[L.qt] = key, at
    L.places[key].q = at
    -- Entries made stale by renewals pile up only so far before the queue is rebuilt from what is live.
    if L.qt - L.qh + 1 > 4 * L.most + 64 then compact(L) end
end

-- The key of the place seen longest ago, taken off the queue; nil when there is none.
local function oldest(L)
    while L.qh <= L.qt do
        local i = L.qh
        local k, a = L.qk[i], L.qa[i]
        L.qk[i], L.qa[i] = nil, nil
        L.qh = i + 1
        local s = k and L.places[k]
        if s and s.q == a then
            local latest = latestOf(s)
            if latest <= a then return k end
            enqueue(L, k, latest)
        end
    end
    return nil
end

-- Spans of what was let go: added, and past the most the two closest merged into one covering both.
local function widen(spans, from, to)
    spans[#spans + 1], spans[#spans + 2] = from, to
    while #spans > Others.SPANS * 2 do
        local best, gap = nil, nil
        for i = 1, #spans - 3, 2 do
            for j = i + 2, #spans - 1, 2 do
                local g = max(spans[i], spans[j]) - min(spans[i + 1], spans[j + 1])
                if not gap or g < gap then best, gap = { i, j }, g end
            end
        end
        local i, j = best[1], best[2]
        spans[i], spans[i + 1] = min(spans[i], spans[j]), max(spans[i + 1], spans[j + 1])
        table.remove(spans, j + 1)
        table.remove(spans, j)
    end
end

-- A region let go entirely: its spans go to the whole world's.
local function dropRegion()
    local R = Others.regions
    local k = oldest(R)
    if not k then return end
    local s = R.places[k]
    for i = 1, #s, 2 do widen(Others.gaps, s[i], s[i + 1]) end
    R.places[k] = nil
    R.count = R.count - 1
end

-- What was seen in a place from `from` to `to`, let go: kept as such in the region `rk`.
local function letGo(rk, from, to)
    local R = Others.regions
    local s = R.places[rk]
    if not s then
        if R.count >= R.most then dropRegion() end
        s = {}
        R.places[rk] = s
        R.count = R.count + 1
        widen(s, from, to)
        enqueue(R, rk, to)
    else
        widen(s, from, to)
    end
end

local function dropPlace()
    local P = Others.fine
    local k = oldest(P)
    if not k then return end
    local s = P.places[k]
    for i = 1, #s, 2 do letGo(s.r, s[i], s[i + 1]) end
    P.places[k] = nil
    P.count = P.count - 1
end

local function mark(key, rk, now)
    local P = Others.fine
    local spans = P.places[key]
    if not spans then
        if P.count >= P.most then dropPlace() end
        spans = { now, now, r = rk }
        P.places[key] = spans
        P.count = P.count + 1
        enqueue(P, key, now)
        bump()
        return true
    end
    local n = #spans
    local from, to = spans[n - 1], spans[n]
    if now >= from and now - to <= Others.GAP then
        if now > to then spans[n] = now bump() end
        return false
    end
    -- A clock that went back (a server restored from a backup) starts a span of its own too.
    spans[n + 1], spans[n + 2] = now, now
    -- Past the most spans, the one that ended first is let go (to the region), not merged: a place's
    -- spans say only what was seen.
    if #spans > Others.SPANS * 2 then
        local first = 1
        for i = 3, #spans - 1, 2 do if spans[i + 1] < spans[first + 1] then first = i end end
        letGo(spans.r, spans[first], spans[first + 1])
        table.remove(spans, first + 1)
        table.remove(spans, first)
    end
    bump()
    return true
end

-- Another player seen at (x, y), in the building with id `building` (nil when outside or not
-- known), at `now` (world hours). Returns how many places started a new span.
function Others.saw(x, y, building, now)
    local rk, n = regionKey(x, y), 0
    if mark(cellKey(floor(x / Others.CELL), floor(y / Others.CELL)), rk, now) then n = n + 1 end
    if building ~= nil and mark(buildingKey(building), rk, now) then n = n + 1 end
    return n
end

local function overlaps(spans, since, at)
    if not spans then return nil end
    local latest = nil
    for i = 1, #spans, 2 do
        if spans[i] <= at and spans[i + 1] >= since and (not latest or spans[i + 1] > latest) then latest = spans[i + 1] end
    end
    return latest
end

-- Was another player seen in or near a container at (x, y) in the building `building` (nil when
-- outside) between the world hours `since` and `at`? Near is within NEAR tiles (the cells that reach
-- that far, so up to NEAR + CELL), or anywhere in the same building. Returns "seen" and the latest
-- time seen within the interval, "lost" when nothing kept says so but what was seen near there then
-- was let go, or "unseen" (not known: see the top of this file).
function Others.near(x, y, building, since, at)
    if type(since) ~= "number" or type(at) ~= "number" then return "unseen", nil end
    if since > at then since, at = at, since end
    local P, latest = Others.fine, nil
    if building ~= nil then latest = overlaps(P.places[buildingKey(building)], since, at) end
    local C, d = Others.CELL, Others.NEAR
    for cx = floor((x - d) / C), floor((x + d) / C) do
        for cy = floor((y - d) / C), floor((y + d) / C) do
            local t = overlaps(P.places[cellKey(cx, cy)], since, at)
            if t and (not latest or t > latest) then latest = t end
        end
    end
    if latest then return "seen", latest end
    local R, G = Others.regions, Others.REGION
    for rx = floor((x - d) / G), floor((x + d) / G) do
        for ry = floor((y - d) / G), floor((y + d) / G) do
            if overlaps(R.places[string.format("r%d,%d", rx, ry)], since, at) then return "lost", nil end
        end
    end
    if overlaps(Others.gaps, since, at) then return "lost", nil end
    return "unseen", nil
end

-- How many places are kept (for the log).
function Others.size() return Others.fine.count end

-- Kept with the world (see Game.KEPT): a row a place and a region, and one for the whole world.
local function spanRows(rows, t, places)
    local keys = {}
    for k in pairs(places) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do
        local src, s = places[k], {}
        for i, v in ipairs(src) do s[i] = v end
        rows[#rows + 1] = { t = t, k = k, s = s, r = src.r }
    end
end
function Others.rows()
    local rows = {}
    spanRows(rows, "place", Others.fine.places)
    spanRows(rows, "region", Others.regions.places)
    if #Others.gaps > 0 then
        local s = {}
        for i, v in ipairs(Others.gaps) do s[i] = v end
        rows[#rows + 1] = { t = "gaps", s = s }
    end
    return rows
end

-- The same rows as a job, for saving during play: step, and a table that then holds `rows`. The keys
-- are taken in one step, then ROWS_STEP rows a step. Places come before regions and the world's spans,
-- so a place let go while this runs is still written, in its region (or twice: no harm); one seen
-- for the first time while it runs is written next time (it marks the store to be written again).
Others.ROWS_STEP = 50
function Others.rowsJob()
    local out, keys, i, rows = {}, nil, 1, {}
    return function()
        if not keys then
            keys = {}
            for k in pairs(Others.fine.places) do keys[#keys + 1] = { "place", k } end
            for k in pairs(Others.regions.places) do keys[#keys + 1] = { "region", k } end
            return false
        end
        local stop = math.min(#keys, i + Others.ROWS_STEP - 1)
        for j = i, stop do
            local t, k = keys[j][1], keys[j][2]
            local src = (t == "place" and Others.fine or Others.regions).places[k]
            if src then
                local s = {}
                for n, v in ipairs(src) do s[n] = v end
                rows[#rows + 1] = { t = t, k = k, s = s, r = src.r }
            end
        end
        i = stop + 1
        if i <= #keys then return false end
        if #Others.gaps > 0 then
            local s = {}
            for n, v in ipairs(Others.gaps) do s[n] = v end
            rows[#rows + 1] = { t = "gaps", s = s }
        end
        out.rows = rows
        return true
    end, out
end

local function finite(v) return type(v) == "number" and v == v and v > -1e12 and v < 1e12 end

-- Pairs of numbers, each from <= to, no more than the most kept.
local function spansOk(s)
    if type(s) ~= "table" or #s < 2 or #s % 2 ~= 0 or #s > Others.SPANS * 2 then return false end
    for i = 1, #s, 2 do
        if not finite(s[i]) or not finite(s[i + 1]) or s[i] > s[i + 1] then return false end
    end
    return true
end
local function region(k) return type(k) == "string" and string.match(k, "^r%-?%d+,%-?%d+$") ~= nil end

-- For Store.load: a row that makes no sense is set aside, not dropped.
function Others.accept(row)
    if not spansOk(row.s) then return nil end
    if row.t == "place" and type(row.k) == "string" and (string.match(row.k, "^c%-?%d+,%-?%d+$") or string.match(row.k, "^b.+$")) and region(row.r) then return row end
    if row.t == "region" and region(row.k) then return row end
    if row.t == "gaps" then return row end
    return nil
end

function Others.load(rows)
    Others.reset()
    -- Places in the order they were last seen, so the one let go first is the one seen longest ago.
    local places, regions = {}, {}
    for _, row in ipairs(rows or {}) do
        if Others.accept(row) then
            if row.t == "place" then places[#places + 1] = row
            elseif row.t == "region" then regions[#regions + 1] = row
            else for i = 1, #row.s, 2 do widen(Others.gaps, row.s[i], row.s[i + 1]) end end
        end
    end
    table.sort(regions, function(a, b) return latestOf(a.s) < latestOf(b.s) end)
    for _, row in ipairs(regions) do for i = 1, #row.s, 2 do letGo(row.k, row.s[i], row.s[i + 1]) end end
    table.sort(places, function(a, b) return latestOf(a.s) < latestOf(b.s) end)
    local P = Others.fine
    for _, row in ipairs(places) do
        local s = P.places[row.k]
        if s then
            -- The same place twice (a file edited by hand): what both say was seen, the oldest past the most let go.
            for i = 1, #row.s, 2 do
                s[#s + 1], s[#s + 2] = row.s[i], row.s[i + 1]
            end
            while #s > Others.SPANS * 2 do
                local first = 1
                for i = 3, #s - 1, 2 do if s[i + 1] < s[first + 1] then first = i end end
                letGo(s.r, s[first], s[first + 1])
                table.remove(s, first + 1)
                table.remove(s, first)
            end
        else
            -- Past the most kept (a lower limit), the one seen longest ago is let go, as in play.
            if P.count >= P.most then dropPlace() end
            s = { r = row.r }
            for i, v in ipairs(row.s) do s[i] = v end
            P.places[row.k] = s
            P.count = P.count + 1
            enqueue(P, row.k, latestOf(s))
        end
    end
    Others.dirty = false
end

function Others.reset()
    Others.fine, Others.regions, Others.gaps = level(Others.MOST), level(Others.MOST_REGIONS), {}
    Others.dirty = false
    Others.version = (Others.version or 0) + 1
end
Others.reset()

return Others
