-- Draws the route, pins, saved places and searched buildings on the full map and
-- the minimap, and answers "what is under the cursor". All of this happens every frame
-- the map is open, so lines are simplified to what the zoom can show and everything
-- off screen is left out early.
local Theme = require "KnoxAtlas/ui/Theme"
local Targets = require "KnoxAtlas/ui/Targets"
local Select = require "KnoxAtlas/ui/Select"
local Route = require "KnoxAtlas/Route"
local Roads = require "KnoxAtlas/Roads"
local Trip = require "KnoxAtlas/Trip"
local Places = require "KnoxAtlas/Places"
local Memory = require "KnoxAtlas/Memory"
local World = require "KnoxAtlas/World"
local Options = require "KnoxAtlas/Options"
local Sightings = require "KnoxAtlas/Sightings"
local Game = require "KnoxAtlas/Game"
local Util = require "KnoxAtlas/Util"
local Log = require "KnoxAtlas/Log"
local Work = require "KnoxAtlas/Work"
local MapLayer = { hits = {} }

local SIZE = 22
local OWN_VEHICLE = { 0.6, 0.85, 1 }

-- World to screen for this frame. The map's own projection is a straight scaling and
-- turning, so three points give all of it; asking the engine for each point costs far
-- more. A fourth point checks that it still holds, and the engine is asked if not.
local function projector(map)
    local api = map.mapAPI
    local cx, cy = api:uiToWorldX(map.width / 2, map.height / 2), api:uiToWorldY(map.width / 2, map.height / 2)
    local STEP = 500
    local x0, y0 = api:worldToUIX(cx, cy), api:worldToUIY(cx, cy)
    local ax, ay = (api:worldToUIX(cx + STEP, cy) - x0) / STEP, (api:worldToUIY(cx + STEP, cy) - y0) / STEP
    local bx, by = (api:worldToUIX(cx, cy + STEP) - x0) / STEP, (api:worldToUIY(cx, cy + STEP) - y0) / STEP
    local px, py = cx - 400, cy + 300
    local ex, ey = x0 - 400 * ax + 300 * bx, y0 - 400 * ay + 300 * by
    if math.abs(ex - api:worldToUIX(px, py)) + math.abs(ey - api:worldToUIY(px, py)) > 1.5 then
        return function(x, y) return api:worldToUIX(x, y), api:worldToUIY(x, y) end, nil
    end
    -- Also a key for the view: the same key, the same place on screen for every point.
    local key = string.format("%.3f,%.3f,%.3f,%.3f,%.6f,%.6f,%.6f,%.6f", cx, cy, x0, y0, ax, ay, bx, by)
    return function(x, y)
        local dx, dy = x - cx, y - cy
        return x0 + dx * ax + dy * bx, y0 + dx * ay + dy * by
    end, key
end

-- The route's drawing calls, kept while they are drawn so a frame with the same view and
-- route can draw them again without working them out (a flat list, ten values a call).
-- They go to the panel's Java object straight away, as ISUIElement:drawLine and drawRect
-- do after their checks (vanilla ISUIElement.lua): with hundreds of dashes a frame, the
-- two Lua calls before each one cost more than drawing it.
local REC, RECN = nil, 0
local function drawLineKept(map, x1, y1, x2, y2, width, a, r, g, b)
    local jo = map.javaObject
    if jo then jo:DrawLine(nil, x1, y1, x2, y2, width, r, g, b, a) end
    if REC then
        REC[RECN + 1], REC[RECN + 2], REC[RECN + 3], REC[RECN + 4], REC[RECN + 5] = 1, x1, y1, x2, y2
        REC[RECN + 6], REC[RECN + 7], REC[RECN + 8], REC[RECN + 9], REC[RECN + 10] = width, a, r, g, b
        RECN = RECN + 10
    end
end
local function drawRectKept(map, x, y, w, h, a, r, g, b)
    local jo = map.javaObject
    if jo and not map.isCollapsed then jo:DrawTextureScaledColor(nil, x, y, w, h, r, g, b, a) end
    if REC then
        REC[RECN + 1], REC[RECN + 2], REC[RECN + 3], REC[RECN + 4], REC[RECN + 5] = 2, x, y, w, h
        REC[RECN + 6], REC[RECN + 7], REC[RECN + 8], REC[RECN + 9], REC[RECN + 10] = a, r, g, b, 0
        RECN = RECN + 10
    end
end
local function replay(map, list, n)
    local jo = map.javaObject
    if not jo or map.isCollapsed then return end
    for i = 1, n, 10 do
        if list[i] == 1 then
            jo:DrawLine(nil, list[i + 1], list[i + 2], list[i + 3], list[i + 4], list[i + 5], list[i + 7], list[i + 8], list[i + 9], list[i + 6])
        else
            jo:DrawTextureScaledColor(nil, list[i + 1], list[i + 2], list[i + 3], list[i + 4], list[i + 6], list[i + 7], list[i + 8], list[i + 5])
        end
    end
end

-- One straight piece, cut to the panel so nothing is drawn outside the minimap.
local function line(map, x1, y1, x2, y2, width, c, a)
    local w, h = map.width, map.height
    if (x1 < 0 and x2 < 0) or (y1 < 0 and y2 < 0) or (x1 > w and x2 > w) or (y1 > h and y2 > h) then return end
    if x1 < 0 or x1 > w or y1 < 0 or y1 > h or x2 < 0 or x2 > w or y2 < 0 or y2 > h then
        local dx, dy, t0, t1 = x2 - x1, y2 - y1, 0, 1
        for side = 1, 4 do
            local p = side == 1 and -dx or side == 2 and dx or side == 3 and -dy or dy
            local q = side == 1 and x1 or side == 2 and w - x1 or side == 3 and y1 or h - y1
            if p == 0 then
                if q < 0 then return end
            else
                local r = q / p
                if p < 0 then
                    if r > t1 then return end
                    if r > t0 then t0 = r end
                else
                    if r < t0 then return end
                    if r < t1 then t1 = r end
                end
            end
        end
        x1, y1, x2, y2 = x1 + t0 * dx, y1 + t0 * dy, x1 + t1 * dx, y1 + t1 * dy
    end
    drawLineKept(map, x1, y1, x2, y2, width, a, c[1], c[2], c[3])
end

