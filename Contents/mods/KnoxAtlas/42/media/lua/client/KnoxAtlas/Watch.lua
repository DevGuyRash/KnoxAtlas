-- Watches the native loot window and transfers, and turns what the player can
-- actually see into Memory observations. Nothing here opens, requests or moves
-- anything.
local Memory = require "KnoxAtlas/Memory"
local World = require "KnoxAtlas/World"
local Names = require "KnoxAtlas/Names"
local Log = require "KnoxAtlas/Log"
local Snap = require "KnoxAtlas/Snap"
local Options = require "KnoxAtlas/Options"
local Util = require "KnoxAtlas/Util"
local Work = require "KnoxAtlas/Work"
local Vehicles = require "KnoxAtlas/Vehicles"
local Watch = { visit = nil }

-- In multiplayer contents arrive a moment after the container is first shown.
local SETTLE_SP, SETTLE_MP = 150, 1200

-- Only things that stay put can be remembered by position.
local function fixture(container)
    local parent = container:getParent()
    if not parent or container:getType() == "floor" then return nil, "no fixed parent" end
    if container:getContainingItem() then return nil, "inside an item" end
    if instanceof(parent, "IsoDeadBody") then return nil, "corpse" end
    if instanceof(parent, "IsoPlayer") or instanceof(parent, "IsoGameCharacter") then return nil, "character" end
    local sq = parent:getSquare()
    if not sq then return nil, "no square" end
    return parent, nil, sq
end

-- Position, type, and which one of that type on the square: survives restarts
-- and sprite changes, unlike object pointers and indexes.
function Watch.key(container)
    local part = container:getVehiclePart()
    if part then
        local vehicle = part:getVehicle()
        if not vehicle or container:getContainingItem() then return nil, "not cargo" end
        return "v" .. tostring(vehicle:getKeyId()) .. ":" .. part:getId()
    end
    local parent, why, sq = fixture(container)
    if not parent then return nil, why end
    local ctype, nth, objects = container:getType(), 0, sq:getObjects()
    for i = 0, objects:size() - 1 do
        local o = objects:get(i)
        for c = 0, o:getContainerCount() - 1 do
            local other = o:getContainerByIndex(c)
            if other == container then
                return tostring(sq:getX()) .. "," .. tostring(sq:getY()) .. "," .. tostring(sq:getZ()) .. ":" .. ctype .. ":" .. tostring(nth), nil, sq, parent
            end
            if other:getType() == ctype then nth = nth + 1 end
        end
    end
    return nil, "not on its square"
end

function Watch.record(container)
    local key, _, sq = Watch.key(container)
    return key and sq and Memory.find(key, sq:getX(), sq:getY()) or nil, key
end

local function contents(container)
    local items, counts = container:getItems(), {}
    for i = 0, items:size() - 1 do
        local t = items:get(i):getFullType()
        counts[t] = (counts[t] or 0) + 1
    end
    return counts, items:size()
end

local function describe(container, key, sq, parent)
    local counts, n = contents(container)
    local room, building = sq:getRoom(), sq:getBuilding()
    local b = building and World.fromDef(building:getDef()) or nil
    return { key = key, x = sq:getX(), y = sq:getY(), z = sq:getZ(), type = container:getType(),
        name = container:getCustomName() or nil, room = room and room:getName() or nil, building = b and b.id or nil, items = counts, count = n,
        at = getGameTime():getWorldAgeHours(), looted = container:isHasBeenLooted(), playerMade = instanceof(parent, "IsoThumpable") or nil }
end

-- Counts the containers in a building so "4 of 9" means something. Room by room in
-- the background: a mall has thousands of squares.
function Watch.survey(square, done)
    local building = square and square:getBuilding()
    local def = building and building:getDef()
    local b = World.fromDef(def)
    if not b or Work.busy("survey") then return b end
    local rooms, r, known = def:getRooms(), 0, 0
    Work.add("survey", function()
        if r >= rooms:size() then return true end
        local room = rooms:get(r):getIsoRoom()
        r = r + 1
        if not room then return false end
        -- IsoRoom.containers stays empty for loaded rooms, so look at the squares.
        local squares = room:getSquares()
        for q = 0, squares:size() - 1 do
            local objects = squares:get(q):getObjects()
            for o = 0, objects:size() - 1 do
                local object = objects:get(o)
                if not instanceof(object, "IsoWorldInventoryObject") then known = known + object:getContainerCount() end
            end
        end
        return false
    end, function()
        local state = Memory.building(b.id)
        -- A half-loaded building may only raise the count, never lower it.
        local loaded = def:isFullyStreamedIn()
        if loaded or known > ((state and state.known) or 0) then state = Memory.markBuilding(b.id, "known", known) end
        Log.debug("building", { what = "counted", title = World.title(b), id = b.id, known = known, seen = state and state.seen or 0, loaded = loaded })
        if done then done() end
    end)
    return b
end

-- A vehicle's trunk or seat, remembered with the vehicle wherever it ends up.
local function seeCargo(container, why, fresh)
    local part = container:getVehiclePart()
    local vehicle = part and part:getVehicle()
    if not vehicle or container:getContainingItem() then return nil, "not cargo" end
    local v = Vehicles.find(vehicle) or Memory.rememberVehicle(Vehicles.describe(vehicle))
    local counts, n = contents(container)
    local old = v.cargo and v.cargo[part:getId()]
    local change = nil
    if old and fresh then
        local added, removed = Memory.diff(old.items, counts)
        if not (Util.isEmpty(added) and Util.isEmpty(removed)) then change = { at = getGameTime():getWorldAgeHours(), since = old.at, added = added, removed = removed } end
    end
    local record = Memory.observeCargo(v, part:getId(), { key = "v" .. v.key .. ":" .. part:getId(), x = v.x, y = v.y, z = 0, type = container:getType(), vehicle = v.key,
        items = counts, count = n, at = getGameTime():getWorldAgeHours(), change = change or (old and old.change) or nil })
    if fresh or not old or old.count ~= n then Log.debug("seen", { why = why, key = record.key, fresh = fresh, container = Snap.container(container), change = change }) end
    return record, change
