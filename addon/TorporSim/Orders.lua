-- TorporSim: guild consumable orders (aggro.torpor.dk > Orders) and paying their COD mails.
-- /tsim order: paste one or more TSIM-ORDER1 strings (aggro-guild server/raid-orders.js orderString: "TSIM-ORDER1:" ..
-- base64(JSON) .. "." .. crc32hex of the base64), kept per character in TorporSimCharDB.orders and shown in the Orders tab.
-- At the mailbox every COD mail is checked against the loaded orders: the sender has a claim on each attached item, the items
-- are on the order and not more than what is left, and COD <= sum(count x maxCopperEach). Matching mails get a "Pay COD" button;
-- its click opens the mail and the game's own COD popup (FrameXML OpenMailAttachment_OnClick). The player confirms there:
-- nothing here ever confirms the popup or calls TakeInboxItem itself. The payment is recorded once the mail's COD is gone.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local O = {}
ns.Orders = O

local MAX_ORDERS, MAX_LINES, MAX_CLAIMS, MAX_QTY, MAX_COPPER, MAX_LOG = 20, 20, 200, 200, 1e9, 50
local ROWS = 8 -- mailbox list rows. ponytail: the first 8 COD mails only, scroll if guilds send more at once
local BAD = L["Invalid order string: copy it again from aggro.torpor.dk > Orders"]

local NS = ns.NoSecret or function(v) return v end
local function pack(f, ...) -- {ok, ...} of a guarded call; ok false when f is missing
    if type(f) ~= "function" then return { false } end
    return { pcall(f, ...) }
end
local function say(fmt, ...) print(string.format(L[fmt], ...)) end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function db()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    if type(c.orders) ~= "table" then c.orders = {} end
    return c.orders
end

