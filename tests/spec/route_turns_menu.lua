-- The route's turn rules as the player sets them (NAV-23, PRD 13 "turn penalties"): the rows of the route's menu, the
-- preview they go through, and the vehicle's heading the first leg starts with. Expected values are worked out by hand
-- from the request and the rules in docs/developing.md, never read back from the code under test.
--   lua5.1 tests/run.lua [path to the game's media folder] route_turns_menu
package.path = "tests/?.lua;" .. package.path
local T = require "lib"
local test, eq, near = T.test, T.eq, T.near

local Roads = require "KnoxAtlas/Roads"
local Route = require "KnoxAtlas/Route"
local Trip = require "KnoxAtlas/Trip"
T.quietLog()
local files = {}
T.installGame({ files = function() return files end })
T.installFonts()

-- Game puts the game's own Route.env in place: the vehicle's heading is part of it.
local Game = require "KnoxAtlas/Game"
local gameEnv = Route.env
local Actions = require "KnoxAtlas/ui/Actions"
local Ask = require "KnoxAtlas/ui/Ask"

local px, py, driving = 0, 0, true
Route.env = { position = function() return px, py end, driving = function() return driving end }
Trip.env = { now = function() return 0 end, arrive = function() return 15 end }
getText = function(k, ...) return string.gsub(k, "^UI_KnoxAtlas_", "") .. "(" .. table.concat({ ... }, ",") .. ")" end
Game.distance = function(d) return tostring(math.floor(d + 0.5)) .. "m" end
local asked, told = {}, {}
Ask.confirm = function(_, text, fn) asked[#asked + 1] = { text = text, yes = fn } end
Game.tell = function(key) told[#told + 1] = key end

local function find(list, id) for _, a in ipairs(list) do if a.id == id then return a end end end
local function rows() return find(Actions.routeChildren(), "turns").children() end
local function names(leg)
    local out = {}
    for _, r in ipairs(leg.roads) do if out[#out] ~= r.street.name then out[#out + 1] = r.street.name end end
    return table.concat(out, ",")
end

-- From (0,0) to (200,100): along the row and up the column, 300 tiles with one right angle at (200,0); or along the
-- loop, one street round by (0,110) and (200,110), 110 + 200 + 10 = 320 tiles and no junction on the way.
local function town()
    Roads.build({ T.street("row", 6, 0, 0, 200, 0), T.street("col", 6, 200, 0, 200, 100), T.street("loop", 6, 0, 0, 0, 110, 200, 110, 200, 100) })
end
local function fresh(x, y, onFoot)
    px, py, driving = x, y, not onFoot
    Route.turns = {}
    Route.objective = "short"
    Route.clear() Route.resetUndo()
    asked, told = {}, {}
end

test("the route's menu offers its turn rules, with the weights said as the player's choice and the rules in force ticked", function()
    town() fresh(0, 0)
    local action = find(Actions.routeChildren(), "turns")
    eq(action.label, "routeTurns()")
    local ok, why = action.when({})
    eq(ok, false) eq(why, "no route")
    Route.goTo({ name = "Corner", x = 200, y = 100 })
    eq((action.when({})), true)
    local list = rows()
    eq(list[1].info, true) eq(list[1].label, "turnsAbout()", "the first row says the weights are a choice, not measured")
    -- The weights of each choice, as Route.TURN_COSTS states them: some, a turn 30 and a U-turn 120; strong, 90 and 360.
    eq(find(list, "turns.off").label, "turnsOff()")
    eq(find(list, "turns.some").label, "turns_some(30,120)")
    eq(find(list, "turns.strong").label, "turns_strong(90,360)")
    eq(find(list, "uturn.allow").label, "turnsUturnAllow()")
    eq(find(list, "uturn.ban").label, "turnsUturnBan()")
    eq(find(list, "turns.off").checked(), true) eq(find(list, "turns.some").checked(), false)
    eq(find(list, "uturn.allow").checked(), true) eq(find(list, "uturn.ban").checked(), false)
end)

test("a weight that moves the road is asked about first, applied on yes as one undo, and kept for the next plan", function()
    town() fresh(0, 0)
    Route.goTo({ name = "Corner", x = 200, y = 100 })
    near(Route.legs[1].length, 300) eq(names(Route.legs[1]), "row,col")
    local undos = #Route.undo
    eq(find(rows(), "turns.some").run({}), "previewing")
    -- With a turn at 30 the corner costs 330 against the loop's 320: the route would be 320 instead of 300.
    eq(#asked, 1) eq(Route.plan.turns, nil, "nothing changed before yes")
    assert(asked[1].text:find("editAsk(turns_some(30,120),320m,300m)", 1, true), asked[1].text)
    asked[1].yes()
    eq(Route.plan.turns.turn, 30) eq(Route.plan.turns.uturn, 120) eq(Route.plan.turns.noUturn, false)
    eq(names(Route.legs[1]), "loop") near(Route.legs[1].length, 320) near(Route.legs[1].cost, 320)
    eq(#Route.undo, undos + 1)
    eq(find(rows(), "turns.some").checked(), true) eq(find(rows(), "turns.off").checked(), false)
    -- What a new plan starts with is the player's last choice (as the objective is).
    eq(Route.turns.turn, 30)
    Route.undoLast()
    eq(Route.plan.turns, nil) eq(names(Route.legs[1]), "row,col")
    -- Refused (the dialog's No never runs it): nothing changes.
    find(rows(), "turns.strong").run({})
    eq(#asked, 2) eq(Route.plan.turns, nil)
    -- A new plan starts with the rules last chosen.
    Route.turns = { turn = 30, uturn = 120 }
    Route.clear() Route.goTo({ name = "Corner", x = 200, y = 100 })
    eq(Route.plan.turns.turn, 30) eq(names(Route.legs[1]), "loop")
end)

test("on foot the rules change no road, so the choice is applied at once; the U-turn ban keeps the weights chosen", function()
    town() fresh(0, 0, true)
    Route.goTo({ name = "Corner", x = 200, y = 100 })
    find(rows(), "turns.some").run({})
    eq(#asked, 0, "nothing on the road moves on foot") eq(Route.plan.turns.turn, 30)
    find(rows(), "uturn.ban").run({})
    eq(#asked, 0) eq(Route.plan.turns.noUturn, true) eq(Route.plan.turns.turn, 30, "the weights are kept")
    eq(find(rows(), "uturn.ban").checked(), true) eq(find(rows(), "uturn.allow").checked(), false)
    eq(find(rows(), "turns.some").checked(), true)
    -- Choosing what is in force already changes nothing (no undo step).
    local undos = #Route.undo
    eq(find(rows(), "uturn.ban").run({}), false) eq(#Route.undo, undos)
end)

test("a ban that leaves a leg without a way says so first, naming the turn rules, and the dock has words for it", function()
    -- A road chosen for the stop is a dead end eastward from (0,0): driven east to (100,0) it must be turned back on at the
    -- road's end to reach the stop (-50,0). With U-turns at junctions banned there is no way; with them allowed there is
    -- (100 + 100 + 50 + the 100 to it), so the rules, and nothing else, are the cause.
    Roads.build({ T.street("lead", 6, -100, 0, 0, 0), T.street("dead", 6, 0, 0, 100, 0) })
    fresh(-100, 0)
    Route.goTo({ name = "Home", x = -50, y = 0 })
    eq(Route.chooseRoad(Roads.at(50, 0, 5), "use", "E", nil, Route.plan.stops[1]), true)
    eq(Route.legs[1].direct, nil)
    find(rows(), "uturn.ban").run({})
    eq(#asked, 1)
    assert(asked[1].text:find("^brokeAsk%(Home,brokeTurns%(%)%)"), asked[1].text)
    asked[1].yes()
    eq(Route.legs[1].direct, true) eq(Route.legs[1].why, "no route under turn rules")
    local source = assert(io.open("Contents/mods/KnoxAtlas/42/media/lua/client/KnoxAtlas/ui/Dock.lua")):read("*a")
    assert(source:find('["no route under turn rules"] = "whyTurns"', 1, true), "the dock names the reason")
    local json = assert(io.open("Contents/mods/KnoxAtlas/42/media/lua/shared/Translate/EN/UI.json")):read("*a")
    for _, key in ipairs({ "whyTurns", "brokeTurns", "routeTurns", "turnsAbout", "turnsOff", "turns_some", "turns_strong", "turnsUturnAllow", "turnsUturnBan" }) do
        assert(json:find('"UI_KnoxAtlas_' .. key .. '"', 1, true), key)
    end
end)

test("the vehicle's heading is the way it moved over the last two seconds, kept while it stands, and none on foot", function()
    eq(gameEnv.heading, Game.heading, "Game gives Route its heading")
    local x, y, inCar = 0, 0, true
    local player = { getX = function() return x end, getY = function() return y end, getVehicle = function() return inCar and {} or nil end }
    local savedPlayer, savedPaused = Game.player, isGamePaused
    Game.player = function() return player end
    isGamePaused = function() return false end
    local ok, err = pcall(function()
        Game.sampleHeading(player)
        eq(Game.heading(), nil, "one look says nothing")
        x = 1 Game.sampleHeading(player)
        eq(Game.heading(), nil, "a tile is creeping, not a heading")
        x, y = 3, -1 Game.sampleHeading(player)
        local dx, dy = Game.heading()
        eq(dx, 3) eq(dy, -1)
        -- Standing at a stop for longer than the window: the last way it moved 2 tiles or more is kept. The window holds
        -- eight looks: once (0,0) has left it, (1,0) to (3,-1) is still the way it moved (2, -1, more than 2 tiles); once
        -- (1,0) has left too, it has not moved in the window, and (2, -1) stays.
        for _ = 1, 12 do Game.sampleHeading(player) end
        dx, dy = Game.heading()
        eq(dx, 2) eq(dy, -1)
        -- Out of the vehicle: none, and none again until it has moved once back in.
        inCar = false Game.sampleHeading(player)
        eq(Game.heading(), nil)
        inCar = true Game.sampleHeading(player)
        eq(Game.heading(), nil)
    end)
    Game.player, isGamePaused = savedPlayer, savedPaused
    assert(ok, err)
end)

T.finish()
