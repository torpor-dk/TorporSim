-- TorporSim: Market tab > "Browse": normal auction house shopping inside our window (owner 2026-12-09), the stock Browse Auctions
-- panel's pattern in our style: a search box with filters, the game's own category tree (AuctionCategories, not a list of ours),
-- results with our columns (market value = cheapest 15%, TSM, % vs market, EP when the plan wants it), favourites and recent
-- searches per character, and an item view: listings with Buyout / Bid for items, the price ladder and a quantity for commodities,
-- next to our price chart. Commodities always buy the cheapest units first (the game fills from the bottom): clicking a ladder row
-- sets the quantity to everything up to and including it. Buying goes through Shop.Buyer (ask the price, confirm; aborts above the
-- shown total). Every search waits for C_AuctionHouse.IsThrottledMessageSystemReady. Nothing here touches the AH window itself.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local B = {}
ns.Browse = B

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local floor, max, min = math.floor, math.max, math.min
B.RECENT = 8
B.QUALITY = { "PoorQuality", "CommonQuality", "UncommonQuality", "RareQuality", "EpicQuality", "LegendaryQuality" } -- Enum.AuctionHouseFilter names, quality 0..5

---------------------------------------------------------------- throttle queue (pure; api.ready() -> bool)
-- send(fn): now when the AH takes messages, else the newest waits (an older waiting search is replaced) until Ready()
function B.Queue(ready)
    local Q = { waiting = nil }
    function Q.Send(fn)
        if not ready or ready() then Q.waiting = nil; fn(); return true end
        Q.waiting = fn
        return false
    end
    function Q.Ready()
        local fn = Q.waiting
        if fn and (not ready or ready()) then Q.waiting = nil; fn(); return true end
        return false
    end
    return Q
end

