-- TorporSim: crafting money, docked to the trade skill window (no window of its own). Per recipe: material cost (market) against the
-- sell price, profit, 7-day trend and a "craft or sell the mats" hint; a skill-up planner (cheapest expected cost per skill point,
-- next 5 crafts); guild orders (Orders.lua data) as cards with a claim/craft/mail/done flow. Pure maths first (tested), then the
-- panel. Every client call under pcall. One click = one craft / one mail attach; nothing is sent or crafted by itself.
-- Art (Media/craft_*.tga, order_*.tga) comes later: plain text and colour fallbacks until then.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local C = {}
ns.Craft = C

local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d = pcall(f, ...); if ok then return a, b, c, d end end
local function num(v) v = tonumber(v); if v and v == v then return v end end
local function now() return tonumber(pc(_G.time)) or os.time() end
local function AT() return ns.AuctionTools end
local function MK() return ns.Market end

---------------------------------------------------------------- profit, hints (pure)
-- row: {sell (unit price of the product or nil), made, mats = {{price, n}}} -> profit, cost, partial
function C.Profit(r) return AT().Profit((r.sell or 0) * (r.made or 1), r.mats) end
-- "craft" when the product sells for more than the mats would (both after the AH cut), else "sell the mats"
function C.MatsHint(r)
    if not r.sell then return nil end
    local profit, cost, partial = C.Profit(r)
    if partial then return nil end
    return profit >= 0 and L["Craft it"] or L["Sell the mats instead"]
end

