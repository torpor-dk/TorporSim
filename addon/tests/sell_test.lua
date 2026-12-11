-- Sell.lua + PriceRule.lua with a fake client: exclusions (own class reagents only, vendor food, soulbound, wanted), the net maths
-- (cut, deposit, vendor-better), the wait threshold, the price rule (low / high / no listings / My price / window), totals, and
-- List Next (order, skipping, the count going down, failures).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local DAY = 86400
local NOW = 100 * DAY
local function load()
    Mock.reset()
    _G.time = function() return NOW end
    local cf = _G.CreateFrame
    _G.CreateFrame = nil -- other suites leave a fake frame behind; the rules here need none (and later suites get theirs back)
    local ns = Mock.load("Settings", "AH", "Market", "PriceRule", "AuctionTools", "Shop", "Sell")
    _G.CreateFrame = cf
    return ns.Sell, ns.PriceRule, ns
end

function T.test_exclusions()
    local S = load()
    local ctx = { class = "shaman", keep = { [2] = true }, skip = { [3] = true }, vendorSeen = { [4] = 25 }, wanted = function(id) return id == 5 end }
    eq(S.Classify({ id = 17030 }, ctx), "kept", "Ankh: own class reagent")
    eq(S.Classify({ id = 17033 }, ctx), nil, "Symbol of Divinity: a paladin's, sellable for a shaman")
    eq(S.Classify({ id = 17033 }, { class = "paladin" }), "kept")
    eq(S.Classify({ id = 17021 }, ctx), nil, "druid berries are not a shaman's")
    eq(S.Classify({ id = 1645, name = "Moonberry Juice" }, ctx), "notnow", "vendor drink flagged, not hidden")
    eq(S.Classify({ id = 4, food = true }, ctx), "notnow", "food a merchant sells")
    eq(S.Classify({ id = 4 }, ctx), nil, "merchant item that is not food")
    eq(S.Classify({ id = 99, name = "Conjured Mana Biscuit" }, ctx), "notnow")
    eq(S.Classify({ id = 1, bound = true }, ctx), "hide", "soulbound")
    eq(S.Classify({ id = 1, quest = true }, ctx), "hide", "quest item")
    eq(S.Classify({ id = 6948 }, ctx), "hide", "hearthstone")
    eq(S.Classify({ id = 5 }, ctx), "kept", "wanted / BiS")
    eq(S.Classify({ id = 2 }, ctx), "kept", "player Keep")
    eq(S.Classify({ id = 3 }, ctx), "notnow", "player x")
    eq(S.Classify({ id = 7 }, ctx), nil)
end

function T.test_net_maths_and_vendor_better()
    local S = load()
    local r = S.Row({ id = 1, qty = 6, vendor = 10 }, { price = 1940, avg = 1900, lowest = 1941 }, { cut = 0.05, depUnit = 15 })
    eq(r.gross, 11640); eq(r.cutC, 582, "5% cut"); eq(r.deposit, 90, "6 x 15c"); eq(r.net, 11640 - 582 - 90); eq(r.vendorBetter, false)
    eq(r.value, r.net)
    local v = S.Row({ id = 2, qty = 2, vendor = 100 }, { price = 100, avg = 100, lowest = 101 }, { cut = 0.05, depUnit = 10 })
    eq(v.net, 200 - 10 - 20); eq(v.vendorBetter, true, "vendor 200 > net 170"); eq(v.value, 200)
    local n = S.Row({ id = 3, qty = 1, vendor = 5 }, {}, {})
    eq(n.price, nil); eq(n.vendorBetter, true, "no AH price: vendor")
    eq(S.EstDeposit(100, 2, 2, "Alliance"), 60, "24h faction: 15% x2"); eq(S.EstDeposit(100, 1, 1, "Neutral"), 75)
    eq(S.MathText(r):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""), "6 @ 19s 40c = 1g 16s 40c")
end

function T.test_wait_threshold()
    local S = load()
    eq(S.Row({ id = 1, qty = 1 }, { price = 280, avg = 280, lowest = 234 }, {}).state, "waiting", "16% under at 15%")
    eq(S.Row({ id = 1, qty = 1 }, { price = 280, avg = 280, lowest = 240 }, {}).state, "ready", "14% under")
    eq(S.Row({ id = 1, qty = 1 }, { price = 280, avg = 280, lowest = 240 }, { waitPct = 10 }).state, "waiting", "configurable")
    eq(S.Row({ id = 1, qty = 1 }, { price = 500, avg = 280, lowest = 100, why = "my" }, {}).state, "ready", "My price never waits")
    local r = S.Row({ id = 1, qty = 1 }, { price = 280, avg = 280, lowest = 234 }, {})
    eq(S.WaitText(r, function(c) return c .. "c" end), "John says wait · usually 280c, now 234c")
    assert(r.trend < -0.15)
