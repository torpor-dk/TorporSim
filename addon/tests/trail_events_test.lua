-- TrailEvents.lua: PvP kill from the honour message (victim level/class from units seen), death with the killer (the last hostile
-- seen targeting you in combat; a bystander is never named), instance-aware position, setting off, cap.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local units, inst

local function setup(off)
    Mock.reset()
    units, inst = {}, nil
    _G.time = function() return 1000 end
    _G.C_Map = { GetBestMapForUnit = function() return 1420 end, GetMapInfo = function() return { name = "Tirisfal Glades", mapType = 3 } end,
        GetPlayerMapPosition = function() return { GetXY = function() return 0.8461, 0.3131 end } end }
    _G.IsInInstance = function() return inst ~= nil, inst and "party" or "none" end
    _G.GetInstanceInfo = function() return inst, "party", 1, "Normal", 5, 0, false, 90 end
    _G.UnitIsDeadOrGhost = function() return false end
    _G.UnitExists = function(u) return units[u] ~= nil end
    _G.UnitCanAttack = function(_, u) return units[u] and units[u].hostile end
    _G.UnitName = function(u) if u == "player" then return "Torpor" end return units[u] and units[u].name end
    _G.UnitIsPlayer = function(u) return units[u] and units[u].player end
    _G.UnitLevel = function(u) return units[u] and units[u].lv end
    _G.UnitClass = function(u) return units[u] and units[u].cls, units[u] and units[u].cls end
    _G.UnitClassification = function() return "elite" end
    _G.UnitAffectingCombat = function() return true end
    _G.UnitIsUnit = function(a, b) local u = units[a:gsub("target$", "")]; return b == "player" and a:find("target$") and u and u.onMe end
    _G.COMBATLOG_HONORGAIN = "%s dies, honorable kill Rank: %s (Estimated Honor Points: %d)"
    local ns = Mock.load("Settings", "Trail", "TrailEvents")
    if off then ns.Settings.Set("trail", false) end
    ns.TrailEvents.Reset()
    return ns, ns.TrailEvents
end
local function events() return _G.TorporSimDB.chars["Torpor-Realm"].trail.events end

function T.test_pvp_kill_victim_with_level_and_class()
    local _, E = setup()
    units.nameplate1 = { name = "Ma Younaise", hostile = true, player = true, lv = 33, cls = "DRUID" }
    E.OnEvent("NAME_PLATE_UNIT_ADDED", "nameplate1")
    E.OnEvent("CHAT_MSG_COMBAT_HONOR_GAIN", "Ma Younaise dies, honorable kill Rank: Scout (Estimated Honor Points: 12)")
    E.OnEvent("CHAT_MSG_COMBAT_HONOR_GAIN", "You have been awarded 50 honor.") -- not a kill
    local e = events()
    eq(#e, 1); eq(e[1].k, "pvp"); eq(e[1].n, "Ma Younaise"); eq(e[1].lv, 33); eq(e[1].c, "DRUID"); eq(e[1].m, 1420); eq(e[1].x, 8461); eq(e[1].y, 3131); eq(e[1].t, 1000)
    eq(E.Victim("Zakfein Douren dies, honorable kill Rank: Private (Estimated Honor Points: 5)"), "Zakfein Douren")
end

function T.test_death_killer_is_a_hostile_on_you_never_a_bystander()
    local _, E = setup()
    units.target = { name = "Enzo Tortora", hostile = true, player = true, lv = 35, cls = "WARRIOR", onMe = true }
    units.mouseover = { name = "Passer By", hostile = true, player = true, lv = 40, cls = "MAGE" } -- seen later, not on you
    E.OnEvent("PLAYER_TARGET_CHANGED"); E.OnEvent("UPDATE_MOUSEOVER_UNIT")
    E.OnEvent("PLAYER_DEAD"); E.OnEvent("PLAYER_REGEN_ENABLED")
    local e = events()[1]
    eq(e.k, "death"); eq(e.n, "Enzo Tortora"); eq(e.p, 1); eq(e.lv, 35); eq(e.c, "WARRIOR")
    E.OnEvent("PLAYER_DEAD") -- nobody on you since: no name
    eq(events()[2].n, nil)
    -- seen first, turns on you later (you targeted it, then pulled)
    units.target = { name = "Late Puller", hostile = true, player = false, lv = 30 }
    E.OnEvent("PLAYER_TARGET_CHANGED"); units.target.onMe = true; E.OnEvent("UNIT_TARGET", "target")
    E.OnEvent("PLAYER_DEAD"); eq(events()[3].n, "Late Puller")
end

function T.test_instance_event_is_not_on_the_world_map()
    local _, E = setup()
    inst = "Gnomeregan"
    E.OnEvent("PLAYER_DEAD")
    local e = events()[1]
    eq(e.m, 90); eq(e.w, 1); eq(e.i, "Gnomeregan"); eq(e.x, nil); eq(e.n, nil)
end

function T.test_setting_off_and_cap()
    local _, E = setup(true)
    E.OnEvent("CHAT_MSG_COMBAT_HONOR_GAIN", "A dies, honorable kill Rank: X (Estimated Honor Points: 1)")
    eq(_G.TorporSimDB.chars, nil, "nothing stored")
    local _, E2 = setup()
    for i = 1, 2005 do E2.Add("pvp", "P" .. i) end
    eq(#events(), 2000); eq(events()[1].n, "P6")
end
return T
