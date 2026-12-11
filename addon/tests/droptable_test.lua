-- DropTable.lua: the Drop list as the Dungeons table: grouping (zones, dungeons, raids, quests and other sources, BoEs and world drops)
-- with counts, the EP sum over items you still need (owned left out), sorting, filters, Plan add / remove, and a draw on fake frames.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function model()
    local function it(id, owned, text) return { id = id, owned = owned, text = text } end
    return {
        instances = {
            { key = 1, name = "The Deadmines", have = 1, total = 3, bosses = { { name = "Rhahk'Zor", items = { it(1, true), it(2, false) } }, { name = "VanCleef", items = { it(3, false) } } } },
            { key = 2, name = "Molten Core", have = 0, total = 1, bosses = { { name = "Lucifron", items = { it(4, false) } } } },
            { key = 3, name = "Feralas", world = true, have = 0, total = 1, bosses = { { name = "Rares", items = { it(5, false) } } } },
        },
        groups = { { key = "k:quest", label = "Quests", have = 0, total = 2, items = { it(6, false, "Quest: A"), it(7, false, "Quest: B") } } },
        world = { key = "world", label = "BoEs and world drops", have = 0, total = 1, items = { it(8, false) } },
    }
end
local EP = { [1] = 50, [2] = 4, [3] = 6, [4] = 15, [5] = 1, [6] = 2, [7] = 0.5, [8] = 3 }
local function env(o)
    o = o or {}
    o.delta = function(id) return EP[id] end
    o.wanted = function(id) return ({ [2] = { slot = "head", rank = 1 }, [3] = { slot = "chest" } })[id] end
    o.slotName = function(s) return s end
    o.inst = function(n) return ({ ["The Deadmines"] = { lv = "17-26", loc = "Westfall" }, ["Molten Core"] = { lv = "60", loc = "Blackrock Mountain", raid = 1 } })[n] end
    return o
end

function T.test_groups_counts_and_ep_sum_without_owned()
    Mock.reset()
    local DT = Mock.load("DropTable").DropTable
    local g = DT.Rows(model(), env())
    local labels = {}
    for _, x in ipairs(g) do labels[#labels + 1] = x.label .. "=" .. DT.CountText(x) end
    eq(table.concat(labels, ","), "World drops by zone=1 zone,Dungeons=1 dungeon,Raids=1 raid,Quests and other sources=1 source,BoEs and world drops=1 source")
    local dm = g[2].rows[1]
    eq(dm.name, "The Deadmines"); eq(dm.lv, "17-26"); eq(dm.zone, "Westfall"); eq(dm.have, 1); eq(dm.total, 3)
    eq(dm.need, 10, "4 + 6: the owned item (50 EP) is not counted"); eq(dm.best, 6)
    eq(dm.items[1].id, 3, "most EP first"); eq(dm.items[1].detail, "VanCleef"); eq(dm.items[2].rank, 1); eq(dm.items[3].owned, true, "owned last")
    eq(g[3].rows[1].name, "Molten Core")
end

function T.test_sort_filters_and_hide_owned()
    Mock.reset()
    local DT = Mock.load("DropTable").DropTable
    local rows = { { name = "B", need = 1, lv = "30", have = 1, total = 2 }, { name = "A", need = 9, lv = "10-20", have = 2, total = 2 }, { name = "C", need = 5, lv = "", have = 0, total = 3 } }
    local function names() local t = {}; for _, r in ipairs(rows) do t[#t + 1] = r.name end; return table.concat(t) end
    DT.Sort(rows); eq(names(), "ACB", "EP high first by default")
    DT.Sort(rows, "name"); eq(names(), "ABC")
    DT.Sort(rows, "name", true); eq(names(), "CBA")
    DT.Sort(rows, "level"); eq(names(), "ABC", "no level last")
    DT.Sort(rows, "owned"); eq(names(), "ABC", "all owned first")
    -- filters on the model
    local g = DT.Rows(model(), env({ slot = "head" }))
    eq(#g, 1); eq(g[1].rows[1].total, 1)
    g = DT.Rows(model(), env({ hideOwned = true }))
    eq(g[2].rows[1].total, 2, "owned item hidden")
    g = DT.Rows(model(), env({ q = "deadmines" }))
    eq(#g, 1); eq(g[1].rows[1].total, 3, "a source name match keeps its items")
    g = DT.Rows(model(), env({ favOnly = true, fav = function(id) return id == 8 end }))
    eq(#g, 1); eq(g[1].key, "world")
    g = DT.Rows(model(), env({ usableOnly = true, usable = function(id) return id ~= 6 end }))
    eq(g[4].rows[1].total, 1, "the unusable quest reward is gone")
end

function T.test_plan_add_and_remove()
    Mock.reset()
    _G.TorporSimCharDB = nil
    local DT = Mock.load("DropTable").DropTable
    local routed
    local r = { key = 1, name = "The Deadmines", kind = "dungeon" }
    eq(DT.InPlan(1), false)
    eq(DT.SetPlan(r, true, function(x) routed = x.name end), true); eq(routed, "The Deadmines", "adding starts the route")
    eq(_G.TorporSimCharDB.dropPlan["1"], true, "kept per character")
    routed = nil
    eq(DT.SetPlan(r, false, function() routed = true end), false); eq(routed, nil, "removing routes nothing")
end

function T.test_draws_on_fake_frames()
    Mock.reset()
    local made = 0
    local function fr()
        local f = { shown = true }
        return setmetatable(f, { __index = function(_, k)
            if k == "GetWidth" then return function() return 700 end end
            if k == "IsShown" then return function(s) return s.shown end end
            if k == "Show" then return function(s) s.shown = true end end
            if k == "Hide" then return function(s) s.shown = false end end
            if k == "CreateFontString" or k == "CreateTexture" then return function() made = made + 1; return fr() end end
            return function(s) return s end
        end })
    end
    _G.CreateFrame = function() made = made + 1; return fr() end
    local ns = Mock.load("Panels", "JournalView", "DropTable")
    local D = { model = model(), cardsSF = fr(), cardsChild = fr() }
    D.canvas = ns.JournalView.Canvas(D.cardsChild, function() end)
    ns.Delta = function(id) return EP[id] end
    eq(ns.DropTable.Render(D), 5, "five source rows")
    ns.DropTable.state.open["1"] = true
    eq(ns.DropTable.Render(D), 5, "expanded: the same rows, plus items")
    _G.CreateFrame = nil
end

return T
