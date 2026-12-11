-- plan_test.lua: "Add to plan" routes (Way.lua): steps that advance by quest state (accepted, objectives complete, turned in) with fake
-- events, arrival within 10 yards, dungeon quest plans, travel plans across the sea, attunement plans; Where next's order and cards.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local realPrint = print

local pos, q -- player position; quest state: q.done[id], q.log[id], q.complete[id]
local function setup(files)
    Mock.reset()
    pos = { map = 1429, x = 0.1, y = 0.1 }
    q = { done = {}, log = {}, complete = {} }
    _G.print = function() end
    _G.TorporSimCharDB = {}
    _G.UiMapPoint = { CreateFromCoordinates = function(m, x, y) return { m = m, x = x, y = y } end }
    _G.C_SuperTrack = { SetSuperTrackedUserWaypoint = function() end }
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function(id) return q.done[id] or false end,
        GetLogIndexForQuestID = function(id) return q.log[id] and 1 or nil end, IsComplete = function(id) return q.complete[id] or false end }
    _G.C_Map = { SetUserWaypoint = function() end, ClearUserWaypoint = function() end,
        GetBestMapForUnit = function() return pos.map end,
        GetPlayerMapPosition = function() return { GetXY = function() return pos.x, pos.y end } end,
        GetMapWorldSize = function(id) if id == 1429 then return 3000, 2000 end end,
        GetMapInfo = function(id) return ({ [1429] = { name = "Elwynn Forest", mapType = 3, parentMapID = 1415 }, [1415] = { name = "Eastern Kingdoms", mapType = 2 },
            [1444] = { name = "Feralas", mapType = 3 }, [1443] = { name = "Desolace", mapType = 3, parentMapID = 1414 }, [1414] = { name = "Kalimdor", mapType = 2 }, [1437] = { name = "Wetlands", mapType = 3, parentMapID = 1415 }, [1439] = { name = "Darkshore", mapType = 3 } })[id] end }
    local ns = Mock.load(unpack(files or { "Json", "Way" }))
    ns.Marks = { Set = function(p) return #p end, Clear = function() end }
    return ns
end
local function step(n, kind, extra)
    local p = { n = n, x = 10 * n, y = 10 * n, zone = "Elwynn Forest", kind = kind, label = n .. ". " .. kind }
    for k, v in pairs(extra or {}) do p[k] = v end
    return p
end

function T.test_quest_steps_advance_by_accept_objectives_and_turn_in()
    local ns = setup()
    local W = ns.Way
    W.RouteStart({ step(1, "pickup", { q = 11 }), step(2, "pickup", { q = 12 }), step(3, "entrance", { qs = { 11, 12 } }),
        step(4, "turnin", { q = 11 }), step(5, "turnin", { q = 12 }), step(6, "travel") })
    -- QUEST_ACCEPTED for another quest: nothing; for the step's quest: next pick-up
    q.log[99] = true; assert(W.RouteQuest("accept", 99) == false and W.route.i == 1)
    q.log[11] = true; assert(W.RouteQuest("accept", 11) == true and W.route.i == 2)
    -- the second quest was already in the log: accepting it moves to the entrance
    q.log[12] = true; W.RouteQuest("accept", 12); assert(W.route.i == 3, W.route.i)
    -- standing at the entrance does not finish it: the quests' objectives do (QUEST_LOG_UPDATE)
    pos = { map = 1429, x = 0.3, y = 0.3 }; assert(W.RouteTick() == false and W.route.i == 3)
    q.complete[11] = true; assert(W.RouteQuest("log") == false and W.route.i == 3, "one of two")
    q.complete[12] = true; assert(W.RouteQuest("log") == true and W.route.i == 4, "all complete: to the turn-in NPC")
    -- QUEST_TURNED_IN: next turn-in, then the travel step
    assert(W.RouteQuest("turnin", 12) == false and W.route.i == 4, "not this step's quest yet")
    assert(W.RouteQuest("turnin", 11) == true and W.route.i == 5)
    q.done[12] = true; assert(W.RouteTick() == true and W.route.i == 6, "state seen on the 1 s tick")
end

function T.test_arrival_within_ten_yards()
    local ns = setup()
    local W = ns.Way
    W.RouteStart({ step(1, "travel"), step(2, "travel") }) -- step 1 at 10, 10 of a 3000 x 2000 yd map
    pos = { map = 1429, x = 0.1 + 0.005, y = 0.1 } -- 15 yd east
    assert(W.RouteTick() == false and W.route.i == 1)
    pos = { map = 1429, x = 0.1 + 0.002, y = 0.1 + 0.003 } -- 6 yd, 6 yd: 8.5 yd
    assert(W.RouteTick() == true and W.route.i == 2)
end

function T.test_plan_start_skips_what_is_done()
    local ns = setup()
    local W = ns.Way
    q.done[11] = true; q.log[12] = true
    assert(W.PlanStart("Test quests", { step(1, "pickup", { q = 11 }), step(2, "pickup", { q = 12 }), step(3, "travel") }) == 3)
    assert(W.route.i == 3 and W.route.title == "Test quests" and _G.TorporSimCharDB.route.title == "Test quests")
    assert(_G.TorporSimCharDB.route.pins[1].q == 11, "quest ids are saved")
end

function T.test_dungeon_plan_pickups_entrance_turnins()
    local ns = setup({ "Json", "Way", "Journal" })
    local inst = { n = "The Deadmines", ent = { 1429, 42, 72 }, q = {
        { id = 1, n = "Red Silk Bandanas", s = { "Scout Riell", "Elwynn Forest", 40, 50 }, t = { "Scout Riell", "Elwynn Forest", 40, 50 } },
        { id = 2, n = "Underground Assault", s = { "Shoni", "Elwynn Forest", 55, 60 }, t = { "Shoni", "Elwynn Forest", 55, 60 } },
        { id = 3, n = "Done one", s = { "X", "Elwynn Forest", 1, 1 } } } }
    q.done[3] = true; q.log[2] = true
    local pins = ns.Way.PlanDungeon(inst)
    local s = {}
    for _, p in ipairs(pins) do s[#s + 1] = p.kind .. ":" .. tostring(p.q or (p.qs and table.concat(p.qs, "+"))) end
    assert(table.concat(s, ",") == "pickup:1,entrance:1+2,turnin:1,turnin:2", table.concat(s, ","))
    assert(pins[1].x == 40 and pins[1].map == 1429 and pins[2].x == 42 and pins[1].label == "Pick up: Red Silk Bandanas")
end

-- the crossing: Alliance in Stormwind to Desolace = boat Menethil -> Theramore (nearer the target than Auberdine); Horde: zeppelin or the Booty Bay boat
function T.test_crossing_leg_and_labels()
    local ns = setup({ "Json", "Zones", "Way" })
    local W = ns.Way
    -- fake world positions: one plane per continent, map % -> yards; Darkshore far north, Dustwallow/Desolace south
    local origin = { [1437] = { 0, 0 }, [1434] = { 0, 3000 }, [1420] = { 0, -3000 }, [1453] = { 1000, 0 }, [1429] = { 1000, 500 },
        [1439] = { 9000, -4000 }, [1443] = { 9000, 3000 }, [1445] = { 10000, 2500 }, [1413] = { 9500, 0 }, [1411] = { 10000, -1000 } }
    local ids = { Wetlands = 1437, ["Stranglethorn Vale"] = 1434, ["Tirisfal Glades"] = 1420, Darkshore = 1439, Desolace = 1443,
        ["Dustwallow Marsh"] = 1445, ["The Barrens"] = 1413, Durotar = 1411 }
    W.MapByName = function(n) return ids[n] end
    pos = { map = 1453, x = 0.5, y = 0.5 } -- Stormwind
    _G.CreateVector2D = function(x, y) return { x = x, y = y } end
    C_Map.GetWorldPosFromMapPos = function(map, v) local o = origin[map]; if o then return 0, { x = o[1] + v.x * 1000, y = o[2] + v.y * 1000 } end end
    local leg = W.CrossLeg("Eastern Kingdoms", "Kalimdor", "A", { zone = "Desolace", x = 29, y = 62 })
    assert(leg.dep[4] == "Menethil Harbor" and leg.arr[4] == "Theramore" and leg.by == "boat", leg.arr[4])
    leg = W.CrossLeg("Eastern Kingdoms", "Kalimdor", "H", { zone = "Desolace", x = 29, y = 62 })
    assert(leg.dep[4] ~= "Menethil Harbor", "Horde: no Alliance boat (" .. leg.dep[4] .. ")")
    pos = { map = 1420, x = 0.6, y = 0.58 } -- Horde at Undercity, going to Durotar: the zeppelin
    leg = W.CrossLeg("Eastern Kingdoms", "Kalimdor", "H", { zone = "Durotar", x = 50, y = 50 })
    assert(leg.by == "zeppelin" and leg.dep[4] == "Undercity" and leg.arr[4] == "Orgrimmar", leg.dep[4])
    pos = { map = 1453, x = 0.5, y = 0.5 }
    -- the plan: the travel step in front, then the pick-up; the toast title and the arrow's short target
    local pins = W.WithCrossing({ { zone = "Desolace", x = 29, y = 62, kind = "pickup", label = "Pick up: The Pariah's Instructions", q = 7067,
        where = "Celebras the Redeemed, Desolace" } }, "Eastern Kingdoms", "A")
    assert(#pins == 2 and pins[1].label == "Travel: boat Menethil Harbor -> Theramore" and pins[1].where == "Menethil Harbor dock" and pins[1].cross == "Kalimdor")
    assert(pins[2].n == 2 and pins[2].where == "Celebras the Redeemed, Desolace")
    assert(#W.WithCrossing({ { zone = "Desolace", x = 1, y = 1 } }, "Kalimdor", "A") == 1, "same continent: no crossing")
    -- the crossing step is done once the player is on Kalimdor (not on arriving at the dock)
    W.RouteStart(pins, 1, "Maraudon quests")
    assert(W.StepTitle(W.route) == "Maraudon quests \194\183 step 1 of 2" or W.StepTitle(W.route) == "Maraudon quests · step 1 of 2", W.StepTitle(W.route))
    pos = { map = 1437, x = 0.046, y = 0.571 }; W.RouteTick(); assert(W.route.i == 1, "at the dock, still in the Wetlands")
    pos = { map = 1443, x = 0.5, y = 0.5 }; W.RouteTick(); assert(W.route.i == 2, "on Kalimdor: on to the pick-up")
    _G.CreateVector2D = nil
end

function T.test_zone_plan_flight_master()
    local ns = setup({ "Json", "Zones", "Way" })
    local pins = ns.Way.PlanZone("Feralas", "Feathermoon Stronghold")
    assert(#pins == 1 and pins[1].label:find("Thyssiana", 1, true) and pins[1].where == "Thyssiana, Feralas")
    _G.UnitFactionGroup = function() return "Horde" end
    pins = ns.Way.PlanZone("Feralas")
    _G.UnitFactionGroup = nil
    assert(pins[1].x == 50 and pins[1].label == "Go to Feralas", "Horde: no Alliance flight master")
end

function T.test_attunement_plan_from_the_guide()
    local ns = setup({ "Json", "Attune", "Way" })
    local W, A = ns.Way, ns.Attune
    local c = A.CHAINS[1]
    local p = A.Progress(c, "A", function(id) return id == 4182 end, function() return false end)
    local pins = W.PlanAttune(c, p, "A")
    assert(#pins >= 2 and pins[1].q == 4183 and pins[1].kind == "turnin" and pins[1].label:find("Magistrate", 1, true), pins[1] and pins[1].label)
end

function T.test_where_order_attune_cards_and_checklist()
    local ns = setup({ "Json", "Attune", "Way", "Where" })
    local Wh = ns.Where
    assert(table.concat(Wh.Order(42), ",") == "zones,dungeons,boes" and table.concat(Wh.Order(60), ",") == "attune,dungeons,raids,boes")
    local chains = { { id = "onyxia", name = "Onyxia's Lair" }, { id = "x", name = "Not Forever" }, { id = "ubrs", name = "Blackrock Spire" } }
    local cards = Wh.AttuneCards(chains, { onyxia = true, ubrs = true }, { onyxia = { done = false, step = 3, of = 16, nextText = "Jail Break!" }, ubrs = { done = true, step = 1, of = 1 } })
    assert(#cards == 2 and cards[1].name == "Onyxia's Lair" and cards[1].ctaNext == "3/16" and cards[1].note == "Next: Jail Break!" and cards[2].ctaNext == "Attuned")
    local r = { i = 3, pins = {} }
    for i = 1, 10 do r.pins[i] = { label = "s" .. i, zone = "Z" } end
    local l = Wh.PlanLines(r)
    assert(#l == 8 and l[1].state == "done" and l[3].state == "current" and l[3].text:find("^3%. s3") and l[4].state == "next")
end

local W = {}
for k, f in pairs(T) do
    W[k] = function() local ok, err = pcall(f); _G.print = realPrint; _G.TorporSimCharDB, _G.C_Map, _G.C_QuestLog, _G.C_SuperTrack, _G.UiMapPoint = nil, nil, nil, nil, nil; assert(ok, err) end
end
return W