-- Preparing a leg to be drawn ----------------------------------------------------------------------------------------------
-- The route's line is drawn from what is worked out from every point of a leg, and a leg of 28 km has thousands: the box
-- around it, its stretches through discovered and undiscovered country, and those simplified for a zoom. Each is a job in
-- steps (MapLayer.boxJob, runsJob, lodJob: `step, out = make(...)`, and `step()` is true once `out` holds the answer), a
-- step bounded by a count of points (and by the clock, Util.slice) whatever the length of the leg. They wait in one queue
-- (`Prep`) that one Work job ("mapprep") goes through. A frame draws what is ready: until the stretches for its zoom are
-- made, those of the nearest zoom that has them; with none, or before the box or the stretches through undiscovered country
-- are known, a straight dashed line from one end to the other, which is how the map draws the route where it does not show
-- it. Such a frame is not kept to be drawn again (`map.kaRouteKey`).
local BOX_STEP = 500      -- points of a leg looked at a step for its box
local RUNS_STEP = 64      -- places along a leg asked whether they are discovered (Game.known: a call to the game each)
local SIMPLIFY_STEP = 100 -- distances from a point to a piece measured a step, simplifying a stretch for a zoom
local STRETCH_STEP = 8    -- pieces of up to STRETCH + 1 points made a step
local MATCH_STEP = 200    -- stretches of a leg compared a step with those it had
local STRETCH = 24
local PIECE = 40

-- The box around a leg's points: { x1, y1, x2, y2 }.
local function boxJob(p)
    local out, b, k, last = {}, { p[1], p[2], p[1], p[2] }, 3, #p - 1
    return function()
        local stop = math.min(last, k + BOX_STEP * 2 - 2)
        for j = k, stop, 2 do
            local px, py = p[j], p[j + 1]
            if px < b[1] then b[1] = px elseif px > b[3] then b[3] = px end
            if py < b[2] then b[2] = py elseif py > b[4] then b[4] = py end
        end
        k = stop + 2
        if k <= last then return false end
        out.box = b
        return true
    end, out
end
MapLayer.boxJob = boxJob