local function money(c)
    c = math.floor(tonumber(c) or 0)
    if c <= 0 then return "0c" end
    local t = {}
    if c >= 10000 then t[#t + 1] = math.floor(c / 10000) .. "g" end
    if math.floor(c / 100) % 100 > 0 then t[#t + 1] = math.floor(c / 100) % 100 .. "s" end
    if c % 100 > 0 then t[#t + 1] = c % 100 .. "c" end
    return table.concat(t, " ")
end
O.Money = money

local function itemName(id)
    local r = pack(_G.GetItemInfo, id)
    return r[1] and type(NS(r[2])) == "string" and r[2] or ("item #" .. id)
end

-- names: "First", "First Surname", "First-Realm" (case-insensitive). The mail sender may be only the first name of a claim's
-- "First Surname"; a different surname is a different character.
local function low(s) return type(s) == "string" and s:lower():gsub("^%s+", ""):gsub("%s+$", "") or nil end
local function same(sender, name)
    local s, n = low(sender), low(name)
    if not s or not n or s == "" or n == "" then return false end
    local s2, realm = s:match("^(.-)%-([^%-]*)$")
    if s2 then -- Name-Realm: only our own realm is the claimant's (claims carry no realm); a same-named player elsewhere is not
        local r = pack(_G.GetNormalizedRealmName)
        local own = r[1] and NS(r[2]) or (pack(_G.GetRealmName))[2]
        own = type(own) == "string" and own:lower():gsub("[%s%-]", "") or nil
        if not own or own ~= realm:gsub("[%s%-]", "") then s2 = nil end
    end
    for _, a in ipairs({ s, s2 }) do
        if a and a ~= "" and (a == n or a == n:match("^(%S+) ")) then return true end
    end
    return false
end
O.SameName = same

---------------------------------------------------------------- decode
local function uint(v) return type(v) == "number" and v >= 0 and v == math.floor(v) and v < math.huge and v or nil end
local function pint(v) return uint(v) and v > 0 and v or nil end
local function name(v) return type(v) == "string" and v ~= "" and (v:sub(1, 64):gsub("|", "||")) or nil end

local function clean(p)
    if type(p) ~= "table" or p.v ~= 1 or type(p.lines) ~= "table" then return nil end
    local id = uint(p.orderId) or (type(p.orderId) == "string" and p.orderId ~= "" and p.orderId:sub(1, 40))
    if not id then return nil end
    local o = { orderId = id, recipient = name(p.recipient) or "?", lines = {}, claims = {} }
    for i = 1, math.min(#p.lines, MAX_LINES) do
        local l = p.lines[i]
        if type(l) == "table" and pint(l.itemId) and pint(l.qty) and l.qty <= MAX_QTY and uint(l.maxCopperEach) and l.maxCopperEach <= MAX_COPPER then
            o.lines[#o.lines + 1] = { itemId = l.itemId, qty = l.qty, maxCopperEach = l.maxCopperEach }
        end
    end
    for i = 1, math.min(type(p.claims) == "table" and #p.claims or 0, MAX_CLAIMS) do
        local c = p.claims[i]
        if type(c) == "table" and name(c.from) and pint(c.itemId) and pint(c.qty) and uint(c.copperEach) then
            o.claims[#o.claims + 1] = { from = name(c.from), itemId = c.itemId, qty = c.qty, copperEach = c.copperEach }
        end
    end
    if #o.lines == 0 then return nil end
    return o
end

-- -> order | nil, error message
function O.Decode(s)
    if not ns.UnpackString or not ns.JsonDecode then return nil, L["Import is not loaded"] end
    local json, err = ns.UnpackString(s, { "TSIM-ORDER1" }, 65536)
    if not json then return nil, err == L["Not a TorporSim string"] and BAD or err end
    local ok, p = pcall(ns.JsonDecode, json)
    local o = ok and clean(p)
    if not o then return nil, BAD end
    return o
end

-- every TSIM-ORDER1 string in the pasted text -> ok, message. An order loaded again keeps what was paid on its lines.
function O.Import(text)
    if type(text) ~= "string" then return false, BAD end
    local n, bad, full, store = 0, {}, false, db()
    for s in text:gmatch("TSIM%-ORDER1:[%w+/]*=*%.%x+") do
        local o, err = O.Decode(s)
        if not o then bad[#bad + 1] = err
        else
            local key, count = tostring(o.orderId), 0
            for _ in pairs(store) do count = count + 1 end
            local old = store[key]
            if not old and count >= MAX_ORDERS then full = true
            else
                if type(old) == "table" and type(old.lines) == "table" then
                    for _, l in ipairs(o.lines) do
                        for _, ol in ipairs(old.lines) do
                            if type(ol) == "table" and ol.itemId == l.itemId then l.paidQty, l.paidCopper = ol.paidQty, ol.paidCopper end
                        end
                    end
                    o.log = old.log
                end
                o.at = tonumber((pack(_G.time))[2]) or 0
                store[key] = o; n = n + 1
            end
        end
    end
    if n == 0 and #bad == 0 and not full then return false, L["No order string (TSIM-ORDER1) found: copy it from aggro.torpor.dk > Orders"] end
    local msg = string.format(L["%d order(s) loaded"], n)
    if #bad > 0 then msg = msg .. string.format(L[" (%d damaged: %s)"], #bad, bad[1]) end
    if full then msg = msg .. string.format(L[" (at most %d orders: forget one in the Orders tab)"], MAX_ORDERS) end
    O.Changed()
    return n > 0, msg
end

function O.Forget(key) db()[key] = nil; O.Changed() end

local function lineOf(o, itemId)
    for _, l in ipairs(o.lines) do if l.itemId == itemId then return l end end
end
local function left(l) return math.max(0, l.qty - (tonumber(l.paidQty) or 0)) end
function O.Remaining(key, itemId)
    local o = db()[tostring(key)]
    local l = o and lineOf(o, itemId)
    return l and left(l) or nil
end

---------------------------------------------------------------- matching
-- one order -> true, cap | false, reason, rank (higher rank = closer to a match; its reason is shown)
local function check(o, mail)
    local claimed, any = {}, false
    for _, c in ipairs(o.claims) do if same(mail.sender, c.from) then claimed[c.itemId] = true; any = true end end
    if not any then return false, string.format(L["not in order: no claim from %s"], tostring(mail.sender or "?")), 2 end
    local count = {}
    for _, it in ipairs(mail.items) do
        if not lineOf(o, it[1]) or not claimed[it[1]] then
            return false, string.format(L["not in order: %s is not claimed by %s"], itemName(it[1]), tostring(mail.sender)), 2
        end
        count[it[1]] = (count[it[1]] or 0) + it[2]
    end
    local cap = 0
    for id, n in pairs(count) do
        local l = lineOf(o, id)
        if n > left(l) then return false, string.format(L["more than ordered: %d %s, %d left"], n, itemName(id), left(l)), 3 end
        cap = cap + n * l.maxCopperEach
    end
    if mail.cod > cap then return false, string.format(L["over cap: COD %s, max %s"], money(mail.cod), money(cap)), 3 end
    return true, cap
end

-- mail {sender, cod, items = {{itemId, count}}} -> nil (not a COD mail) | {ok, reason, key, cap, cod}
function O.Match(mail)
    local cod = tonumber(mail and mail.cod)
    if not cod or cod <= 0 then return nil end
    local r = { ok = false, cod = cod }
    if type(mail.items) ~= "table" or #mail.items == 0 then r.reason = L["not in order: no items to check"]; return r end
    local me = NS((pack(_G.UnitName, "player"))[2])
    local keys = {}
    for k in pairs(db()) do keys[#keys + 1] = k end
    table.sort(keys)
    local rank = 0
    r.reason = L["not in order: no order loaded (/tsim order)"]
    for _, k in ipairs(keys) do
        local o = db()[k]
        if type(o) == "table" and type(o.lines) == "table" and type(o.claims) == "table" then
            if type(me) == "string" and not same(me, o.recipient) then
                if rank < 1 then r.reason, rank = string.format(L["order %s is for %s"], k, o.recipient), 1 end
            else
                local ok, a, rk = check(o, { sender = mail.sender, cod = cod, items = mail.items })
                if ok then r.ok, r.key, r.cap, r.reason = true, k, a, nil; return r end
                if rk > rank then r.reason, rank = a, rk end
            end
        end
    end
    return r
end

---------------------------------------------------------------- inbox
local function itemsSig(items)
    local t = {}
    for _, it in ipairs(items) do t[#t + 1] = it[1] .. "x" .. it[2] end
    return table.concat(t, ",")
end

-- inbox mail i -> {sender, cod, items, firstAtt, sig} or nil
function O.ReadMail(i)
    local h = pack(_G.GetInboxHeaderInfo, i)
    if not h[1] then return nil end
    local sender, cod = NS(h[4]), tonumber(NS(h[7])) or 0
    local items, first = {}, nil
    for a = 1, tonumber(_G.ATTACHMENTS_MAX_RECEIVE) or 12 do
        local link = NS((pack(_G.GetInboxItemLink, i, a))[2])
        local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
        if id then
            local t = pack(_G.GetInboxItem, i, a) -- name, itemID, texture, count (classic era) or name, texture, count (older)
            local n = (tonumber(NS(t[3])) == id and tonumber(NS(t[5]))) or tonumber(NS(t[4])) or 1
            items[#items + 1] = { id, n }
            first = first or a
        end
    end
    local m = { sender = type(sender) == "string" and sender or nil, cod = cod, items = items, firstAtt = first }
    m.sig = tostring(m.sender) .. ":" .. cod .. ":" .. itemsSig(items)
    return m
end

function O.Scan()
    local out = {}
    local n = tonumber(NS((pack(_G.GetInboxNumItems))[2])) or 0
    for i = 1, math.min(n, 100) do
        local m = O.ReadMail(i)
        local r = m and O.Match(m)
        if r then r.index, r.sig, r.sender, r.items = i, m.sig, m.sender, m.items; out[#out + 1] = r end
    end
    return out
end

-- click on "Pay COD": re-check the mail, open it, show the game's COD popup. The player confirms (or not) in that popup.
function O.Pay(i, sig)
    if inCombat() then return say("TorporSim: not in combat") end
    local m = O.ReadMail(i)
    local r = m and O.Match(m)
    if not (r and r.ok) or (sig and m.sig ~= sig) or not m.firstAtt then
        say("TorporSim: that mail changed, check it again")
        return O.MailRefresh()
    end
    local IF, click = _G.InboxFrame, _G.OpenMailAttachment_OnClick
    if type(IF) ~= "table" or type(click) ~= "function" then return say("TorporSim: open the mail and click the item to pay") end
    if IF.openMailID ~= i then
        local per = tonumber(_G.INBOXITEMS_TO_DISPLAY) or 7
        local row = i - ((tonumber(IF.pageNum) or 1) - 1) * per
        local b = row >= 1 and row <= per and _G["MailItem" .. row .. "Button"]
        if type(b) == "table" and type(b.Click) == "function" then pcall(b.Click, b) end
        if IF.openMailID ~= i then return say("TorporSim: go to the mail's page in the inbox, then click Pay COD") end
    end
    O.pending = { index = i, key = r.key, sender = m.sender, items = m.items, cod = m.cod, isig = itemsSig(m.items) }
    pcall(click, _G["OpenMailAttachmentButton" .. m.firstAtt], m.firstAtt)
end

-- the game took an attachment of mail i (after the popup's OK): the payment counts once the mail shows no COD any more
function O.Taken(i)
    local p = O.pending
    if p and p.index == i then p.taken = true; O.Confirm() end
end

local function record(p)
    local o = db()[p.key]
    if type(o) ~= "table" then return end
    local cap = 0
    for _, it in ipairs(p.items) do local l = lineOf(o, it[1]); cap = cap + (l and it[2] * l.maxCopperEach or 0) end
    local rest = p.cod
    for n, it in ipairs(p.items) do
        local l = lineOf(o, it[1])
        if l then
            local share = n == #p.items and rest or (cap > 0 and math.floor(p.cod * it[2] * l.maxCopperEach / cap) or 0)
            rest = rest - share
            l.paidQty, l.paidCopper = (tonumber(l.paidQty) or 0) + it[2], (tonumber(l.paidCopper) or 0) + share
        end
    end
    if type(o.log) ~= "table" then o.log = {} end
    table.insert(o.log, { at = tonumber((pack(_G.time))[2]) or 0, from = p.sender, cod = p.cod, items = itemsSig(p.items) })
    while #o.log > MAX_LOG do table.remove(o.log, 1) end
    say("TorporSim: paid COD %s to %s (order %s)", money(p.cod), tostring(p.sender), p.key)
end

function O.Confirm()
    local p = O.pending
    if not (p and p.taken) then return end
    local m = O.ReadMail(p.index)
    if m and m.cod > 0 and m.sender == p.sender and itemsSig(m.items) == p.isig then return end -- not paid (yet): bags full, no money
    O.pending = nil
    record(p)
    O.Changed()
end

---------------------------------------------------------------- mailbox list
local function make(kind, parent, tpl)
    if tpl then local ok, f = pcall(_G.CreateFrame, kind, nil, parent, tpl); if ok and f then return f end end
    return _G.CreateFrame(kind, nil, parent)
end

local function mailFrame()
    if O.frame then return O.frame end
    local parent = _G.MailFrame or _G.UIParent
    local f = make("Frame", parent, "BasicFrameTemplateWithInset")
    f:SetSize(380, 34 + ROWS * 24); f:SetPoint("TOPLEFT", parent, "TOPRIGHT", 4, 0)
    local t = f:CreateFontString(nil, "OVERLAY", "GameFontNormal"); t:SetPoint("TOP", 0, -5); t:SetText(L["TorporSim: COD mails"])
    O.rows = {}
    for i = 1, ROWS do
        local row = _G.CreateFrame("Frame", nil, f)
        row:SetSize(360, 22); row:SetPoint("TOPLEFT", 10, -28 - (i - 1) * 24)
        row.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.label:SetPoint("LEFT", 0, 0); row.label:SetWidth(230); row.label:SetJustifyH("LEFT")
        row.btn = make("Button", row, "UIPanelButtonTemplate")
        row.btn:SetSize(125, 20); row.btn:SetPoint("RIGHT", 0, 0)
        row.btn:SetScript("OnClick", function() if row.index then O.Pay(row.index, row.sig) end end)
        O.rows[i] = row
    end
    O.frame = f
    return f
end

function O.MailRefresh()
    if not O.mailOpen or inCombat() then return end
    local list = O.Scan()
    if #list == 0 then if O.frame then O.frame:Hide() end; return end
    local f = mailFrame()
    f:Show()
    for i, row in ipairs(O.rows) do
        local r = list[i]
        if r then
            local what = {}
            for _, it in ipairs(r.items) do what[#what + 1] = it[2] .. "x " .. itemName(it[1]) end
            local head = tostring(r.sender or "?") .. ": " .. table.concat(what, ", ")
            row.index, row.sig = r.index, r.sig
            if r.ok then
                row.label:SetText(head); row.label:SetTextColor(1, 1, 1)
                row.btn:SetText(string.format(L["Pay COD %s"], money(r.cod))); row.btn:Enable(); row.btn:Show()
            else
                row.label:SetText(head .. " - " .. r.reason); row.label:SetTextColor(1, 0.3, 0.3)
                row.btn:Disable(); row.btn:Hide()
            end
            row:Show()
        else
            row.index, row.sig = nil, nil; row:Hide()
        end
    end
end

---------------------------------------------------------------- Orders tab
local T = { rows = {} }

-- rows of the Orders tab: an order header, then its lines
function O.TabRows()
    local out, keys = {}, {}
    for k in pairs(db()) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do
        local o = db()[k]
        if type(o) == "table" and type(o.lines) == "table" then
            out[#out + 1] = { key = k, text = string.format(L["Order %s for %s"], k, tostring(o.recipient)), right = L["right-click: forget"] }
            for _, l in ipairs(o.lines) do
                local by, names = {}, {}
                for _, c in ipairs(type(o.claims) == "table" and o.claims or {}) do
                    if c.itemId == l.itemId then
                        if not by[c.from] then names[#names + 1] = c.from end
                        by[c.from] = (by[c.from] or 0) + c.qty
                    end
                end
                table.sort(names)
                for i, n in ipairs(names) do names[i] = n .. " " .. by[n] end
                local right = {}
                if (tonumber(l.paidQty) or 0) > 0 then right[#right + 1] = string.format(L["paid %d (%s)"], l.paidQty, money(l.paidCopper)) end
                right[#right + 1] = #names > 0 and L["claimed: "] .. table.concat(names, ", ") or L["no claims"]
                out[#out + 1] = { key = k, text = string.format(L["  %s: %d/%d left · %s"], itemName(l.itemId), left(l), l.qty,
                    l.maxCopperEach == 0 and L["free only"] or string.format(L["max %s each"], money(l.maxCopperEach))),
                    right = table.concat(right, " · ") }
            end
        end
    end
    return out
end

-- live count: orders with something left to pay for
function O.OpenCount()
    local n = 0
    for _, o in pairs(db()) do
        if type(o) == "table" and type(o.lines) == "table" then
            for _, l in ipairs(o.lines) do if left(l) > 0 then n = n + 1; break end end
        end
    end
    return n
end

function O.TabRefresh()
    if not T.list then return end
    T.rows = O.TabRows()
    T.list.update(#T.rows)
    if T.empty then if #T.rows == 0 then T.empty:Show() else T.empty:Hide() end end
    if ns.UI and ns.UI.updateCounts then ns.UI.updateCounts() end
end

function O.Changed()
    O.TabRefresh()
    if O.mailOpen then O.MailRefresh() end
end

local TH = ns.Theme
local function render(b, i)
    local r = T.rows[i]
    local head = r.text:sub(1, 2) ~= "  "
    b.text:SetText(head and TH.Hex("gold", r.text) or r.text)
    b.right:SetText(TH.Hex("muted", r.right)); b.key = r.key
end

local function build(pane)
    -- header row: title left, the action right; the intro wraps across the full width under it
    local t = TH.Heading(pane, L["Guild orders"], 14); t:SetPoint("TOPLEFT", 2, -2)
    local pb = TH.Button(pane, L["Paste orders"], 110, function() if ns.UI and ns.UI.ShowImport then ns.UI.ShowImport("order") end end, true)
    pb:SetPoint("TOPRIGHT", 0, 0)
    pb.tip = L["Paste order strings (TSIM-ORDER1) from aggro.torpor.dk > Orders"]
    local h = TH.Text(pane, L["Orders from aggro.torpor.dk: at the mailbox, COD mails within an order's cap get a Pay COD button. Right-click an order to forget it."], TH.C.muted)
    h:SetPoint("TOPLEFT", 2, -26); h:SetPoint("RIGHT", pane, "RIGHT", 0, 0)
    T.empty = TH.Text(pane, L["No orders yet: /tsim order and paste the string from aggro.torpor.dk > Orders."], TH.C.muted, true)
    T.empty:SetPoint("TOPLEFT", 6, -64); T.empty:SetPoint("RIGHT", pane, "RIGHT", 0, 0)
    T.list = ns.Panels.NewList(pane, "TorporSimOrdersScroll", 12, 20, function(p)
        local b = _G.CreateFrame("Button", nil, p)
        b:SetHeight(20); b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        local hl = TH.Fill(b, { 1, 1, 1, 0.06 }, "HIGHLIGHT"); hl:SetAllPoints()
        b.right = TH.Text(b, ""); b.right:SetPoint("RIGHT", -4, 0); b.right:SetWidth(230); b.right:SetJustifyH("RIGHT")
        b.right:SetWordWrap(false)
        b.text = TH.Text(b, ""); b.text:SetPoint("LEFT", 4, 0); b.text:SetPoint("RIGHT", b.right, "LEFT", -8, 0)
        b.text:SetWordWrap(false)
        b:SetScript("OnClick", function(self, btn) if btn == "RightButton" and self.key then O.Forget(self.key) end end)
        return b
    end, render, 0, -58, 524).fill(22, 0)
end

---------------------------------------------------------------- events
if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "MAIL_SHOW", "MAIL_INBOX_UPDATE", "MAIL_CLOSED" }) do f:RegisterEvent(e) end
    local G = ns.Guard or function(_, fn) return fn end
    f:SetScript("OnEvent", G("Orders.OnEvent", function(_, e)
        if e == "MAIL_CLOSED" then
            O.mailOpen = false
            if O.pending and not O.pending.taken then O.pending = nil end
            if O.frame then O.frame:Hide() end
            return
        end
        O.mailOpen = true
        if e == "MAIL_INBOX_UPDATE" then O.Confirm() end
        O.MailRefresh()
    end))
end
-- the game's own take calls (from the COD popup's OK, or the player's click): post-hooks, they change nothing
if type(_G.hooksecurefunc) == "function" then
    for _, fn in ipairs({ "TakeInboxItem", "AutoLootMailItem" }) do
        if type(_G[fn]) == "function" then pcall(_G.hooksecurefunc, fn, function(i) pcall(O.Taken, i) end) end
    end
end
local U = ns.UI
if U and U.AddTab and ns.Panels and ns.Panels.NewList then U.AddTab("orders", L["Orders"], build, O.TabRefresh, O.OpenCount) end