end

local function see(container, why, fresh)
    if container:getVehiclePart() then return seeCargo(container, why, fresh) end
    local key, skip, sq, parent = Watch.key(container)
    if not key then return nil, skip end
    local record, change, old = Memory.observe(describe(container, key, sq, parent), fresh)
    local sameAsBefore = old and old.count == record.count and not change and Util.isEmpty((Memory.diff(old.items, record.items)))
    if fresh or not sameAsBefore then
        Log.write(change and "I" or "D", "seen", { why = why, key = key, fresh = fresh, container = Snap.container(container), room = record.room, building = record.building,
            hoursSince = old and (record.at - old.at), change = change and { added = change.added, removed = change.removed } or nil })
    end
    return record, change
end
Watch.see = see

-- The container whose contents are on screen for this player, if any.
function Watch.shown(playerNum)
    local page = getPlayerLoot(playerNum)
    if not page or not page:isReallyVisible() or page.isCollapsed then return nil end
    local pane = page.inventoryPane
    return pane and pane.inventory, page
end

-- Called a few times a second.
function Watch.tick(player)
    if not Options.get("remember") or player:isDead() or player:isAsleep() then Watch.visit = nil return end
    local container = Watch.shown(player:getPlayerNum())
    local visit = Watch.visit
    local now = getTimestampMs()
    if not container then
        if visit and visit.counted then Log.debug("visit", { what = "ended", key = visit.key, ms = now - visit.began, items = visit.items }) end
        Watch.visit = nil
        return
    end
    if not visit or visit.container ~= container then
        if visit and visit.counted then Log.debug("visit", { what = "ended", key = visit.key, ms = now - visit.began, items = visit.items }) end
        local key, skip = Watch.key(container)
        visit = { container = container, key = key, skip = skip, began = now, counted = false }
        Watch.visit = visit
        Log.debug("visit", { what = key and "started" or "not tracked", key = key, why = skip, type = container:getType(), explored = container:isExplored(), looted = container:isHasBeenLooted() })
    end
    if not visit.key then return end
    if now - visit.began < (isClient() and SETTLE_MP or SETTLE_SP) then return end
    if not container:isExplored() then return end
    local size = container:getItems():size()
    if visit.counted and size == visit.items and now - visit.checked < 2000 then return end
    local first = not visit.counted
    local record, change = see(container, first and "opened" or "still open", first)
    visit.counted, visit.items, visit.checked = true, size, now
    if first and record and record.building then
        Memory.markBuilding(record.building, "last", record.at)
        local state = Memory.building(record.building)
        if not (state and state.known) then Watch.survey(container:getSourceGrid()) end
    end
    if change and Watch.onChange then Watch.onChange(record, change) end
end

-- Marks buildings as entered.
function Watch.position(player)
    local sq = player:getCurrentSquare()
    local building = sq and sq:getBuilding()
    local b = building and World.fromDef(building:getDef()) or nil
    if b == Watch.inside then return end
    if b then
        local state = Memory.building(b.id)
        local first = not (state and state.entered)
        Memory.markBuilding(b.id, "entered", (state and state.entered) or getGameTime():getWorldAgeHours())
        Watch.survey(sq)
        Log.info("building", { what = "entered", first = first, title = World.title(b), id = b.id, rooms = b.roomCount, known = state and state.known, seen = state and state.seen })
    elseif Watch.inside then
        Log.info("building", { what = "left", title = World.title(Watch.inside), id = Watch.inside.id })
    end
    Watch.inside = b
end

-- Transfers can touch containers that are not on screen (looting mods, "put in"
-- options), so both ends are looked at again once the game says it is done.
function Watch.installTransfers()
    if Watch.transferHooked or not ISInventoryTransferAction then return end
    Watch.transferHooked = true
    local perform = ISInventoryTransferAction.perform
    ISInventoryTransferAction.perform = function(self, ...)
        local src, dest, item, player = self.srcContainer, self.destContainer, self.item, self.character
        local before = nil
        Log.guard("transfer:before", function()
            if not (src and dest and item and player and player:isLocalPlayer()) then return end
            before = { item = Snap.item(item), from = src:getType(), to = dest:getType(), fromItems = src:getItems():size(), toItems = dest:getItems():size() }
        end)
        local result = perform(self, ...)
        if before then
            Log.guard("transfer:after", function()
                before.fromAfter, before.toAfter = src:getItems():size(), dest:getItems():size()
                before.moved = dest:contains(item) == true
                before.fromKey, before.toKey = Watch.key(src), Watch.key(dest)
                before.player = Snap.player(player)
                Log.debug("transfer", before)
                Watch.recheck = Watch.recheck or {}
                if before.fromKey then Watch.recheck[src] = getTimestampMs() + 300 end
                if before.toKey then Watch.recheck[dest] = getTimestampMs() + 300 end
            end)
        end
        return result
    end
end

function Watch.rechecks()
    if not Watch.recheck then return end
    local now, left = getTimestampMs(), {}
    for container, due in pairs(Watch.recheck) do
        if due <= now then
            if Options.get("remember") then see(container, "transfer", false) end
        else left[container] = due end
    end
    Watch.recheck = not Util.isEmpty(left) and left or nil
end

return Watch
