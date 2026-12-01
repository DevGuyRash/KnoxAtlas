-- Settings in layers and settings profiles (PRD section 13, UX-06): "Configuration is layered: global defaults -> optional world
-- profile -> temporary session choices. Export presets separately from private observations. Switching a profile must show which
-- settings changed." Expected values come from that text, from AGENTS.md (a choice that cannot be honoured is kept and flagged; the
-- player's data survives anything) and from values worked out by hand from the schema in Options.lua (its defaults, ranges and
-- which settings are the same in every world), never from the code under test.
--   lua5.1 tests/run.lua settings_profiles
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

local Json = require "KnoxAtlas/Json"
local Route = require "KnoxAtlas/Route"
local Trip = require "KnoxAtlas/Trip"
T.quietLog()
local files = {}
T.installGame({ files = function() return files end })
T.installFonts()
local routeEnv, tripEnv = Route.env, Trip.env

local english
do
    local f = assert(io.open("Contents/mods/KnoxAtlas/42/media/lua/shared/Translate/EN/UI.json"))
    english = assert(Json.decode(f:read("*a")))
    f:close()
end
getText = function(key, ...)
    local text = english[key]
    if not text then return key end
    local args = { ... }
    return (string.gsub(text, "%%(%d)", function(n) return tostring(args[tonumber(n)]) end))
end
local function none() return nil end
local function stand(methods, fields)
    local o = fields or {}
    for _, name in ipairs(methods) do if o[name] == nil then o[name] = none end end
    return o
end
local PANEL = { "setWidth", "setX", "setY", "setHeight", "setVisible", "isVisible", "isMouseOver", "bringToTop", "drawTextureScaledAspect" }
local function class()
    local c = stand(PANEL, {})
    c.__index = c
    function c:derive(name) local d = setmetatable({ Type = name }, { __index = self }) d.__index = d return d end
    return c
end
for _, name in ipairs({ "ISPanelJoypad", "ISPanel", "ISTextEntryBox", "ISButton" }) do
    package.preload["ISUI/" .. name] = function() _G[name] = _G[name] or class() end
end
getTexture = function() return nil end
getTimestampMs = function() return 1000 end
getGameTime = function() return { getWorldAgeHours = function() return 10 end } end

-- The game's Mod Options page as PZAPI.ModOptions gives it (its Lua: an option per id, getValue and setValue; a combo box's
-- choice is `selected`), and how many times the page was saved.
local page, saves = {}, 0
local function option(kind, value)
    local o = { type = kind, value = value }
    function o:getValue() return self.value end
    function o:setValue(v) if self.type == "combobox" then self.selected = v else self.value = v end end
    return o
end
local handle = {
    addTickBox = function(_, id, _, default) page[id] = option("tickbox", default) end,
    addSlider = function(_, id, _, _, _, _, default) page[id] = option("slider", default) end,
    addKeyBind = function(_, id, _, default) page[id] = option("keybind", default) end,
    addComboBox = function(_, id)
        local o = option("combobox")
        local n = 0
        function o:addItem(_, selected) n = n + 1 if selected then self.selected = n end end
        page[id] = o
        return o
    end,
    addTitle = none, addDescription = none, addButton = none,
    getOption = function(_, id) return page[id] end,
}
PZAPI = { ModOptions = { create = function() return handle end, save = function() saves = saves + 1 end } }

local Game = T.loadKeepingEnv("KnoxAtlas/Game")
local Actions = require "KnoxAtlas/ui/Actions"
Route.env, Trip.env = routeEnv, tripEnv
local Store = require "KnoxAtlas/Store"
local Options = require "KnoxAtlas/Options"
Options.register()

local PROFILES = "KnoxAtlas/shared/profiles.txt"

-- A world opened afresh, the page at its defaults, no profiles.
local function fresh()
    files, saves = {}, 0
    Store.open(1)
    for _, s in ipairs(Options.schema) do if page[s.id] then page[s.id]:setValue(s.default) end end
    Options.loadWorld()
    Options.loadProfiles()
end

-- The settings a profile carries: all but the key, which is bound on the page only (counted by hand in the schema: 29 settings,
-- one of them the key).
local CARRIED = 28

-- Layers ------------------------------------------------------------------------------------------------------------------------

