-- Ledger: money attribution per context, own-character mail left out, day rollups, mailbox visits and the best haul, the popup's
-- count-up (exact end, the sound once after it), FIFO provenance (looted, bought, crafted), profit by method, bought, by item.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local DAY, H = 86400, 3600
local NOW = os.time({ year = 2026, month = 12, day = 9, hour = 15 })

local function setup()
    Mock.reset()
    _G.time = function() return NOW end
    _G.GetItemInfo = function() return nil end
    _G.TorporSimDB = { chars = { ["Alt-Realm"] = {} } }
    local ns = Mock.load("Json", "AH", "PriceHistory", "Ledger")
    return ns, ns.Ledger
end

function T.test_money_attribution_per_context()
    local _, G = setup()
    local A = G.Attribute
    assert(A(500, { merchant = true }, NOW) == "vendor" and A(-500, { merchant = true }, NOW) == "vendorbuy")
    assert(A(-900, { merchant = true, repair = NOW - 1 }, NOW) == "repair" and A(-900, { merchant = true, repair = NOW - 60 }, NOW) == "vendorbuy")
    assert(A(300, { quest = NOW }, NOW) == "quest" and A(12, { loot = NOW - 1 }, NOW) == "loot" and A(12, { loot = NOW - 30 }, NOW) == "otherIn")
    assert(A(100, { trade = true }, NOW) == "trade" and A(-80, { taxi = true }, NOW) == "flight" and A(-1000, { trainer = true }, NOW) == "training")
    assert(A(-60, { ah = true, post = NOW }, NOW) == "deposit" and A(-5000, { ah = true }, NOW) == "ahbuy")
    assert(A(-30, { mailbox = true }, NOW) == "postage" and A(-30, {}, NOW) == "otherOut" and A(0, {}, NOW) == nil)
    -- mail money: matched by amount, auction sale vs other
    local ctx = { mailbox = true, mailQ = { { money = 700, kind = "mail" }, { money = 1900, kind = "auction", sale = { name = "Linen" } } } }
    local cat, m = A(1900, ctx, NOW)
    assert(cat == "auction" and m.sale.name == "Linen" and #ctx.mailQ == 1)
    assert(A(700, ctx, NOW) == "mail")
end

function T.test_own_character_mail_is_not_income_or_spending()
    local _, G = setup()
    assert(G.IsOwn("Alt") and G.IsOwn("Alt-Realm") and not G.IsOwn("Bob"))
    local ctx = { mailbox = true, mailQ = { { money = 5000, kind = "own" } } }
    assert(G.Attribute(5000, ctx, NOW) == "own")
    assert(G.Attribute(-5030, { mailbox = true, sendOwn = NOW }, NOW) == "own")
    G.Record("own", 5000, NOW)
    assert(#G.DB().ev == 0, "nothing recorded")
    -- through the client: a mail from Alt, taken in the mailbox
    _G.GetInboxHeaderInfo = function() return nil, nil, "Alt", "gold", 5000 end
    _G.GetInboxInvoiceInfo = function() return nil end
    local money = 10000
    _G.GetMoney = function() return money end
    G.OnEvent("PLAYER_ENTERING_WORLD"); G.OnEvent("MAIL_SHOW")
    G.MailTake(1); money = 15000; G.OnMoney(NOW)
    local t = G.Totals(0, NOW, nil)
    assert(t.inSum == 0 and t.outSum == 0, "own gold moves nothing")
end

function T.test_day_rollups_and_raw_window()
    local _, G = setup()
    G.Record("vendor", 100, NOW - 20 * DAY, "Me-Realm")
    G.Record("vendor", 50, NOW - DAY, "Me-Realm")
    G.Record("repair", 30, NOW - DAY + 60, "Me-Realm")
    G.Record("loot", 7, NOW, "Alt-Realm")
    local l = G.DB()
    assert(#l.ev == 3, "raw events: the last 14 days")
    assert(l.days["Me-Realm"][G.Day(NOW - 20 * DAY)].vendor == 100, "days kept forever")
    local all = G.Totals(0, NOW)
    assert(all.inSum == 157 and all.outSum == 30 and all.net == 127 and all["in"].vendor == 150)
    local me = G.Totals(G.Bounds("7d", NOW), NOW, "Me-Realm")
    assert(me.inSum == 50 and me.outSum == 30 and #me.days == 1 and me.perDay[G.Day(NOW - DAY)].repair == 30)
    local today = G.Totals(G.Bounds("today", NOW), NOW)
    assert(today.inSum == 7)
    local s = G.Totals(NOW - 2 * DAY, NOW, nil, true)
    assert(s.inSum == 57, "session: raw events")
    G.Balance(1000, NOW - 2 * DAY, "Me-Realm"); G.Balance(400, NOW, "Me-Realm"); G.Balance(50, NOW - DAY, "Alt-Realm")
    local line = G.GoldLine(NOW - 2 * DAY, NOW)
    assert(#line == 3 and line[1].v == 1000 and line[2].v == 1050 and line[3].v == 450, line[3] and line[3].v)
end

function T.test_visits_and_best_haul()
    local _, G = setup()
    G.VisitStart(NOW - DAY, "Me-Realm")
    G.VisitMoney("auction", 23563, { name = "Sword", q = 1 }); G.VisitMoney("auction", 500, { name = "Linen", q = 20 }); G.VisitMoney("mail", 100)
    G.visit.read = 3
    local v1 = G.VisitEnd()
    assert(v1.total == 24163 and v1.src.auction == 24063 and #v1.sales == 2 and G.Best(v1).name == "Sword")
    G.VisitStart(NOW, "Me-Realm"); G.VisitMoney("auction", 900, { name = "Linen", q = 30 }); G.VisitEnd()
    G.VisitStart(NOW); assert(G.VisitEnd() == nil, "an empty visit is not kept")
    local rows, f = G.Visits(0, NOW)
    assert(#rows == 2 and rows[1].t == NOW and rows[2].isBest and not rows[1].isBest and f.total == 25063 and f.best == v1)
end

function T.test_count_up_exact_end_and_one_sound()
    local _, G = setup()
    assert(G.CountUp(44671, 0) == 0 and G.CountUp(44671, 1.5) == 44671 and G.CountUp(44671, 9) == 44671)
    local mid = G.CountUp(44671, 0.75)
    assert(mid > 44671 / 2 and mid < 44671, "ease-out: past half at half time")
    local played = 0
    _G.PlaySound = function(id) assert(id == 120); played = played + 1 end
    local c = G.Counter(44671, 1.5, G.Ding)
    local last
    for _ = 1, 10 do last = c.Tick(0.1); assert(played == 0, "no sound while counting") end
    for _ = 1, 10 do last = c.Tick(0.1) end
    assert(last == 44671 and played == 1, "exact total, one ding")
    G.DB().opt.sound = false
    local c2 = G.Counter(5, 1, G.Ding); c2.Tick(2)
    assert(played == 1, "sound off")
end

function T.test_fifo_provenance_and_profit_by_method()
    local ns, G = setup()
    G.LootLine("You receive loot: |cffffffff|Hitem:2589::::|h[Linen Cloth]|h|rx5.") -- 5 looted
    G.Bought({ id = 2589, name = "Linen Cloth", q = 10, paid = 300, at = NOW - H })    -- 10 bought at 30 each
    G.craftCost = function(id) assert(id == 2589); return 12, "Tailoring" end
    G.LootLine("You create: |cffffffff|Hitem:2589::::|h[Linen Cloth]|h|rx4.")       -- 4 crafted at 12
    local a = G.Take(2589, 5)
    assert(a.m == "farmed" and a.cost == 0)
    local b = G.Take(2589, 12) -- 10 bought + 2 crafted
    assert(b.m == "flipped" and b.cost == 300 + 24)
    local c = G.Take(2589, 3) -- 2 crafted + 1 unknown
    assert(c.m == "crafted" and c.prof == "Tailoring" and c.cost == nil, "a unit with no lot: cost unknown")
    -- sales through PriceHistory pick their method; vendor sales are Vendored
    G.AddLot(7, "loot", 2, 0); G.AddLot(8, "crafted", 1, 400, "Leatherworking")
    local P = ns.PriceHistory
    P.Outcome({ k = "sold", id = 7, q = 2, u = 100, at = NOW - 60, money = 190 })
    P.Outcome({ k = "sold", id = 8, q = 1, u = 1000, at = NOW - 50, money = 950 })
    P.Outcome({ k = "sold", id = 9, q = 1, u = 50, at = NOW - 40 })
    G.VendorSale(10, 3, 75, NOW - 30)
    local groups, tot = G.ByMethod(G.Sales(0, NOW))
    assert(groups[1].label == "Leatherworking" and groups[1].profit == 550, groups[1].label)
    local by = {}
    for _, g in ipairs(groups) do by[g.key] = g end
    assert(by.farmed.profit == 190 and by.vendored["in"] == 75 and by.other["in"] == 48)
    assert(tot.noCost == 2 and tot.n == 4 and tot["in"] == 190 + 950 + 48 + 75 and tot.profit == tot["in"] - 400)
    local im = G.ItemByMethod(8, 0, NOW)
    assert(im.crafted.n == 1 and im.crafted["in"] == 950)
end

function T.test_bought_and_by_item()
    local _, G = setup()
    G.Bought({ id = 1, name = "Copper Ore", q = 20, paid = 2000, at = NOW - 3 * DAY, c = "Me-Realm" })
    G.Bought({ id = 1, name = "Copper Ore", q = 10, paid = 900, at = NOW - DAY, c = "Me-Realm" })
    G.Bought({ id = 2, name = "Tin Ore", q = 5, paid = 1000, at = NOW - DAY, c = "Alt-Realm" })
    local rows, s = G.BoughtRows(0, NOW)
    assert(#rows == 3 and s.spent == 3900 and s.items == 35 and s.buys == 3 and s.most.name == "Copper Ore" and s.most.q == 30)
    assert(rows[1].t == NOW - DAY and rows[3].each == 100)
    assert(#G.BoughtRows(0, NOW, "Alt-Realm") == 1 and #G.BoughtRows(0, NOW, nil, "tin") == 1)
    local items = G.ByItem({ { id = 1, q = 2, net = 100, t = 5 }, { id = 2, q = 1, net = 500, t = 6 }, { id = 1, q = 3, net = 450, t = 9 } })
    assert(items[1].id == 1 and items[1]["in"] == 550 and items[1].sold == 5 and items[1].sales == 2 and items[1].each == 110 and items[1].last == 9 and items[1].rank == 1)
    assert(items[2].rank == 2 and items[2].id == 2)
end

function T.test_everything_panel()
    local ns, G = setup()
    local P = ns.PriceHistory
    P.Outcome({ k = "sold", id = 1, q = 2, u = 100, at = NOW - 60, money = 190 })
    P.Outcome({ k = "sold", id = 2, q = 1, u = 1000, at = NOW - 50 })
    P.Outcome({ k = "expired", id = 3, at = NOW - 40 })
    local e = G.Everything(0, NOW)
    assert(e.sold == 3 and e.expired == 1 and e.takenIn == 190 + 950 and e.cut == 10 + 50 and e.items == 2 and math.abs(e.pct - 2 / 3) < 1e-9)
end

return T