-- The stretches of a leg the player may see and those through country they have not discovered, of which only the two ends
-- are shown: the leg is looked at every PIECE tiles (and at each of its points), and neighbours share the point where one
-- ends and the next begins. `out.runs` is the list, `out.hidden` whether any of it is undiscovered.
local function runsJob(pts)
    local out, n = {}, #pts / 2
    local runs, run, hiddenAny = {}, nil, false
    local function add(x, y, known)
        if not run or run.known ~= known then
            local last = run
            run = { known = known, pts = {}, lod = {} }
            runs[#runs + 1] = run
            if last then
                run.pts[1], run.pts[2] = last.pts[#last.pts - 1], last.pts[#last.pts]
            end
        end
        run.pts[#run.pts + 1], run.pts[#run.pts + 2] = x, y
        if not known then hiddenAny = true end
    end
    local i, p, pieces, ax, ay, bx, by = 2, 0, 0, nil, nil, nil, nil
    local begun = false
    return function()
        local over, units = Util.slice(8), 0
        if not begun then
            begun, units = true, 1
            add(pts[1], pts[2], Game.known(pts[1], pts[2]))
        end
        while i <= n do
            if p >= pieces then
                ax, ay, bx, by = pts[i * 2 - 3], pts[i * 2 - 2], pts[i * 2 - 1], pts[i * 2]
                pieces, p = math.max(1, math.ceil(Util.dist(ax, ay, bx, by) / PIECE)), 0
            end
            p = p + 1
            local f = p / pieces
            local x, y = ax + (bx - ax) * f, ay + (by - ay) * f
            add(x, y, Game.known(x, y))
            if p >= pieces then i = i + 1 end
            units = units + 1
            if units >= RUNS_STEP or over() then return false end
        end
        out.runs, out.hidden = runs, hiddenAny
        return true
    end, out
end
MapLayer.runsJob = runsJob

-- A stretch for a zoom level: simplified (points that stray less than the level's tolerance from the line are left out,
-- each dropped point checked against the piece that replaces it, and a long gentle run cut now and then so the check stays
-- short), then cut into pieces with the box around each, so those off screen are left out at once. `out.list`.
local function lodJob(src, level)
    local out, tolerance, n0 = {}, level == 0 and 0 or 2 ^ (level - 1), #src / 2
    local pts, from, i = src, nil, nil
    if n0 > 2 and tolerance >= 0.5 then pts, from, i = { src[1], src[2] }, 1, 2 end
    local list, at, n = nil, 1, nil
    return function()
        local over, units = Util.slice(16), 0
        if from then
            while i <= n0 - 1 do
                -- A point is checked against up to 24 before it: begun only if they all fit in the step (or it is the first).
                if units > 0 and units + i - from > SIMPLIFY_STEP then return false end
                local far = false
                local fx, fy, nx, ny = src[from * 2 - 1], src[from * 2], src[i * 2 + 1], src[i * 2 + 2]
                for k = from + 1, i do
                    units = units + 1
                    if Util.project(src[k * 2 - 1], src[k * 2], fx, fy, nx, ny) > tolerance then far = true break end
                end
                if far or i - from >= 24 then
                    pts[#pts + 1], pts[#pts + 2] = src[i * 2 - 1], src[i * 2]
                    from = i
                end
                i = i + 1
                if over() then return false end
            end
            pts[#pts + 1], pts[#pts + 2] = src[n0 * 2 - 1], src[n0 * 2]
            from = nil
            return false
        end
        if not list then list, n = {}, #pts / 2 end
        local made = 0
        while at < n do
            local last = math.min(at + STRETCH, n)
            local s = { joined = at > 1, pts = {}, x1 = pts[at * 2 - 1], y1 = pts[at * 2], x2 = pts[at * 2 - 1], y2 = pts[at * 2] }
            for k = at, last do
                local x, y = pts[k * 2 - 1], pts[k * 2]
                s.pts[#s.pts + 1], s.pts[#s.pts + 2] = x, y
                s.x1, s.x2, s.y1, s.y2 = math.min(s.x1, x), math.max(s.x2, x), math.min(s.y1, y), math.max(s.y2, y)
            end
            list[#list + 1] = s
            at = last
            made = made + 1
            if made >= STRETCH_STEP or over() then return false end
        end
        out.list = list
        return true
    end, out
end
MapLayer.lodJob = lodJob

-- The zoom level a scale is drawn at: one per doubling of it.
local function levelOf(scale)
    local level, tolerance = 0, (scale < 0.5 and 1.5 or 0.8) / scale
    while tolerance > 1 and level < 8 do level, tolerance = level + 1, tolerance / 2 end
    return level
end

-- The queue. A task is one question: the box of these points, the stretches of these points as discovered now, a stretch
-- simplified for a level. It is kept on what it is about (leg.kaBoxTask, leg.kaRunsTask, run.lodWant[level]) so it is
-- asked once, and it is checked before each step and given up, with a line in the log, when the answer would no longer
-- be the one asked for: the leg has other points or left the route, the setting or what is discovered changed, the
-- stretches it was simplifying were worked out again, or no frame has drawn it for STALE routes drawn (the player zoomed
-- or moved on). A task that fails is not asked again for the same question for RETRY_MS (its leg keeps what it has).
local JOB, STALE = "mapprep", 12
MapLayer.runsRev = 0
local Prep = { list = {}, draws = 0, epoch = 0 }
MapLayer.preparing = false

local function inRoute(leg)
    local legs = Route.legs
    for i = 1, #legs do if legs[i] == leg then return true end end
    return false
end

-- A task is over (done, given up or failed): it lets go of its steps and their answer, which hold the points it walked and,
-- for stretches compared with those a leg had, the old ones; what it found is the leg's now.
local function over(t)
    if Prep.list[1] == t then table.remove(Prep.list, 1) end
    t.live, t.step, t.out, t.check, t.runs = false, nil, nil, nil, nil
    if Prep.current == t then Prep.current = nil end
end

local function prepStep()
    local t = Prep.list[1]
    if not t then return true end
    Prep.current = t
    local why
    if Prep.draws - t.wanted > STALE then why = "not drawn any more"
    elseif t.leg.pts ~= t.pts then why = "the leg has other points"
    elseif not inRoute(t.leg) then why = "the leg is no longer on the route"
    elseif t.check then why = t.check(t) end
    if why then
        Log.debug("map", { what = "route drawing: work given up", kind = t.kind, why = why, points = #t.pts / 2, steps = t.steps, level = t.level })
        over(t)
    else
        t.steps = t.steps + 1
        if t.step() then
            t.apply(t)
            Log.debug("map", { what = "route drawing: ready", kind = t.kind, points = #t.pts / 2, steps = t.steps, level = t.level })
            over(t)
        end
    end
    Prep.current = nil
    return Prep.list[1] == nil
end

-- The task that was being worked on when the job failed (its step, its check or applying its answer), if any: its leg keeps
-- what it has (a dashed line while it has nothing) and the question is asked again after RETRY_MS, not every frame, nor
-- never. A job that did not run at all (the log's guard resting it) failed no task.
local RETRY_MS = 30000
local function prepFailed()
    local t = Prep.current
    if not t then return end
    over(t)
    t.failedAt = getTimestampMs()
    Log.warn("map", { what = "route drawing: work failed; the leg keeps what it has, asked again in 30 s", kind = t.kind, points = #t.pts / 2, steps = t.steps, level = t.level })
end

local function queue(t)
    t.wanted, t.live, t.steps = Prep.draws, true, 0
    Prep.list[#Prep.list + 1] = t
end

-- Starts the job when there is work and it is not running (a job that failed or was cancelled leaves the rest queued). The
-- functions below only queue what they need; drawRoute calls this once for each kind of work it queued (the boxes, then the
-- stretches, then the zoom levels, each needing the one before), so a frame starts the job at most three times. Not once a
-- request: a job that finishes in its first slice begins again at the next call, and a slice shorter than the clock's
-- millisecond counts as nothing against the frame's budget (Work), so a frame of many short tasks would take far more.
local function serve()
    if Prep.list[1] and not Work.busy(JOB) then Work.now(JOB, prepStep, nil, prepFailed) end
end

-- Whether a task for the same question is queued (drawn again: kept) or failed less than RETRY_MS ago (not asked again yet).
local function asked(t, pts)
    if not (t and t.pts == pts) then return false end
    if t.live then t.wanted = Prep.draws return true end
    return t.failedAt ~= nil and getTimestampMs() - t.failedAt < RETRY_MS
end

local function applyBox(t) t.leg.kaBox, t.leg.kaBoxPts = t.out.box, t.pts end

-- The box of a leg's points, or nil while it is worked out (queued).
local function boxOf(leg)
    if leg.kaBoxPts == leg.pts and leg.kaBox then return leg.kaBox end
    if not asked(leg.kaBoxTask, leg.pts) then
        local step, out = boxJob(leg.pts)
        local t = { kind = "box", leg = leg, pts = leg.pts, step = step, out = out, apply = applyBox }
        leg.kaBoxTask = t
        queue(t)
    end
    if leg.kaBoxPts == leg.pts then return leg.kaBox end
    return nil
end

-- A leg's stretches as worked out: what is known of a leg changed (or it was never worked out), so drawings kept of it, on
-- either map, are stale, unless they are the same as before (as many, each discovered or not as before and as long, so the
-- same points), when the old ones are kept with the zoom levels made of them.
local function setRuns(leg, runs, all, hidden, same)
    if not same then MapLayer.runsRev = MapLayer.runsRev + 1 end
    leg.runs, leg.runsAll, leg.runsAt, leg.runsDone, leg.runsPts = runs, all, getTimestampMs(), not hidden, leg.pts
end

local function runsCheck(t)
    if Options.get("unexplored") == true then return "every stretch is shown now" end
    if t.epoch ~= Prep.epoch then return "what is discovered was forgotten" end
    return nil
end

local function applyRuns(t) setRuns(t.leg, t.out.runs, false, t.out.hidden, t.out.same) end

-- The stretches of a leg worked out afresh, then compared with those it had (made the same way, from the same points): the
-- same, the old list is kept; otherwise a new stretch that is one of the old (it begins at the same place along the leg,
-- is as long and as discovered) takes over the zoom levels made of it, so they are not made again.
local function runsTask(leg)
    local pts = leg.pts
    local sample, sampled = runsJob(pts)
    local t = { kind = "runs", leg = leg, pts = pts, epoch = Prep.epoch, check = runsCheck, apply = applyRuns }
    local matching, runs, old, k, j, fromNew, fromOld, same = false
    local function oldRuns() return leg.runsPts == pts and leg.runsAll == false and leg.runs or nil end
    -- How many places along the leg a stretch adds: all its points, but the one it shares with the stretch before.
    local function own(list, m) return #list[m].pts / 2 - (m > 1 and 1 or 0) end
    local function restart()
        old, k, j, fromNew, fromOld = oldRuns(), 1, 1, 1, 1
        same = old ~= nil and #old == #runs
    end
    t.step = function()
        if not matching then
            if not sample() then return false end
            matching, runs = true, sampled.runs
            restart()
            return false
        end
        -- Replaced between two steps (every stretch shown and hidden again): compared again with what it has now.
        if oldRuns() ~= old then restart() end
        local units = 0
        while k <= #runs do
            local o = old and old[j]
            if o and fromOld < fromNew then
                fromOld, j = fromOld + own(old, j), j + 1
            else
                local r = runs[k]
                if same and not (old[k].known == r.known and #old[k].pts == #r.pts) then same = false end
                if o and fromOld == fromNew and o.known == r.known and #o.pts == #r.pts then r.lod = o.lod end
                fromNew, k = fromNew + own(runs, k), k + 1
            end
            units = units + 1
            if units >= MATCH_STEP then return false end
        end
        t.out = { runs = same and old or runs, hidden = sampled.hidden, same = same }
        return true
    end
    return t
end

local function wantRuns(leg)
    local t = leg.kaRunsTask
    if not (asked(t, leg.pts) and t.epoch == Prep.epoch) then
        t = runsTask(leg)
        leg.kaRunsTask = t
        queue(t)
    end
end

-- The stretches of a leg to draw, or nil while they are worked out (queued). With every stretch shown (the setting) they are
-- the leg's own points, at once. `refresh` asks for them afresh though there are some (they are drawn meanwhile).
local function readyRuns(leg, all, refresh)
    -- Worked out from these points: a leg whose points were replaced (made again from part of an old one) is worked out again.
    if leg.runsPts ~= leg.pts then leg.runs, leg.runsDone = nil, nil end
    local have = leg.runs ~= nil and leg.runsAll == all
    if have and not refresh then return leg.runs end
    if all then
        if not have then
            local old = leg.runs
            setRuns(leg, { { known = true, pts = leg.pts, lod = {} } }, true, false, old ~= nil and #old == 1 and old[1].known == true and #old[1].pts == #leg.pts)
        end
        return leg.runs
    end
    wantRuns(leg)
    if leg.runs and leg.runsAll == all then return leg.runs end
    return nil
end

-- What is known of the world was let go (the map's Forget, which empties WorldMapVisited): every leg's stretches are
-- worked out again, those found wholly discovered too (they are otherwise never asked about again), what was drawn
-- from them is not replayed, and stretches being worked out from before are given up. Only the map's own button is seen
-- (ISWorldMap:onConfirmForget, Install); a reset of the record made any other way is not.
function MapLayer.forgetKnown()
    for _, leg in ipairs(Route.legs) do leg.runs, leg.runsAll, leg.runsAt, leg.runsDone = nil, nil, nil, nil end
    MapLayer.runsRev = MapLayer.runsRev + 1
    Prep.epoch = Prep.epoch + 1
    Log.info("map", { what = "discovery forgotten: the route's stretches worked out again", legs = #Route.legs })
end

local function lodCheck(t)
    if t.leg.runs ~= t.runs then return "the leg's stretches were worked out again" end
    return nil
end

local function applyLod(t) t.run.lod[t.level] = t.out.list end

-- The pieces of a stretch for a zoom level, and whether they are that level's: while they are made (queued), those of the
-- nearest level that has them (the coarser of two as near), or nil.
local function stretchesOf(leg, run, level)
    local list = run.lod[level]
    if list then return list, true end
    local want = run.lodWant
    if not want then want = {} run.lodWant = want end
    if not asked(want[level], leg.pts) then
        local step, out = lodJob(run.pts, level)
        local t = { kind = "lod", leg = leg, pts = leg.pts, runs = leg.runs, run = run, level = level, step = step, out = out, check = lodCheck, apply = applyLod }
        want[level] = t
        queue(t)
    end
    list = run.lod[level]
    if list then return list, true end
    for d = 1, 8 do
        list = run.lod[level + d] or run.lod[level - d]
        if list then return list, false end
    end
    return nil, false
end

-- Whether any of a stretch can be on the panel (the box around it, as projected).
local function stretchOnPanel(to, stretch, w, h)
    local ax, ay = to(stretch.x1, stretch.y1)
    local bx, by = to(stretch.x2, stretch.y1)
    local cx, cy = to(stretch.x1, stretch.y2)
    local dx, dy = to(stretch.x2, stretch.y2)
    return not (math.max(ax, bx, cx, dx) < -10 or math.min(ax, bx, cx, dx) > w + 10 or math.max(ay, by, cy, dy) < -10 or math.min(ay, by, cy, dy) > h + 10)
end

local SX, SY = {}, {}
local function polyline(map, to, stretch, scale, wide, narrow, dark, c)
    local w, h = map.width, map.height
    if not stretchOnPanel(to, stretch, w, h) then return end
    local pts = stretch.pts
    local n = #pts / 2
    for i = 1, n do SX[i], SY[i] = to(pts[i * 2 - 1], pts[i * 2]) end
    for pass = 1, 2 do
        local width, colour = pass == 1 and wide or narrow, pass == 1 and dark or c
        for i = stretch.joined and 1 or 2, n do
            local x, y = SX[i], SY[i]
            if i > 1 then line(map, SX[i - 1], SY[i - 1], x, y, width, colour, 1) end
            -- Fills the notch thick lines leave at a bend, where it can be seen.
            if scale > 1 and i < n and x > 4 and y > 4 and x < w - 4 and y < h - 4 then
                drawRectKept(map, x - width / 2 + 0.5, y - width / 2 + 0.5, width - 1, width - 1, 1, colour[1], colour[2], colour[3])
            end
        end
    end
end

-- Dashes are drawn 14 pixels apart while few are on screen. Each is a call to the game,
-- so with many dashed lines in view (a route of 100 stops through undiscovered country)
-- they get longer, keeping a frame near DASHES of them.
local DASHES = 600

-- The part of a line from (ax, ay) to (bx, by) inside the panel, as the fractions where it
-- enters and leaves (cut at the edges as line() does); nil when it only passes by.
local function onScreenPart(w, h, ax, ay, bx, by)
    if (ax < 0 and bx < 0) or (ay < 0 and by < 0) or (ax > w and bx > w) or (ay > h and by > h) then return nil end
    local t0, t1, dx, dy = 0, 1, bx - ax, by - ay
    for side = 1, 4 do
        local p = side == 1 and -dx or side == 2 and dx or side == 3 and -dy or dy
        local q = side == 1 and ax or side == 2 and w - ax or side == 3 and ay or h - ay
        if p == 0 then
            if q < 0 then return nil end
        else
            local r = q / p
            if p < 0 then if r > t0 then t0 = r end else if r < t1 then t1 = r end end
        end
    end
    if t1 <= t0 then return nil end
    return t0, t1
end

-- One dashed line, in screen coordinates, `period` pixels from one dash to the next.
local function dashed(map, ax, ay, bx, by, c, period)
    local w, h = map.width, map.height
    local d = Util.dist(ax, ay, bx, by)
    local n = math.floor(d / period) + 1
    local first, last = 0, n - 1
    if n > 60 then
        -- The middle of the panel is nearest to this far along.
        local _, _, _, t = Util.project(w / 2, h / 2, ax, ay, bx, by)
        local reach = (w + h) / d / 2
        first, last = math.max(0, math.floor((t - reach) * n)), math.min(n - 1, math.ceil((t + reach) * n))
        local skip = math.ceil((last - first + 1) / 90)
        if skip > 1 then n, first, last = math.ceil(n / skip), math.floor(first / skip), math.ceil(last / skip) end
    end
    -- One step along the line per dash, and a dash 0.55 of a step long, never past the
    -- end; a dash wholly on screen goes straight to the game, only those across an edge
    -- are cut first.
    local sx, sy = (bx - ax) / n, (by - ay) / n
    local ex, ey = sx * 0.55, sy * 0.55
    local r, g, b = c[1], c[2], c[3]
    local x1, y1 = ax + sx * first, ay + sy * first
    for i = first, math.min(last, n - 1) do
        local x2, y2 = x1 + ex, y1 + ey
        if i + 0.55 > n then x2, y2 = bx, by end
        if x1 >= 0 and x1 <= w and y1 >= 0 and y1 <= h and x2 >= 0 and x2 <= w and y2 >= 0 and y2 <= h then
            drawLineKept(map, x1, y1, x2, y2, 3, 0.9, r, g, b)
        else
            line(map, x1, y1, x2, y2, 3, c, 0.9)
        end
        x1, y1 = x1 + sx, y1 + sy
    end
end

local DARK = { 0.03, 0.05, 0.1 }

local LATER = { 0.35, 0.5, 0.75 }

local function drawRoute(map, to, scale, mini, view)
    local x, y = Game.position()
    local all, now = Options.get("unexplored") == true, getTimestampMs()
    Prep.draws = Prep.draws + 1
    local legs = Route.legs
    -- Set when something drawn is not yet what it will be (a leg's line still being worked out).
    local pending = false
    -- The boxes of the legs first (a short leg's at once, a long one's over frames).
    for _, leg in ipairs(legs) do if not leg.direct then boxOf(leg) end end
    serve()
    -- Where each leg is: "off" the panel (the box around its points, as projected), "on" it, or "box" while its box is
    -- worked out. A leg off the panel is left out before anything is worked out for it, its stretches included; its gaps
    -- are dashed lines, cut on their own.
    local w, h = map.width, map.height
    local places = {}
    local function placeOf(i, leg)
        local p = places[i]
        if p then return p end
        local b = boxOf(leg)
        if not b then p = "box"
        else
            local ax, ay = to(b[1], b[2])
            local bx, by = to(b[3], b[2])
            local cx, cy = to(b[1], b[4])
            local dx, dy = to(b[3], b[4])
            local off = math.max(ax, bx, cx, dx) < -10 or math.min(ax, bx, cx, dx) > w + 10 or math.max(ay, by, cy, dy) < -10 or math.min(ay, by, cy, dy) > h + 10
            p = off and "off" or "on"
        end
        places[i] = p
        return p
    end
    -- One leg at a time gets its undiscovered stretches worked out afresh (one never worked out first, else one due a
    -- refresh), whether or not the route is drawn afresh; between refreshes the list is not even looked at.
    -- The time the next leg is due holds while the legs, the setting and the view (which
    -- legs are on the panel) stay the same.
    local still = view and table.concat({ view, math.floor(x), math.floor(y), map.width, map.height, scale }, "|")
    local dueFor = tostring(still) .. ":" .. tostring(Route.version) .. ":" .. tostring(Route.legSerial) .. ":" .. tostring(all)
    if map.kaDueFor ~= dueFor then map.kaNextDue, map.kaDueFor = nil, dueFor end
    if not (map.kaNextDue and now < map.kaNextDue) then
        local fresh, due, nextDue, unsure = nil, nil, math.huge, false
        for i, leg in ipairs(legs) do
            if not leg.direct then
                local p = placeOf(i, leg)
                if p == "box" then unsure = true
                elseif p == "on" then
                    if not (leg.runs and leg.runsAll == all and leg.runsPts == leg.pts) then
                        fresh, nextDue = fresh or i, 0
                    elseif not leg.runsDone then
                        local at = leg.runsAt + 4000 + i * 350
                        if at <= now then due = due or i end
                        if at < nextDue then nextDue = at end
                    end
                end
            end
        end
        local pick = fresh or due
        if pick then readyRuns(legs[pick], all, true) map.kaNextDue = nil
        -- A leg whose box is not known yet may be on the panel: looked at again next frame.
        elseif unsure then map.kaNextDue = nil
        else map.kaNextDue = nextDue end
    end
    -- The same view, route, position, setting, knowledge of the stretches and second as a
    -- frame before: its calls again. Once a second they are worked out afresh anyway.
    local key = still and table.concat({ still, Route.version, Route.legSerial or 0, #legs, math.floor(now / 1000),
        MapLayer.runsRev, all and 1 or 0 }, "|")
    if key and map.kaRouteKey == key then
        serve()
        replay(map, map.kaRouteCalls, map.kaRouteN)
        MapLayer.preparing = false
        return
    end
    -- The stretches of every leg on the panel, then the pieces of their discovered stretches for this zoom.
    local level = levelOf(scale)
    for i, leg in ipairs(legs) do if not leg.direct and placeOf(i, leg) == "on" then readyRuns(leg, all) end end
    serve()
    for i, leg in ipairs(legs) do
        local runs = not leg.direct and placeOf(i, leg) == "on" and readyRuns(leg, all) or nil
        if runs then for _, run in ipairs(runs) do if run.known then stretchesOf(leg, run, level) end end end
    end
    serve()
    -- Kept only once the view (not the route) has stayed the same for a frame: while it
    -- moves (following the player) every frame is new, and keeping its calls would be wasted.
    if still and map.kaLastView == still then REC, RECN = {}, 0 else REC, RECN = nil, 0 end
    map.kaLastView = still
    -- First what to draw, in order (later legs under the next one); then how far apart the
    -- dashes go for how much dashed line is on screen in this view; then the drawing.
    local ops, total = {}, 0
    local function dash(x1, y1, x2, y2, c)
        local ax, ay = to(x1, y1)
        local bx, by = to(x2, y2)
        local d = Util.dist(ax, ay, bx, by)
        if d < 2 then return end
        local t0, t1 = onScreenPart(w, h, ax, ay, bx, by)
        if not t0 then return end
        total = total + d * (t1 - t0)
        ops[#ops + 1] = { ax, ay, bx, by, c }
    end
    for i = #legs, 1, -1 do
        local leg = legs[i]
        local c = i == 1 and Theme.route or LATER
        local pts = leg.pts
        local n = #pts
        if leg.direct then
            dash(pts[1], pts[2], pts[3], pts[4], c)
        else
            local p = placeOf(i, leg)
            local runs = p == "on" and readyRuns(leg, all) or nil
            if runs then
                for _, run in ipairs(runs) do
                    local rp = run.pts
                    if run.known then
                        local list, ready = stretchesOf(leg, run, level)
                        if not ready then pending = true end
                        if list then
                            for _, stretch in ipairs(list) do
                                if stretchOnPanel(to, stretch, w, h) then ops[#ops + 1] = { stretch = stretch, c = c } end
                            end
                        else dash(rp[1], rp[2], rp[#rp - 1], rp[#rp], c) end
                    else dash(rp[1], rp[2], rp[#rp - 1], rp[#rp], c) end
                end
            elseif p ~= "off" then
                -- Its box or its stretches are being worked out: the leg as a straight dashed line, end to end.
                pending = true
                dash(pts[1], pts[2], pts[n - 1], pts[n], c)
            end
            if i == 1 and leg.startGap > 3 then dash(Route.originX or x, Route.originY or y, pts[1], pts[2], c) end
            if leg.endGap > 3 then dash(pts[n - 1], pts[n], leg.stop.x, leg.stop.y, c) end
        end
    end
    local period = math.max(14, total / DASHES)
    for _, op in ipairs(ops) do
        if op.stretch then polyline(map, to, op.stretch, scale, mini and 5 or 7, mini and 3 or 4, DARK, op.c)
        else dashed(map, op[1], op[2], op[3], op[4], op[5], period) end
    end
    if REC and not pending then map.kaRouteKey, map.kaRouteCalls, map.kaRouteN = key, REC, RECN
    else map.kaRouteKey = nil end
    REC, RECN = nil, 0
    MapLayer.preparing = pending
end
MapLayer.drawRoute = drawRoute

-- A square pin with a symbol. Returns its rectangle when it is on screen. Drawn on the panel's Java object straight away,
-- making the calls ISUIElement's drawRect, drawRectBorder, drawTextureScaledAspect and drawTextCentre make (vanilla
-- ISUIElement.lua: the same calls in the same order, the rectangle and the text left out of a collapsed panel) without going
-- through those three or four Lua calls (six Java draws for a pin with a symbol); in the game a drawRect through its
-- wrapper took 1.5 us against 0.45 us for the Java call alone (lab batch 11). As for the route's lines (drawLineKept), a
-- mod that replaces the map panel's Lua drawing methods is not called for these.
local function pin(map, x, y, icon, c, size, label)
    if x < -size or y < -size or x > map.width + size or y > map.height + size then return nil end
    local half = size / 2
    local jo = map.javaObject
    if jo then
        local left, top, r, g, b = x - half, y - half, c[1], c[2], c[3]
        local shown = not map.isCollapsed
        if shown then jo:DrawTextureScaledColor(nil, left, top, size, size, 0.06, 0.06, 0.07, 0.9) end
        jo:DrawTextureScaledColor(nil, left, top, 1, size, r, g, b, 1)
        jo:DrawTextureScaledColor(nil, left + 1, top, size - 2, 1, r, g, b, 1)
        jo:DrawTextureScaledColor(nil, left + size - 1, top, 1, size, r, g, b, 1)
        jo:DrawTextureScaledColor(nil, left + 1, top + size - 1, size - 2, 1, r, g, b, 1)
        if icon then jo:DrawTextureScaledAspect(Theme.icon(icon), left + 3, top + 3, size - 6, size - 6, r, g, b, 1)
        elseif label and shown then jo:DrawTextCentre(Theme.small, label, x, y - Theme.smallH / 2, 1, 1, 1, 1) end
    end
    return { x1 = x - half, y1 = y - half, x2 = x + half, y2 = y + half }
end

local function inside(map, x, y, pad) return x > -pad and y > -pad and x < map.width + pad and y < map.height + pad end

-- The part of the world on show: the box, in world terms, of the panel's four corners (the map may be turned), the panel
-- widened by `pad` pixels on every side.
local function viewBox(map, pad)
    pad = pad or 0
    local api, w, h = map.mapAPI, map.width, map.height
    local x1, y1, x2, y2 = math.huge, math.huge, -math.huge, -math.huge
    for corner = 0, 3 do
        local ux, uy = (corner == 1 or corner == 2) and w + pad or -pad, corner >= 2 and h + pad or -pad
        local x, y = api:uiToWorldX(ux, uy), api:uiToWorldY(ux, uy)
        if x < x1 then x1 = x end
        if x > x2 then x2 = x end
        if y < y1 then y1 = y end
        if y > y2 then y2 = y end
    end
    return x1, y1, x2, y2
end

-- Buildings the player has been in, by map square, so only those on screen are visited.
local SQUARE = 128
local Grid = { list = nil, at = 0, cells = {} }
local function index()
    if Grid.list ~= Memory.buildingList then Grid.list, Grid.at, Grid.cells = Memory.buildingList, 0, {} end
    if not World.ready then return end
    for _ = 1, 100 do
        local id = Grid.list[Grid.at + 1]
        if not id then return end
        Grid.at = Grid.at + 1
        local b = World.byId[id]
        if b then
            -- The middle of the box worked out here, not asked of the building (a metatable read, 13 instructions, twice a building).
            local k = math.floor((b.x + b.x2) / 2 / SQUARE) * 1000 + math.floor((b.y + b.y2) / 2 / SQUARE)
            Grid.cells[k] = Grid.cells[k] or {}
            table.insert(Grid.cells[k], b)
        end
    end
end

local LOOKS = {
    done = { "map_checkmark", { 0.1, 0.45, 0.12 } }, marked = { "map_checkmark", { 0.1, 0.45, 0.12 } },
    partial = { "map_exclamation", { 0.75, 0.42, 0 } }, entered = { "map_eye", { 0.25, 0.25, 0.3 } },
}
local MOST = 250

local function drawBuildings(map, to, x1, y1, x2, y2)
    local w, h = map.width, map.height
    local taken, drawn = {}, 0
    for cx = math.floor(x1 / SQUARE), math.floor(x2 / SQUARE) do
        for cy = math.floor(y1 / SQUARE), math.floor(y2 / SQUARE) do
            local list = Grid.cells[cx * 1000 + cy]
            for i = 1, list and #list or 0 do
                local b = list[i]
                local x, y = to((b.x + b.x2) / 2, (b.y + b.y2) / 2)
                if x > -10 and y > -10 and x < w + 10 and y < h + 10 then
                    -- One mark to a spot: more would only cover each other.
                    local k = math.floor(x / 14) * 1000 + math.floor(y / 14)
                    local look = not taken[k] and LOOKS[Memory.progress(b)]
                    if look then
                        taken[k] = true
                        local c = look[2]
                        map:drawTextureScaledAspect(Theme.icon(look[1]), x - 8, y - 8, 16, 16, 0.95, c[1], c[2], c[3])
                        drawn = drawn + 1
                        if drawn >= MOST then return end
                    end
                end
            end
        end
    end
end

-- Where zombies were seen, one mark to an area, fainter as the evidence ages. The list is
-- made again only when the evidence or the hour changes; a frame goes through it, drawing
-- what is on screen.
local seenList = { version = nil, hour = nil, life = nil, list = {} }
local function drawSightings(map, to, x1, y1, x2, y2)
    local now, life = getGameTime():getWorldAgeHours(), Options.get("sightingLife")
    local hour = math.floor(now)
    if seenList.version ~= Sightings.version or seenList.hour ~= hour or seenList.life ~= life then
        local list = {}
        Sightings.each(now, life, function(cx, cy, n, w)
            list[#list + 1] = { (cx + 0.5) * Sightings.CELL, (cy + 0.5) * Sightings.CELL, w }
        end)
        seenList.version, seenList.hour, seenList.life, seenList.list = Sightings.version, hour, life, list
    end
    -- Only what lies in the part of the world on show (viewBox) is projected and drawn, with a cell's width to spare.
    local pad = Sightings.CELL
    for _, c in ipairs(seenList.list) do
        if c[1] >= x1 - pad and c[1] <= x2 + pad and c[2] >= y1 - pad and c[2] <= y2 + pad then
            local x, y = to(c[1], c[2])
            if inside(map, x, y, 10) then map:drawTextureScaledAspect(Theme.icon("map_skull"), x - 8, y - 8, 16, 16, 0.25 + 0.7 * c[3], 0.9, 0.2, 0.2) end
        end
    end
end

-- Saved places by square of the world, so a frame visits only the squares near the part on show, not every place: with 500
-- places, 46 of them on show, the map took 2.7 ms a frame for them (lab batch 11), visiting all 500 each frame. Made again when the list is another one, has another length or last place, or a place was moved (Places.moved):
-- Places changes its list only by adding, removing, importing and loading. Each square holds indices into the list in
-- its order, and the squares on show are merged in that order, so the places are drawn, and found under the cursor, as
-- before. (Merged, not sorted: the game's table.sort is a quicksort on the first element, which takes n squared steps on
-- a list already in order, as one square's is.)
local PLACE_CELL = 300
local placeGrid = { list = nil, n = -1, last = nil, moved = nil, cells = {}, keys = {} }
local function placeCells()
    local list = Places.list
    local n = #list
    if placeGrid.list == list and placeGrid.n == n and placeGrid.last == list[n] and placeGrid.moved == Places.moved then return placeGrid end
    local cells, keys = {}, {}
    for i = 1, n do
        local p = list[i]
        local cx, cy = math.floor(p.x / PLACE_CELL), math.floor(p.y / PLACE_CELL)
        local k = cx * 100000 + cy
        local c = cells[k]
        if not c then
            c = { cx = cx, cy = cy }
            cells[k] = c
            keys[#keys + 1] = k
        end
        c[#c + 1] = i
    end
    placeGrid.list, placeGrid.n, placeGrid.last, placeGrid.moved, placeGrid.cells, placeGrid.keys = list, n, list[n], Places.moved, cells, keys
    return placeGrid
end

-- Two lists of indices, each in order, as one in order.
local function merged(a, b)
    local out, i, j, na, nb = {}, 1, 1, #a, #b
    while i <= na and j <= nb do
        if a[i] < b[j] then out[#out + 1] = a[i] i = i + 1 else out[#out + 1] = b[j] j = j + 1 end
    end
    for k = i, na do out[#out + 1] = a[k] end
    for k = j, nb do out[#out + 1] = b[k] end
    return out
end

-- The indices of the saved places that may be in a box of the world, in the list's order (each square's list is in
-- order; pairs of them are merged until one is left). A square's own list is handed back as it is: it is not changed.
local function placesIn(x1, y1, x2, y2)
    local grid = placeCells()
    local runs = {}
    local cx1, cx2, cy1, cy2 = math.floor(x1 / PLACE_CELL), math.floor(x2 / PLACE_CELL), math.floor(y1 / PLACE_CELL), math.floor(y2 / PLACE_CELL)
    if (cx2 - cx1 + 1) * (cy2 - cy1 + 1) > #grid.keys then
        -- Zoomed far out: fewer squares hold places than are on show.
        for _, k in ipairs(grid.keys) do
            local c = grid.cells[k]
            if c.cx >= cx1 and c.cx <= cx2 and c.cy >= cy1 and c.cy <= cy2 then runs[#runs + 1] = c end
        end
    else
        for cx = cx1, cx2 do
            for cy = cy1, cy2 do
                local c = grid.cells[cx * 100000 + cy]
                if c then runs[#runs + 1] = c end
            end
        end
    end
    if #runs == 0 then return runs end
    while #runs > 1 do
        local next = {}
        for k = 1, #runs, 2 do next[#next + 1] = runs[k + 1] and merged(runs[k], runs[k + 1]) or runs[k] end
        runs = next
    end
    return runs[1]
end

-- Full map: called after the map is drawn and before its panels.
function MapLayer.draw(map)
    local hits = {}
    MapLayer.hits = hits
    local scale = map.mapAPI:getWorldScale()
    local to, view = projector(map)
    local function hit(rect, target) if rect then rect.target = target hits[#hits + 1] = rect end end
    local labels = Options.get("labels")
    -- The part of the world on show, asked of the engine only for a layer that needs it.
    local x1, y1, x2, y2
    local function box() if not x1 then x1, y1, x2, y2 = viewBox(map) end return x1, y1, x2, y2 end

    if Options.get("layerBuildings") then
        index()
        if scale > 0.6 then drawBuildings(map, to, box()) end
    end

    if Options.get("layerSightings") then drawSightings(map, to, box()) end

    if #Route.legs > 0 then drawRoute(map, to, scale, false, view) end

    -- Pins that would overlap are merged into one with a count.
    local groups, order = {}, {}
    -- Never more than the player's setting, whatever was pinned before it changed.
    for i = 1, math.min(#Select.pins, Options.get("pins")) do
        local p = Select.pins[i]
        local x, y = to(p.target.x, p.target.y)
        if inside(map, x, y, SIZE) then
            local k = math.floor(x / (SIZE + 4)) * 1000 + math.floor(y / (SIZE + 4))
            local g = groups[k]
            if not g then
                g = { x = x, y = y, pin = p, n = 0 }
                groups[k] = g
                order[#order + 1] = g
            end
            g.n = g.n + 1
        end
    end
    for _, g in ipairs(order) do
        local rect = pin(map, g.x, g.y, g.pin.target.icon, g.pin.color, SIZE)
        if g.n > 1 and rect then Theme.chip(map, tostring(g.n), rect.x2 - 4, rect.y1 - 6, Theme.text) end
        hit(rect, g.pin.target)
    end

    if Options.get("layerSaved") then
        -- Where a pin is drawn: its centre within a pin's size of the panel (pin). The box of the world that the panel so
        -- widened covers, from its corners (the map's projection is a straight scaling and turning, so every point inside
        -- falls in the box of the corners), with a tile to spare.
        local px1, py1, px2, py2 = viewBox(map, SIZE)
        local list = Places.list
        for _, i in ipairs(placesIn(px1 - 1, py1 - 1, px2 + 1, py2 + 1)) do
            local place = list[i]
            if Places.shown(place) then
                local x, y = to(place.x, place.y)
                local rect = pin(map, x, y, place.icon, Places.color(place), SIZE)
                if rect then
                    -- The map is flat: a place on another floor says which.
                    local floor = Theme.floor(place.z)
                    local label = floor and (place.name .. "  (" .. floor .. ")") or place.name
                    if scale > 0.5 and labels then Theme.chip(map, label, x, rect.y2 + 2, Theme.text, true) end
                    hit(rect, Targets.saved(place))
                end
            end
        end
        for _, v in pairs(Memory.vehicles) do
            if v.own then
                local x, y = to(v.x, v.y)
                local rect = pin(map, x, y, "map_steeringwheel", OWN_VEHICLE, 18)
                if rect then hit(rect, Targets.vehicle(v)) end
            end
        end
    end

    if Route.plan then
        local number = 0
        for _, stop in ipairs(Route.plan.stops) do
            if not stop.done then number = number + 1 end
            local x, y = to(stop.x, stop.y)
            local rect = pin(map, x, y, stop.done and (stop.skipped and "map_x" or "map_checkmark") or nil, stop.done and Theme.dim or { 0.55, 0.75, 1 }, SIZE, not stop.done and tostring(number) or nil)
            if rect then
                if not stop.done and scale > 0.3 and labels then Theme.chip(map, stop.name, x, rect.y2 + 2, Theme.text, true) end
                hit(rect, Targets.stop(stop))
            end
        end
        for _, v in ipairs(Route.plan.vias) do
            -- A part of a stretch is marked in the middle of the part, not of the stretch.
            local x, y = to(v.key.x, v.key.y)
            if v.part then x, y = to((v.part.x1 + v.part.x2) / 2, (v.part.y1 + v.part.y2) / 2) end
            if inside(map, x, y, 20) then map:drawTextureScaledAspect(Theme.icon(v.lost and "map_exclamation" or "map_checkmark"), x - 8, y - 8, 16, 16, 1, v.lost and 0.8 or 0.1, v.lost and 0.1 or 0.4, v.lost and 0.1 or 0.9) end
        end
        for _, k in ipairs(Route.plan.avoid) do
            local x, y = to(k.x, k.y)
            if inside(map, x, y, 20) then map:drawTextureScaledAspect(Theme.icon(k.lost and "map_exclamation" or "map_x"), x - 8, y - 8, 16, 16, 1, 0.8, 0.1, 0.1) end
        end
    end

    -- Name whatever is under the cursor, unless a panel or menu is.
    if not map:isMouseOverChild() and not (getPlayerContextMenu(0) and getPlayerContextMenu(0):isAnyVisible()) then
        local target = MapLayer.hitTest(map:getMouseX(), map:getMouseY())
        if target then Theme.chip(map, target.name, map:getMouseX() + 16, map:getMouseY() + 10, Theme.accent) end
    end
end

-- Minimap: only what helps while moving.
function MapLayer.drawMini(map)
    if not Options.get("minimap") then return end
    if #Route.legs == 0 and #Select.pins == 0 then return end
    local to, view = projector(map)
    if #Route.legs > 0 then drawRoute(map, to, map.mapAPI:getWorldScale(), true, view) end
    local function dot(x, y, icon, c)
        local ux, uy = to(x, y)
        if ux > 8 and uy > 8 and ux < map.width - 8 and uy < map.height - 8 then pin(map, ux, uy, icon, c, 14) end
    end
    for i = 1, math.min(#Select.pins, Options.get("pins"), 30) do dot(Select.pins[i].target.x, Select.pins[i].target.y, Select.pins[i].target.icon, Select.pins[i].color) end
    local stop = Route.nextStop()
    if stop then dot(stop.x, stop.y, "map_target", { 0.55, 0.75, 1 }) end
end

-- The topmost thing drawn at a point of the map panel.
function MapLayer.hitTest(x, y)
    for i = #MapLayer.hits, 1, -1 do
        local r = MapLayer.hits[i]
        if x >= r.x1 and x <= r.x2 and y >= r.y1 and y <= r.y2 then return r.target end
    end
    return nil
end

-- Everything the menu needs to know about a point on the map.
function MapLayer.context(map, x, y)
    local wx, wy = map.mapAPI:uiToWorldX(x, y), map.mapAPI:uiToWorldY(x, y)
    local ctx = { surface = "map", x = wx, y = wy, focus = map }
    ctx.target = MapLayer.hitTest(x, y)
    ctx.known = Game.known(wx, wy)
    if not ctx.target and World.ready and ctx.known then
        local b = World.at(wx, wy)
        if b then ctx.target = Targets.building(b) end
    end
    if not ctx.target then
        if Roads.ready and ctx.known then
            -- Easier to hit when zoomed out, never wider than the road looks.
            local edge, hit = Roads.at(wx, wy, math.max(4, 10 / map.mapAPI:getWorldScale()))
            ctx.road = edge and Game.known(hit.x, hit.y) and edge or nil
        end
        ctx.target = ctx.known and Targets.point(wx, wy) or { kind = "point", name = Theme.t("unexplored"), x = wx, y = wy, z = 0, icon = "map_target" }
    end
    return ctx
end

return MapLayer
