-- Every setting, described once. The game's Mod Options page is built from this list,
-- search finds the settings by name, and each can be reset, kept for one world only or
-- for this session only.
--
-- A value is looked up in layers (PRD section 13): this session's own value if the player set
-- one (never saved: it is gone when the world is left), then this world's own value, then the
-- value on the Mod Options page, then the default. Some settings are allowed only where the game
-- allows what they do (`allowed` returns false and why).
--
-- A profile is a named set of values, kept in a file every world shares, made from the values in
-- force and applied to one layer after the player has seen what it would change.
local Options = { world = {}, worldLoaded = false, session = {}, profiles = {}, profileRows = {}, profilesLoaded = false, lastApplied = nil }

local function revealAllowed()
    -- Revealing the whole map is the server's to allow. In multiplayer only where the
    -- server already makes the whole map known.
    if not isClient() then return true end
    local o = getSandboxOptions():getOptionByName("Map.MapAllKnown")
    if o and o:getValue() == true then return true end
    return false, "server"
end

-- kind = tick | slider | combo | key. Advanced ones come after the basic ones on the page.
Options.schema = {
    { id = "search", kind = "tick", default = true, group = "menus" },
    { id = "world", kind = "tick", default = true, group = "menus" },
    { id = "inventory", kind = "tick", default = true, group = "menus" },
    { id = "key", kind = "key", default = 0, group = "menus", everywhere = true },
    { id = "unexplored", kind = "tick", default = false, group = "map", allowed = revealAllowed },
    { id = "layerSaved", kind = "tick", default = true, group = "map" },
    { id = "layerBuildings", kind = "tick", default = true, group = "map" },
    { id = "layerSightings", kind = "tick", default = false, group = "map" },
    { id = "minimap", kind = "tick", default = true, group = "map" },
    { id = "hud", kind = "tick", default = true, group = "trip" },
    { id = "voice", kind = "tick", default = true, group = "trip" },
    { id = "arrive", kind = "slider", default = 15, min = 5, max = 60, step = 5, group = "trip" },
    { id = "sightings", kind = "tick", default = true, group = "trip" },
    { id = "riskMap", kind = "tick", default = true, group = "trip", advanced = true },
    { id = "remember", kind = "tick", default = true, group = "memory" },
    { id = "log", kind = "combo", default = 3, items = { "off", "normal", "detailed" }, group = "memory", everywhere = true },

    { id = "labels", kind = "tick", default = true, group = "look", advanced = true },
    { id = "pins", kind = "slider", default = 60, min = 10, max = 120, step = 10, group = "look", advanced = true },
    { id = "size", kind = "combo", default = 1, items = { "normal", "large" }, group = "look", advanced = true, everywhere = true },
    { id = "contrast", kind = "combo", default = 1, items = { "normal", "high" }, group = "look", advanced = true, everywhere = true },
    { id = "typos", kind = "tick", default = true, group = "find", advanced = true },
    { id = "results", kind = "slider", default = 60, min = 20, max = 200, step = 20, group = "find", advanced = true },
    { id = "delay", kind = "slider", default = 120, min = 50, max = 500, step = 10, group = "find", advanced = true, everywhere = true },
    { id = "reroute", kind = "slider", default = 3, min = 1, max = 10, step = 1, group = "trip", advanced = true },
    { id = "sightingLife", kind = "slider", default = 48, min = 6, max = 336, step = 6, group = "trip", advanced = true },
    { id = "journal", kind = "slider", default = 28, min = 7, max = 364, step = 7, group = "memory", advanced = true },
    { id = "containers", kind = "slider", default = 6000, min = 1000, max = 20000, step = 1000, group = "memory", advanced = true },
    { id = "vehicles", kind = "tick", default = true, group = "memory", advanced = true },
    { id = "budget", kind = "combo", default = 2, items = { "low", "normal", "high" }, group = "speed", advanced = true, everywhere = true },
}

Options.byId = {}
for _, s in ipairs(Options.schema) do Options.byId[s.id] = s end

-- Kept for the direction strip's position; not a setting on the page.
Options.hud = nil

local handle = nil

-- Is a value one this setting can hold?
function Options.valid(s, value)
    if s.kind == "tick" then return type(value) == "boolean" end
    if type(value) ~= "number" or value ~= math.floor(value) then return false end
    if s.kind == "slider" then return value >= s.min and value <= s.max and (value - s.min) % s.step == 0 end
    if s.kind == "combo" then return value >= 1 and value <= #s.items end
    return true
