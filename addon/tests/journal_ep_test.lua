-- Dungeons & Raids > Dungeons / Raids table: the Drop list's Wanted, EP and EP left (DropTable.ByName, the same rows), sortable,
-- + Plan / In plan, and the columns still fit at the narrowest window (Zone shrinks first).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function it(id, owned) return { id = id, owned = owned } end
local MODEL = { instances = {
    { key = 1, name = "The Deadmines", bosses = { { name = "Rhahk'Zor", items = { it(1, true), it(2, false) } }, { name = "VanCleef", items = { it(3, false) } } } },
    { key = 2, name = "Wailing Caverns", bosses = { { name = "Mutanus", items = { it(4, false), it(5, false) } } } },
    { key = 3, name = "Feralas", world = true, bosses = { { name = "Rares", items = { it(6, false) } } } } } }
local EP = { [1] = 50, [2] = 4, [3] = 6, [4] = 20, [5] = 5, [6] = 1 }
local INSTS = {
    { n = "The Deadmines", lv = "17-26", loc = "Moonbrook, Westfall", q = {}, b = {} },
    { n = "Hall of Thanes", lv = "13-20", loc = "Beneath Ironforge, Dun Morogh", q = {}, b = {} },
    { n = "Wailing Caverns", lv = "15-24", loc = "Northern Barrens", q = {}, b = {} },
}
local function setup()
    Mock.reset({})
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function() return false end, GetLogIndexForQuestID = function() return nil end }
    _G.UnitFactionGroup = function() return "Alliance" end
    return Mock.load("Compat", "Json", "Settings", "GuildData", "Attune", "Way", "Zones", "Journal", "History", "DropTable")
end
local env = { delta = function(id) return EP[id] end }

function T.test_ep_columns_are_the_drop_lists_numbers()
    local ns = setup()
    local DT = ns.DropTable
    local by = DT.ByName(MODEL, env)
    local drop -- the Drop list's own Deadmines row
    for _, g in ipairs(DT.Rows(MODEL, env)) do for _, r in ipairs(g.rows) do if r.name == "The Deadmines" then drop = r end end end
    local dm = by["The Deadmines"]
    eq(dm.have, drop.have); eq(dm.total, drop.total); eq(dm.best, drop.best); eq(dm.need, drop.need)
    eq(dm.need, 10, "4 + 6, the owned 50 EP item left out"); eq(dm.best, 6)
    eq(by.Feralas, nil, "outdoor zones are not dungeons")
    -- the Drop list's filters (search, hide owned) never change the journal's numbers
    eq(DT.ByName(MODEL, { delta = env.delta, q = "zzz", hideOwned = true })["The Deadmines"].total, 3)
end

function T.test_sort_by_ep_and_ep_left()
    local ns = setup()
    local J, DT = ns.Journal, ns.DropTable
    local cards = J.Cards(INSTS, "dungeon", {})
    local ep = DT.ByName(MODEL, env)
    local function order(sort, desc)
        local g = J.ListRows(cards, "dungeon", { sort = sort, desc = desc, ep = ep })[1]
        local t = {}; for _, r in ipairs(g.rows) do t[#t + 1] = r.name end; return table.concat(t, ",")
    end
    eq(order("best"), "Wailing Caverns,The Deadmines,Hall of Thanes", "best EP first, no plan items last")
    eq(order("need"), "Wailing Caverns,The Deadmines,Hall of Thanes", "EP left: 25 then 10")
    eq(order("need", true), "Hall of Thanes,The Deadmines,Wailing Caverns", "again: reversed")
    eq(order("wanted"), "Wailing Caverns,The Deadmines,Hall of Thanes", "most still wanted first")
    local r = J.ListRows(cards, "dungeon", { ep = ep })[1].rows
    for _, x in ipairs(r) do if x.name == "The Deadmines" then eq(x.ep.need, 10) end end
end

function T.test_plan_toggle()
    local ns = setup()
    local DT = ns.DropTable
    local row = DT.ByName(MODEL, env)["The Deadmines"]
    local routed = 0
    eq(DT.InPlan(row.key), false)
    eq(DT.SetPlan(row, true, function(r) routed = routed + 1; eq(r.name, "The Deadmines") end), true, "+ Plan")
    eq(routed, 1, "adding starts the route")
    eq(DT.SetPlan(row, false, function() routed = routed + 1 end), false, "In plan: click takes it out")
    eq(routed, 1, "removing routes nothing")
end

function T.test_columns_fit_every_width_zone_shrinks_first()
    local ns = setup()
    Mock.load("Theme", "JournalView")
    local JV = _G.TorporSim.JournalView or ns.JournalView
    local function cols(kind, w, ep)
        local c = JV.TableCols(kind, w, ep)
        local sum, have = 0, {}
        for _, x in ipairs(c) do sum = sum + x[3]; have[x[1]] = x[3] end
        eq(sum, w, kind .. " " .. w .. " sums to the width")
        return have
    end
    for _, kind in ipairs({ "dungeon", "raid" }) do
        for w = 398, 1100, 4 do -- 398: the table at the narrowest window (760 px, nav on the left from 560)
            local h = cols(kind, w, {})
            assert(h.wanted and h.best and h.need and h.plan, kind .. " " .. w .. ": the EP columns")
            assert(h.name >= 130, kind .. " " .. w .. ": name " .. h.name)
        end
        assert(not cols(kind, 600, nil).wanted, "no plan: no EP columns")
    end
    local mid = cols("dungeon", 680, {})
    assert(mid.zone and mid.zone < 150 and mid.quests and mid.key, "680: zone shrunk, Quests and Key stay")
    assert(not cols("dungeon", 560, {}).zone and cols("dungeon", 560, {}).quests, "560: zone goes before Quests")
    eq(cols("dungeon", 1100, {}).zone, 150)
end
return T