test("a value is this session's, else this world's, else the page's, else the default", function()
    fresh()
    eq(Options.get("arrive"), 15) eq(Options.source("arrive"), "page", "the page holds the default once registered")
    eq(Options.set("arrive", 30), true) eq(Options.get("arrive"), 30)
    eq(Options.set("arrive", 40, "world"), true) eq(Options.get("arrive"), 40) eq(Options.source("arrive"), "world")
    eq(Options.set("arrive", 50, "session"), true) eq(Options.get("arrive"), 50) eq(Options.source("arrive"), "session")
    eq(Options.unsetSession("arrive"), true) eq(Options.get("arrive"), 40, "the world's value again")
    eq(Options.unsetWorld("arrive"), true) eq(Options.get("arrive"), 30, "the page's value again")
end)

test("a session's value is never written, and is gone when a world is loaded again", function()
    fresh()
    Options.set("voice", true, "world")
    Options.set("arrive", 50, "session")
    local written = files["KnoxAtlas/" .. Store.world .. "/settings.txt"]
    assert(written and written:find('"voice"', 1, true), "the world's value is written")
    eq(written:find('"arrive"', 1, true), nil, "the session's value is not")
    Options.loadWorld()
    eq(Options.get("arrive"), 15) eq(Options.source("arrive") ~= "session", true)
end)

test("a change made where the session holds a value stays in the session; one for the world or the page replaces it", function()
    fresh()
    Options.set("pins", 30, "session")
    eq(Options.scope("pins"), "session")
    Options.toggle("voice") -- a setting with no session value goes to its own layer: the page
    eq(Options.source("voice"), "page") eq(Options.get("voice"), false)
    Options.reset("pins") eq(Options.get("pins"), 60) eq(Options.source("pins"), "session", "reset in the layer it came from")
    Options.set("pins", 90, "world") eq(Options.get("pins"), 90) eq(Options.source("pins"), "world", "the world's value replaces the session's")
    Options.set("pins", 30, "session") Options.set("pins", 20)
    -- A value set on the page replaces this world's own (as Options.set has said since 2.0) and this session's.
    eq(Options.get("pins"), 20) eq(Options.world.pins, nil) eq(Options.session.pins, nil)
end)

test("the key has no session value", function()
    fresh()
    local ok, why = Options.set("key", 30, "session")
    eq(ok, false) eq(why, "not for a session")
end)

test("a setting's menu offers this session only, checked while the session holds it, and saving all as a profile", function()
    fresh()
    local function row(rows, id) for _, r in ipairs(rows) do if r.id == id then return r end end end
    local rows = Actions.settingMenu("arrive")
    local session = row(rows, "session")
    assert(session, "a row for this session only")
    eq(session.label, "Only for this session") eq(session.checked(), false)
    session.run() eq(Options.source("arrive"), "session") eq(session.checked(), true)
    eq(Options.get("arrive"), 15, "the value in force is kept, now in the session")
    session.run() eq(Options.source("arrive") ~= "session", true, "and clicked again it follows the world or the page")
    eq(row(rows, "saveProfile").label, "Save all settings as a profile...")
    eq(row(Actions.settingMenu("key"), "session"), nil, "not for the key")
end)

-- Profiles ----------------------------------------------------------------------------------------------------------------------

