-- Way.lua built-in map pin: uiMapID + coords, the queue (reach / turn-in / Next), clear on completion, TomTom and chat fallbacks.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local printed, pins, cleared, done, pos
local function setup(o)
    o = o or {}
    Mock.reset()
    printed, pins, cleared, done, pos = {}, {}, 0, {}, nil
    _G.print = function(s) printed[#printed + 1] = s end
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function(q) return done[q] or false end }
    _G.GetItemCount = function() return 0 end
    _G.UnitFactionGroup = function() return "Alliance", "Alliance" end
    _G.InCombatLockdown = function() return false end
    _G.TomTom = nil
    _G.UiMapPoint = { CreateFromCoordinates = function(m, x, y) return { m = m, x = x, y = y } end }
    _G.C_Map = { SetUserWaypoint = function(p) pins[#pins + 1] = p end, ClearUserWaypoint = function() cleared = cleared + 1 end,
        GetBestMapForUnit = function() return pos and pos.m end,
        GetPlayerMapPosition = function() return pos and { GetXY = function() return pos.x, pos.y end } end }
    _G.C_SuperTrack = { SetSuperTrackedUserWaypoint = function() end }
    if o.mapInfo then _G.C_Map.GetMapInfo = o.mapInfo end
    return Mock.load("Json", "Export", "Attune", "Way")
end
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function wrap(f) return function()
    local p = _G.print
    local ok, err = pcall(f)
    _G.print, _G.TomTom, _G.UiMapPoint, _G.C_Map, _G.C_SuperTrack, _G.InCombatLockdown = p, nil, nil, nil, nil, nil
    assert(ok, err)
end end
local function ony(ns) return ns.Way.Guide(ns.Attune.CHAINS[1], ns.Attune.All().onyxia, "A") end

T.test_pin_map_id_and_coords = wrap(function()
    local ns = setup()
    ns.Way.Set(ony(ns))
    eq(#pins, 1); eq(pins[1].m, 1428, "Burning Steppes"); eq(pins[1].x, 85.8 / 100); eq(pins[1].y, 68.9 / 100)
    eq(ns.Way.MAPS["Burning Steppes"], 1428, "zone name table")
    -- the client calls Burning Steppes something else at 1428: the GetMapInfo walk finds its id
    ns = setup({ mapInfo = function(id)
        if id == 1428 then return { name = "Old Steppes", mapType = 3 } end
        if id == 36 then return { name = "Burning Steppes", mapType = 3 } end
        if id == 7 then error("boom") end
    end })
    ns.Way.Set(ony(ns))
    eq(pins[1].m, 36, "walked")
end)

T.test_queue_advances_on_reach_turn_in_and_next = wrap(function()
    local ns = setup()
    local W = ns.Way
    W.Set(ony(ns)) -- 4182 Burning Steppes, 4183 Redridge, 4184 Stormwind
    eq(#W.queue, 2); eq(W.cur.key, 4182)
    -- elsewhere: nothing moves
    pos = { m = 1429, x = 0.5, y = 0.5 }
    eq(W.Check(), false); eq(#pins, 1)
    -- reached the pin (within 5% of the map): next step pinned
    pos = { m = 1428, x = 0.84, y = 0.70 }
    eq(W.Check(), true); eq(#pins, 2); eq(pins[2].m, 1433, "Redridge"); eq(W.cur.key, 4183); eq(#W.queue, 1)
    -- its quest turned in: next
    eq(W.Check(4183), true); eq(pins[3].m, 1453); eq(W.cur.key, 4184); eq(#W.queue, 0)
    -- Next waypoint after the last: pin cleared
    W.Next(); eq(cleared, 1); eq(W.cur, nil)
    assert(printed[#printed]:find("cleared"), printed[#printed])
end)

T.test_clear_when_step_completes = wrap(function()
    local ns = setup()
    local W = ns.Way
    W.Set({ ony(ns)[1] })
    eq(W.Check(), false)
    done[4182] = true -- flagged complete (e.g. turned in while the event fired for another quest)
    eq(W.Check(), true); eq(cleared, 1, "pin cleared"); eq(W.cur, nil)
    -- a queued step already done is dropped
    done[4182] = false
    W.Set(ony(ns)); done[4183] = true
    W.Check(); eq(#W.queue, 1); eq(W.queue[1].key, 4184)
end)

T.test_fallback_tomtom_then_print = wrap(function()
    local ns = setup()
    _G.C_Map.SetUserWaypoint = nil
    local added = {}
    _G.TomTom = { AddWaypoint = function(_, m, x, y) added[#added + 1] = { m, x, y }; return {} end }
    local nat, tt = ns.Way.Set(ony(ns))
    eq(nat, false); eq(tt, 3); eq(added[1][1], 1428); eq(added[1][2], 0.858); eq(ns.Way.cur, nil, "no pin, no queue")
    _G.TomTom = nil
    nat, tt = ns.Way.Set(ony(ns))
    eq(nat, false); eq(tt, 0)
    assert(printed[#printed]:find("Burning Steppes 85.8, 68.9", 1, true), printed[#printed])
    -- no C_Map at all
    _G.C_Map = nil
    assert(pcall(ns.Way.Set, ony(ns))); assert(pcall(ns.Way.Clear)); assert(pcall(ns.Way.Check))
end)

-- Attunements tab: step text column + zone/coords column fit the row without overlap; every step fits in its lines
T.test_step_layout_columns_never_overlap = wrap(function()
    local ns = setup()
    local A, W = ns.Attune, ns.Way
    for _, w in ipairs({ 546, 524, 700 }) do
        for k, st in pairs(W.STEPS) do
            local lay = A.StepLayout(w, st[1])
            assert(lay.textX + lay.textW <= lay.whereX, "text runs into the coords column")
            assert(lay.whereX + lay.whereW <= w, "coords column past the row: " .. w)
            assert(#lay.lines >= 1 and #lay.lines <= A.MAX_LINES, tostring(k))
            for _, l in ipairs(lay.lines) do assert(#l * A.CHAR_W <= lay.textW, "line too wide: " .. l) end
            local g = { map = st[2][1], x = st[2][2], y = st[2][3], approx = st[2][4] }
            local zone, coords = W.Where(g):match("^(.-) (%-?[%d%.]+, .*)$")
            assert(zone and #zone * A.CHAR_W <= lay.whereW and #coords * A.CHAR_W <= lay.whereW, W.Where(g))
            assert(A.ROW_H >= 12 * math.max(#lay.lines, 2) + 6, "row holds its lines")
        end
    end
    -- the step from the bug report wraps instead of running over "Burning Steppes 85.8, 68.9"
    local lay = A.StepLayout(546, W.STEPS[4182][1])
    eq(#lay.lines, 2); eq(lay.cut, false)
    -- a very long text is cut with "..." (the tooltip has it whole)
    lay = A.StepLayout(546, string.rep("word ", 80))
    eq(lay.cut, true); eq(#lay.lines, 2); assert(lay.lines[2]:find("%.%.%.$"), lay.lines[2])
end)

T.test_attune_count = wrap(function()
    local ns = setup()
    done[92459] = true
    eq(ns.Attune.Count(), "1/7", "Forever chains only")
    _G.C_QuestLog = nil
    eq(ns.Attune.Count(), "")
end)

return T
