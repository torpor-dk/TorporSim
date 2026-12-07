-- Marks.lua: pin maths (map -> minimap offset, nearest point, arrow angle), coordinates found in text, marking with fake frames.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local realPrint = _G.print
local function wrap(f) return function() local ok, err = pcall(f); _G.print = realPrint; assert(ok, err) end end

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function near(a, b, what) assert(math.abs(a - b) < 1e-6, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function load()
    Mock.reset()
    _G.print = function() end
    return Mock.load("Json", "Settings", "Zones", "Way", "Marks")
end

-- a fake world whose axes are not the screen's: world x grows north (20 yards per map percent), world y grows west (30 yards per percent)
local function fakeWorld(inst)
    return function(map, v) return inst or 0, { x = 20 * (100 - v.y * 100), y = 30 * (100 - v.x * 100) } end
end

T.test_rel_gives_yards_east_and_south_whatever_the_world_axes = wrap(function()
    local ns = load()
    local gw = fakeWorld()
    local function w(x, y) local _, v = gw(1, { x = x / 100, y = y / 100 }); return v end
    local P, E, S = w(50, 50), w(51, 50), w(50, 51)
    local e, s = ns.Marks.Rel(P, E, S, w(52, 49)) -- 2 percent east, 1 percent north
    near(e, 60, "east"); near(s, -20, "south")
    e, s = ns.Marks.Rel(P, E, S, w(49, 53)) -- 1 west, 3 south
    near(e, -30, "west"); near(s, 60, "south")
    eq(ns.Marks.Rel(P, P, S, w(52, 49)), nil, "degenerate axes")
end)

T.test_minimap_offset_radius_and_rotation = wrap(function()
    local M = load().Marks
    -- zoom 0: 466.67 yards across = 233.33 radius; the minimap is 70 px in radius
    local yards = M.MINIMAP_YARDS[0]
    local ox, oy, inside = M.MinimapXY(100, -100, yards, 70) -- 100 east, 100 north
    near(ox, 100 / (yards / 2) * 70); near(oy, ox); eq(inside, true)
    ox, oy, inside = M.MinimapXY(0, 100, yards, 70) -- 100 south: below the centre
    near(ox, 0); assert(oy < 0, oy); eq(inside, true)
    eq(select(3, M.MinimapXY(230, 0, yards, 70)), false, "beyond 95% of the radius: hidden")
    eq(select(3, M.MinimapXY(200, 0, yards, 70)), true)
    -- rotating minimap, facing west (pi/2 counter-clockwise): a point to the west is straight up, one to the north is to the right
    ox, oy = M.MinimapXY(-100, 0, yards, 70, math.pi / 2); near(ox, 0); assert(oy > 0)
    ox, oy = M.MinimapXY(0, -100, yards, 70, math.pi / 2); assert(ox > 0); near(oy, 0)
    -- zoom table: closer zoom = fewer yards = the same point sits farther out
    assert(M.MINIMAP_YARDS[5] < M.MINIMAP_YARDS[0])
end)

T.test_arrow_angle_and_nearest = wrap(function()
    local M = load().Marks
    near(M.ArrowRot(0, -10, 0), 0, "north, facing north")
    near(M.ArrowRot(10, 0, 0), -math.pi / 2, "east, facing north: turn clockwise")
    near(M.ArrowRot(0, -10, math.pi / 2), -math.pi / 2, "north, facing west: it is on the right")
    near(math.abs(M.ArrowRot(0, 10, 0)), math.pi, "south: behind")
    near(M.Dist(30, -40), 50)
    eq(M.Nearest({ { east = 100, south = 0 }, { east = 10, south = -10 }, { east = -50, south = 50 } }), 2)
    eq(M.Nearest({ {}, {} }), 1, "none known: the first"); eq(M.Nearest({}), nil)
    eq(M.Nearest({ {}, { east = 3, south = 4 } }), 2, "unknown ones are skipped")
end)

local BLOODSCALP = "The Bloodscalp Trolls of Stranglethorn Vale spawn around (27, 77.1), (28.4, 79), 30 81.5 and 32.5, 85. "
    .. "Others stand near 26 74, 24.1 70.2 and 25, 72. They are level 33-34, so take the quest level 35 and 36 ones too. "
    .. "Hand in at (35.6, 10.2) in Booty Bay."

T.test_parse_finds_the_bloodscalp_points_and_their_zone = wrap(function()
    local M = load().Marks
    local pts = M.Parse(BLOODSCALP, "Elwynn Forest")
    local got = {}
    for _, p in ipairs(pts) do got[#got + 1] = string.format("%s %s,%s", p.zone, p.x, p.y) end
    eq(#pts, 8, table.concat(got, " | "))
    for i = 1, 8 do eq(pts[i].zone, "Stranglethorn Vale", "point " .. i) end
    eq(pts[1].x, 27); eq(pts[1].y, 77.1)
    eq(BLOODSCALP:sub(pts[1].s, pts[1].e), "27, 77.1", "the span excludes the parentheses")
    eq(pts[3].x, 30); eq(pts[3].y, 81.5); eq(pts[4].x, 32.5); eq(pts[4].y, 85)
    eq(pts[5].x, 26); eq(pts[5].y, 74, "two plain numbers after a cue word")
    eq(pts[7].x, 25); eq(pts[7].y, 72)
    eq(pts[8].zone, "Stranglethorn Vale", "no zone in its sentence: the one named last before it")
    eq(M.Parse("Hand in at (35.6, 10.2).", "Elwynn Forest")[1].zone, "Elwynn Forest", "none named at all: where the player is")
end)

T.test_parse_has_no_false_hits = wrap(function()
    local M = load().Marks
    for _, t in ipairs({ "Go there at level 33-34.", "It is a quest level 35 mob.", "Levels 33-34, 40 is the range.", "Takes 5, 10 minutes.",
        "Costs 12 50 gold.", "You need 45 60 yards.", "Kill 12 20 murlocs for 50 xp.", "Elite level 30, 35 and 40.", "hp 33, 34", "Drops at 33-34, 40%.",
        "Version 2.5 3.1 notes", "(level 30, 35)", "Reach 40, 50%." }) do
        eq(#M.Parse(t, "Westfall"), 0, t)
    end
    eq(#M.Parse("(27, 77.1)", "Westfall"), 1, "(27, 77.1) is a point")
    eq(#M.Parse("Go to Westfall at 43 72.", "x"), 1); eq(M.Parse("Go to Westfall at 43 72.", "x")[1].zone, "Westfall")
    eq(#M.Parse("coords 101, 50", "Westfall"), 0, "over 100")
    eq(#M.Parse("", "Westfall"), 0); eq(#M.Parse(nil, "Westfall"), 0)
end)

T.test_set_marks_nearest_waypoint_arrow_and_clear = wrap(function()
    local ns = load()
    local M = ns.Marks
    local W = ns.Way
    local gw = fakeWorld(530)
    local waypoint, cleared = nil, 0
    _G.CreateVector2D = function(x, y) return { x = x, y = y } end
    _G.C_Map = { GetBestMapForUnit = function() return 1434 end,
        GetPlayerMapPosition = function() return { GetXY = function() return 0.5, 0.5 end } end,
        GetWorldPosFromMapPos = function(map, v) return gw(map, v) end,
        GetMapInfo = function(id) return { name = ({ [1434] = "Stranglethorn Vale", [1429] = "Elwynn Forest" })[id] } end,
        SetUserWaypoint = function(p) waypoint = p end, CanSetUserWaypointOnMap = function() return true end,
        ClearUserWaypoint = function() cleared = cleared + 1 end }
    _G.UiMapPoint = { CreateFromCoordinates = function(m, x, y) return { m = m, x = x, y = y } end }
    _G.InCombatLockdown = function() return false end
    _G.IsInInstance = function() return false end
    _G.GetPlayerFacing = function() return 0 end
    local made = {}
    local function frame()
        local f = { shown = false, points = {} }
        return setmetatable(f, { __index = function(_, k)
            if k == "Show" then return function(s) s.shown = true end end
            if k == "Hide" then return function(s) s.shown = false end end
            if k == "SetPoint" then return function(s, ...) s.points[#s.points + 1] = { ... } end end
            if k == "CreateTexture" or k == "CreateFontString" then return function() return frame() end end
            if k == "GetWidth" or k == "GetHeight" then return function() return 140 end end
            if k == "GetZoom" then return function() return 0 end end
            if k == "SetText" then return function(s, t) s.text = t end end
            if k == "SetRotation" then return function(s, r) s.rot = r end end
            return function() end
        end })
    end
    _G.Minimap = frame()
    _G.UIParent = frame()
    _G.CreateFrame = function() local f = frame(); made[#made + 1] = f; return f end
    W.MAPS["Stranglethorn Vale"] = 1434
    -- player at 50,50: points 2% east/1% north (near), 20% east (off the minimap), and an unknown zone
    local n = M.Set({ { zone = "Stranglethorn Vale", x = 52, y = 49, label = "A" }, { zone = "Stranglethorn Vale", x = 70, y = 50 }, { zone = "Nowhere", x = 1, y = 1 } })
    eq(n, 2, "the unknown zone is skipped")
    eq(M.target, 1, "nearest = the first"); near(M.points[1].east, 60); near(M.points[1].south, -20)
    eq(waypoint.m, 1434); near(waypoint.x, 0.52, "the game's waypoint is on the nearest")
    eq(M.waypoint, true)
    M.Update()
    local pins = {}
    for _, f in ipairs(made) do if #f.points > 0 and f.points[#f.points][1] == "CENTER" and f.points[#f.points][2] == _G.Minimap then pins[#pins + 1] = f end end
    eq(#pins, 1, "one minimap pin: the far point is outside the radius"); eq(pins[1].shown, true)
    local ox, oy = pins[1].points[#pins[1].points][4], pins[1].points[#pins[1].points][5]
    assert(ox > 0 and oy > 0, "north-east of the centre")
    local arrowF
    for _, f in ipairs(made) do if type(f.txt) == "table" then arrowF = f end end
    assert(arrowF and arrowF.shown, "the arrow shows"); near(arrowF.tex.rot, M.ArrowRot(60, -20, 0)); eq(arrowF.txt.text, "63 yd")
    _G.GetPlayerFacing = function() return nil end
    M.Update(); eq(arrowF.shown, false, "no facing: no arrow")
    _G.GetPlayerFacing = function() return 0 end
    -- add (shift-click) keeps the old marks
    eq(M.Set({ { zone = "Stranglethorn Vale", x = 49, y = 50 } }, true), 1); eq(#M.points, 3)
    -- clear removes everything and the game's waypoint
    M.Clear()
    eq(#M.points, 0); eq(cleared, 1); eq(M.waypoint, false)
    for _, f in ipairs(made) do if f.points[1] and f.points[1][1] == "CENTER" then eq(f.shown, false) end end
    -- in an instance the pins hide
    _G.IsInInstance = function() return true end
    M.Set({ { zone = "Stranglethorn Vale", x = 52, y = 49 } }); M.Update()
    for _, f in ipairs(pins) do eq(f.shown, false, "hidden in instances") end
    M.Clear(true)
    _G.CreateVector2D, _G.C_Map, _G.UiMapPoint, _G.CreateFrame, _G.Minimap, _G.UIParent, _G.GetPlayerFacing, _G.IsInInstance, _G.InCombatLockdown = nil
end)

-- shared fakes for the pin tests: frames record their points; maps 1434 (Stranglethorn Vale, inst 0), 1429 (Elwynn, inst 0), 1445 (Durotar, inst 1),
-- continents 1415 (Eastern Kingdoms) and 1414 (Kalimdor); the world map shows `shown.map`
local function pinWorld(player)
    local waypoint = { n = 0 }
    local inst = { [1434] = 0, [1429] = 0, [1445] = 1 }
    local info = { [1434] = { name = "Stranglethorn Vale", parentMapID = 1415 }, [1445] = { name = "Durotar", parentMapID = 1414 },
        [1415] = { name = "Eastern Kingdoms", mapType = 2 }, [1414] = { name = "Kalimdor", mapType = 2 }, [1429] = { name = "Elwynn Forest", parentMapID = 1415 } }
    _G.CreateVector2D = function(x, y) return { x = x, y = y } end
    _G.C_Map = { GetBestMapForUnit = function() return player.map end,
        GetPlayerMapPosition = function() return { GetXY = function() return player.x, player.y end } end,
        GetWorldPosFromMapPos = function(map, v) return inst[map], { x = 20 * (100 - v.y * 100) + 100000 * inst[map], y = 30 * (100 - v.x * 100) } end,
        -- the continent map: world x/y -> percent of a 4000 x 6000 yard map (east of the inst offset), whatever the zone
        GetMapPosFromWorldPos = function(i, v, map)
            if map == 1415 and i == 0 then return map, { x = v.y / 6000, y = v.x / 4000 } end
            if map == 1414 and i == 1 then return map, { x = v.y / 6000, y = (v.x - 100000) / 4000 } end
            return map, { x = -1, y = -1 }
        end,
        GetMapInfo = function(id) return info[id] end,
        SetUserWaypoint = function(pt) waypoint.n = waypoint.n + 1; waypoint.pt = pt end, ClearUserWaypoint = function() end,
        CanSetUserWaypointOnMap = function(m) return waypoint.refuse ~= true end }
    _G.UiMapPoint = { CreateFromCoordinates = function(m, x, y) return { m = m, x = x, y = y } end }
    _G.InCombatLockdown = function() return false end
    _G.IsInInstance = function() return false end
    _G.GetPlayerFacing = function() return 0 end
    local made = {}
    local function frame()
        local f = { shown = false, points = {} }
        return setmetatable(f, { __index = function(_, k)
            if k == "Show" then return function(s) s.shown = true end end
            if k == "Hide" then return function(s) s.shown = false end end
            if k == "SetPoint" then return function(s, ...) s.points[#s.points + 1] = { ... } end end
            if k == "ClearAllPoints" then return function(s) s.points = {} end end
            if k == "CreateTexture" or k == "CreateFontString" then return function() return frame() end end
            if k == "GetWidth" or k == "GetHeight" then return function() return 140 end end
            if k == "GetZoom" then return function() return 0 end end
            if k == "GetFrameLevel" then return function() return 1 end end
            if k == "SetText" then return function(s, t) s.text = t end end
            if k == "SetRotation" then return function(s, r) s.rot = r end end
            return function() end
        end })
    end
    local canvas = frame()
    local WM = frame(); WM.GetCanvas = function() return canvas end; WM.GetMapID = function() return WM.map end
    _G.WorldMapFrame, _G.Minimap, _G.UIParent = WM, frame(), frame()
    _G.CreateFrame = function() local f = frame(); made[#made + 1] = f; return f end
    return { made = made, canvas = canvas, WM = WM, waypoint = waypoint }
end
local function pinCleanup()
    _G.CreateVector2D, _G.C_Map, _G.UiMapPoint, _G.CreateFrame, _G.Minimap, _G.UIParent, _G.WorldMapFrame = nil
    _G.GetPlayerFacing, _G.IsInInstance, _G.InCombatLockdown = nil
end
local function pinsOn(made, parent)
    local n = 0
    for _, f in ipairs(made) do local l = f.points[#f.points]; if f.shown and l and l[1] == "CENTER" and l[2] == parent then n = n + 1 end end
    return n
end

T.test_mark_all_on_the_bloodscalp_text_gives_seven_world_and_seven_minimap_pins_and_an_arrow = wrap(function()
    local ns = load()
    local M, W = ns.Marks, ns.Way
    local player = { map = 1434, x = 0.28, y = 0.78 }
    local w = pinWorld(player)
    W.MAPS["Stranglethorn Vale"] = 1434
    w.WM.map = 1434
    local text = BLOODSCALP:gsub(" Hand in at.*$", "")
    local pts = M.Parse(text, "Elwynn Forest")
    eq(#pts, 7, "seven points in the text")
    eq(M.Set(pts, false), 7)
    eq(#M.points, 7)
    M.Update()
    eq(pinsOn(w.made, w.canvas), 7, "seven world-map pins")
    eq(pinsOn(w.made, _G.Minimap), 7, "seven minimap pins")
    local nearest, bd = nil, nil
    for i, p in ipairs(M.points) do local d = M.Dist(p.east, p.south); if not bd or d < bd then nearest, bd = i, d end end
    eq(M.target, nearest, "the arrow is on the nearest")
    -- the world map on a map that does not hold the points shows none
    w.WM.map = 1429; M.RefreshWorld(); eq(pinsOn(w.made, w.canvas), 0)
    M.Clear(true); pinCleanup()
end)

T.test_marks_on_another_continent_pin_the_continent_map_and_say_travel_first = wrap(function()
    local ns = load()
    local M, W = ns.Marks, ns.Way
    local player = { map = 1429, x = 0.5, y = 0.5 } -- Elwynn, Eastern Kingdoms
    local w = pinWorld(player)
    W.MAPS["Durotar"] = 1445
    eq(M.Set({ { zone = "Durotar", x = 50, y = 50, label = "Quest giver" }, { zone = "Durotar", x = 40, y = 60 } }), 2)
    eq(w.waypoint.n, 1, "the client accepted the waypoint")
    M.Update()
    local arrowF
    for _, f in ipairs(w.made) do if type(f.txt) == "table" then arrowF = f end end
    assert(arrowF and arrowF.shown, "the arrow frame shows")
    eq(arrowF.txt.text, "On Kalimdor - travel first")
    eq(M.points[1].east, nil, "no distance across continents")
    w.WM.map = 1445; M.RefreshWorld(); eq(pinsOn(w.made, w.canvas), 2, "pins on the zone map")
    w.WM.map = 1414; M.RefreshWorld(); eq(pinsOn(w.made, w.canvas), 2, "pins on the continent map")
    w.WM.map = 1415; M.RefreshWorld(); eq(pinsOn(w.made, w.canvas), 0, "none on the other continent's map")
    M.Clear(true)
    -- a client that refuses the waypoint: the marks still work
    w.waypoint.refuse = true
    eq(M.Set({ { zone = "Durotar", x = 50, y = 50 } }), 1); eq(w.waypoint.n, 1, "no waypoint set"); eq(M.waypoint ~= true, true)
    M.Clear(true); pinCleanup()
end)

return T
