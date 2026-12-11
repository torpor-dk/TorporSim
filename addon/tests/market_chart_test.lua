-- Market detail and tab: AH.lua's per-scan data (dist, market value = cheapest 15%, auctions, scan log, one history point per
-- scan, newest per hour), the "Price history" lines and axis, the "Auction house" grid, Search / Link, the tab's status line and
-- scan panel, the window beside the AH, Cancel on any own auction, and TradeSkillMaster's online prices from TorporSim_Guild
-- (fake TorporSimGuildData: present, absent, partial).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local DAY, NOW = 86400, 1765000000 - 1765000000 % 86400 + 10 * 3600 -- 10:00 UTC

local function setup(guild, extra)
    Mock.reset()
    _G.time = function() return NOW end
    _G.InCombatLockdown = function() return false end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetItemInfo = function() return nil end
    _G.TorporSimDB = {}
    local ns = Mock.load("Json", "Export", "Import", "AH", "Market", extra)
    ns.GD = { Data = function() return guild end }
    return ns
end
local function flat(t) return table.concat(t, ",") end

function T.test_scan_keeps_dist_market_value_and_auction_count()
    local ns = setup()
    local A, acc = ns.AH, {}
    A.Add(acc, 7, 5, 175)   -- 35 each
    A.Add(acc, 7, 13, 403)  -- 31 each
    A.Add(acc, 7, 2, 70)    -- 35 again: merged in dist
    for p = 40, 49 do A.Add(acc, 7, 1, p) end -- 10 dearer prices: only 6 fit dist
    A.Add(acc, 7, 3, nil)   -- no buyout: counts in qty, not in prices
    local items, dist = A.Summarize(acc)
    assert(flat(dist[7]) == "31,13,35,7,40,1,41,1,42,1,43,1,44,1,45,1", flat(dist[7]))
    assert(items[7].qty == 33 and items[7].min == 31 and items[7].n == 13, "13 priced auctions")
    -- 30 priced units: the cheapest 15% = 5 units, all at 31
    assert(items[7].mv == 31, items[7].mv)
    acc = {}
    A.Add(acc, 8, 1, 10); A.Add(acc, 8, 1, 20); for _ = 1, 8 do A.Add(acc, 8, 1, 100) end -- 10 units: cheapest 2 -> 15
    assert(A.Summarize(acc)[8].mv == 15)
    local st = A.Save(items, NOW, nil, dist)
    assert(st.dist == dist and st.hist[7][1][5] == 31, "dist on the scan, mv in the history point")
    A.Save({ [8] = items[7] }, NOW + 60, nil, nil)
    assert(st.dist == nil, "dist belongs to the last scan only")
    acc = {}
    A.Add(acc, 9, 40, 40 * 25) -- browse row: totalQuantity at minPrice
    local it, d = A.Summarize(acc)
    assert(flat(d[9]) == "25,40" and it[9].mv == 25, "browse: one bucket, market value = min")
end

