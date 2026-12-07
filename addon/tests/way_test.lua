-- Way.lua: attunement step guide from progress, waypoints (native, TomTom present/absent), multi-select in the tab, /tsim way.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local printed, calls
local function setup(o)
    o = o or {}
    Mock.reset()
    printed, calls = {}, { native = {}, tomtom = {}, super = 0 }
    local done = {}
    for _, q in ipairs(o.quests or {}) do done[q] = true end
    _G.print = function(s) printed[#printed + 1] = s end
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function(q) return done[q] or false end }
    _G.GetItemCount = function() return 0 end
    _G.UnitFactionGroup = function() return "Alliance", "Alliance" end
    _G.InCombatLockdown = function() return o.combat or false end
    _G.UiMapPoint, _G.C_Map, _G.C_SuperTrack, _G.TomTom = nil, nil, nil, nil
    if not o.noNative then
        _G.UiMapPoint = { CreateFromCoordinates = function(m, x, y) return { m = m, x = x, y = y } end }
        _G.C_Map = { SetUserWaypoint = function(p) calls.native[#calls.native + 1] = p end }
        _G.C_SuperTrack = { SetSuperTrackedUserWaypoint = function() calls.super = calls.super + 1 end }
    end
    if o.tomtom then
        _G.TomTom = { AddWaypoint = function(self, m, x, y, opts)
            assert(self == _G.TomTom); calls.tomtom[#calls.tomtom + 1] = { m = m, x = x, y = y, title = opts.title }; return {} end }
    end
    return Mock.load("Json", "Export", "Attune", "Way")
end

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function chain(ns, id) for _, c in ipairs(ns.Attune.CHAINS) do if c.id == id then return c end end end

-- restore the globals this file replaces
local function wrap(f) return function()
    local p = _G.print
    local ok, err = pcall(f)
    _G.print, _G.TomTom, _G.UiMapPoint, _G.C_Map, _G.C_SuperTrack, _G.InCombatLockdown = p, nil, nil, nil, nil, nil
    assert(ok, err)
end end

T.test_guide_starts_at_next_step = wrap(function()
    local ns = setup({ quests = { 4182, 4183 } })
    local c = chain(ns, "onyxia")
    local g = ns.Way.Guide(c, ns.Attune.All().onyxia, "A")
    eq(#g, 3, "three steps"); eq(g[1].key, 4184, "next"); eq(g[2].key, 4185); eq(g[3].key, 4186)
    eq(g[1].map, 1453, "Stormwind"); assert(g[1].text:find("Bolvar"))
    -- key-only chain and a done chain
    local s = ns.Way.Guide(chain(ns, "strat"), ns.Attune.All().strat, "A")
    eq(#s, 1); eq(s[1].key, "strat"); eq(s[1].approx, true)
    assert(ns.Way.Where(s[1]):find("%(approx%.%)$"), ns.Way.Where(s[1]))
    eq(#ns.Way.Guide(c, { done = true }, "A"), 0, "done")
    -- every Alliance step of every chain has a guide entry with a known zone
    for _, ch in ipairs(ns.Attune.CHAINS) do
        local keys = #ch.steps == 0 and { ch.id } or {}
        for _, st in ipairs(ch.steps) do if st[3] ~= "H" then keys[#keys + 1] = type(st[1]) == "table" and st[1][1] or st[1] end end
        for _, k in ipairs(keys) do
            local e = ns.Way.STEPS[k]
            assert(e, ch.id .. " step " .. tostring(k) .. " has no guide")
            assert(ns.Way.ZONES[e[2][1]], "zone " .. tostring(e[2][1]))
        end
    end
end)

T.test_waypoint_native_and_tomtom = wrap(function()
    local ns = setup({ tomtom = true })
    local g = ns.Way.Guide(chain(ns, "onyxia"), ns.Attune.All().onyxia, "A")
    local nat, tt = ns.Way.Set(g)
    eq(nat, true); eq(tt, 0, "the built-in pin first: TomTom not needed")
    eq(#calls.native, 1, "native gets one"); eq(calls.native[1].m, 1428); eq(calls.native[1].x, 0.858); eq(calls.super, 1)
    eq(#ns.Way.queue, 2, "the rest queued"); eq(ns.Way.queue[1].map, 1433, "second step in Redridge")
    assert(printed[1]:find("map pin") and printed[1]:find("2 more queued"), printed[1])
    -- no pin API: TomTom gets every step
    _G.C_Map.SetUserWaypoint = nil
    nat, tt = ns.Way.Set(g)
    eq(nat, false); eq(tt, 3); eq(calls.tomtom[2].m, 1433); assert(calls.tomtom[1].title:find("^TorporSim: "))
    assert(printed[2]:find("TomTom: 3"), printed[2])
end)

T.test_waypoint_without_tomtom_or_api = wrap(function()
    local ns = setup()
    local g = ns.Way.Guide(chain(ns, "strat"), ns.Attune.All().strat, "A")
    local nat, tt = ns.Way.Set(g)
    eq(nat, true); eq(tt, 0); eq(#calls.native, 1)
    -- no native API, no TomTom: a chat line with the place
    ns = setup({ noNative = true })
    nat, tt = ns.Way.Set(g)
    eq(nat, false); eq(tt, 0); assert(printed[1]:find("no waypoint API"), printed[1])
    -- in combat the native one is skipped, TomTom still works
    ns = setup({ combat = true, tomtom = true })
    nat, tt = ns.Way.Set(g)
    eq(nat, false); eq(tt, 1); eq(#calls.native, 0)
    -- a raising API does not escape
    ns = setup({ tomtom = true })
    _G.C_Map.SetUserWaypoint = function() error("protected") end
    _G.TomTom.AddWaypoint = function() error("boom") end
    nat, tt = ns.Way.Set(g)
    eq(nat, false); eq(tt, 0)
end)

T.test_tab_multi_select_and_way_all = wrap(function()
    local ns = setup({ tomtom = true })
    local tab = ns.Attune.Tab
    ns.Attune.TabRefresh()
    local ony
    for _, r in ipairs(tab.rows) do if r.c and r.c.id == "onyxia" then ony = r end end
    tab.Click(ony) -- expand
    eq(#tab.Shown(), 3, "three step rows")
    local steps = {}
    for _, r in ipairs(tab.rows) do if r.g then steps[#steps + 1] = r end end
    tab.Click(steps[1], true); tab.Click(steps[3], true) -- shift: select two
    eq(#tab.Selected(), 2)
    tab.WayAll()
    eq(#calls.tomtom, 0, "pin, no TomTom"); eq(calls.native[1].m, 1428, "first selected pinned")
    eq(#ns.Way.queue, 1, "only the selected"); eq(ns.Way.queue[1].map, 1453, "third step: Stormwind queued")
    tab.Click(steps[3], true) -- unselect
    eq(#tab.Selected(), 1)
    tab.Click(steps[2]) -- plain click: that one step
    eq(#ns.Way.queue, 0); eq(calls.native[#calls.native].m, 1433)
    tab.Click(ony) -- collapse
    eq(#tab.Shown(), 0)
end)

T.test_slash_way = wrap(function()
    local ns = setup({ quests = { 4182 } })
    ns.Way.Command("")
    assert(printed[2]:find("^  ony %- Onyxia's Lair: 1/16"), printed[2])
    printed = {}
    ns.Way.Command("ony")
    eq(calls.native[1].m, 1433, "next step: Solomon in Redridge")
    ns.Way.Command("bogus")
    assert(printed[#printed]:find("/tsim way ony"), printed[#printed])
end)

return T
