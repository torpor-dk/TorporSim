-- Market tab / AH dock logic: list rows (search, sort, site items), empty-state text, suggested price text, the detail model
-- (Post/Cancel only when they can act), item name fallback, scan age, the scan button's anchor.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local DAY = 86400
local NOW = 1765000000

local NAMES = { [1] = "Copper Ore", [2] = "Silk Cloth", [3] = "Ankh" }
local function setup()
    Mock.reset()
    _G.time = function() return NOW end
    _G.InCombatLockdown = function() return false end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetItemInfo = function(id) return NAMES[id] end
    _G.C_Item = nil
    _G.GetItemCount = nil
    return Mock.load("Json", "AH", "PriceRule", "Market", "AuctionTools")
end
-- one scan now (items 1, 2) and an older point for item 3 (not in the last scan)
local function scan(ns)
    local st = ns.AH.Save({ [1] = { min = 50, median = 60, qty = 200 }, [2] = { min = 900, median = 1000, qty = 12 } }, NOW - 7200, "Alliance")
    st.hist[3] = { { NOW - 3 * DAY, 300, 320, 4 } }
    return st
end
local function ids(rows) local t = {}; for i, r in ipairs(rows) do t[i] = r.id end; return table.concat(t, ",") end

function T.test_rows_sort_and_search()
    local ns = setup()
    local st = scan(ns)
    local M = ns.Market
    local rows, total = M.Rows(st, {})
    assert(total == 3 and ids(rows) == "1,2,3", "most listed first: " .. ids(rows))
    assert(rows[3].min == 300 and rows[3].at == NOW - 3 * DAY, "an item off the last scan keeps its newest point")
    assert(ids(M.Rows(st, { sort = "price" })) == "2,3,1", "dearest first")
    assert(ids(M.Rows(st, { sort = "age" })) == "1,2,3")
    assert(ids(M.Rows(st, { sort = "name", nameOf = M.NameOf })) == "3,1,2", "Ankh, Copper Ore, Silk Cloth")
    local hit, all = M.Rows(st, { query = "  cLoTh ", nameOf = M.NameOf })
    assert(ids(hit) == "2" and all == 3, "search: any part, any case, trimmed; total counts the whole list")
    assert(ids(M.Rows(st, { query = "3", nameOf = function() return nil end })) == "3", "an item id matches while its name loads")
    assert(#M.Rows(nil, {}) == 0)
end

function T.test_rows_add_site_items_never_scanned()
    local ns = setup()
    local st = scan(ns)
    local M = ns.Market
    local today = math.floor(NOW / DAY)
    assert(M.Ingest("mkt1", { e = os.date("!%Y-%m-%d", today * DAY), items = { { i = 9, p = { 0, 70, 80, 0 } }, { i = 1, p = { 5 } } } }, NOW))
    local rows = M.Rows(st, { site = M.Site() })
    local nine
    for _, r in ipairs(rows) do if r.id == 9 then nine = r end end
    assert(#rows == 4 and nine and nine.min == 80 and nine.qty == nil and nine.at == (today - 1) * DAY, "site item: its last price, day it had one")
    assert(rows[#rows].id == 9, "no quantity sorts last")
end

function T.test_empty_text()
    local ns = setup()
    local M = ns.Market
    assert(M.EmptyText(0, 0, ""):find("press Scan", 1, true), "no scan: says what to do")
    assert(M.EmptyText(5, 0, "xyz"):find('"xyz"', 1, true))
    assert(M.EmptyText(5, 2, "x") == nil)
    assert(M.Model(nil).empty:find("Pick an item", 1, true))
    assert(M.Model(77, { scan = nil }).empty:find("press Scan", 1, true), "no scan, no site price")
    local st = scan(ns)
    assert(M.Model(77, { scan = st }).empty:find("Not on the auction house", 1, true))
end

function T.test_name_fallback_never_raw_link()
    local ns = setup()
    local M = ns.Market
    assert(M.NameOf(3) == "Ankh")
    local n = M.NameOf(17030)
    assert(n == "Item #17030 (loading)" and not n:find("item:", 1, true), n)
    _G.GetItemInfo = nil
    _G.C_Item = { GetItemInfo = function(id) if id == 17030 then return "Ankh" end end }
    assert(M.NameOf(17030) == "Ankh", "C_Item.GetItemInfo first")
end

function T.test_age()
    local M = setup().Market
    assert(M.Age(5) == "now" and M.Age(300) == "5m" and M.Age(7200) == "2h" and M.Age(3 * DAY) == "3d" and M.Age(-1) == "?" and M.Age(nil) == "?")
end

function T.test_suggested_price_text()
    local M = setup().Market
    assert(M.PlanText({ price = 49, reason = "avg 7d 49c, lowest 50c" }) == "Suggested: avg 7d 49c, lowest 50c")
    assert(M.PlanText({ price = 60 }):find("each", 1, true))
    assert(M.PlanText(nil) == "")
end

function T.test_detail_model_buttons_only_when_they_can_act()
    local ns = setup()
    local st = scan(ns)
    local M = ns.Market
    local m = M.Model(1, { scan = st, bags = 0, ahOpen = false, now = NOW })
    assert(m.min == 50 and m.median == 60 and m.qty == 200 and m.ageText == "Scanned 2h ago", m.ageText)
    assert(m.plan and m.plan.price == (ns.PriceRule.Suggest(1)) and m.plan.reason, "suggested: the shared PriceRule, with its reason")
    assert(not m.canPost and m.postTip == "Open the auction house to post")
    assert(not m.canCancel and m.cancelTip == "Open the auction house to cancel")
    m = M.Model(1, { scan = st, bags = 0, ahOpen = true, now = NOW })
    assert(not m.canPost and m.postTip == "None in your bags")
    m = M.Model(1, { scan = st, bags = 3, ahOpen = true, under = 2, now = NOW })
    assert(m.canPost and m.canCancel and m.postTip:find("Posts one at", 1, true))
    m = M.Model(3, { scan = st, now = NOW })
    assert(m.min == 300 and m.lowest == nil and m.ageText:find("last seen 3d ago", 1, true), "off the last scan")
    assert(M.StatsText(M.Model(1, { scan = st })):find("200 on the AH", 1, true))
end

function T.test_cancel_next_prefers_the_item()
    local ns = setup()
    local A = ns.AuctionTools
    ns.AH.Save({ [1] = { min = 50, median = 60, qty = 2 }, [2] = { min = 900, median = 900, qty = 1 } }, NOW, "Alliance")
    local cancelled
    _G.C_AuctionHouse = {
        GetOwnedAuctions = function() return { { itemKey = { itemID = 1 }, quantity = 1, buyoutAmount = 70, auctionID = 11 },
            { itemKey = { itemID = 2 }, quantity = 1, buyoutAmount = 950, auctionID = 22 } } end,
        CancelAuction = function(ref) cancelled = ref end,
    }
    local print0 = _G.print; _G.print = function() end
    A.CancelNext(2); local a = cancelled
    A.CancelNext(nil); local b = cancelled
    _G.print = print0; _G.C_AuctionHouse = nil
    assert(a == 22 and b == 11, tostring(a) .. " " .. tostring(b))
end

function T.test_scan_button_sits_right_of_the_gold_on_the_modern_ah()
    local ns = setup()
    local inset = {}
    local p, rel, rp, x, y = ns.AH.ButtonAnchor({ MoneyFrameInset = inset })
    assert(p == "LEFT" and rel == inset and rp == "RIGHT" and x > 0 and y == 0)
    local parent = {}
    p, rel = ns.AH.ButtonAnchor(parent)
    assert(p == "TOPRIGHT" and rel == parent, "old AH: top right")
end

-- main_bg.tga's gold divider (x 150 of 512, diamond to x 162) lands on the sidebar's right edge, the diamond stays in the left slice
function T.test_window_art_divider_sits_on_the_sidebar_edge()
    Mock.reset()
    local ns = Mock.load("Theme", "UI")
    local side = 160
    local w, u = ns.UI.ArtSplit(side)
    assert(math.abs(150 / 512 / u * w - side) < 1, "divider centre at the sidebar edge")
    assert(u * 512 > 162 and w - side < 24, "the diamond is not cut, the slice ends just past the edge")
end

-- in game 2026-12-08: typing in the market search lagged the game; every key asked for ~7,000 names and each load searched again
function T.test_search_names_are_cached_and_loads_trickle()
    local ns = setup()
    local M = ns.Market
    local asked, loaded, timers, cached = 0, 0, {}, {}
    _G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
    _G.C_Item = {
        IsItemDataCachedByID = function(id) return cached[id] == true end,
        GetItemInfo = function(id) asked = asked + 1; return NAMES[id] end,
        RequestLoadItemDataByID = function() loaded = loaded + 1 end,
    }
    for id = 1, 100 do assert(M.RawName(id) == nil) end
    assert(asked == 0, "no name lookups for uncached items")
    for id = 1, 100 do M.RawName(id) end -- asked again (next key): still queued once each
    local fn = table.remove(timers, 1); fn()
    assert(loaded == 40, "first batch loads 40, got " .. loaded)
    while #timers > 0 do table.remove(timers, 1)() end
    assert(loaded == 100, "each item loaded once, got " .. loaded)
    cached[1] = true
    assert(M.RawName(1) == "Copper Ore" and M.RawName(1) == "Copper Ore" and asked == 1, "a known name is read once, then cached")
    _G.C_Timer, _G.C_Item = nil, nil
end

return T
