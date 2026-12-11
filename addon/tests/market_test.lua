-- Market.lua, AuctionTools.lua, Craft.lua: series maths, merge with own scans, tooltip text, chart mapping, post/undercut/deal rules,
-- ledger parsing, crafting profit, skill-up planner, order cards and status steps, the "market" update kind.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local DAY = 86400
local NOW = 1765000000
local function setup()
    Mock.reset()
    _G.time = function() return NOW end
    _G.InCombatLockdown = function() return false end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetItemInfo = nil
    _G.GetItemCount = nil
    return Mock.load("Json", "AH", "Market", "AuctionTools", "Craft")
end
local today = math.floor(NOW / DAY)
-- items by chunk: pts = {{day, median}} -> 30-day list ending on `e` (zero = no data)
local function site(ns, pts, id)
    local p, e = {}, today
    for i = 1, 30 do p[i] = 0 end
    for _, x in ipairs(pts) do p[30 - (today - x[1])] = x[3] end
    assert(ns.Market.Ingest("mkt1", { e = os.date("!%Y-%m-%d", today * DAY), items = { { i = id or 7, p = p, c7 = 5 } } }, NOW))
end

function T.test_ingest_caps_and_shapes()
    local ns = setup()
    assert(not ns.Market.Ingest("market", "x") and not ns.Market.Ingest("market", {}) and not ns.Market.Ingest("mkt1", { e = "2026-01-01" }), "nothing usable")
    assert(ns.Market.DayOf("1970-01-02") == 1 and ns.Market.DayOf("2000-03-01") == 11017, "date maths")
    assert(ns.Market.DayOf(os.date("!%Y-%m-%d", today * DAY)) == today)
    assert(ns.Market.Ingest("market", { e = "2026-12-08", idx = { s = { 100, 101 }, c7 = 3 }, cats = { { c = "Cloth", s = { 5, 6 }, c7 = -2 } },
        up7 = { { i = 7, p = 100, c = 20, s = { 1, 2, 3 } } }, dn7 = {} }, NOW))
    local m = ns.Market.Site()
    assert(#m.index.s == 2 and m.cats[1].name == "Cloth" and m.cats[1].c7 == -2 and m.up[1].pct == 20)
    assert(ns.Market.Ingest("mkt2", { e = "2026-12-08", items = { { i = 9, p = { 1, 2, 3 }, c7 = 1 } } }, NOW))
    assert(#ns.Market.Series(9, true) == 3 and #ns.Market.Series(7) == 3, "mover without chunk keeps its spark")
end

function T.test_a_chunk_replaces_what_that_chunk_sent_before()
    local ns = setup()
    local e = os.date("!%Y-%m-%d", today * DAY)
    assert(ns.Market.Ingest("mkt1", { e = e, items = { { i = 1, p = { 1, 2, 3 } } } }, NOW))
    assert(ns.Market.Ingest("mkt2", { e = e, items = { { i = 2, p = { 1, 2, 3 } }, { i = 3, p = { 1, 2, 3 } } } }, NOW))
    assert(ns.Market.Ingest("mkt2", { e = e, items = { { i = 3, p = { 4 } } } }, NOW))
    local function n(id) return #ns.Market.Series(id, true) end
    assert(n(1) == 3 and n(2) == 0 and n(3) == 1, "only that chunk's items are replaced")
end

-- n of the market summary = the chunks the site sent: chunks above it are hidden, whatever came first; they are kept, because the site sends one
-- again unchanged (same ts: Updates.lua takes it as old) when n grows back. n = 0 (no scans on the site) hides them all.
function T.test_chunks_above_the_summary_n_are_hidden_in_either_order()
    local e = os.date("!%Y-%m-%d", today * DAY)
    local msgs = { market = { e = e, n = 1, idx = { s = { 1, 2 } } }, mkt1 = { e = e, items = { { i = 1, p = { 5 } } } }, mkt2 = { e = e, items = { { i = 2, p = { 6 } } } } }
    local function run(order)
        local ns = setup()
        for _, k in ipairs(order) do assert(ns.Market.Ingest(k, msgs[k], NOW), k) end
        return #ns.Market.Series(1, true) .. "," .. #ns.Market.Series(2, true), ns
    end
    local a = run({ "market", "mkt1", "mkt2" })
    assert(a == "1,0" and run({ "mkt2", "mkt1", "market" }) == a and run({ "mkt1", "market", "mkt2" }) == a, a)
    local _, ns = run({ "market", "mkt1", "mkt2" })
    assert(ns.Market.Ingest("market", { e = e, n = 2, idx = { s = { 1 } } }, NOW) and #ns.Market.Series(2, true) == 1, "n grows back: chunk 2 shows again")
    assert(ns.Market.Ingest("market", { e = e, n = 0 }, NOW), "n = 0 alone is a usable update")
    assert(#ns.Market.Series(1, true) == 0 and not ns.Market.Site().index, "n = 0: no chunk and no index")
end

function T.test_items_kept_by_id_before_whole_chunks_are_dropped()
    local ns = setup()
    _G.TorporSimDB = { market = { items = { [5] = { p = { 1, 2, 3 }, e = today, k = 1 } }, cats = {}, up = {}, down = {} } } -- a 4.18 dev build's layout
    assert(ns.Market.Ingest("mkt3", { e = os.date("!%Y-%m-%d", today * DAY), items = { { i = 6, p = { 1, 2, 3 } } } }, NOW))
    assert(ns.Market.Site().items == nil and #ns.Market.Series(5, true) == 0 and #ns.Market.Series(6, true) == 3)
end

function T.test_stats_change_and_averages()
    local ns = setup()
    local ser = {}
    for i = 0, 9 do ser[#ser + 1] = { today - 9 + i, 100, 100 + i * 10, 10 - i } end -- 100 .. 190
    local st = ns.Market.Stats(ser)
    assert(st.last == 190 and st.d == today)
    assert(math.abs(st.change7 - (190 - 120) / 120 * 100) < 1e-9, st.change7) -- 7 days earlier = 120
    assert(st.ma7 == (130 + 140 + 150 + 160 + 170 + 180 + 190) / 7)
    assert(st.low30 == 100 and st.high30 == 190)
    assert(st.qtyChange == (1 - 8) / 8 * 100, st.qtyChange)
    assert(ns.Market.Stats({}) == nil)
    assert(ns.Market.Stats({ { today, 5, 5, 1 } }).change7 == nil, "one point: no trend")
end

function T.test_merge_own_scan_wins_for_its_day()
    local ns = setup()
    site(ns, { { today - 2, 100, 100, 1 }, { today - 1, 100, 110, 1 }, { today, 100, 120, 1 } })
    ns.AH.Save({ [7] = { min = 90, median = 500, qty = 4 } }, NOW)
    local s = ns.Market.Series(7)
    assert(#s == 3 and s[3][3] == 500 and s[3][4] == 4 and s[1][3] == 100, "own wins today, site keeps the rest")
    assert(ns.Market.Series(7, true)[3][3] == 120)
    assert(ns.Market.Price(7) == 500)
    ns.AH.Save({ [8] = { min = 5, median = 6, qty = 1 } }, NOW)
    assert(#ns.Market.Series(8) == 1, "own history alone")
end

function T.test_map_points_and_nearest()
    local ns = setup()
    local pts, lo, hi = ns.Market.Map({ { 10, 1, 100, 0 }, { 11, 1, 200, 5 }, { 12, 1, 150, 10 } }, 100, 50, 10)
    assert(lo == 100 and hi == 200 and #pts == 3)
    assert(pts[1].x == 0 and pts[3].x == 100 and pts[2].x == 50)
    assert(pts[1].y == 1 and pts[2].y == 49, pts[2].y) -- 1px padding
    assert(pts[3].bar == 10 and pts[2].bar == 5)
    assert(ns.Market.Nearest(pts, 60).d == 11 and ns.Market.Nearest(pts, 95).d == 12)
    local one = ns.Market.Map({ { 10, 1, 100, 0 } }, 100, 50, 0)
    assert(one[1].x == 50 and one[1].y > 0 and one[1].y < 50, "one point sits in the middle")
end

function T.test_tooltip_lines_and_hints()
    local ns = setup()
    local ser = {}
    for i = 0, 9 do ser[#ser + 1] = { today - 9 + i, 100, 100 + i * 10, 10 - i } end
    local pts = {}
    for _, p in ipairs(ser) do pts[#pts + 1] = p end
    site(ns, pts)
    local l = ns.Market.TipLines(7, false)
    assert(#l == 1 and l[1]:find("58%% %(7d%)") and l[1]:find("market_up"), l[1]) -- +58.3%
    local l2 = ns.Market.TipLines(7, true)
    assert(#l2 >= 2 and l2[2]:find("30%-day average"), table.concat(l2, "|"))
    assert(#ns.Market.TipLines(99, true) == 0)
    assert(ns.Market.Trend(-8):find("market_down") and ns.Market.Trend(-8):find(" 8%% %(7d%)"))
    assert(ns.Market.Trend(0.2):find("market_flat") and not ns.Market.Trend(0.2):find("market_up"))
    assert(ns.Market.TipLines(7, false)[1]:find("Media\\market_up", 1, true))
    assert(ns.Market.Hint("Silk Cloth", 82, 100) == "Silk Cloth is 18% under its 30-day average: cheap to buy")
    assert(ns.Market.Hint("X", 120, 100):find("20%% over") and ns.Market.Hint("X", 100, 100) == nil)
    assert(ns.Market.Seller(30) == "slow seller" and ns.Market.Seller(0) == nil)
    local c = ns.Market.Coin(123456)
    assert(ns.Market.Plain(c) == "12g 34s" and not c:find("|T", 1, true) and ns.Market.Plain(ns.Market.Coin(5)) == "5c", c)
end

function T.test_market_update_kind_through_updates()
    local ns = Mock.load("Json", "Market", "Updates")
    assert(ns.Updates.KINDS.market)
end

-- the Post button and the Suggested line take the shared PriceRule (the old minimum rule is gone)
function T.test_post_plan_is_price_rule()
    local ns = setup()
    eq = eq or function(a, b) assert(a == b, tostring(a) .. " ~= " .. tostring(b)) end
    eq(ns.AuctionTools.Plan(5), nil, "no PriceRule loaded: no price")
    ns.PriceRule = { Suggest = function(id, ah) return 198, { id = id, ah = ah } end, Reason = function(s) return "avg 7d 1s 98c for " .. s.id end }
    local plan = ns.AuctionTools.Plan(5, "Alliance")
    eq(plan.price, 198); eq(plan.reason, "avg 7d 1s 98c for 5")
    eq(ns.AuctionTools.PostPlan, nil, "the minimum rule is folded away")
    ns.PriceRule = nil
end

function T.test_undercut_deal_vendor_profit()
    local ns = setup()
    local A = ns.AuctionTools
    local u = A.Undercut({ { id = 1, unit = 100, ref = "a" }, { id = 2, unit = 50, ref = "b" }, { id = 3, unit = 10, ref = "c" } }, { [1] = 90, [2] = 50 })
    assert(#u == 1 and u[1].ref == "a" and u[1].newPrice == 89)
    assert(A.IsDeal(69, 100) and A.IsDeal(70, 100) and not A.IsDeal(71, 100) and not A.IsDeal(5, nil) and A.IsDeal(40, 100, 50))
    assert(A.VendorBetter(100, 100) and not A.VendorBetter(90, 100) and not A.VendorBetter(nil, 5))
    local p, cost, partial = A.Profit(1000, { { 100, 2 }, { 50, 1 } })
    assert(p == 950 - 250 and cost == 250 and not partial)
    assert(select(3, A.Profit(1000, { { nil, 1 } })) == true)
end

function T.test_ledger_parse_dedupe_daily_totals()
    local ns = setup()
    local A = ns.AuctionTools
    local k, n = A.ParseSubject("Auction successful: Silk Cloth")
    assert(k == "sold" and n == "Silk Cloth")
    assert(A.ParseSubject("Auction won: Iron Bar") == "bought" and A.ParseSubject("Auction expired: X") == "expired" and A.ParseSubject("Outbid on Y") == "outbid")
    assert(A.ParseSubject("Hello") == nil)
    assert(A.Record("sold", "Silk Cloth", 1000, NOW, "k1") and not A.Record("sold", "Silk Cloth", 1000, NOW, "k1"), "same mail twice counts once")
    A.Record("bought", "Iron Bar", 300, NOW - DAY, "k2")
    A.Record("sold", "Silk Cloth", 500, NOW - DAY, "k3")
    A.Record("expired", "Linen", 0, NOW, "k4")
    local rows = _G.TorporSimDB.ledger.rows
    local by, net = A.Totals(rows)
    assert(net == 1000 - 300 + 500 and by["Silk Cloth"].sold == 1500 and by["Iron Bar"].bought == 300 and by.Linen.expired == 1)
    local d = A.Daily(rows, 3)
    assert(#d == 3 and d[3][2] == 1000 and d[2][2] == 200 and d[1][2] == 0 and d[3][1] == today)
end

function T.test_ledger_scans_mail()
    local ns = setup()
    _G.GetInboxNumItems = function() return 2 end
    _G.GetInboxHeaderInfo = function(i)
        if i == 1 then return nil, nil, "Auction House", "Auction successful: Silk Cloth", 4000, 0, 20 end
        return nil, nil, "Auction House", "Auction won: Iron Bar", 0, 0, 20
    end
    _G.GetInboxInvoiceInfo = function() return "buyer", "Iron Bar", "Me", 700, 700, 0, 0 end
    ns.AuctionTools.ScanMail(); ns.AuctionTools.ScanMail()
    local rows = _G.TorporSimDB.ledger.rows
    assert(#rows == 2 and rows[1].c == 4000 and rows[2].kind == "bought" and rows[2].c == 700)
    _G.GetInboxNumItems, _G.GetInboxHeaderInfo, _G.GetInboxInvoiceInfo = nil, nil, nil
end

function T.test_craft_profit_hint_and_plan()
    local ns = setup()
    local C = ns.Craft
    local r = { sell = 1000, made = 2, mats = { { 300, 2 }, { 100, 1 } } }
    local p, cost = C.Profit(r)
    assert(cost == 700 and p == 1900 - 700 and C.MatsHint(r) == "Craft it")
    assert(C.MatsHint({ sell = 100, made = 1, mats = { { 300, 1 } } }) == "Sell the mats instead")
    assert(C.MatsHint({ sell = 100, made = 1, mats = { { nil, 1 } } }) == nil and C.MatsHint({ mats = {} }) == nil)
    local rows = { { name = "A", diff = "optimal", cost = 100 }, { name = "B", diff = "medium", cost = 60 }, { name = "C", diff = "easy", cost = 10 },
        { name = "D", diff = "trivial", cost = 1 }, { name = "E", diff = "optimal", cost = 90, grey = 120 } }
    local pl = C.Plan(rows, 100, 140, 5)
    -- cost per point: A 100, B 80, C 40, E 90 (D never): C first (grey = target -> covers all 40 points: 160 crafts)
    assert(pl.next[1] == "C" and pl.next[2] == "B" and pl.next[3] == "E" and pl.next[4] == "A" and #pl.next == 4, table.concat(pl.next, ","))
    assert(#pl.steps == 1 and pl.steps[1].crafts == 160 and pl.steps[1].cost == 1600 and pl.total == 1600 and pl.reach == 140)
    local pl2 = C.Plan({ { name = "E", diff = "optimal", cost = 90, grey = 120 }, { name = "A", diff = "optimal", cost = 100 } }, 100, 140)
    assert(#pl2.steps == 2 and pl2.steps[1].points == 20 and pl2.steps[2].points == 20 and pl2.total == 20 * 90 + 20 * 100)
    assert(C.Plan(rows, 150, 140).total == 0)
end

function T.test_order_steps_and_cards()
    local ns = setup()
    local C = ns.Craft
    assert(C.Step("open", "claim") == "claimed" and C.Step(nil, "claim") == "claimed" and C.Step("claimed", "unclaim") == "open")
    assert(C.Step("claimed", "crafted") == "crafted" and C.Step("crafted", "mailed") == "mailed" and C.Step("mailed", "done") == "done")
    assert(C.Step("open", "crafted") == nil and C.Step("crafted", "unclaim") == nil and C.Step("done", "claim") == nil)
    local orders = {
        o1 = { recipient = "Ann", at = NOW - 3600, lines = { { itemId = 1, qty = 5, paidQty = 0, maxCopperEach = 100 }, { itemId = 2, qty = 2, paidQty = 2 } } },
        o2 = { recipient = "Bob", lines = { { itemId = 3, qty = 1, paidQty = 0, maxCopperEach = 0 } } },
        o3 = { recipient = "Cy", lines = { { itemId = 4, qty = 4, paidQty = 0, maxCopperEach = 50 } } },
    }
    local known = function(id) return id == 3 or id == 4 end
    local cards = C.Cards(orders, known, function(id) return id == 3 and 999 or nil end, { ["o3#4"] = { state = "claimed" } }, NOW)
    assert(#cards == 3, "paid line left out")
    assert(cards[1].sk == "o3#4" and cards[2].sk == "o2#3" and cards[3].sk == "o1#1", cards[1].sk .. cards[2].sk .. cards[3].sk) -- craftable first, claimed before open
    assert(cards[2].each == 999 and cards[3].age == 3600 and cards[1].tip == 50)
end
return T