test("a profile holds the values in force, whatever layer they come from, and not the key", function()
    fresh()
    Options.set("arrive", 30) Options.set("voice", false, "world") Options.set("pins", 30, "session")
    local p = assert(Options.saveProfile("  Night run  "))
    eq(p.name, "Night run", "trimmed")
    eq(p.values.arrive, 30) eq(p.values.voice, false) eq(p.values.pins, 30) eq(p.values.results, 60, "a default is carried too")
    eq(p.values.key, nil)
    local n = 0
    for _ in pairs(p.values) do n = n + 1 end
    eq(n, CARRIED)
    assert(files[PROFILES], "written to the file every world shares")
    Options.loadProfiles()
    eq(#Options.profiles, 1) eq(Options.profiles[1].values.pins, 30, "read back")
end)

test("a profile's name: trimmed, not empty, 40 letters at most, not taken unless replacing; 50 at most", function()
    fresh()
    eq(select(2, Options.saveProfile("   ")), "no name")
    eq(select(2, Options.saveProfile(string.rep("a", 41))), "too long")
    assert(Options.saveProfile(string.rep("a", 40)))
    assert(Options.saveProfile("Loot"))
    Options.set("arrive", 45)
    eq(select(2, Options.saveProfile("LOOT")), "taken", "names are the same whatever the case")
    local p = assert(Options.saveProfile("LOOT", true))
    eq(#Options.profiles, 2) eq(p.values.arrive, 45) eq(p.name, "LOOT")
    for i = 3, 50 do assert(Options.saveProfile("p" .. i)) end
    eq(select(2, Options.saveProfile("one more")), "too many")
    assert(Options.saveProfile("p7", true), "replacing one is still allowed")
end)

test("a profile that could not be saved is not kept, and one replaced keeps what it held", function()
    fresh()
    assert(Options.saveProfile("Day"))
    local held = Options.profiles[1].values.arrive
    Store.blocked["shared/profiles"] = true
    Options.set("arrive", 60)
    eq(select(2, Options.saveProfile("Night")), "not saved") eq(#Options.profiles, 1)
    eq(select(2, Options.saveProfile("Day", true)), "not saved") eq(Options.profiles[1].values.arrive, held)
    eq(select(2, Options.renameProfile(Options.profiles[1], "Dawn")), "not saved") eq(Options.profiles[1].name, "Day")
    eq(select(2, Options.deleteProfile(Options.profiles[1])), "not saved") eq(#Options.profiles, 1)
    Store.blocked["shared/profiles"] = nil
end)

test("profiles are saved while this world is read-only: the file is not this world's", function()
    fresh()
    Store.readOnly = true
    assert(Options.saveProfile("Any world"), "saved")
    Store.readOnly = false
end)

test("rows of the profiles file this version does not read are kept as they are and written back", function()
    fresh()
    files[PROFILES] = '{"t":"profile","name":"Old","values":{"arrive":20,"futureThing":7}}\n{"t":"group","name":"from a newer version"}\nnot json at all\n#end'
    Options.loadProfiles()
    eq(#Options.profiles, 1) eq(#Options.profileRows, 1)
    assert(files["KnoxAtlas/shared/profiles.damaged.txt"], "the line that could not be read is set aside before anything is written")
    assert(Options.saveProfile("New"))
    local text = files[PROFILES]
    assert(text:find('"futureThing":7', 1, true), "a setting this version does not know stays in its profile")
    assert(text:find('"t":"group"', 1, true), "a row this version does not read stays in the file")
end)

-- What applying would do --------------------------------------------------------------------------------------------------------

test("the plan of applying says what changes, what a closer layer holds, what is not used and why, and what it leaves", function()
    fresh()
    local profile = { name = "Mixed", values = { arrive = 45, voice = false, pins = 35, delay = 200, key = 30, futureThing = 1, results = 60 } }
    Options.set("voice", true, "session")
    local plan = Options.profilePlan(profile, "world")
    local function ids(list) local out = {} for _, e in ipairs(list) do out[#out + 1] = e.id end return table.concat(out, ",") end
    -- In schema order: voice (held by the session), arrive (changes), pins (not a step of 10 from 10), results (the default: no
    -- change), delay (the same in every world, so not for one world), and key, then the setting this version does not know.
    eq(ids(plan.apply), "voice,arrive,results")
    eq(ids(plan.changes), "arrive") eq(plan.changes[1].from, 15) eq(plan.changes[1].to, 45)
    eq(ids(plan.held), "voice") eq(plan.held[1].by, "session")
    eq(ids(plan.flagged), "key,pins,delay,futureThing")
    eq(plan.flagged[1].why, "key") eq(plan.flagged[2].why, "invalid") eq(plan.flagged[3].why, "everywhere") eq(plan.flagged[4].why, "unknown")
    eq(#plan.absent, CARRIED - 5, "every setting it says nothing of, the key aside (arrive, voice, pins, delay and results are in it)")
    eq(Options.get("arrive"), 15, "nothing is done by asking")
end)

test("a value the server does not allow is flagged, not applied", function()
    fresh()
    local wasClient, wasSandbox = isClient, getSandboxOptions
    isClient = function() return true end
    getSandboxOptions = function() return { getOptionByName = function() return { getValue = function() return false end } end } end
    local plan = Options.profilePlan({ name = "Spoil", values = { unexplored = true } }, "page")
    isClient, getSandboxOptions = wasClient, wasSandbox
    eq(#plan.apply, 0) eq(plan.flagged[1].id, "unexplored") eq(plan.flagged[1].why, "not allowed")
end)

test("what is asked before applying names each change in the player's words", function()
    fresh()
    Options.set("labels", false, "world")
    local profile = { name = "Quiet", values = { voice = false, arrive = 30, labels = true, size = 3 } }
    local text = Actions.profileText(profile, "page", Options.profilePlan(profile, "page"))
    local lines = {}
    for line in (text:gsub("\\n", "\n") .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
    eq(lines[1], "Apply the settings profile Quiet on the Mod Options page, for every world?")
    eq(lines[3], getText("UI_KnoxAtlas_opt_voice") .. ": On to Off")
    eq(lines[4], getText("UI_KnoxAtlas_opt_arrive") .. ": 15 to 30")
    eq(lines[6], "Written, but this world keeps its own value of: " .. getText("UI_KnoxAtlas_opt_labels"))
    eq(lines[8], "Not used, and kept in the profile as they are: " .. getText("UI_KnoxAtlas_opt_size") .. " (a value this setting cannot hold)")
    assert(lines[10]:find("^Not in the profile, so left as they are: "), "and what it says nothing of")
end)

test("no change is said as such", function()
    fresh()
    local profile = { name = "Same", values = { arrive = 15 } }
    local text = Actions.profileText(profile, "session", Options.profilePlan(profile, "session"))
    assert(text:find("No setting in force would change.", 1, true))
end)

-- Applying and undoing ----------------------------------------------------------------------------------------------------------

test("applied on the page, a profile writes the page; the world's own value stays and still holds; undo puts the page back", function()
    fresh()
    Options.set("labels", false, "world")
    local before = saves
    local plan = assert(Options.applyProfile({ name = "P", values = { arrive = 30, labels = true } }, "page"))
    eq(#plan.changes, 1) eq(#plan.held, 1)
    eq(page.arrive:getValue(), 30) eq(page.labels:getValue(), true, "written on the page")
    eq(Options.get("labels"), false, "this world's own value kept") eq(Options.world.labels, false)
    eq(saves, before + 1, "the page saved once")
    eq(Options.undoProfile(), true)
    eq(page.arrive:getValue(), 15) eq(page.labels:getValue(), true, "what the page held before (its default)")
    eq(select(2, Options.undoProfile()), "nothing to undo")
end)

test("applied to this world, the values are saved with the world; undo takes them out again", function()
    fresh()
    assert(Options.applyProfile({ name = "W", values = { arrive = 30, voice = false } }, "world"))
    eq(Options.source("arrive"), "world") eq(Options.get("voice"), false)
    Options.loadWorld()
    eq(Options.get("arrive"), 30, "kept with the world")
    -- Loading the world began a session: the profile's undo went with the last one.
    eq(select(2, Options.undoProfile()), "nothing to undo")
    assert(Options.applyProfile({ name = "W2", values = { arrive = 45 } }, "world"))
    eq(Options.undoProfile(), true) eq(Options.get("arrive"), 30, "the world's own value before it")
end)

test("applied for this session, the values hold until the world is loaded again", function()
    fresh()
    assert(Options.applyProfile({ name = "S", values = { pins = 30 } }, "session"))
    eq(Options.source("pins"), "session") eq(Options.get("pins"), 30)
    Options.loadWorld()
    eq(Options.get("pins"), 60)
end)

test("a profile not applied to the world because the world could not be saved changes nothing", function()
    fresh()
    Store.readOnly = true
    local done, why = Options.applyProfile({ name = "W", values = { arrive = 30, voice = false } }, "world")
    Store.readOnly = false
    eq(done, nil) eq(why, "not saved")
    eq(Options.get("arrive"), 15) eq(Options.get("voice"), true) eq(Options.lastApplied, nil)
end)

test("a profile's menu applies to each layer after asking, and offers undo only for the last one applied", function()
    fresh()
    local p = assert(Options.saveProfile("Menu"))
    local asked
    local Ask = require "KnoxAtlas/ui/Ask"
    local was = Ask.confirm
    Ask.confirm = function(_, text, fn) asked = text fn() end
    local function row(id) for _, r in ipairs(Actions.profileMenu(p)) do if r.id == id then return r end end end
    eq(row("apply.page").label, "Apply for every world") eq(row("apply.world").label, "Apply to this world only") eq(row("apply.session").label, "Apply for this session only")
    eq(row("undo").when(), false)
    row("apply.session").run()
    Ask.confirm = was
    assert(asked:find("for this session only", 1, true), "asked before applying")
    eq(Options.lastApplied.scope, "session") eq(row("undo").when(), true)
end)

-- Export and import -------------------------------------------------------------------------------------------------------------

test("the export holds the profiles and nothing else", function()
    fresh()
    assert(Options.saveProfile("One"))
    local rows = Options.exportRows()
    eq(#rows, 2) eq(rows[1].kind, "KnoxAtlas settings profiles") eq(rows[2].t, "profile") eq(rows[2].name, "One")
    for _, r in ipairs(rows) do for k in pairs(r) do assert(({ kind = 1, format = 1, t = 1, name = 1, values = 1, at = 1 })[k], "only profile fields: " .. k) end end
end)

test("an import adds under a new name where the name is taken, counts what it cannot read, and stops at 50", function()
    fresh()
    assert(Options.saveProfile("Night"))
    local long = string.rep("b", 40)
    assert(Options.saveProfile(long))
    local rows = { { kind = "KnoxAtlas settings profiles", format = 1 },
        { t = "profile", name = "Night", values = { arrive = 20 } },
        { t = "profile", name = "Night", values = { arrive = 25 } },
        { t = "profile", name = long, values = {} },
        { t = "profile", name = "", values = {} },
        { t = "place", name = "Home" },
        { t = "profile", name = "Fresh", values = { arrive = 5 } } }
    local plan = assert(Options.importPlan(rows, 1))
    eq(#plan.add, 4) eq(plan.renamed, 3) eq(plan.bad, 3, "the line not read, the empty name and the place")
    eq(plan.add[1].name, "Night (2)") eq(plan.add[2].name, "Night (3)")
    eq(plan.add[3].name, string.rep("b", 36) .. " (2)", "cut to fit 40 letters with its number")
    eq(plan.add[4].name, "Fresh")
    eq(Options.importApply(plan), true) eq(#Options.profiles, 6)
    for i = 7, 50 do assert(Options.saveProfile("q" .. i)) end
    local full = assert(Options.importPlan({ rows[1], { t = "profile", name = "Late", values = {} } }))
    eq(#full.add, 0) eq(full.over, 1)
end)

test("a file that is not profiles, or is from a newer version, is refused; an import not saved adds nothing", function()
    fresh()
    eq(select(2, Options.importPlan({ { t = "place" } })), "not ours")
    eq(select(2, Options.importPlan({ { kind = "KnoxAtlas settings profiles", format = 2 } })), "newer")
    local plan = assert(Options.importPlan({ { kind = "KnoxAtlas settings profiles", format = 1 }, { t = "profile", name = "A", values = {} } }))
    Store.blocked["shared/profiles"] = true
    eq(Options.importApply(plan), false) eq(#Options.profiles, 0)
    Store.blocked["shared/profiles"] = nil
end)

test("exported, the file reads back as the same profiles in another world", function()
    fresh()
    Options.set("arrive", 35)
    assert(Options.saveProfile("Travel"))
    eq(Store.writeFile("out.txt", Options.exportRows()), true)
    local written = files["KnoxAtlas/out.txt"]
    fresh()
    files["KnoxAtlas/import-profiles.txt"] = written
    local rows = Store.readFile("import-profiles.txt")
    local plan = assert(Options.importPlan(rows))
    eq(#plan.add, 1) eq(plan.add[1].name, "Travel") eq(plan.add[1].values.arrive, 35)
end)

-- Every reason a profile can be refused or a value flagged has words.
test("every refusal and every flag has its words", function()
    for _, why in ipairs({ "still loading", "no name", "too long", "taken", "too many", "not saved", "nothing to undo", "no page", "not there" }) do
        assert(english["UI_KnoxAtlas_profileRefused_" .. why:gsub(" ", "_")], why)
    end
    for _, why in ipairs({ "unknown", "key", "invalid", "everywhere", "not allowed" }) do
        assert(english["UI_KnoxAtlas_profileFlag_" .. why:gsub(" ", "_")], why)
    end
    for _, scope in ipairs({ "page", "world", "session" }) do
        assert(english["UI_KnoxAtlas_profileApply_" .. scope] and english["UI_KnoxAtlas_profileApplyAsk_" .. scope] and english["UI_KnoxAtlas_profileApplied_" .. scope], scope)
    end
end)

T.finish()
