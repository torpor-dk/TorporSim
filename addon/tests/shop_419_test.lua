-- owner 2026-12-09 round: John's buy advice (PriceRule.Advice / BuyAdvice), the item-info cache (a name when GetItemInfo is nil),
-- offline Browse from the last scan, Shopping "Clear all" behind a confirm, and the price chart hover.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local DAY = 86400
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

function T.test_buy_advice_wait_good_split_thin()
    Mock.reset()
    _G.TorporSimDB, _G.time = {}, function() return 100 * DAY end
    local ns = Mock.load("Json", "AH", "Market", "PriceRule")
    local R = ns.PriceRule
    local w = R.Advice({ lowest = 60, avg14 = 44, avg7 = 46, recent = 60, n = 10, tiers = { { unit = 60, qty = 500 } }, qty = 20 })
    eq(w.verdict, "wait"); eq(w.fair, 44)
    assert(plain(w.reason):find("Price jumped 36% in the last day; usually 44c. Wait or buy only what you need now.", 1, true), w.reason)
    local g = R.Advice({ lowest = 38, avg14 = 44, n = 10, tiers = { { unit = 38, qty = 500 } }, qty = 20 })
    eq(g.verdict, "buy"); assert(plain(g.reason):find("Good buy: 14% under the usual 44c", 1, true), g.reason)
    local s = R.Advice({ lowest = 40, avg14 = 44, n = 10, tiers = { { unit = 40, qty = 300 }, { unit = 42, qty = 263 }, { unit = 80, qty = 900 } }, qty = 1000 })
    eq(s.verdict, "split"); eq(s.n, 563); assert(plain(s.reason):find("buy 563 now", 1, true), s.reason)
    local t = R.Advice({ lowest = 40, avg14 = 44, n = 1 })
    eq(t.verdict, "thin"); assert(t.reason:find("Not enough history", 1, true))
    eq(R.Advice({ lowest = 40 }).verdict, "thin", "no average at all")
    -- through the AH store: scan points as history, the ladder from dist
    local A = ns.AH
    for k = 1, 5 do A.Save({ [7] = { min = 40, median = 44, qty = 9, mv = 44 } }, 100 * DAY - k * DAY, "Alliance", { [7] = { 40, 9 } }) end
    local a = R.BuyAdvice(7, "Alliance", 5)
    eq(a.verdict, "buy"); eq(a.fair, 44)
end

local function browse()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.time = function() return 100 * DAY end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetItemInfo = function() return nil end -- nothing loaded in the client
    _G.C_AuctionHouse = nil
    local ns = Mock.load("Json", "Panels", "AH", "Market", "Shop", "Browse")
    return ns
end

function T.test_name_from_the_cache_when_get_item_info_is_nil()
    local ns = browse()
    _G.GetItemInfo = function(id) if id == 2934 then return "Ruined Leather Scraps", nil, 1, 5, nil, nil, nil, nil, nil, 134343 end end
    assert(ns.Panels.Remember(2934), "seen at scan time")
    _G.GetItemInfo = function() return nil end
    local n, _, icon, q = ns.Panels.GetItem(2934)
    eq(n, "Ruined Leather Scraps"); eq(icon, 134343); eq(q, 1)
    eq(ns.Market.Info(2934), "Ruined Leather Scraps", "Market and Browse read the same helper")
    _G.C_Item = { GetItemNameByID = function(id) return id == 99 and "Name By ID" or nil end }
    eq(ns.Panels.GetItem(99), "Name By ID", "the client's name-by-id first")
    _G.C_Item = nil
end

