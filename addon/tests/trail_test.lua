-- Trail.lua: thinning, chunk split (map, 30 min), markers, instance without position, caps, setting off.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local map, px, py, dead, inst, taxi, instId, mtype

local function setup(settingOff)
    Mock.reset()
    map, px, py, dead, inst, taxi, instId, mtype = 12, 0.5, 0.5, false, nil, false, 36, 3
    _G.time = function() return 100 end
    _G.C_Map = { GetBestMapForUnit = function() return map end,
        GetMapInfo = function(id) return { name = id == 12 and "Elwynn Forest" or string.rep("y", 80), mapType = mtype } end,
        GetPlayerMapPosition = function() if not px then return nil end return { GetXY = function() return px, py end } end }
    _G.UnitIsDeadOrGhost = function() return dead end
    _G.IsInInstance = function() return inst ~= nil, inst and "party" or "none" end
    _G.GetInstanceInfo = function() return inst, "party", 1, "Normal", 5, 0, false, instId end
    _G.UnitOnTaxi = function() return taxi end
    local ns = Mock.load("Settings", "Trail")
    if settingOff then ns.Settings.Set("trail", false) end
    return ns, ns.Trail
end
local function chunks() return _G.TorporSimDB.chars["Torpor-Realm"].trail.chunks end

function T.test_thinning_and_idle_point()
    local ns, Tr = setup()
    Tr.Sample(100)
    px = 0.501; Tr.Sample(103) -- 0.1%: no point
    px = 0.505; Tr.Sample(106) -- 0.5% from the first: point
    px = 0.5051; Tr.Sample(109)
    px = 0.5052; Tr.Sample(170) -- 60 s after the last point and moved a hair: point
    Tr.Sample(173)
    eq(chunks()[1].d, "0,5000,5000;6,5050,5000;64,5052,5000")
    eq(chunks()[1].n, "Elwynn Forest")
    eq(_G.TorporSimDB.chars["Torpor-Realm"].trail.v, 1)
    px = 0.5052; Tr.Sample(300) -- standing still: nothing
    eq(chunks()[1].p, 3)
end