-- skill-up chance by recipe colour (classic: orange always, yellow often, green sometimes, grey never)
C.CHANCE = { optimal = 1, medium = 0.75, easy = 0.25, trivial = 0 }
-- rows: {name, diff, cost, grey (skill where it turns grey; default = target)}; -> {steps = {{name, crafts, points, cost}}, total, next = {names}}
-- Cheapest expected copper per point first; each recipe covers points until it turns grey. Colours are as of the open window.
function C.Plan(rows, skill, target, nextN)
    local c = {}
    for _, r in ipairs(rows) do
        local ch = C.CHANCE[r.diff] or 0
        if ch > 0 and num(r.cost) then c[#c + 1] = { r = r, ch = ch, cpp = r.cost / ch } end
    end
    table.sort(c, function(a, b) if a.cpp ~= b.cpp then return a.cpp < b.cpp end return a.r.name < b.r.name end)
    local out = { steps = {}, total = 0, next = {} }
    for i = 1, math.min(nextN or 5, #c) do out.next[i] = c[i].r.name end
    local cur = skill
    for _, e in ipairs(c) do
        if cur >= target then break end
        local to = math.min(target, num(e.r.grey) or target)
        if to > cur then
            local pts = to - cur
            local crafts = math.ceil(pts / e.ch)
            local cost = math.floor(crafts * e.r.cost)
            out.steps[#out.steps + 1] = { name = e.r.name, crafts = crafts, points = pts, cost = cost }
            out.total = out.total + cost
            cur = to
        end
    end
    out.reach = cur
    return out
end

---------------------------------------------------------------- guild orders (pure)
-- open -> claimed -> crafted -> mailed -> done; Unclaim only before crafting
local STEP = { claim = { open = "claimed" }, unclaim = { claimed = "open" }, crafted = { claimed = "crafted" },
    mailed = { crafted = "mailed" }, done = { mailed = "done", crafted = "done" } }
local RANK = { claimed = 1, open = 2, crafted = 0, mailed = 3, done = 4 }
function C.Step(state, action) return STEP[action] and STEP[action][state or "open"] end
-- orders = TorporSimCharDB.orders ({[key] = {recipient, lines = {{itemId, qty, maxCopperEach, paidQty}}, at}}), known(itemId), price(itemId),
-- states[key.."#"..itemId]. -> cards: orders for recipes you know first, then the rest; by status, profit, key
function C.Cards(orders, known, price, states, t)
    local out = {}
    for key, o in pairs(type(orders) == "table" and orders or {}) do
        for _, l in ipairs(type(o) == "table" and type(o.lines) == "table" and o.lines or {}) do
            local left = (num(l.qty) or 0) - (num(l.paidQty) or 0)
            local sk = key .. "#" .. tostring(l.itemId)
            local st = states and states[sk] and states[sk].state or "open"
            if left > 0 or st ~= "open" then
                local each = (num(l.maxCopperEach) or 0) > 0 and l.maxCopperEach or price(l.itemId)
                out[#out + 1] = { key = key, sk = sk, itemId = l.itemId, qty = left, who = o.recipient, state = st, craftable = known(l.itemId) and true or false,
                    each = each, tip = num(l.maxCopperEach) or 0, mats = l.mats ~= nil and l.mats or o.mats, age = num(o.at) and t and (t - o.at) or nil }
            end
        end
    end
    table.sort(out, function(a, b)
        if a.craftable ~= b.craftable then return a.craftable end
        if RANK[a.state] ~= RANK[b.state] then return RANK[a.state] < RANK[b.state] end
        if (a.each or 0) ~= (b.each or 0) then return (a.each or 0) > (b.each or 0) end
        return a.sk < b.sk
    end)
    return out
end

---------------------------------------------------------------- read the open trade skill window
local function idOf(link) return num(tostring(link or ""):match("item:(%d+)")) end
local function charDB() if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end return _G.TorporSimCharDB end
function C.Scan()
    local mk = MK()
    local ts = ns.Compat.TradeSkill() -- classic GetTradeSkill* or Forever's C_TradeSkillUI, same rows
    local prof, skill, maxSkill = ts and ts.prof, ts and ts.skill, ts and ts.max
    local rows = {}
    if not ts or not mk then return rows, prof, skill end
    for i = 1, math.min(#ts.rows, 400) do
        local t = ts.rows[i]
        local mats, missing = {}, {}
        for _, rg in ipairs(t.reagents) do
            mats[#mats + 1] = { rg.id and mk.Price(rg.id) or nil, rg.need, name = rg.name, id = rg.id }
            if (rg.have or 0) < rg.need then missing[#missing + 1] = rg.name end
        end
        local id = t.itemId
        local st = id and mk.Stats(mk.Series(id))
        local row = { index = t.index, name = t.name, diff = t.kind, itemId = id, made = t.made or 1, mats = mats, missing = missing, sell = st and st.last, trend = st and st.change7, ma30 = st and st.ma30 }
        row.profit, row.cost, row.partial = C.Profit(row)
        row.hint = C.MatsHint(row)
        rows[#rows + 1] = row
    end
    C.rows, C.prof, C.skill, C.maxSkill = rows, prof, num(skill), num(maxSkill)
    return rows, prof, skill
end
-- names of mats missing for the craft queue's lines (last scan), for the AH shopping list
function C.Missing()
    local out, byItem = {}, {}
    for _, r in ipairs(C.rows or {}) do if r.itemId then byItem[r.itemId] = r end end
    for _, l in ipairs(ns.Queue and ns.Queue.Items and ns.Queue.Items() or {}) do
        local r = l.itemId and byItem[l.itemId]
        for _, nme in ipairs(r and r.missing or {}) do out[#out + 1] = nme end
    end
    return out
end
function C.Profitable(rows, n)
    local out = {}
    for _, r in ipairs(rows) do if r.sell and not r.partial and r.profit > 0 then out[#out + 1] = r end end
    table.sort(out, function(a, b) return a.profit > b.profit end)
    for i = #out, (n or 6) + 1, -1 do out[i] = nil end
    return out
end
local function known(itemId) for _, r in ipairs(C.rows or {}) do if r.itemId == itemId then return r end end end
function C.OrderCards()
    local cdb = charDB()
    return C.Cards(cdb.orders, known, function(id) return MK() and MK().Price(id) end, cdb.orderState, now())
end
function C.Transition(sk, action)
    local cdb = charDB()
    cdb.orderState = type(cdb.orderState) == "table" and cdb.orderState or {}
    local cur = cdb.orderState[sk] and cdb.orderState[sk].state or "open"
    local nxt = C.Step(cur, action)
    if nxt then cdb.orderState[sk] = { state = nxt, t = now() } end
    return nxt
end
-- crafted when the bags hold the quantity; done when Orders.lua has recorded the payment (card qty back to 0)
function C.Sync(cards)
    for _, c in ipairs(cards) do
        if c.state == "claimed" and (num((ns.Compat.ItemCount(c.itemId))) or 0) >= c.qty and c.qty > 0 then C.Transition(c.sk, "crafted")
        elseif c.state == "mailed" and c.qty <= 0 then C.Transition(c.sk, "done") end
    end
end

---------------------------------------------------------------- docked panel
local MEDIA = "Interface\\AddOns\\TorporSim\\Media\\"
local ORDER_ART = { open = MEDIA .. "order_open", claimed = MEDIA .. "order_claimed", crafted = MEDIA .. "order_claimed", mailed = MEDIA .. "order_mail", done = MEDIA .. "order_done" }
local ui
local function fs(parent, y, h, r, g, b)
    local t = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    t:SetPoint("TOPLEFT", 6, y); t:SetWidth(238); t:SetJustifyH("LEFT"); t:SetJustifyV("TOP"); t:SetHeight(h)
    t:SetTextColor(r or 1, g or 1, b or 1)
    return t
end
local function nameOf(id) return (ns.Compat.ItemInfo(id)) or ("item:" .. tostring(id)) end
function C.Refresh()
    if not ui then return end
    pcall(function()
        local mk = MK()
        local rows, _, skill = C.Scan()
        local lines = {}
        for _, r in ipairs(C.Profitable(rows, 6)) do
            lines[#lines + 1] = string.format("%s|cff4CC26A+%s|r %s %s%s", mk.Icon("craft_profit", 12), mk.Coin(r.profit), r.name, mk.Trend(r.trend) or "", r.hint and (" " .. mk.Icon("craft_or_sell", 12) .. r.hint) or "")
        end
        ui.profit:SetText(#lines > 0 and (L["Craft for profit"] .. "\n" .. table.concat(lines, "\n")) or L["No profitable recipes known (scan the auction house first)"])
        local sk, target = C.skill or num(skill) or 0, (C.maxSkill or 300)
        local plan = C.Plan(rows, sk, target, 5)
        ui.plan:SetText(mk.Icon("craft_skillup", 14) .. " " .. L["Next 5 crafts"] .. ": " .. (#plan.next > 0 and table.concat(plan.next, ", ") or "-") .. "\n" .. string.format(L["To %d: about %s"], plan.reach or sk, mk.Coin(plan.total)))
        local cards = C.OrderCards()
        C.Sync(cards)
        local mine = 0
        ui.ordersHead:SetText(mk.Icon("craft_orders", 14) .. " " .. L["Guild orders"] .. " (" .. #cards .. ")")
        for i, c in ipairs(cards) do if c.craftable then mine = mine + 1 end end
        for i = 1, 3 do
            local c, row = cards[i], ui.card[i]
            row.bg:SetShown(c ~= nil); row.icon:SetShown(c ~= nil)
            if not c then row.text:SetText("")
            else
                local col = c.state == "open" and "ffF0B938" or c.state == "claimed" and "ff4CC26A" or c.state == "done" and "ff9AA0AD" or "ff7FB8FF"
                local r = known(c.itemId)
                local profit = r and c.each and select(1, AT().Profit(c.each * c.qty, { { r.cost, 1 } })) or nil
                row.icon:SetTexture(ORDER_ART[c.state] or ORDER_ART.open)
                row.text:SetText(string.format("|c%s%s|r %s x%d\n%s%s%s%s", col, c.state, nameOf(c.itemId), c.qty, tostring(c.who or "?"),
                    c.mats == true and (" " .. L["mats provided"]) or "", c.tip > 0 and (" |T" .. MEDIA .. "order_tip:12|t" .. mk.Coin(c.tip)) or "", profit and (" -> " .. mk.Coin(profit)) or ""))
            end
        end
        ui.badge:SetText(mine > 0 and tostring(mine) or "")
        ui.cards = cards
    end)
end
local function firstCard() return ui and ui.cards and ui.cards[1] end
local function act(action, extra)
    return function()
        local c = firstCard()
        if not c then return end
        if action == "select" or action == "craft" then
            local r = known(c.itemId)
            if not r then return print(L["TorporSim: you do not know that recipe in this window"]) end
            if action == "select" then ns.Compat.Select(r.index) else ns.Compat.Craft(r.index, 1) end
        elseif action == "mail" then
            if not (_G.SendMailNameEditBox and _G.SendMailFrame and _G.SendMailFrame:IsShown()) then return print(L["TorporSim: open the mailbox send tab first"]) end
            pc(_G.SendMailNameEditBox.SetText, _G.SendMailNameEditBox, tostring(c.who or ""))
            local b, s = ns.FindInBags(c.itemId)
            if b then pc(_G.ClearCursor); pc(_G.C_Container and _G.C_Container.PickupContainerItem or _G.PickupContainerItem, b, s); pc(_G.ClickSendMailItemButton); pc(_G.ClearCursor) end
            C.Transition(c.sk, "mailed")
        else C.Transition(c.sk, action) end
        C.Refresh()
    end
end
function C.Mount()
    if ui or not _G.CreateFrame then return end
    local parent = ns.Compat.TradeFrame()
    if not parent then return end
    local ok, f = pcall(_G.CreateFrame, "Frame", "TorporSimCraftDock", parent)
    if not ok or not f then return end
    pcall(function()
        f:SetSize(250, 360); f:SetPoint("TOPLEFT", parent, "TOPRIGHT", 2, -10)
        local bg = f:CreateTexture(nil, "BACKGROUND"); bg:SetAllPoints(); bg:SetColorTexture(0.05, 0.05, 0.08, 0.92)
        ui = { frame = f }
        ui.profit = fs(f, -8, 110, 0.9, 0.9, 0.9)
        ui.plan = fs(f, -124, 40, 0.94, 0.73, 0.22)
        ui.ordersHead = fs(f, -170, 12, 0.9, 0.9, 0.9)
        ui.card = {}
        for i = 1, 3 do -- art falls back to a flat panel while the textures are missing
            local y = -184 - (i - 1) * 28
            local bg = f:CreateTexture(nil, "BACKGROUND"); bg:SetSize(238, 26); bg:SetPoint("TOPLEFT", 6, y); bg:SetTexture(MEDIA .. "order_card_bg")
            local icon = f:CreateTexture(nil, "ARTWORK"); icon:SetSize(20, 20); icon:SetPoint("TOPLEFT", 9, y - 3)
            local text = fs(f, y - 1, 26); text:SetPoint("TOPLEFT", 34, y - 1); text:SetWidth(208)
            ui.card[i] = { bg = bg, icon = icon, text = text }
        end
        ui.badge = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge"); ui.badge:SetPoint("TOPRIGHT", -42, -18); ui.badge:SetTextColor(0.94, 0.73, 0.22)
        local x = 6
        for _, b in ipairs({ { L["Claim"], "claim" }, { L["Unclaim"], "unclaim" }, { L["Select"], "select" }, { L["Craft"], "craft" }, { L["Mail"], "mail" } }) do
            local btn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
            btn:SetSize(46, 20); btn:SetPoint("TOPLEFT", x, -274); btn:SetText(b[1]); btn:SetScript("OnClick", act(b[2]))
            x = x + 48
        end
        local shop = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        shop:SetSize(120, 20); shop:SetPoint("TOPLEFT", 6, -300); shop:SetText(L["Shopping list: next"])
        local qi = f:CreateTexture(nil, "OVERLAY"); qi:SetSize(14, 14); qi:SetPoint("LEFT", shop, "LEFT", 3, 0); qi:SetTexture(MEDIA .. "craft_queue")
        shop:SetScript("OnClick", function() pcall(function() if AT() then AT().ShopNext() end end) end) -- searches only when the AH is open
    end)
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_UPDATE", "TRADE_SKILL_LIST_UPDATE", "BAG_UPDATE_DELAYED" }) do pcall(f.RegisterEvent, f, e) end
    local busy
    f:SetScript("OnEvent", function(_, e)
        if e == "TRADE_SKILL_SHOW" then pcall(C.Mount) end
        local tf = ns.Compat.TradeFrame()
        if busy or not ui or not (tf and tf:IsShown()) then return end
        busy = true
        local T = _G.C_Timer
        if T and T.After then pcall(T.After, 0.3, function() busy = false; C.Refresh() end) else busy = false; C.Refresh() end
    end)
end
