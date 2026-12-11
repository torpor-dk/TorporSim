-- Positions: body encode/parse, consent gating, latest-wins + source priority, roster fallback, syncer-only persistence, throttling, dungeon placement.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function setup(opts)
    local ns = F.setup(opts)
    assert(loadfile(F.Mock.addon_dir .. "/Positions.lua"))("TorporSim", ns)
    return ns, ns.Positions
end
local function body(age, mode, m, x, y, zone) return string.format("1;%d;%s;%d;%d;%d;%s", F.NOW - (age or 0), mode or "m", m or 1429, x or 5000, y or 2500, zone or "Elwynn Forest") end
local function recv(ns, from, b) ns.Comm.OnAddonMsg("TorporSim", assert(ns.Codec.Frames("P", "abcd" .. math.random(1000, 9999), b)[1]), "GUILD", from) end

function T.test_encode_parse_and_bad_input()
    local ns, P = setup()
    eq(P.Encode("m", 1429, 5000, 2500, "Elwynn Forest", F.NOW), "1;" .. F.NOW .. ";m;1429;5000;2500;Elwynn Forest")
    eq(P.Encode("w", 33, -1234, 880, "Deadmines;|x", F.NOW), "1;" .. F.NOW .. ";w;33;-1234;880;Deadmines" .. "x")
    eq(P.Encode("m", 1, 10001, 0), nil); eq(P.Encode("q", 1, 0, 0), nil)
    eq(#P.Encode("m", 1, 1, 1, string.rep("a", 90), F.NOW), #("1;" .. F.NOW .. ";m;1;1;1;") + 40)
    local e = assert(P.Parse(body(10), F.NOW))
    eq(e.mode, "m"); eq(e.m, 1429); eq(e.x, 5000); eq(e.zone, "Elwynn Forest")
    eq(assert(P.Parse(body(0, "w", 33, -1234, 880, "Deadmines"), F.NOW)).x, -1234)
    for _, bad in ipairs({ "", "1;x", body(0, "m", 1, 10001, 0), body(0, "m", 1, -1, 0), body(0, "x"), "2" .. body():sub(2),
        body(0, "m", 1, 1, 1, string.rep("a", 41)), body(0, "m", 1, 1, 1, "a|cffffffffb"), body(0, "m", 1, 1, 1, "a;b"),
        body(0, "m", 1, 1, 1, "a\1"), body(0, "w", 1, 9999999, 0), body(301), body(-301), string.rep("x", 200),
        "1;99999999999999;m;1;1;1;z" }) do
        assert(not P.Parse(bad, F.NOW), "must drop: " .. bad)
    end
    eq(select(2, P.Parse(body(301), F.NOW)), "old"); eq(select(2, P.Parse(body(-301), F.NOW)), "future")
    assert(P.Parse(body(-299), F.NOW) and P.Parse(body(299), F.NOW))
end

function T.test_receive_needs_guild_and_consent_and_keeps_latest()
    local ns, P = setup()
    ns.Consent.Set("position", true)
    recv(ns, "Alice-Realm", body(60))
    eq(P.pos.alice.x, 5000); eq(P.pos.alice.src, "addon"); eq(P.pos.alice.who, "Alice")
    recv(ns, "Alice-Realm", body(30, "m", 1429, 6000, 100))
    eq(P.pos.alice.x, 6000, "newer wins")
    recv(ns, "Alice-Realm", body(90, "m", 1429, 1, 1))
    eq(P.pos.alice.x, 6000, "older ignored")
    recv(ns, "Stranger-Realm", body(0)); eq(P.pos.stranger, nil, "not in guild")
    recv(ns, "Bob-Realm", "garbage"); eq(P.pos.bob, nil)
end

function T.test_send_gated_by_consent_and_body()
    local ns, P = setup()
    _G.C_Map = { GetBestMapForUnit = function() return 1429 end, GetPlayerMapPosition = function() return { GetXY = function() return 0.5, 0.25 end } end }
    _G.GetRealZoneText = function() return "Elwynn Forest" end
    local ok, why = P.Tick(0); eq(ok, false); eq(why, "consent"); eq(#F.sent, 0)
    ns.Consent.Set("position", true)
    eq(P.Tick(0), true)
    eq(#F.sent, 0, "queued, pumped by Comm")
    ns.Comm.Pump(1000)
    eq(#F.sent, 1)
    eq(ns.Codec.Parse(F.sent[1]).body, "1;" .. F.NOW .. ";m;1429;5000;2500;Elwynn Forest")
end

function T.test_throttle_gap_move_heartbeat()
    local ns, P = setup()
    local x = 0.5
    _G.C_Map = { GetBestMapForUnit = function() return 1429 end, GetPlayerMapPosition = function() return { GetXY = function() return x, 0.25 end } end }
    ns.Consent.Set("position", true)
    eq(P.Tick(0), true)
    x = 0.6; eq(select(2, P.Tick(10)), "gap", "under 15 s")
    eq(P.Tick(30), true, "moved 10 %")
    x = 0.605; eq(select(2, P.Tick(60)), "still", "moved 0.5 %")
    x = 0.62; eq(P.Tick(61), true, "moved 1.5 %")
    eq(select(2, P.Tick(100)), "still")
    eq(P.Tick(61 + 120), true, "heartbeat")
end

function T.test_dungeon_uses_world_mode()
    local ns, P = setup()
    _G.C_Map = { GetBestMapForUnit = function() return nil end }
    _G.UnitPosition = function() return -10.25, 20.5, 0, 36 end
    eq(table.concat({ P.Read() }, ","), "w,36,-20,41")
end

function T.test_priority_addon_over_group_over_roster()
    local ns, P = setup()
    local t = F.NOW
    assert(P.Store("Alice-Realm", { t = t, src = "roster", zone = "Duskwood" }))
    assert(P.Store("Alice-Realm", { t = t, src = "group", mode = "m", m = 1, x = 1, y = 1, zone = "Duskwood" }))
    eq(P.Store("Alice-Realm", { t = t + 1, src = "roster", zone = "Elwynn" }), false, "worse source loses while fresh")
    eq(P.pos.alice.src, "group")
    assert(P.Store("Alice-Realm", { t = t + 2, src = "addon", mode = "m", m = 2, x = 2, y = 2, zone = "Z" }))
    eq(P.Store("Alice-Realm", { t = t + 3, src = "group", mode = "m", m = 1, x = 3, y = 3, zone = "Y" }), false)
    eq(P.pos.alice.m, 2)
    P.pos.alice.t = t - 400 -- the addon position went stale: a detected one takes over
    assert(P.Store("Alice-Realm", { t = t, src = "roster", zone = "Elwynn" }))
    eq(P.pos.alice.src, "roster")
end

function T.test_roster_fallback_and_list_on_map()
    local ns, P = setup()
    local rows = {
        { "Me-Realm", "r", 0, 60, "Shaman", "Duskwood", "", "", true, 0, "SHAMAN" },
        { "Alice-Realm", "r", 0, 40, "Mage", "Duskwood", "", "", true, 0, "MAGE" },
        { "Bob-Realm", "r", 0, 30, "Rogue", "Duskwood", "", "", true, 0, "ROGUE" },
        { "Cy-Realm", "r", 0, 30, "Rogue", "Westfall", "", "", false, 0, "ROGUE" },
        { "Dee-Realm", "r", 0, 22, "Rogue", "", "", "", true, 0, "ROGUE" },
    }
    _G.GetNumGuildMembers = function() return #rows end
    _G.GetGuildRosterInfo = function(i) return (table.unpack or unpack)(rows[i]) end
    eq(P.ScanRoster(), 2)
    eq(P.pos.alice.src, "roster"); eq(P.pos.alice.x, nil); eq(P.pos.alice.lv, 40); eq(P.pos.alice.class, "MAGE")
    eq(P.pos.me, nil, "not myself"); eq(P.pos.cy, nil, "offline"); eq(P.pos.dee, nil, "no zone")
    recv(ns, "Alice-Realm", body(0)) -- own TorporSim beats the roster
    eq(P.pos.alice.src, "addon"); eq(P.pos.alice.lv, 40, "level kept")
    _G.C_Map = { GetMapInfo = function(id) return { name = id == 1431 and "Duskwood" or "Elwynn Forest" } end }
    local pins, names, zone = P.Visible(1431, F.NOW)
    eq(zone, "Duskwood"); eq(#pins, 0); eq(table.concat(names, ","), "Bob")
    pins = P.Visible(1429, F.NOW)
    eq(#pins, 1); eq(pins[1].who, "Alice"); eq(pins[1].x, 0.5); eq(pins[1].y, 0.25)
end

function T.test_group_positions_only_guild_members()
    local ns, P = setup()
    _G.IsInRaid = function() return false end
    _G.GetNumGroupMembers = function() return 3 end
    local who = { party1 = "Alice-Realm", party2 = "Stranger-Realm" }
    _G.UnitName = function(u) return who[u] or "Me" end
    _G.UnitClass = function() return "Mage", "MAGE" end
    _G.UnitLevel = function() return 33 end
    _G.C_Map = { GetBestMapForUnit = function() return 1429 end, GetMapInfo = function() return { name = "Elwynn Forest" } end,
        GetPlayerMapPosition = function() return { GetXY = function() return 0.1, 0.2 end } end }
    eq(P.ScanGroup(), 1)
    eq(P.pos.alice.src, "group"); eq(P.pos.alice.x, 1000); eq(P.pos.alice.zone, "Elwynn Forest"); eq(P.pos.stranger, nil)
end

function T.test_syncer_only_persistence()
    local ns, P = setup()
    recv(ns, "Alice-Realm", body(0)); eq((_G.TorporSimDB or {}).guildPos, nil, "not a syncer")
    _G.TorporSimSync = { syncer = true, ts = F.NOW }
    recv(ns, "Bob-Realm", body(5, "m", 1429, 10, 20, "Elwynn Forest"))
    local b = _G.TorporSimDB.guildPos.Bob
    eq(b.src, "addon"); eq(b.mode, "m"); eq(b.x, 10); eq(b.zone, "Elwynn Forest"); eq(b.t, F.NOW - 5)
    _G.TorporSimDB.guildPos.Old = { t = F.NOW - 90000, src = "roster", zone = "x" }
    recv(ns, "Cy-Realm", body(0))
    eq(_G.TorporSimDB.guildPos.Old, nil, "older than 24 h dropped")
end

function T.test_dungeon_position_placed_on_dungeon_map()
    local ns, P = setup()
    _G.CreateVector2D = function(x, y) return { x = x, y = y, GetXY = function(s) return s.x, s.y end } end
    local seen
    _G.C_Map = { GetMapPosFromWorldPos = function(inst, v, map)
        seen = { inst, v.x, v.y, map }
        if map ~= 500 then return nil end
        return { GetXY = function() return 0.4, 0.6 end }
    end }
    local e = { mode = "w", m = 36, x = -100, y = 40 }
    local x, y = P.Place(e, 500)
    eq(x, 0.4); eq(y, 0.6); eq(seen[1], 36); eq(seen[2], -50, "x/2, first UnitPosition return first"); eq(seen[3], 20)
    eq(P.Place(e, 501), nil, "other map")
    eq(P.Place({ mode = "m", m = 7, x = 100, y = 200 }, 7), 0.01)
end

function T.test_learns_map_bounds_and_places_with_them()
    local ns, P = setup()
    _G.CreateVector2D = function(x, y) return { x = x, y = y, GetXY = function(s) return s.x, s.y end } end
    local corners = { [500] = { { 300, 100 }, { -100, -300 } }, [501] = { { 50, 50 }, { 150, 250 } } }
    _G.C_Map = {
        GetBestMapForUnit = function() return 500 end,
        GetMapGroupID = function() return 7 end,
        GetMapGroupMembersInfo = function() return { { mapID = 500 }, { mapID = 501 }, { mapID = 502 } } end,
        GetWorldPosFromMapPos = function(map, v)
            local c = corners[map]; if not c then return nil end
            local p = (v.x == 0) and c[1] or c[2]
            return 36, { GetXY = function() return p[1], p[2] end }
        end,
    }
    eq(P.LearnBounds(), 2, "502 unknown")
    local b = _G.TorporSimDB.mapBounds[500]
    eq(b.inst, 36); eq(b.xMin, -100); eq(b.xMax, 300); eq(b.yMin, -300); eq(b.yMax, 100); eq(b.x0, 300)
    -- no GetMapPosFromWorldPos: the learned corners place a stored point (yards*2)
    local x, y = P.Place({ mode = "w", m = 36, x = 400, y = -100 }, 500) -- yards 200, -50
    eq(x, 0.25); eq(y, 0.375)
    eq(P.Place({ mode = "w", m = 36, x = 2000, y = 0 }, 500), nil, "outside the map")
    eq(P.Place({ mode = "w", m = 99, x = 400, y = -100 }, 500), nil, "other instance")
end

-- Forever: roster "Maltahl Furyvein", sender "Maltahl-Furyvein" and UnitName "Maltahl", "Furyvein" are one character, stored and
-- persisted under the site's name "Maltahl Furyvein" (was "Maltahl": the site never matched it, so no exact dot). The mock realm is "Realm", so "Alice-Realm" is Alice.
function T.test_forever_names_are_one_character()
    local ns, P = setup({ members = { "Maltahl Furyvein", "Xenn Wifebane" } })
    _G.UnitName = function() return "Maltahl", "Furyvein" end
    _G.TorporSimSync = { syncer = true, ts = F.NOW }
    eq(ns.FullName("Maltahl-Furyvein"), "Maltahl Furyvein"); eq(ns.FullName("Maltahl Furyvein"), "Maltahl Furyvein")
    eq(ns.FullName("Maltahl Furyvein-PvP"), "Maltahl Furyvein"); eq(ns.FullName("Solo"), "Solo")
    _G.GetNumGuildMembers = function() return 2 end
    local rows = { { "Maltahl Furyvein", "r", 0, 46, "Shaman", "Stormwind City", "", "", true, 0, "SHAMAN" },
        { "Xenn Wifebane", "r", 0, 60, "Hunter", "Stormwind City", "", "", true, 0, "HUNTER" } }
    _G.GetGuildRosterInfo = function(i) return (table.unpack or unpack)(rows[i]) end
    eq(P.ScanRoster(), 1, "myself skipped")
    eq(P.pos["maltahl furyvein"], nil)
    _G.C_Map = { GetBestMapForUnit = function() return 1453 end, GetPlayerMapPosition = function() return { GetXY = function() return 0.61, 0.702 end } end }
    _G.GetRealZoneText = function() return "Stormwind City" end
    ns.Consent.Set("position", true)
    eq(P.Tick(0), true)
    local me = _G.TorporSimDB.guildPos["Maltahl Furyvein"]
    eq(me.src, "addon"); eq(me.m, 1453); eq(me.x, 6100); eq(me.y, 7020)
    eq(_G.TorporSimDB.guildPos.Maltahl, nil, "no first-name-only entry")
    assert(P.Store("Xenn-Wifebane", { t = F.NOW, src = "addon", mode = "m", m = 1453, x = 100, y = 200, zone = "Stormwind City" }))
    eq(P.pos["xenn wifebane"].src, "addon", "sender and roster entry are one key"); eq(P.pos["xenn wifebane"].lv, 60, "roster level kept")
    eq(_G.TorporSimDB.guildPos["Xenn Wifebane"].x, 100)
end

return F.wrap(T)