end

local function page(id)
    local option = handle and handle:getOption(id)
    if not option then return nil end
    if option.type == "combobox" then return option.selected end
    return option:getValue()
end

function Options.allowed(id)
    local s = Options.byId[id]
    if s and s.allowed then return s.allowed() end
    return true
end

-- A key is bound on the Mod Options page, where the game checks it against its own keys: it has
-- no session value and is in no profile.
local function layered(s) return s.kind ~= "key" end

-- Where the value in force comes from: "session", "world", "page" or "default".
function Options.source(id)
    local s = Options.byId[id]
    if s and layered(s) and Options.session[id] ~= nil then return "session" end
    if s and not s.everywhere and Options.world[id] ~= nil then return "world" end
    if page(id) ~= nil then return "page" end
    return "default"
end

function Options.get(id)
    local s = Options.byId[id]
    if not s then return nil end
    if s.allowed and not s.allowed() then return s.default end
    if layered(s) and Options.session[id] ~= nil then return Options.session[id] end
    if not s.everywhere and Options.world[id] ~= nil then return Options.world[id] end
    local value = page(id)
    -- What the page file holds is checked too: it can be edited by hand.
    if value == nil or not Options.valid(s, value) then return s.default end
    return value
end

-- `scope` "session" keeps the value for this session only; "world" for this world only (and replaces this session's
-- own value); otherwise it goes on the page, for every world (and replaces this world's and this session's own values).
-- Returns false, and why, when it is refused: a value
-- that is not one the setting can hold, or one that is not the default where the setting is not allowed (the
-- server does not allow revealing the map: Options.get ignores a stored value there, so keeping one would only say
-- it took). The default itself is always accepted, so a value kept before the server changed can be cleared.
function Options.set(id, value, scope)
    local s = Options.byId[id]
    if not s or not Options.valid(s, value) then return false end
    if s.allowed and value ~= s.default then
        local ok, why = s.allowed()
        if not ok then
            require("KnoxAtlas/Log").info("options", { what = "setting refused", id = id, value = value, why = why or "not allowed", scope = scope or "page" })
            return false, why or "not allowed"
        end
    end
    if scope == "session" then
        if not layered(s) then return false, "not for a session" end
        Options.session[id] = value
        Options.changed(id)
        return true
    end
    Options.session[id] = nil
    if scope == "world" and not s.everywhere then
        local before = Options.world[id]
        Options.world[id] = value
        if not Options.saveWorld() then
            Options.world[id] = before
            return false
        end
    else
        if Options.world[id] ~= nil then
            Options.world[id] = nil
            Options.saveWorld()
        end
        local option = handle and handle:getOption(id)
        if option then
            if option.type == "combobox" then option:setValue(value) else option:setValue(value) end
            PZAPI.ModOptions:save()
        end
    end
    Options.changed(id)
    return true
end

-- The layer a change made from a setting's own menu goes to: the one its value comes from.
function Options.scope(id)
    local source = Options.source(id)
    return (source == "world" or source == "session") and source or nil
end

function Options.toggle(id) return Options.set(id, not Options.get(id), Options.scope(id)) end

-- Back to the default, here and on the page.
-- A value kept for this world (or this session) goes back to the default there only.
function Options.reset(id)
    local s = Options.byId[id]
    if not s then return false end
    return Options.set(id, s.default, Options.scope(id))
end

-- This session follows the world's or the page's value again.
function Options.unsetSession(id)
    if Options.session[id] == nil then return true end
    Options.session[id] = nil
    Options.changed(id)
    return true
end

-- This world follows the shared value again.
function Options.unsetWorld(id)
    local before = Options.world[id]
    if before == nil then return true end
    Options.world[id] = nil
    if not Options.saveWorld() then
        Options.world[id] = before
        return false
    end
    Options.changed(id)
    return true
end

function Options.resetAll()
    Options.world = {}
    Options.session = {}
    Options.lastApplied = nil
    Options.saveWorld()
    for _, s in ipairs(Options.schema) do
        local option = handle and handle:getOption(s.id)
        if option then option:setValue(s.default) end
    end
    if handle then PZAPI.ModOptions:save() end
    for _, s in ipairs(Options.schema) do Options.changed(s.id) end
end

