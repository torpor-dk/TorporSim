-- TorporSim: the shopping list (Market tab > "Shopping") and buying from it at the auction house (owner 2026-12-09: "the addon is
-- the place we buy and sell items from the AH"). Lines come from the Crafts detail (a craft's missing reagents, or the item itself),
-- Prof. levelling (the route's materials) or by hand; kept per character in TorporSimCharDB.shopping.lines = {{id, need, src, note, max}}.
-- To buy = need - what the bags and bank hold (shared over the lines of one item, crafting plan first). Best price per auction
-- house (faction / Blackwater). Buying: one hardware click per purchase, two clicks per buy (ask the price, then confirm it):
--   commodities: StartCommoditiesPurchase -> COMMODITY_PRICE_UPDATED -> (click) ConfirmCommoditiesPurchase
--   items:       SendSearchQuery -> ITEM_SEARCH_RESULTS_UPDATED -> (click) PlaceBid(auction, buyout)
-- Never above the quoted price, never above the line's max (default: best price + 10%), never more than still to buy, never in combat.
-- Pure maths and the buy state machine are tested with a fake auction API (tests/shop_test.lua).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local S = {}
ns.Shop = S

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local floor, max, min = math.floor, math.max, math.min
S.GROUPS = { "craft", "level", "manual" }
S.GROUP_NAME = { craft = "Crafting plan", level = "Levelling", manual = "Added by hand" }
S.MAX_LINES = 200
local GORDER = { craft = 1, level = 2, manual = 3 }

---------------------------------------------------------------- the list (pure)
-- add qty of item id under src ("craft" | "level" | "manual"); forId/forQty: the crafted item these are reagents of (crafting
-- plan). The same item, source and crafted item merge. -> the line
function S.Add(lines, id, qty, src, note, forId, forQty)
    id, qty, forId = num(id), floor(num(qty) or 0), num(forId)
    if not id or qty <= 0 then return nil end
    src = GORDER[src] and src or "manual"
    for _, l in ipairs(lines) do
        if l.id == id and l.src == src and l["for"] == forId then
            l.need = l.need + qty; l.forQty = forId and (l.forQty or 0) + (num(forQty) or 0) or nil; l.keep = nil
            if note then l.note = note end
            return l
        end
    end
    if #lines >= S.MAX_LINES then return nil end
    local l = { id = id, need = qty, src = src, note = note, ["for"] = forId, forQty = forId and num(forQty) or nil }
    lines[#lines + 1] = l
    return l
end
-- replace every line of src with items {{id, qty}} (a new levelling plan replaces the old one)
function S.SetSource(lines, src, items, note)
    for i = #lines, 1, -1 do if lines[i].src == src then table.remove(lines, i) end end
    for _, it in ipairs(items or {}) do S.Add(lines, it.id, it.qty, src, note) end
end
function S.Remove(lines, l) for i, x in ipairs(lines) do if x == l then table.remove(lines, i); return true end end return false end
-- prices = {[key] = copper | nil} -> best key, price (cheapest; ties: the order of keys given)
function S.Best(prices, keys)
    local bk, bp
    for _, k in ipairs(keys) do local p = num(prices[k]); if p and (not bp or p < bp) then bk, bp = k, p end end
    return bk, bp
end
-- rows for the page: lines in group order (crafting plan, levelling, by hand), have shared out in that order.
-- have(id) -> count (bags + bank + won at the AH, still in the mail); price(id, key) -> copper per unit | nil; keys: auction houses
-- to compare; o.vendor(id) -> isVendorGood, its vendor price | nil (no AH buy then; totals count the vendor price);
-- o.craft(id) -> copper per unit when crafted from bought mats | nil (craft or buy).
-- -> rows {line, need, have, toBuy, best, price, prices, total, maxEach, group, vendor, craft}, totals {cost, unpriced, items}
function S.Rows(lines, have, price, keys, o)
    o = o or {}
    local order = {}
    for i, l in ipairs(lines) do order[i] = l end
    for i, l in ipairs(order) do l._i = i end -- ponytail: table.sort is not stable; equal keys keep their order through _i
    table.sort(order, function(a, b)
        if GORDER[a.src] ~= GORDER[b.src] then return (GORDER[a.src] or 9) < (GORDER[b.src] or 9) end
        if (a["for"] or 0) ~= (b["for"] or 0) then return (a["for"] or 0) < (b["for"] or 0) end
        return a._i < b._i
    end)
    local left, out, tot = {}, {}, { cost = 0, unpriced = 0, items = 0 }
    for _, l in ipairs(order) do
        if left[l.id] == nil then left[l.id] = num(have and have(l.id)) or 0 end
        local h = min(l.need, left[l.id])
        left[l.id] = left[l.id] - h
        local prices, bk, bp = {}, nil, nil
        local isV, vp = false, nil
        if o.vendor then isV, vp = o.vendor(l.id) end
        if isV then bk, bp = "Vendor", num(vp)
        else
            for _, k in ipairs(keys or {}) do prices[k] = price and num(price(l.id, k)) or nil end
            bk, bp = S.Best(prices, keys or {})
        end
        local r = { line = l, group = l.src, need = l.need, have = h, toBuy = l.need - h, best = bk, price = bp, prices = prices, vendor = isV or nil }
        r.advice = not isV and o.advice and o.advice(l.id, r.toBuy) or nil -- John's buy advice (PriceRule.BuyAdvice)
        local fair = r.advice and num(r.advice.fair)
        r.maxEach = not isV and (num(l.max) or (fair and floor(fair * 1.1 + 0.5)) or (bp and floor(bp * 1.1 + 0.5))) or nil -- the fair price x 1.1
        r.craft = o.craft and num(o.craft(l.id)) or nil
        r.total = bp and bp * r.toBuy or nil
        if r.toBuy > 0 then tot.items = tot.items + 1; if r.total then tot.cost = tot.cost + r.total else tot.unpriced = tot.unpriced + 1 end end
        out[#out + 1] = r
    end
    return out, tot
end
-- crafting plans: one per crafted item the reagent lines are for -> {{id, qty, rows, craft (to-buy cost of its mats), buy (its best
-- price x qty), owned (have covers qty), pick "craft" | "buy" | nil}}. have(id) as in Rows; price(id) -> best each | nil
function S.Plans(rows, have, price)
    local out, by = {}, {}
    for _, r in ipairs(rows) do
        local f = r.line["for"]
        if f then
            local p = by[f]
            if not p then p = { id = f, qty = 0, rows = {}, craft = 0 }; by[f] = p; out[#out + 1] = p end
            p.qty = max(p.qty, num(r.line.forQty) or 1)
            p.rows[#p.rows + 1] = r
            if r.toBuy > 0 then if r.total then p.craft = p.craft + r.total else p.craftPartial = true end end
        end
    end
    for _, p in ipairs(out) do
        local each = price and num(price(p.id))
        p.buy = each and each * p.qty or nil
        p.owned = (num(have and have(p.id)) or 0) >= p.qty
        if p.buy and not p.craftPartial then p.pick = p.buy < p.craft and "buy" or "craft" end
    end
    return out
end
-- won at the auction house: the item waits in the mail. w = {qty, base (count when won)}; counts as had until the count catches up
function S.HaveWith(count, w)
    count = num(count) or 0
    if type(w) ~= "table" then return count end
    return count + max(0, (num(w.qty) or 0) - max(0, count - (num(w.base) or 0)))
end
-- "You won an auction for Fine Leather Gloves x2 for 6s 75c" (Forever) / "You won an auction for Fine Leather Gloves" -> name, qty
function S.ParseWon(msg, fmt)
    if type(msg) ~= "string" then return nil end
    fmt = type(fmt) == "string" and fmt or "You won an auction for %s"
    local pat = "^" .. fmt:gsub("[%(%)%.%+%-%*%?%[%]%^%$]", "%%%0"):gsub("%%s", "(.+)") .. "$"
    local s = msg:match(pat)
    if not s then return nil end
    s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H[^|]*|h%[?([^|%]]*)%]?|h", "%1")
    s = s:gsub("%s+for%s+[%d%sgsc]+$", "")
    local n, q = s:match("^(.-)%s+x(%d+)$")
    return n or s, tonumber(q) or 1
end
-- "1g 20s 5c", "120s", "35c", "2.5g", "1234" (copper) -> copper | nil
function S.ParseCoin(s)
    s = tostring(s or ""):lower():gsub("%s+", "")
    if s == "" then return nil end
    if s:match("^%d+$") then return tonumber(s) end
    local total, any = 0, false
    for v, u in s:gmatch("([%d%.]+)([gsc])") do
        local n = tonumber(v)
        if not n then return nil end
        total = total + n * (u == "g" and 10000 or u == "s" and 100 or 1); any = true
    end
    local rest = s:gsub("[%d%.]+[gsc]", "")
    if not any or rest ~= "" then return nil end
    return floor(total + 0.5)
end

---------------------------------------------------------------- buying (state machine; api injected)
-- api: commodity(id) -> true | false | nil (unknown yet); startCommodity(id, qty); confirmCommodity(id, qty); cancelCommodity();
-- search(id); results(id) -> {{auction, buyout (whole auction), qty}}; bid(auction, buyout); missing -> list of absent client calls.
-- Buyer:Click(row) drives it; Buyer:Event(e, ...) feeds the auction house events; Buyer.text is the button's label, Buyer.msg the
-- last thing to tell the player. onBought(id, qty) after a purchase went through.
function S.Buyer(api, onBought)
    local B = { state = "idle", text = nil, msg = nil }
    local function idle(msg) B.state, B.q, B.msg = "idle", nil, msg; B.text = nil end
    local function coin(c) local M = ns.Market; return M and M.Coin and M.Coin(c) or (tostring(c) .. "c") end
    function B.Click(row, inCombat)
        if inCombat then B.msg = L["Not in combat"]; return false end
        if api.missing and #api.missing > 0 then B.msg = string.format(L["This client has no %s: buying from TorporSim is off"], table.concat(api.missing, ", ")); return false end
        if B.state == "confirm" then
            local q = B.q
            if q.kind == "commodity" then api.confirmCommodity(q.id, q.qty) else api.bid(q.auction, q.buyout) end
            B.state, B.text = "buying", L["Buying..."]
            return true
        end
        if B.state ~= "idle" then B.msg = L["Waiting for the auction house..."]; return false end
        if not row or (row.toBuy or 0) <= 0 then B.msg = L["Nothing left to buy on this line"]; return false end
        if not row.maxEach then B.msg = L["No price known: set a max price for this line first"]; return false end
        local c = api.commodity(row.line.id)
        if c == nil then B.msg = L["The item is still loading: click again"]; return false end
        B.q = { id = row.line.id, want = row.toBuy, maxEach = row.maxEach, maxTotal = row.maxTotal, kind = c and "commodity" or "item" }
        if c then
            B.q.qty = row.toBuy
            api.startCommodity(row.line.id, row.toBuy)
            B.state, B.text = "price", L["Asking the price..."]
        else
            api.search(row.line.id)
            B.state, B.text = "search", L["Searching..."]
        end
        return true
    end
    function B.Event(e, a1, a2)
        local q = B.q
        if not q then return end
        if e == "COMMODITY_PRICE_UPDATED" and (B.state == "price" or B.state == "confirm") and q.kind == "commodity" then
            local unit, total = num(a1), num(a2)
            if not unit or not total then return idle(L["No price from the auction house"]) end
            if unit > q.maxEach then pc(api.cancelCommodity); return idle(string.format(L["%s each is over your max %s: not bought"], coin(unit), coin(q.maxEach))) end
            if q.maxTotal and total > q.maxTotal then pc(api.cancelCommodity); return idle(string.format(L["The total rose to %s (shown %s): not bought"], coin(total), coin(q.maxTotal))) end
            local changed = B.state == "confirm" and q.unit and unit > q.unit
            q.unit, q.total = unit, total
            B.state = "confirm"
            B.text = string.format(L["Buy %d at %s (total %s): click to confirm"], q.qty, coin(unit), coin(total))
            B.msg = changed and L["The price went up: check it and click again"] or nil
        elseif e == "ITEM_SEARCH_RESULTS_UPDATED" and B.state == "search" and q.kind == "item" then
            local best
            for _, r in ipairs(api.results(q.id) or {}) do
                local qty, bo = num(r.qty) or 1, num(r.buyout)
                if bo and qty > 0 and qty <= q.want and bo / qty <= q.maxEach and (not best or bo / qty < best.buyout / best.qty) then best = { auction = r.auction, buyout = bo, qty = qty } end
            end
            if not best then return idle(string.format(L["None listed at or under your max %s"], coin(q.maxEach))) end
            q.auction, q.buyout, q.qty, q.unit, q.total = best.auction, best.buyout, best.qty, floor(best.buyout / best.qty), best.buyout
            B.state = "confirm"
            B.text = string.format(L["Buy %d at %s (total %s): click to confirm"], q.qty, coin(q.unit), coin(q.total))
        elseif (e == "COMMODITY_PURCHASE_SUCCEEDED" or e == "AUCTION_HOUSE_PURCHASE_COMPLETED") and B.state == "buying" then
            local id, qty = q.id, q.qty
            idle(string.format(L["Bought %d"], qty))
            if onBought then pcall(onBought, id, qty) end
        elseif (e == "COMMODITY_PURCHASE_FAILED" or e == "AUCTION_HOUSE_SHOW_ERROR") and B.state ~= "idle" then
            idle(L["The purchase failed (the auction house said no)"])
        elseif e == "AUCTION_HOUSE_CLOSED" then
            if B.state == "price" or B.state == "confirm" then pc(api.cancelCommodity) end
            idle(nil)
        end
    end
    function B.Reset() if B.state == "price" or B.state == "confirm" then pc(api.cancelCommodity) end idle(nil) end
    return B
end

-- the live client API (Forever: the modern C_AuctionHouse); missing calls are listed, not guessed
function S.ClientAPI()
    local C = _G.C_AuctionHouse
    local need = { "StartCommoditiesPurchase", "ConfirmCommoditiesPurchase", "SendSearchQuery", "GetNumItemSearchResults", "GetItemSearchResultInfo", "PlaceBid", "MakeItemKey" }
    local missing = {}
    for _, f in ipairs(need) do if not (type(C) == "table" and type(C[f]) == "function") then missing[#missing + 1] = "C_AuctionHouse." .. f end end
    local api = { missing = missing }
    local function key(id) return pc(C.MakeItemKey, id) end
    function api.commodity(id)
        local info = C.GetItemKeyInfo and pc(C.GetItemKeyInfo, key(id))
        if type(info) == "table" and info.isCommodity ~= nil then return info.isCommodity and true or false end
        local stack = select(8, pc((_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo, id)) -- not loaded on the AH yet: stackable = commodity
        if num(stack) then return num(stack) > 1 end
        return nil
    end
    function api.startCommodity(id, qty) pc(C.StartCommoditiesPurchase, id, qty) end
    function api.confirmCommodity(id, qty) pc(C.ConfirmCommoditiesPurchase, id, qty) end
    function api.cancelCommodity() if C.CancelCommoditiesPurchase then pc(C.CancelCommoditiesPurchase) end end
    function api.search(id)
        local E = _G.Enum and _G.Enum.AuctionHouseSortOrder
        pc(C.SendSearchQuery, key(id), { { sortOrder = E and E.Price or 0, reverseSort = false } }, false)
    end
    function api.results(id)
        local k, out = key(id), {}
        for i = 1, min(num(pc(C.GetNumItemSearchResults, k)) or 0, 50) do
            local r = pc(C.GetItemSearchResultInfo, k, i)
            if type(r) == "table" and num(r.buyoutAmount) then out[#out + 1] = { auction = r.auctionID, buyout = r.buyoutAmount, qty = num(r.quantity) or 1 } end
        end
        return out
    end
    function api.bid(auction, buyout) pc(C.PlaceBid, auction, buyout) end
    return api
end

---------------------------------------------------------------- client side
local function cdb() if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end return _G.TorporSimCharDB end
function S.Lines()
    local c = cdb()
    c.shopping = type(c.shopping) == "table" and c.shopping or {}
    c.shopping.lines = type(c.shopping.lines) == "table" and c.shopping.lines or {}
    return c.shopping.lines
end
local function rawCount(id) return num(pc((_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount, id, true)) or 0 end
local function now() return num(pc(_G.time)) or os.time() end
local function won()
    S.Lines()
    local c = cdb().shopping
    c.won = type(c.won) == "table" and c.won or {}
    return c.won
end
-- bags + bank + won and still in the mail (AH mail keeps 30 days)
local function itemCount(id)
    local n, w = rawCount(id), won()[id]
    if type(w) == "table" and (n - (num(w.base) or 0) >= (num(w.qty) or 0) or now() - (num(w.at) or 0) > 30 * 86400) then won()[id] = nil; w = nil end
    return S.HaveWith(n, w)
end
S.Have = itemCount
-- a purchase: from the buy event and from the "You won an auction" line. ponytail: both can report the same purchase; the second
-- report within 10 s from the other source is taken as that one (two real buys of one item 10 s apart from both sources undercount)
function S.Won(id, qty, src)
    id, qty = num(id), num(qty) or 1
    if not id then return end
    local w = won()[id]
    if w and w.src ~= src and now() - (num(w.last) or 0) <= 10 then w.src = nil; w.last = nil; return end
    if not w then w = { qty = 0, base = rawCount(id) }; won()[id] = w end
    w.qty, w.at, w.last, w.src = w.qty + qty, now(), now(), src
    S.Changed()
end
-- the "You won an auction for X" line -> the list line of that name (or the item being bought)
function S.OnSystem(msg, buyingId)
    local n, q = S.ParseWon(msg, _G.ERR_AUCTION_WON_S)
    if not n then return nil end
    local M, id = ns.Market, nil
    for _, l in ipairs(S.Lines()) do
        local ln = M and M.Info and (M.Info(l.id))
        if ln and ln:lower() == n:lower() then id = l.id; break end
    end
    id = id or buyingId
    if id then S.Won(id, q, "chat") end
    return id, q
end
function S.Changed() if S.page and S.page:IsVisible() then pcall(S.page.Refresh, S.page) end end
-- add from other pages; -> line
function S.AddItem(id, qty, src, note, forId, forQty)
    local l = S.Add(S.Lines(), id, qty, src, note, forId, forQty)
    if l then
        local M = ns.Market
        print(string.format(L["TorporSim: %d x %s on the shopping list"], floor(qty), M and M.NameOf and M.NameOf(id) or tostring(id)))
        S.Changed()
    end
    return l
end
-- prices for the list (the crafting price rules: market value, outliers guarded; vendor goods at the vendor's price, seen at a
-- merchant or estimated from the sell value x the vendor markup, as the Crafts pages do)
local function prices()
    local CB = ns.Crafts
    if not (CB and CB.Env) then return function() end, {} end
    local data = CB.Data and CB.Data()
    local ranks = CB.MyRanks and CB.MyRanks() or {}
    local envs = {}
    local function env(key) envs[key] = envs[key] or CB.Env(data, ranks, key); return envs[key] end
    local ks = { (ns.AH and ns.AH.Mine and pc(ns.AH.Mine)) or "Alliance", "Neutral" }
    local o = {}
    function o.vendor(id) local e = env(ks[1]); if e.vendorItem(id) then return true, (e.vendor(id)) end return false end
    function o.craft(id) return env(ks[1]).crafted(id) end
    function o.best(id) local _, p = S.Best({ a = env(ks[1]).auction(id), b = env(ks[2]).auction(id) }, { "a", "b" }); return p end
    function o.advice(id, qty) local R = ns.PriceRule; return R and R.BuyAdvice and pc(R.BuyAdvice, id, ks[1], qty) or nil end
    return function(id, key) return env(key).auction(id) end, o
end
local function keys()
    local A = ns.AH
    local mine = A and A.Mine and pc(A.Mine) or "Alliance"
    return { mine, "Neutral" }, mine
end
function S.Model()
    local price, o = prices()
    local rows, tot = S.Rows(S.Lines(), itemCount, price, keys(), o)
    return rows, tot, S.Plans(rows, itemCount, o.best)
end

-- the guild site's Shopping list (MyLists.lua, owner 2026-12-09): it is this character's "Added by hand" lines, one per item.
-- view -> {[id] = {q = need, m = max each, n = note}}; apply("set", id, {q, m, n}) / apply("del", id) -> true when done
function S.SyncView()
    local v = {}
    for _, l in ipairs(S.Lines()) do
        local q = floor(num(l.need) or 0)
        if l.src == "manual" and l["for"] == nil and num(l.id) and q >= 1 then -- the site's caps: 1-10000, at most 1e10 copper, a note of 80 UTF-16 units (whole characters)
            local n = type(l.note) == "string" and l.note:gsub("[%c|]", "") or ""
            local units, cut = 0, nil -- the server counts UTF-16 units: a 4-byte character is 2, continuation bytes 0
            for i = 1, #n do
                local c = n:byte(i)
                if c < 128 or c >= 192 then units = units + (c >= 240 and 2 or 1); if units > 80 then cut = i - 1; break end end
            end
            if cut then n = n:sub(1, cut) end
            v[l.id] = { q = min(q, 10000), m = num(l.max) and min(floor(num(l.max)), 1e10), n = n ~= "" and n or nil }
        end
    end
    return v
end
function S.SyncApply(op, id, e)
    local lines = S.Lines()
    if op == "del" then
        for i = #lines, 1, -1 do local l = lines[i]; if l.id == id and l.src == "manual" and l["for"] == nil then table.remove(lines, i) end end
        S.Changed(); return true
    end
    local l
    for _, x in ipairs(lines) do if x.id == id and x.src == "manual" and x["for"] == nil then l = x; break end end
    l = l or S.Add(lines, id, e.q, "manual")
    if not l then return false end -- the list is full
    l.need, l.max, l.note, l.keep = e.q, e.m, e.n, nil
    S.Changed(); return true
end

-- "Clear all" (owner 2026-12-09): asks first; the list empties only on Yes
function S.ClearAll() local l = S.Lines(); for i = #l, 1, -1 do l[i] = nil end; S.Changed() end
function S.AskClearAll()
    local n = #S.Lines()
    if n == 0 then return false end
    local D = _G.StaticPopupDialogs
    if type(D) ~= "table" or type(_G.StaticPopup_Show) ~= "function" then return false end
    D.TORPORSIM_SHOP_CLEAR = { text = L["Remove all %d items from the shopping list?"], button1 = _G.YES or L["Yes"], button2 = _G.NO or L["No"],
        OnAccept = function() S.ClearAll() end, timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3 }
    _G.StaticPopup_Show("TORPORSIM_SHOP_CLEAR", n)
    return true
end
-- "Order from the guild": a guild order (Orders.Order: a draft in the Orders tab, then the outbox TorporSync uploads) for what is still
-- to buy; chat = the want-to-buy chat line instead (Orders.Ask)
function S.AskGuild(rows, chat)
    local O = ns.Orders
    local f = O and (chat and O.Ask or O.Order)
    if not f then return end
    local items = {}
    for _, r in ipairs(rows) do if r.toBuy > 0 and not r.vendor then items[#items + 1] = { id = r.line.id, qty = r.toBuy, maxEach = r.maxEach } end end
    f(items, L["shopping list"])
end

---------------------------------------------------------------- the Shopping page
local QMARK = "Interface\\Icons\\INV_Misc_QuestionMark"
local buyer
local function short(c) local M = ns.Market; return c and M and M.CoinShort and M.CoinShort(floor(c + 0.5)) or (c and tostring(c) .. "c") or "-" end
local function ahShort(k) return k == "Neutral" and L["Blackwater"] or L[k or "?"] end
local function plain(c) local O = ns.Orders; return c and (O and O.Money and O.Money(c) or tostring(c) .. "c") or "" end
-- the crafting plan's heading: "For 1 x Dark Leather Gloves · Craft 2.1g (mats) vs Buy 1.5g: buy it"
function S.PlanText(p, nameOf, coin)
    local t = string.format(L["For %d x %s"], p.qty, nameOf(p.id))
    if p.owned then return t .. " · |cff4CC26A" .. L["you have it"] .. "|r" end
    local cr = p.craftPartial and L["?"] or coin(p.craft)
    t = t .. string.format(L[" · Craft %s (mats) vs Buy %s"], cr, p.buy and coin(p.buy) or L["no AH price"])
    if p.pick == "buy" then t = t .. " |cff4CC26A" .. L["buy it, cheaper"] .. "|r" elseif p.pick == "craft" then t = t .. " |cff4CC26A" .. L["craft it, cheaper"] .. "|r" end
    return t
end
S.COLS = { { "need", "Need", 34 }, { "have", "Have", 34 }, { "buy", "To buy", 40 }, { "best", "Best", 104 }, { "total", "Total", 50 } }
function S.Build(parent)
    local Th, P = ns.Theme, ns.Panels
    if not (_G.CreateFrame and Th and P and P.NewList) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetAllPoints()
    local V = { rows = {}, sel = nil }
    f.V = V
    local head = Th.Text(f, "", Th.C.text); head:SetPoint("TOPLEFT", 4, -4); head:SetPoint("RIGHT", f, "RIGHT", -8, 0); head:SetWordWrap(false)
    -- asked once: the crafted item is had (bought or owned), its reagent lines are not needed any more
    local keepB = Th.Button(f, L["Keep"], 60, function() for _, r in ipairs(V.ask and V.ask.rows or {}) do r.line.keep = true end; f:Refresh() end, false, 18)
    keepB:SetPoint("TOPRIGHT", -8, -2)
    local dropB = Th.Button(f, L["Drop"], 60, function() for _, r in ipairs(V.ask and V.ask.rows or {}) do S.Remove(S.Lines(), r.line) end; V.sel = nil; f:Refresh() end, false, 18)
    dropB:SetPoint("RIGHT", keepB, "LEFT", -4, 0)
    local hn = Th.Text(f, L["Item"], Th.C.gold); hn:SetPoint("TOPLEFT", 30, -24)
    -- the item detail on the right (owner 2026-12-09): Market's detail of the selected line, both auction houses and the chart
    local DETW = 430
    local det = _G.CreateFrame("Frame", nil, f); det:SetPoint("TOPRIGHT", -16, -24); det:SetPoint("BOTTOMRIGHT", -16, 96); det:SetWidth(DETW)
    local M0 = ns.Market
    local dv = M0 and M0.Detail and M0.Detail(det, {})
    if dv then dv:SetPoint("TOPLEFT") end
    local function sizeDetail()
        local B = ns.Browse
        local h, w = tonumber(det:GetHeight()) or 0, tonumber(det:GetWidth()) or 0
        if not (dv and B and B.DetailLayout) then return end
        pcall(dv.Resize, B.DetailLayout(w >= 200 and w or DETW, h >= 100 and h or 420))
        if V.sel then dv.pin = V.sel.id; pcall(dv.SetItem, dv, V.sel.id) end
    end
    det:SetScript("OnSizeChanged", sizeDetail)
    V.detail = dv
    local x = -24 - DETW - 8
    for i = #S.COLS, 1, -1 do
        local t = Th.Text(f, L[S.COLS[i][2]], Th.C.gold); t:SetJustifyH("RIGHT"); t:SetWidth(S.COLS[i][3]); t:SetPoint("TOPRIGHT", x, -24)
        x = x - S.COLS[i][3] - 4
    end
    local function makeRow(p)
        local r = Th.Row(p, 22)
        r.val:Hide(); r.sub:Hide()
        r.cols = {}
        local x2 = -2
        for i = #S.COLS, 1, -1 do
            local t = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); t:SetJustifyH("RIGHT"); t:SetWordWrap(false); t:SetWidth(S.COLS[i][3]); t:SetPoint("RIGHT", x2, 0)
            r.cols[i] = t; x2 = x2 - S.COLS[i][3] - 4
        end
        r.name:ClearAllPoints(); r.name:SetPoint("LEFT", r.icon, "RIGHT", 6, 0); r.name:SetPoint("RIGHT", r.cols[1], "LEFT", -6, 0)
        r:SetScript("OnClick", function(self) if self.d and self.d.line then if buyer and V.sel ~= self.d.line then buyer.Reset() end; V.sel = self.d.line; f:Paint(); sizeDetail() end end)
        r:SetScript("OnEnter", function(self)
            local G, d = _G.GameTooltip, self.d
            if not (G and d and d.line) then return end
            G:SetOwner(self, "ANCHOR_RIGHT"); pcall(G.SetHyperlink, G, "item:" .. d.line.id)
            if d.line.note then G:AddLine(d.line.note, 0.6, 0.63, 0.68) end
            if d.craft and d.price then G:AddLine(string.format(L["Craft %s vs buy %s each"], plain(d.craft), plain(d.price)), 0.94, 0.72, 0.22) end
            G:Show()
        end)
        return r
    end
    local function render(r, i)
        local d = V.rows[i]
        r.d = d
        if d.sec then
            r.icon:Hide(); r.name:SetText(d.sec); Th.SetColor(r.name, Th.C.gold)
            for _, t in ipairs(r.cols) do t:SetText("") end
            r.bg:Hide(); return
        end
        local M = ns.Market
        local n, ic, q
        if M and M.Info then n, ic, q = M.Info(d.line.id) end
        r.icon:Show(); r.icon:SetItem(ic or QMARK, q)
        local R = ns.PriceRule
        r.name:SetText((n or ("#" .. d.line.id)) .. (d.advice and R and R.CHIP and R.CHIP[d.advice.verdict] and ("  " .. R.CHIP[d.advice.verdict]) or ""))
        local c = q and Th.QualityColor(q) or Th.C.text
        r.name:SetTextColor(c[1], c[2], c[3])
        r.cols[1]:SetText(tostring(d.need)); r.cols[2]:SetText(tostring(d.have))
        r.cols[3]:SetText(d.toBuy > 0 and ("|cffFF9F1C" .. d.toBuy .. "|r") or "|cff4CC26A" .. L["done"] .. "|r")
        r.cols[4]:SetText(d.vendor and ("|cff9AA0AD" .. L["Vendor"] .. "|r " .. (d.price and short(d.price) or ""))
            or d.price and (ahShort(d.best) .. " " .. short(d.price)) or "|cff9AA0AD" .. L["no price"] .. "|r")
        r.cols[5]:SetText(d.total and short(d.total) or "-")
        r.bg:SetShown(V.sel == d.line)
    end
    local list = P.NewList(f, "TorporSimShopList", 10, 22, makeRow, render, 0, -40, 400).fill(22 + DETW + 8, 92)
    -- the bar under the list: the selected line (qty, max each), Remove, Buy; Ask the guild, Clear done
    local sel = Th.Text(f, "", Th.C.muted); sel:SetPoint("BOTTOMLEFT", 4, 70); sel:SetPoint("RIGHT", f, "RIGHT", -8, 0); sel:SetWordWrap(false)
    local function box(w, label, xx)
        local t = Th.Text(f, L[label], Th.C.muted); t:SetPoint("BOTTOMLEFT", xx, 48)
        local ok, eb = pcall(_G.CreateFrame, "EditBox", nil, f, "InputBoxTemplate")
        if not ok then return nil end
        eb:SetSize(w, 20); eb:SetPoint("LEFT", t, "RIGHT", 8, 0); eb:SetAutoFocus(false)
        eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        return eb
    end
    local qtyBox = box(44, "Need", 4)
    local maxBox = box(70, "Max each", 110)
    if qtyBox then qtyBox:SetScript("OnEnterPressed", function(self) local v = num(self:GetText()); if V.sel and v and v > 0 then V.sel.need = floor(v) end; self:ClearFocus(); f:Refresh() end) end
    if maxBox then maxBox:SetScript("OnEnterPressed", function(self) if V.sel then V.sel.max = S.ParseCoin(self:GetText()) end; self:ClearFocus(); f:Refresh() end) end
    local rm = Th.Button(f, L["Remove"], 80, function() if V.sel then S.Remove(S.Lines(), V.sel); V.sel = nil; f:Refresh() end end, false, 20)
    rm:SetPoint("BOTTOMLEFT", 290, 46)
    local buy = Th.Button(f, L["Buy"], 300, nil, true, 24); buy:SetPoint("BOTTOMLEFT", 4, 16)
    local ask = Th.Button(f, L["Order from the guild"], 130, function() local rows = S.Model(); S.AskGuild(rows) end, false, 20); ask:SetPoint("LEFT", buy, "RIGHT", 8, 0)
    ask.tip = L["A guild order for everything still to buy, with your price each: set it in the Orders tab; it goes to aggro.torpor.dk with your next /reload or logout (TorporSync)"]
    local chat = Th.Button(f, L["Chat"], 50, function() local rows = S.Model(); S.AskGuild(rows, true) end, false, 20); chat:SetPoint("LEFT", ask, "RIGHT", 4, 0)
    chat.tip = L["Opens guild chat with a want-to-buy line instead"]
    local clr = Th.Button(f, L["Clear done"], 90, function()
        local rows = S.Model()
        for _, r in ipairs(rows) do if r.toBuy <= 0 then S.Remove(S.Lines(), r.line) end end
        f:Refresh()
    end, false, 20); clr:SetPoint("LEFT", chat, "RIGHT", 6, 0)
    local clrAll = Th.Button(f, L["Clear all"], 80, function() S.AskClearAll() end, false, 20); clrAll:SetPoint("LEFT", clr, "RIGHT", 4, 0)
    clrAll.tip = L["Removes every line (asks first)"]
    local msg = Th.Text(f, "", { 0.9, 0.9, 0.5 }); msg:SetPoint("BOTTOMLEFT", 4, 2); msg:SetPoint("RIGHT", f, "RIGHT", -8, 0); msg:SetWordWrap(false)
    local function selRow() for _, d in ipairs(V.rows) do if d.line and d.line == V.sel then return d end end end
    buy:SetScript("OnClick", function()
        buyer = buyer or S.Buyer(S.ClientAPI(), function(id, qty) S.Won(id, qty, "buy") end)
        local A = ns.AH
        if not (A and A.open) then msg:SetText(L["Open the auction house to buy"]); return end
        pcall(buyer.Click, selRow(), pc(_G.InCombatLockdown) and true or false)
        f:Paint()
    end)
    function f.Paint()
        pcall(function()
            local d = selRow()
            local A = ns.AH
            local open = A and A.open
            if d then
                local M = ns.Market
                local cb = d.craft and d.price and string.format(L[" · craft %s vs buy %s"], short(d.craft), short(d.price)) or ""
                sel:SetText(string.format(L["%s: need %d, have %d, to buy %d · %s"], M and M.NameOf and M.NameOf(d.line.id) or d.line.id, d.need, d.have, d.toBuy,
                    d.line.note or L[S.GROUP_NAME[d.group]]) .. cb .. (d.advice and ("  |cffF0B938" .. L["John:"] .. "|r " .. d.advice.reason) or ""))
                if qtyBox and not qtyBox:HasFocus() then qtyBox:SetText(tostring(d.need)) end
                if maxBox and not maxBox:HasFocus() then maxBox:SetText(plain(d.maxEach)) end
            else sel:SetText(L["Pick a line to buy it, change it or remove it."]) end
            local label, can = buyer and buyer.state ~= "idle" and buyer.text, false
            if not label then
                if not d or d.toBuy <= 0 then label = L["Buy"]
                elseif d.vendor then label = L["Vendor item: buy it at a trade goods vendor"]
                elseif not d.maxEach then label = L["No AH price yet: Scan first"]
                else label, can = string.format(L["Buy %d (up to %s each)"], d.toBuy, short(d.maxEach)), true end
            else can = true end
            buy:SetText(label)
            buy:SetEnabled((open and can) and true or false)
            buy.tip = not open and L["Open the auction house to buy"] or nil
            msg:SetText(buyer and buyer.msg or "")
            list.update(#V.rows)
        end)
    end
    function f.Refresh()
        pcall(function()
            local rows, tot, plans = S.Model()
            local M = ns.Market
            local nameOf = function(id) return M and M.NameOf and M.NameOf(id) or ("#" .. id) end
            local byFor = {}
            for _, p in ipairs(plans) do byFor[p.id] = p end
            local out, last, lastFor = {}, nil, nil
            for _, r in ipairs(rows) do
                if r.group ~= last then last = r.group; lastFor = nil; out[#out + 1] = { sec = L[S.GROUP_NAME[r.group]] } end
                local fp = byFor[r.line["for"]]
                if fp and r.line["for"] ~= lastFor then lastFor = r.line["for"]; out[#out + 1] = { sec = "  " .. S.PlanText(fp, nameOf, short) } end
                out[#out + 1] = r
            end
            V.ask = nil
            for _, p in ipairs(plans) do
                local open = {}
                for _, r in ipairs(p.rows) do if not r.line.keep then open[#open + 1] = r end end
                if p.owned and #open > 0 then V.ask = { id = p.id, rows = open }; break end
            end
            dropB:SetShown(V.ask and true or false); keepB:SetShown(V.ask and true or false)
            V.rows = out
            if V.sel then local keep; for _, r in ipairs(rows) do if r.line == V.sel then keep = true end end; if not keep then V.sel = nil end end
            if not V.sel then for _, r in ipairs(rows) do if r.toBuy > 0 then V.sel = r.line; break end end end
            if dv and V.sel and V.detailId ~= V.sel.id then V.detailId = V.sel.id; sizeDetail() end
            head:SetText(V.ask and string.format(L["You have %s: drop its %d materials?"], nameOf(V.ask.id), #V.ask.rows) or #rows == 0 and L["The shopping list is empty: add a craft's reagents in Crafts, a route's materials in Prof. levelling."]
                or string.format(L["%d to buy · about %s%s"], tot.items, short(tot.cost), tot.unpriced > 0 and string.format(L[" (+%d without a price)"], tot.unpriced) or ""))
            f:Paint()
        end)
    end
    S.page = f
    return f
end

---------------------------------------------------------------- wiring
if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    for _, e in ipairs({ "COMMODITY_PRICE_UPDATED", "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED", "ITEM_SEARCH_RESULTS_UPDATED",
        "AUCTION_HOUSE_PURCHASE_COMPLETED", "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_CLOSED", "AUCTION_HOUSE_SHOW", "BAG_UPDATE_DELAYED", "CHAT_MSG_SYSTEM" }) do pcall(fr.RegisterEvent, fr, e) end
    fr:SetScript("OnEvent", function(_, e, ...)
        if e == "CHAT_MSG_SYSTEM" then
            local buying = buyer and buyer.state == "buying" and buyer.q and buyer.q.id
            local ok, id = pcall(S.OnSystem, ...)
            if not (ok and id) then return end
            if buying and id == buying then pcall(buyer.Event, "AUCTION_HOUSE_PURCHASE_COMPLETED") end -- the item bid ends in this line
        elseif buyer then pcall(buyer.Event, e, ...) end
        if S.page and S.page:IsVisible() then pcall(S.page.Refresh, S.page) end -- bag updates tick bought items off (have goes up)
    end)
end
local U = ns.UI
if U and U.AddTab then
    local pg
    U.AddTab("shopping", L["Shopping"], function(pane) pg = S.Build(pane); if pg then pg:Refresh() end end, function() if pg then pg:Refresh() end end,
        function() local n = 0; for _, r in ipairs(S.Model()) do if r.toBuy > 0 then n = n + 1 end end; return n > 0 and tostring(n) or "" end)
end
