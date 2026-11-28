-- The index as partitions, each with the fingerprint of what it is built from (PRD DAT-05).
-- A fingerprint is a short text read from the game: the version, the active mods and their
-- layout, the map, the sandbox options the loot depends on. When one differs from the one a
-- partition was built under, that partition and whatever is built from it are built again,
-- aside and in steps (the builders put a finished partition in place in one go), and every
-- consumer of the old data is cancelled first: a search, the selection, a route being
-- worked out and a menu being filled. Nothing that was begun on the old data ends on the new.
-- Plain Lua; Game says how to read each fingerprint and how to build each partition.
local Work = require "KnoxAtlas/Work"
local Log = require "KnoxAtlas/Log"
local Index = { ready = false, epoch = 0, seen = {}, building = {}, failed = {}, starters = {}, stale = {}, fresh = {}, rebuilt = {} }

Index.KEYS = { "game", "mods", "map", "loot" }

-- In the order they are built. `needs` are the fingerprints a partition is read from; `after` the
-- partitions it is made from (rebuilt with them); `jobs` the Work keys it runs under.
Index.PARTS = {
    { name = "items", needs = { "game", "mods" }, jobs = { "items" } },
    { name = "recipes", needs = { "game", "mods" }, after = { "items" }, jobs = { "recipes" } },
    { name = "models", needs = { "game", "mods" }, jobs = { "models" } },
    { name = "buildings", needs = { "game", "mods", "map" }, jobs = { "buildings" } },
    { name = "basements", needs = {}, after = { "buildings" }, jobs = { "basements" } },
    { name = "loot", needs = { "game", "mods", "loot" }, jobs = { "loot" } },
    { name = "roads", needs = { "game", "mods", "map" }, jobs = { "streets", "roads" } },
}

-- Work keys of what reads the index, cancelled when any of it goes stale. `menu` is a prefix: the
-- menus' lazily filled submenus run as menu1, menu2, ...
Index.CONSUMERS = { "search", "select", "pickAll", "route", "routePreview" }
Index.CONSUMER_PREFIX = "menu"

function Index.names()
    local out = {}
    for _, p in ipairs(Index.PARTS) do out[#out + 1] = p.name end
    return out
end

local function partOf(name)
    for _, p in ipairs(Index.PARTS) do if p.name == name then return p end end
    return nil
end

-- The partitions to build again when these fingerprints changed, in build order: those that read
-- one, and those made from them, and so on.
function Index.affected(keys)
    local set = {}
    for _, key in ipairs(keys) do
        for _, p in ipairs(Index.PARTS) do
            for _, need in ipairs(p.needs) do
                if need == key then set[p.name] = true end
            end
        end
    end
    local grew = true
    while grew do
        grew = false
        for _, p in ipairs(Index.PARTS) do
            for _, from in ipairs(p.after or {}) do
                if set[from] and not set[p.name] then set[p.name], grew = true, true end
            end
        end
    end
    local out = {}
    for _, p in ipairs(Index.PARTS) do if set[p.name] then out[#out + 1] = p.name end end
    return out
end

-- Remembers what the partitions are being built from.
function Index.remember(values)
    for _, key in ipairs(Index.KEYS) do
        if values[key] ~= nil then Index.seen[key] = values[key] end
    end
end

-- Compares fingerprints read now with those last seen. A fingerprint that cannot be read (nil) is
-- not a change, and one never read before has nothing to differ from. Returns the keys that
-- changed; they are remembered, so a change is acted on once.
function Index.changes(values)
    local changed = {}
    for _, key in ipairs(Index.KEYS) do
        local v, old = values[key], Index.seen[key]
        if v ~= nil then
            if old ~= nil and old ~= v then changed[#changed + 1] = key end
            Index.seen[key] = v
        end
    end
    return changed
end

local function fire(list, ...)
    for i = 1, #list do Log.guard("index hook", list[i], ...) end
end

local function anyOf(set)
    for _ in pairs(set) do return true end
    return false
end

-- Cancels what reads the index, then builds these partitions again with the starters Game
-- registered: starters[name](done, failed) queues the partition's jobs and calls done() after the
-- last (failed() if one fails). The index is not ready until every partition being built is done.
function Index.rebuild(names, why)
    if #names == 0 then return end
    Index.epoch = Index.epoch + 1
    -- A partition that failed earlier is tried again with them.
    local set = {}
    for _, name in ipairs(names) do set[name] = true end
    for name in pairs(Index.failed) do set[name] = true end
    names = {}
    for _, p in ipairs(Index.PARTS) do
        if set[p.name] then
            names[#names + 1] = p.name
            for _, job in ipairs(p.jobs) do Work.cancel(job) end
            Index.building[p.name], Index.failed[p.name], Index.rebuilt[p.name] = Index.epoch, nil, true
        end
    end
    for _, key in ipairs(Index.CONSUMERS) do Work.cancel(key) end
    Work.cancelLike(Index.CONSUMER_PREFIX)
    Index.ready = false
    Log.info("index", { what = "building", partitions = names, why = why, epoch = Index.epoch })
    fire(Index.stale, names, Index.epoch)
    for _, p in ipairs(Index.PARTS) do
        if set[p.name] then
            local epoch, name = Index.epoch, p.name
            Index.starters[name](function() Index.finished(name, epoch) end, function() Index.fail(name, epoch) end)
        end
    end
end

function Index.finished(name, epoch)
    if Index.building[name] ~= epoch then return end
    Index.building[name] = nil
    if anyOf(Index.building) or anyOf(Index.failed) then return end
    Index.ready = true
    local names = {}
    for _, p in ipairs(Index.PARTS) do if Index.rebuilt[p.name] then names[#names + 1] = p.name end end
    Index.rebuilt = {}
    fire(Index.fresh, names, Index.epoch)
end

-- A partition's build failed: its old data is whole but out of date and the new is not there, so
-- the index stays not ready (unknown is not safe) until a change of its fingerprint builds it again.
function Index.fail(name, epoch)
    if Index.building[name] ~= epoch then return end
    Index.building[name], Index.failed[name] = nil, true
    Log.error("index", { what = "partition not built", partition = name, epoch = epoch })
end

-- Builds again what the fingerprints say changed. Returns the keys that changed and the
-- partitions built again.
function Index.check(values, why)
    local changed = Index.changes(values)
    if #changed == 0 then return changed, {} end
    local names = Index.affected(changed)
    Index.rebuild(names, why)
    return changed, names
end

return Index