-- This world's own values, kept with the rest of what is remembered about it.
function Options.loadWorld()
    local Store = require "KnoxAtlas/Store"
    -- A world loaded is a session begun: what was kept for the last one is gone.
    Options.world, Options.session, Options.lastApplied = {}, {}, nil
    for _, row in ipairs(Store.load("settings") or {}) do
        local s = type(row.id) == "string" and Options.byId[row.id]
        if s and not s.everywhere and Options.valid(s, row.value) then Options.world[row.id] = row.value end
    end
    Options.worldLoaded = true
    for _, s in ipairs(Options.schema) do Options.changed(s.id) end
end

function Options.saveWorld()
    if not Options.worldLoaded then return false end
    local Store = require "KnoxAtlas/Store"
    local rows = {}
    for _, s in ipairs(Options.schema) do
        if Options.world[s.id] ~= nil then rows[#rows + 1] = { id = s.id, value = Options.world[s.id] } end
    end
    return Store.save("settings", rows)
end

-- Profiles -------------------------------------------------------------------------------------

Options.PROFILES = "shared/profiles"
Options.MOST_PROFILES = 50
Options.LONGEST_NAME = 40

-- A name as it is kept: trimmed, not empty, not too long. nil and why otherwise.
function Options.profileName(name)
    if type(name) ~= "string" then return nil, "no name" end
    name = string.gsub(string.gsub(name, "^%s+", ""), "%s+$", "")
    if name == "" then return nil, "no name" end
    if #name > Options.LONGEST_NAME then return nil, "too long" end
    return name
end

function Options.findProfile(name)
    local wanted = string.lower(name or "")
    for _, p in ipairs(Options.profiles) do if string.lower(p.name) == wanted then return p end end
    return nil
end

-- The values in force now, of every setting a profile carries.
function Options.current()
    local values = {}
    for _, s in ipairs(Options.schema) do if layered(s) then values[s.id] = Options.get(s.id) end end
    return values
end

-- The profiles file: profile rows, and rows this version does not read (a newer version's, or
-- edited by hand), which are kept as they are and written back with the rest. Lines that cannot
-- be read at all are set aside by Store before anything is written over them, and if that fails
-- nothing is written (Store.blocked).
function Options.loadProfiles()
    local Store = require "KnoxAtlas/Store"
    local rows, damaged = Store.load(Options.PROFILES, function(row) return type(row) == "table" and row or nil end)
    Options.profiles, Options.profileRows = {}, {}
    for _, row in ipairs(rows or {}) do
        local name = row.t == "profile" and Options.profileName(row.name)
        if name and type(row.values) == "table" and #Options.profiles < Options.MOST_PROFILES then
            Options.profiles[#Options.profiles + 1] = { name = name, values = row.values, at = type(row.at) == "number" and row.at or nil }
        else
            Options.profileRows[#Options.profileRows + 1] = row
        end
    end
    Options.profilesLoaded = true
    require("KnoxAtlas/Log").info("options", { what = "profiles read", profiles = #Options.profiles, kept = #Options.profileRows, damaged = damaged or false, file = rows ~= nil })
end

local function saveProfiles()
    local Store = require "KnoxAtlas/Store"
    local rows = {}
    for _, p in ipairs(Options.profiles) do rows[#rows + 1] = { t = "profile", name = p.name, values = p.values, at = p.at } end
    for _, row in ipairs(Options.profileRows) do rows[#rows + 1] = row end
    return Store.save(Options.PROFILES, rows)
end

-- Saves the values in force as a profile. One of the same name is replaced only when `replace`
-- says so. Returns the profile, or nil and why ("still loading", "no name", "too long", "taken",
-- "too many", "not saved"); nothing is changed when it is refused.
function Options.saveProfile(name, replace)
    if not Options.profilesLoaded then return nil, "still loading" end
    local clean, why = Options.profileName(name)
    if not clean then return nil, why end
    local there = Options.findProfile(clean)
    if there and not replace then return nil, "taken" end
    if not there and #Options.profiles >= Options.MOST_PROFILES then return nil, "too many" end
    local profile = { name = clean, values = Options.current(), at = getTimestamp() }
    local before = there and { values = there.values, at = there.at, name = there.name }
    if there then there.values, there.at, there.name = profile.values, profile.at, clean profile = there
    else Options.profiles[#Options.profiles + 1] = profile end
    if not saveProfiles() then
        if there then there.values, there.at, there.name = before.values, before.at, before.name
        else table.remove(Options.profiles) end
        return nil, "not saved"
    end
    local n = 0
    for _ in pairs(profile.values) do n = n + 1 end
    require("KnoxAtlas/Log").info("options", { what = "profile saved", name = clean, replaced = there ~= nil, settings = n })
    return profile
end

function Options.renameProfile(profile, name)
    local clean, why = Options.profileName(name)
    if not clean then return false, why end
    local there = Options.findProfile(clean)
    if there and there ~= profile then return false, "taken" end
    local before = profile.name
    profile.name = clean
    if not saveProfiles() then profile.name = before return false, "not saved" end
    require("KnoxAtlas/Log").info("options", { what = "profile renamed", from = before, to = clean })
    return true
end

function Options.deleteProfile(profile)
    for i, p in ipairs(Options.profiles) do
        if p == profile then
            table.remove(Options.profiles, i)
            if not saveProfiles() then table.insert(Options.profiles, i, profile) return false, "not saved" end
            if Options.lastApplied and Options.lastApplied.profile == profile then Options.lastApplied.profile = nil end
            require("KnoxAtlas/Log").info("options", { what = "profile deleted", name = profile.name })
            return true
        end
    end
    return false, "not there"
end

-- What applying a profile to a layer ("session", "world" or "page") would do, before anything is
-- done: `apply` the values written ({ id, value }), `changes` the settings whose value in force
-- changes ({ id, from, to }), `held` those written but still overridden by a closer layer ({ id, by }),
-- `flagged` the values that are not applied and why ({ id, value, why }: "unknown" setting, "key",
-- "invalid" for this setting, "everywhere" (a setting with no value per world), or "not allowed"),
-- and `absent` the settings the profile says nothing of, which stay as they are. A value that cannot
-- be honoured is kept in the profile and flagged, never swapped for one close to it.
function Options.profilePlan(profile, scope)
    local plan = { apply = {}, changes = {}, held = {}, flagged = {}, absent = {} }
    local values = profile.values
    for _, s in ipairs(Options.schema) do
        local value = values[s.id]
        if value == nil then
            if layered(s) then plan.absent[#plan.absent + 1] = s.id end
        elseif not layered(s) then plan.flagged[#plan.flagged + 1] = { id = s.id, value = value, why = "key" }
        elseif not Options.valid(s, value) then plan.flagged[#plan.flagged + 1] = { id = s.id, value = value, why = "invalid" }
        elseif scope == "world" and s.everywhere then plan.flagged[#plan.flagged + 1] = { id = s.id, value = value, why = "everywhere" }
        elseif s.allowed and value ~= s.default and not s.allowed() then plan.flagged[#plan.flagged + 1] = { id = s.id, value = value, why = "not allowed" }
        else
            plan.apply[#plan.apply + 1] = { id = s.id, value = value }
            local by = nil
            if scope ~= "session" and Options.session[s.id] ~= nil then by = "session"
            elseif scope == "page" and not s.everywhere and Options.world[s.id] ~= nil then by = "world" end
            if by then plan.held[#plan.held + 1] = { id = s.id, by = by }
            elseif value ~= Options.get(s.id) then plan.changes[#plan.changes + 1] = { id = s.id, from = Options.get(s.id), to = value } end
        end
    end
    local unknown = {}
    for id in pairs(values) do if type(id) ~= "string" or not Options.byId[id] then unknown[#unknown + 1] = tostring(id) end end
    table.sort(unknown)
    for _, id in ipairs(unknown) do plan.flagged[#plan.flagged + 1] = { id = id, value = values[id], why = "unknown" } end
    return plan
end

-- The value a layer holds for a setting (nil where it holds none).
local function layerValue(scope, id)
    if scope == "session" then return Options.session[id] end
    if scope == "world" then return Options.world[id] end
    return page(id)
end

-- Writes values into a layer: { { id, value } }. A nil value takes the setting out of the
-- session or world layer. All or nothing: a world file not saved puts every value back.
local function writeLayer(scope, entries)
    if scope == "session" then
        for _, e in ipairs(entries) do Options.session[e.id] = e.value end
    elseif scope == "world" then
        local before = {}
        for i, e in ipairs(entries) do before[i] = Options.world[e.id] Options.world[e.id] = e.value end
        if not Options.saveWorld() then
            for i, e in ipairs(entries) do Options.world[e.id] = before[i] end
            return false, "not saved"
        end
    else
        if not handle then return false, "no page" end
        for _, e in ipairs(entries) do
            local option = handle:getOption(e.id)
            if option and e.value ~= nil then option:setValue(e.value) end
        end
        PZAPI.ModOptions:save()
    end
    for _, e in ipairs(entries) do Options.changed(e.id) end
    return true
end

-- Applies a profile to a layer, as `profilePlan` says, and keeps what the layer held before so it
-- can be undone. Returns the plan, or nil and why.
function Options.applyProfile(profile, scope)
    if scope == "world" and not Options.worldLoaded then return nil, "still loading" end
    if scope ~= "session" and scope ~= "world" then scope = "page" end
    local plan = Options.profilePlan(profile, scope)
    local before = {}
    for i, e in ipairs(plan.apply) do before[i] = { id = e.id, value = layerValue(scope, e.id) } end
    local ok, why = writeLayer(scope, plan.apply)
    require("KnoxAtlas/Log").info("options", { what = "profile applied", name = profile.name, scope = scope, ok = ok, why = why,
        written = #plan.apply, changed = #plan.changes, held = #plan.held, flagged = #plan.flagged, absent = #plan.absent })
    if not ok then return nil, why end
    Options.lastApplied = { profile = profile, name = profile.name, scope = scope, before = before }
    return plan
end

-- Puts back what the last profile applied had written over, in the layer it went to. A world
-- loaded since starts a session and forgets it (loadWorld).
function Options.undoProfile()
    local last = Options.lastApplied
    if not last then return false, "nothing to undo" end
    local ok, why = writeLayer(last.scope, last.before)
    require("KnoxAtlas/Log").info("options", { what = "profile undone", name = last.name, scope = last.scope, ok = ok, why = why, settings = #last.before })
    if not ok then return false, why end
    Options.lastApplied = nil
    return true
end

-- Profiles as rows of a file to keep or take to another computer: settings only, nothing of what
-- was seen or saved in any world.
Options.EXPORT_KIND = "KnoxAtlas settings profiles"
function Options.exportRows()
    local rows = { { kind = Options.EXPORT_KIND, format = 1 } }
    for _, p in ipairs(Options.profiles) do rows[#rows + 1] = { t = "profile", name = p.name, values = p.values, at = p.at } end
    return rows
end

-- What importing rows would do: { add = { profile }, renamed = n, bad = n, over = n } or nil and why
-- ("not ours", "newer"). A profile whose name is taken comes in under the name with " (2)", " (3)"...
-- added, never over the one there; past the most profiles the rest are counted in `over`.
function Options.importPlan(rows, unreadable)
    local head = rows[1]
    if type(head) ~= "table" or head.kind ~= Options.EXPORT_KIND then return nil, "not ours" end
    if type(head.format) ~= "number" or head.format > 1 then return nil, "newer" end
    local plan, taken = { add = {}, renamed = 0, bad = unreadable or 0, over = 0 }, {}
    for _, p in ipairs(Options.profiles) do taken[string.lower(p.name)] = true end
    for i = 2, #rows do
        local row = rows[i]
        local name = type(row) == "table" and row.t == "profile" and Options.profileName(row.name)
        if not name or type(row.values) ~= "table" then plan.bad = plan.bad + 1
        elseif #Options.profiles + #plan.add >= Options.MOST_PROFILES then plan.over = plan.over + 1
        else
            local final, n = name, 1
            while taken[string.lower(final)] do
                n = n + 1
                local suffix = " (" .. n .. ")"
                final = string.sub(name, 1, Options.LONGEST_NAME - #suffix) .. suffix
            end
            if final ~= name then plan.renamed = plan.renamed + 1 end
            taken[string.lower(final)] = true
            plan.add[#plan.add + 1] = { name = final, values = row.values, at = type(row.at) == "number" and row.at or nil }
        end
    end
    return plan
end

function Options.importApply(plan)
    local n = #Options.profiles
    for _, p in ipairs(plan.add) do Options.profiles[#Options.profiles + 1] = p end
    if not saveProfiles() then
        for i = #Options.profiles, n + 1, -1 do Options.profiles[i] = nil end
        return false
    end
    require("KnoxAtlas/Log").info("options", { what = "profiles imported", added = #plan.add, renamed = plan.renamed, bad = plan.bad, over = plan.over })
    return true
end

-- Things that follow a setting the moment it changes.
Options.watchers = {}
function Options.changed(id)
    for _, fn in ipairs(Options.watchers) do
        local ok, problem = pcall(fn, id)
        if not ok then require("KnoxAtlas/Log").error("options", { what = "follow a setting", id = id, problem = tostring(problem) }) end
    end
end

-- What a value looks like in a menu or a result.
function Options.text(id, value)
    local s = Options.byId[id]
    if value == nil then value = Options.get(id) end
    if s.kind == "tick" then return getText(value and "UI_KnoxAtlas_on" or "UI_KnoxAtlas_off") end
    if s.kind == "combo" then return getText("UI_KnoxAtlas_opt_" .. s.id .. "_" .. s.items[value]) end
    if s.kind == "key" then return value == 0 and getText("UI_KnoxAtlas_off") or Keyboard.getKeyName(value) end
    return tostring(value)
end

function Options.register()
    if handle or not (PZAPI and PZAPI.ModOptions) then return end
    handle = PZAPI.ModOptions:create("KnoxAtlas", "KnoxAtlas")
    local group = nil
    local function add(s)
        local name, tip = "UI_KnoxAtlas_opt_" .. s.id, "UI_KnoxAtlas_opt_" .. s.id .. "_tip"
        if s.kind == "tick" then handle:addTickBox(s.id, name, s.default, tip)
        elseif s.kind == "slider" then handle:addSlider(s.id, name, s.min, s.max, s.step, s.default, tip)
        elseif s.kind == "key" then handle:addKeyBind(s.id, name, s.default, tip)
        else
            local combo = handle:addComboBox(s.id, name, tip)
            for i, item in ipairs(s.items) do combo:addItem(name .. "_" .. item, i == s.default) end
        end
    end
    for _, advanced in ipairs({ false, true }) do
        if advanced then handle:addTitle("UI_KnoxAtlas_opt_advanced") handle:addDescription("UI_KnoxAtlas_opt_advanced_tip") end
        group = nil
        for _, s in ipairs(Options.schema) do
            if (s.advanced or false) == advanced then
                if s.group ~= group then
                    group = s.group
                    handle:addTitle("UI_KnoxAtlas_opt_group_" .. group)
                end
                add(s)
            end
        end
    end
    handle:addTitle("UI_KnoxAtlas_opt_group_data")
    handle:addButton("startOver", "UI_KnoxAtlas_opt_startOver", "UI_KnoxAtlas_opt_startOver_tip", function()
        local Game = require "KnoxAtlas/Game"
        if not Game.loaded then return end
        require("KnoxAtlas/ui/Ask").confirm("history.startOver", getText("UI_KnoxAtlas_startOverAsk"), function() return Game.startOver() end)
    end)
    -- What the player made, in a file they can keep or take to another world.
    handle:addButton("export", "UI_KnoxAtlas_opt_export", "UI_KnoxAtlas_opt_export_tip", function()
        local Game = require "KnoxAtlas/Game"
        if Game.loaded then Game.exportPlaces() end
    end)
    handle:addButton("import", "UI_KnoxAtlas_opt_import", "UI_KnoxAtlas_opt_import_tip", function()
        local Game = require "KnoxAtlas/Game"
        if Game.loaded then Game.importPlaces() end
    end)
    -- Settings profiles: saved from the values in force, and kept in a file of their own to take elsewhere.
    handle:addButton("saveProfile", "UI_KnoxAtlas_opt_saveProfile", "UI_KnoxAtlas_opt_saveProfile_tip", function()
        local Game = require "KnoxAtlas/Game"
        if Game.loaded then Game.saveProfile() end
    end)
    handle:addButton("exportProfiles", "UI_KnoxAtlas_opt_exportProfiles", "UI_KnoxAtlas_opt_exportProfiles_tip", function()
        local Game = require "KnoxAtlas/Game"
        if Game.loaded then Game.exportProfiles() end
    end)
    handle:addButton("importProfiles", "UI_KnoxAtlas_opt_importProfiles", "UI_KnoxAtlas_opt_importProfiles_tip", function()
        local Game = require "KnoxAtlas/Game"
        if Game.loaded then Game.importProfiles() end
    end)
    handle:addButton("resetAll", "UI_KnoxAtlas_opt_resetAll", "UI_KnoxAtlas_opt_resetAll_tip", function()
        require("KnoxAtlas/ui/Ask").confirm("options.reset", getText("UI_KnoxAtlas_resetAllAsk"), function() Options.resetAll() end)
    end)
    handle.apply = function() for _, s in ipairs(Options.schema) do Options.changed(s.id) end end
end

function Options.applyLog()
    local Log = require "KnoxAtlas/Log"
    local level = Options.get("log")
    Log.enabled = level ~= 1
    Log.detailed = level == 3
end

table.insert(Options.watchers, function(id) if id == "log" then Options.applyLog() end end)

return Options