end

function T.test_price_rule()
    local _, R, ns = load()
    eq(R.Rule(198, 184), 198, "low: post at the average"); eq(select(2, R.Rule(198, 184)), "avg")
    eq(R.Rule(198, 250), 249, "high: lowest - 1c"); eq(select(2, R.Rule(198, 250)), "lowest")
    eq(R.Rule(198, 199), 198, "never under the average")
    eq(R.Rule(198, nil, 210), 210, "no listings: max(avg, mv)"); eq(R.Rule(198, nil, 150), 198)
    eq(R.Rule(nil, 300), 299, "no average"); eq(R.Rule(nil, nil, nil), nil)
    eq(R.Rule(198, 250, nil, 500), 500, "My price wins")
    -- the window over our scan history (points {at, min, median, qty, mv}), per AH
    _G.TorporSimDB = { ah = { ["Realm-Alliance"] = { realm = "Realm", faction = "Alliance", ah = "Alliance", at = NOW,
        items = { [10] = { min = 184, median = 200, mv = 190 } },
        hist = { [10] = { { NOW - 10 * DAY, 300, 300, 1, 300 }, { NOW - 3 * DAY, 200, 200, 1, 200 }, { NOW - 3600, 184, 200, 1, 196 } } } } } }
    ns.AH.open = false
    local p, s = R.Suggest(10, "Alliance")
    eq(s.avg, 198, "7d: 200 and 196"); eq(p, 198, "lowest 184 under it: the average"); eq(s.days, 7)
    ns.Settings.Set("priceWindow", 14); p, s = R.Suggest(10, "Alliance"); eq(s.avg, 232, "14d takes the 300 too"); eq(p, 232)
    ns.Settings.Set("priceWindow", 1); p, s = R.Suggest(10, "Alliance"); eq(s.avg, 196, "24h: the newest only")
    ns.Settings.Set("priceWindow", 5); eq(R.Window(), 7, "only 1/7/14")
    R.SetMy(10, 999); p, s = R.Suggest(10, "Alliance"); eq(p, 999); eq(s.why, "my")
    assert(R.Reason(s):find("My price"))
    R.SetMy(10, nil); p, s = R.Suggest(10, "Alliance")
    eq(R.Reason(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""), "avg 7d 1s 98c, lowest 1s 84c -> posting at 1s 98c")
end

function T.test_totals()
    local S = load()
    local a = S.Row({ id = 1, qty = 2, vendor = 1 }, { price = 1000, avg = 1000, lowest = 1001 }, { cut = 0.05, depUnit = 10 }) -- net 2000-100-20
    local b = S.Row({ id = 2, qty = 1, vendor = 500 }, { price = 100, avg = 100, lowest = 101 }, { cut = 0.05 })               -- vendor better
    local w = S.Row({ id = 3, qty = 1 }, { price = 400, avg = 400, lowest = 100 }, { cut = 0.05 })                            -- waiting
    local k = S.Row({ id = 4, qty = 1 }, { price = 400, avg = 400, lowest = 401 }, {}); k.kind = "kept"
    local f = S.Row({ id = 5, qty = 1 }, { price = 400, avg = 400, lowest = 401 }, {}); f.kind = "notnow"
    local t = S.Totals({ a, b, w, k, f }, false)
    eq(t.revenue, 2000 + 500); eq(t.profit, 1880 + 500); eq(t.deposit, 20)
    eq(t.ready, 1, "vendor-better, waiting, kept are not ready"); eq(t.waiting, 1); eq(t.kept, 1); eq(t.notnow, 1)
    local t2 = S.Totals({ a, b, w }, true)
    eq(t2.revenue, 2900, "shown waiting counts"); eq(t2.ready, 1, "waiting without Sell anyway is not listable")
    w.anyway = true; eq(S.Totals({ a, b, w }, true).ready, 2)
end