function T.test_scan_log_keeps_the_last_10()
    local ns = setup()
    local st = ns.AH.Store()
    for i = 1, 12 do ns.AH.Log(st, { NOW + i, 1000 + i, 50, 19 }) end
    assert(#st.scans == 10 and st.scans[1][1] == NOW + 3 and st.scans[10][2] == 1012)
    local m = ns.Market.ScanPanel(st, true, 0, NOW)
    assert(m.ready and m.status == "Ready to scan" and m.last == "Scanned 1,012 auctions - 50 items priced in 19s", m.last)
    assert(#m.rows == 10 and m.rows[1][2] == "1,012" and m.rows[1][4] == "19s", "newest first")
    assert(ns.Market.ScanPanel(st, true, 720, NOW).status == "Next full scan in 12m")
    assert(ns.Market.ScanPanel(nil, false, 0, NOW).status == "Open the auction house to scan")
    _G.TorporSimDB.ahLastQuery = NOW - 180
    assert(ns.AH.NextFullIn() == 720)
end

function T.test_history_one_point_per_scan_newest_per_hour()
    local ns = setup()
    local A = ns.AH
    local h = A.Store().hist
    h[5] = { { NOW - 2 * DAY, 10, 12, 3 } } -- an old daily point (no mv) reads the same
    A.Save({ [5] = { min = 20, median = 22, qty = 1, mv = 21 } }, NOW)
    A.Save({ [5] = { min = 21, median = 23, qty = 1, mv = 22 } }, NOW + 1800) -- same hour: replaces
    A.Save({ [5] = { min = 30, median = 33, qty = 1, mv = 31 } }, NOW + 3 * 3600) -- later that day: a new point
    assert(#h[5] == 3 and h[5][2][3] == 23 and h[5][3][3] == 33, #h[5])
    local M = ns.Market
    assert(#M.Series(5) == 2, "day series: one per day, newest wins")
    local fine = M.Series(5, false, true)
    assert(#fine == 3 and fine[3][1] > fine[2][1] and math.floor(fine[2][1]) == math.floor(fine[3][1]), "fine: every scan")
    local mv, lb = M.PriceLines(fine, {})
    assert(flat({ mv[1][2], mv[2][2], mv[3][2] }) == "12,22,31", "market value: mv, the median for an old point")
    assert(flat({ lb[1][2], lb[2][2], lb[3][2] }) == "10,21,30", "lowest buyout: min")
    for i = 1, 70 do A.Save({ [5] = { min = i, median = i, qty = 1 } }, NOW + (3 + i) * 3600) end
    assert(#h[5] == 60 and h[5][60][3] == 70, "cap 60 points")
end

-- owner 2026-12-09: Silk Cloth's line climbed to 2.48s and dropped to 2.05s at the same x (unsorted points, a shared time)
function T.test_price_lines_sorted_one_point_per_time()
    local M = setup().Market
    local mv, lb = M.PriceLines({ { 3, 205, 0, 1, 205 }, { 1, 200, 0, 1, 200 }, { 2, 248, 0, 1, 248 }, { 2, 230, 0, 1, 231 } }, {})
    assert(flat({ mv[1][1], mv[2][1], mv[3][1] }) == "1,2,3" and #mv == 3, "sorted, one per time")
    assert(mv[2][2] == 231 and lb[2][2] == 230, "the later point of a shared time wins")
    assert(mv[1][3] == nil, "no helper fields left")
end

-- owner 2026-12-09: 24 Hours | 7 Day | 14 Day ranges, the range's average, the lowest point marked green
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function newFrame()
    return setmetatable({}, { __index = function(_, k)
        if k == "GetWidth" or k == "GetHeight" then return function() return 100 end end
        if k == "CreateFontString" or k == "CreateTexture" or k == "CreateLine" then return function() return newFrame() end end
        return function(x) return x end
    end })
end
function T.test_parse_coin_and_my_price()
    local ns = setup(); local M = ns.Market
    eq(M.ParseCoin("1g 5s 3c"), 10503); eq(M.ParseCoin("250"), 250); eq(M.ParseCoin("12s"), 1200); eq(M.ParseCoin("abc"), nil); eq(M.ParseCoin(""), nil)
    -- with the shared rule loaded the Suggested line says its reason
    eq(M.PlanText({ price = 198, reason = "avg 7d 1s 98c" }), "Suggested: avg 7d 1s 98c")
end
function T.test_chart_range_avg_and_low()
    local M = setup().Market
    local line = { { 100, 300 }, { 110, 100 }, { 113.5, 200 }, { 114, 400 } }
    eq(#M.InRange(line, 1, 114.2), 2, "24 hours"); eq(#M.InRange(line, 7, 114.2), 3, "7 days"); eq(#M.InRange(line, nil, 114.2), 4, "all")
    local st = M.LineStats(M.InRange(line, 7, 114.2))
    eq(st.avg, (100 + 200 + 400) / 3); eq(st.min[2], 100); eq(st.max[2], 400)
    M.SetChartRange(7); eq(M.ChartRange(), 7, "remembered"); eq(_G.TorporSimDB.chartRange, 7)
    -- the chart keeps its stats for the range shown (and draws the green dot at the low)
    _G.CreateFrame = function() return newFrame() end
    local now = NOW / DAY
    local c = M.PriceChart(newFrame(), 300, 120)
    c:Set({ { now - 10, 500 }, { now - 2, 300 }, { now - 1, 100 } }, { { now - 2, 250 }, { now - 1, 90 } }, nil, nil, nil, nil, { { now - 1, 40 } })
    eq(c.stats.n, 2, "only the 7 days"); eq(c.stats.avg, 200); eq(c.stats.low[2], 90, "the lowest buyout is the green point")
    c:Set({ { now - 80, 500 }, { now - 2, 300 } }, {}, nil, nil, nil, nil, nil)
    eq(c.stats.n, 1, "7 days: the 80 days old point is out")
    M.SetChartRange(90); c:Set({ { now - 80, 500 }, { now - 2, 300 } }, {}); eq(c.stats.n, 2, "90 days")
    M.SetChartRange(nil); c:Set({ { now - 400, 500 }, { now - 2, 300 } }, {}); eq(c.stats.n, 2, "All")
    local labels = {}
    for _, r in ipairs(M.RANGES) do labels[#labels + 1] = r[2] end
    eq(table.concat(labels, "|"), "24h|7d|14d|30d|60d|90d|All")
    -- the one history read: the long-term store when it is loaded, else nil (our own scans)
    eq(M.HistoryPoints(5, { ah = "Alliance" }), nil)
    local asked
    _G.TorporSim.PriceHistory = {
        Range = function(id, ah, from) asked = { id, ah, from }; return { { at = 2 * DAY, min = 90, avg = 100, qty = 7, daily = true }, { at = 3 * DAY, min = 80, median = 85, qty = 5, mv = 88 } } end,
        Stats = function(id, ah, w) return { avg = 123, w = w } end,
    }
    local pts = M.HistoryPoints(5, { ah = "Alliance" })
    eq(asked[1], 5); eq(asked[2], "Alliance"); eq(asked[3], nil, "all of it; the chart filters the range")
    eq(pts[1][1], 2); eq(pts[1][2], 90); eq(pts[1][3], 100, "a daily summary: avg for the median"); eq(pts[1][5], 100)
    eq(pts[2][5], 88); eq(pts[2][4], 5)
    M.SetChartRange(7); eq(M.RangeAvg(5, "Alliance"), 123, "the avg line from PriceHistory.Stats"); M.SetChartRange(nil)
    _G.TorporSim.PriceHistory = nil
    _G.CreateFrame = nil
end

function T.test_chart_axis_and_labels()
    local M = setup().Market
    assert(M.CoinAxis(680000) == "68.0g" and M.CoinAxis(4230) == "42.3s" and M.CoinAxis(35) == "35c")
    local lo, hi = M.Range({ { 1, 100 }, { 2, 300 } }, { { 1, 50 } })
    assert(lo == 25 and hi == 325, "10% padding: " .. lo .. " " .. hi)
    lo, hi = M.Range({ { 1, 100 } }, {})
    assert(lo == 90 and hi == 110, "flat: +-10% of the value")
    lo, hi = M.Range({ { 1, 100 } }, {}, { { v = 200 } })
    assert(lo == 90 and hi == 210, "the TSM lines are inside the range")
    assert(M.Range({}, {}) == nil)
    local refs = M.TSMRefs({ historical = 220, market = 230, recent = 1 })
    assert(#refs == 2 and M.Plain(refs[1].text) == "TSM 60d 2.2s" and M.Plain(refs[2].text) == "TSM 14d 2.3s")
    assert(#M.TSMRefs(nil) == 0 and #M.TSMRefs({ minBuyout = 5 }) == 0)
    local a, b = M.XLabels(20352, 20355 + 7 / 24 + 22 / 1440)
    assert(a == os.date("!%d %b", 20352 * DAY) and b:find("07:22$"), a .. " " .. b)
    local P = M.Plain
    assert(P(M.CoinShort(1400)) == "14s" and P(M.CoinShort(86)) == "86c" and P(M.CoinShort(484000)) == "48.4g" and P(M.CoinShort(1234567)) == "123g")
    assert(P(M.Coin(554385)) == "55g 43s" and M.Coin(554385):find("|cffF0B93855g|r", 1, true) and not M.Coin(5):find("|T", 1, true), "coloured letters, no icons")
    assert(P(M.Signed(41000)) == "+4.1g" and M.Signed(41000):find("^|cff4CC26A") and P(M.Signed(-700)) == "-7s" and M.Signed(-700):find("^|cffD92B2B"))
    assert(P(M.PctSigned(0.09)) == "+9%" and P(M.PctSigned(-0.21)) == "-21%" and M.Signed(nil) == "-")
    assert(M.Thousands(17904) == "17,904" and M.Thousands(1234567) == "1,234,567" and M.Thousands(12) == "12")
end

function T.test_grid_rows_full_and_compact()
    local M = setup().Market
    local m = { qty = 24, n = 2, at = NOW - 1200, mv = 423, min = 400, vendor = 100, st = { change7 = -5.2 } }
    local g = M.Grid(m, false, NOW)
    assert(g[1][1] == "Listed:" and g[1][2] == "24 in 2 auctions" and g[1][4] == "20m ago", g[1][4])
    assert(g[2][1] == "Market value:" and g[2][2] == M.Coin(423) and g[2][4] == M.Coin(400))
    assert(g[3][2] == M.Coin(100) and g[3][4]:find("-5% vs recent scans", 1, true) and g[3][4]:find("|cffdb", 1, true), g[3][4])
    assert(#g == 3, "no TSM row without TSM")
    m.tsm = { market = 34, historical = 30 }
    local c = M.Grid(m, true, NOW)
    assert(#c == 4 and c[1][2] == "24 in 2" and c[2][1] == "Market" and M.Plain(c[2][2]) == "4.2s" and c[4][1] == "TSM mkt" and M.Plain(c[4][4]) == "30c")
    local none = M.Grid({}, false, NOW)
    assert(none[1][2] == "-" and none[3][4] == "needs 2 scans", "nothing known: dashes; one scan: no trend yet")
end

function T.test_vendor_price_is_the_11th_value()
    local ns = setup()
    _G.GetItemInfo = function(id) return "Silk Cloth", "link", 1, 1, 1, "Trade", "Cloth", 20, "", 0, 37 end
    assert(ns.Market.Env(4306).vendor == 37)
    local asked
    _G.GetItemInfo = function() return nil end
    _G.C_Item = { RequestLoadItemDataByID = function(id) asked = id end }
    assert(ns.Market.Env(4306).vendor == nil and asked == 4306, "not loaded: asks for it")
    _G.C_Item, _G.GetItemInfo = nil, nil
end

function T.test_tsm_absent_present_partial()
    local M = setup(nil).Market
    assert(M.TSM(7) == nil, "no guild addon: nothing")
    M = setup({ meta = {} }).Market
    assert(M.TSM(7) == nil, "guild addon without prices")
    M = setup({ meta = {}, tsm = { at = NOW, p = { [7] = { m = 34, h = 30, r = 32, b = 29 }, [8] = { h = 50 }, [9] = { m = "x" } } } }).Market
    local t = M.TSM(7)
    assert(t.market == 34 and t.historical == 30 and t.recent == 32 and t.minBuyout == 29)
    local p = M.TSM(8)
    assert(p.historical == 50 and p.market == nil, "missing fields stay nil")
    assert(M.TSM(9) == nil and M.TSM(10) == nil, "bad or unknown item")
end

local function guild(at, p) return { meta = {}, tsm = { at = at, realm = "pvp-alliance", p = p } } end

function T.test_tsm_history_new_build_scanned_and_viewed_only()
    local g = guild(NOW - DAY, { [1] = { m = 100, h = 90 }, [2] = { m = 200 }, [3] = { m = 300 } })
    local ns = setup(g)
    local M = ns.Market
    ns.AH.Save({ [1] = { min = 1, median = 1, qty = 1 } }, NOW)
    M.TSMRecord()
    local th = _G.TorporSimDB.tsmHist
    assert(th.items[1] and not th.items[2] and not th.items[3], "only the scanned item")
    M.TSMRecord({ 2 })
    assert(#M.TSMSeries(2) == 1, "viewed item gets a point")
    M.TSMRecord()
    assert(#M.TSMSeries(1) == 1, "same build: nothing new")
    g.tsm.at, g.tsm.p[1].m = NOW, 110
    M.TSMRecord()
    local s1 = M.TSMSeries(1)
    assert(#s1 == 2 and s1[2][3] == 110 and #M.TSMSeries(2) == 2 and #M.TSMSeries(3) == 0, "new build: scanned + viewed items")
    local m = M.Model(1, { scan = ns.AH.Latest(), tsm = M.TSM(1), tser = s1, now = NOW })
    assert(#m.lines[1] == 1 and m.lines[1][1][2] == 1, "our scans win the market value line")
    -- an item never scanned but known to TSM: its TSM history is the line
    M.TSMRecord({ 3 })
    m = M.Model(3, { scan = ns.AH.Latest(), tsm = M.TSM(3), tser = M.TSMSeries(3), now = NOW })
    assert(not m.empty and #m.lines[1] == 1 and m.lines[1][1][2] == 300 and m.mv == 300, tostring(m.empty))
    ns.GD.Data = function() return nil end
    M.TSMRecord({ 9 })
    assert(not _G.TorporSimDB.tsmHist.items[9], "no guild data: no-op")
end

function T.test_search_and_link()
    local ns = setup()
    local M = ns.Market
    _G.GetItemInfo = function(id) return id == 4 and "Refreshing Spring Water" or nil, id == 4 and "|cffffffff|Hitem:4|h[Water]|h|r" or nil end
    local text, started, browsed
    _G.AuctionHouseFrame = { SearchBar = { SearchBox = { SetText = function(_, t) text = t end }, StartSearch = function() started = true end } }
    assert(M.SearchAH(4) and text == "Refreshing Spring Water" and started)
    _G.AuctionHouseFrame = nil
    _G.C_AuctionHouse = { SendBrowseQuery = function(q) browsed = q.searchString end }
    assert(M.SearchAH(4) and browsed == "Refreshing Spring Water", "no search bar: a browse query")
    assert(not M.SearchAH(5), "no name yet: nothing sent")
    _G.C_AuctionHouse = nil
    local inserted, opened
    _G.ChatEdit_InsertLink = function(l) inserted = l; return false end
    _G.ChatFrame_OpenChat = function(l) opened = l end
    assert(M.LinkItem(4) and opened and opened:find("Hitem:4", 1, true), "no open chat line: opens chat with the link")
    _G.ChatEdit_InsertLink = function(l) inserted = l; return true end
    opened = nil
    assert(M.LinkItem(4) and inserted and not opened)
    assert(not M.LinkItem(5))
    _G.ChatEdit_InsertLink, _G.ChatFrame_OpenChat, _G.GetItemInfo = nil, nil, nil
end

function T.test_status_line_rows_and_window_beside_the_ah()
    local ns = setup()
    local M = ns.Market
    local st = ns.AH.Save({ [1] = { min = 50, median = 60, qty = 2, mv = 55 }, [2] = { min = 9, median = 9, qty = 1, mv = 9 } }, NOW - 1200)
    local s = M.StatusText(true, st, NOW)
    assert(s:find("Auction house open", 1, true) and s:find("last scan 20m ago", 1, true) and s:find("2 prices", 1, true), s)
    assert(M.StatusText(false, nil, NOW):find("Auction house closed", 1, true))
    local rows = M.Rows(st, { sort = "mv" })
    assert(rows[1].id == 1 and rows[1].mv == 55, "sort by market value")
    -- beside the AH: right of the dock, else left of the AH, else over the screen's right edge
    assert(M.BesideAH(0, 800, 840, 2560, 246) == 1050)
    assert(M.BesideAH(900, 1700, 840, 1920, 246) == 56)
    local x, how = M.BesideAH(100, 900, 840, 1366, 246)
    assert(x == 526 and how == "over")
end

function T.test_model_one_scan_draws_one_point_each()
    local ns = setup()
    local acc = {}
    ns.AH.Add(acc, 4, 13, 403)
    local items, dist = ns.AH.Summarize(acc)
    ns.AH.Save(items, NOW, nil, dist)
    local m = ns.Market.Model(4, { scan = ns.AH.Latest(), now = NOW })
    assert(#m.lines[1] == 1 and #m.lines[2] == 1 and m.n == 1 and m.mv == 31)
end

function T.test_cancel_any_own_auction_of_the_item()
    Mock.reset()
    _G.time = function() return NOW end
    _G.InCombatLockdown = function() return false end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.TorporSimDB = {}
    local ns = Mock.load("Json", "AH", "Market", "AuctionTools")
    local A, M = ns.AuctionTools, ns.Market
    ns.AH.Save({ [1] = { min = 50, median = 60, qty = 2 }, [3] = { min = 5, median = 5, qty = 9 } }, NOW, "Alliance")
    local cancelled
    _G.C_AuctionHouse = {
        GetOwnedAuctions = function() return { { itemKey = { itemID = 3 }, quantity = 1, buyoutAmount = 5, auctionID = 31 },
            { itemKey = { itemID = 3 }, quantity = 1, buyoutAmount = 9, auctionID = 32 } } end,
        CancelAuction = function(ref) cancelled = ref end,
    }
    local print0 = _G.print; _G.print = function() end
    A.CancelNext(3); local a = cancelled -- 32 is undercut (9 > 5): first
    _G.C_AuctionHouse.GetOwnedAuctions = function() return { { itemKey = { itemID = 3 }, quantity = 1, buyoutAmount = 5, auctionID = 31 } } end
    A.CancelNext(3); local b = cancelled -- fair-priced water: still cancels
    cancelled = nil; A.CancelNext(nil) -- nothing undercut: no cancel
    local c = cancelled
    ns.AH.open = true
    _G.C_AuctionHouse.GetOwnedAuctions = function() return { { itemKey = { itemID = 3 }, quantity = 1, buyoutAmount = 5, auctionID = 31 } } end
    local env = M.Env(3)
    _G.print = print0
    assert(a == 32 and b == 31 and c == nil, tostring(a) .. " " .. tostring(b) .. " " .. tostring(c))
    assert(env.own == 1)
    local m = M.Model(3, { scan = ns.AH.Latest(), ahOpen = true, own = 1, now = NOW })
    assert(m.canCancel and m.cancelTip == "Cancels one of your auctions of this item, undercut ones first")
    m = M.Model(3, { scan = ns.AH.Latest(), ahOpen = true, own = 0, now = NOW })
    assert(not m.canCancel and m.cancelTip == "You have no auctions of this item listed")
    _G.C_AuctionHouse = nil
end

function T.test_two_auction_houses_faction_and_neutral()
    local ns = setup({ meta = {}, tsm = { at = NOW, p = { [7] = { m = 100 } }, n = { at = NOW, p = { [7] = { m = 140 } } } } })
    local A, M = ns.AH, ns.Market
    -- which AH: the zone, else the auctioneer's faction (none = a goblin), else the player's
    _G.GetZoneText = function() return "Stranglethorn Vale" end
    _G.UnitExists = function(u) return u == "npc" end
    _G.UnitFactionGroup = function(u) if u == "npc" then return nil end return "Alliance" end
    assert(A.Faction() == "Neutral", "goblin auctioneer")
    _G.UnitFactionGroup = function() return "Alliance" end
    assert(A.Faction() == "Alliance")
    _G.UnitExists = function() return false end
    _G.GetZoneText = function() return "Gadgetzan" end
    assert(A.Faction() == "Neutral", "by zone")
    _G.GetZoneText = nil
    -- one list per AH key
    A.Save({ [7] = { min = 90, median = 100, qty = 5, mv = 95, n = 2 } }, NOW - 600, "Alliance")
    A.Save({ [7] = { min = 60, median = 70, qty = 3, mv = 65 }, [8] = { min = 5, median = 5, qty = 1, mv = 5 } }, NOW, "Neutral")
    assert(A.Latest("Neutral").ah == "Neutral" and A.Latest("Alliance").ah == "Alliance")
    assert(A.Latest().ah == "Alliance", "AH closed: the player's faction list, though the neutral scan is newer")
    A.open, A.openKey = true, "Neutral"
    assert(A.Latest().ah == "Neutral", "the AH open now")
    assert(A.Other(A.Latest()).ah == "Alliance" and A.Other(A.Latest("Alliance")).ah == "Neutral")
    local t = ns.JsonDecode(assert(ns.UnpackString(A.Strings(A.Latest("Neutral"))[1], { "TSIM-AH1" })))
    assert(t.ah == "neutral" and t.faction == "neutral", "the export carries the AH key")
    -- the detail of the open (neutral) AH: both lists, cheaper one green, arbitrage both ways
    local env = M.Env(7)
    assert(env.scan.ah == "Neutral" and env.other.ah == "Alliance" and env.tsm.market == 140, "TSM list of the AH shown")
    local m = M.Model(7, env)
    assert(m.key == "Neutral" and m.other.key == "Alliance" and m.other.mv == 95 and #m.other.lines[1] == 1)
    local g = M.Grid(m, true, NOW)
    assert(g[3][1] == "Alliance" and M.Plain(g[3][2]) == "95c / 90c" and g[3][3] == "Neutral" and M.Plain(g[3][4]) == "65c / 60c" and g[3][4]:find("^|cff"), g[3][4])
    -- buy neutral at 60, sell alliance at 95 - 5% = 90.25 -> +30
    assert(m.arb.buy == "Neutral" and m.arb.sell == "Alliance" and m.arb.net == 30, m.arb and m.arb.net)
    assert(M.Plain(M.ArbText(m.arb)):find("Buy on Neutral at 60", 1, true))
    assert(M.Arb({ key = "Neutral", mv = 100, min = 100 }, { key = "Alliance", mv = 100, min = 100 }) == nil, "no gain: no hint")
    assert(M.Cut("Neutral") == 0.15 and M.Cut("Alliance") == 0.05)
    -- the list: both market values, items of either AH
    local rows = M.Rows(A.Latest(), { other = A.Other(A.Latest()), sort = "omv" })
    assert(rows[1].id == 7 and rows[1].mv == 65 and rows[1].omv == 95 and #rows == 2, #rows)
    assert(M.StatusText(true, A.Latest(), NOW, "Neutral"):find("Neutral auction house open", 1, true))
    A.open, A.openKey = false, nil
end

-- owner 2026-12-09: "Lowest buyo514g", "TSM historica569g": label and value overlapped. A fake font (5.5 px a character,
-- 12 px a texture, colour codes free) measures every cell at the smallest pane and at wider ones.
function T.test_grid_labels_and_values_fit_their_columns()
    local M = setup().Market
    local function width(s)
        s = tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        local tex = 0
        s = s:gsub("|T.-|t", function() tex = tex + 1; return "" end)
        return #s * 5.5 + tex * 12
    end
    local m = { qty = 12400, n = 3120, at = NOW - 7200, mv = 5140000, min = 5139999, vendor = 23456, key = "Alliance",
        st = { change7 = -12.4 }, other = { key = "Neutral", mv = 5250000, min = 5249900 }, tsm = { market = 5551234, historical = 5691234 } }
    local smallest = M.Layout(610, 400).pw
    for _, pw in ipairs({ smallest, 438, 560, 700 }) do
        local cw = (pw - 10) / 2
        local cl = M.CellLayout(cw)
        assert(cl.lw + 4 + cl.vw <= cw + 0.5, "columns fit the cell at " .. pw)
        for _, r in ipairs(M.Grid(m, cl.compact, NOW)) do
            for k = 1, 3, 2 do
                assert(width(r[k]) <= cl.lw, string.format("label %q (%.0f px) > %d at pane %d", r[k], width(r[k]), cl.lw, pw))
                assert(width(r[k + 1]) <= cl.vw, string.format("value %q (%.0f px) > %d at pane %d", r[k + 1], width(r[k + 1]), cl.vw, pw))
            end
        end
    end
    assert(M.CellLayout((smallest - 10) / 2).compact, "the smallest pane uses the short labels")
end

function T.test_responsive_layout_maths()
    local M = setup().Market
    local a = M.Layout(610, 400) -- the smallest window: one panel and a switch
    assert(a.lw == 300 and a.dw == 280 and a.mode == "one" and a.chartH == 60, a.lw .. " " .. a.dw .. " " .. a.mode .. " " .. a.chartH)
    local b = M.Layout(1400, 800)
    assert(b.lw == 476 and b.dw == 888 and b.mode == "two" and b.pw == 438 and b.chartH == 260, "wide: list 34%, two equal panels, 24 px border inset")
    local e = M.Layout(950, 400) -- the owner's pane: two panels even when short
    assert(e.mode == "two" and e.lw == 323 and e.lw + 12 + 2 * e.pw + 12 + 24 <= 950, e.lw .. " " .. e.pw)
    assert(b.nameW > a.nameW and b.cols.qty.w == a.cols.qty.w, "the name column takes the extra width")
    local c = M.Layout(700, 760)
    assert(c.mode == "stack" and c.pw == c.dw and c.chartH >= 60, "narrow and tall: stacked")
    assert(M.Layout(1000, 560).mode == "two" and M.Layout(1000, 560).chartH == 560 - 28 - 44 - 150 - 18 - M.PANEL_FIX)
    assert(a.cols.age.r == 4 and a.cols.qty.r == 38 and a.cols.mv.r > a.cols.price.r, "numbers from the right edge")
    local d = M.LayDetail(M.LAY.full, 400, 186)
    assert(d.w == 400 and d.h == M.LAY.full.h + 100 and d.btn == M.LAY.full.btn - 100 and d.chart == M.LAY.full.chart, "under the chart moves down")
    assert(M.Short(234) == "234" and M.Short(9999) == "9,999" and M.Short(23456) == "23k" and M.Short(2345678) == "2.3m")
    Mock.reset()
    local CB = Mock.load("Crafts").Crafts
    local l = CB.Layout(640)
    assert(l.lw == 372 and l.dw == 250, "small: the old widths")
    l = CB.Layout(1200)
    assert(l.lw == 660 and l.dw == 1200 - 660 - 34 and l.nameW == 660 - 22 - 238 - 30)
    assert(CB.Layout(700, 360).lw == 385)
end

function T.test_two_panels_models_and_tsm_labels()
    local ns = setup({ meta = {}, tsm = { at = NOW, p = { [7] = { m = 100, h = 101 } } } })
    local A, M = ns.AH, ns.Market
    _G.UnitFactionGroup = function() return "Alliance" end
    A.Save({ [7] = { min = 90, median = 100, qty = 5, mv = 95 } }, NOW - 600, "Alliance")
    local env = { now = NOW, tsm = M.TSM(7), tser = {} }
    local mf, mn, k = M.Models(7, env)
    assert(not mf.empty and mf.tsm.market == 100 and k.hasFac and not k.hasNeu, "faction panel with TSM; no neutral scan")
    assert(M.NoScanText("Neutral"):find("Booty Bay", 1, true) and M.AHTitle("Neutral") == "Blackwater auction house (neutral)" and M.AHTitle("Alliance") == "Alliance auction house")
    A.Save({ [7] = { min = 60, median = 70, qty = 3, mv = 65 } }, NOW, "Neutral")
    local _, mn2, k2, mo, arb = M.Models(7, env)
    assert(k2.hasNeu and mn2.mv == 65 and mn2.tsm == nil and #mn2.lines[1] == 1, "neutral panel: own points, no TSM")
    assert(mo == mf or mo.key == "Alliance", "AH closed: Post/Cancel for the faction AH")
    assert(arb and arb.buy == "Neutral" and arb.net == 30)
    -- the faction panel never shows the neutral scans, and the neutral one never the site prices
    A.Save({ [8] = { min = 5, median = 5, qty = 1, mv = 5 } }, NOW, "Neutral")
    local f8 = M.Models(8, { now = NOW, tser = {} })
    assert(f8.empty, "item only on the neutral AH: the faction panel says so")
    -- TSM 60d and 14d (nearly) equal: one line, one label
    local r = M.TSMRefs({ historical = 101, market = 100 })
    assert(#r == 1 and M.Plain(r[1].text) == "TSM 60d/14d 1s", r[1].text)
    assert(#M.TSMRefs({ historical = 150, market = 100 }) == 2)
end

function T.test_prices_per_auction_house_for_crafts()
    local ns = setup(nil, "Crafts")
    local A, M = ns.AH, ns.Market
    _G.UnitFactionGroup = function() return "Alliance" end
    A.Save({ [7] = { min = 90, median = 100, qty = 5, mv = 95 } }, NOW - 600, "Alliance")
    A.Save({ [7] = { min = 60, median = 70, qty = 3, mv = 65 } }, NOW, "Neutral")
    assert(M.PriceAt(7) == 100 and M.PriceAt(7, "Alliance") == 100, "faction: the day series (median)")
    assert(M.PriceAt(7, "Neutral") == 65 and M.PriceAt(8, "Neutral") == nil, "neutral: its newest market value")
    A.open, A.openKey = true, "Neutral"
    assert(M.PriceAt(7) == 100, "the faction price even while the neutral AH is open")
    A.open, A.openKey = false, nil
    local CB = ns.Crafts
    local envF, envN = CB.Env(nil, {}, "Alliance"), CB.Env(nil, {}, "Neutral")
    assert(envF.cut == 0.05 and envN.cut == 0.15)
    local rec = { i = 7, r = {} }
    local bF, bN = CB.Breakdown(rec, "Tailoring", envF, {}), CB.Breakdown(rec, "Tailoring", envN, {})
    assert(bF.sell == 95 and bF.cut == 5 and bN.sell == 65 and bN.cut == 10, "crafts price the scan's market value (cheapest 15%), not the median: " .. tostring(bF.sell))
    local fmt = { coin = function(c) return tostring(c) end, profit = function(p) return tostring(p) end, pct = function() return "-" end }
    local lines = CB.SideLines(bN, "Blackwater", envN.cut, fmt)
    assert(lines[3]:find("AH cut 15%", 1, true) and lines[3]:find("-10", 1, true) and lines[5]:find("55", 1, true), lines[5])
end

function T.test_flips_cuts_direction_cap_stale()
    local ns = setup(nil, "Crafts")
    local M, CB = ns.Market, ns.Crafts
    local H = 3600
    -- buy on Blackwater at 120, sell on Alliance at 250: 250 x 0.95 = 237 - 120 = +117 each; 12 listed at <= 120
    local x = M.Flip({ key = "Neutral", min = 120, dist = { 120, 5, 120, 7, 150, 9 }, at = NOW - H }, { key = "Alliance", mv = 250, qty = 40, at = NOW }, NOW)
    assert(x.each == 117 and x.qty == 12 and x.total == 117 * 12 and x.cut == 0.05 and not x.warn, x.each)
    assert(M.Plain(M.FlipText(x)) == "Buy 12 on Blackwater at 1s 20c, sell on Alliance at 2s 50c: +1s 17c each after 5% cut (+14s 4c total)", M.Plain(M.FlipText(x)))
    -- the other way pays the neutral 15%: 250 x 0.85 = 212 - 200 = +12; a loss is nil
    assert(M.Flip({ key = "Alliance", min = 200 }, { key = "Neutral", mv = 250, qty = 9, at = NOW }, NOW).each == 12)
    assert(M.Flip({ key = "Alliance", min = 220 }, { key = "Neutral", mv = 250, qty = 9 }, NOW) == nil)
    -- qty cap 20; thin sell side and old scans are flagged
    assert(M.Flip({ key = "Neutral", min = 10, dist = { 10, 500 }, at = NOW }, { key = "Alliance", mv = 100, qty = 9, at = NOW }, NOW).total == 85 * 20)
    assert(M.Flip({ key = "Neutral", min = 10, at = NOW }, { key = "Alliance", mv = 100, qty = 2, at = NOW }, NOW).warn:find("under 3"))
    assert(M.Flip({ key = "Neutral", min = 10, at = NOW - 49 * H }, { key = "Alliance", mv = 100, qty = 9, at = NOW }, NOW).warn == "scan 2d old")
    -- the list: direction, unflagged first, missing scan
    local fac = { ah = "Alliance", at = NOW, items = { [1] = { min = 300, mv = 100, qty = 9 }, [2] = { min = 50, mv = 60, qty = 9 }, [3] = { min = 300, mv = 400, qty = 1 } } }
    local neu = { ah = "Neutral", at = NOW, items = { [1] = { min = 40, mv = 45, qty = 9 }, [2] = { min = 90, mv = 200, qty = 9 }, [3] = { min = 10, mv = 20, qty = 9 } } }
    local all = M.Flips(fac, neu, { t = NOW })
    assert(#all == 3 and all[1].id == 2 and all[1].buy == "Alliance" and all[2].id == 1 and all[2].buy == "Neutral" and all[3].id == 3 and all[3].warn, #all)
    local one = M.Flips(fac, neu, { t = NOW, dir = "toNeu" })
    assert(#one == 1 and one[1].id == 2, #one)
    local none, missing = M.Flips(fac, nil, {})
    assert(#none == 0 and missing == "Neutral")
    -- old scans: tag and header text
    assert(M.OldTag(NOW - 2 * H, NOW) == nil and M.OldTag(NOW - 50 * H, NOW) == "2d")
    assert(M.StaleText("Alliance", NOW - 50 * H, NOW) == "Alliance scan is 2 days old - prices may be wrong, scan again" and M.StaleText("Neutral", NOW, NOW) == nil)
    -- Crafts flip: reagent from the cheaper AH, product sold where it nets more
    local function env(key, cut, p) return { key = key, cut = cut, auction = function(id) return p[id] end } end
    local eF, eN = env("Alliance", 0.05, { [7] = 1000, [8] = 100 }), env("Neutral", 0.15, { [7] = 800, [8] = 40 })
    local b = CB.Breakdown({ i = 7, r = { 8, 3 } }, "Tailoring", CB.FlipEnv(eF, eN), {})
    assert(b.sell == 1000 and b.cut == 50 and b.cost == 120 and b.profit == 830, b.profit)
    assert(CB.FlipText({ i = 7 }, b, eF, eN, function(p) return "+" .. p end) == "Buy reagents on Blackwater, sell on Alliance: +830 each")
end

return T
