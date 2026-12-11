-- TorporSim: planned moves between your characters (owner 2026-12-09). On John's Bags / Bank / Everyone grid you plan "send N of this
-- to <alt>" (right-click, or shift-click several and "Send selected to..."), or gold. The jobs live per account (TorporSimDB.transfers)
-- and show up on John's to-do of the character that holds the items: "Take out of the bank: N items" (a button at the bank, one
-- stack per click) and "Mail to <alt>: N items" (at the mailbox "Prepare mail" fills the send form: recipient, subject, up to 12
-- attachments, the gold; you press Send yourself: nothing is ever sent automatically). MAIL_SEND_SUCCESS ticks the job off once the
-- items have left the bags; the receiver sees "Incoming from <alt>" until they arrive. Soulbound and quest items are refused.
-- Pure rules tested in tests/transfer_test.lua; every client call under pcall.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local X = {}
ns.Transfer = X

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local floor, min, max = math.floor, math.min, math.max
X.PER_MAIL = 12      -- attachments per mail
X.POSTAGE = 30       -- copper per attached item (the classic value; Forever's own value is not in any source we hold)

---------------------------------------------------------------- rules (pure)
local function nameOf(chars, k) local e = type(chars) == "table" and chars[k]; return type(e) == "table" and e.name or tostring(k or "?"):match("^[^-]+") or "?" end
local function realmOf(k) return tostring(k or ""):match("%-(.+)$") end
-- alts that can receive mail from `from`: the same realm, the same faction (a character whose faction is not seen yet is offered)
function X.Destinations(chars, from)
    local me = type(chars) == "table" and chars[from] or {}
    local out = {}
    for k, e in pairs(type(chars) == "table" and chars or {}) do
        if k ~= from and type(e) == "table" and (e.realm or realmOf(k)) == (me.realm or realmOf(from))
            and (not e.faction or not me.faction or e.faction == me.faction) then out[#out + 1] = { key = k, name = e.name or nameOf(chars, k) } end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end
-- f: item facts {bound, bind (0 none, 1 on pickup, 2 on equip, 3 on use, 4 quest)} -> true | false, why
function X.Mailable(f)
    f = f or {}
    if f.accountBound then return true end
    if f.bound or num(f.bind) == 1 then return false, L["Soulbound: it can't be mailed"] end
    if num(f.bind) == 4 or f.quest then return false, L["Quest items can't be mailed"] end
    return true
end
local function have(e, id)
    local n = 0
    for _, list in ipairs({ type(e) == "table" and e.bags or {}, type(e) == "table" and e.bank or {} }) do
        for _, x in ipairs(type(list) == "table" and list or {}) do if type(x) == "table" and num(x[1]) == id then n = n + (num(x[2]) or 1) end end
    end
    return n
end
local function newJob(jobs, o, chars)
    local j = { id = (jobs.n or #jobs) + 1, from = o.from, to = o.to, fromName = nameOf(chars, o.from), toName = nameOf(chars, o.to), state = "open", at = o.at }
    jobs.n = j.id
    jobs[#jobs + 1] = j
    return j
end
-- o = {item, qty, from, place ("bags" | "bank"), to, at}; f = the item's facts -> job | nil, why
function X.Plan(jobs, o, f, chars)
    local qty = floor(num(o.qty) or 0)
    if qty < 1 then return nil, L["Pick a quantity"] end
    if not o.to or o.to == o.from then return nil, L["Pick another character"] end
    local ok, why = X.Mailable(f)
    if not ok then return nil, why end
    local j = newJob(jobs, o, chars)
    j.item, j.qty, j.place, j.name, j.taken = num(o.item), qty, o.place == "bank" and "bank" or "bags", f and f.name, 0
    j.baseTo = have(type(chars) == "table" and chars[o.to], j.item)
    return j
end
-- "plan to sell" (owner 2026-12-09, Sell page): take it out of the bank on the next visit, list it at the AH. A job of kind "sell",
-- to = from (no mail). o = {item, qty, from, name, value (copper for the lot)}
function X.PlanSell(jobs, o)
    local qty = floor(num(o.qty) or 0)
    if qty < 1 or not num(o.item) then return nil end
    for _, j in ipairs(jobs) do if j.kind == "sell" and j.from == o.from and j.item == num(o.item) and j.state == "open" then return j end end
    local j = newJob(jobs, { from = o.from, to = o.from, at = o.at }, {})
    j.kind, j.item, j.qty, j.place, j.name, j.taken, j.value = "sell", num(o.item), qty, "bank", o.name, 0, num(o.value)
    return j
end
-- unplan (a second click) or done (listed / sold): the job goes. -> true when one went
function X.DropSell(jobs, me, id)
    for i = #jobs, 1, -1 do local j = jobs[i]; if j.kind == "sell" and j.from == me and j.item == id then table.remove(jobs, i); return true end end
    return false
end
-- {[item id] = job} of my open sell jobs
function X.SellJobs(jobs, me)
    local t = {}
    for _, j in ipairs(jobs or {}) do if j.kind == "sell" and j.from == me and j.state == "open" then t[j.item] = j end end
    return t
end
-- the bank prompt: {n = items still to take out, total = planned items, done = taken out, value}
function X.SellPrompt(jobs, me)
    local p = { n = 0, total = 0, done = 0, value = 0 }
    for _, j in pairs(X.SellJobs(jobs, me)) do
        p.total = p.total + 1
        if j.place == "bank" then p.n = p.n + 1; p.value = p.value + (j.value or 0) else p.done = p.done + 1 end
    end
    return p
end
-- o = {gold (copper), from, to}
function X.PlanGold(jobs, o, chars)
    local g = floor(num(o.gold) or 0)
    if g < 1 then return nil, L["Pick an amount"] end
    if not o.to or o.to == o.from then return nil, L["Pick another character"] end
    local j = newJob(jobs, o, chars)
    j.gold = g
    local e = type(chars) == "table" and chars[o.to]
    j.baseMoney = type(e) == "table" and num(e.money) or 0
    return j
end

local function plural(n, one, many) return string.format(n == 1 and L[one] or L[many], n) end
-- the to-do lines for character me: {kind = "bank" | "mail" | "incoming", text, to | from, n, gold}
function X.Lines(jobs, me, coin)
    local bank, mail, inc, order, iorder = 0, {}, {}, {}, {}
    for _, j in ipairs(jobs or {}) do
        if j.kind == "sell" then -- not mail: the sell line below
        elseif j.from == me and j.state == "open" then
            if j.item and j.place == "bank" then bank = bank + (j.qty - (j.taken or 0)) end
            local m = mail[j.to]
            if not m then m = { kind = "mail", to = j.to, name = j.toName, n = 0, gold = 0 }; mail[j.to] = m; order[#order + 1] = m end
            if j.item then m.n = m.n + j.qty else m.gold = m.gold + j.gold end
        elseif j.to == me and j.state == "sent" then
            local m = inc[j.from]
            if not m then m = { kind = "incoming", from = j.from, name = j.fromName, n = 0, gold = 0 }; inc[j.from] = m; iorder[#iorder + 1] = m end
            if j.item then m.n = m.n + j.qty else m.gold = m.gold + j.gold end
        end
    end
    local function what(m)
        local t = m.n > 0 and plural(m.n, "%d item", "%d items") or ""
        if m.gold > 0 then t = t .. (t ~= "" and (" " .. L["and"] .. " ") or "") .. coin(m.gold) end
        return t
    end
    local out = {}
    local sp = X.SellPrompt(jobs, me) -- planned to sell and still in the bank: first, so it is not forgotten
    if sp.n > 0 then out[#out + 1] = { kind = "sell", n = sp.n, gold = sp.value, text = string.format(L["Take out to sell: %s"], plural(sp.n, "%d item", "%d items")) .. (sp.value > 0 and (" (~" .. coin(sp.value) .. ")") or "") } end
    if bank > 0 then out[#out + 1] = { kind = "bank", n = bank, text = string.format(L["Take out of the bank: %s"], plural(bank, "%d item", "%d items")) } end
    for _, m in ipairs(order) do m.text = string.format(L["Mail to %s: %s"], m.name, what(m)); out[#out + 1] = m end
    for _, m in ipairs(iorder) do m.text = string.format(L["Incoming from %s: %s (check your mail)"], m.name, what(m)); out[#out + 1] = m end
    return out
end

-- the mails to write on character me: open jobs whose items are in the bags (bank ones wait to be taken out) and gold.
-- stacks(id) -> {{bag, slot, count}} in the bags. A job takes whole stacks that add up to its quantity (ponytail: whole stacks,
-- so a job can send a little more than planned when no stacks add up; splitting stacks would need SplitContainerItem + cursor work).
-- -> {{to, toName, items = {{bag, slot, id, count, job}}, jobs = {job...}, subject, postage, money}}, 12 attachments a mail
function X.Mails(jobs, me, stacks)
    local by, order = {}, {}
    local used = {}
    for _, j in ipairs(jobs or {}) do
        if j.kind ~= "sell" and j.from == me and j.state == "open" and (j.gold or j.place == "bags") then
            local r = by[j.to]
            if not r then r = { to = j.to, toName = j.toName, items = {}, jobs = {}, money = 0 }; by[j.to] = r; order[#order + 1] = r end
            if j.gold then r.money = r.money + j.gold; r.jobs[#r.jobs + 1] = j
            else
                local list = {}
                for _, s in ipairs(stacks(j.item) or {}) do if not used[s.bag .. ":" .. s.slot] then list[#list + 1] = s end end
                table.sort(list, function(a, b) return a.count > b.count end)
                -- stacks that fit, biggest first; what is still short: the smallest stack left that covers it
                local pick, left, took = {}, j.qty, {}
                for k, s in ipairs(list) do if s.count <= left then pick[#pick + 1] = s; left = left - s.count; took[k] = true end end
                if left > 0 then for k = #list, 1, -1 do if not took[k] and list[k].count >= left then pick[#pick + 1] = list[k]; left = 0; break end end end
                table.sort(pick, function(a, b) return a.count > b.count end)
                for _, s in ipairs(pick) do used[s.bag .. ":" .. s.slot] = true; r.items[#r.items + 1] = { bag = s.bag, slot = s.slot, id = j.item, count = s.count, job = j } end
                if #pick > 0 then r.jobs[#r.jobs + 1] = j end
            end
        end
    end
    local out = {}
    for _, r in ipairs(order) do
        local i, first = 1, true
        repeat
            local m = { to = r.toName, toKey = r.to, items = {}, jobs = {}, money = first and r.money or 0 }
            local seen = {}
            for k = i, min(#r.items, i + X.PER_MAIL - 1) do
                local it = r.items[k]
                m.items[#m.items + 1] = it
                if not seen[it.job] then seen[it.job] = true; m.jobs[#m.jobs + 1] = it.job end
            end
            if first then for _, j in ipairs(r.jobs) do if j.gold then m.jobs[#m.jobs + 1] = j end end end
            m.subject = string.format(L["TorporSim: %s"], #m.items > 0 and plural(#m.items, "%d item", "%d items") or L["gold"])
            m.postage = X.POSTAGE * #m.items
            if #m.items > 0 or m.money > 0 then out[#out + 1] = m end
            i, first = i + X.PER_MAIL, false
        until i > #r.items
    end
    return out
end

-- MAIL_SEND_SUCCESS for mail m (m.before = {[id] = count in the bags when it was filled}): a job is sent when its item left the bags;
-- gold jobs ride along. -> jobs ticked
function X.TickSent(jobs, m, countNow)
    local n = 0
    for _, j in ipairs(m.jobs or {}) do
        if j.state == "open" and (j.gold or countNow(j.item) < ((m.before or {})[j.item] or math.huge)) then j.state = "sent"; n = n + 1 end
    end
    return n
end
-- on the receiver: a sent job is done once the item count (bags + bank) reached what it had at planning + qty, gold likewise. -> removed
function X.TickReceived(jobs, me, countNow, moneyNow)
    local n = 0
    for i = #jobs, 1, -1 do
        local j = jobs[i]
        if j.to == me and j.state == "sent" and ((j.item and countNow(j.item) >= (j.baseTo or 0) + j.qty) or (j.gold and (num(moneyNow) or 0) >= (j.baseMoney or 0) + j.gold)) then
            table.remove(jobs, i); n = n + 1
        end
    end
    return n
end
-- at the bank: the next bank slot to take out (bankStacks(id) -> {{bag, slot, count}}) -> {bag, slot, count, job} | nil
function X.BankNext(jobs, me, bankStacks)
    for _, j in ipairs(jobs or {}) do
        if j.from == me and j.state == "open" and j.item and j.place == "bank" then
            local s = (bankStacks(j.item) or {})[1]
            if s then return { bag = s.bag, slot = s.slot, count = s.count, job = j } end
        end
    end
end
function X.OnTaken(j, count) j.taken = (j.taken or 0) + (num(count) or 0); if j.taken >= j.qty then j.place = "bags" end end

---------------------------------------------------------------- client
function X.DB()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    d.transfers = type(d.transfers) == "table" and d.transfers or {}
    d.transfers.jobs = type(d.transfers.jobs) == "table" and d.transfers.jobs or {}
    return d.transfers.jobs
end
function X.Chars() return type(_G.TorporSimDB) == "table" and type(_G.TorporSimDB.chars) == "table" and _G.TorporSimDB.chars or {} end
function X.Me() return tostring(pc(_G.UnitName, "player") or "?") .. "-" .. tostring(pc(_G.GetRealmName) or "?") end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local CC = function() return _G.C_Container or {} end
local function slots(bag) return num(pc(CC().GetContainerNumSlots or _G.GetContainerNumSlots, bag)) or 0 end
local function stacksIn(bags, id)
    local out = {}
    for _, b in ipairs(bags) do
        for s = 1, slots(b) do
            local d = pc(CC().GetContainerItemInfo, b, s)
            if type(d) == "table" and num(d.itemID) == id and not d.isLocked then out[#out + 1] = { bag = b, slot = s, count = num(d.stackCount) or 1 } end
        end
    end
    return out
end
local function bagList() return ns.BagIDs() end
local function bankList() return ns.BankBagIDs() end
local function bagCount(id) local n = 0; for _, s in ipairs(stacksIn(bagList(), id)) do n = n + s.count end return n end
X.atBank, X.atMail, X.mailIndex = false, false, 1

-- the button at the bank: one stack per click (a hardware click; UseContainerItem on a bank slot moves it to the bags)
function X.TakeOutNext()
    if not X.atBank or pc(_G.InCombatLockdown) then say(L["Open your bank first."]); return false end
    local nx = X.BankNext(X.DB(), X.Me(), function(id) return stacksIn(bankList(), id) end)
    if not nx then say(L["Nothing planned is left in the bank."]); return false end
    pc(CC().UseContainerItem or _G.UseContainerItem, nx.bag, nx.slot)
    X.OnTaken(nx.job, nx.count)
    return true
end
function X.PendingMails() return X.Mails(X.DB(), X.Me(), function(id) return stacksIn(bagList(), id) end) end
-- the send-mail form: m = { to, subject, items = {{ id, bag, slot }}, money (sent), cod (cash on delivery) } -> true when filled. Never
-- presses Send. Also the guild orders' "Prepare COD mail" (Orders.lua).
function X.FillMail(m)
    if pc(_G.InCombatLockdown) then say(L["Not in combat"]); return false end
    if _G.MailFrameTab_OnClick then pc(_G.MailFrameTab_OnClick, nil, 2) end -- the send tab
    local name, subj = _G.SendMailNameEditBox, _G.SendMailSubjectEditBox
    if not (name and _G.SendMailFrame) then say(L["TorporSim: open the mailbox send tab first"]); return false end
    pc(name.SetText, name, m.to)
    if subj then pc(subj.SetText, subj, m.subject) end
    m.before = {}
    for k, it in ipairs(m.items) do
        m.before[it.id] = m.before[it.id] or bagCount(it.id)
        pc(_G.ClearCursor)
        pc(CC().PickupContainerItem or _G.PickupContainerItem, it.bag, it.slot)
        pc(_G.ClickSendMailItemButton, k)
        pc(_G.ClearCursor)
    end
    local cod, money = num(m.cod) or 0, num(m.money) or 0
    -- the form's money box is the sent gold or the COD amount, by its two radio buttons (FrameXML reads them at Send)
    local cb, mb = _G.SendMailCODButton, _G.SendMailSendMoneyButton
    if cb and mb then pc(cb.SetChecked, cb, cod > 0); pc(mb.SetChecked, mb, cod <= 0) end
    -- always set, 0 too: an amount left in the box from an unsent COD mail must never go out as gold
    local amount = cod > 0 and cod or money
    if _G.MoneyInputFrame_SetCopper and _G.SendMailMoney then pc(_G.MoneyInputFrame_SetCopper, _G.SendMailMoney, amount)
    elseif cod > 0 then pc(_G.SetSendMailCOD, cod) else pc(_G.SetSendMailMoney, money) end
    return true
end
-- stacks of item id in the bags whose counts add up to exactly qty (largest first) -> {{ id, bag, slot, count }} | nil. ponytail: greedy,
-- may miss an exact fit a full search would find (5+2+2 for 4); then the player splits a stack
function X.StacksFor(id, qty)
    local st = stacksIn(bagList(), id)
    table.sort(st, function(a, b) return a.count > b.count end)
    local out, left = {}, qty
    for _, x in ipairs(st) do
        if left > 0 and x.count <= left and #out < X.PER_MAIL then out[#out + 1] = { id = id, bag = x.bag, slot = x.slot, count = x.count }; left = left - x.count end
    end
    return left == 0 and out or nil
end
-- fill the send-mail form with mail number i (never presses Send)
function X.PrepareMail()
    if not X.atMail or pc(_G.InCombatLockdown) then say(L["Open a mailbox first."]); return false end
    local mails = X.PendingMails()
    local m = mails[1]
    if not m then say(L["Nothing to mail from this character."]); return false end
    if not X.FillMail(m) then return false end
    X.pending = m
    say(string.format(L["Mail to %s ready: postage %s. Press Send."], m.to, ns.Market and ns.Market.Coin and ns.Market.Coin(m.postage) or (m.postage .. "c")))
    return true
end
function X.MailButtonText()
    local n = #X.PendingMails()
    if n > 1 then return string.format(L["Next mail (%d left)"], n) end
    return L["Prepare mail"]
end

if _G.CreateFrame then
    pcall(function()
        local fr = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_LOGIN", "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "MAIL_SHOW", "MAIL_CLOSED", "MAIL_SEND_SUCCESS", "BAG_UPDATE_DELAYED", "PLAYER_MONEY" }) do pcall(fr.RegisterEvent, fr, e) end
        fr:SetScript("OnEvent", (ns.Guard or function(_, fn) return fn end)("Transfer.OnEvent", function(_, e)
            if e == "PLAYER_LOGIN" then
                local c = X.Chars()[X.Me()]
                if type(c) == "table" then c.faction = pc(_G.UnitFactionGroup, "player") or c.faction end
            elseif e == "BANKFRAME_OPENED" then X.atBank = true
            elseif e == "BANKFRAME_CLOSED" then X.atBank = false
            elseif e == "MAIL_SHOW" then X.atMail = true
            elseif e == "MAIL_CLOSED" then X.atMail, X.pending = false, nil
            elseif e == "MAIL_SEND_SUCCESS" and X.pending then
                local m = X.pending
                X.pending = nil
                local C = _G.C_Timer -- the bags update just after the event
                local function tick() X.TickSent(X.DB(), m, bagCount) end
                if C and C.After then C.After(0.5, tick) else tick() end
            end
            if e == "BAG_UPDATE_DELAYED" or e == "PLAYER_MONEY" or e == "PLAYER_LOGIN" then
                X.TickReceived(X.DB(), X.Me(), function(id) return num(pc((_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount, id, true)) or 0 end, pc(_G.GetMoney))
            end
            local B = ns.Butler
            if B and B.page and pc(B.page.IsVisible, B.page) then B.page:Refresh() end
        end))
    end)
end
return X
