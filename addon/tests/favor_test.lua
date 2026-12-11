-- Merchant's Favor calculator, the Craftsman's Writs planner (each writ once a day), done today and the reset, Library Books status
-- and map pins. Pure functions with fakes; no frames.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function load(...) Mock.reset(); _G.TorporSimDB, _G.TorporSimCharDB = {}, {}; return Mock.load(...) end

function T.test_favor_cheapest_mix_stock_first_and_bonus()
    local F = load("Favor").Favor
    local crates = {
        { id = 1, favor = 10, price = 100, bundle = 100, onAH = 5 },  -- 20 per Favor
        { id = 2, favor = 10, price = 50, bundle = 100, onAH = 2 },   -- 15 per Favor, only 2 on the AH
        { id = 3, favor = 10, price = 500, bundle = 50, stock = 3, onAH = 0 }, -- in my bags: only the bundle, 5 per Favor
        { id = 4, favor = nil, price = 1, bundle = 1 },               -- Favor not known yet: left out
    }
    local p = F.Plan(crates, 50, { stock = true })
    eq(p.lines[1].id, 3, "bag stock first"); eq(p.lines[1].n, 3); eq(p.lines[1].stock, 3)
    eq(p.lines[2].id, 2, "then the cheapest per Favor"); eq(p.lines[2].n, 2)
    eq(p.favor, 50); eq(p.cost, 3 * 50 + 2 * 150); eq(p.short, false)
    local n = F.Plan(crates, 50, { stock = false })
    for _, l in ipairs(n.lines) do assert(l.stock == 0, "stock off: nothing from the bags") end
    eq(n.lines[1].id, 2); eq(n.lines[2].id, 1); eq(n.lines[2].n, 3, "the cap moves on to the next crate")
    local b = F.Plan(crates, 50, { stock = true, bonus = true })
    eq(b.favor, 3 * 11.5 + 2 * 11.5, "+15% per crate: 5 crates now reach 57.5"); eq(#b.lines, 2)
    eq(F.Plan(crates, 10000, {}).short, true, "not enough crates")
    -- any ONE bundle fills a crate: the cheapest, crafting when cheaper, your own mats free
    local ah = function(id) return ({ [7] = 30, [8] = 20, [9] = 1 })[id] end
    local cost, pick, make = F.BestBundle({ { id = 7, n = 2 }, { id = 8, n = 4 } }, ah, function(id) return id == 7 and 10 or nil end)
    eq(cost, 20); eq(pick.id, 7); eq(make, true, "crafting item 7 is cheaper")
    cost, pick = F.BestBundle({ { id = 7, n = 2 }, { id = 8, n = 4 } }, ah, nil, function(id) return id == 8 and 4 or 0 end)
    eq(cost, 0, "four of item 8 in the bags"); eq(pick.id, 8)
    eq(F.BestBundle({ { id = 5, n = 1 } }, ah), nil, "not priced")
end

local W = {
    { id = 1, rep = 75, cost = 75 },    -- 1 per rep
    { id = 2, rep = 125, cost = 250 },  -- 2 per rep
    { id = 3, rep = 200, cost = 800 },  -- 4 per rep
}
function T.test_writs_once_per_day_cheapest_vs_quickest()
    local F = load("Favor").Favor
    local s = F.Slots(W, 400, 1, {})
    eq(s.count[1], 1, "one of each writ per day"); eq(s.n, 3); eq(s.rep, 400); eq(s.days, 1)
    local p = F.WritPlans(W, 400, {})
    eq(p.quickest.days, 1, "all three today reach 400"); eq(p.quickest.cost, 75 + 250 + 800)
    eq(p.cheapest.count[1], 6, "the cheapest writ six days running"); eq(p.cheapest.days, 6); eq(p.cheapest.cost, 6 * 75)
    for _, d in pairs(p.cheapest.perDay) do assert(d.n == 1, "never two of a writ on one day") end
    -- more than one day of everything: the quickest needs 2 days
    local q = F.WritPlans(W, 700, {}).quickest
    eq(q.days, 2); assert(q.rep >= 700)
    for d, x in pairs(q.perDay) do assert(x.n <= 3, "day " .. d) end
end

function T.test_done_today_left_out_and_reset()
    local F = load("Favor").Favor
    local p = F.WritPlans(W, 400, { [3] = true })
    eq(p.quickest.days, 2, "writ 3 done today: not on day 1"); assert(p.quickest.perDay[1].n <= 2)
    local s = F.Slots(W, 1000, 1, { [1] = true }); eq(s.count[1], nil, "done today is excluded")
    -- the store: same day keeps it, a new reset clears it
    local store = {}
    F.DoneToday(store, 1000, 3600)[5] = true
    eq(F.DoneToday(store, 1600, 3000)[5], true, "same reset (1000 + 3600)")
    eq(F.DoneToday(store, 5000, 86000)[5], nil, "after the reset: a new day")
    eq(F.Dur(4 * 3600 + 27 * 60 + 5), "4h 27m"); eq(F.Dur(59), "0m")
    eq(F.GoalRep("Honored", 3500), 5500); eq(F.GoalRep("Exalted", 50000), 0)
    -- the quest log's daily flag counts as done too
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function(q) return q == 900 end }
    _G.C_DateAndTime = { GetSecondsUntilDailyReset = function() return 100 end }
    F.Data = function() return { writs = { { id = 1, q = 900 }, { id = 2, q = 901 } } } end
    local d = F.Done(); eq(d[1], true); eq(d[2], nil)
    eq(F.ResetIn(), 100)
    local g = F.Filter({ { id = 1, askN = "Copper Bar", tier = "Expert" }, { id = 2, askN = "Silk Cloth", tier = "Journeyman" } }, "", "tier")
    eq(g[1].head, "Journeyman"); eq(g[2].id, 2); eq(g[3].head, "Expert")
    eq(#F.Filter({ { id = 1, askN = "Copper Bar" }, { id = 2, askN = "Silk Cloth" } }, "silk"), 1)
end

function T.test_book_status_counts_and_pins()
    local ns = load("Books")
    local Bk = ns.Books
    local e = {
        done = function(q) return q == 10 end, inLog = function(q) return q == 13 end,
        bags = function(id) return id == 2 and 1 or 0 end, total = function(id) return (id == 2 or id == 3) and 1 or 0 end,
        manual = { [5] = true },
    }
    local books = {
        { id = 1, q = 10, set = 1, lvl = 20 }, { id = 2, q = 11, set = 1, lvl = 20 }, { id = 3, q = 12, set = 1, lvl = 20 },
        { id = 4, q = 13, set = 2, lvl = 35 }, { id = 5, set = 2, lvl = 35 }, { id = 6, q = 15, set = 2, lvl = 35 },
    }
    local st = {}
    for _, b in ipairs(books) do st[b.id] = Bk.Status(b, e) end
    eq(st[1], "turned"); eq(st[2], "bag"); eq(st[3], "bank"); eq(st[4], "quest"); eq(st[5], "manual"); eq(st[6], "missing")
    local c = Bk.Counts(books, st)
    eq(c.turned, 1); eq(c.owned, 4); eq(c.n, 6); eq(c.sets[1].done, 3); eq(c.sets[2].lvl, 35); eq(c.sets[2].done, 1)
    -- pins: every known spawn through Way.Set; none for a book without one
    local got
    ns.Way = { MapByName = function(z) return z == "Ironforge" and "IF" or nil end, Set = function(l) got = l end }
    eq(Bk.Pins({ { n = "A", spawns = { { zone = "Ironforge", x = 76, y = 10.4 } } }, { n = "B" } }), 1)
    eq(got[1].map, "IF"); eq(got[1].x, 76); eq(got[1].text, "A")
    got = nil
    eq(Bk.Pins({ { n = "B" }, { n = "C", spawns = { { zone = "Nowhere", x = 1, y = 2 } } } }), 0, "no invented points"); eq(got, nil)
end

function T.test_within_days_plan()
    local F = load("Favor").Favor
    local p = F.WritPlans(W, 400, {}, 2)
    eq(p.within.days, 2); eq(p.within.cost, 2 * 75 + 2 * 250, "two days: writ 1 and 2 each day"); eq(p.within.rep, 400)
    for _, d in pairs(p.within.perDay) do assert(d.n <= 3) end
    eq(p.quickest.days, 1); eq(p.cheapest.days, 6)
    assert(p.within.cost < p.quickest.cost and p.within.cost > p.cheapest.cost, "between the two")
    eq(F.WritPlans(W, 700, {}, 1).within, nil, "700 rep cannot be done in 1 day")
    eq(F.WritPlans(W, 400, {}, 7).within.cost, 6 * 75, "seven days: the cheapest fits")
    eq(F.WritPlans(W, 400, {}).withinDays, 7, "default 7 days")
    -- columns sort; cards per profession
    local rows = F.SortRows({ { id = 1, per = 3 }, { id = 2 }, { id = 3, per = 1 } }, "per")
    eq(rows[1].id, 3); eq(rows[3].id, 2, "unpriced last"); eq(F.SortRows(rows, "per", true)[1].id, 1)
    local c = F.Cards({ { prof = "Tailoring" }, { prof = "Alchemy" }, { prof = "Tailoring" } })
    eq(c[1].prof, "Alchemy"); eq(c[2].n, 2)
end

-- both pages build and paint every tab with a fake frame API and a small guild pack
local function newFrame()
    local f = { text = "", shown = true, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "IsVisible" or k == "IsShown" then return function(s) return s.shown end end
        if k == "SetShown" then return function(s, v) s.shown = v and true or false end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "HasFocus" then return function() return false end end
        if k == "GetHeight" or k == "GetWidth" or k == "GetStringHeight" then return function() return 600 end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        return function(s) return s end
    end })
