-- When a container can refill, following zombie.LootRespawn exactly:
--   * a check happens each time the world's age passes a multiple of the
--     interval, and again when a chunk that missed one loads;
--   * only in TownZone, TownZones and TrailerPark zones, without construction
--     when that is forbidden, and only if nobody has been in the zone for
--     SeenHoursPreventLootRespawn hours;
--   * only containers that were opened and looted, holding fewer items than
--     MaxItemsForLootRespawn, and not player-built, corpses or composters.
-- It is a rule, not a promise: the refill is rolled like any other loot.
local Restock = {}

local ZONES = { TownZone = true, TownZones = true, TrailerPark = true }
Restock.zones = ZONES

-- rules = { interval, maxItems, seenHours, construction }
-- c = { at = world age last seen, items = count left, looted, playerMade }
-- place = { zone = type or nil, seenHours = hours since the zone was seen, built = bool }
function Restock.status(rules, c, place, now)
    if not rules or (rules.interval or 0) <= 0 then return { state = "off" } end
    if c.playerMade then return { state = "never", why = "playerMade" } end
    if not (place and place.zone and ZONES[place.zone]) then return { state = "never", why = "zone" } end
    if rules.construction and place.built then return { state = "never", why = "construction" } end
    if c.looted == false then return { state = "blocked", why = "untouched" } end
    if c.items >= rules.maxItems then return { state = "blocked", why = "full", limit = rules.maxItems } end
    local lastTick = math.floor(c.at / rules.interval)
    local nowTick = math.floor(now / rules.interval)
    local nextAt = (nowTick + 1) * rules.interval
    if nowTick > lastTick then
        if rules.seenHours > 0 and place.seenHours and place.seenHours <= rules.seenHours then
            return { state = "waiting", why = "seen", hours = rules.seenHours - place.seenHours }
        end
        return { state = "possible", since = (lastTick + 1) * rules.interval }
    end
    return { state = "waiting", why = "tick", hours = nextAt - now }
end

function Restock.rules()
    local options = getSandboxOptions()
    local function value(name)
        local o = options:getOptionByName(name)
        return o and o:getValue()
    end
    return { interval = value("HoursForLootRespawn") or 0, maxItems = value("MaxItemsForLootRespawn") or 0,
        seenHours = value("SeenHoursPreventLootRespawn") or 0, construction = value("ConstructionPreventsLootRespawn") == true }
end

function Restock.place(x, y)
    local zone = getWorld():getMetaGrid():getZoneAt(math.floor(x), math.floor(y), 0)
    if not zone then return nil end
    return { zone = zone:getType(), seenHours = zone:getHoursSinceLastSeen(), built = zone.haveConstruction == true }
end

return Restock
