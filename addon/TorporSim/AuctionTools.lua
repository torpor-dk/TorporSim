-- TorporSim: auction house tools, docked under the market trend panel of the AH window (Market.lua). Written from scratch; the ideas
-- (post at lowest minus a copper, cancel undercut, sniper, shopping list, ledger, vendor-or-auction hint) are common AH practice.
-- Rules are pure functions (tested); every client call runs under pcall. One click = one action: Post, Cancel and Next each do
-- exactly one protected call from the button's own click. Nothing buys, posts or cancels by itself.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local A = {}
ns.AuctionTools = A

local DAY, CUT = 86400, 0.05
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d, e, g, h, i, j, k, l, m, n, o, p, q, r = pcall(f, ...); if ok then return a, b, c, d, e, g, h, i, j, k, l, m, n, o, p, q, r end end
local function num(v) v = tonumber(v); if v and v == v then return v end end
local function now() return tonumber(pc(_G.time)) or os.time() end
local function db() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end return _G.TorporSimDB end
local function M() return ns.Market end

---------------------------------------------------------------- price rules (pure)
-- own auctions {{id, unit, ref}} whose unit buyout is above the cheapest one now (lowestById[id]); -> {{id, unit, ref, newPrice}}
function A.Undercut(mine, lowestById)
    local out = {}
    for _, a in ipairs(mine) do
        local low = lowestById[a.id]
        if low and a.unit > low then out[#out + 1] = { id = a.id, unit = a.unit, ref = a.ref, newPrice = low - 1 } end
    end
    return out
end
function A.IsDeal(price, median, pct)
    price, median = num(price), num(median)
    return price and median and median > 0 and price > 0 and price <= median * (pct or 70) / 100 or false
end
-- crafting/selling maths: profit after the AH cut; mats = {{price, n}}; unknown price counts as 0 and flags `partial`
function A.Profit(sell, mats)
    local cost, partial = 0, false
    for _, m in ipairs(mats) do
        if m[1] then cost = cost + m[1] * m[2] else partial = true end
    end
    return math.floor((num(sell) or 0) * (1 - CUT)) - cost, cost, partial
end
function A.VendorBetter(vendor, price) vendor, price = num(vendor), num(price); return vendor and price and vendor > price * (1 - CUT) or false end

---------------------------------------------------------------- ledger
local PAT = { { "^Auction successful: (.+)$", "sold" }, { "^Auction won: (.+)$", "bought" }, { "^Auction expired: (.+)$", "expired" }, { "^Outbid on (.+)$", "outbid" } }
function A.ParseSubject(s)
    for _, p in ipairs(PAT) do local n = tostring(s or ""):match(p[1]); if n then return p[2], n end end
end
local function ledger() local d = db(); if type(d.ledger) ~= "table" then d.ledger = { rows = {}, seen = {} } end return d.ledger end
-- one mail: dedupe key (same mail seen again on every inbox refresh) -> true when recorded
function A.Record(kind, name, copper, t, key)
    local lg = ledger()
    if key then
        if lg.seen[key] then return false end
        lg.seen[key] = t
    end
    lg.rows[#lg.rows + 1] = { t = t, kind = kind, name = name, c = math.floor(num(copper) or 0) }
    if #lg.rows > 2000 then table.remove(lg.rows, 1) end -- ponytail: 2000 rows; older ones fold into nothing, add monthly totals if needed
    local n = 0
    for _ in pairs(lg.seen) do n = n + 1 end
    if n > 3000 then lg.seen = {} end
    return true
end
-- net copper per day (sold - bought), oldest first, as chart points {d, v, v, 0}
function A.Daily(rows, days)
    local by, last = {}, math.floor(now() / DAY)
    for _, r in ipairs(rows) do
        local d = math.floor(r.t / DAY)
        if d > last - days then by[d] = (by[d] or 0) + (r.kind == "sold" and r.c or r.kind == "bought" and -r.c or 0) end
    end
    local out = {}
    for d = last - days + 1, last do local v = by[d] or 0; out[#out + 1] = { d, v, v, 0 } end
    return out
end
function A.Totals(rows) -- -> {[name] = {sold, bought, expired}} and a grand net
    local by, net = {}, 0
    for _, r in ipairs(rows) do
        local e = by[r.name] or { sold = 0, bought = 0, expired = 0 }
        by[r.name] = e
        if r.kind == "sold" then e.sold = e.sold + r.c; net = net + r.c
        elseif r.kind == "bought" then e.bought = e.bought + r.c; net = net - r.c
        elseif r.kind == "expired" then e.expired = e.expired + 1 end
    end
    return by, net
end
function A.ScanMail()
    local n = num(pc(_G.GetInboxNumItems)) or 0
    for i = 1, math.min(n, 50) do
        local _, _, sender, subject, money, _, daysLeft = pc(_G.GetInboxHeaderInfo, i)
        local kind, name = A.ParseSubject(subject)
        if kind then
            local c = num(money) or 0
            if kind == "bought" then local _, _, _, bid = pc(_G.GetInboxInvoiceInfo, i); c = num(bid) or 0 end
            local t = now()
            A.Record(kind, name, c, t, tostring(subject) .. "|" .. tostring(sender) .. "|" .. c .. "|" .. math.floor((t + (num(daysLeft) or 0) * DAY) / 1800))
        end
    end
end

---------------------------------------------------------------- client reads
-- the posting price of item id: the shared rule (PriceRule.lua: max(average, lowest - 1c), My price wins); ah nil = the open one.
-- -> {price, reason} or nil, the saved stack settings
function A.Plan(id, ah)
    local d = db()
    d.post = type(d.post) == "table" and d.post or {}
    local R = ns.PriceRule
    local price, s = nil, nil
    if R and R.Suggest then price, s = R.Suggest(id, ah) end
    return price and { price = price, reason = R.Reason and R.Reason(s) or nil } or nil, d.post[id] or {}
end
-- own auctions on both client APIs -> {{id, unit, ref}}
function A.Owned()
    local out, C = {}, _G.C_AuctionHouse
    if type(C) == "table" and C.GetOwnedAuctions then
        for _, a in ipairs(pc(C.GetOwnedAuctions) or {}) do
            local id, q = a.itemKey and a.itemKey.itemID, num(a.quantity) or 1
            if id and num(a.buyoutAmount) and a.buyoutAmount > 0 then out[#out + 1] = { id = id, unit = math.floor(a.buyoutAmount / q), ref = a.auctionID } end
        end
    elseif type(_G.GetNumAuctionItems) == "function" then
        for i = 1, num(pc(_G.GetNumAuctionItems, "owner")) or 0 do
            local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, status, id = pc(_G.GetAuctionItemInfo, "owner", i)
            if num(id) and num(buyout) and buyout > 0 and status ~= 1 then out[#out + 1] = { id = id, unit = math.floor(buyout / math.max(1, num(count) or 1)), ref = i } end
        end
    end
    return out
end
function A.UndercutNow()
    local low, st = {}, ns.AH and ns.AH.Latest and ns.AH.Latest()
    for id, e in pairs(st and st.items or {}) do low[id] = num(e.min) end
    return A.Undercut(A.Owned(), low)
end
-- one click, one cancel. id: an undercut auction of that item first, else any of the player's auctions of it;
-- nil: the first undercut auction of any item (never a fair-priced one)
function A.CancelNext(id)
    local u
    for _, x in ipairs(A.UndercutNow()) do if id == nil or x.id == id then u = x; break end end
    if not u and id ~= nil then for _, x in ipairs(A.Owned()) do if x.id == id then u = x; break end end end
    if not u then return print(id and L["TorporSim: you have no auctions of this item listed"] or L["TorporSim: no undercut auctions"]) end
    local C = _G.C_AuctionHouse
    if type(C) == "table" and C.CancelAuction then pc(C.CancelAuction, u.ref) else pc(_G.CancelAuction, u.ref) end
    print(string.format(L["TorporSim: cancelled one auction (%s)"], M() and M().NameOf(u.id) or u.id))
end
-- one click, one post of the focused item from the bags, at the plan price; remembers floor/stack per item
function A.Post()
    local id = M() and M().focus
    if not id then return print(L["TorporSim: hover an item in your bags first"]) end
    local plan, saved = A.Plan(id)
    if not (plan and num(plan.price)) then return print(L["TorporSim: no price for this item yet: scan the auction house first"]) end
    local stack, count = math.max(1, num(saved.stack) or 1), math.max(1, num(saved.num) or 1)
    local bag, slot = ns.FindInBags(id) -- live, at click time: never a snapshot
    if not bag then return print(L["TorporSim: that item is not in your bags"]) end
    local R = ns.PriceRule -- under vendor after the cut: ask first (the popup's Yes is a hardware click and posts)
    if not A.confirmed and R and R.ConfirmBelowVendor and R.ConfirmBelowVendor(id, plan.price, ns.AH and ns.AH.openKey, function() A.confirmed = true; pcall(A.Post); A.confirmed = nil end) then return end
    local C = _G.C_AuctionHouse
    if type(C) == "table" and C.PostItem and _G.ItemLocation then
        local loc = _G.ItemLocation:CreateFromBagAndSlot(bag, slot)
        local E = _G.Enum and _G.Enum.ItemCommodityStatus
        -- stackable trade goods are commodities on the modern auction house: PostCommodity takes the unit price, PostItem refuses them
        if E and C.PostCommodity and C.GetItemCommodityStatus and pc(C.GetItemCommodityStatus, loc) == E.Commodity then pc(C.PostCommodity, loc, 2, stack, plan.price)
        else pc(C.PostItem, loc, 2, stack, nil, plan.price * stack) end
    else
        pc(_G.ClearCursor); pc(_G.PickupContainerItem, bag, slot); pc(_G.ClickAuctionSellItemButton); pc(_G.ClearCursor)
        pc(_G.StartAuction, math.max(1, math.floor(plan.price * stack * 0.95)), plan.price * stack, 2, stack, count)
    end
    local d = db()
    d.post[id] = { floor = saved.floor, stack = stack, num = count, last = plan.price }
    print(string.format(L["TorporSim: posted at %s each%s"], M().Coin(plan.price), plan.warn and L[" (under the 30-day average by more than 25%)"] or ""))
end
-- "Sell all of these" (Crafts detail): one click, one post at the plan price for the open auction house. Commodities: every one in
-- the bags in one PostCommodity; other items: one per click (PostItem takes one location). o (Market > Sell): {price = unit copper,
-- qty = commodity cap, dur = 1/2/3 (12/24/48 h)}. -> the count posted, or nil and why
function A.SellAll(id, o)
    o = o or {}
    local C = _G.C_AuctionHouse
    if not (type(C) == "table" and C.PostItem and _G.ItemLocation) then return print(L["TorporSim: this client has no C_AuctionHouse.PostItem: use the auction house's Sell tab"]) end
    local plan = o.price and { price = num(o.price) } or A.Plan(id)
    local dur = num(o.dur) or 2
    local bag, slot = ns.FindInBags(id) -- live, at click time: never a snapshot
    if not bag or not plan or not num(plan.price) then print(L["TorporSim: that item is not in your bags"]); return nil, L["Not in your bags"] end
    local R = ns.PriceRule -- under vendor after the cut: ask first; Yes posts (o.confirmed)
    if not o.confirmed and R and R.ConfirmBelowVendor and R.ConfirmBelowVendor(id, plan.price, ns.AH and ns.AH.openKey, function()
        local o2 = {}; for k, v in pairs(o) do o2[k] = v end; o2.confirmed = true; A.SellAll(id, o2) end) then
        return nil, L["Below vendor price: confirm first"]
    end
    local loc = _G.ItemLocation:CreateFromBagAndSlot(bag, slot)
    local E = _G.Enum and _G.Enum.ItemCommodityStatus
    local count = num(pc((_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount, id, false)) or 1
    if E and C.PostCommodity and C.GetItemCommodityStatus and pc(C.GetItemCommodityStatus, loc) == E.Commodity then
        count = math.min(count, num(o.qty) or count); pc(C.PostCommodity, loc, dur, count, plan.price)
    else count = 1; pc(C.PostItem, loc, dur, 1, nil, plan.price) end
    print(string.format(L["TorporSim: posted %d at %s each%s"], count, M().Coin(plan.price), plan.warn and L[" (under the 30-day average by more than 25%)"] or ""))
    return count
end
function A.SetFloor(id, copper) local d = db(); d.post = d.post or {}; d.post[id] = d.post[id] or {}; d.post[id].floor = num(copper) end

---------------------------------------------------------------- sniper-lite and shopping
-- browse rows under DEAL_PCT of the 30-day median: -> {{name, unit, pct, index}} best first (the player clicks and buys)
function A.Deals(pct)
    local out, m = {}, M()
    if not m or type(_G.GetNumAuctionItems) ~= "function" then return out end
    for i = 1, math.min(num(pc(_G.GetNumAuctionItems, "list")) or 0, 100) do
        local name, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, id = pc(_G.GetAuctionItemInfo, "list", i)
        local st = num(id) and m.Stats(m.Series(id))
        local unit = num(buyout) and num(count) and count > 0 and buyout > 0 and math.floor(buyout / count)
        if unit and st and A.IsDeal(unit, st.ma30, pct) then out[#out + 1] = { name = name or id, unit = unit, pct = math.floor(unit / st.ma30 * 100), index = i } end
    end
    table.sort(out, function(a, b) return a.pct < b.pct end)
    return out
end
-- shopping list: the craft queue's lines, then missing mats found by Craft.lua; names only
function A.ShopList()
    local out, seen = {}, {}
    local function add(n) if type(n) == "string" and n ~= "" and not seen[n] then seen[n] = true; out[#out + 1] = n end end
    for _, l in ipairs(ns.Queue and ns.Queue.Items and ns.Queue.Items() or {}) do add(l.name) end
    for _, n in ipairs(ns.Craft and ns.Craft.Missing and ns.Craft.Missing() or {}) do add(n) end
    return out
end
local shopAt = 0
function A.ShopNext()
    local list = A.ShopList()
    if #list == 0 then return print(L["TorporSim: the shopping list is empty (craft queue, missing mats)"]) end
    shopAt = shopAt % #list + 1
    local name = list[shopAt]
    local bar = _G.AuctionHouseFrame and _G.AuctionHouseFrame.SearchBar
    if bar and bar.SearchBox then pc(bar.SearchBox.SetText, bar.SearchBox, name); pc(bar.StartSearch, bar)
    else pc(_G.QueryAuctionItems, name, nil, nil, 0, nil, nil, false, false, nil) end
    print(string.format("TorporSim: %d/%d %s", shopAt, #list, name))
end

---------------------------------------------------------------- docked UI (under Market's compact detail in the AH dock)
local view
-- undercut count, deals, ledger: a line each, only when there is something to say; "Next on the shopping list" only with a list
function A.Refresh()
    if not view then return end
    pcall(function()
        local m = M()
        local lines = {}
        local nu = #A.UndercutNow()
        if nu > 0 then lines[#lines + 1] = m.Icon("undercut_badge", 14) .. " " .. string.format(L["%d of your auctions are undercut: pick the item, then Cancel"], nu) end
        local deals = A.Deals()
        for i = 1, math.min(#deals, 3) do lines[#lines + 1] = string.format("%s|cff4CC26A%s|r %s %s (%d%%)", m.Icon("deal_badge", 14), L["DEAL"], deals[i].name, m.Coin(deals[i].unit), deals[i].pct) end
        local rows = ledger().rows
        if #rows > 0 then local _, net = A.Totals(rows); lines[#lines + 1] = m.Icon("ah_ledger", 12) .. " " .. string.format(L["Ledger (from your mail): net %s"], m.Coin(net)) end
        view.extra:SetText(table.concat(lines, "\n"))
        if #A.ShopList() > 0 then view.next:Show() else view.next:Hide() end
    end)
end
function A.Mount(dock)
    if view or not (_G.CreateFrame and ns.Theme) then return end
    local Th = ns.Theme
    view = { extra = dock:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall") }
    view.extra:SetPoint("TOPLEFT", 8, M() and M().DOCK_EXTRA_Y or -300); view.extra:SetWidth(228); view.extra:SetJustifyH("LEFT"); view.extra:SetJustifyV("TOP")
    view.next = Th.Button(dock, L["Next on the shopping list"], 228, function() pcall(A.ShopNext) end, false, 20)
    view.next:SetPoint("BOTTOMLEFT", 8, 8)
    view.next.tip = L["Searches the auction house for the next line of your craft queue or a missing mat"]
    A.Refresh()
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "MAIL_INBOX_UPDATE", "AUCTION_ITEM_LIST_UPDATE", "AUCTION_OWNED_LIST_UPDATE" }) do pcall(f.RegisterEvent, f, e) end
    f:SetScript("OnEvent", function(_, e) pcall(function() if e == "MAIL_INBOX_UPDATE" then A.ScanMail() else A.Refresh() end end) end)
end
