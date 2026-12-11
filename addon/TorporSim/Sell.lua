-- TorporSim: Market tab > "Sell" (owner 2026-12-09): a quick scan of what the character carries with what it would fetch.
-- Rows: bags (and the bank as last seen, marked "in bank"); per item qty @ price = total, the net after the AH cut and the deposit,
-- auction house or vendor, the trend against the normal price. Price: PriceRule.Suggest (the addon's one posting rule).
-- Left out: soulbound, quest items, the hearthstone. Kept: your own class's reagents, your plan's wanted/BiS items, items you
-- marked Keep. Not for now: vendor food and drink, items you removed (x). "John says wait": the lowest now is more than
-- waitPct % under the average. Posting (AH open): one hardware click per post through AuctionTools.SellAll; List Next posts
-- the next ready row; never in combat. Works with the AH closed as an estimate (last scans, TSM, estimated deposit).
-- Pure rules tested in tests/sell_test.lua with a fake client.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local S = {}
ns.Sell = S

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local floor, max = math.floor, math.max
local function cdb()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    c.sell = type(c.sell) == "table" and c.sell or {}
    local s = c.sell
    s.keep = type(s.keep) == "table" and s.keep or {}
    s.skip = type(s.skip) == "table" and s.skip or {}
    return s
end

---------------------------------------------------------------- data
S.HEARTH = { [6948] = true }
-- spell reagents per class (item ids). ponytail: a fixed list, no spell-reagent data in the client or the guild pack; add ids here
S.CLASS_REAGENTS = {
    shaman = { 17030, 17057, 17058 },                                      -- Ankh, Shiny Fish Scales, Fish Oil
    paladin = { 17033, 21177 },                                             -- Symbol of Divinity, Symbol of Kings
    priest = { 17028, 17029, 17056 },                                       -- Holy Candle, Sacred Candle, Light Feather
    mage = { 17031, 17032, 17020, 17056 },                                  -- Rune of Teleportation / Portals, Arcane Powder, Light Feather
    druid = { 17021, 17026, 17034, 17035, 17036, 17037, 17038, 22147, 22148 }, -- Wild Berries, Wild Thornroot, the seeds, Quillvine
    rogue = { 5140, 5530 },                                                 -- Flash Powder, Blinding Powder
    warlock = { 6265, 5565, 16583 },                                        -- Soul Shard, Infernal Stone, Demonic Figurine
    hunter = {}, warrior = {},
}
-- innkeeper / vendor food and drink (ids), besides anything food-or-drink a merchant was seen selling (TorporSimDB.vendorSeen)
S.VENDOR_FOOD = {}
for _, id in ipairs({ 159, 1179, 1205, 1708, 1645, 8766, -- water, milk, juices, Moonberry Juice, Morning Glory Dew
    4540, 4541, 4542, 4544, 4601, 8950, -- breads
    414, 422, 1707, 2070, 3927, 8932, -- cheese
    117, 2287, 3770, 3771, 4599, 8952, -- meat
    4536, 4537, 4538, 4539, 4602, 8953, -- fruit
    4604, 4605, 4606, 4607, 4608, 8948, -- mushrooms
    787, 4592, 4593, 4594, 8957, 21552 }) do S.VENDOR_FOOD[id] = true end -- fish

---------------------------------------------------------------- rules (pure)
-- it = {id, name, bound, quest, food (consumable food & drink)}; ctx = {class, keep, skip, vendorSeen, wanted(id)}.
-- -> "hide" | "kept" | "notnow" | nil (for sale), and why
function S.Classify(it, ctx)
    ctx = ctx or {}
    local id = it.id
    if S.HEARTH[id] then return "hide", L["Hearthstone"] end
    if it.bound then return "hide", L["Soulbound"] end
    if it.quest then return "hide", L["Quest item"] end
    if (ctx.keep or {})[id] then return "kept", L["Keep"] end
    for _, r in ipairs(S.CLASS_REAGENTS[ctx.class or ""] or {}) do if r == id then return "kept", L["Class reagent"] end end
    if ctx.wanted and ctx.wanted(id) then return "kept", L["On your plan"] end
    if (ctx.skip or {})[id] then return "notnow", L["Removed"] end
    if S.VENDOR_FOOD[id] or (it.food and (ctx.vendorSeen or {})[id]) or tostring(it.name or ""):find("^Conjured ") then return "notnow", L["Vendor food"] end
end

-- deposit estimate (AH closed): vendor price x qty x 15% per 12 h on a faction AH, 75% at Blackwater (the server's 5% / 25% x 3).
-- dur 1/2/3 = 12/24/48 h
S.DUR_HOURS = { 12, 24, 48 }
function S.EstDeposit(vendor, qty, dur, key)
    return floor((num(vendor) or 0) * (num(qty) or 1) * ({ 1, 2, 4 })[dur or 2] * (key == "Neutral" and 0.75 or 0.15))
end

-- the money of one row from r.qty, r.price, r.depUnit, r.vendor, r.cut -> fills gross/cutC/deposit/net/vendorTotal/vendorBetter/value
function S.Calc(r)
    local q = max(0, floor(num(r.qty) or 0))
    r.vendorTotal = (num(r.vendor) or 0) * q
    if r.price then
        r.gross = r.price * q
        r.cutC = floor(r.gross * (r.cut or 0.05))
        r.deposit = floor((num(r.depUnit) or 0) * q + 0.5)
        r.net = r.gross - r.cutC - r.deposit
    else r.gross, r.cutC, r.deposit, r.net = nil, nil, 0, nil end
    -- the deposit comes back with a sale: vendor vs what the sale pays after the cut
    r.vendorBetter = r.vendorTotal > 0 and (not r.net or r.vendorTotal > r.gross - r.cutC) or false
    r.value = r.vendorBetter and r.vendorTotal or (r.net or 0)
    return r
end

-- one row: it = {id, qty, vendor, bank}; s = PriceRule's {price, avg, lowest, mv, why}; o = {cut, depUnit, waitPct, price (typed)}
function S.Row(it, s, o)
    s, o = s or {}, o or {}
    local r = { id = it.id, qty = it.qty, vendor = it.vendor, bank = it.bank, cut = o.cut or 0.05, depUnit = o.depUnit,
        avg = s.avg, lowest = s.lowest, mv = s.mv, why = s.why, sug = s.price, price = num(o.price) or s.price, s = s }
    local normal = s.avg or s.mv
    if s.lowest and normal and normal > 0 then r.trend = (s.lowest - normal) / normal end
    r.wait = (s.why ~= "my" and s.lowest and normal and s.lowest < normal * (1 - (o.waitPct or 15) / 100)) and true or false
    r.state = r.wait and "waiting" or "ready"
    return S.Calc(r)
end

-- items the vendor pays more for (owner 2026-12-09): -> count, vendor total
function S.VendorThese(rows)
    local n, t = 0, 0
    for _, r in ipairs(rows or {}) do if not r.kind and not r.bank and r.vendorBetter and not r.done then n, t = n + 1, t + (r.vendorTotal or 0) end end
    return n, t
end
-- the red warning of a vendor-better row, per one: "Vendor pays 2s 18c, the AH gives you 1s 90c after the cut. Vendor it."
function S.VendorWarn(r, coin)
    local q = max(1, num(r.qty) or 1)
    if not (r.vendorBetter and r.net) then return nil end
    return string.format(L["Vendor pays %s, the AH gives you %s after the cut. Vendor it."], coin(r.vendor), coin(max(0, floor((r.gross - r.cutC) / q))))
end
-- a merchant window is open: vendoring is one click on the row (the game's own right-click sale)
function S.MerchantOpen() local m = _G.MerchantFrame; return m and m.IsShown and pc(m.IsShown, m) and true or false end
-- sells one stack of id to the open merchant (hardware click from the row) -> true when a stack went
function S.VendorOne(id)
    if not S.MerchantOpen() then return false end
    local C, b, sl = _G.C_Container, ns.FindInBags(id)
    if not b then return false end
    pc(C and C.UseContainerItem or _G.UseContainerItem, b, sl)
    return true
end

-- "List below vendor price anyway?" (StaticPopup) -> go() on Yes; true when it asked
function S.ConfirmPost(r, go)
    local D = _G.StaticPopupDialogs
    if type(D) ~= "table" or type(_G.StaticPopup_Show) ~= "function" then return false end
    D.TORPORSIM_SELL_BELOW_VENDOR = { text = L["List below vendor price anyway?"] .. "\n%s", button1 = _G.YES or L["Yes"], button2 = _G.NO or L["No"],
        OnAccept = function() go() end, timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3 }
    _G.StaticPopup_Show("TORPORSIM_SELL_BELOW_VENDOR", S.VendorWarn(r, function(c) local M = ns.Market; return M and M.Coin(c) or tostring(c) end) or "")
    return true
end
---------------------------------------------------------------- plan to sell (owner 2026-12-09: "so I don't forget"): Transfer.lua jobs of kind "sell"
function S.Planned() local X = ns.Transfer; return X and X.SellJobs(X.DB(), X.Me()) or {} end
function S.TogglePlan(r)
    local X = ns.Transfer
    if not X then return false end
    if r.planned then X.DropSell(X.DB(), X.Me(), r.id); r.planned = nil; return false end
    X.PlanSell(X.DB(), { item = r.id, qty = r.qty, from = X.Me(), name = r.name, value = r.value, at = num(pc(_G.time)) })
    r.planned = true
    return true
end
-- the guild site's Plan to sell (MyLists.lua, owner 2026-12-09): the account's open sell jobs, one per item (any character).
-- view -> {[id] = {q = qty, c = character key}}; apply("set", id, {q, c}) (a new one on c, or this character) / apply("del", id) -> true
function S.SyncView()
    local X, v = ns.Transfer, {}
    if not X then return v end
    for _, j in ipairs(X.DB()) do if j.kind == "sell" and j.state == "open" and num(j.item) and not v[j.item] and (num(j.qty) or 0) >= 1 then v[j.item] = { q = math.min(floor(num(j.qty)), 10000), c = j.from } end end -- the first open job, the one SyncApply sets
    return v
end
function S.SyncApply(op, id, e)
    local X = ns.Transfer
    if not X then return false end
    local jobs = X.DB()
    if op == "del" then
        for i = #jobs, 1, -1 do local j = jobs[i]; if j.kind == "sell" and j.item == id then table.remove(jobs, i) end end
        return true
    end
    for _, j in ipairs(jobs) do if j.kind == "sell" and j.state == "open" and j.item == id then j.qty = e.q; return true end end
    -- the site names the character "First Surname": the account's character of that first name (TorporSimDB.chars "Name-Realm"), else this one
    -- (an exact key first, then that name on this realm, then on any realm)
    local chars = type(_G.TorporSimDB) == "table" and type(_G.TorporSimDB.chars) == "table" and _G.TorporSimDB.chars or {}
    local from, first, me = nil, type(e.c) == "string" and e.c:match("^([^%s%-]+)"), X.Me()
    if first then
        if chars[e.c] then from = e.c
        elseif chars[first .. "-" .. (me:match("%-(.+)$") or "")] then from = first .. "-" .. me:match("%-(.+)$")
        else for k, ch in pairs(chars) do if (type(ch) == "table" and ch.name == first) or tostring(k):match("^([^%-]+)") == first then from = k; break end end end
    end
    local M = ns.Market
    return X.PlanSell(jobs, { item = id, qty = e.q, from = from or X.Me(), name = M and M.NameOf and pc(M.NameOf, id) or nil, at = num(pc(_G.time)) }) ~= nil
end
-- listed (or sold): the plan is done
function S.PlanDone(id) local X = ns.Transfer; if X then X.DropSell(X.DB(), X.Me(), id) end end
-- the bank prompt text: "John: take out 7 items to sell (~4g 88s)" and the progress "3 / 7"; nil when nothing is planned
function S.BankPromptText(p, coinF)
    if not p or p.total == 0 then return nil end
    local t = p.n > 0 and string.format(L["John: take out %d items to sell"], p.n) .. (p.value > 0 and (" (~" .. coinF(p.value) .. ")") or "")
        or L["John: all planned items are in your bags. List them at the auction house."]
    return t, string.format("%d / %d", p.done, p.total)
end
-- planned items in the bags when the AH opens -> the toast line, nil without any
function S.AHReminderText(rows)
    local n = 0
    for _, r in ipairs(rows or {}) do if r.planned and not r.bank and not r.done then n = n + 1 end end
    return n > 0 and string.format(L["John: %d planned items ready to list - List Next"], n) or nil, n
end

-- "John says wait · usually 2s 80c, now 2s 34c"
function S.WaitText(r, coin) return string.format(L["John says wait · usually %s, now %s"], coin(r.avg or r.mv), coin(r.lowest)) end

-- rows List Next may post: ready (not kept / removed / vendor-better / in the bank / done / in flight), waiting ones only when
-- they are shown and set to Sell anyway
function S.Listable(r, showWaiting)
    if r.bank or not r.price or r.done or r.pending or (num(r.qty) or 0) <= 0 or r.kind then return false end
    if r.state == "waiting" then return (showWaiting and r.anyway) and true or false end
    return not r.vendorBetter
end
function S.Next(rows, showWaiting) -- planned sales first (taken out of the bank for this)
    for _, r in ipairs(rows) do if r.planned and S.Listable(r, showWaiting) then return r end end
    for _, r in ipairs(rows) do if S.Listable(r, showWaiting) then return r end end
end
-- column sort (owner 2026-12-09): key "name" | "each" | "trend" | "net" | "deposit" | "qty"; kept / not-for-now rows stay last
S.SORT_KEY = { name = "name", each = "gross", trend = "trend", net = "value", deposit = "deposit", qty = "qty" }
function S.SortRows(rows, key, desc)
    local f = S.SORT_KEY[key] or "value"
    table.sort(rows, function(a, b)
        local ka, kb = a.kind and 2 or 1, b.kind and 2 or 1
        if ka ~= kb then return ka < kb end
        local x, y = a[f], b[f]
        if f == "name" then x, y = tostring(x or ""):lower(), tostring(y or ""):lower() end
        if x == nil or y == nil then if x ~= y then return x ~= nil end return a.id < b.id end
        if x ~= y then if desc then return x > y end return x < y end
        return a.id < b.id
    end)
    return rows
end
-- where the item is, from the newest scans: "in bags" / "in reagent bag" / "in bank"; planned ones say what comes next
function S.Where(r)
    if r.bank then return r.planned and L["in bank · planned"] or L["in bank"] end
    local w = r.reagent and L["in reagent bag"] or L["in bags"]
    return r.planned and (w .. " · " .. L["ready to list"]) or w
end
-- once per capital visit with planned sales still in the bank: st = {city (the last reminded)}, zone now -> true to remind
S.CAPITALS = { ["Stormwind City"] = true, ["Ironforge"] = true, ["Darnassus"] = true, ["Orgrimmar"] = true, ["Thunder Bluff"] = true, ["Undercity"] = true }
function S.CityReminder(st, zone, n)
    if not S.CAPITALS[zone or ""] then st.city = nil; return false end -- left the city: the next visit reminds again
    if st.city == zone or (n or 0) <= 0 then return false end
    st.city = zone
    return true
end
function S.Left(rows, showWaiting) local n = 0; for _, r in ipairs(rows) do if S.Listable(r, showWaiting) then n = n + 1 end end return n end

-- header numbers over the shown rows: revenue (gross; vendor value for vendor-better rows), profit (net after cut and deposit, vendor
-- value for vendor-better rows), deposit, the counts
function S.Totals(rows, showWaiting)
    local t = { revenue = 0, profit = 0, deposit = 0, ready = 0, waiting = 0, kept = 0, notnow = 0 }
    for _, r in ipairs(rows) do
        if r.kind then t[r.kind] = (t[r.kind] or 0) + 1
        elseif r.state == "waiting" then t.waiting = t.waiting + 1 end
        if not r.kind and r.done ~= "ok" and (r.state ~= "waiting" or showWaiting) then
            if r.vendorBetter then t.revenue, t.profit = t.revenue + r.vendorTotal, t.profit + r.vendorTotal
            elseif r.price then t.revenue, t.profit, t.deposit = t.revenue + r.gross, t.profit + r.net, t.deposit + r.deposit end
        end
        if S.Listable(r, showWaiting) then t.ready = t.ready + 1 end
    end
    return t
end

-- posting, one click = one post. env = {combat, busy (AH throttle), money, post(r) -> count | nil, err}. q: the posts in flight,
-- oldest first. -> true when the post went out (the result comes as an event: S.OnResult)
function S.ListRow(q, r, env)
    r.msg = nil
    if env.combat then r.msg = L["Not in combat"]; return false end
    if env.busy then r.msg = L["The auction house is busy: click again"]; return false end
    if env.money and r.deposit and env.money < r.deposit then r.done, r.msg = "err", L["Not enough money for the deposit"]; return false end
    local n, err = env.post(r)
    if not n then r.done, r.msg = "err", err or L["Could not post"]; return false end
    r.pending = n; q[#q + 1] = r
    return true
end
-- the oldest post in flight: ok (listed), else failed with msg; throttled: dropped by the AH, the row stays to click again
function S.OnResult(q, ok, msg, throttled)
    local r = table.remove(q, 1)
    if not r then return nil end
    local n = r.pending or 0
    r.pending = nil
    if throttled then r.msg = L["The auction house is busy: click again"]
    elseif ok then
        r.qty, r.listed = (r.qty or 0) - n, (r.listed or 0) + n
        if r.qty <= 0 then r.qty, r.done = 0, "ok" end
        if r.planned then S.PlanDone(r.id); r.planned = nil end
        r.msg = nil
        S.Calc(r)
    else r.done, r.msg = "err", msg or L["The auction house refused the post"] end
    return r
end

---------------------------------------------------------------- client reads
local function info(id) local CP = ns.Compat; if CP and CP.ItemInfo then return CP.ItemInfo(id) end end
-- -> {[id] = {id, qty, bound, quest, bag, slot}} from the bags (unbound stacks only count), and the bank as last seen
function S.ReadBags()
    local out, CC = {}, _G.C_Container
    local E = _G.Enum
    local rb = type(E) == "table" and type(E.BagIndex) == "table" and num(E.BagIndex.ReagentBag) -- the reagent bag (Forever: 5)
    for _, b in ipairs(ns.BagIDs()) do
        for s = 1, num(pc(CC and CC.GetContainerNumSlots or _G.GetContainerNumSlots, b)) or 0 do
            local d = pc(CC and CC.GetContainerItemInfo, b, s)
            local id = type(d) == "table" and num(d.itemID)
            if id then
                local q = pc(CC and CC.GetContainerItemQuestInfo, b, s)
                local e = out[id] or { id = id, qty = 0, bound = true }
                out[id] = e
                if type(q) == "table" and (q.isQuestItem or q.questID) then e.quest = true end
                if not d.isBound then e.bound = false; e.qty = e.qty + (num(d.stackCount) or 1); e.bag, e.slot = e.bag or b, e.slot or s end
                if rb and b == rb and e.reagent == nil then e.reagent = true elseif b ~= rb then e.reagent = false end
            end
        end
    end
    return out
end
function S.ReadBank()
    local d = _G.TorporSimDB
    local k = tostring(pc(_G.UnitName, "player") or "?") .. "-" .. tostring(pc(_G.GetRealmName) or "?")
    local e = type(d) == "table" and type(d.chars) == "table" and d.chars[k]
    local out = {}
    for _, x in ipairs(type(e) == "table" and type(e.bank) == "table" and e.bank or {}) do
        local id = type(x) == "table" and num(x[1])
        if id then out[id] = out[id] or { id = id, qty = 0, bank = true }; out[id].qty = out[id].qty + (num(x[2]) or 1) end
    end
    return out, type(e) == "table" and num(e.bankAt) or nil
end
local function wantedFn()
    local set = {}
    local B = ns.BiS
    for _, l in ipairs(B and B.Lists and pc(B.Lists) or {}) do for _, id in pairs(type(l.set) == "table" and l.set or {}) do if num(id) then set[num(id)] = true end end end
    return function(id) return set[id] or (ns.Wanted and pc(ns.Wanted, id) ~= nil) or false end
end
local function craftedSet()
    local set, CB = {}, ns.Crafts
    local known = CB and CB.Known and pc(CB.Known)
    for _, t in pairs(type(known) == "table" and known or {}) do for k, who in pairs(t) do local id = who == "" and num(tostring(k):match("^i(%d+)$")); if id then set[id] = true end end end
    return set
end
function S.AHKey() local A = ns.AH; return A and (A.open and A.openKey or (A.Mine and A.Mine())) or "Alliance" end
local function deposit(it, dur, key)
    local C, A = _G.C_AuctionHouse, ns.AH
    if A and A.open and type(C) == "table" and not it.bank then
        local d = C.CalculateCommodityDeposit and pc(C.CalculateCommodityDeposit, it.id, dur, it.qty)
        if not num(d) and it.bag and C.CalculateItemDeposit and _G.ItemLocation then
            local loc = pc(_G.ItemLocation.CreateFromBagAndSlot, _G.ItemLocation, it.bag, it.slot)
            d = loc and pc(C.CalculateItemDeposit, loc, dur, 1)
            if num(d) then d = d * it.qty end
        end
        if num(d) then return d / max(1, it.qty), true end
    end
    return S.EstDeposit(it.vendor, 1, dur, key), false
end

-- the quick scan -> rows (sale rows first by value, then kept / not for now), meta {at, bankAt, live}
function S.Scan(o)
    o = o or {}
    local c, R, M = cdb(), ns.PriceRule, ns.Market
    local key = S.AHKey()
    local items = S.ReadBags()
    local bank, bankAt = S.ReadBank()
    for id, e in pairs(bank) do if not items[id] then items[id] = e end end
    local LV = ns.Level
    local ctx = { class = LV and LV.PlayerClass and LV.PlayerClass() or "", keep = c.keep, skip = c.skip,
        vendorSeen = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.vendorSeen or {}, wanted = wantedFn() }
    local crafted = o.crafted and craftedSet()
    local rows, live = {}, false
    local cut = M and M.Cut and M.Cut(key) or 0.05
    for id, it in pairs(items) do
        local name, _, _, _, _, _, _, _, _, _, sell, cls, sub, bind = info(id)
        it.name, it.vendor = name, num(sell) or 0
        it.quest = it.quest or num(cls) == 12
        it.food = num(cls) == 0 and num(sub) == 5
        if it.bank and num(bind) == 1 then it.bound = true end
        local kind, why = S.Classify(it, ctx)
        if kind ~= "hide" and it.qty > 0 and (not crafted or crafted[id]) then
            local _, s = R.Suggest(id, key)
            if s.price or it.vendor > 0 then
                local du, isLive = deposit(it, o.dur or 2, key)
                live = live or isLive
                local r = S.Row(it, s, { cut = cut, depUnit = du, waitPct = o.waitPct, price = (o.prices or {})[id] })
                r.kind, r.kindWhy, r.name, r.bag, r.reagent = kind, why, name, it.bag, it.reagent
                r.planned = o.planned and o.planned[id] and true or nil
                rows[#rows + 1] = r
            end
        end
    end
    local function rank(r) return r.kind and 2 or 1 end
    table.sort(rows, function(a, b)
        if rank(a) ~= rank(b) then return rank(a) < rank(b) end
        if a.value ~= b.value then return a.value > b.value end
        return a.id < b.id
    end)
    return rows, { at = num(pc(_G.time)) or os.time(), bankAt = bankAt, live = live, key = key }
end

---------------------------------------------------------------- the page
local QMARK = "Interface\\Icons\\INV_Misc_QuestionMark"
local CHECK = " |TInterface\\Buttons\\UI-CheckBox-Check:14:14|t" -- a texture: the game font has no check mark
local function coin(c) local M = ns.Market; return c and M and M.Coin and M.Coin(floor(c + 0.5)) or "-" end
local GOLD_T, GREEN_T, RED_T, AMBER_T, MUTED_T = "|cffF0B938", "|cff4CC26A", "|cffD92B2B", "|cffFF9F1C", "|cff9AA1AD"
local function badge(t)
    if not t then return "" end
    local p = floor(t * 100 + 0.5)
    if p == 0 then return MUTED_T .. "0%|r" end
    return (p > 0 and GREEN_T or (p <= -10 and RED_T or AMBER_T)) .. string.format("%+d%%", p) .. "|r"
end
-- one row's money line: "6 @ 19s 40c = 1g 16s 40c"
function S.MathText(r) return r.price and string.format("%d @ %s = %s", r.qty, coin(r.price), coin(r.gross)) or string.format(L["%d · no AH price"], r.qty or 0) end

function S.Build(parent)
    local Th, P = ns.Theme, ns.Panels
    if not (_G.CreateFrame and Th and P and P.NewList) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetAllPoints()
    local V = { rows = {}, shown = {}, q = {}, dur = 2, prices = {}, waiting = false, crafted = false, hideLoss = false, showKept = false }
    f.V = V
    S.queue = V.q
    local c = cdb()
    V.waitPct = num(c.waitPct) or 15
    -- header: counts left, Quick scan right
    local head = Th.Text(f, "", Th.C.text, true); head:SetPoint("TOPLEFT", 6, -6); head:SetWordWrap(false)
    local scanB = Th.Button(f, L["Quick scan"], 90, function() f:Rescan() end, true, 20); scanB:SetPoint("TOPRIGHT", -6, -4)
    scanB.tip = L["Read your bags again (and the bank as last seen)"]
    -- the shared AH scan bar (AH.ProgressBar, the one on Market and the AH window): a scan started anywhere shows here too
    local A0 = ns.AH
    local pb = A0 and A0.ProgressBar and A0.ProgressBar(f, 380)
    if pb then pb:SetPoint("RIGHT", scanB, "LEFT", -8, 0); pcall(pb.SetFrameLevel, pb, (tonumber(pc(f.GetFrameLevel, f)) or 1) + 10) end
    f.scanBar = pb
    local status = Th.Text(f, "", Th.C.muted); status:SetPoint("RIGHT", scanB, "LEFT", -8, 0); status:SetJustifyH("RIGHT")
    head:SetPoint("RIGHT", status, "LEFT", -8, 0)
    local sums = Th.Text(f, "", Th.C.text); sums:SetPoint("TOPLEFT", 6, -26); sums:SetWordWrap(false)
    -- toggles
    local function toggle(label, get, set, tip)
        local b = Th.Button(f, "", 10, nil, false, 18)
        function b.paint() b:SetText((get() and (GREEN_T .. "[x]|r ") or "[ ] ") .. L[label]); local w = b:GetFontString() and num(b:GetFontString():GetStringWidth()); b:SetWidth(floor((w or #label * 6 + 24) + 12)) end
        b:SetScript("OnClick", function() set(not get()); b.paint(); f:Paint() end)
        b.tip = tip
        b.paint()
        return b
    end
    local tCraft = toggle("Crafted only", function() return V.crafted end, function(v) V.crafted = v; f:Rescan() end, L["Only items you can craft"])
    tCraft:SetPoint("TOPLEFT", 6, -44)
    local tLoss = toggle("Hide losses", function() return V.hideLoss end, function(v) V.hideLoss = v end, L["Hide rows where the auction house pays less than the vendor"])
    tLoss:SetPoint("LEFT", tCraft, "RIGHT", 4, 0)
    local tWait = toggle("Show waiting", function() return V.waiting end, function(v) V.waiting = v end, L["Show the items John says to hold for now"])
    tWait:SetPoint("LEFT", tLoss, "RIGHT", 4, 0)
    local tKept = toggle("Show kept", function() return V.showKept end, function(v) V.showKept = v end, L["Show kept and not-for-now items (to undo Keep or x)"])
    tKept:SetPoint("LEFT", tWait, "RIGHT", 4, 0)
    local waitB = Th.Button(f, "", 96, nil, false, 18); waitB:SetPoint("LEFT", tKept, "RIGHT", 4, 0)
    waitB.tip = L["John says wait when the lowest is this far under the average"]
    local function paintWait() waitB:SetText(string.format(L["Wait at -%d%%"], V.waitPct)) end
    waitB:SetScript("OnClick", function() V.waitPct = ({ [10] = 15, [15] = 20, [20] = 25, [25] = 10 })[V.waitPct] or 15; c.waitPct = V.waitPct; paintWait(); f:Rescan() end)
    paintWait()
    -- "Vendor all at the merchant": only the vendor-better rows, each row's button sells one stack (a click per item: the game's rule)
    local vendB = Th.Button(f, L["Vendor all at the merchant"], 160, function() V.vendorOnly = not V.vendorOnly; f:Paint() end, false, 18)
    vendB:SetPoint("TOPRIGHT", -6, -26); vendB:Hide()
    vendB.tip = L["Lists only what the vendor pays more for; click Vendor on each"]
    local allWaitB = Th.Button(f, L["Sell All Waiting"], 110, function() for _, r in ipairs(V.rows) do if r.state == "waiting" and not r.kind then r.anyway = true end end; V.waiting = true; tWait.paint(); f:Paint() end, false, 18)
    allWaitB:SetPoint("LEFT", waitB, "RIGHT", 4, 0)
    allWaitB.tip = L["Mark every waiting item Sell anyway (posted at the average, not the low price)"]
    -- column heads (right-aligned numbers)
    local COLS = { { "Each / total", 150 }, { "Trend", 44 }, { "Net", 92 }, { "Deposit", 62 } }
    local CTRL = 36 + 4 + 76 + 4 + 64 + 4 + 40 + 4 + 18 + 8 -- qty, price, List, Keep, x
    local x = -(CTRL + 22)
    -- clickable heads (owner 2026-12-09: "allow me to sort here"), ^ / v on the sorted one, remembered; Net descending by default
    c.sort = c.sort or "net"; if c.desc == nil then c.desc = true end
    local heads = {}
    local function head(text, key, w, point, hx, just)
        local b = _G.CreateFrame("Button", nil, f); b:SetSize(w, 14); b:SetPoint(point, hx, -68)
        local t = Th.Text(b, L[text], Th.C.gold); t:SetAllPoints(); t:SetJustifyH(just)
        b.t, b.label, b.key = t, L[text], key
        b:SetScript("OnClick", function() if c.sort == key then c.desc = not c.desc else c.sort, c.desc = key, key ~= "name" end; f:Paint() end)
        heads[#heads + 1] = b
    end
    head("Item", "name", 160, "TOPLEFT", 32, "LEFT")
    local HK = { "each", "trend", "net", "deposit" }
    for i = #COLS, 1, -1 do
        head(COLS[i][1], HK[i], COLS[i][2], "TOPRIGHT", x, "RIGHT")
        x = x - COLS[i][2] - 6
    end
    head("Qty / price", "qty", 90, "TOPRIGHT", -(22 + 18 + 4 + 40 + 4 + 64 + 4 + 8) + 0, "RIGHT")
    local function paintHeads() for _, b in ipairs(heads) do b.t:SetText(b.label .. (c.sort == b.key and (c.desc and " v" or " ^") or "")) end end
    -- "Plan all in bank": the shown bank rows
    local planAll = Th.Button(f, L["Plan all in bank"], 110, function()
        for _, r in ipairs(V.shown or {}) do if r.bank and not r.kind and not r.planned then S.TogglePlan(r) end end
        f:Rescan()
    end, false, 18)
    planAll.tip = L["Plans every bank row shown (with the filters): John reminds you at the bank"]
    planAll:SetPoint("LEFT", allWaitB, "RIGHT", 4, 0)
    local hr = Th.Fill(f, Th.C.border); hr:SetHeight(1); hr:SetPoint("TOPLEFT", 0, -82); hr:SetPoint("TOPRIGHT", 0, -82)
    local function box(p, w)
        local ok, eb = pcall(_G.CreateFrame, "EditBox", nil, p, "InputBoxTemplate")
        if not ok then eb = _G.CreateFrame("EditBox", nil, p) end
        eb:SetSize(w, 18); eb:SetAutoFocus(false); eb:SetJustifyH("RIGHT")
        eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        return eb
    end
    local list
    local function makeRow(p)
        local r = Th.Row(p, 30)
        r.val:Hide(); r.sub:ClearAllPoints()
        r.icon:SetSize(22, 22); r.icon:ClearAllPoints(); r.icon:SetPoint("LEFT", 4, 0)
        r.x = Th.Button(r, "x", 18, nil, false, 18); r.x:SetPoint("RIGHT", -8, 0); r.x.tip = L["Not for now: leave it out of the sale (undo under Show kept)"]
        r.keep = Th.Button(r, L["Keep"], 40, nil, false, 18); r.keep:SetPoint("RIGHT", r.x, "LEFT", -4, 0)
        r.list = Th.Button(r, L["List"], 64, nil, true, 18); r.list:SetPoint("RIGHT", r.keep, "LEFT", -4, 0)
        r.price = box(r, 70); r.price:SetPoint("RIGHT", r.list, "LEFT", -6, 0)
        r.qty = box(r, 30); r.qty:SetPoint("RIGHT", r.price, "LEFT", -8, 0); r.qty:SetNumeric(true)
        r.cols = {}
        local x2 = -(CTRL + 2)
        for i = #COLS, 1, -1 do
            local t = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); t:SetJustifyH("RIGHT"); t:SetWordWrap(false); t:SetWidth(COLS[i][2]); t:SetPoint("RIGHT", x2, 5)
            r.cols[i] = t; x2 = x2 - COLS[i][2] - 6
        end
        r.name:ClearAllPoints(); r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 6, 1); r.name:SetPoint("RIGHT", r.cols[1], "LEFT", -6, 0)
        r.sub:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 6, -1); r.sub:SetPoint("RIGHT", r.qty, "LEFT", -10, 0)
        r.x:SetScript("OnClick", function(self) local d = self:GetParent().d; if d then c.skip[d.id] = not c.skip[d.id] or nil; f:Rescan() end end)
        r.keep:SetScript("OnClick", function(self) local d = self:GetParent().d; if d then c.keep[d.id] = not c.keep[d.id] or nil; f:Rescan() end end)
        r.list:SetScript("OnClick", function(self) local d = self:GetParent().d; if d then f:ListOne(d) end end)
        r.qty:SetScript("OnEnterPressed", function(self) local d = self:GetParent().d; if d then d.qty = math.min(max(1, num(self:GetText()) or d.qty), d.have or d.qty); S.Calc(d) end; self:ClearFocus(); f:Paint() end)
        r.price:SetScript("OnEnterPressed", function(self)
            local d, Sh = self:GetParent().d, ns.Shop
            local v = Sh and Sh.ParseCoin and Sh.ParseCoin(self:GetText())
            if d and v and v > 0 then d.price = v; V.prices[d.id] = v; S.Calc(d) end
            self:ClearFocus(); f:Paint()
        end)
        r:SetScript("OnClick", function(self) if self.d then V.sel = self.d; f:Paint() end end)
        r:SetScript("OnEnter", function(self)
            local G, d = _G.GameTooltip, self.d
            if not (G and d) then return end
            G:SetOwner(self, "ANCHOR_RIGHT"); pcall(G.SetHyperlink, G, "item:" .. d.id)
            local R = ns.PriceRule
            if R and d.price then G:AddLine(R.Reason(d.s), 0.94, 0.72, 0.22, true) end
            G:AddLine(string.format(L["AH cut %s · deposit %s%s · vendor %s"], coin(d.cutC or 0), coin(d.deposit or 0), V.meta and V.meta.live and "" or L[" (estimate)"], coin(d.vendorTotal)), 0.6, 0.63, 0.68, true)
            G:Show()
        end)
        return r
    end
    local function render(r, i)
        local d = V.shown[i]
        r.d = d
        local n, ic, q
        local M = ns.Market
        if M and M.Info then n, ic, q = M.Info(d.id) end
        r.icon:SetItem(ic or QMARK, q)
        r.name:SetText((n or d.name or ("#" .. d.id)) .. " " .. (d.planned and GOLD_T or MUTED_T) .. S.Where(d) .. "|r")
        local col = q and Th.QualityColor(q) or Th.C.text
        r.name:SetTextColor(col[1], col[2], col[3])
        if d == V.sel then r.bg:Show() else r.bg:Hide() end
        local sub
        if d.kind then sub = MUTED_T .. (d.kind == "kept" and L["Kept"] or L["Not for now"]) .. ": " .. d.kindWhy .. "|r"
        elseif d.done == "ok" then sub = GREEN_T .. L["Listed"] .. CHECK .. "|r"
        elseif d.done == "err" then sub = RED_T .. (d.msg or L["Could not post"]) .. "|r"
        elseif d.pending then sub = MUTED_T .. L["Posting..."] .. "|r"
        elseif d.msg then sub = AMBER_T .. d.msg .. "|r"
        elseif d.state == "waiting" and not d.anyway then sub = GOLD_T .. S.WaitText(d, coin) .. "|r"
        elseif d.vendorBetter then sub = RED_T .. (S.VendorWarn(d, coin) or string.format(L["vendor is better: %s"], coin(d.vendorTotal))) .. "|r"
        else sub = MUTED_T .. (ns.PriceRule and ns.PriceRule.Reason(d.s) or "") .. "|r" end
        if d.listed and not d.done then sub = GREEN_T .. string.format(L["Listed %d"] .. CHECK, d.listed) .. "|r · " .. sub end
        r.sub:SetText(sub)
        r.cols[1]:SetText(S.MathText(d))
        r.cols[2]:SetText(badge(d.trend))
        r.cols[3]:SetText(d.vendorBetter and (AMBER_T .. L["vendor"] .. "|r " .. coin(d.vendorTotal)) or (d.net and ((d.net < 0 and RED_T or "") .. coin(d.net)) or "-"))
        r.cols[4]:SetText(d.price and (coin(d.deposit) .. (V.meta and V.meta.live and "" or "~")) or "-")
        local ahOpen = ns.AH and ns.AH.open
        if d.bank and not d.kind then -- in the bank: plan it (taken out on the next bank visit), a second click unplans
            r.list:SetText(d.planned and L["Planned"] or L["Plan"]); r.list:SetWidth(64); r.list:Show(); r.list:SetEnabled(true)
            r.list.tip = d.planned and L["Planned: John reminds you at the bank. Click to unplan"] or L["Plan to sell: take it out on your next bank visit"]
        end
        local vend = d.vendorBetter and not d.kind and not d.bank and S.MerchantOpen()
        if not d.bank then
            local canList = vend or (ahOpen and d.price and not d.kind and not d.done and not d.pending and (d.qty or 0) > 0)
            r.list:SetText(vend and L["Vendor"] or d.state == "waiting" and not d.anyway and L["Sell anyway"] or L["List"])
            r.list:SetWidth(d.state == "waiting" and not d.anyway and 76 or 64)
            r.list:SetShown(not d.kind); r.list:SetEnabled(canList and true or false)
            r.list.tip = vend and L["Sell a stack to the merchant"] or not ahOpen and L["Open the auction house to post"]
                or d.vendorBetter and L["Under vendor price: asks first"] or nil
        end
        r.keep:SetText(d.kind == "kept" and c.keep[d.id] and L["Unkeep"] or L["Keep"]); r.keep:SetShown(not d.kind or (d.kind == "kept" and c.keep[d.id]) and true or false)
        r.x:SetText(d.kind == "notnow" and c.skip[d.id] and "+" or "x"); r.x:SetShown(not d.kind or (d.kind == "notnow" and c.skip[d.id]) and true or false)
        r.qty:SetShown(not d.kind); r.price:SetShown(not d.kind and d.price and true or false)
        if not r.qty:HasFocus() then r.qty:SetText(tostring(d.qty or 0)) end
        if not r.price:HasFocus() then r.price:SetText(d.price and M and M.Plain and M.Plain(coin(d.price)) or "") end
        r:SetAlpha((d.kind or d.done == "ok") and 0.55 or 1)
    end
    list = P.NewList(f, "TorporSimSellScroll", 10, 30, makeRow, render, 0, -86, 600).fill(22, 62)
    -- My price strip (the selected row) and the footer
    local myL = Th.Text(f, "", Th.C.text); myL:SetPoint("BOTTOMLEFT", 6, 40); myL:SetWordWrap(false)
    local myBox = box(f, 90); myBox:SetPoint("LEFT", myL, "RIGHT", 8, 0); myBox:SetJustifyH("LEFT")
    local function setMy(v) local R = ns.PriceRule; if V.sel and R then R.SetMy(V.sel.id, v); V.prices[V.sel.id] = nil; f:Rescan() end end
    local mySet = Th.Button(f, L["Set"], 44, function() local Sh = ns.Shop; setMy(Sh and Sh.ParseCoin and Sh.ParseCoin(myBox:GetText())); myBox:ClearFocus() end, false, 18)
    mySet:SetPoint("LEFT", myBox, "RIGHT", 6, 0)
    local myClear = Th.Button(f, L["Clear"], 50, function() setMy(nil) end, false, 18); myClear:SetPoint("LEFT", mySet, "RIGHT", 4, 0)
    local myNote = Th.Text(f, "", Th.C.muted); myNote:SetPoint("LEFT", myClear, "RIGHT", 8, 0); myNote:SetPoint("RIGHT", f, "RIGHT", -8, 0); myNote:SetWordWrap(false)
    myBox:SetScript("OnEnterPressed", function() mySet:Click() end)
    local durB = Th.Button(f, "", 90, function() V.dur = V.dur % 3 + 1; f:Rescan() end, false, 22); durB:SetPoint("BOTTOMLEFT", 6, 6)
    durB.tip = L["Auction duration (the deposit grows with it)"]
    local depT = Th.Text(f, "", Th.C.text); depT:SetPoint("LEFT", durB, "RIGHT", 10, 0)
    local nextB = Th.Button(f, "", 200, nil, true, 26); nextB:SetPoint("BOTTOMRIGHT", -8, 4)
    local foot = Th.Text(f, "", Th.C.muted); foot:SetPoint("LEFT", depT, "RIGHT", 14, 0); foot:SetPoint("RIGHT", nextB, "LEFT", -10, 0); foot:SetWordWrap(false)

    local function env()
        local C = _G.C_AuctionHouse
        local ready = type(C) == "table" and C.IsThrottledMessageSystemReady and pc(C.IsThrottledMessageSystemReady)
        return { combat = pc(_G.InCombatLockdown) and true or false, busy = ready == false, money = num(pc(_G.GetMoney)),
            post = function(r)
                local A = ns.AuctionTools
                if not (A and A.SellAll) then return nil, L["Posting is not available"] end
                r.before = num(pc((_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount, r.id)) or 0
                return A.SellAll(r.id, { price = r.price, qty = r.qty, dur = V.dur, confirmed = r.confirmed })
            end }
    end
    function f.ListOne(_, d) -- one hardware click: Plan (in the bank), Vendor (merchant open), Sell anyway (first click on a waiting row) or one post
        if d.bank then S.TogglePlan(d); f:Rescan(); return end
        if d.vendorBetter and S.MerchantOpen() then S.VendorOne(d.id); return end
        if not (ns.AH and ns.AH.open) then return end
        if d.vendorBetter and not d.confirmed then -- under vendor: "List below vendor price anyway?" first
            S.ConfirmPost(d, function() d.confirmed = true; S.ListRow(V.q, d, env()); f:Paint() end)
            return
        end
        if d.state == "waiting" and not d.anyway then d.anyway = true; d.price = V.prices[d.id] or d.price; f:Paint(); return end
        S.ListRow(V.q, d, env()); f:Paint()
    end
    nextB:SetScript("OnClick", function()
        if not (ns.AH and ns.AH.open) then return end
        local r = S.Next(V.shown, V.waiting)
        if r then S.ListRow(V.q, r, env()) end
        f:Paint()
    end)
    function f.Paint()
        pcall(function()
            local shown = {}
            for _, r in ipairs(V.rows) do
                local ok = (not r.kind or V.showKept) and (r.state ~= "waiting" or V.waiting or r.kind)
                if ok and V.hideLoss and not r.kind and (r.vendorBetter or (r.net or 0) < 0) then ok = false end
                if V.vendorOnly and S.MerchantOpen() and not (r.vendorBetter and not r.kind) then ok = false end
                if ok then shown[#shown + 1] = r end
            end
            S.SortRows(shown, c.sort, c.desc)
            paintHeads()
            V.shown = shown
            local t = S.Totals(V.rows, V.waiting)
            head:SetText(string.format(L["Ready to sell: %s%d|r   Waiting: %d   Kept: %d   Not for now: %d"], GREEN_T, t.ready, t.waiting, t.kept, t.notnow))
            local vn, vt = S.VendorThese(V.rows)
            sums:SetText(string.format(L["Potential revenue: %s   Estimated profit: %s%s"], coin(t.revenue), coin(t.profit), V.meta and V.meta.live and "" or (MUTED_T .. L["  (estimate: auction house closed)"] .. "|r"))
                .. (vn > 0 and ("   " .. RED_T .. string.format(L["Vendor these: %d items, %s"], vn, "|r" .. coin(vt))) or ""))
            vendB:SetShown(vn > 0 and S.MerchantOpen())
            local M = ns.Market
            status:SetText(V.meta and string.format(L["Last scan %s ago"], M and M.Age and M.Age((num(pc(_G.time)) or 0) - V.meta.at) or "?") or "")
            durB:SetText(string.format(L["Duration: %dh"], S.DUR_HOURS[V.dur]))
            depT:SetText(L["Deposit total:"] .. " " .. coin(t.deposit))
            local open, left = ns.AH and ns.AH.open, S.Left(V.shown, V.waiting)
            nextB:SetText(string.format(L["List Next (%d left)"], left)); nextB:SetEnabled((open and left > 0) and true or false)
            foot:SetText(not open and L["Open the auction house to post; prices are from your last scans and TSM."] or "")
            local sel = V.sel
            myL:SetText(sel and string.format(L["My price for %s:"], sel.name or ("#" .. sel.id)) or L["My price: pick a row"])
            local my = sel and ns.PriceRule and ns.PriceRule.My(sel.id)
            if not myBox:HasFocus() then myBox:SetText(my and M and M.Plain(coin(my)) or "") end
            myNote:SetText(sel and (my and L["Set: posts at this price"] or L["Not set, the AH price is used"]) or "")
            for _, b in ipairs({ myBox, mySet, myClear }) do b:SetShown(sel and true or false) end
            tCraft.paint(); tLoss.paint(); tWait.paint(); tKept.paint()
            list.update(#shown)
        end)
    end
    function f.Rescan()
        pcall(function()
            local old = {}
            for _, r in ipairs(V.rows) do old[r.id] = r end
            local rows, meta = S.Scan({ dur = V.dur, waitPct = V.waitPct, crafted = V.crafted, prices = V.prices, planned = S.Planned() })
            for _, r in ipairs(rows) do -- keep what happened this session (listed, failed, Sell anyway)
                local o = old[r.id]
                r.have = r.qty
                if o then r.anyway, r.listed = o.anyway, o.listed; if o.done or o.pending then r.done, r.pending, r.msg, r.qty = o.done, o.pending, o.msg, o.qty; S.Calc(r) end end
                for i, p in ipairs(V.q) do if p.id == r.id then V.q[i] = r end end
                if V.sel and V.sel.id == r.id then V.sel = r end
            end
            V.rows, V.meta = rows, meta
        end)
        f:Paint()
    end
    S.page = f
    return f
end

---------------------------------------------------------------- reminders: the bank prompt, the AH toast, the capital city
local function coinF(c) local M = ns.Market; return M and M.Coin and M.Coin(c) or tostring(c) end
function S.PaintBankPrompt()
    local X = ns.Transfer
    local fr = S.bankPrompt
    local p = X and X.SellPrompt(X.DB(), X.Me())
    local t, prog = S.BankPromptText(p, coinF)
    if not (X and X.atBank and t) then if fr then fr:Hide() end return nil end
    local Th = ns.Theme
    if not fr and Th and _G.CreateFrame then
        fr = _G.CreateFrame("Frame", nil, _G.UIParent, "BackdropTemplate"); fr:SetSize(380, 52)
        if Th.Backdrop then Th.Backdrop(fr, Th.C.panel, Th.C.gold) end
        local bf = _G.BankFrame
        if bf and bf.IsShown and bf:IsShown() then fr:SetPoint("BOTTOM", bf, "TOP", 0, 6) else fr:SetPoint("TOP", _G.UIParent, "TOP", 0, -120) end
        fr:SetFrameStrata("DIALOG")
        fr.text = Th.Text(fr, "", Th.C.gold); fr.text:SetPoint("TOPLEFT", 10, -8); fr.text:SetPoint("RIGHT", -110, 0); fr.text:SetWordWrap(true)
        fr.prog = Th.Text(fr, "", Th.C.muted); fr.prog:SetPoint("BOTTOMLEFT", 10, 8)
        fr.btn = Th.Button(fr, L["Take out"], 90, function() X.TakeOutNext(); S.PaintBankPrompt() end, true, 24); fr.btn:SetPoint("RIGHT", -10, 0)
        S.bankPrompt = fr
    end
    if not fr then return t, prog end
    fr.text:SetText(t); fr.prog:SetText(prog); fr.btn:SetShown(p.n > 0); fr:Show()
    return t, prog
end
S.city = {}

---------------------------------------------------------------- wiring
if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    for _, e in ipairs({ "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", "UI_ERROR_MESSAGE",
        "BAG_UPDATE_DELAYED", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "MERCHANT_SHOW", "MERCHANT_CLOSED", "BANKFRAME_OPENED", "BANKFRAME_CLOSED",
        "ZONE_CHANGED_NEW_AREA" }) do pcall(fr.RegisterEvent, fr, e) end
    fr:SetScript("OnEvent", function(_, e, a, b)
        local q, pg = S.queue, S.page
        if e == "BANKFRAME_OPENED" or e == "BANKFRAME_CLOSED" or e == "BAG_UPDATE_DELAYED" then -- Transfer sets atBank first (its frame loads earlier)
            local C = _G.C_Timer
            if C and C.After then C.After(0.1, function() pcall(S.PaintBankPrompt) end) else pcall(S.PaintBankPrompt) end
        end
        if e == "ZONE_CHANGED_NEW_AREA" then
            local X = ns.Transfer
            local n = X and X.SellPrompt(X.DB(), X.Me()).n or 0
            if S.CityReminder(S.city, pc(_G.GetRealZoneText), n) and ns.Theme and ns.Theme.Toast then
                pcall(ns.Theme.Toast, "John", string.format(L["%d items planned to sell are in your bank: visit it while you are here"], n))
            end
            return
        end
        if e == "AUCTION_HOUSE_SHOW" then -- planned items in the bags: a toast, List Next starts with them
            local rows = S.Scan({ planned = S.Planned() })
            local t = S.AHReminderText(rows)
            if t and ns.Theme and ns.Theme.Toast then pcall(ns.Theme.Toast, "John", t) end
        end
        if e == "MERCHANT_SHOW" or e == "MERCHANT_CLOSED" then if pg and pg:IsVisible() then pcall(pg.Paint, pg) end return end
        if (e == "AUCTION_HOUSE_SHOW" or e == "AUCTION_HOUSE_CLOSED") then if pg and pg:IsVisible() then pcall(pg.Rescan, pg) end return end
        if not (q and q[1]) then return end
        if e == "AUCTION_HOUSE_AUCTION_CREATED" then S.OnResult(q, true)
        elseif e == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then S.OnResult(q, nil, nil, true)
        elseif e == "AUCTION_HOUSE_SHOW_ERROR" then S.OnResult(q, false)
        elseif e == "UI_ERROR_MESSAGE" then S.OnResult(q, false, type(b) == "string" and b or (type(a) == "string" and a) or nil)
        elseif e == "BAG_UPDATE_DELAYED" then -- the item left the bags: posted (a client without AUCTION_HOUSE_AUCTION_CREATED)
            local r = q[1]
            local n = num(pc((_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount, r.id)) or 0
            if r.before and n < r.before then S.OnResult(q, true) else return end
        end
        if pg and pg:IsVisible() then pcall(pg.Paint, pg) end
    end)
end
local U = ns.UI
if U and U.AddTab then
    local pg
    U.AddTab("sell", L["Sell"], function(pane) pg = S.Build(pane); if pg then pg:Rescan() end end, function() if pg then pg:Rescan() end end)
end
