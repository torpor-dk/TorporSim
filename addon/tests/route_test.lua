-- route_test.lua: John's numbered route pins: validation, order, auto-advance (distance, quest events), clear, persistence, old answers.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local realPrint = print

local printed, native, pos, marks, titles
local function setup()
    Mock.reset()
    printed, native, marks, titles = {}, {}, {}, {}
    pos = { map = 1429, x = 0.1, y = 0.1 }
    _G.print = function(s) printed[#printed + 1] = s end
    _G.TorporSimCharDB = {}
    _G.UiMapPoint = { CreateFromCoordinates = function(m, x, y) return { m = m, x = x, y = y } end }
    _G.C_SuperTrack = { SetSuperTrackedUserWaypoint = function() end }
    _G.C_QuestLog = { GetTitleForQuestID = function(id) return titles[id] end }
    _G.C_Map = { SetUserWaypoint = function(p) native[#native + 1] = p end, ClearUserWaypoint = function() native[#native + 1] = "clear" end,
        GetBestMapForUnit = function() return pos.map end,
        GetPlayerMapPosition = function() return { GetXY = function() return pos.x, pos.y end } end,
        GetMapInfo = function(id) return ({ [1429] = { name = "Elwynn Forest" }, [1453] = { name = "Stormwind City" } })[id] end }
    local ns = Mock.load("Json", "Way", "John")
    -- fake Marks (the real one is covered by marks_test); SUPERLITE_REAL=1 uses the real file
    if os.getenv("SUPERLITE_REAL") ~= "1" then
        ns.Marks = { Set = function(p) marks[#marks + 1] = p; return #p end, Clear = function() marks[#marks + 1] = "clear" end }
    end
    return ns
end

local function pin(n, x, y, kind, label, extra)
    local p = { n = n, x = x, y = y, zone = "Elwynn Forest", kind = kind or "objective", label = label or (n .. ". step") }
    for k, v in pairs(extra or {}) do p[k] = v end
    return p
end

function T.test_clean_validates_and_orders()
    local ns = setup()
    local r = ns.Way.RouteClean({ pin(3, 30, 30), pin(1, 10, 10, "pickup"), pin(2, 20, 20, "bogus"), pin(31, 1, 1), pin(2.5, 1, 1),
        pin(4, 120, 5), { n = 5, x = 1, y = 1, label = "no place" }, pin(6, 5, 5, "boss", "x", { zone = "", map = 1453 }) })
    assert(#r == 4, #r)
    assert(r[1].n == 1 and r[2].n == 2 and r[3].n == 3 and r[4].n == 6)
    assert(r[2].kind == "objective", "bad kind falls back")
    assert(r[4].zone == "Stormwind City" and r[4].map == 1453, "map id resolves a zone name")
    assert(ns.Way.RouteClean({ { x = 1, y = 1, zone = "Elwynn Forest" } }) == nil, "no n: not a route")
end

function T.test_john_clean_pins_30_and_fields()
    local ns = setup()
    local raw = {}
    for i = 1, 40 do raw[i] = { zone = "Elwynn Forest", x = 5, y = 5, label = "p" .. i, n = 41 - i, kind = i == 1 and "nope" or "boss" } end
    raw[2].n = 99
    local out = ns.John.CleanPins(raw)
    assert(#out == 30, #out)
    assert(out[1].n == 2 or out[1].n ~= nil, "numbered pins sorted by n")
    for i = 2, #out do assert((out[i - 1].n or 99) <= (out[i].n or 99), "ordered") end
    assert(out[#out].n == nil, "invalid n dropped, pin kept at the end")
    local old = ns.John.CleanPins({ { zone = "Stranglethorn Vale", x = 27, y = 77.1, label = "Bloodscalp" }, { zone = "Bad", x = 120, y = 5 } })
    assert(#old == 1 and old[1].n == nil and old[1].kind == nil, "old answers unchanged")
    local m = ns.John.CleanPins({ { map = 1453, x = 1, y = 2, n = 1, kind = "boss" } })
    assert(m[1].map == 1453 and m[1].kind == "boss")
end

function T.test_start_shows_current_and_waypoint()
    local ns = setup()
    local W = ns.Way
    assert(W.RouteStart({ pin(2, 50, 50), pin(1, 10, 10, "pickup") }) == 2)
    assert(W.route.i == 1 and W.route.pins[1].n == 1)
    assert(os.getenv("SUPERLITE_REAL") == "1" or #marks[1] == 2 and marks[1][1].x == 10, "marks start at the current step")
    assert(native[#native] and native[#native].x == 0.1, "waypoint on the current step")
    assert(_G.TorporSimCharDB.route.i == 1 and #_G.TorporSimCharDB.route.pins == 2, "persisted")
end

function T.test_advance_by_distance()
    local ns = setup()
    local W = ns.Way
    W.RouteStart({ pin(1, 10, 10), pin(2, 50, 50), pin(3, 70, 70) })
    pos = { map = 1429, x = 0.3, y = 0.3 }
    assert(W.RouteTick() == false and W.route.i == 1, "far")
    pos = { map = 1429, x = 0.101, y = 0.1003 }
    assert(W.RouteTick() == true and W.route.i == 2)
    assert(_G.TorporSimCharDB.route.i == 2)
    pos = { map = 1453, x = 0.5, y = 0.5 }
    assert(W.RouteTick() == false, "other map never counts")
    pos = { map = 1429, x = 0.5, y = 0.5 }
    W.RouteTick(); pos = { map = 1429, x = 0.7, y = 0.7 }; W.RouteTick()
    assert(W.route == nil and _G.TorporSimCharDB.route == nil, "last step done clears the route")
end

function T.test_advance_by_quest_event()
    local ns = setup()
    local W = ns.Way
    titles[100], titles[200] = "The Defias Brotherhood", "Zzz"
    W.RouteStart({ pin(1, 10, 10, "pickup", "1. Pick up The Defias Brotherhood"), pin(2, 50, 50, "turnin", "2. Turn in The Defias Brotherhood"), pin(3, 60, 60) })
    assert(W.RouteQuest("accept", 200) == false and W.route.i == 1, "other quest")
    assert(W.RouteQuest("turnin", 100) == false and W.route.i == 1, "wrong kind")
    assert(W.RouteQuest("accept", 100) == true and W.route.i == 2)
    assert(W.RouteQuest("turnin", 100) == true and W.route.i == 3)
end

function T.test_clear_next_and_list()
    local ns = setup()
    local W = ns.Way
    W.RouteStart({ pin(1, 10, 10), pin(2, 50, 50) })
    W.RouteCommand("")
    assert(#printed >= 2 and printed[#printed]:find("2. step", 1, true) and printed[#printed - 1]:find(">>", 1, true))
    W.RouteCommand("next")
    assert(W.route.i == 2)
    W.RouteCommand("clear")
    assert(W.route == nil and _G.TorporSimCharDB.route == nil)
    assert(native[#native] == "clear")
end

function T.test_persist_and_restore()
    local ns = setup()
    ns.Way.RouteStart({ pin(1, 10, 10), pin(2, 50, 50), pin(3, 70, 70) })
    ns.Way.RouteNext()
    local saved = _G.TorporSimCharDB
    local ns2 = setup()
    _G.TorporSimCharDB = saved
    assert(ns2.Way.route == nil and ns2.Way.RouteRestore() == true)
    assert(ns2.Way.route.i == 2 and #ns2.Way.route.pins == 3)
end

function T.test_old_answer_without_n_is_not_a_route()
    local ns = setup()
    assert(ns.Way.RouteStart({ { zone = "Elwynn Forest", x = 5, y = 5, label = "old" } }) == 0 and ns.Way.route == nil)
end

-- every test gets the real print back afterwards
local W = {}
for k, f in pairs(T) do
    W[k] = function() local ok, err = pcall(f); _G.print = realPrint; _G.TorporSimCharDB, _G.C_Map, _G.C_QuestLog, _G.C_SuperTrack, _G.UiMapPoint = nil, nil, nil, nil, nil; assert(ok, err) end
end
return W