function T.test_offline_browse_from_a_cached_scan()
    local ns = browse()
    local B, A = ns.Browse, ns.AH
    _G.TorporSimDB.itemCache = { [2589] = "1\t132889\t5\tLinen Cloth", [2592] = "1\t132911\t15\tWool Cloth" }
    A.Save({ [2589] = { min = 80, median = 90, qty = 700, mv = 85 }, [2592] = { min = 150, median = 160, qty = 40, mv = 155 } },
        100 * DAY - 3 * 3600, "Alliance", { [2589] = { 80, 200, 95, 500 } })
    A.open = nil
    assert(B.Search({ text = "linen" }), "a search works with the AH closed")
    eq(#B.V.rows, 1); eq(B.V.rows[1].name, "Linen Cloth"); eq(B.V.status, "1 results (offline)")
    B.Search({ text = "" }); eq(#B.V.rows, 2, "a category / empty search lists the scan")
    B.Open(B.V.rows[1].id == 2589 and B.V.rows[1] or B.V.rows[2])
    eq(#B.V.tiers, 2, "the last scan's ladder"); eq(B.V.tiers[2].unit, 95); eq(B.V.tiers[2].qty, 500)
    assert(B.OfflineScan().at == 100 * DAY - 3 * 3600)
    assert(B.MatchCat(7, 5, { { classID = 7, subClassID = 5 } }) and not B.MatchCat(2, 0, { { classID = 7 } }))
end

function T.test_clear_all_asks_first()
    Mock.reset()
    _G.TorporSimCharDB = {}
    local S = Mock.load("Shop").Shop
    local l = S.Lines(); l[1] = { id = 1, need = 2 }; l[2] = { id = 2, need = 3 }
    local shown
    _G.StaticPopupDialogs = {}
    _G.StaticPopup_Show = function(which, n) shown = { which, n } end
    assert(S.AskClearAll())
    eq(shown[2], 2); eq(#S.Lines(), 2, "nothing removed before Yes")
    eq(string.format(_G.StaticPopupDialogs[shown[1]].text, shown[2]), "Remove all 2 items from the shopping list?")
    _G.StaticPopupDialogs[shown[1]].OnAccept()
    eq(#S.Lines(), 0, "emptied on Yes")
    assert(not S.AskClearAll(), "an empty list asks nothing")
    _G.StaticPopupDialogs, _G.StaticPopup_Show = nil, nil
end

-- fake frames for the chart: anything unknown is a no-op
local function fr()
    return setmetatable({}, { __index = function(_, k)
        if k == "CreateFontString" or k == "CreateTexture" or k == "CreateLine" then return function() return fr() end end
        if k == "GetWidth" or k == "GetHeight" then return function() return 100 end end
        return function() end
    end })
end
function T.test_chart_hover_nearest_point_and_tooltip()
    Mock.reset()
    _G.time = function() return 100 * DAY end
    local M = Mock.load("Json", "Market").Market
    _G.CreateFrame = function() return fr() end
    local tip = { lines = {} }
    _G.GameTooltip = { SetOwner = function() end, SetText = function(_, t) tip.title = t end, Show = function() end, Hide = function() end,
        AddDoubleLine = function(_, a, b) tip.lines[#tip.lines + 1] = a .. ": " .. plain(b) end }
    local c = M.PriceChart(fr(), 300, 120)
    local mv = { { 97, 50, qty = 300, src = "your scan" }, { 98, 60, qty = 200, src = "guild: Bo Stone" }, { 99, 44, qty = 100, src = "your scan" } }
    local lb = { { 97, 45 }, { 98, 55 }, { 99, 40 } }
    c:Set(mv, lb)
    local plotW = 300 - 4 - 40
    local h = c:HoverAt(plotW * 0.55) -- just right of the middle point (day 98)
    eq(h.d, 98); eq(h.mv, 60); eq(h.lb, 55); eq(h.qty, 200); eq(h.src, "guild: Bo Stone")
    eq(c:HoverAt(plotW).d, 99, "the right edge: the last point"); eq(c:HoverAt(0).d, 97)
    tip.lines = {}; c:HoverAt(plotW * 0.5)
    eq(tip.title, os.date("!%d %b %H:%M", 98 * DAY))
    eq(table.concat(tip.lines, "|"), "Lowest buyout: 55c|Market value: 60c|Listed: 200|Source: guild: Bo Stone")
    -- reference labels pushed apart, x ticks between the ends
    local ys = M.SpreadYs({ 50, 45, 80 }, 11); eq(ys[2], 45); eq(ys[1], 56); eq(ys[3], 80)
    eq(#M.XTicks(90, 99, 3), 3)
    _G.CreateFrame, _G.GameTooltip = nil, nil
end

-- below vendor, both ways (owner 2026-12-09)
function T.test_vendor_floor_cut_deposit_both_ahs()
    Mock.reset()
    _G.TorporSimDB, _G.time = {}, function() return 100 * DAY end
    local ns = Mock.load("Json", "AH", "Market", "Sell", "PriceRule")
    local R = ns.PriceRule
    eq(R.Cut("Alliance"), 0.05); eq(R.Cut("Neutral"), 0.15)
    -- the deposit comes back with a sale: net = price after the cut; floor = vendor / (1 - cut), per unit
    eq(R.AHNet(300, "Alliance"), 285); eq(R.AHNet(1000, "Neutral"), 850)
    eq(R.VendorFloor(200, "Alliance"), math.ceil(200 / 0.95)); eq(R.VendorFloor(200, "Neutral"), math.ceil(200 / 0.85))
    assert(R.AHNet(R.VendorFloor(200, "Alliance"), "Alliance") >= 200 and R.AHNet(R.VendorFloor(200, "Alliance") - 1, "Alliance") < 200)
    eq(plain(R.VendorWarn(218, 200, "Alliance")), "Vendor pays 2s 18c, the AH gives you 1s 90c after the cut. Vendor it.")
    eq(R.VendorWarn(10, 500, "Alliance"), nil, "the AH pays more: no warning")
    -- Suggest never under vendor + cut when the market reaches the floor, and says so
    _G.GetItemInfo = function(id) if id == 7 then return "Thing", nil, 1, 5, nil, nil, nil, nil, nil, 1, 200 end end
    for k = 3, 1, -1 do ns.AH.Save({ [7] = { min = 90, median = 100, qty = 5, mv = 100 } }, 100 * DAY - k * DAY, "Alliance", nil) end
    ns.AH.Save({ [7] = { min = 200, median = 300, qty = 5, mv = 300 } }, 100 * DAY - 60, "Alliance", nil) -- lowest-1 under the floor, mv over it
    local p, s = R.Suggest(7, "Alliance")
    eq(p, R.VendorFloor(200, "Alliance")); eq(s.why, "vendor"); assert(plain(R.Reason(s)):find("vendor floor", 1, true))
    -- Silk Cloth at Blackwater (owner screenshot): vendor 1s 50c, market 1s, 15% cut -> Vendor it, no post at the floor
    _G.GetItemInfo = function(id) if id == 4306 then return "Silk Cloth", nil, 1, 20, nil, nil, nil, nil, nil, 1, 150 end end
    ns.AH.Save({ [4306] = { min = 100, median = 100, qty = 400, mv = 100 } }, 100 * DAY - 60, "Neutral", nil)
    eq(R.VendorFloor(150, "Neutral"), 177, "1s 50c / 0.85")
    p, s = R.Suggest(4306, "Neutral")
    eq(s.why, "vendorit"); assert(p < s.floor, "not floored: nobody buys at 1s 77c")
    eq(plain(R.Reason(s)), "Vendor it: the AH pays less than the vendor after the cut (vendor 1s 50c, the AH gives " .. plain(ns.Market.Coin(R.AHNet(p, "Neutral"))) .. " at " .. plain(ns.Market.Coin(p)) .. ")")
    -- the Post confirm: asks, posts only on Yes
    local shown, posted
    _G.StaticPopupDialogs = {}; _G.StaticPopup_Show = function(w, t) shown = { w, t } end
    assert(R.ConfirmBelowVendor(4306, 100, "Neutral", function() posted = true end))
    assert(not posted and shown[1] == "TORPORSIM_BELOW_VENDOR" and _G.StaticPopupDialogs.TORPORSIM_BELOW_VENDOR.text:find("List below vendor price anyway?", 1, true))
    _G.StaticPopupDialogs.TORPORSIM_BELOW_VENDOR.OnAccept(); assert(posted, "posted on Yes")
    eq(R.ConfirmBelowVendor(4306, 5000, "Neutral", function() end), false, "over vendor: no question")
    _G.StaticPopupDialogs, _G.StaticPopup_Show, _G.GetItemInfo = nil, nil, nil
    -- the Sell page's counts
    local S = ns.Sell
    local rows = { S.Calc({ qty = 3, price = 150, vendor = 200, depUnit = 60 }), S.Calc({ qty = 1, price = 5000, vendor = 10 }), { kind = "kept", vendorBetter = true, vendorTotal = 99 } }
    local n, t = S.VendorThese(rows); eq(n, 1); eq(t, 600)
    assert(plain(S.VendorWarn(rows[1], ns.Market.Coin)):find("^Vendor pays 2s, the AH gives you 1s 42c after the cut"), S.VendorWarn(rows[1], ns.Market.Coin))
end

function T.test_vendor_flip_detection()
    Mock.reset()
    local R = Mock.load("Json", "Market", "PriceRule").PriceRule
    local per, tot = R.Flip(200, 150, 4); eq(per, 50); eq(tot, 200, "no cut on vendoring, times the quantity")
    eq(R.Flip(200, 200, 1), nil); eq(R.Flip(nil, 5, 1), nil)
    -- the ladder: only units under vendor count
    local st = { items = { [1] = { min = 100 }, [2] = { min = 900 }, [3] = { min = 40 } }, dist = { [1] = { 100, 5, 150, 2, 300, 9 } } }
    local vend = { [1] = 200, [2] = 500, [3] = 60 }
    local list, total = R.Flips(st, function(id) return vend[id] end)
    eq(#list, 2); eq(list[1].id, 1); eq(list[1].n, 7); eq(list[1].profit, 5 * 100 + 2 * 50); eq(list[2].profit, 20); eq(total, 620)
    assert(plain(R.FlipChip(200, 150, 1)) == "Below vendor: buy and vendor for +50c")
    local txt = R.FlipsText(st and nil) -- no scan: nil
    eq(txt, nil)
end

-- Cheap upgrades: Planner.CheapList (fake current gear) narrowed to what is on the AH (fake scan), filters, and the page builds
function T.test_cheap_upgrades_from_the_planner_list_and_the_scan()
    local ns = browse()
    local B = ns.Browse
    local list = {
        { c = { id = 10, lvl = 20 }, g = 4.2, price = 5000, per = 8.4, slot = 1, replaces = 900 },
        { c = { id = 11, lvl = 24 }, g = 6.0, price = 20000, per = 3.0, slot = 5 },
        { c = { id = 12, lvl = 28 }, g = 9.0, price = 30000, per = 3.0, slot = 7 },
        { c = { id = 13, lvl = 18 }, g = 1.0, price = 900, per = 11.1, slot = 8 }, -- not on the AH
    }
    local scan = { items = { [10] = { min = 4800, qty = 2 }, [11] = { min = 19000, qty = 1 }, [12] = { min = 30000, qty = 1 } } }
    local rows = B.CheapRows(list, { scan = scan, level = 22, lvl = "now" })
    eq(#rows, 1, "usable now and listed"); eq(rows[1].id, 10); eq(rows[1].replaces, 900); eq(rows[1].lowest, 4800)
    rows = B.CheapRows(list, { scan = scan, level = 22, lvl = "soon" })
    eq(#rows, 2, "within 5 levels"); assert(rows[2].high, "above your level: greyed")
    eq(#B.CheapRows(list, { scan = scan, level = 60, lvl = "now", maxPrice = 20000 }), 2, "max price")
    eq(#B.CheapRows(list, { scan = scan, level = 60, boe = true, bind = function(id) return id == 12 and 2 or 1 end }), 1, "BoE only")
    eq(B.CheapRows(list, { scan = scan, level = 60 })[1].per, 8.4, "Planner's order kept (EP per gold first)")
    -- the page: Planner.CheapList through the latest scan, offline
    ns.Planner = { CheapList = function() return list end }
    ns.Level = { PlayerLevel = function() return 22 end }
    ns.AH.Save({ [10] = { min = 4800, median = 5000, qty = 2, mv = 5000 } }, 100 * DAY - 3600, "Alliance", nil)
    ns.AH.open = nil
    _G.CreateFrame = nil
    eq(B.BuildCheap(nil), nil, "no client frames: nothing built")
end

function T.test_cheap_sort_john_column_worn_known_and_row_click_detail()
    local ns = browse()
    local B = ns.Browse
    local rows = { { id = 1, per = 2, g = 5, price = 900, req = 40, adv = { verdict = "wait" } },
        { id = 2, per = 8, g = 1, price = 100, req = 30, adv = { verdict = "buy" } }, { id = 3, per = 5, g = 9, price = 5000, req = 44 } }
    local function ids() local t = {} for i, r in ipairs(rows) do t[i] = r.id end return table.concat(t, ",") end
    B.CheapSort(rows, "per", true); eq(ids(), "2,3,1", "EP per gold, best first (the default)")
    B.CheapSort(rows, "g", true); eq(ids(), "3,1,2")
    B.CheapSort(rows, "price", false); eq(ids(), "2,1,3")
    B.CheapSort(rows, "john", false); eq(ids(), "2,1,3", "buy, then wait, no advice last")
    B.CheapSort(rows, "name", false, function(id) return ({ "Cap", "Axe", "Boots" })[id] end); eq(ids(), "2,3,1")
    local t, tip = B.JohnCell({ verdict = "buy", reason = "Good buy: 14% under the usual 44c." })
    eq(plain(t), "Buy"); assert(t:find("^|cff4CC26A")); eq(tip, "John says buy: Good buy: 14% under the usual 44c.")
    eq(plain((B.JohnCell({ verdict = "wait", reason = "x" }))), "Wait"); eq(plain((B.JohnCell({ verdict = "thin" }))), "Thin")
    eq(B.JohnCell(nil), "", "no advice: empty")
    -- a worn item without known stats hides the row (the Planner would score it 0)
    assert(B.WornKnown(nil), "empty slot"); assert(B.WornKnown(5, "item:5:0:0:0:0:0:0", { stats = {} }, nil), "in the item table")
    assert(not B.WornKnown(5, "item:5:0:0:0:0:0:0", nil, nil), "unknown, no stats from the client")
    assert(not B.WornKnown(5, "item:5:0:0:0:0:0:1017", { stats = {} }, nil), "random suffix, stats not loaded")
    assert(B.WornKnown(5, "item:5:0:0:0:0:0:1017", nil, { ITEM_MOD_STAMINA_SHORT = 7 }), "the client's stats")
    -- the page with fake frames: a row click selects it and paints Market's detail of it
    local function fr()
        return setmetatable({}, { __index = function(t, k)
            if k == "CreateFontString" or k == "CreateTexture" then return function() return fr() end end
            if k == "GetHeight" or k == "GetWidth" then return function() return 500 end end
            return function() end
        end })
    end
    _G.CreateFrame = function() return fr() end
    local painted = {}
    ns.Market.Detail = function() local d = fr(); rawset(d, "SetItem", function(_, id) painted[#painted + 1] = id end); rawset(d, "Resize", function() end); return d end
    ns.Panels.NewList = function() return { fill = function(self) return self end, update = function() end } end
    ns.Planner = { CheapList = function() return { { c = { id = 10, lvl = 20 }, g = 4, price = 5000, per = 8, slot = 1 }, { c = { id = 11, lvl = 20 }, g = 6, price = 9000, per = 6, slot = 5 } } end }
    ns.Level = { PlayerLevel = function() return 22 end }
    ns.AH.Save({ [10] = { min = 4800, qty = 2, mv = 5000 }, [11] = { min = 9000, qty = 1, mv = 9000 } }, 100 * DAY - 60, "Alliance", nil)
    local pg = B.BuildCheap(fr())
    pg:Refresh()
    eq(#pg.C.rows, 2); eq(pg.C.rows[1].id, 10, "EP/g first")
    pg.Select(pg.C.rows[2])
    eq(pg.C.sel.id, 11); eq(painted[#painted], 11, "the detail shows the clicked item")
    _G.CreateFrame = nil
end

-- the embedded detail lays out to its pane (owner 2026-12-09: the right edge ran under the frame) and keeps its row's item over
-- the bag-hover focus
function T.test_detail_fits_its_pane_and_keeps_its_row()
    local ns = browse()
    local B, M = ns.Browse, ns.Market
    for _, w in ipairs({ 200, 300, 400 - B.INSET, 520 }) do
        local l = B.DetailLayout(w, 420)
        assert(l.dw <= w, w .. ": the detail is " .. l.dw .. " wide")
        if l.mode == "two" then assert(2 * l.pw + 12 <= l.dw) else assert(l.pw <= l.dw) end
    end
    local function fr() return setmetatable({}, { __index = function(_, k)
        if k == "CreateFontString" or k == "CreateTexture" or k == "CreateLine" then return function() return fr() end end
        return function() end end }) end
    _G.CreateFrame = function() return fr() end
    for _, w in ipairs({ 186, 280, 420 }) do -- the chart's reference labels end inside the chart
        local c = M.PriceChart(fr(), w, 120, w < 260)
        assert(c.box.x1 + 4 + c.box.rg - 2 <= w, w .. ": labels run to " .. (c.box.x1 + 4 + c.box.rg - 2))
        c:Resize(w + 40, 120); assert(c.box.x1 + 4 + c.box.rg - 2 <= w + 40)
    end
    -- the pinned item wins over M.focus (a bag hover) on redraw
    local got = {}
    local v = { IsVisible = function() return true end, SetItem = function(_, id) got[#got + 1] = id end, pin = 11 }
    local w = { IsVisible = function() return true end, SetItem = function(_, id) got[#got + 1] = id end }
    local keep = M.views; M.views = { v, w }
    M.focus = 3048; M.RefreshViews()
    eq(got[1], 11, "the selected row"); eq(got[2], 3048, "an unpinned view follows the hover")
    M.views = keep
    _G.CreateFrame = nil
end


-- UI harness 2026-12-11: at the default size Cheap upgrades' columns ran left into the sidebar ("Replaces", "EP" over Farm). The
-- columns that fit the list's width stay, least needed first to go (Slot, Replaces, Req, EP, John); Price and EP/g always stay.
function T.test_cheap_columns_fit_the_list_width()
    local ns = Mock.load("Json", "Panels", "AH", "Market", "Shop", "Browse")
    local B = ns.Browse
    local function need(vis) local w = B.CHEAP_ITEM_MIN + 30; for i, c in ipairs(B.CHEAP_COLS) do if vis[i] then w = w + c[2] + 4 end end return w end
    for _, w in ipairs({ 1200, 700, 500, 400, 300, 240, 120 }) do
        local vis = B.CheapCols(w)
        assert(vis[4] and vis[5], "Price and EP/g always: " .. w)
        assert(w < 340 or need(vis) <= w, "fits at " .. w .. ": " .. need(vis))
    end
    local all = B.CheapCols(1200); for i = 1, #B.CHEAP_COLS do assert(all[i], "wide: every column") end
    local narrow = B.CheapCols(400)
    assert(not narrow[1] and not narrow[2], "narrow: Slot and Replaces go first")
end

return T
