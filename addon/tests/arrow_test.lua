-- Marks.lua arrow: heading/colour maths, distance/ETA, arrived switch, scale clamp, saved position, one arrow only.
-- Way is a fake unless SUPERLITE_REAL=1 (then the real Way.lua answers).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local realPrint = _G.print
local function wrap(f) return function() local ok, err = pcall(f); _G.print = realPrint; assert(ok, err) end end
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function near(a, b, what) assert(math.abs(a - b) < 1e-6, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local made
local function frame()
    local f = { shown = false, pts = {}, scripts = {}, scale = 1 }
    return setmetatable(f, { __index = function(_, k)
        if k == "moved" or k == "pulsing" or k == "last" then return nil end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "SetPoint" then return function(s, ...) s.pts[#s.pts + 1] = { ... }; s.last = { ... } end end
        if k == "ClearAllPoints" then return function(s) s.pts = {} end end
        if k == "GetPoint" then return function(s) local l = s.last; if l then return l[1], l[2], l[3], l[4], l[5] end end end
        if k == "SetScale" then return function(s, v) s.scale = v end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "SetAlpha" then return function(s, v) s.alpha = v end end
        if k == "CreateTexture" or k == "CreateFontString" then return function() return frame() end end
        if k == "SetText" then return function(s, t) s.text = t end end
        if k == "SetRotation" then return function(s, r) s.rot = r end end
        if k == "SetTexture" then return function(s, t) s.art = t end end
        if k == "SetVertexColor" then return function(s, r, g, b) s.col = { r, g, b } end end
        if k == "GetWidth" or k == "GetHeight" then return function() return 140 end end
        if k == "GetZoom" then return function() return 0 end end
        return function() end
    end })
end

-- a world where world x grows north and world y grows west (20 / 30 yards per map percent); the player stands at 50,50
local function load(real, opts)
    opts = opts or {}
    Mock.reset()
    _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Zones", "Way", "Marks")
    _G.CreateVector2D = function(x, y) return { x = x, y = y } end
    _G.C_Map = { GetBestMapForUnit = function() return 1434 end,
        GetPlayerMapPosition = function() return { GetXY = function() return 0.5, 0.5 end } end,
        GetWorldPosFromMapPos = function(_, v) return 530, { x = 20 * (100 - v.y * 100), y = 30 * (100 - v.x * 100) } end,
        GetMapInfo = function(id) return { name = id == 1434 and "Stranglethorn Vale" or nil } end,
        SetUserWaypoint = function() end, CanSetUserWaypointOnMap = function() return true end, ClearUserWaypoint = function() end }
    _G.UiMapPoint = { CreateFromCoordinates = function(m, x, y) return { m = m, x = x, y = y } end }
    _G.InCombatLockdown = function() return opts.combat or false end
    _G.IsInInstance = function() return opts.inst or false end
    _G.GetPlayerFacing = function() return 0 end
    _G.GetUnitSpeed = function() return opts.speed or 7 end
    _G.UnitPosition = opts.unitPos
    made = {}
    _G.Minimap, _G.UIParent = frame(), frame()
    _G.CreateFrame = function() local f = frame(); made[#made + 1] = f; return f end
    _G.TorporSimDB = opts.db
    if not real then -- fake Way
        ns.Way.PlayerPos = function() return 1434, 50, 50 end
        ns.Way.MapByName = function(n) return n == "Stranglethorn Vale" and 1434 or nil end
        ns.Way.Native = function() return true end
    else ns.Way.MAPS["Stranglethorn Vale"] = 1434 end
    return ns
end
local REAL = os.getenv("SUPERLITE_REAL") == "1"

local function arrows() local out = {}; for _, f in ipairs(made) do if type(f.txt) == "table" and type(f.sub) == "table" then out[#out + 1] = f end end; return out end

T.test_heading_and_colour_maths = wrap(function()
    local M = load(REAL).Marks
    near(M.Err(M.ArrowRot(0, -10, 0)), 0, "ahead")
    near(M.Err(M.ArrowRot(10, 0, 0)), math.pi / 2, "to the side")
    near(M.Err(M.ArrowRot(0, 10, 0)), math.pi, "behind")
    near(M.Err(M.ArrowRot(0, -10, math.pi)), math.pi, "facing away")
    local r, g, b = M.ArrowColor(0); near(r, 0.2); near(g, 1); near(b, 0.3)
    r, g, b = M.ArrowColor(math.pi / 2); near(r, 1); near(g, 0.85); near(b, 0.1)
    r, g, b = M.ArrowColor(math.pi); near(r, 1); near(g, 0.2); near(b, 0.2)
    r = M.ArrowColor(math.pi / 4); assert(r > 0.2 and r < 1, "between green and yellow")
end)

T.test_distance_and_eta = wrap(function()
    local M = load(REAL).Marks
    local s = M.ArrowState(60, -80, 0, 10)
    near(s.dist, 100); near(s.eta, 10); eq(M.FmtETA(s.eta), "0:10"); eq(M.FmtETA(125), "2:05")
    eq(M.ETA(100, 0), nil, "standing still: no ETA"); eq(M.ETA(100, nil), nil)
    eq(M.ArrowState(60, -80, 0, 0).eta, nil)
end)

T.test_arrived_switches_art_and_pulses = wrap(function()
    local ns = load(REAL)
    local M = ns.Marks
    local s = M.ArrowState(6, -8, 0, 7)
    eq(s.arrived, true); eq(s.rot, 0); eq(s.eta, nil); eq(M.ArrowState(7, -8, 0, 7).arrived, false, "10.6 yards: not yet")
    -- target 0.1% east of the player = 3 yards: arrived art; 2% east = 60 yards: the arrow
    eq(M.Set({ { zone = "Stranglethorn Vale", x = 50.1, y = 50, label = "Here" } }), 1)
    local f = arrows()[1]
    assert(f.shown, "shows"); eq(f.tex.art, M.ART_HERE); eq(f.scripts.OnUpdate ~= nil, true, "pulses")
    f.scripts.OnUpdate(f, 0.2); assert(f.alpha and f.alpha ~= 1, "alpha moves")
    M.Set({ { zone = "Stranglethorn Vale", x = 52, y = 50, label = "There" } })
    eq(f.tex.art, M.ART); eq(f.scripts.OnUpdate, nil, "no pulse far away"); eq(f.txt.text, "60 yd")
    eq(f.sub.text, "There - 0:09"); near(f.tex.rot, M.ArrowRot(60, 0, 0))
end)

T.test_scale_clamp_and_command = wrap(function()
    local M = load(REAL).Marks
    eq(M.ClampScale(0.1), 0.6); eq(M.ClampScale(5), 2.0); eq(M.ClampScale(1.3), 1.3); eq(M.ClampScale("x"), 1); eq(M.ClampScale(nil), 1)
    M.Set({ { zone = "Stranglethorn Vale", x = 52, y = 50 } })
    local f = arrows()[1]
    M.ArrowCommand("scale 9"); eq(M.ArrowCfg().scale, 2.0); eq(f.scale, 2.0)
    M.ArrowCommand("scale 0.2"); eq(M.ArrowCfg().scale, 0.6)
    M.ArrowCommand("lock"); eq(M.ArrowCfg().locked, true)
    M.ArrowCommand("unlock"); eq(M.ArrowCfg().locked, false)
end)

T.test_position_saved_locked_and_restored = wrap(function()
    local M = load(REAL).Marks
    M.Set({ { zone = "Stranglethorn Vale", x = 52, y = 50 } })
    local f = arrows()[1]
    f:SetPoint("CENTER", _G.UIParent, "CENTER", 120, -40) -- what StartMoving/StopMovingOrSizing leave behind
    f.scripts.OnDragStart(f); eq(f.moved, true)
    f.scripts.OnDragStop(f)
    local c = M.ArrowCfg()
    eq(c.pt, "CENTER"); eq(c.x, 120); eq(c.y, -40)
    -- locked: a drag does not start
    M.ArrowCommand("lock"); f.moved = false; f.scripts.OnDragStart(f); eq(f.moved, false)
    -- a new session restores it
    local M2 = load(REAL, { db = { arrow = { pt = "CENTER", rp = "CENTER", x = 120, y = -40, scale = 1.5 } } }).Marks
    M2.Set({ { zone = "Stranglethorn Vale", x = 52, y = 50 } })
    local g = arrows()[1]
    eq(g.scale, 1.5); eq(g.last[1], "CENTER"); eq(g.last[4], 120); eq(g.last[5], -40)
end)

T.test_single_arrow_old_one_gone = wrap(function()
    local dir = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
    local src = io.open(dir .. "/../TorporSim/Marks.lua"):read("*a")
    assert(not src:find("ROTATING-MINIMAPARROW", 1, true), "the small old arrow art is gone")
    local ns = load(REAL)
    ns.Marks.Set({ { zone = "Stranglethorn Vale", x = 52, y = 50 }, { zone = "Stranglethorn Vale", x = 60, y = 50 } })
    ns.Marks.Update(); ns.Marks.Update()
    eq(#arrows(), 1, "one arrow frame for two points and repeated updates")
end)

T.test_way_set_points_the_arrow_and_clear_hides_it = wrap(function()
    local ns = load(REAL)
    ns.Way.ZONES[1434] = "Stranglethorn Vale"
    ns.Way.Set({ { map = 1434, x = 52, y = 50, text = "Entrance" } })
    local f = arrows()[1]
    assert(f and f.shown, "/way style pin shows the arrow"); eq(f.sub.text:match("^Entrance"), "Entrance")
    ns.Way.Clear(); eq(f.shown, false)
end)

T.test_hide_in_combat_setting_right_click_and_menu = wrap(function()
    local ns = load(REAL)
    ns.Marks.Set({ { zone = "Stranglethorn Vale", x = 52, y = 50 } })
    local f = arrows()[1]
    eq(f.shown, true, "shown first")
    ns.Settings.Get = function(k) return k == "arrowHideCombat" and true or nil end
    _G.InCombatLockdown = function() return true end
    ns.Marks.Update(); eq(f.shown, false, "hidden in combat when the setting is on")
    _G.InCombatLockdown = function() return false end
    ns.Marks.Update(); eq(f.shown, true)
    ns.Marks.ArrowCommand("hide"); eq(f.shown, false, "hide cmd"); ns.Marks.Update(); eq(f.shown, false, "stays hidden")
    ns.Marks.ArrowCommand("show"); eq(f.shown, true, "show cmd")
    -- right click without a menu API clears
    f.scripts.OnMouseUp(f, "RightButton"); eq(f.shown, false, "rc"); eq(#ns.Marks.points, 0, "rc pts")
end)

T.test_left_click_cycles_route_steps = wrap(function()
    local ns = load(REAL)
    ns.Way.route = { pins = { { n = 1 }, { n = 2 }, { n = 3 } }, i = 3 }
    local got
    ns.Way.RouteStart = function(pins, i) got = i end
    ns.Marks.Set({ { zone = "Stranglethorn Vale", x = 52, y = 50 } })
    arrows()[1].scripts.OnMouseUp(arrows()[1], "LeftButton"); eq(got, 1, "wraps to the first step")
end)

T.test_inside_instance_uses_unitposition_or_says_unavailable = wrap(function()
    -- UnitPosition returns y, x, z, instance; the target is 60 yards east of (x=1000, y=2000): world y 60 smaller
    local ns = load(REAL, { inst = true, unitPos = function() return 2000, 1000, 0, 530 end })
    ns.Marks.Set({ { zone = "Stranglethorn Vale", x = 52, y = 50, label = "Door" } })
    local p = ns.Marks.points[1]
    p.wx, p.wy, p.wi = 1000, 2000 - 60, 530
    ns.Marks.Update()
    local f = arrows()[1]
    eq(f.txt.text, "60 yd"); near(f.tex.rot, ns.Marks.ArrowRot(60, 0, 0))
    p.wi = 1; ns.Marks.Update()
    eq(f.txt.text, "Map unavailable inside")
end)

return T