function T.test_list_next_order_skip_count_failure()
    local S = load()
    local function row(id, o) local r = S.Row({ id = id, qty = 1 }, { price = 100, avg = 100, lowest = o.low or 101 }, { depUnit = o.dep or 5 }); r.kind, r.bank = o.kind, o.bank; return r end
    local rows = { row(1, {}), row(2, { kind = "kept" }), row(3, { low = 10 }), row(4, { bank = true }), row(5, {}), row(6, { dep = 500 }) }
    local posted, q = {}, {}
    local env = { money = 100, post = function(r) posted[#posted + 1] = r.id; return 1 end }
    eq(S.Left(rows, false), 3, "1, 5, 6 (kept, waiting, bank skipped)")
    S.ListRow(q, S.Next(rows, false), env); eq(posted[1], 1); eq(S.Left(rows, false), 2, "in flight is not left")
    S.OnResult(q, true); eq(rows[1].done, "ok", "Listed")
    S.ListRow(q, S.Next(rows, false), env); eq(posted[2], 5, "top to bottom, skipping kept / waiting / bank")
    S.OnResult(q, false, "Not enough money"); eq(rows[5].done, "err"); eq(rows[5].msg, "Not enough money")
    eq(S.Left(rows, false), 1, "failed row skipped, List Next moves on")
    local r6 = S.Next(rows, false); eq(r6.id, 6)
    eq(S.ListRow(q, r6, env), false, "deposit 500 > money 100"); eq(#posted, 2, "nothing sent"); eq(r6.done, "err")
    eq(S.Left(rows, false), 0)
    -- waiting row: only when shown and set to Sell anyway
    rows[3].anyway = true; eq(S.Left(rows, false), 0); eq(S.Left(rows, true), 1)
    -- combat / throttle: nothing sent, the row stays to click again
    eq(S.ListRow(q, rows[3], { combat = true, post = env.post }), false); eq(rows[3].done, nil)
    eq(S.ListRow(q, rows[3], { busy = true, post = env.post }), false); eq(rows[3].done, nil); eq(#posted, 2)
    S.ListRow(q, rows[3], env); S.OnResult(q, nil, nil, true); eq(rows[3].done, nil, "throttle-dropped: again"); eq(S.Left(rows, true), 1)
    -- a post that fails at once (not in bags)
    local r = row(9, {}); S.ListRow(q, r, { post = function() return nil, "Not in your bags" end }); eq(r.msg, "Not in your bags"); eq(r.done, "err")
    -- partial: a non-commodity posts one per click, the row stays with fewer
    local m = S.Row({ id = 7, qty = 3 }, { price = 100, avg = 100, lowest = 101 }, {})
    S.ListRow(q, m, env); S.OnResult(q, true); eq(m.qty, 2); eq(m.listed, 1); eq(m.done, nil); eq(m.gross, 200)
end

-- AuctionTools.SellAll with the row's price, quantity and duration on the fake C_AuctionHouse
function T.test_sellall_uses_row_price()
    local _, _, ns = load()
    local got
    _G.Enum = { ItemCommodityStatus = { Commodity = 2 } }
    _G.ItemLocation = { CreateFromBagAndSlot = function(_, b, s) return { b = b, s = s } end }
    _G.C_Container = { GetContainerNumSlots = function(b) return b == 0 and 1 or 0 end, GetContainerItemInfo = function() return { itemID = 2589, stackCount = 20 } end }
    _G.C_Item = { GetItemCount = function() return 20 end, GetItemInfo = function() end }
    _G.C_AuctionHouse = { PostItem = function() end, GetItemCommodityStatus = function() return 2 end, PostCommodity = function(_, dur, n, p) got = { dur, n, p } end }
    eq(ns.AuctionTools.SellAll(2589, { price = 77, qty = 6, dur = 1 }), 6)
    eq(got[1], 1); eq(got[2], 6); eq(got[3], 77)
end

-- WoW Forever's reagent bag is bag 5 (Enum.BagIndex.ReagentBag) and the bank is the character bank tabs; owner 2026-12-09: Small Egg
-- (6889) in the reagent bag showed as "in bank" and could not be posted
local SMALL_EGG = 6889
local function foreverClient(where) -- where = {[bag] = slot count}; every filled slot holds 10 Small Eggs
    _G.Enum = { ItemCommodityStatus = { Commodity = 2 }, BagIndex = { Backpack = 0, Bag_4 = 4, ReagentBag = 5, Bank = -1,
        CharacterBankTab_1 = 6, CharacterBankTab_2 = 7, CharacterBankTab_3 = 8 } }
    _G.ItemLocation = { CreateFromBagAndSlot = function(_, b, s) return { b = b, s = s } end }
    _G.C_Container = { GetContainerNumSlots = function(b) return where[b] or 0 end,
        GetContainerItemInfo = function(b) if where[b] then return { itemID = SMALL_EGG, stackCount = 10 } end end }
    _G.C_Item = { GetItemCount = function() return 10 end, GetItemInfo = function() end }
    local got = {}
    _G.C_AuctionHouse = { PostItem = function() end, GetItemCommodityStatus = function() return 2 end,
        PostCommodity = function(loc, _, n) got.bag, got.n = loc.b, n end }
    return got
end

function T.test_reagent_bag_item_is_in_bags_not_bank_and_posts()
    local S, _, ns = load()
    local got = foreverClient({ [5] = 1 })
    eq(table.concat(ns.BagIDs(), ","), "0,1,2,3,4,5", "carried bags")
    eq(table.concat(ns.BankBagIDs(), ","), "-1,6,7,8", "the bank never holds the reagent bag")
    local e = S.ReadBags()[SMALL_EGG]
    assert(e and e.qty == 10 and not e.bank and e.bag == 5, "Small Egg listed from the reagent bag")
    eq(ns.AuctionTools.SellAll(SMALL_EGG, { price = 5 }), 10, "posted")
    eq(got.bag, 5, "posted from bag 5")
end

function T.test_legacy_client_keeps_bags_0_to_4_and_bank_after()
    local _, _, ns = load()
    _G.Enum = nil
    eq(table.concat(ns.BagIDs(), ","), "0,1,2,3,4")
    eq(table.concat(ns.BankBagIDs(), ","), "-1,5,6,7,8,9,10")
end

-- owner 2026-12-09: eggs seen in the bank snapshot, moved to a normal bag, still "not in your bags": Post/SellAll locate it live
function T.test_bank_snapshot_item_moved_to_bags_is_found_live()
    local S, _, ns = load()
    _G.UnitName, _G.GetRealmName = function() return "Maltahl" end, function() return "R" end
    _G.TorporSimDB = { post = {}, chars = { ["Maltahl-R"] = { bank = { { SMALL_EGG, 10 } }, bankAt = 1 } } }
    local got = foreverClient({ [1] = 1 }) -- now in bag 1 (BAG_UPDATE_DELAYED after the move)
    local bags, bank = S.ReadBags(), S.ReadBank()
    assert(bags[SMALL_EGG] and bank[SMALL_EGG], "both reads see it")
    eq(ns.AuctionTools.SellAll(SMALL_EGG, { price = 5 }), 10, "posted")
    eq(got.bag, 1)
    ns.Market.focus = SMALL_EGG
    local plan = ns.AuctionTools.Plan
    ns.AuctionTools.Plan = function() return { price = 5 }, {} end
    got.bag = nil
    ns.AuctionTools.Post()
    ns.AuctionTools.Plan, ns.Market.focus = plan, nil
    eq(got.bag, 1, "Post finds it live too")
end

-- release review 4.19: no price for the focused item (A.Plan -> nil): Post says so instead of erroring silently inside the click's pcall
function T.test_post_without_a_price_says_so()
    local _, _, ns = load()
    local got = foreverClient({ [1] = 1 })
    ns.Market.focus = SMALL_EGG
    local plan, said, was = ns.AuctionTools.Plan, {}, _G.print
    ns.AuctionTools.Plan = function() return nil, {} end
    _G.print = function(s) said[#said + 1] = s end
    local ok, err = pcall(ns.AuctionTools.Post)
    ns.AuctionTools.Plan, ns.Market.focus, _G.print = plan, nil, was
    assert(ok, "no error: " .. tostring(err))
    eq(got.bag, nil, "nothing posted")
    assert(said[1] and said[1]:find("no price"), "says why: " .. tostring(said[1]))
end

-- leave the client globals as found: later suites build their own fakes
local KEYS = { "time", "CreateFrame", "C_Container", "C_Item", "C_AuctionHouse", "Enum", "ItemLocation", "UnitName", "GetRealmName", "TorporSimDB" }
for k, f in pairs(T) do
    T[k] = function()
        local was = {}
        for _, g in ipairs(KEYS) do was[g] = _G[g] end
        local ok, e = pcall(f)
        for _, g in ipairs(KEYS) do _G[g] = was[g] end
        if not ok then error(e, 0) end
    end
end
return T
