-- Where and when other players were, as far as this client could tell (RSP-05). Plain Lua, tested
-- outside the game; Game reads the players the engine has loaded for this client (getOnlinePlayers
-- on a client: the local players and the remote ones the server is still sending, see
-- docs/developing.md) and gives each one here. Only in multiplayer.
--
-- What is kept is the place, not the player: no name, no id. A place is an area of CELL tiles,
-- and also the building the player stood in, so a big building counts as one place wherever in it
-- they were. Each place holds a few spans of world hours in which someone was seen there, as one
-- flat list { from1, to1, from2, to2, ... }; a sighting within GAP hours of the last one in that
-- place lengthens that span. Past SPANS spans, the two closest in time become one (wider, never
-- dropped: it can only say "possibly" more often). Past MOST places, the one whose latest span is
-- the oldest is let go, and `lost` remembers up to when something was let go.
--
-- What it answers is whether another player was seen in or near a place within an interval:
-- "seen", or "unseen", which is not "no one was there" (a player beyond the area the server sends,
-- or any time this client was not in the world, cannot be ruled out), or "lost" when the interval
-- reaches back to records that were let go.
local Others = { places = {}, count = 0, lost = nil, dirty = false, version = 0 }

Others.CELL = 16      -- tiles; two of the game's 8-tile chunks
Others.NEAR = 1       -- cells around a container that count as near (16 to 32 tiles)
Others.GAP = 0.25     -- world hours: seen again in a place within this is the same span
Others.SPANS = 8      -- spans kept a place at most
Others.MOST = 600     -- places kept at most

local floor = math.floor

-- As whole numbers whatever the number type prints as (Json.lua writes whole numbers the same way).
local function cellKey(cx, cy) return string.format("c%d,%d", cx, cy) end
local function buildingKey(id) return "b" .. tostring(id) end

local function bump() Others.dirty = true Others.version = Others.version + 1 end

-- The place whose latest span is the oldest is let go, and `lost` moves up to its end.
local function latestOf(spans)
    local latest = spans[2]
    for i = 4, #spans, 2 do if spans[i] > latest then latest = spans[i] end end
    return latest
end

local function evict()
    local oldest, at = nil, nil
    for k, spans in pairs(Others.places) do
        local last = latestOf(spans)
        if not at or last < at then oldest, at = k, last end
    end
    if oldest then
        Others.places[oldest] = nil
        Others.count = Others.count - 1
        if not Others.lost or at > Others.lost then Others.lost = at end
    end
end

-- Past the most spans, the two next to each other with the shortest time between become one
-- that covers both (from the earlier start to the later end, whichever way the clock went).
local function squeeze(spans)
    while #spans > Others.SPANS * 2 do
        local best, gap = nil, nil
        for i = 1, #spans - 3, 2 do
            local g = math.abs(spans[i + 2] - spans[i + 1])
            if not gap or g < gap then best, gap = i, g end
        end
        local from = math.min(spans[best], spans[best + 2])
        local to = math.max(spans[best + 1], spans[best + 3])
        table.remove(spans, best + 3)
        table.remove(spans, best + 2)
        spans[best], spans[best + 1] = from, to
    end
end

local function mark(key, now)
    local spans = Others.places[key]
    if not spans then
        if Others.count >= Others.MOST then evict() end
        Others.places[key] = { now, now }
        Others.count = Others.count + 1
        bump()
        return true
    end
    local n = #spans
    local from, to = spans[n - 1], spans[n]
    if now >= from and now - to <= Others.GAP then
        if now > to then spans[n] = now Others.dirty = true end
        return false
    end
    -- A clock that went back (a server restored from a backup) starts a span of its own too.
    spans[n + 1], spans[n + 2] = now, now
    squeeze(spans)
    bump()
    return true
end

-- Another player seen at (x, y), in the building with id `building` (nil when outside or not
-- known), at `now` (world hours). Returns how many places started a new span.
function Others.saw(x, y, building, now)
    local n = 0
    if mark(cellKey(floor(x / Others.CELL), floor(y / Others.CELL)), now) then n = n + 1 end
    if building ~= nil and mark(buildingKey(building), now) then n = n + 1 end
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
-- outside) between the world hours `since` and `at`? Returns "seen" and the latest time seen
-- within the interval, "lost" when nothing kept says so but the interval reaches back to what was
-- let go, or "unseen" (not known: see the top of this file).
function Others.near(x, y, building, since, at)
    if type(since) ~= "number" or type(at) ~= "number" then return "unseen", nil end
    if since > at then since, at = at, since end
    local latest = building ~= nil and overlaps(Others.places[buildingKey(building)], since, at) or nil
    local cx, cy = floor(x / Others.CELL), floor(y / Others.CELL)
    for dx = -Others.NEAR, Others.NEAR do
        for dy = -Others.NEAR, Others.NEAR do
            local t = overlaps(Others.places[cellKey(cx + dx, cy + dy)], since, at)
            if t and (not latest or t > latest) then latest = t end
        end
    end
    if latest then return "seen", latest end
    if Others.lost and since <= Others.lost then return "lost", nil end
    return "unseen", nil
end

-- Kept with the world (see Game.KEPT): a row a place, and one for what was let go.
function Others.rows()
    local keys = {}
    for k in pairs(Others.places) do keys[#keys + 1] = k end
    table.sort(keys)
    local rows = {}
    for _, k in ipairs(keys) do
        local s = {}
        for i, v in ipairs(Others.places[k]) do s[i] = v end
        rows[#rows + 1] = { t = "place", k = k, s = s }
    end
    if Others.lost then rows[#rows + 1] = { t = "lost", at = Others.lost } end
    return rows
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

-- For Store.load: a row that makes no sense is set aside, not dropped.
function Others.accept(row)
    if row.t == "place" and type(row.k) == "string" and (string.match(row.k, "^c%-?%d+,%-?%d+$") or string.match(row.k, "^b.+$")) and spansOk(row.s) then return row end
    if row.t == "lost" and finite(row.at) then return row end
    return nil
end

function Others.load(rows)
    Others.places, Others.count, Others.lost = {}, 0, nil
    for _, row in ipairs(rows or {}) do
        if Others.accept(row) then
            if row.t == "lost" then
                if not Others.lost or row.at > Others.lost then Others.lost = row.at end
            elseif not Others.places[row.k] then
                -- Past the most kept (a lower limit, or a file edited by hand), the oldest goes.
                if Others.count >= Others.MOST then evict() end
                local s = {}
                for i, v in ipairs(row.s) do s[i] = v end
                Others.places[row.k] = s
                Others.count = Others.count + 1
            end
        end
    end
    Others.dirty = false
    Others.version = Others.version + 1
end

function Others.reset()
    Others.places, Others.count, Others.lost, Others.dirty = {}, 0, nil, false
    Others.version = Others.version + 1
end

return Others