end
function T.test_pages_build_every_tab()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent = newFrame()
    _G.TorporSimGuildData = { meta = { build = "x" }, favor = {
        crates = { { id = 248682, n = "Waylaid Crate: Apprentice Herbs", tier = "Apprentice", kind = "Herbs", favor = 5, bundles = { { id = 2447, n = 20 } } } },
        recipes = { { prof = "Alchemy", ri = 250381, i = 250345, n = "Elixir of Lesser Spirit", req = 65 } },
        turnin = { { npc = 256390, n = "Marcy Baker", zone = "Redridge Mountains", x = 9.71, y = 70.86, side = "Alliance" } },
        writs = { { id = 264011, q = 94004, ask = 2589, askN = "Linen Cloth", rep = 75, tier = "Journeyman" } },
        books = { { id = 209847, n = "Arcanic Systems Manual", set = 1, lvl = 20, q = 78145, spawns = { { zone = "The Barrens", x = 56.3, y = 8.8, sub = "The Sludge Fen" } } },
            { id = 215824, n = "Nowhere Book", set = 4, lvl = 60, spawns = {} } } } }
    local ns = Mock.load("Json", "UI", "Panels", "AH", "Market", "GuildData", "Favor", "Books")
    local pg = assert(ns.Favor.Build(newFrame()))
    for _, t in ipairs({ "overview", "calc", "writs" }) do
        pg.S.tab = t; pg:Refresh()
        assert(not rawget(pg, "err"), t .. ": " .. tostring(rawget(pg, "err")))
    end
    pg.S.tab = "overview"; pg.S.prof = "Alchemy"; pg:Refresh()
    eq(#pg.S.rows, 1, "the Alchemy Favor recipe"); eq(pg.S.rows[1].req, 65)
    pg.S.tab = "writs"; pg.S.group = "tier"; pg:Refresh()
    eq(pg.S.rows[1].head, true); eq(pg.S.rows[2].id, 264011)
    local bp = assert(ns.Books.Build(newFrame())); bp:Refresh()
    assert(not rawget(bp, "err"), tostring(rawget(bp, "err")))
    _G.CreateFrame, _G.UIParent, _G.TorporSimGuildData = nil, nil, nil
end

return T
