-- Fixes for three defects of game test batch 6 (docs: tools/trace.py rows NAV-04, NAV-14, QRY-01). Not checked in the game.
--  1. The area question's dialog was wider than the screen. In the game (1600x900, font size option 2, the Small font) the sentence
--     "This leaves the way to B without a road (the roads it needs are avoided; 1 leg(s) in all), drawn as a straight line. Never go
--     near here within 25 m: the route becomes 200 m (it is 330 m now). Apply it?" is 201 characters and 1143 px, and the dialog
--     was 1153 px wide (left 610, right 1763), so the sentence was cut after "200 m". The stand-in font here measures every
--     character as 1143 / 201 px, the proportion the game gave. The dialog's width is worked out by ISModalDialog.CalcSize, copied
--     below from the game's Lua (media/lua/client/ISUI/ISModalDialog.lua), which widens the box to the longest line.
--  2. A straight leg that is "close" or "shorter on foot" showed only "straight line" on the stop's row.
--  3. detour<100 answered "detour<100 can't be searched for"; the field takes near, short, long or far.
--   lua5.1 tests/run.lua [path to the game's media folder] lab_b6_fixes
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq = T.test, T.eq

local Json = require "KnoxAtlas/Json"
T.quietLog()
T.installGame({})
T.installFonts()
local PX = 1143 / 201 -- px of a character, the game's measurement
getTextManager = function() return { getFontHeight = function() return 12 end, MeasureStringX = function(_, _, x) return #x * PX end } end
package.preload["ISUI/ISPanelJoypad"] = function() return true end
package.preload["ISUI/ISButton"] = function() return true end
package.preload["ISUI/ISPanel"] = function() return true end
package.preload["ISUI/ISTextEntryBox"] = function() return true end
ISPanelJoypad = { derive = function(self) return setmetatable({}, { __index = self }) end, setWidth = function(o, w) o.width = w end }
ISPanel = ISPanelJoypad
getTexture = function() return {} end
isClient = function() return false end
T.loadKeepingEnv("KnoxAtlas/Game")
local Ask = require "KnoxAtlas/ui/Ask"
local Theme = require "KnoxAtlas/ui/Theme"
local Query = require "KnoxAtlas/Query"
local Route = require "KnoxAtlas/Route"
local Trip = require "KnoxAtlas/Trip"
local Game = require "KnoxAtlas/Game"

local strings
do
    local f = assert(io.open("Contents/mods/KnoxAtlas/42/media/lua/shared/Translate/EN/UI.json"))
    strings = assert(Json.decode(f:read("*a")))
    f:close()
end
local function english(key, ...)
    local text = assert(strings[key], key)
    for i, v in ipairs({ ... }) do text = string.gsub(text, "%%" .. i, (string.gsub(v, "%%", "%%%%"))) end
    return text
end

-- 1. The dialog -------------------------------------------------------------------------------------------------------------
local REPORTED = "This leaves the way to B without a road (the roads it needs are avoided; 1 leg(s) in all), drawn as a straight line. "
    .. "Never go near here within 25 m: the route becomes 200 m (it is 330 m now). Apply it?"

-- ISModalDialog.CalcSize as the game has it (UIFont.Small, 10 px of padding, a button 100 px wide).
local function calcSize(width, height, text)
    local textWid = 0
    for line in string.gmatch(text .. "\n", "(.-)\n") do textWid = math.max(textWid, getTextManager():MeasureStringX(UIFont.Small, line)) end
    local need = math.max(textWid + 10, 100 * 2 + 10 * 3 + 2)
    if width < need then width = need end
    return width, height
end

local screenWidth = 1600
getCore = function() return { getScreenWidth = function() return screenWidth end, getScreenHeight = function() return 900 end } end
local made
ISModalDialog = {
    new = function(_, x, y, w, h, text)
        made = { text = text, width = (calcSize(w, h, text)) }
        return setmetatable({}, { __index = function() return function() end end })
    end,
}
JoypadState = { players = {} }

test("the stand-in measures the reported sentence as the game did: 201 characters, 1143 px", function()
    eq(#REPORTED, 201 + 0, "characters") -- the report counted the sentence as shown, "leg(s)" included
    eq(math.floor(Theme.width(REPORTED, UIFont.Small) + 0.5), 1143)
end)

test("the reported question, at 1600x900, is a dialog narrower than the screen and no line of it is cut", function()
    screenWidth = 1600
    Ask.confirm("test.ask", REPORTED, function() end)
    -- The most a line may take is 40% of 1600 = 640 px, so a dialog is at most 650 px wide: well inside the screen (the game's
    -- own was 1153 px, left 610 and right 1763).
    assert(made.width <= 650, "the dialog is " .. made.width .. " px wide")
    assert(made.width < 1600 - 40, "inside the screen")
    -- Every word of the question is still there, in order.
    eq((string.gsub(made.text, "%s+", " ")), REPORTED)
    eq(string.find(made.text, "...", 1, true), nil, "nothing was cut")
end)

test("the lines break between the sentences first, then between words, and every line fits", function()
    screenWidth = 1600
    Ask.confirm("test.ask", REPORTED, function() end)
    local lines = {}
    for line in string.gmatch(made.text .. "\n", "(.-)\n") do lines[#lines + 1] = line end
    -- Worked out by hand at 5.687 px a character and 640 px: a line holds at most 112 characters. The first sentence is 113
    -- characters ("...a straight line."), so it breaks once, between words; the second (74) fits whole; the question is its own line.
    eq(#lines, 4)
    eq(lines[3], "Never go near here within 25 m: the route becomes 200 m (it is 330 m now).")
    eq(lines[4], "Apply it?")
    assert(string.find(lines[1], "^This leaves the way to B") and string.sub(lines[2], -1) == ".", "the first sentence is lines 1 and 2")
    for _, line in ipairs(lines) do assert(Theme.width(line, UIFont.Small) <= 640, "a line is " .. Theme.width(line, UIFont.Small) .. " px") end
end)

test("a short question stays on one line at the dialog's own width, and the text it logs is the one given", function()
    screenWidth = 1600
    Ask.confirm("test.ask", "Remove Bravo?", function() end)
    eq(made.text, "Remove Bravo?") eq(made.width, 380 > calcSize(0, 0, made.text) and 380 or made.width)
    eq(Ask.wrap("One. Two."), "One.\nTwo.")
end)

test("on a narrow screen the dialog is still inside it", function()
    screenWidth = 800 -- 40% is 320, under the dialog's 380: a line may take 370 px, and the screen less 40 is 760
    eq(Ask.maxTextWidth(), 370)
    Ask.confirm("test.ask", REPORTED, function() end)
    assert(made.width <= 380, "the dialog is " .. made.width)
    screenWidth = 400
    eq(Ask.maxTextWidth(), 360) -- never wider than the screen less 40
    Ask.confirm("test.ask", REPORTED, function() end)
    assert(made.width <= 400, "the dialog is " .. made.width .. ", its own least is 380")
    -- One word wider than any line is cut, not allowed to widen the dialog.
    local long = string.rep("x", 200)
    eq(Theme.width(Ask.wrap("a " .. long .. " b", 360), UIFont.Small) > 0, true)
    for line in string.gmatch(Ask.wrap("a " .. long .. " b", 360) .. "\n", "(.-)\n") do assert(Theme.width(line, UIFont.Small) <= 360, line) end
    screenWidth = 1600
end)

test("the text's own line breaks stay, as the game writes them (\\n)", function()
    eq(Ask.wrap("one\\ntwo"), "one\ntwo")
end)

test("1 leg and 2 legs, in the singular and the plural", function()
    local one = english("UI_KnoxAtlas_brokeAsk", "B", "the roads it needs are avoided")
    local many = english("UI_KnoxAtlas_brokeAskMany", "B", "the roads it needs are avoided", "2")
    eq(one, "This leaves the way to B without a road (the roads it needs are avoided; 1 leg in all), drawn as a straight line.")
    eq(many, "This leaves the way to B without a road (the roads it needs are avoided; 2 legs in all), drawn as a straight line.")
    assert(not string.find(one .. many, "(s)", 1, true))
end)

test("Ask.tell wraps its text as Ask.confirm does", function()
    screenWidth = 1600
    Ask.tell("test.tell", REPORTED)
    assert(made.width <= 650, "the dialog is " .. made.width)
    eq((string.gsub(made.text, "%s+", " ")), REPORTED)
end)

test("Ask.choose wraps its text and keeps its buttons inside the screen, a long label cut", function()
    screenWidth = 1600
    Theme.small = UIFont.Small
    local panel
    local realPanel, realButton = ISPanel, ISButton
    ISPanel = { new = function(_, x, y, w, h)
        panel = setmetatable({ width = w, x = x, buttons = {} }, { __index = function() return function() end end })
        return panel
    end }
    ISButton = { new = function(_, x, y, w, h, label) local b = setmetatable({ bw = w, label = label }, { __index = function() return function() end end }) b.x = x panel.buttons[#panel.buttons + 1] = b return b end }
    local ok, why = pcall(function()
        Ask.choose("test.choose", REPORTED, "Keep the route and " .. string.rep("long ", 40), function() end, "Second", function() end)
        -- Worked out by hand: a line takes at most 640 px, the panel adds 32; three buttons and 40 px of padding fit the same.
        assert(panel.width <= 640 + 32, "the panel is " .. panel.width)
        for _, b in ipairs(panel.buttons) do assert(b.x >= 0 and b.x + b.bw <= panel.width, "a button is outside the panel") end
        assert(string.find(panel.buttons[1].label, "...", 1, true), "the long label was cut")
    end)
    ISPanel, ISButton = realPanel, realButton
    if not ok then error(why, 0) end
end)

-- 2. The stop's row ----------------------------------------------------------------------------------------------------------
local Dock = require "KnoxAtlas/ui/Dock"
local Rows = require "KnoxAtlas/ui/Rows"
local Actions = require "KnoxAtlas/ui/Actions"
local Menus = require "KnoxAtlas/ui/Menus"

local function stopRow(why, length)
    Route.clear() Route.resetUndo()
    Route.env.position = function() return 0, 0 end
    Route.env.driving = function() return false end
    Route.goTo({ name = "Far", x = length, y = 0 })
    local stop = Route.plan.stops[1]
    Route.legs = { { stop = stop, direct = true, why = why, length = length, startGap = 0, endGap = 0, roads = {}, pts = { 0, 0, length, 0 } } }
    local view = Dock.tripView()
    for _, row in ipairs(view.rows) do if row.number then return row end end
end

local function withEnglish(fn)
    local saved = getText
    getText = function(key, ...) return english(key, ...) end
    local savedDistance, savedTime = Game.distance, getGameTime
    getGameTime = function() return { getWorldAgeHours = function() return 100 end } end
    Game.distance = function(d) return string.format("%d m", math.floor(d + 0.5)) end
    local Dusk = require "KnoxAtlas/Dusk"
    local savedPlayer = Game.player
    Game.player = function() return nil end
    local savedRead = Dusk.env.read
    Dusk.env.read = function() return { tod = 12, dawn = 6, dusk = 19, perSecond = 24 / 3600 } end
    local ok, why = pcall(fn)
    Dusk.env.read, Game.player = savedRead, savedPlayer
    getText, Game.distance, getGameTime = saved, savedDistance, savedTime
    Route.clear() Route.resetUndo()
    if not ok then error(why, 0) end
end

test("a straight leg that is close by says so on the stop's row, with the sentence in its explanation", function()
    withEnglish(function()
        local row = stopRow("close", 100)
        assert(string.find(row.sub or row.lines[1], "straight: close by", 1, true), "the row: " .. tostring(row.sub or row.lines[1]))
        assert(not string.find(row.sub or row.lines[1], "straight line", 1, true))
        eq(row.explain[1], "This stop is closer than 140 m on foot, so the leg is drawn as a straight line and no road is looked for.")
        -- It opens from the row's menu, in front of the place's own actions.
        local opened
        local realOpen = Menus.open
        Menus.open = function(actions) opened = actions end
        row.menu(nil, 0, 0, nil)
        Menus.open = realOpen
        -- The sentence is broken into rows to fit the menu (420 px), word for word.
        local said = {}
        for _, action in ipairs(opened) do if action.info then said[#said + 1] = action.label end end
        eq(table.concat(said, " "), row.explain[1]) eq(opened[1].info, true)
        assert(#opened > #said, "the place's actions follow")
    end)
end)

test("a straight leg that is shorter on foot says so on the stop's row, with the sentence in its explanation", function()
    withEnglish(function()
        local row = stopRow("shorter on foot", 330)
        assert(string.find(row.sub or row.lines[1], "straight: shorter on foot", 1, true), "the row: " .. tostring(row.sub or row.lines[1]))
        eq(row.explain[1], "On foot, the way by road is more than twice as long as the straight line, so the leg is drawn as a straight line.")
    end)
end)

test("the other straight legs keep their own words and have no explanation of this kind", function()
    withEnglish(function()
        local row = stopRow("no road nearby", 330)
        assert(string.find(row.sub or row.lines[1], "straight line: no road nearby", 1, true))
        eq(row.explain, nil)
        row = stopRow("roads not ready", 330)
        assert(string.find(row.sub or row.lines[1], "straight line", 1, true))
        eq(row.explain, nil)
    end)
end)

test("the short reasons fit the dock's narrowest subtitle line with the distance and time", function()
    for _, tag in ipairs({ english("UI_KnoxAtlas_whyClose"), english("UI_KnoxAtlas_whyFoot") }) do
        assert(#tag <= 26, tag)
    end
end)

-- 3. A facet given a value it does not take ------------------------------------------------------------------------------------
local SearchBox = require "KnoxAtlas/ui/SearchBox"

local function answer(text)
    local tree, problem, detail = Query.parse(text)
    eq(tree, nil, text)
    return problem, detail
end

local function shown(text)
    local problem, detail = answer(text)
    local rows
    local box = setmetatable({
        entry = { getInternalText = function() return text end },
        list = { rows = {}, setRows = function(self, r) self.rows = r rows = r end },
        facetMemo = {}, showChips = function() end, syncBar = function() end,
    }, { __index = SearchBox })
    local real = getText
    getTimestampMs = getTimestampMs or function() return 0 end
    getText = function(key, ...) return english(key, ...) end
    local ok, why = pcall(SearchBox.show, box, text, { problem = problem, detail = detail, results = {}, total = 0 }, 0)
    getText = real
    if not ok then error(why, 0) end
    return rows and rows[1] and rows[1].title
end

test("detour<100 says which values the detour field takes", function()
    eq(answer("detour<100"), "value")
    eq(select(2, answer("detour<100")), "detour<100")
    eq(shown("detour<100"), "detour takes near, short, long or far")
    eq(shown("detour:nearby"), "detour takes near, short, long or far")
    eq(shown("DETOUR>=3"), "detour takes near, short, long or far")
end)

test("any facet with a set of values says them, in the words the field has", function()
    eq(shown("is:bogus"), "is takes seen or saved")
    eq(shown("access:ajar"), "access takes open or closed")
    eq(shown("fresh:never"), "fresh takes day, week or older")
    eq(shown("evidence:rumour"), "evidence takes seen, likely, listed, saved, map or definition")
end)

test("a field that takes numbers or any text keeps the old message", function()
    eq(shown("age:old"), "age:old can't be searched for")
    eq(shown("cat<3"), "cat<3 can't be searched for")
    eq(shown("has:in"), "has:in can't be searched for")
end)

test("the words a field takes are read from the field itself", function()
    local field, words = Query.valuesOf("detour<100")
    eq(field, "detour") eq(table.concat(words, ","), "near,short,long,far")
    eq(Query.valuesOf("age:old"), nil) eq(Query.valuesOf("nonsense"), nil) eq(Query.valuesOf(nil), nil)
end)

T.finish()
