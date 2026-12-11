-- Browse.lua with a fake C_AuctionHouse: browse to results (query, our columns, sort), the item view for items and commodities,
-- a commodity ladder click sets the quantity and total, the buy aborts when the total rises, searches wait for the throttle.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local ENUM = { AuctionHouseFilter = { UsableOnly = 0, PoorQuality = 1, CommonQuality = 2, UncommonQuality = 3, RareQuality = 4, EpicQuality = 5, LegendaryQuality = 6 },
    AuctionHouseSortOrder = { Price = 0, Name = 1 } }
-- a fake AH: ready flag, a log of sent messages, canned results
local function fakeAH()
    local A = { ready = true, sent = {}, log = {} }
    _G.C_AuctionHouse = {
        IsThrottledMessageSystemReady = function() return A.ready end,
        SendBrowseQuery = function(q) A.sent[#A.sent + 1] = q end,
        GetBrowseResults = function() return {
            { itemKey = { itemID = 2589, itemLevel = 5 }, totalQuantity = 700, minPrice = 80 },
            { itemKey = { itemID = 2312, itemLevel = 18 }, totalQuantity = 3, minPrice = 675 } } end,
        GetItemKeyInfo = function(k) return ({ [2589] = { itemName = "Linen Cloth", quality = 1, isCommodity = true }, [2312] = { itemName = "Fine Leather Gloves", quality = 2, isCommodity = false } })[k.itemID] end,
        SendSearchQuery = function(k) A.sent[#A.sent + 1] = { search = k.itemID } end,
        GetNumCommoditySearchResults = function() return 3 end,
        GetCommoditySearchResultInfo = function(_, i) return ({ { unitPrice = 192, quantity = 205 }, { unitPrice = 194, quantity = 100 }, { unitPrice = 196, quantity = 179 } })[i] end,
        GetNumItemSearchResults = function() return 2 end,
        GetItemSearchResultInfo = function(_, i) return ({ { auctionID = 11, buyoutAmount = 675, bidAmount = 500, minBid = 500, timeLeft = 2, itemKey = { itemLevel = 18 }, quantity = 1 },
            { auctionID = 12, buyoutAmount = 900, minBid = 600, timeLeft = 3, quantity = 1 } })[i] end,
        PlaceBid = function(a, c) A.log[#A.log + 1] = "bid " .. a .. " " .. c end,
        MakeItemKey = function(id) return { itemID = id } end,
        StartCommoditiesPurchase = function(id, q) A.log[#A.log + 1] = "start " .. id .. " " .. q end,
        ConfirmCommoditiesPurchase = function(id, q) A.log[#A.log + 1] = "confirm " .. id .. " " .. q end,
        CancelCommoditiesPurchase = function() A.log[#A.log + 1] = "cancel" end,
    }
    _G.Enum = ENUM
    return A
end
local function load()
    Mock.reset()
    local A = fakeAH()
    _G.TorporSimCharDB = {}
    local ns = Mock.load("Json", "AH", "Market", "Shop", "Browse")
    ns.AH.open = true
    ns.Market.TSM = function(id) return id == 2589 and { market = 100 } or nil end
    ns.Wanted = function(id) return id == 2312 and { ep = 12.4 } or nil end
    return ns, A
end
local function done() _G.C_AuctionHouse, _G.Enum = nil, nil end

function T.test_browse_to_results()
    local ns, A = load()
    local B = ns.Browse
    B.V.catFilters = nil
    B.Search({ text = "cloth", minLevel = 5, usable = true, quality = 2, filters = { { classID = 7 } } })
    local q = A.sent[1]
    eq(q.searchString, "cloth"); eq(q.minLevel, 5); eq(q.itemClassFilters[1].classID, 7)
    eq(q.filters[1], ENUM.AuctionHouseFilter.UsableOnly); eq(#q.filters, 1 + 4, "usable + Uncommon..Legendary")
    eq(B.DB().recent[1], "cloth", "recent search kept")
    B.OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    local rows = B.V.rows
    eq(#rows, 2); eq(rows[1].name, "Linen Cloth", "lowest first"); eq(rows[1].tsm, 100); eq(rows[1].pct, -20, "20% under TSM market")
    eq(rows[2].ep, 12.4, "EP badge from the plan")
    B.Sort(rows, "avail", true); eq(rows[1].id, 2589)
    B.Sort(rows, "ep", true); eq(rows[1].id, 2312, "EP first"); B.Sort(rows, "name", false); eq(rows[1].name, "Fine Leather Gloves")
    eq(B.ToggleFav(2312), true); eq(B.DB().fav[2312], true)
    -- owner 2026-12-09: square category tiles, no WoW Token; a breadcrumb back up
    local cats = { { name = "WoW Token" }, { name = "Armor", subCategories = { { name = "Plate", subCategories = { { name = "Head" } } } } }, { name = "Trade Goods" }, { name = "Battle Pets" } }
    local top = B.Tiles(cats, {})
    eq(#top, 2, "only what Forever uses"); eq(top[1].name, "Armor"); assert(top[1].icon and top[1].kids)
    local sub, crumbs = B.Tiles(cats, top[1].path)
    eq(sub[1].name, "Plate"); eq(crumbs[1], "Armor"); eq(sub[1].icon, top[1].icon, "sub tiles keep the top icon")
    local _, c2 = B.Tiles(cats, sub[1].path); eq(table.concat(c2, " > "), "Armor > Plate")
    -- owner: each subcategory its own icon; siblings never share one unless a category has none of its own
    local function kids(names) local t = {} for i, n in ipairs(names) do t[i] = { name = n, subCategories = n == "Mail" and { { name = "Head" }, { name = "Chest" }, { name = "Hands" } } or nil } end return t end
    local cats2 = {
        { name = "Trade Goods", subCategories = kids({ "Parts", "Cloth", "Leather", "Metal & Stone", "Cooking", "Herb", "Enchanting", "Elemental", "Other" }) },
        { name = "Weapons", subCategories = kids({ "One-Handed Axes", "Two-Handed Axes", "Bows", "Guns", "One-Handed Maces", "Two-Handed Maces", "Polearms",
            "One-Handed Swords", "Two-Handed Swords", "Staves", "Fist Weapons", "Daggers", "Thrown", "Crossbows", "Wands", "Fishing Poles" }) },
        { name = "Armor", subCategories = kids({ "Plate", "Mail", "Leather", "Cloth", "Shields", "Miscellaneous" }) },
    }
    local function distinct(tiles, what)
        local seen = {}
        for _, t in ipairs(tiles) do
            if B.SubIcon(t.crumbs, t.name) then assert(not seen[t.icon], what .. ": " .. t.name .. " shares " .. tostring(t.icon) .. " with " .. tostring(seen[t.icon])); seen[t.icon] = t.name end
        end
        return seen
    end
    for _, top in ipairs(B.Tiles(cats2, {})) do
        local list, crumbs = B.Tiles(cats2, top.path)
        for _, t in ipairs(list) do t.crumbs = crumbs end
        distinct(list, top.name)
        for _, t in ipairs(list) do
            if t.kids then local l2, c2 = B.Tiles(cats2, t.path); for _, x in ipairs(l2) do x.crumbs = c2 end; distinct(l2, t.name); assert(l2[1].icon ~= t.icon, "slot icons under Mail") end
        end
    end
    local tg = B.Tiles(cats2, { 1 })
    assert(tg[3].icon ~= B.Tiles(cats2, { 3 })[3].icon, "Trade Goods > Leather is not the leather chest")
    local lr = B.LadderRows({ { unit = 192, qty = 205 }, { unit = 196, qty = 179 } })
    eq(lr[2].upTo, 384); eq(lr[2].total, 205 * 192 + 179 * 196, "running total per row")
    local lo = B.DetailLayout(700, 600); eq(lo.mode, "two", "both auction houses side by side"); assert(lo.chartH >= 90)
    eq(B.DetailLayout(300, 300).mode, "one")
    done()
end

function T.test_item_view_both_kinds_and_buyout()
    local ns, A = load()
    local B = ns.Browse
    B.OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    local gloves, cloth
    for _, r in ipairs(B.V.rows) do if r.id == 2312 then gloves = r else cloth = r end end
    B.Open(gloves); eq(B.V.item.commodity, false)
    B.OnEvent("ITEM_SEARCH_RESULTS_UPDATED")
    eq(#B.V.listings, 2); eq(B.V.listings[1].buyout, 675); eq(B.V.listings[1].level, 18)
    B.V.pick = 1; B.Buy(); eq(A.log[1], "bid 11 675", "one click, the buyout")
    B.V.pick = 2; B.Bid(); eq(A.log[2], "bid 12 600", "minimum bid")
    B.Open(cloth); eq(B.V.item.commodity, true)
    B.OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
    eq(#B.V.tiers, 3)
    done()
end

-- owner 2026-12-09: picking the 1s 96c row bought the 205 at 1s 92c first; the row now sets "up to here"
function T.test_commodity_row_sets_qty_and_guard()
    local ns, A = load()
    local B = ns.Browse
    local tiers = { { unit = 192, qty = 205 }, { unit = 194, qty = 100 }, { unit = 196, qty = 179 } }
    eq(B.UpTo(tiers, 3), 484, "everything up to and including the row")
    local l = B.Ladder(tiers, 484)
    eq(l.qty, 484); eq(l.total, 205 * 192 + 100 * 194 + 179 * 196); eq(l.top, 196)
    eq(B.Ladder(tiers, 1000).qty, 484, "only what is listed")
    B.OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    for _, r in ipairs(B.V.rows) do if r.id == 2589 then B.Open(r) end end
    B.OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
    B.V.qty = B.UpTo(B.V.tiers, 2)
    B.Buy(); eq(A.log[1], "start 2589 305")
    B.OnEvent("COMMODITY_PRICE_UPDATED", 193, 205 * 192 + 100 * 194 + 1) -- total rose by 1c
    eq(A.log[2], "cancel", "aborted above the shown total")
    B.Buy(); B.OnEvent("COMMODITY_PRICE_UPDATED", 193, 205 * 192 + 100 * 194)
    B.Buy(); eq(A.log[#A.log], "confirm 2589 305", "second click confirms at the shown total")
    done()
end

function T.test_throttle_queue()
    local ns, A = load()
    local B = ns.Browse
    A.ready = false
    B.Search({ text = "a" }); B.Search({ text = "b" })
    eq(#A.sent, 0, "waits for the AH"); assert(B.queue.waiting, "shows waiting")
    A.ready = true
    B.OnEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    eq(#A.sent, 1, "only the newest search"); eq(A.sent[1].searchString, "b"); eq(B.queue.waiting, nil)
    done()
end

return T