function T.test_chunk_split_map_and_30_min()
    local _, Tr = setup()
    Tr.Sample(100); map = 13; Tr.Sample(103)
    eq(#chunks(), 2); eq(chunks()[2].m, 13); eq(#chunks()[2].n, 60); eq(chunks()[2].d, "0,5000,5000")
    Tr.Sample(103 + 1800); eq(#chunks(), 3, "30 min")
    Tr.Close(); Tr.Sample(2000); eq(#chunks(), 4, "new chunk after logout/login")
    taxi = true; Tr.Sample(2003); eq(chunks()[4].f, 1)
end

function T.test_markers()
    local _, Tr = setup()
    Tr.Sample(100)
    Tr.OnEvent("PLAYER_DEAD"); Tr.OnEvent("PLAYER_LEVEL_UP")
    Tr.OnEvent("ENCOUNTER_END", 1, "Boss", 1, 5, 0); Tr.OnEvent("ENCOUNTER_END", 1, "Boss", 1, 5, 1)
    eq(chunks()[1].d, "0,5000,5000;0,5000,5000,d;0,5000,5000,l;0,5000,5000,k")
    dead = true; px = 0.9; Tr.Sample(200); eq(chunks()[1].p, 4, "nothing while dead")
end

function T.test_instance_without_position()
    local _, Tr = setup()
    map, px, inst = 99, nil, "Deadmines"
    Tr.Sample(100); Tr.Sample(103)
    eq(chunks()[1].d, "0,0,0,i"); eq(chunks()[1].i, "Deadmines")
    Tr.OnEvent("ENCOUNTER_END", 1, "Boss", 1, 5, 1)
    assert(chunks()[1].d:find(",0,0,k$"))
end

function T.test_caps()
    local _, Tr = setup()
    local tr = { v = 1, chunks = {} }
    for i = 1, 3 do tr.chunks[i] = { m = 1, s = i, p = 50000, d = "" } end
    _G.TorporSimDB = { chars = { ["Torpor-Realm"] = { trail = tr } } }
    Tr.Sample(100)
    eq(#tr.chunks, 3, "100001 points after the new one: oldest dropped"); eq(tr.chunks[1].s, 2)
    -- 60 KB per chunk: a full chunk is not grown
    local c = chunks()[#chunks()]
    c.d = string.rep("x", 60000); c.p = 7000
    px = 0.9; Tr.Sample(110)
    assert(#chunks()[#chunks()].d <= 60000 + 20 and #chunks() >= 3)
end

function T.test_setting_off_and_default()
    local ns, Tr = setup()
    eq(ns.Settings.Get("trail"), true)
    local _, Tr2 = setup(true)
    Tr2.Sample(100); Tr2.Mark("d")
    eq(_G.TorporSimDB.chars, nil, "nothing stored")
end

function T.test_command_counts()
    local _, Tr = setup()
    Tr.Sample(100)
    local out; local rp = print; print = function(s) out = s end
    _G.time = function() return 100 end; Tr.Command(""); print = rp
    assert(out:find("1 points today, 1 total") and out:find("is on"), out)
end

function T.test_world_coords_when_map_pos_nil()
    local _, Tr = setup()
    map, px, inst = 99, nil, "Deadmines"
    local wx, wy = 100, 200
    _G.UnitPosition = function() return wx, wy, 0, 36 end
    Tr.Sample(100)
    wx = 101; Tr.Sample(103) -- 1 yard: no point
    wx = 104; Tr.Sample(106) -- 4 yards: point
    wx = 104.5; Tr.Sample(170) -- 60 s, moved: point
    local c = chunks()[1]
    eq(c.w, 1); eq(c.m, 36); eq(c.i, "Deadmines"); eq(c.n, "Deadmines"); eq(c.d, "0,200,400;6,208,400;64,209,400")
    assert(not c.d:find(",i"), "no entered marker")
    -- back to the map: new chunk
    px, inst = 0.5, nil; Tr.Sample(173)
    eq(#chunks(), 2); eq(chunks()[2].w, nil); eq(chunks()[2].m, 99)
    _G.UnitPosition = nil
end

-- the 16/11 Gnomeregan bug: inside, the client hands back the parent zone (Dun Morogh) with a position; it must not be recorded on it
function T.test_instance_point_not_projected_to_the_world()
    local _, Tr = setup()
    map, px, inst, instId = 1426, 0.3, "Gnomeregan", 90
    Tr.Sample(100); px = 0.9; Tr.Sample(103); Tr.Mark("d", 104); Tr.Sample(170)
    eq(#chunks(), 1)
    local c = chunks()[1]
    eq(c.m, 90); eq(c.w, 1); eq(c.i, "Gnomeregan"); eq(c.n, "Gnomeregan"); eq(c.d, "0,0,0,i;4,0,0,d;66,0,0,i", "a point a minute: the visit's length")
    -- UnitPosition of another instance (stale after a loading screen) is not used either
    _G.UnitPosition = function() return 10, 20, 0, 0 end
    Tr.Sample(200); eq(chunks()[1].p, 3)
    _G.UnitPosition = nil
end

function T.test_continent_and_no_position_dropped()
    local _, Tr = setup()
    map, mtype = 1415, 2; Tr.Sample(100) -- Eastern Kingdoms right after a loading screen
    local none = function() local d = _G.TorporSimDB; return not (d and d.chars and d.chars["Torpor-Realm"] and d.chars["Torpor-Realm"].trail and d.chars["Torpor-Realm"].trail.chunks[1]) end
    assert(none(), "continent dropped")
    map, mtype, px = 12, 3, nil; Tr.Sample(103); Tr.Mark("d", 104)
    assert(none(), "no position outside an instance: nothing, not world yards")
    px = 0.5; Tr.Sample(106); eq(chunks()[1].d, "0,5000,5000")
end
return T