---------------------------------------------------------------- categories (pure)
-- the browse query: s = {text, minLevel, maxLevel, usable, quality (lowest shown, 0..5), filters (a category's)}; E = Enum
function B.Query(s, E)
    local F = E and E.AuctionHouseFilter or {}
    local so = E and E.AuctionHouseSortOrder
    local q = { searchString = s.text or "", sorts = so and { { sortOrder = so.Price, reverseSort = false }, { sortOrder = so.Name, reverseSort = false } } or {}, filters = {} }
    if num(s.minLevel) then q.minLevel = num(s.minLevel) end
    if num(s.maxLevel) then q.maxLevel = num(s.maxLevel) end
    if s.usable and F.UsableOnly then q.filters[#q.filters + 1] = F.UsableOnly end
    for i, n in ipairs(B.QUALITY) do if F[n] and (i - 1) >= (num(s.quality) or 0) then q.filters[#q.filters + 1] = F[n] end end
    if type(s.filters) == "table" then q.itemClassFilters = s.filters end
    return q
end

---------------------------------------------------------------- results (pure)
-- raw: GetBrowseResults ({itemKey, totalQuantity, minPrice}); o.info(key) -> name, quality, icon; o.mv(id), o.tsm(id) -> copper;
-- o.ep(id) -> EP gain | true | nil; o.fav[id]. -> rows {id, key, name, q, icon, level, avail, min, mv, tsm, pct, ep, fav}
function B.Results(raw, o)
    local out = {}
    for _, r in ipairs(type(raw) == "table" and raw or {}) do
        local k = type(r) == "table" and r.itemKey
        local id = type(k) == "table" and num(k.itemID)
        if id then
            local n, q, ic = nil, nil, nil
            if o.info then n, q, ic = o.info(k) end
            local x = { id = id, key = k, name = n or ("#" .. id), q = num(q), icon = ic, level = num(k.itemLevel) or 0, avail = num(r.totalQuantity) or 0, min = num(r.minPrice) }
            x.mv = o.mv and num(o.mv(id)) or nil
            x.tsm = o.tsm and num(o.tsm(id)) or nil
            local ref = x.mv or x.tsm
            x.pct = (x.min and ref and ref > 0) and floor((x.min / ref - 1) * 100 + 0.5) or nil
            x.ep = o.ep and o.ep(id) or nil
            x.fav = o.fav and o.fav[id] and true or false
            out[#out + 1] = x
        end
    end
    return out
end
-- sort by a column; missing values last, ties by name
function B.Sort(rows, key, desc)
    local function v(r) local x = r[key]; if key == "ep" and x == true then return 0 end return x end
    table.sort(rows, function(a, b)
        local x, y = v(a), v(b)
        if x == nil or y == nil then if x == y then return (a.name or "") < (b.name or "") end return y == nil end
        if type(x) == "boolean" then x, y = x and 1 or 0, y and 1 or 0 end
        if x == y then return (a.name or "") < (b.name or "") end
        if desc then return x > y end
        return x < y
    end)
    return rows
end

---------------------------------------------------------------- commodity ladder (pure)
-- tiers {{unit, qty}} cheapest first. -> the cost of qty units: {qty (filled), total, avg, top (highest unit price touched)}
function B.Ladder(tiers, qty)
    local left, total, top, got = max(0, floor(num(qty) or 0)), 0, nil, 0
    for _, t in ipairs(tiers or {}) do
        if left <= 0 then break end
        local u, n = num(t.unit), num(t.qty) or 0
        if u and n > 0 then
            local take = min(left, n)
            total, got, left, top = total + take * u, got + take, left - take, u
        end
    end
    return { qty = got, total = total, avg = got > 0 and total / got or nil, top = top }
end
-- clicking ladder row i: everything up to and including it (the game buys the cheapest first anyway)
function B.UpTo(tiers, i)
    local n = 0
    for j = 1, min(i, #(tiers or {})) do n = n + (num(tiers[j].qty) or 0) end
    return n
end
B.TIME = { [0] = "< 30 min", [1] = "30 min - 2 h", [2] = "2 - 12 h", [3] = "12 - 48 h" }

---------------------------------------------------------------- client
local function cdb()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    c.browse = type(c.browse) == "table" and c.browse or {}
    c.browse.fav = type(c.browse.fav) == "table" and c.browse.fav or {}
    c.browse.recent = type(c.browse.recent) == "table" and c.browse.recent or {}
    return c.browse
end
B.DB = cdb
function B.Remember(text)
    if type(text) ~= "string" or text == "" then return end
    local r = cdb().recent
    for i = #r, 1, -1 do if r[i] == text then table.remove(r, i) end end
    table.insert(r, 1, text)
    while #r > B.RECENT do table.remove(r) end
end
function B.ToggleFav(id) local f = cdb().fav; if f[id] then f[id] = nil else f[id] = true end; return f[id] or false end

local function AHC() local C = _G.C_AuctionHouse; return type(C) == "table" and C or nil end
local queue
function B.Waiting() return queue and queue.waiting and true or false end
queue = B.Queue(function() local C = AHC(); if not (C and C.IsThrottledMessageSystemReady) then return true end return pc(C.IsThrottledMessageSystemReady) and true or false end)
B.queue = queue
-- the state of the page; tests read it
local V = { s = { text = "", quality = 0 }, open = {}, rows = {}, sort = "min", desc = false, tiers = {}, listings = {}, qty = 1, status = "" }
B.V = V

local function itemInfo(k)
    local C = AHC()
    local t = C and C.GetItemKeyInfo and pc(C.GetItemKeyInfo, k)
    if type(t) == "table" and t.itemName then return t.itemName, t.quality, t.iconFileID, t.isCommodity end
    local M = ns.Market
    if M and M.Info then local n, ic, q = M.Info(k.itemID); return n, q, ic end
end
local function prices()
    local CB, A, M = ns.Crafts, ns.AH, ns.Market
    local key = A and A.open and A.openKey or (A and A.Mine and pc(A.Mine))
    local env = CB and CB.Env and CB.Env(CB.Data and CB.Data(), CB.MyRanks and CB.MyRanks() or {}, key)
    return { mv = env and env.auction or nil, tsm = function(id) local t = M and M.TSM and pc(M.TSM, id); return type(t) == "table" and t.market or nil end }
end
local function ep(id)
    local w = ns.Wanted and pc(ns.Wanted, id)
    if not w then return nil end
    return num(w.ep) or true
end

---------------------------------------------------------------- offline (owner 2026-12-09): Browse from the last scan, AH closed
-- the newest scan of this realm's faction and Blackwater auction houses: {items = {[id] = {min, qty, mv}}, dist = ladders, at, ah}
function B.OfflineScan()
    local A = ns.AH
    if not (A and A.Latest) then return nil end
    local best
    for _, k in ipairs({ (A.Mine and pc(A.Mine)) or "Alliance", "Neutral" }) do
        local st = pc(A.Latest, k)
        if type(st) == "table" and type(st.items) == "table" and (not best or (num(st.at) or 0) > (num(best.at) or 0)) then best = st end
    end
    return best
end
-- an AuctionCategories filter list matches an item class / subclass (inventory type is not checked offline: ponytail, an armour
-- slot tile shows the whole armour type until the AH is open)
function B.MatchCat(classID, subID, filters)
    if type(filters) ~= "table" or #filters == 0 then return true end
    for _, f in ipairs(filters) do
        if type(f) == "table" and f.classID == classID and (f.subClassID == nil or f.subClassID == subID) then return true end
    end
    return false
end
-- browse rows from a saved scan: s = {text, quality, filters}; info(id) -> name, quality; class(id) -> classID, subClassID
function B.OfflineRaw(st, s, info, class)
    local out, text = {}, tostring(s and s.text or ""):lower()
    for id, it in pairs(type(st) == "table" and st.items or {}) do
        id = num(id)
        if id and type(it) == "table" and num(it.min) then
            local n, q = info(id)
            local ok = text == "" or (n and n:lower():find(text, 1, true)) or tostring(id) == text
            if ok and (s.quality or 0) > 0 then ok = q and q >= s.quality end
            if ok and s.filters then local c, sc = class(id); ok = B.MatchCat(c, sc, s.filters) end
            if ok then out[#out + 1] = { itemKey = { itemID = id, itemLevel = 0 }, totalQuantity = num(it.qty) or 0, minPrice = it.min } end
        end
    end
    return out
end
-- the ladder of the last scan: dist[id] = flat {unit, qty, unit, qty, ...} -> {{unit, qty}}
function B.Tiers(d)
    local t = {}
    for i = 1, #(type(d) == "table" and d or {}) - 1, 2 do t[#t + 1] = { unit = d[i], qty = d[i + 1] } end
    return t
end
local function offInfo(id) local M = ns.Market; if M and M.Info then local n, _, q = M.Info(id); return n, q end end
local function offClass(id)
    local fi = (_G.C_Item and _G.C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
    if not fi then return nil end
    local ok, _, _, _, _, _, c, sc = pcall(fi, id)
    if ok then return c, sc end
end
local function isOpen() return ns.AH and ns.AH.open and true or false end
function B.OfflineSearch(s, ids)
    local st = B.OfflineScan()
    if not st then V.status = L["No scan yet: open the auction house and Scan once"]; return B.Changed() end
    local raw
    if ids then raw = {}; for id in pairs(ids) do local it = st.items[id]; if type(it) == "table" and num(it.min) then raw[#raw + 1] = { itemKey = { itemID = id, itemLevel = 0 }, totalQuantity = num(it.qty) or 0, minPrice = it.min } end end
    else raw = B.OfflineRaw(st, s, offInfo, offClass) end
    local p = prices()
    V.item, V.offline = nil, st
    V.rows = B.Sort(B.Results(raw, { info = itemInfo, mv = p.mv, tsm = p.tsm, ep = ep, fav = cdb().fav }), V.sort, V.desc)
    V.status = string.format(L["%d results (offline)"], #V.rows)
    B.Changed()
    return true
end

-- "Vendor flips" (owner 2026-12-09): the last scan's listings under the vendor price, the most profit first (units under vendor
-- count, from the ladder; vendoring has no cut)
function B.VendorFlips()
    local R, st = ns.PriceRule, B.OfflineScan()
    if not (R and R.Flips and st) then V.status = L["No scan yet: open the auction house and Scan once"]; return B.Changed() end
    local flips, total = R.Flips(st)
    local ids, by = {}, {}
    for _, f in ipairs(flips) do ids[f.id], by[f.id] = true, f end
    B.OfflineSearch(nil, ids)
    for _, r in ipairs(V.rows) do r.flipN = by[r.id] and by[r.id].n or 1; r.flip = by[r.id] and by[r.id].profit or 0 end
    table.sort(V.rows, function(a, b) return a.flip > b.flip end)
    V.status = string.format(L["%d vendor flips, +%s"], #flips, (ns.Market and ns.Market.Coin(total) or tostring(total)))
    B.Changed()
    return flips, total
end

-- searches (all through the throttle queue)
function B.Search(s)
    if not isOpen() then if type(s.text) == "string" and s.text ~= "" then B.Remember(s.text) end return B.OfflineSearch(s) end
    local C = AHC()
    if not (C and C.SendBrowseQuery) then V.status = L["This client has no C_AuctionHouse.SendBrowseQuery"]; return false end
    if type(s.text) == "string" and s.text ~= "" then B.Remember(s.text) end
    V.item, V.status = nil, L["Waiting for the AH..."]
    queue.Send(function() if pcall(C.SendBrowseQuery, B.Query(s, _G.Enum)) then V.status = L["Searching..."] end end)
    B.Changed()
    return true
end
function B.Favourites()
    if not isOpen() then return B.OfflineSearch(nil, cdb().fav) end
    local C = AHC()
    if not (C and C.SearchForItemKeys and C.MakeItemKey) then V.status = L["This client has no C_AuctionHouse.SearchForItemKeys"]; return B.Changed() end
    local keys = {}
    for id in pairs(cdb().fav) do local k = pc(C.MakeItemKey, id); if k then keys[#keys + 1] = k end end
    if #keys == 0 then V.status = L["No favourites yet: star an item in the results"]; return B.Changed() end
    V.item, V.status = nil, L["Waiting for the AH..."]
    queue.Send(function() if pcall(C.SearchForItemKeys, keys, {}) then V.status = L["Searching..."] end end)
    B.Changed()
end
function B.ReadResults()
    local C = AHC()
    local raw = C and C.GetBrowseResults and pc(C.GetBrowseResults) or {}
    local p = prices()
    V.rows = B.Sort(B.Results(raw, { info = itemInfo, mv = p.mv, tsm = p.tsm, ep = ep, fav = cdb().fav }), V.sort, V.desc)
    V.status = string.format(L["%d results"], #V.rows)
end
-- the item view: one item's listings (items) or price ladder (commodities)
function B.Open(row)
    if not isOpen() then -- offline: the last scan's ladder; nothing can be bought
        local st = V.offline or B.OfflineScan()
        V.item, V.listings, V.pick, V.qty = row, {}, nil, 1
        V.item.commodity = true
        V.tiers = B.Tiers(st and type(st.dist) == "table" and st.dist[row.id])
        local M = ns.Market
        if M and M.SetFocus then pcall(M.SetFocus, row.id) end
        return B.Changed()
    end
    V.offline = nil
    local C = AHC()
    if not (C and C.SendSearchQuery) then V.status = L["This client has no C_AuctionHouse.SendSearchQuery"]; return B.Changed() end
    local _, _, _, isC = itemInfo(row.key)
    V.item, V.tiers, V.listings, V.pick, V.qty = row, {}, {}, nil, 1
    V.item.commodity = isC
    if isC == nil then local s = select(8, pc(ns.Compat and ns.Compat.ItemInfo or _G.GetItemInfo, row.id)); V.item.commodity = (num(s) or 1) > 1 end
    local E = _G.Enum and _G.Enum.AuctionHouseSortOrder
    queue.Send(function() pc(C.SendSearchQuery, row.key, E and { { sortOrder = E.Price, reverseSort = false } } or {}, true) end)
    local M = ns.Market
    if M and M.SetFocus then pcall(M.SetFocus, row.id) end
    B.Changed()
end
function B.ReadCommodity(id)
    local C, out = AHC(), {}
    for i = 1, min(num(pc(C.GetNumCommoditySearchResults, id)) or 0, 100) do
        local r = pc(C.GetCommoditySearchResultInfo, id, i)
        if type(r) == "table" and num(r.unitPrice) then out[#out + 1] = { unit = r.unitPrice, qty = num(r.quantity) or 0, mine = (num(r.numOwnerItems) or 0) > 0 } end
    end
    V.tiers = out
end
function B.ReadItems(key)
    local C, out = AHC(), {}
    for i = 1, min(num(pc(C.GetNumItemSearchResults, key)) or 0, 100) do
        local r = pc(C.GetItemSearchResultInfo, key, i)
        if type(r) == "table" and num(r.auctionID) then
            out[#out + 1] = { auction = r.auctionID, buyout = num(r.buyoutAmount), bid = num(r.bidAmount), minBid = num(r.minBid), time = num(r.timeLeft),
                level = type(r.itemKey) == "table" and num(r.itemKey.itemLevel) or nil, qty = num(r.quantity) or 1, mine = r.containsOwnerItem and true or false }
        end
    end
    V.listings = out
end
local buyer
function B.Buyer()
    buyer = buyer or (ns.Shop and ns.Shop.Buyer and ns.Shop.Buyer(ns.Shop.ClientAPI(), function(id, qty) if ns.Shop.Won then ns.Shop.Won(id, qty, "buy") end; if V.item then B.Open(V.item) end end))
    return buyer
end
-- the purchase row for Shop.Buyer: qty from the ladder, never above the units and total shown
function B.CommodityRow(item, tiers, qty)
    local l = B.Ladder(tiers, qty)
    if l.qty <= 0 then return nil, l end
    return { line = { id = item.id }, toBuy = l.qty, maxEach = l.top, maxTotal = l.total }, l
end
function B.Buy()
    local A = ns.AH
    if not (A and A.open) then V.status = L["Open the auction house to buy"]; return B.Changed() end
    if pc(_G.InCombatLockdown) then V.status = L["Not in combat"]; return B.Changed() end
    local it = V.item
    if not it then return end
    if it.commodity then
        local bu = B.Buyer()
        if not bu then return end
        local row = bu.state == "idle" and B.CommodityRow(it, V.tiers, V.qty) or nil
        pcall(bu.Click, row or (bu.state ~= "idle" and {} or nil), false)
        V.status = bu.msg or ""
    else
        local l = V.pick and V.listings[V.pick]
        local C = AHC()
        if not (l and l.buyout and C and C.PlaceBid) then V.status = L["Pick a listing with a buyout first"]; return B.Changed() end
        if pcall(C.PlaceBid, l.auction, l.buyout) then V.status = L["Buyout sent"] end
    end
    B.Changed()
end
function B.Bid()
    local l = V.pick and V.listings[V.pick]
    local C = AHC()
    if not (ns.AH and ns.AH.open) or pc(_G.InCombatLockdown) then return end
    if not (l and l.minBid and C and C.PlaceBid) then V.status = L["Pick a listing first"]; return B.Changed() end
    if pcall(C.PlaceBid, l.auction, l.minBid) then V.status = L["Bid sent"] end
    B.Changed()
end
function B.OnEvent(e, a1, a2)
    if e == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then queue.Ready()
    elseif e == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or e == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then if not V.item then B.ReadResults() end
    elseif e == "COMMODITY_SEARCH_RESULTS_UPDATED" then if V.item and V.item.id == num(a1) then B.ReadCommodity(V.item.id) end
    elseif e == "ITEM_SEARCH_RESULTS_UPDATED" then if V.item and not V.item.commodity then B.ReadItems(V.item.key) end
    elseif e == "AUCTION_HOUSE_CLOSED" then queue.waiting = nil; if buyer then pcall(buyer.Reset) end
    end
    if buyer then pcall(buyer.Event, e, a1, a2); if e == "COMMODITY_PRICE_UPDATED" or e == "COMMODITY_PURCHASE_FAILED" then V.status = buyer.msg or V.status end end
    B.Changed()
end
function B.Changed() if B.page and B.page:IsVisible() then pcall(B.page.Paint) end end

---------------------------------------------------------------- categories as tiles (pure)
-- the top level the owner wants (2026-12-09): no WoW Token, nothing Forever has no use for. name pattern -> icon
B.TOP = {
    { "^Weapon", "INV_Sword_04" }, { "^Armor", "INV_Chest_Plate01" }, { "^Container", "INV_Misc_Bag_08" }, { "^Consumable", "INV_Potion_51" },
    { "^Trade Goods", "INV_Fabric_Silk_01" }, { "^Projectile", "INV_Ammo_Arrow_02" }, { "^Ammo", "INV_Ammo_Arrow_02" }, { "^Quiver", "INV_Misc_Quiver_09" },
    { "^Recipe", "INV_Scroll_03" }, { "^Reagent", "INV_Misc_Dust_02" }, { "^Quest", "INV_Misc_Note_01" }, { "^Misc", "INV_Misc_Gear_01" },
}
local function topIcon(name) for _, t in ipairs(B.TOP) do if name:find(t[1]) then return "Interface\\Icons\\" .. t[2] end end end
-- subcategory icons (owner 2026-12-09: not the parent's icon on every tile). Per top category: name pattern -> a representative
-- item (its icon from the client) or an icon name. Slots under an armour type get slot icons.
B.SUB = {
    Trade = { { "^Parts", 4359, "INV_Gizmo_02" }, { "^Cloth", 2589, "INV_Fabric_Linen_01" }, { "^Leather", 2318, "INV_Misc_LeatherScrap_03" },
        { "^Metal", 2770, "INV_Ore_Copper_01" }, { "^Cooking", 769, "INV_Misc_Food_14" }, { "^Herb", 2447, "INV_Misc_Flower_02" },
        { "^Enchant", 10940, "INV_Enchant_DustStrange" }, { "^Elemental", 7078, "INV_Elemental_Primal_Fire" }, { "^Jewel", nil, "INV_Misc_Gem_01" } },
    Weapon = { { "^One%-Handed Axe", nil, "INV_Axe_01" }, { "^Two%-Handed Axe", nil, "INV_Axe_09" }, { "^One%-Handed Mace", nil, "INV_Mace_01" },
        { "^Two%-Handed Mace", nil, "INV_Hammer_05" }, { "^One%-Handed Sword", nil, "INV_Sword_04" }, { "^Two%-Handed Sword", nil, "INV_Sword_39" },
        { "^Polearm", nil, "INV_Spear_04" }, { "^Sta", nil, "INV_Staff_08" }, { "^Dagger", nil, "INV_Weapon_ShortBlade_01" }, { "^Fist", nil, "INV_Gauntlets_04" },
        { "^Bow", nil, "INV_Weapon_Bow_02" }, { "^Crossbow", nil, "INV_Weapon_Crossbow_02" }, { "^Gun", nil, "INV_Weapon_Rifle_01" },
        { "^Thrown", nil, "INV_ThrowingKnife_02" }, { "^Wand", nil, "INV_Wand_01" }, { "^Fishing", nil, "INV_Fishingpole_01" }, { "^Misc", nil, "INV_Misc_Bone_01" } },
    Armor = { { "^Plate", nil, "INV_Chest_Plate01" }, { "^Mail", nil, "INV_Chest_Chain_05" }, { "^Leather", nil, "INV_Chest_Leather_01" },
        { "^Cloth", nil, "INV_Chest_Cloth_21" }, { "^Shield", nil, "INV_Shield_06" }, { "^Libram", nil, "INV_Relics_LibramofHope" },
        { "^Idol", nil, "INV_Relics_IdolofRejuvenation" }, { "^Totem", nil, "INV_Relics_TotemofRebirth" }, { "^Cosmetic", nil, "INV_Shirt_01" },
        { "^Misc", nil, "INV_Jewelry_Ring_03" } },
    Slot = { { "^Head", nil, "INV_Helmet_01" }, { "^Neck", nil, "INV_Jewelry_Necklace_01" }, { "^Shoulder", nil, "INV_Shoulder_01" },
        { "^Chest", nil, "INV_Chest_Chain" }, { "^Robe", nil, "INV_Chest_Cloth_17" }, { "^Wrist", nil, "INV_Bracer_01" }, { "^Hand", nil, "INV_Gauntlets_01" },
        { "^Waist", nil, "INV_Belt_01" }, { "^Leg", nil, "INV_Pants_01" }, { "^Feet", nil, "INV_Boots_01" }, { "^Finger", nil, "INV_Jewelry_Ring_01" },
        { "^Trinket", nil, "INV_Misc_Gear_01" }, { "^Back", nil, "INV_Misc_Cape_01" }, { "^Cloak", nil, "INV_Misc_Cape_01" }, { "^Shirt", nil, "INV_Shirt_01" },
        { "^Tabard", nil, "INV_Shirt_Guildtabard_01" }, { "^Off", nil, "INV_Misc_Book_09" }, { "^Held", nil, "INV_Misc_Book_09" } },
}
local function itemIcon(id)
    local C = _G.C_Item
    local ok, ic = pcall(function() return C and C.GetItemIconByID and C.GetItemIconByID(id) or (_G.GetItemIcon and _G.GetItemIcon(id)) end)
    return ok and ic or nil
end
-- the icon of subcategory `name` under the path of names `crumbs` (top category first); nil: none of its own
function B.SubIcon(crumbs, name)
    local top = crumbs[1] or ""
    local list = top:find("^Trade") and B.SUB.Trade or top:find("^Weapon") and B.SUB.Weapon or top:find("^Armor") and (#crumbs >= 2 and B.SUB.Slot or B.SUB.Armor)
    for _, t in ipairs(list or {}) do
        if name:find(t[1]) then return (t[2] and itemIcon(t[2])) or ("Interface\\Icons\\" .. t[3]) end
    end
end
-- tiles at path (a list of indexes into the tree; {} = the top, whitelisted): {{name, icon, path, filters, kids}}; crumbs: names
function B.Tiles(cats, path)
    local level, icon, crumbs = cats, nil, {}
    for _, i in ipairs(path or {}) do
        local c = type(level) == "table" and level[i]
        if type(c) ~= "table" then return {}, crumbs end
        icon = (#crumbs == 0 and topIcon(c.name or "")) or B.SubIcon(crumbs, c.name or "") or icon
        crumbs[#crumbs + 1] = c.name
        level = c.subCategories
    end
    local out = {}
    for i, c in ipairs(type(level) == "table" and level or {}) do
        if type(c) == "table" and type(c.name) == "string" then
            local ic = #(path or {}) == 0 and topIcon(c.name) or B.SubIcon(crumbs, c.name) or icon
            if #(path or {}) > 0 or ic then
                local p = {}
                for k, v in ipairs(path or {}) do p[k] = v end
                p[#p + 1] = i
                out[#out + 1] = { name = c.name, icon = ic, path = p, filters = c.filters, kids = type(c.subCategories) == "table" and #c.subCategories > 0 }
            end
        end
    end
    return out, crumbs
end
-- ladder rows: price, quantity, the running quantity and total up to and including the row
function B.LadderRows(tiers)
    local out, n, t = {}, 0, 0
    for i, x in ipairs(tiers or {}) do
        n, t = n + (num(x.qty) or 0), t + (num(x.qty) or 0) * (num(x.unit) or 0)
        out[i] = { unit = x.unit, qty = x.qty, upTo = n, total = t, mine = x.mine }
    end
    return out
end

---------------------------------------------------------------- the page
local QMARK = "Interface\\Icons\\INV_Misc_QuestionMark"
local function coin(c) local M = ns.Market; return c and M and M.Coin and M.Coin(floor(c + 0.5)) or (c and tostring(floor(c)) .. "c") or "-" end
local function short(c) local M = ns.Market; return c and M and M.CoinShort and M.CoinShort(floor(c + 0.5)) or (c and tostring(floor(c)) .. "c") or "-" end
-- results columns (right of the name): key, label, width
B.COLS = { { "level", "Lvl", 30 }, { "avail", "Avail", 44 }, { "min", "Lowest", 78 }, { "mv", "Market", 52 }, { "tsm", "TSM", 52 }, { "pct", "%", 42 }, { "ep", "EP", 32 } }
local LEFT_W, TILE_W, TILE_H, PAD = 270, 84, 60, 8
B.LEFT_W = LEFT_W
-- the item view split: ladder/listings left, Market's detail (both auction houses, both charts) right -> lo for Detail.Resize
function B.DetailLayout(w, h)
    local M = ns.Market
    local fix = (M and M.PANEL_FIX) or 110
    local dw = math.max(200, floor(w)) -- its own width: never wider than the pane (owner 2026-12-09: right edge clipped)
    local free = (num(h) or 400) - 44 - ((M and M.SHARED_H) or 150) - 12
    if dw >= 2 * 250 + 12 then return { dw = dw, pw = floor((dw - 12) / 2), mode = "two", chartH = math.max(90, math.min(220, free - fix)) } end
    if free >= 2 * (fix + 60) + 8 then return { dw = dw, pw = dw, mode = "stack", chartH = math.min(180, floor((free - 8) / 2) - fix) } end
    return { dw = dw, pw = dw, mode = "one", chartH = math.max(60, math.min(220, free - fix - 20)) }
end
function B.Build(parent)
    local Th, P = ns.Theme, ns.Panels
    if not (_G.CreateFrame and Th and P and P.NewList) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetAllPoints()
    f.V = V
    V.path = V.path or {}
    -- top bar: search, Search, Filter; chips (Favourites, recent searches) under it; the filter strip when open
    local okS, box = pcall(_G.CreateFrame, "EditBox", nil, f, "InputBoxTemplate")
    if not okS then box = nil end
    local function run() V.s.text = box and box:GetText() or ""; V.s.filters = V.catFilters; B.Search(V.s) end
    if box then
        box:SetSize(220, 22); box:SetPoint("TOPLEFT", PAD + 4, -PAD); box:SetAutoFocus(false)
        box:SetScript("OnEnterPressed", function(self) self:ClearFocus(); run() end)
        box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    end
    local go = Th.Button(f, L["Search"], 76, run, true, 22); go:SetPoint("TOPLEFT", PAD + 232, -PAD)
    local fstrip = _G.CreateFrame("Frame", nil, f); fstrip:SetSize(560, 22); fstrip:Hide()
    local filt = Th.Button(f, L["Filter"], 64, function() fstrip:SetShown(not fstrip:IsShown()); f:Layout() end, false, 22); filt:SetPoint("LEFT", go, "RIGHT", 6, 0)
    local status = Th.Text(f, "", Th.C.muted); status:SetPoint("LEFT", filt, "RIGHT", 12, 0); status:SetPoint("RIGHT", f, "RIGHT", -PAD, 0); status:SetWordWrap(false)
    local pb = ns.AH and ns.AH.ProgressBar and ns.AH.ProgressBar(f, 420) -- scan / search progress over the status line
    if pb then pb:SetPoint("LEFT", filt, "RIGHT", 12, 0); pb:SetPoint("RIGHT", f, "RIGHT", -PAD, 0) end
    local chips = {}
    local chipBar = _G.CreateFrame("Frame", nil, f); chipBar:SetSize(600, 20); chipBar:SetPoint("TOPLEFT", PAD, -PAD - 28)
    local function chip(i)
        if chips[i] then return chips[i] end
        local b = Th.Button(chipBar, "", 60, nil, false, 20)
        b:SetScript("OnClick", function(self) if self.run then self.run() end end)
        chips[i] = b
        return b
    end
    fstrip:SetPoint("TOPLEFT", PAD, -PAD - 54)
    local lv = Th.Text(fstrip, L["Level"], Th.C.muted); lv:SetPoint("LEFT", 0, 0)
    local function lbox(x, field)
        local ok, eb = pcall(_G.CreateFrame, "EditBox", nil, fstrip, "InputBoxTemplate")
        if not ok then return end
        eb:SetSize(32, 20); eb:SetPoint("LEFT", x, 0); eb:SetAutoFocus(false); eb:SetNumeric(true)
        eb:SetScript("OnTextChanged", function(self) V.s[field] = num(self:GetText()) end)
        eb:SetScript("OnEnterPressed", function(self) self:ClearFocus(); run() end)
    end
    lbox(46, "minLevel"); lbox(88, "maxLevel")
    local usable = Th.Button(fstrip, "", 120, function() V.s.usable = not V.s.usable; f:Paint() end, false, 20); usable:SetPoint("LEFT", 130, 0)
    local QN = { "Poor", "Common", "Uncommon", "Rare", "Epic", "Legendary" }
    local qual = Th.Button(fstrip, "", 150, function() V.s.quality = ((V.s.quality or 0) + 1) % 5; f:Paint() end, false, 20); qual:SetPoint("LEFT", usable, "RIGHT", 6, 0)
    -- left: breadcrumb + category tiles
    local left = _G.CreateFrame("Frame", nil, f); left:SetWidth(LEFT_W)
    local crumb = Th.Button(left, "", LEFT_W, function()
        if #V.path > 0 then table.remove(V.path); V.catFilters = nil; f:Paint() end
    end, false, 22); crumb:SetPoint("TOPLEFT", 0, 0)
    crumb.tip = L["Back one level"]
    local tiles = {}
    local function tile(i)
        if tiles[i] then return tiles[i] end
        local t = _G.CreateFrame("Button", nil, left, "BackdropTemplate")
        t:SetSize(TILE_W, TILE_H)
        Th.Backdrop(t, Th.C.panel2 or Th.C.bg, Th.C.border)
        local hl = Th.Fill(t, { 1, 1, 1, 0.08 }, "HIGHLIGHT"); hl:SetAllPoints()
        t.sel = Th.Fill(t, { 0.94, 0.72, 0.22, 0.18 }, "BACKGROUND"); t.sel:SetAllPoints(); t.sel:Hide()
        t.icon = t:CreateTexture(nil, "ARTWORK"); t.icon:SetSize(28, 28); t.icon:SetPoint("TOP", 0, -7); t.icon:SetTexCoord(.08, .92, .08, .92)
        t.label = t:CreateFontString(nil, "OVERLAY", "TorporMuted"); t.label:SetPoint("BOTTOMLEFT", 3, 5); t.label:SetPoint("BOTTOMRIGHT", -3, 5)
        t.label:SetJustifyH("CENTER"); t.label:SetWordWrap(false)
        t:SetScript("OnClick", function(self)
            local d = self.d
            if not d then return end
            V.catFilters, V.catName = d.filters, d.name
            if d.kids then V.path = d.path end
            run()
        end)
        t:SetScript("OnEnter", function(self) local G = _G.GameTooltip; if G and self.d then G:SetOwner(self, "ANCHOR_RIGHT"); G:AddLine(self.d.name, 1, 1, 1); G:Show() end end)
        t:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
        tiles[i] = t
        return t
    end
    local noCats = Th.Text(left, L["Categories show once the auction house has been opened"], Th.C.muted); noCats:SetPoint("TOPLEFT", 0, -30); noCats:SetWidth(LEFT_W)
    -- right: results with sortable heads (26 px rows, the whole row clicks, selected state)
    local res = _G.CreateFrame("Frame", nil, f)
    local heads = {}
    local function headBtn(label, key, w)
        local b = Th.Button(res, L[label], w, function()
            if V.sort == key then V.desc = not V.desc else V.sort, V.desc = key, key ~= "name" and key ~= "min" and key ~= "pct" end
            B.Sort(V.rows, V.sort, V.desc); f:Paint()
        end, false, 18)
        heads[#heads + 1] = { b = b, key = key, label = label }
        return b
    end
    local nameHead = headBtn("Name", "name", 140); nameHead:SetPoint("TOPLEFT", 56, 0)
    local x = -26
    for i = #B.COLS, 1, -1 do local c = B.COLS[i]; local b = headBtn(c[2], c[1], c[3]); b:SetPoint("TOPRIGHT", x, 0); x = x - c[3] - 2 end
    local function resRow(p)
        local r = Th.Row(p, 26)
        r.sub:Hide(); r.val:Hide()
        r.star = Th.Button(r, "*", 18, function() local d = r.d; if d then d.fav = B.ToggleFav(d.id); f:Paint() end end, false, 18)
        r.star:SetPoint("LEFT", 4, 0); r.star.tip = L["Favourite (saved per character)"]
        r.icon:ClearAllPoints(); r.icon:SetSize(20, 20); r.icon:SetPoint("LEFT", r.star, "RIGHT", 6, 0)
        r.cols = {}
        local x2 = -4
        for i = #B.COLS, 1, -1 do
            local t = r:CreateFontString(nil, "OVERLAY", "TorporNum"); t:SetJustifyH("RIGHT"); t:SetWordWrap(false); t:SetWidth(B.COLS[i][3]); t:SetPoint("RIGHT", x2, 0)
            r.cols[i] = t; x2 = x2 - B.COLS[i][3] - 2
        end
        r.name:ClearAllPoints(); r.name:SetPoint("LEFT", r.icon, "RIGHT", 8, 0); r.name:SetPoint("RIGHT", r.cols[1], "LEFT", -6, 0); r.name:SetWidth(0)
        r:SetScript("OnClick", function(self) if self.d then V.selId = self.d.id; B.Open(self.d); f:Paint() end end)
        r:SetScript("OnEnter", function(self) local G = _G.GameTooltip; if G and self.d then G:SetOwner(self, "ANCHOR_RIGHT"); pcall(G.SetHyperlink, G, "item:" .. self.d.id); G:Show() end end)
        return r
    end
    local function resRender(r, i)
        local d = V.rows[i]
        r.d = d
        if d.name:sub(1, 1) == "#" then -- not loaded when read: the cache or the client may have it now (GET_ITEM_INFO_RECEIVED redraws)
            local M = ns.Market
            local n, ic, q
            if M and M.Info then n, ic, q = M.Info(d.id) end
            if n then d.name, d.icon, d.q = n, d.icon or ic, d.q or q end
        end
        r.icon:SetItem(d.icon or QMARK, d.q)
        local R = ns.PriceRule -- a listing under the vendor price: the green flip chip
        local chipT = R and R.FlipChip and R.FlipChip(R.VendorPrice(d.id), d.min, d.flipN or 1)
        r.name:SetText(d.name .. (chipT and ("  " .. chipT) or ""))
        local c = d.q and Th.QualityColor(d.q) or Th.C.text
        r.name:SetTextColor(c[1], c[2], c[3])
        r.star:SetText(d.fav and "|cffF0B938*|r" or "|cff5A5F6A*|r")
        local pct = d.pct and (d.pct <= -10 and string.format("|cff4CC26A%d%%|r", d.pct) or d.pct >= 25 and string.format("|cffD92B2B+%d%%|r", d.pct)
            or string.format("%s%d%%", d.pct > 0 and "+" or "", d.pct)) or "-"
        local vals = { d.level > 0 and tostring(d.level) or "", tostring(d.avail), coin(d.min), short(d.mv), short(d.tsm), pct,
            d.ep and ("|cffF0B938" .. (type(d.ep) == "number" and string.format("%.0f", d.ep) or L["plan"]) .. "|r") or "" }
        for k = 1, #B.COLS do r.cols[k]:SetText(vals[k]) end
        r.bg:SetShown(V.selId == d.id)
    end
    local rlist = P.NewList(res, "TorporSimBrowseResults", 10, 26, resRow, resRender, 0, -22, 400).fill(22, 0)
    local closed = Th.Text(res, L["Open the auction house to browse it here."], Th.C.muted); closed:SetPoint("TOPLEFT", 0, -28)
    local banner = Th.Text(f, "", { 0.94, 0.72, 0.22 }); banner:SetPoint("TOPRIGHT", -PAD, -PAD - 32); banner:SetJustifyH("RIGHT"); banner:SetWordWrap(false)
    -- the item view: ladder / listings left (with qty, Buy, Bid, Add to shopping list), Market's full detail right
    local iv = _G.CreateFrame("Frame", nil, f); iv:Hide()
    local LW = 300
    local back = Th.Button(iv, L["< Results"], 90, function() V.item = nil; if buyer then pcall(buyer.Reset) end; f:Paint() end, false, 22); back:SetPoint("TOPLEFT", 0, 0)
    local lhead = Th.Text(iv, "", Th.C.gold); lhead:SetPoint("TOPLEFT", 0, -30); lhead:SetWidth(LW)
    local LC = { { "Price", 92 }, { "Qty", 56 }, { "Up to", 56 }, { "Total", 84 } }
    local lh = {}
    for i, c in ipairs(LC) do
        local t = Th.Text(iv, L[c[1]], Th.C.muted); t:SetJustifyH("RIGHT"); t:SetWidth(c[2])
        lh[i] = t
    end
    local function placeHeads()
        local xx = 0
        for i, c in ipairs(LC) do lh[i]:ClearAllPoints(); lh[i]:SetPoint("TOPLEFT", xx, -48); xx = xx + c[2] + 4 end
    end
    placeHeads()
    local function lRow(p)
        local r = Th.Row(p, 22)
        r.icon:Hide(); r.sub:Hide(); r.val:Hide(); r.name:Hide()
        r.c = {}
        local xx = 0
        for i, c in ipairs(LC) do
            local t = r:CreateFontString(nil, "OVERLAY", "TorporNum"); t:SetJustifyH("RIGHT"); t:SetWidth(c[2]); t:SetPoint("LEFT", xx, 0); t:SetWordWrap(false)
            r.c[i] = t; xx = xx + c[2] + 4
        end
        r:SetScript("OnClick", function(self)
            if not self.i then return end
            if V.item and V.item.commodity then V.qty = B.UpTo(V.tiers, self.i) else V.pick = self.i end
            if buyer then pcall(buyer.Reset) end
            f:Paint()
        end)
        return r
    end
    local ladder = {}
    local function lRender(r, i)
        r.i = i
        if V.item and V.item.commodity then
            local t = ladder[i]
            r.c[1]:SetText(coin(t.unit)); r.c[2]:SetText(tostring(t.qty) .. (t.mine and " |cff9AA0AD*|r" or "")); r.c[3]:SetText(tostring(t.upTo)); r.c[4]:SetText(coin(t.total))
            r.bg:SetShown(V.qty >= t.upTo - t.qty + 1)
        else
            local l = V.listings[i]
            r.c[1]:SetText(l.buyout and coin(l.buyout) or L["no buyout"]); r.c[2]:SetText(tostring(l.qty))
            r.c[3]:SetText(l.level and ("ilvl " .. l.level) or ""); r.c[4]:SetText(L[B.TIME[l.time] or "?"])
            r.bg:SetShown(V.pick == i)
        end
    end
    local llist = P.NewList(iv, "TorporSimBrowseListings", 10, 22, lRow, lRender, 0, -64, LW).fill(nil, 96)
    llist.sf:ClearAllPoints(); llist.sf:SetPoint("TOPLEFT", 0, -64); llist.sf:SetPoint("BOTTOMLEFT", 0, 96); llist.sf:SetWidth(LW)
    local rule = Th.Text(iv, "", Th.C.muted); rule:SetPoint("BOTTOMLEFT", 0, 78); rule:SetWidth(LW); rule:SetWordWrap(false)
    local qtyL = Th.Text(iv, L["Quantity"], Th.C.muted); qtyL:SetPoint("BOTTOMLEFT", 0, 56)
    local okQ, qtyBox = pcall(_G.CreateFrame, "EditBox", nil, iv, "InputBoxTemplate")
    if okQ and qtyBox then
        qtyBox:SetSize(56, 20); qtyBox:SetPoint("LEFT", qtyL, "RIGHT", 10, 0); qtyBox:SetAutoFocus(false); qtyBox:SetNumeric(true)
        qtyBox:SetScript("OnEnterPressed", function(self) V.qty = max(1, num(self:GetText()) or 1); self:ClearFocus(); if buyer then pcall(buyer.Reset) end; f:Paint() end)
    else qtyBox = nil end
    local sum = Th.Text(iv, "", Th.C.text); sum:SetPoint("BOTTOMLEFT", 0, 36); sum:SetWidth(LW); sum:SetWordWrap(false)
    local buyB = Th.Button(iv, L["Buy"], 196, function() B.Buy() end, true, 26); buyB:SetPoint("BOTTOMLEFT", 0, 4)
    local bidB = Th.Button(iv, L["Bid"], 96, function() B.Bid() end, false, 26); bidB:SetPoint("LEFT", buyB, "RIGHT", 8, 0)
    local shopB = Th.Button(iv, L["Add to shopping list"], 140, function()
        local it = V.item; if it and ns.Shop and ns.Shop.AddItem then ns.Shop.AddItem(it.id, max(1, V.qty or 1), "manual") end
    end, false, 22); shopB:SetPoint("TOPLEFT", back, "TOPRIGHT", 8, 0)
    local detail = _G.CreateFrame("Frame", nil, iv); detail:SetPoint("TOPLEFT", LW + 24, 0); detail:SetPoint("BOTTOMRIGHT", -B.INSET, 0)
    local M0 = ns.Market
    local dv = M0 and M0.Detail and M0.Detail(detail, {}) -- with its header: icon, name, both auction houses, both charts, Link / Post
    if dv then dv:SetPoint("TOPLEFT") end
    local function sizeDetail()
        if not dv then return end
        local w, h = tonumber(detail:GetWidth()) or 0, tonumber(detail:GetHeight()) or 0
        if w < 100 then return end -- not laid out yet: OnSizeChanged calls again
        pcall(dv.Resize, B.DetailLayout(w, h))
        if V.item then dv.pin = V.item.id; pcall(dv.SetItem, dv, V.item.id) end
    end
    detail:SetScript("OnSizeChanged", sizeDetail)
    iv:SetScript("OnShow", sizeDetail)

    function f.Layout()
        local y = -PAD - 54 - (fstrip:IsShown() and 28 or 0)
        left:ClearAllPoints(); left:SetPoint("TOPLEFT", PAD, y); left:SetPoint("BOTTOM", f, "BOTTOM", 0, PAD)
        res:ClearAllPoints(); res:SetPoint("TOPLEFT", PAD + LEFT_W + 16, y); res:SetPoint("BOTTOMRIGHT", -PAD, PAD)
        iv:ClearAllPoints(); iv:SetPoint("TOPLEFT", PAD, y); iv:SetPoint("BOTTOMRIGHT", -PAD, PAD)
        f:Paint()
    end
    function f.Paint()
        pcall(function()
            local open = ns.AH and ns.AH.open
            status:SetText((queue.waiting and L["Waiting for the AH..."]) or V.status or "")
            usable:SetText(V.s.usable and L["Usable only: on"] or L["Usable only: off"])
            qual:SetText(string.format(L["Quality: %s+"], L[QN[(V.s.quality or 0) + 1]]))
            for _, h in ipairs(heads) do h.b:SetText(L[h.label] .. (V.sort == h.key and (V.desc and " v" or " ^") or "")) end
            -- chips: Favourites, then recent searches
            local n, cx = 0, 0
            local function addChip(text, fn, gold)
                n = n + 1
                local b = chip(n)
                b:SetText(gold and ("|cffF0B938" .. text .. "|r") or text); b.run = fn
                local fs = b.GetFontString and b:GetFontString()
                local w = math.min(160, math.floor((tonumber(fs and fs:GetStringWidth()) or #text * 6) + 20))
                b:SetWidth(w); b:ClearAllPoints(); b:SetPoint("LEFT", cx, 0); cx = cx + w + 6
                b:Show()
            end
            addChip("* " .. L["Favourites"], function() B.Favourites() end, true)
            addChip("|cff4CC26A" .. L["Vendor flips"] .. "|r", function() B.VendorFlips() end)
            for _, t in ipairs(cdb().recent) do if cx < 560 then addChip(t, function() if box then box:SetText(t) end; V.catFilters = nil; run() end) end end
            for i = n + 1, #chips do chips[i]:Hide() end
            -- tiles
            local cats = _G.AuctionCategories
            local list, crumbs = B.Tiles(type(cats) == "table" and cats or {}, V.path)
            noCats:SetShown(type(cats) ~= "table")
            crumb:SetText(#crumbs > 0 and ("< " .. table.concat(crumbs, " > ")) or L["All categories"])
            crumb:SetEnabled(#crumbs > 0)
            local cols = max(1, floor((LEFT_W + 6) / (TILE_W + 6)))
            for i, d in ipairs(list) do
                local t = tile(i)
                t.d = d
                t.icon:SetTexture(d.icon or QMARK); t.label:SetText(d.name)
                t.sel:SetShown(V.catName == d.name)
                t:ClearAllPoints(); t:SetPoint("TOPLEFT", ((i - 1) % cols) * (TILE_W + 6), -28 - floor((i - 1) / cols) * (TILE_H + 6))
                t:Show()
            end
            for i = #list + 1, #tiles do tiles[i]:Hide() end
            local off = not open and B.OfflineScan() or nil
            local A = ns.AH
            banner:SetText(off and string.format(L["Offline: from your scan %s ago, %s AH"], (A and A.Age and A.Age(off.at)) or (ns.Market and ns.Market.Age and ns.Market.Age((num(pc(_G.time)) or 0) - (off.at or 0))) or "?",
                L[(off.ah or off.faction) == "Neutral" and "Blackwater" or (off.ah or off.faction or "?")]) or "")
            go:SetEnabled((open or off) and true or false)
            closed:SetShown(not open and not off)
            local R = ns.PriceRule
            if V.item and (open or off) then
                res:Hide(); left:Hide(); iv:Show()
                local it = V.item
                if it.commodity then
                    lhead:SetText(L["Price ladder"])
                    LC[3][1], LC[4][1] = "Up to", "Total"
                    lh[3]:SetText(L["Up to"]); lh[4]:SetText(L["Total"])
                    ladder = B.LadderRows(V.tiers)
                    local l = B.Ladder(V.tiers, V.qty)
                    if qtyBox and not qtyBox:HasFocus() then qtyBox:SetText(tostring(V.qty)) end
                    qtyL:Show(); if qtyBox then qtyBox:Show() end
                    local adv = R and R.BuyAdvice and pc(R.BuyAdvice, it.id, off and (off.ah or off.faction) or nil, max(V.qty or 1, 1), V.tiers)
                    rule:SetText(adv and ((R.CHIP[adv.verdict] or "") .. "  " .. adv.reason) or L["Commodities always buy the cheapest first: a row click buys up to it"])
                    sum:SetText(l.qty > 0 and string.format(L["%d for %s (avg %s each)"], l.qty, coin(l.total), coin(l.avg)) or "")
                    local bu = buyer
                    buyB:SetText(bu and bu.state ~= "idle" and bu.text or string.format(L["Buy %d"], l.qty))
                    buyB:SetEnabled((open and l.qty > 0) and true or false); bidB:Hide()
                    buyB.tip = not open and L["Offline: open the auction house to buy"] or nil
                    llist.update(#ladder)
                else
                    lhead:SetText(L["Listings: pick one"])
                    lh[3]:SetText(L["Item level"]); lh[4]:SetText(L["Time left"])
                    qtyL:Hide(); if qtyBox then qtyBox:Hide() end
                    rule:SetText("")
                    local p = V.pick and V.listings[V.pick]
                    sum:SetText(p and string.format(L["Bid %s"], coin(p.bid or p.minBid)) or "")
                    buyB:SetText(p and p.buyout and string.format(L["Buyout %s"], coin(p.buyout)) or L["Buyout"])
                    buyB:SetEnabled((p and p.buyout) and true or false)
                    bidB:Show(); bidB:SetEnabled((p and p.minBid) and true or false)
                    llist.update(#V.listings)
                end
            else
                iv:Hide(); res:Show(); left:Show()
                rlist.update((open or off) and #V.rows or 0)
            end
        end)
    end
    B.page = f
    f:Layout()
    return f
end

---------------------------------------------------------------- Cheap upgrades (owner 2026-12-09: a Market entry)
-- columns: name | slot | replaces | EP | price | EP/g | req | John
B.CHEAP_COLS = { { "Slot", 64 }, { "Replaces", 110 }, { "EP", 40 }, { "Price", 84 }, { "EP/g", 46 }, { "Req", 30 }, { "John", 74 } }
B.CHEAP_ITEM_MIN = 110
-- -> {[i] = shown} for a list w px wide: least needed go first (Slot, Replaces, Req, EP, John); Price and EP/g always stay
function B.CheapCols(w)
    local shown, need = {}, B.CHEAP_ITEM_MIN + 30
    for i, c in ipairs(B.CHEAP_COLS) do shown[i] = true; need = need + c[2] + 4 end
    if (tonumber(w) or 0) <= 0 then return shown end -- not laid out yet: all, OnSizeChanged trims
    for _, i in ipairs({ 1, 2, 6, 3, 7 }) do
        if need <= w then break end
        shown[i] = false; need = need - B.CHEAP_COLS[i][2] - 4
    end
    return shown
end
-- Planner.CheapList (the Gear agent's EP-per-gold list) narrowed to what is on the auction house now (live, or the last scan when the
-- AH is closed), with John's buy advice. Nothing recomputed here.
B.SLOT_NAME = { [1] = "Head", [2] = "Neck", [3] = "Shoulder", [5] = "Chest", [6] = "Waist", [7] = "Legs", [8] = "Feet", [9] = "Wrist",
    [10] = "Hands", [11] = "Finger", [12] = "Finger", [13] = "Trinket", [14] = "Trinket", [15] = "Back", [16] = "Main hand", [17] = "Off hand", [18] = "Ranged" }
B.CHEAP_LVL = { { "now", "Usable now" }, { "soon", "Within 5 levels" } }
-- list: Planner.CheapList rows; o = {scan (AH store), level, lvl ("now" | "soon"), boe (only BoE), maxPrice, bind(id) -> bindType,
-- req(c) -> required level} -> rows {id, c, g, per, price, slot, replaces, req, high (above your level), listed}
function B.CheapRows(list, o)
    o = o or {}
    local items = type(o.scan) == "table" and type(o.scan.items) == "table" and o.scan.items or {}
    local lv, out = num(o.level) or 60, {}
    for _, x in ipairs(type(list) == "table" and list or {}) do
        local id = x.c and num(x.c.id)
        local it = id and items[id]
        local req = o.req and num(o.req(x.c)) or num(x.c and x.c.lvl) or 0
        local ok = type(it) == "table" and num(it.min) -- on the AH now
        if ok then ok = req <= lv + (o.lvl == "soon" and 5 or 0) end
        if ok and o.boe then ok = o.bind and o.bind(id) == 2 end
        if ok and num(o.maxPrice) then ok = x.price <= o.maxPrice end
        if ok then
            out[#out + 1] = { id = id, c = x.c, g = x.g, per = x.per, price = x.price, slot = x.slot, replaces = x.replaces, req = req,
                high = req > lv, lowest = num(it.min), listed = num(it.qty) or 0 }
        end
    end
    return out
end
-- John's column: the verdict only, coloured; the hover says why
B.JOHN = { buy = { "Buy", "4CC26A" }, wait = { "Wait", "FF9F1C" }, split = { "Split", "F0B938" }, thin = { "Thin", "9AA1AD" } }
function B.JohnCell(adv)
    local j = adv and B.JOHN[adv.verdict]
    if not j then return "", nil end
    return "|cff" .. j[2] .. L[j[1]] .. "|r", string.format(L["John says %s: %s"], L[j[1]]:lower(), adv.reason or "")
end
-- column sort: key "name" | "slot" | "replaces" | "g" | "price" | "per" | "req" | "john"; missing values last, ties by EP per gold
B.JOHN_ORDER = { buy = 1, split = 2, wait = 3, thin = 4 }
function B.CheapSort(rows, key, desc, nameOf)
    local function v(r)
        if key == "name" then return nameOf and nameOf(r.id) or r.id end
        if key == "replaces" then return r.replaces and (nameOf and nameOf(r.replaces) or r.replaces) or nil end
        if key == "slot" then return L[B.SLOT_NAME[r.slot] or ""] end
        if key == "john" then return r.adv and B.JOHN_ORDER[r.adv.verdict] or nil end
        return r[key]
    end
    table.sort(rows, function(a, b)
        local x, y = v(a), v(b)
        if x == nil or y == nil then if x ~= y then return x ~= nil end return (a.per or 0) > (b.per or 0) end
        if type(x) ~= type(y) then x, y = tostring(x), tostring(y) end
        if x ~= y then if desc then return x > y end return x < y end
        return (a.per or 0) > (b.per or 0)
    end)
    return rows
end
-- the worn item's stats are known (owner 2026-12-09: lvl 13-20 greens shown as upgrades over lvl 40 gear): the item table has it and
-- it is no random-suffix item, or the client gives its stats. Unknown -> the Planner scores it 0 and every candidate looks better.
function B.WornKnown(id, link, rec, stats)
    if not id then return true end -- empty slot: anything is an upgrade
    if type(stats) == "table" and next(stats) then return true end
    return rec ~= nil and not tostring(link or ""):find("item:%d+:%-?%d*:%-?%d*:%-?%d*:%-?%d*:%-?%d*:%-?[1-9]")
end
local function wornKnown(inv, id)
    local link = pc(_G.GetInventoryItemLink, "player", inv)
    local gs = (_G.C_Item and _G.C_Item.GetItemStats) or _G.GetItemStats
    local LV = ns.Level
    local rec = id and LV and LV.DB and (pc(LV.DB) or {})[id]
    return B.WornKnown(id, link, rec, link and gs and pc(gs, link))
end
B.INSET = 16 -- an embedded detail stays this far inside the window frame (its border and the scrollbar)
local function cheapScan()
    local A = ns.AH
    if A and A.open and A.Latest then local st = pc(A.Latest); if type(st) == "table" then return st end end
    return B.OfflineScan()
end
-- Cheap upgrades' detail width: the Market page's own list | detail split (M.Layout), so its shared detail (M.Detail) shows both
-- auction houses side by side wherever the Market page does (owner 2026-12-11); 400 without Market
function B.CheapDetailW(w, h)
    local M = ns.Market
    local dw = M and M.Layout and M.Layout(w, h).dw or 400
    -- the list keeps Item, Price, EP/g and John (B.CheapCols): the detail gives way, never below 280 px
    local keep = B.CHEAP_ITEM_MIN + 30 + 84 + 46 + 74 + 12
    return math.max(280, math.min(dw, (tonumber(w) or 0) - 30 - keep))
end
function B.BuildCheap(parent)
    local Th, P, M = ns.Theme, ns.Panels, ns.Market
    if not (Th and P and P.NewList and _G.CreateFrame) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent); f:SetAllPoints()
    local C = { st = { lvl = "now" }, rows = {} }
    f.C = C
    local function coinS(c) return c and M and M.Coin(c) or "-" end
    local function nameOf(id)
        local n, _, ic, q = P.GetItem(id) -- the client, else C_Item.GetItemNameByID, else the item cache (and a load request)
        return n or ("#" .. id), ic, q
    end
    -- filters
    local slotB = Th.Button(f, "", 110, function()
        local order, cur = { 0, 1, 3, 5, 6, 7, 8, 9, 10, 15, 2, 11, 13, 16, 17, 18 }, C.st.slot or 0
        for i, v in ipairs(order) do if v == cur then local nx = order[i % #order + 1]; C.st.slot = nx > 0 and nx or nil; break end end
        f:Refresh()
    end, false, 20); slotB:SetPoint("TOPLEFT", 4, -4)
    local lvlB = Th.Button(f, "", 120, function() C.st.lvl = C.st.lvl == "now" and "soon" or "now"; f:Refresh() end, false, 20); lvlB:SetPoint("LEFT", slotB, "RIGHT", 6, 0)
    local boeB = Th.Button(f, "", 90, function() C.boe = not C.boe; f:Refresh() end, false, 20); boeB:SetPoint("LEFT", lvlB, "RIGHT", 6, 0)
    local maxL = Th.Text(f, L["Max price"], Th.C.muted); maxL:SetPoint("LEFT", boeB, "RIGHT", 10, 0)
    local ok, maxBox = pcall(_G.CreateFrame, "EditBox", nil, f, "InputBoxTemplate")
    if not ok then maxBox = _G.CreateFrame("EditBox", nil, f) end
    maxBox:SetSize(70, 18); maxBox:SetAutoFocus(false); maxBox:SetPoint("LEFT", maxL, "RIGHT", 8, 0)
    maxBox:SetScript("OnEnterPressed", function(self) local Sh = ns.Shop; C.maxPrice = Sh and Sh.ParseCoin and Sh.ParseCoin(self:GetText()); self:ClearFocus(); f:Refresh() end)
    local banner = Th.Text(f, "", { 0.94, 0.72, 0.22 }); banner:SetPoint("TOPRIGHT", -B.INSET, -8); banner:SetJustifyH("RIGHT"); banner:SetWordWrap(false)
    local COLS = B.CHEAP_COLS
    local DETW = 400
    local head = _G.CreateFrame("Frame", nil, f); head:SetPoint("TOPLEFT", 0, -30); head:SetPoint("TOPRIGHT", -(DETW + 30), -30); head:SetHeight(14)
    C.sort, C.desc = "per", true -- EP per gold, best first
    local KEYS = { "slot", "replaces", "g", "price", "per", "req", "john" }
    local hbs = {}
    local function hbtn(text, key, w)
        local b = _G.CreateFrame("Button", nil, head); b:SetSize(w, 14)
        local t = Th.Text(b, L[text], Th.C.gold); t:SetAllPoints(); t:SetJustifyH(key == "name" and "LEFT" or "RIGHT")
        b.t, b.label, b.key = t, L[text], key
        b:SetScript("OnClick", function() if C.sort == key then C.desc = not C.desc else C.sort, C.desc = key, key ~= "name" and key ~= "slot" and key ~= "replaces" and key ~= "req" and key ~= "john" end; f:Refresh() end)
        hbs[#hbs + 1] = b
        return b
    end
    local hcols = {}
    for i = 1, #COLS do hcols[i] = hbtn(COLS[i][1], KEYS[i], COLS[i][2]) end
    local hn = hbtn("Item", "name", 160); hn:SetPoint("LEFT", 30, 0)
    -- the columns that fit the list's width (B.CheapCols), right-aligned; rows follow (UI harness: they ran into the sidebar)
    local shown, rows = B.CheapCols(0), {}
    local function place(objs)
        local x = -4
        for i = #COLS, 1, -1 do
            local o = objs[i]; o:ClearAllPoints()
            if shown[i] then o:SetPoint("RIGHT", x, 0); o:Show(); x = x - COLS[i][2] - 4 else o:Hide() end
        end
    end
    local function placeRow(r)
        place(r.cols)
        local first; for i = 1, #COLS do if shown[i] then first = r.cols[i]; break end end
        r.name:ClearAllPoints(); r.name:SetPoint("LEFT", r.icon, "RIGHT", 6, 0); r.name:SetPoint("RIGHT", first, "LEFT", -6, 0); r.name:SetWidth(0)
        if r.jb then r.jb:SetShown(shown[#COLS] and true or false) end
    end
    local function relayout()
        local w = tonumber(head:GetWidth()) or 0
        if w <= 0 then return end
        shown = B.CheapCols(w)
        place(hcols); hn:SetWidth(math.max(60, math.min(160, w - 30))); for _, r in ipairs(rows) do placeRow(r) end
    end
    head:SetScript("OnSizeChanged", relayout)
    local function paintHeads() for _, b in ipairs(hbs) do b.t:SetText(b.label .. (C.sort == b.key and (C.desc and " v" or " ^") or "")) end end
    local function makeRow(p)
        local r = Th.Row(p, 24)
        r.sub:Hide(); r.val:Hide()
        r.cols = {}
        for i = 1, #COLS do
            local t = r:CreateFontString(nil, "OVERLAY", "TorporNum"); t:SetJustifyH("RIGHT"); t:SetWordWrap(false); t:SetWidth(COLS[i][2])
            r.cols[i] = t
        end
        local jb = _G.CreateFrame("Button", nil, r); jb:SetAllPoints(r.cols[#COLS]); r.jb = jb
        rows[#rows + 1] = r; placeRow(r)
        jb:SetScript("OnEnter", function(self) local G = _G.GameTooltip; if G and r.johnTip then G:SetOwner(self, "ANCHOR_RIGHT"); G:SetText(r.johnTip, 1, 1, 1, 1, true); G:Show() end end)
        jb:SetScript("OnLeave", function() local G = _G.GameTooltip; if G then G:Hide() end end)
        jb:SetScript("OnClick", function() if r.d then f.Select(r.d) end end)
        r:SetScript("OnClick", function(self) if self.d then f.Select(self.d) end end)
        r:SetScript("OnEnter", function(self) local G = _G.GameTooltip; if G and self.d then G:SetOwner(self, "ANCHOR_RIGHT"); pcall(G.SetHyperlink, G, "item:" .. self.d.id); G:Show() end end)
        r:SetScript("OnLeave", function() local G = _G.GameTooltip; if G then G:Hide() end end)
        return r
    end
    local function render(r, i)
        local d = C.rows[i]
        r.d = d
        local n, ic, q = nameOf(d.id)
        r.icon:SetItem(ic or QMARK, q)
        r.name:SetText(n)
        local qc = q and Th.QualityColor(q) or Th.C.text
        r.name:SetTextColor(qc[1], qc[2], qc[3])
        local john, tip = B.JohnCell(d.adv)
        r.johnTip = tip
        local vals = { L[B.SLOT_NAME[d.slot] or "-"], d.replaces and (nameOf(d.replaces)) or "|cff9AA1AD" .. L["(empty)"] .. "|r",
            string.format("+%.1f", d.g), coinS(d.price), string.format("%.1f", d.per),
            (d.high and "|cff7A7F88" or "") .. tostring(d.req) .. (d.high and "|r" or ""), john }
        for k = 1, #COLS do r.cols[k]:SetText(vals[k]) end
        if r.bg then r.bg:SetShown(C.sel and C.sel.id == d.id) end
    end
    local list = P.NewList(f, "TorporSimCheapList", 10, 24, makeRow, render, 0, -46, 400)
    list.fill(DETW + 30, 34)
    local empty = Th.Text(f, "", Th.C.muted); empty:SetPoint("TOPLEFT", 6, -52)
    local hiddenT = Th.Text(f, "", Th.C.muted); hiddenT:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -(DETW + 30), 10)
    -- the detail on the right: Market's (chart, both AHs)
    local det = _G.CreateFrame("Frame", nil, f); det:SetPoint("TOPRIGHT", -B.INSET, -30); det:SetPoint("BOTTOMRIGHT", -B.INSET, 34); det:SetWidth(DETW)
    local dv = M and M.Detail and M.Detail(det, { buy = true })
    if dv then dv:SetPoint("TOPLEFT") end
    local function sizeDetail()
        if not dv then return end
        local h, w = tonumber(det:GetHeight()) or 0, tonumber(det:GetWidth()) or 0
        pcall(dv.Resize, B.DetailLayout(w >= 200 and w or DETW, h >= 100 and h or 420)) -- not laid out yet: sane sizes, OnSizeChanged fixes it
        if C.sel then dv.pin = C.sel.id; pcall(dv.SetItem, dv, C.sel.id) end
    end
    det:SetScript("OnSizeChanged", sizeDetail)
    -- the list | detail split follows the pane (B.CheapDetailW); the detail's OnSizeChanged lays it out again
    local function split()
        local w, h = tonumber(f:GetWidth()) or 0, tonumber(f:GetHeight()) or 0
        if w < 300 then return end
        local dw = B.CheapDetailW(w, h)
        det:SetWidth(dw)
        head:SetPoint("TOPRIGHT", -(dw + 30), -30)
        hiddenT:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -(dw + 30), 10)
        list.fill(dw + 30, 34)
    end
    f:SetScript("OnSizeChanged", split)
    split()
    -- a row click: select it and paint Market's detail of it (chart, both AHs)
    function f.Select(d) C.sel, C.detailId = d, d and d.id; sizeDetail(); f:Refresh() end
    f.detail = dv
    -- actions on the selected row
    local function buy() -- the Browse item view: its Buy is the hardware click
        local d = C.sel
        if not (d and ns.AH and ns.AH.open) then return false end
        if ns.UI and ns.UI.Open then pcall(ns.UI.Open, "browse") end
        B.Open({ id = d.id, key = { itemID = d.id, itemLevel = 0 }, name = (nameOf(d.id)) })
        return true
    end
    local function addToList() local d = C.sel; if d and ns.Shop and ns.Shop.AddItem then ns.Shop.AddItem(d.id, 1, "manual", L["Cheap upgrade"]) end end
    local buyB = Th.Button(f, L["Buy"], 80, buy, true, 24); buyB:SetPoint("BOTTOMLEFT", 4, 4)
    local shopB = Th.Button(f, L["Add to shopping list"], 140, addToList, false, 24)
    shopB:SetPoint("LEFT", buyB, "RIGHT", 6, 0)
    local tryB = Th.Button(f, L["Try on"], 70, function() local d = C.sel; if d and _G.DressUpItemLink then pcall(_G.DressUpItemLink, "item:" .. d.id) end end, false, 24)
    tryB:SetPoint("LEFT", shopB, "RIGHT", 6, 0)
    local planB = Th.Button(f, L["Add to Gear plan"], 120, function()
        local d, J = C.sel, ns.Journal
        if d and J and J.ToggleFav and not B.InPlan(d.id) then J.ToggleFav(d.id) end
        f:Refresh()
    end, false, 24); planB:SetPoint("LEFT", tryB, "RIGHT", 6, 0)
    planB.tip = L["Stars it: the Gear Planner's Wishlist"]
    function f.Refresh()
        pcall(function()
            local Pl = ns.Planner
            C.scan = cheapScan()
            local LV = ns.Level
            local raw = Pl and Pl.CheapList and pc(Pl.CheapList, { lvl = C.st.lvl == "soon" and "all" or nil, slot = C.st.slot }) or {}
            local rows = B.CheapRows(raw, { scan = C.scan, level = LV and pc(LV.PlayerLevel), lvl = C.st.lvl, boe = C.boe, maxPrice = C.maxPrice,
                bind = function(id) return select(14, pc(_G.GetItemInfo, id)) end })
            local R, key = ns.PriceRule, C.scan and (C.scan.ah or C.scan.faction)
            C.rows, C.hidden = {}, 0
            for _, d in ipairs(rows) do
                if wornKnown(d.slot, d.replaces) then
                    d.adv = R and R.BuyAdvice and pc(R.BuyAdvice, d.id, key, 1) or nil
                    C.rows[#C.rows + 1] = d
                else C.hidden = C.hidden + 1 end
            end
            B.CheapSort(C.rows, C.sort, C.desc, function(id) return (nameOf(id)) end)
            paintHeads(); relayout()
            if C.sel then local keep; for _, d in ipairs(C.rows) do if d.id == C.sel.id then keep = d end end C.sel = keep end
            if not C.sel and C.rows[1] then C.sel = C.rows[1] end
            slotB:SetText(C.st.slot and L[B.SLOT_NAME[C.st.slot]] or L["All slots"])
            lvlB:SetText(L[C.st.lvl == "soon" and "Within 5 levels" or "Usable now"])
            boeB:SetText((C.boe and "|cff4CC26A[x]|r " or "[ ] ") .. L["BoE only"])
            local open = ns.AH and ns.AH.open
            local A = ns.AH
            banner:SetText(not open and C.scan and string.format(L["Offline: from your scan %s ago, %s AH"], M and M.Age and M.Age((num(pc(_G.time)) or 0) - (C.scan.at or 0)) or "?",
                L[(C.scan.ah or C.scan.faction) == "Neutral" and "Blackwater" or (C.scan.ah or C.scan.faction or "?")]) or "")
            empty:SetText(#C.rows == 0 and (C.scan and L["No upgrades on the auction house for these filters"] or L["No scan yet: open the auction house and Scan once"]) or "")
            hiddenT:SetText(C.hidden > 0 and string.format(L["%d hidden: your worn item isn't loaded yet"], C.hidden) or "")
            buyB:SetEnabled((open and C.sel) and true or false)
            buyB.tip = not open and L["Offline: open the auction house to buy"] or nil
            planB:SetEnabled((C.sel and not B.InPlan(C.sel.id)) and true or false)
            list.update(#C.rows)
            if C.sel and dv and C.detailId ~= C.sel.id then C.detailId = C.sel.id; sizeDetail() end

        end)
    end
    B.cheap = f
    return f
end
function B.InPlan(id) local J = ns.Journal; if not (J and J.FavIds) then return false end for _, x in ipairs(J.FavIds()) do if x == id then return true end end return false end

---------------------------------------------------------------- wiring
if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    for _, e in ipairs({ "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED",
        "COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED", "COMMODITY_PRICE_UPDATED", "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED",
        "AUCTION_HOUSE_PURCHASE_COMPLETED", "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED" }) do pcall(fr.RegisterEvent, fr, e) end
    fr:SetScript("OnEvent", function(_, e, ...) pcall(B.OnEvent, e, ...) end)
end
-- names that were "#id" (Browse results, Cheap upgrades): an item's data arrived, redraw what is shown
function B.OnItemLoaded()
    local cp = B.cheap
    if cp and cp:IsVisible() then pcall(cp.Refresh, cp) end
    B.Changed()
end
if ns.Panels and ns.Panels.OnItemLoaded then ns.Panels.OnItemLoaded(B.OnItemLoaded) end
local U = ns.UI
if U and U.AddTab then
    local pg
    U.AddTab("browse", L["Browse"], function(pane) pg = B.Build(pane) end, function() if pg then pg:Paint() end end)
    local cp
    U.AddTab("cheap", L["Cheap upgrades"], function(pane) cp = B.BuildCheap(pane); if cp then cp:Refresh() end end, function() if cp then cp:Refresh() end end)
end
