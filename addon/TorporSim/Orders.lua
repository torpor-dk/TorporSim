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
    local r = pack((_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo, id)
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

-- the chat line, the optional second way to ask the guild (Crafts detail, Shopping list, the order draft): a guild chat line the player
-- sends with Enter (the game's own chat box, nothing sent for them). The real order with a price is O.Order (below: the outbox that
-- TorporSync uploads). items {{id, qty, maxEach?}} -> the line, at most 255 characters (the chat limit)
function O.AskText(items, why, nameOf)
    local parts = {}
    for _, it in ipairs(items or {}) do
        if pint(it.qty) then
            parts[#parts + 1] = string.format("%d x %s", it.qty, (nameOf or itemName)(it.id)) .. (uint(it.maxEach) and it.maxEach > 0 and (" (" .. money(it.maxEach) .. " ea)") or "")
        end
    end
    if #parts == 0 then return nil end
    local head = "WTB" .. (why and why ~= "" and (" (" .. why .. ")") or "") .. ": "
    local s, n = head, 0
    for i, p in ipairs(parts) do
        local more = #parts - i
        local add = (i > 1 and ", " or "") .. p
        if #s + #add + (more > 0 and 14 or 0) > 255 then s = s .. string.format(" +%d more", #parts - n); break end
        s, n = s .. add, n + 1
    end
    return s
end
function O.Ask(items, why)
    local t = O.AskText(items, why)
    if not t then return say("TorporSim: nothing left to ask for") end
    if inCombat() then return say("TorporSim: not in combat") end
    local open = _G.ChatFrame_OpenChat
    if type(open) == "function" and pcall(open, "/g " .. t) then return say("TorporSim: press Enter to ask the guild") end
    print(t)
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

---------------------------------------------------------------- guild orders (synced) and the outbox
-- The site's open orders come as the signed update kind "orders" (Updates.lua: TorporSync writes it into TorporSim_Guild/Sync.lua, and
-- addons pass it on over the guild channel): d.items = one row per order line { id, i = item, q = qty, r = left to claim, p = price each
-- (missing: free only), by = requester, at = unix s, src = "addon", o = outbox id of an order made here, f = "Name:qty:status,...",
-- co = outbox ids of claims made here }. New orders and "I'll make it" claims go into TorporSimDB.ordersOut[oid] (the outbox); TorporSync
-- uploads it after a /reload or logout (POST /api/sync/orders, as the member its token belongs to) and puts the answer in Sync.lua acked:
-- "o.<oid>" stored, "x.<oid>.<reason>" refused. An entry is "pending upload" until the synced list shows it, refused, or 7 days old.
local OUT_MAX, OUT_TTL, PRICE_MAX = 20, 7 * 86400, 1e8
local function wall() return tonumber((pack(_G.time))[2]) or 0 end
local function outbox()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.ordersOut) ~= "table" then d.ordersOut = {} end
    return d.ordersOut
end
local function me() return (ns.UnitFullName and ns.UnitFullName("player")) or NS((pack(_G.UnitName, "player"))[2]) end
local function isMe(n) if ns.IsMe then return ns.IsMe(n) end return same(me(), n) end
local function oidOk(s) return type(s) == "string" and #s >= 6 and #s <= 24 and s:find("^%w+$") ~= nil end

local ALNUM = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
function O.NewOid()
    local t = {}
    for i = 1, 12 do local k = math.random(1, #ALNUM); t[i] = ALNUM:sub(k, k) end
    return table.concat(t)
end

-- the line status, the same words as the site's Orders page (aggro server raid-orders.js lineStatus); a claim's paid is the line's done
O.STATUS = { open = L["open"], claimed = L["claimed"], sent = L["crafted/sent"], done = L["done"], cancelled = L["cancelled"], buying = L["buying on AH"] }
-- the site's consumable kits (site/guild/orders.js KITS, same item ids and quantities): { [kit] = { label, bis = {{id, qty}}, budget = ... } }
O.KITS = {
    melee = { role = "Physical melee dps", label = "Melee (physical)", bis = { { 13510, 1 }, { 13452, 3 }, { 13453, 3 }, { 12820, 3 }, { 20452, 5 }, { 13446, 5 }, { 12404, 2 } },
        budget = { { 9187, 3 }, { 9206, 3 }, { 18045, 5 }, { 3928, 5 }, { 7964, 2 } } },
    hunter = { role = "Ranged physical dps", label = "Hunter", bis = { { 13510, 1 }, { 13452, 3 }, { 13928, 5 }, { 13446, 3 }, { 13444, 3 } }, budget = { { 9187, 3 }, { 18045, 5 }, { 3928, 3 }, { 13443, 3 } } },
    caster = { role = "Spell dps (casters)", label = "Caster", bis = { { 13512, 1 }, { 13454, 3 }, { 9179, 3 }, { 18254, 5 }, { 13444, 5 }, { 20749, 2 } }, budget = { { 9179, 3 }, { 13447, 3 }, { 13931, 5 }, { 13443, 5 } } },
    healer = { role = "Healers (mana, healing)", label = "Healer", bis = { { 13511, 1 }, { 250341, 3 }, { 9179, 3 }, { 13931, 5 }, { 13444, 5 }, { 20748, 2 } },
        budget = { { 20007, 3 }, { 13447, 3 }, { 21217, 5 }, { 13443, 5 }, { 20747, 1 } } },
    tank = { role = "Tanks (armor, threat)", label = "Tank", bis = { { 13510, 1 }, { 250334, 3 }, { 13452, 3 }, { 13455, 3 }, { 21023, 5 }, { 13446, 5 }, { 12404, 2 } },
        budget = { { 13445, 3 }, { 9187, 3 }, { 18045, 5 }, { 3928, 5 }, { 7964, 2 } } },
}
O.KIT_ORDER = { "melee", "hunter", "caster", "healer", "tank" }
local TIERS = { bis = "BIS", budget = "Budget", custom = "Custom" }
-- Fill from AH: the most the filler pays each = the agreed COD each minus this margin (COD postage, price moves while buying)
O.FILL_MARGIN = 0.05
local CLAIM_ST = { claimed = "claimed", sent = "sent", paid = "done", cancelled = "cancelled" }
-- cl {"id:Name:qty:status:at:g", ...} (one string per claim; a comma-joined string from the first servers) -> {{ id, n, q, s, at,
-- g = made in game }} (bad parts left out)
local function claimsOf(cl)
    local out = {}
    if type(cl) == "table" then
        local t = {}
        for _, x in ipairs(cl) do if type(x) == "string" then t[#t + 1] = x end end
        cl = table.concat(t, ",")
    end
    if type(cl) ~= "string" then return out end
    for id, n, q, st, at, g, p in cl:gmatch("(%d+):([^:,]+):(%d+):(%a+):(%d+):([01]):?(%d*)") do
        if CLAIM_ST[st] and #out < 40 then out[#out + 1] = { id = tonumber(id), n = n, q = tonumber(q), s = st, at = tonumber(at), g = g == "1", p = tonumber(p) } end
    end
    return out
end

-- the synced rows, checked (any field may be missing or wrong: the update is signed, but old servers send { id } only)
function O.Synced()
    local U = ns.Updates
    local it = U and U.Get and U.Get("orders")
    local items = type(it) == "table" and type(it.d) == "table" and type(it.d.items) == "table" and it.d.items or {}
    local out = {}
    for _, x in pairs(items) do
        if type(x) == "table" and pint(x.id) and pint(x.i) and pint(x.q) and uint(x.r) and name(x.by) then
            out[#out + 1] = { id = x.id, i = x.i, q = x.q, r = math.min(x.r, x.q), p = uint(x.p), by = name(x.by), at = uint(x.at) or 0,
                src = x.src == "addon" and "addon" or nil, o = oidOk(x.o) and x.o or nil, f = type(x.f) == "string" and x.f or "", co = type(x.co) == "string" and x.co or "",
                st = O.STATUS[x.st] and x.st or nil, claims = claimsOf(x.cl), kit = O.KITS[x.k] and x.k or nil, tier = TIERS[x.t] and x.t or nil }
        end
    end
    table.sort(out, function(a, b) if a.id ~= b.id then return a.id > b.id end return a.i < b.i end)
    return out
end

-- drop outbox entries the list shows (or 7 days old); mark the ones TorporSync says were stored (up) or refused (refused = reason)
function O.Reconcile(t)
    t = t or wall()
    local seen, said = {}, {}
    local got, gone, buying = {}, {}, {} -- claim id -> its status now; cancelled order ids; "order:item" -> the line is buying on AH
    for _, r in ipairs(O.Synced()) do
        if r.o then seen[r.o] = true end
        for c in r.co:gmatch("%w+") do seen[c] = true end
        for _, c in ipairs(r.claims) do got[c.id] = c.s end
        if r.st == "cancelled" then gone[r.id] = true end
        buying[r.id .. ":" .. r.i] = r.st == "buying"
    end
    local s = _G.TorporSimSync
    for _, a in ipairs(type(s) == "table" and type(s.acked) == "table" and s.acked or {}) do
        if type(a) == "string" then
            local ok = a:match("^o%.(%w+)$")
            local x, why = a:match("^x%.(%w+)%.([%w_]+)$")
            if ok then said[ok] = true elseif x then said[x] = why end
        end
    end
    local ob = outbox()
    for oid, e in pairs(ob) do
        -- an Unclaim is done once stored: the list never shows cancelled claims
        if type(e) == "table" and ((e.kind == "status" and (got[e.claimId] == e.status or (e.status == "cancelled" and said[oid] == true)))
            or (e.kind == "cancel" and gone[e.orderId]) or (e.kind == "selfbuy" and buying[tostring(e.orderId) .. ":" .. tostring(e.itemId)] == (e.on ~= false))) then seen[oid] = true end
    end
    for oid, e in pairs(ob) do
        -- stored but not listed a day later (closed, cancelled, or past the list's 40 rows): done, it no longer holds an outbox place
        if type(e) ~= "table" or seen[oid] or t - (tonumber(e.t) or 0) > OUT_TTL or (e.up and t - (tonumber(e.up) or t) > 86400) then ob[oid] = nil
        elseif said[oid] == true then e.up = tonumber(e.up) or t
        elseif said[oid] then e.refused = said[oid] end -- TorporSync does not send a refused entry again
    end
end

local function sig(e)
    if e.kind == "claim" then return "c" .. tostring(e.orderId) .. ":" .. tostring(e.itemId) end
    if e.kind == "status" then return "s" .. tostring(e.claimId) .. ":" .. tostring(e.status) end
    if e.kind == "cancel" then return "x" .. tostring(e.orderId) end
    if e.kind == "selfbuy" then return "b" .. tostring(e.orderId) .. ":" .. tostring(e.itemId) .. ":" .. tostring(e.on) end
    local t = {}
    for _, l in ipairs(e.lines or {}) do t[#t + 1] = l.itemId .. "x" .. l.qty .. "@" .. tostring(l.price) end
    table.sort(t)
    return "o" .. table.concat(t, ",")
end
-- entry -> oid | nil, error. The same order or claim (same character, same lines / order line) still waiting is not queued twice.
function O.Queue(e)
    local ob, n = outbox(), 0
    for oid, x in pairs(ob) do
        n = n + 1
        if type(x) == "table" and not x.refused and x.kind == e.kind and x.char == e.char and sig(x) == sig(e) then return oid, "dupe" end
    end
    if n >= OUT_MAX then return nil, string.format(L["The order outbox is full (%d): /reload with TorporSync running to send it"], OUT_MAX) end
    local oid = O.NewOid()
    while ob[oid] do oid = O.NewOid() end
    e.t = wall()
    ob[oid] = e
    O.Changed()
    return oid
end

-- lines {{id, qty, price (copper each)}} -> oid | nil, error; bad lines are left out, one line per item, at most 20
-- kit, tier: a consumable kit (O.KITS): a line may leave its price out, the server takes the market + cap % (as the site's kits)
function O.CreateOrder(lines, kit, tier)
    local who = me()
    if type(who) ~= "string" or who == "" then return nil, L["No character name yet"] end
    kit = O.KITS[kit] and kit or nil
    local ls, ids = {}, {}
    for _, l in ipairs(lines or {}) do
        local id, q, p = pint(l.id), pint(l.qty), uint(l.price)
        if id and q and q <= MAX_QTY and ((p and p <= PRICE_MAX) or (kit and l.price == nil)) and not ids[id] and #ls < MAX_LINES then ids[id] = true; ls[#ls + 1] = { itemId = id, qty = q, price = p } end
    end
    if #ls == 0 then return nil, L["Nothing to order: every line needs a quantity (1-200) and a price"] end
    return O.Queue({ kind = "order", char = who, lines = ls, kit = kit, tier = kit and TIERS[tier] and tier or nil })
end

-- "I'll make it": a claim of what is left of a synced row, at its price (the server takes the line's price and what is left)
-- qty: part of the line (1 .. what is left); nil = all that is left
function O.Claim(r, qty)
    local who = me()
    if type(r) ~= "table" or not pint(r.id) or not pint(r.i) or type(who) ~= "string" then return nil, L["No such order"] end
    if qty ~= nil and not (pint(qty) and qty <= (uint(r.r) or 0)) then return nil, string.format(L["Claim 1-%d"], uint(r.r) or 0) end
    local oid, how = O.Queue({ kind = "claim", char = who, orderId = r.id, itemId = r.i, qty = qty })
    if oid and how ~= "dupe" then say("TorporSim: claim queued: it goes to aggro.torpor.dk with your next /reload or logout (TorporSync)") end
    return oid, how
end
function O.Dismiss(oid) outbox()[oid] = nil; O.Changed() end
-- Mark sent (sent), Mark done (paid), Unclaim (cancelled) of claim c on synced row r; the server lets only the claimer or the requester
function O.SetStatus(r, c, st)
    local who = me()
    if type(r) ~= "table" or type(c) ~= "table" or not pint(r.id) or not pint(c.id) or not CLAIM_ST[st] or st == "claimed" or type(who) ~= "string" then return nil, L["No such order"] end
    local oid, how = O.Queue({ kind = "status", char = who, orderId = r.id, claimId = c.id, status = st })
    if oid and how ~= "dupe" then say("TorporSim: %s queued: it goes to aggro.torpor.dk with your next /reload or logout (TorporSync)", O.STATUS[CLAIM_ST[st]]) end
    return oid, how
end
local rosterName -- below, with O.Whisper
-- the market price of an item for a shopping line's max: John's fair price (PriceRule.BuyAdvice), else O.Suggest
local function marketOf(id, qty)
    local R = ns.PriceRule
    local a = pack(R and R.BuyAdvice, id, nil, qty)
    local fair = a[1] and type(a[2]) == "table" and tonumber(a[2].fair)
    return fair and fair > 0 and math.floor(fair) or (O.Suggest(id) > 0 and O.Suggest(id) or nil)
end
-- one Shopping line per order (by its note): a second click adds nothing. Shop.Add merges the same item into one manual line: its max is
-- then the lower of the two (a filler's cap is never raised)
local function shop(id, qty, note, maxEach)
    local S = ns.Shop
    local ls = pack(S and S.Lines)
    for _, l in ipairs(ls[1] and type(ls[2]) == "table" and ls[2] or {}) do if type(l) == "table" and l.id == id and l.note == note then return l end end
    local r = pack(S and S.AddItem, id, qty, "manual", note)
    local l = r[1] and type(r[2]) == "table" and r[2] or nil
    if l then local old = tonumber(l.max); l.max = (old and maxEach) and math.min(old, maxEach) or maxEach end
    return l
end
-- "Buy on AH myself" (on) on a line of my order: the site shows it as buying on AH, nobody claims it, and the line goes to my Shopping
-- list at the market price (John's buy/wait advice shows there); on = false gives it back to the guild
function O.SelfBuy(r, on)
    local who = me()
    if type(r) ~= "table" or not pint(r.id) or not pint(r.i) or type(who) ~= "string" then return nil, L["No such order"] end
    on = on ~= false
    local oid, how = O.Queue({ kind = "selfbuy", char = who, orderId = r.id, itemId = r.i, on = on })
    if oid and how ~= "dupe" and on then shop(r.i, r.q, string.format(L["guild order #%d"], r.id), marketOf(r.i, r.q)) end
    return oid, how
end
-- "Fill from AH" on my claim c: its qty to my Shopping list, at most the agreed COD each minus O.FILL_MARGIN (never bought at a loss)
function O.FillFromAH(r, c)
    local each = tonumber(c and c.p) or tonumber(r and r.p)
    if not (type(r) == "table" and type(c) == "table" and each and each > 0) then return say("TorporSim: a free claim has no AH price to keep under") end
    return shop(r.i, c.q, string.format(L["guild order #%d for %s"], r.id, r.by), math.floor(each * (1 - O.FILL_MARGIN)))
end
-- "Prepare COD mail" at the mailbox: recipient, the claim's items (whole stacks adding up to its qty) and COD = qty x the agreed price
-- each (Transfer.lua's mail form; the player presses Send)
function O.PrepareCOD(r, c)
    local X = ns.Transfer
    if not (X and X.FillMail and X.StacksFor and type(r) == "table" and type(c) == "table") then return false end
    local to, known = rosterName(r.by)
    if not known then say("TorporSim: %s is not in your guild roster: open the guild window once, then try again", r.by); return false end
    local st = X.StacksFor(r.i, c.q)
    if not st then say("TorporSim: no stacks of exactly %d %s in your bags: split a stack first", c.q, itemName(r.i)); return false end
    local each = tonumber(c.p) or tonumber(r.p) or 0
    return X.FillMail({ to = to, subject = string.format(L["Guild order #%d"], r.id), items = st, money = 0, cod = each * c.q })
end
-- "Order a kit": a draft of the kit's lines for this character (quantities editable; prices left to the server: market + cap %)
function O.OrderKit(kit, tier)
    local k = O.KITS[kit]
    local items = k and k[tier]
    if not items then return nil end
    local d = { lines = {}, kit = kit, tier = tier, why = k.label .. " kit (" .. TIERS[tier] .. ")" }
    for _, x in ipairs(items) do d.lines[#d.lines + 1] = { id = x[1], qty = x[2] } end
    O.draft, O.kitPick = d, false
    O.Changed()
    return d
end
-- what a kit is (owner 2026-12-11: a visual and a short preview per kit): its role, the key item's icon (the first line: flask or best
-- elixir), the first 5 lines {id, qty, name, icon} and the estimated cost at market (nil when no line has a price; unpriced: lines without)
function O.KitPreview(kit, tier)
    local k = O.KITS[kit]
    local items = k and k[tier]
    if not items then return nil end
    local P, M = ns.Panels, ns.Market
    local out = { role = k.role, items = {}, cost = 0, unpriced = 0, n = #items }
    for i, x in ipairs(items) do
        if i <= 5 then
            local name, icon
            if P and P.GetItem then local ok, n, _, ic = pcall(P.GetItem, x[1]); if ok then name, icon = n, ic end end
            out.items[i] = { id = x[1], qty = x[2], name = name or ("item #" .. x[1]), icon = icon }
        end
        local ok, pr = pcall(function() return M and M.Price and M.Price(x[1]) end)
        pr = ok and tonumber(pr) or nil
        if pr then out.cost = out.cost + pr * x[2] else out.unpriced = out.unpriced + 1 end
    end
    out.icon = out.items[1] and out.items[1].icon
    if out.unpriced == #items then out.cost = nil end
    return out
end
local function coin(c) local TH = ns.Theme; return TH and TH.Coin and TH.Coin(c) or money(c) end
-- the BIS / Budget button's tooltip: kit and tier, role, the main items with icons and counts, the estimated cost
function O.KitTip(kit, tier, p) -- p: the preview when the caller has it (no second price walk)
    p = p or O.KitPreview(kit, tier)
    if not p then return nil end
    local TH = ns.Theme
    local function hx(c, t) return TH and TH.Hex and TH.Hex(c, t) or t end
    local t = { hx("gold", O.KITS[kit].label .. " kit (" .. TIERS[tier] .. ")"), hx("muted", p.role or "") }
    for _, it in ipairs(p.items) do t[#t + 1] = (it.icon and ("|T" .. it.icon .. ":16|t ") or "") .. hx("white", it.qty .. " x " .. it.name) end
    if p.n > #p.items then t[#t + 1] = hx("muted", string.format(L["+%d more"], p.n - #p.items)) end
    if p.cost then
        t[#t + 1] = hx("muted", L["Estimated cost:"]) .. " " .. coin(p.cost) .. (p.unpriced > 0 and hx("muted", string.format(L[" (%d lines unpriced)"], p.unpriced)) or "")
    else t[#t + 1] = hx("muted", L["Estimated cost: no AH prices yet"]) end
    return table.concat(t, "\n")
end
-- the requester cancels the whole order (its open claims go with it)
function O.CancelOrder(r)
    local who = me()
    if type(r) ~= "table" or not pint(r.id) or type(who) ~= "string" then return nil, L["No such order"] end
    local oid, how = O.Queue({ kind = "cancel", char = who, orderId = r.id })
    if oid and how ~= "dupe" then say("TorporSim: cancel queued: it goes to aggro.torpor.dk with your next /reload or logout (TorporSync)") end
    return oid, how
end

-- the default price of a new order line: the price rule's suggestion (PriceRule.Suggest), else the market value; 0 = none known
function O.Suggest(id)
    local R = ns.PriceRule
    local r = pack(R and R.Suggest, id)
    local s = type(r[3]) == "table" and r[3] or {}
    local p = r[1] and (tonumber(r[2]) or tonumber(s.avg) or tonumber(s.mv))
    return p and p > 0 and math.floor(p) or 0
end

-- "Order from the guild" (Crafts detail, Shopping list): items {{id, qty, maxEach?}} -> a draft in the Orders tab, qty and price editable
-- there (price = maxEach, else O.Suggest). "Create order" puts it in the outbox. Session only.
function O.Order(items, why)
    local d = O.draft or { lines = {} }
    for _, it in ipairs(items or {}) do
        if pint(it.id) and pint(it.qty) then
            local l
            for _, x in ipairs(d.lines) do if x.id == it.id then l = x end end
            if not l and #d.lines < MAX_LINES then l = { id = it.id }; d.lines[#d.lines + 1] = l end
            if l then l.qty = math.min(it.qty, MAX_QTY); l.price = (uint(it.maxEach) and it.maxEach > 0) and it.maxEach or O.Suggest(it.id) end
        end
    end
    if #d.lines == 0 then return say("TorporSim: nothing left to ask for") end
    d.why = why
    O.draft = d
    if ns.UI and ns.UI.Open then ns.UI.Open("orders") end
    O.Changed()
    return d
end
function O.Submit()
    local d = O.draft
    if not d then return end
    local oid, err = O.CreateOrder(d.lines, d.kit, d.tier)
    if not oid then return print(err) end
    O.draft = nil
    say(err == "dupe" and "TorporSim: that order is already waiting to go up" or "TorporSim: order queued: it goes to aggro.torpor.dk with your next /reload or logout (TorporSync)")
    O.Changed()
    return oid
end

-- whisper target for a "First Surname": the guild roster's own form of the name when the member is in it
-- -> the roster's name, true | n, false (not in the roster)
function rosterName(n)
    local count = tonumber(NS((pack(_G.GetNumGuildMembers))[2])) or 0
    for i = 1, math.min(count, 1000) do
        local full = NS((pack(_G.GetGuildRosterInfo, i))[2])
        if type(full) == "string" and ns.SameName and ns.SameName(full, n) then return full, true end
    end
    return n, false
end
function O.Whisper(r)
    if type(r) == "table" and type(r.by) == "string" then pcall(_G.ChatFrame_SendTell, (rosterName(r.by))) end
end

-- item id -> "" (I know the recipe) | alt name | nil, from the recipes this account has read (Crafts.Known)
function O.Crafters()
    local CB, out = ns.Crafts, {}
    local r = pack(CB and CB.Known)
    for _, t in pairs(r[1] and type(r[2]) == "table" and r[2] or {}) do
        if type(t) == "table" then
            for k, who in pairs(t) do
                local id = type(k) == "string" and tonumber(k:match("^i(%d+)$"))
                if id and (out[id] == nil or who == "") then out[id] = who end
            end
        end
    end
    return out
end

local function ago(at, t)
    local s = math.max(0, (t or wall()) - (at or 0))
    if s < 3600 then return string.format(L["%dm"], math.floor(s / 60)) end
    if s < 86400 then return string.format(L["%dh"], math.floor(s / 3600)) end
    return string.format(L["%dd"], math.floor(s / 86400))
end
local function claimedBy(r, n) for who in r.f:gmatch("([^:,]+):%d+:%a+") do if same(who, n) or (ns.SameName and ns.SameName(who, n)) then return true end end end

-- the Orders tab's guild part: filter "all" | "mine" (my orders and my claims) | "craft" (I or an alt know the recipe) -> rows
-- row: { text, right, head?, kind = "guild" | "pending" | "draft", r = synced row, key = oid, a / b = { label, fn, tip } buttons, line = draft line }
function O.GuildRows(filter, t)
    O.Reconcile(t)
    local out, crafts, who = {}, O.Crafters(), me()
    if O.kitPick then -- "Order a kit": one row per kit, BIS or Budget opens the draft
        out[#out + 1] = { head = true, text = string.format(L["Order a kit for %s"], tostring(who)), right = L["hover BIS / Budget: items and cost"],
            a = { L["Close"], function() O.kitPick = false; O.Changed() end } }
        for _, k in ipairs(O.KIT_ORDER) do
            local pb, pu = O.KitPreview(k, "bis"), O.KitPreview(k, "budget")
            local Th = ns.Theme
            local function mu(t) return Th and Th.Hex and Th.Hex("muted", t) or t end
            local function est(tag, p) return p and p.cost and (mu(tag .. " ~") .. (Th and Th.CoinShort and Th.CoinShort(p.cost) or money(p.cost)) .. ((p.unpriced or 0) > 0 and mu("+") or "")) or nil end -- "+": lines without an AH price are not in it
            local right = {}
            right[#right + 1] = est("BIS", pb); right[#right + 1] = est("Budget", pu)
            out[#out + 1] = { kind = "kit", kit = k, icon = pb and pb.icon, role = O.KITS[k].role, text = "  " .. O.KITS[k].label, right = table.concat(right, "  "),
                a = { "BIS", function() return O.OrderKit(k, "bis") end, O.KitTip(k, "bis", pb) },
                b = { "Budget", function() return O.OrderKit(k, "budget") end, O.KitTip(k, "budget", pu) } }
        end
    end
    local d = O.draft
    if d then
        out[#out + 1] = { head = true, text = L["New guild order"] .. (d.why and (" (" .. d.why .. ")") or ""), right = L["quantity and price each; Enter to keep"],
            a = { L["Create order"], O.Submit, L["Puts the order in the outbox: TorporSync sends it to aggro.torpor.dk after your next /reload or logout"] },
            b = { L["Chat line"], function() O.Ask(O.DraftItems(), d.why) end, L["Opens guild chat with a want-to-buy line instead (nothing is sent for you)"] } }
        for _, l in ipairs(d.lines) do out[#out + 1] = { kind = "draft", line = l, text = "  " .. itemName(l.id), right = l.price == nil and L["max COD: market + cap"] or "" } end
        out[#out + 1] = { kind = "draftEnd", text = "", right = "", a = { L["Discard"], function() O.draft = nil; O.Changed() end } }
    end
    local rows = {}
    for _, r in ipairs(O.Synced()) do
        local mine = isMe(r.by) or claimedBy(r, who)
        if filter == "mine" and not mine then r = nil elseif filter == "craft" and crafts[r.i] == nil then r = nil end
        if r then rows[#rows + 1] = r end
    end
    out[#out + 1] = { head = true, text = string.format(L["Guild orders (%d)"], #rows), right = L["from aggro.torpor.dk, as of your last /reload"] }
    local pendingClaims, pendingSt, pendingCancel, pendingSelf = {}, {}, {}, {}
    for _, e in pairs(outbox()) do
        if type(e) == "table" and not e.refused then
            if e.kind == "claim" then pendingClaims[tostring(e.orderId) .. ":" .. tostring(e.itemId)] = true
            elseif e.kind == "status" then pendingSt[e.claimId] = true
            elseif e.kind == "cancel" then pendingCancel[e.orderId] = true
            elseif e.kind == "selfbuy" then pendingSelf[tostring(e.orderId) .. ":" .. tostring(e.itemId)] = true end
        end
    end
    local UP = L["it goes up with your next /reload or logout"]
    for _, r in ipairs(rows) do
        local c = crafts[r.i]
        local right = {}
        if c == "" then right[#right + 1] = "|cff4CC26A" .. L["you can craft"] .. "|r" elseif c then right[#right + 1] = "|cff4CC26A" .. string.format(L["%s can craft"], c) .. "|r" end
        if #r.claims > 0 then
            local t2 = {}
            for _, x in ipairs(r.claims) do
                t2[#t2 + 1] = x.n .. " " .. x.q .. (x.g and L[" (in game)"] or "") .. (x.s ~= "claimed" and (" (" .. O.STATUS[CLAIM_ST[x.s]] .. ")") or "")
            end
            right[#right + 1] = L["claimed: "] .. table.concat(t2, ", ")
        elseif r.f ~= "" then right[#right + 1] = L["claimed: "] .. r.f:gsub(":(%d+):%a+", " %1"):gsub(",", ", ") end
        local mineOrder, closed = isMe(r.by), r.st == "done" or r.st == "cancelled"
        local open = r.r > 0 and not closed
        -- the status word: the site's (st), else as older servers: open / N left / all claimed
        local word
        if r.st == "open" or (r.st == nil and open) then word = r.r < r.q and string.format(L["%d left"], r.r) or O.STATUS.open
        elseif r.st == "claimed" and r.r > 0 then word = O.STATUS.claimed .. ", " .. string.format(L["%d left"], r.r)
        elseif r.st then word = O.STATUS[r.st] else word = L["all claimed"] end
        local mine -- my live claim on this line
        for _, x in ipairs(r.claims) do if not mine and (x.s == "claimed" or x.s == "sent") and isMe(x.n) then mine = x end end
        local whisper = { L["Whisper"], function() O.Whisper(r) end, string.format(L["Whisper %s"], r.by) }
        local a, b, c3, line = whisper, nil, nil, nil
        if mine and not closed and not pendingSt[mine.id] then
            if mine.s == "claimed" then
                a = { L["Mark sent"], function() return O.SetStatus(r, mine, "sent") end, L["Crafted and mailed: tell the requester; "] .. UP }
                b = { L["Unclaim"], function() return O.SetStatus(r, mine, "cancelled") end, L["Give the claim back: the order is open to others again; "] .. UP }
                c3 = O.mailOpen and { L["Prepare COD mail"], function() return O.PrepareCOD(r, mine) end, L["Fills the send form: recipient, the items, COD = the agreed price; you press Send"] }
                    or { L["Fill from AH"], function() return O.FillFromAH(r, mine) end, L["Puts the items on your Shopping list, at most the agreed price minus a margin"] }
            else
                a = { L["Mark done"], function() return O.SetStatus(r, mine, "paid") end, L["Delivered and paid (or free): closes your claim; "] .. UP }
            end
        elseif mineOrder and not closed then
            local got -- the claim to mark done: a sent one first, else a claimed one
            for _, x in ipairs(r.claims) do if not pendingSt[x.id] and (x.s == "sent" or x.s == "claimed") and (not got or (x.s == "sent" and got.s ~= "sent")) then got = x end end
            local key, live = r.id .. ":" .. r.i, false
            for _, x in ipairs(r.claims) do if x.s == "claimed" or x.s == "sent" then live = true end end
            if got then a = { L["Mark done"], function() return O.SetStatus(r, got, "paid") end, string.format(L["You got it from %s: closes the claim; "], got.n) .. UP }
            elseif pendingSelf[key] then a = nil
            elseif r.st == "buying" then a = { L["Back to the guild"], function() return O.SelfBuy(r, false) end, L["Lets guildmates claim this line again; "] .. UP }
            elseif not live and r.r > 0 then a = { L["Buy on AH myself"], function() return O.SelfBuy(r, true) end, L["Nobody fills this line; it goes to your Shopping list at the market price; "] .. UP }
            else a = nil end
            b = not pendingCancel[r.id] and { L["Cancel order"], function() return O.CancelOrder(r) end, L["Cancels the whole order and its open claims; "] .. UP } or nil
        elseif open and not mineOrder and not claimedBy(r, who) and not pendingClaims[r.id .. ":" .. r.i] then
            -- the quantity box (part of the line), kept across refreshes while the player types; never above what is left
            O.claimQty = O.claimQty or {}
            line = O.claimQty[r.id .. ":" .. r.i] or { qty = r.r }
            line.qty = math.min(line.qty, r.r)
            O.claimQty[r.id .. ":" .. r.i] = line
            b = { L["I'll make it"], function() return O.Claim(r, line.qty < r.r and line.qty or nil) end, string.format(L["Claim (part of) the %d left at %s each; it goes up with your next /reload or logout"], r.r, r.p and money(r.p) or L["free"]) }
        end
        local price = r.p and r.p > 0 and string.format(L["%s each"], money(r.p)) or L["free"]
        local text = r.kit and string.format(L["  %d x %s for %s · %s kit (%s) · %d/%d filled · max COD %s · %s"], r.q, itemName(r.i), r.by, O.KITS[r.kit].label,
                TIERS[r.tier] or TIERS.custom, r.q - r.r, r.q, price, word)
            or string.format(L["  %d x %s for %s · %s · %s"], r.q, itemName(r.i), r.by, price, word)
        out[#out + 1] = { kind = "guild", r = r, text = text .. " · " .. ago(r.at, t), right = table.concat(right, " · "), a = a, b = b, c = c3, line = line }
    end
    if #rows == 0 then out[#out + 1] = { text = filter == "all" and L["  No open guild orders (or no synced list yet: TorporSync brings it)"] or L["  None for this filter"], right = "" } end
    local keys = {}
    for oid, e in pairs(outbox()) do if type(e) == "table" then keys[#keys + 1] = oid end end
    table.sort(keys, function(a, b) return (tonumber(outbox()[a].t) or 0) < (tonumber(outbox()[b].t) or 0) end)
    if #keys > 0 then out[#out + 1] = { head = true, text = string.format(L["Outbox (%d)"], #keys), right = L["right-click: remove"] } end
    for _, oid in ipairs(keys) do
        local e = outbox()[oid]
        local what
        if e.kind == "claim" then what = string.format(L["  I'll make it: order #%s, %s"], tostring(e.orderId), itemName(tonumber(e.itemId) or 0))
        elseif e.kind == "status" then
            what = string.format(L["  %s: order #%s"], e.status == "sent" and L["Mark sent"] or e.status == "paid" and L["Mark done"] or L["Unclaim"], tostring(e.orderId))
        elseif e.kind == "cancel" then what = string.format(L["  Cancel order #%s"], tostring(e.orderId))
        elseif e.kind == "selfbuy" then
            what = string.format(e.on == false and L["  Back to the guild: order #%s, %s"] or L["  Buy on AH myself: order #%s, %s"], tostring(e.orderId), itemName(tonumber(e.itemId) or 0))
        else
            local p = {}
            for _, l in ipairs(type(e.lines) == "table" and e.lines or {}) do p[#p + 1] = string.format("%d x %s at %s", l.qty, itemName(l.itemId), l.price and money(l.price) or L["market + cap"]) end
            what = L["  Order: "] .. table.concat(p, ", ")
        end
        out[#out + 1] = { kind = "pending", key = oid, text = what,
            right = e.refused and ("|cffFF5555" .. string.format(L["refused: %s"], e.refused:gsub("_", " ")) .. "|r") or e.up and L["uploaded: in the list after the next sync"] or L["pending upload"] }
    end
    return out
end
---------------------------------------------------------------- news for the requester, and the mail hint for the claimer
-- After a sync: a toast for each new claim on my orders ("Bo Stone will make your X") and for each that turned sent ("Bo Stone sent your X").
-- TorporSimDB.ordersSeen[claim id] = the status last told (only listed claims are kept). At most 3 toasts at once, then one "and N more".
function O.Notify()
    outbox()
    local d = _G.TorporSimDB
    local seen, keep, told, more = type(d.ordersSeen) == "table" and d.ordersSeen or {}, {}, 0, 0
    local TH2 = ns.Theme
    local function notice(text)
        if told >= 3 then more = more + 1; return end
        told = told + 1
        if TH2 and TH2.Notice then pcall(TH2.Notice, L["Guild order"], text) else print("TorporSim: " .. text) end
    end
    for _, r in ipairs(O.Synced()) do
        for _, c in ipairs(r.claims) do
            keep[c.id] = seen[c.id]
            if isMe(r.by) and not isMe(c.n) and (c.s == "claimed" or c.s == "sent") and seen[c.id] ~= c.s then
                keep[c.id] = c.s
                notice(c.s == "claimed" and string.format(L["%s will make your %s"], c.n, itemName(r.i)) or string.format(L["%s sent your %s: check your mail"], c.n, itemName(r.i)))
            end
        end
    end
    if more > 0 then told = 0; notice(string.format(L["and %d more news on your orders (Orders tab)"], more)) end
    d.ordersSeen = keep
end

-- The claimer mails the item to the requester: SendMail (post-hook: the recipient, and the attachments still in the send slots) then
-- MAIL_SEND_SUCCESS -> a popup suggesting Mark done for my live claim on that line; MAIL_FAILED drops the note. Nothing is sent by itself.
function O.NoteSend(to)
    local items = {}
    for i = 1, tonumber(_G.ATTACHMENTS_MAX_SEND) or 12 do
        local r = pack(_G.GetSendMailItem, i)
        local id = r[1] and tonumber(NS(r[3]))
        if id then items[id] = true end
    end
    to = NS(to)
    O.sending = type(to) == "string" and to ~= "" and { to = to, items = items } or nil
end
function O.SendFailed() O.sending = nil end
function O.SendDone()
    local m = O.sending
    O.sending = nil
    if not m then return end
    for _, r in ipairs(O.Synced()) do
        local to = (ns.SameName and ns.SameName(m.to, r.by)) or same(m.to, r.by)
        if m.items[r.i] and to and r.st ~= "done" and r.st ~= "cancelled" then
            for _, c in ipairs(r.claims) do
                if (c.s == "claimed" or c.s == "sent") and isMe(c.n) then return O.SuggestDone(r, c) end
            end
        end
    end
end
function O.SuggestDone(r, c)
    local D = _G.StaticPopupDialogs
    if type(_G.StaticPopup_Show) ~= "function" or type(D) ~= "table" then
        return say("TorporSim: you mailed %s to %s: Mark done in the Orders tab", itemName(r.i), r.by)
    end
    D.TORPORSIM_ORDER_DONE = { text = L["TorporSim: you mailed %s to %s. Mark your guild order done?"], button1 = L["Mark done"], button2 = _G.NO or "No",
        timeout = 0, whileDead = true, hideOnEscape = true,
        OnAccept = function(_, data) if type(data) == "table" then O.SetStatus(data.r, data.c, "paid") end end }
    pcall(_G.StaticPopup_Show, "TORPORSIM_ORDER_DONE", itemName(r.i), r.by, { r = r, c = c })
end

function O.DraftItems()
    local t = {}
    for _, l in ipairs(O.draft and O.draft.lines or {}) do t[#t + 1] = { id = l.id, qty = l.qty, maxEach = l.price } end
    return t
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

-- every row of the tab: the draft, the guild's orders (filtered), the outbox, then the orders loaded for Pay COD (TSIM-ORDER1)
function O.AllRows(filter, t)
    local out = O.GuildRows(filter or "all", t)
    local cod = O.TabRows()
    if #cod > 0 then out[#out + 1] = { head = true, text = L["Loaded for Pay COD (TSIM-ORDER1)"], right = L["right-click: forget"] } end
    for _, r in ipairs(cod) do r.cod = true; out[#out + 1] = r end
    return out
end

function O.TabRefresh()
    if not T.list then return end
    T.rows = O.AllRows(T.filter)
    T.list.update(#T.rows)
    for k, b in pairs(T.filters or {}) do b:SetText((k == (T.filter or "all") and "> " or "") .. b.label) end
    if ns.UI and ns.UI.updateCounts then ns.UI.updateCounts() end
end

function O.Changed()
    O.TabRefresh()
    if O.mailOpen then O.MailRefresh() end
end
if ns.On then ns.On("SITE", function() pcall(O.Notify); pcall(O.TabRefresh) end) end -- a newer signed orders list

local TH = ns.Theme
local function place(b, r)
    for _, k in ipairs({ "a", "b", "c" }) do
        local spec, btn = r[k], b[k]
        btn.fn = spec and spec[2] or nil
        if spec then btn:SetText(spec[1]); btn.tip = spec[3]; btn:Show() else btn:Hide() end
    end
    local draft, part = r.kind == "draft", r.kind == "guild" and r.line ~= nil -- part: the claim quantity box of a guild row
    b.qty:SetShown(draft or part); b.price:SetShown(draft)
    b.qty.line, b.price.line = nil, nil -- SetText fires OnTextChanged: not for this row's old line
    b.qty:ClearAllPoints()
    if part then b.qty:SetPoint("RIGHT", b.a, "LEFT", -8, 0) else b.qty:SetPoint("RIGHT", b.price, "LEFT", -8, 0) end
    if draft or part then
        -- never under the player's cursor: a refresh while typing would overwrite the half-typed text
        if not (b.qty.HasFocus and b.qty:HasFocus()) then b.qty:SetText(tostring(r.line.qty)) end
        if draft and not (b.price.HasFocus and b.price:HasFocus()) then b.price:SetText(r.line.price and money(r.line.price) or "") end
        b.qty.line, b.price.line = r.line, draft and r.line or nil
    end
    b.right:ClearAllPoints()
    b.right:SetShown(not (part or r.c)) -- three buttons or the quantity box leave no room for it (the row text keeps the essentials)
    local anchor = (part and b.qty) or (r.c and b.c) or (r.a and b.a) or (draft and b.qty) or nil
    if anchor then b.right:SetPoint("RIGHT", anchor, "LEFT", -6, 0) else b.right:SetPoint("RIGHT", -4, 0) end
end
local function render(b, i)
    local r = T.rows[i]
    b.row, b.key = r, r.key
    local head = r.head or (r.cod and r.text:sub(1, 2) ~= "  ")
    if r.kind == "kit" then -- the kit's key item icon, its name bright, its role muted
        b.text:SetText((r.icon and ("|T" .. r.icon .. ":18|t ") or "  ") .. TH.Hex("white", r.text:gsub("^%s+", "")) .. "  " .. TH.Hex("muted", r.role or ""))
    else b.text:SetText(head and TH.Hex("gold", r.text) or r.text) end
    b.right:SetText(r.kind == "kit" and (r.right or "") or TH.Hex("muted", r.right or "")) -- kit rows colour their own parts (coin colours)
    place(b, r)
end

local function build(pane)
    -- header row: title left, the filters and the paste action right; the intro wraps across the full width under it
    local t = TH.Heading(pane, L["Guild orders"], 14); t:SetPoint("TOPLEFT", 2, -2)
    local pb = TH.Button(pane, L["Paste orders"], 100, function() if ns.UI and ns.UI.ShowImport then ns.UI.ShowImport("order") end end, true)
    pb:SetPoint("TOPRIGHT", 0, 0)
    pb.tip = L["Paste order strings (TSIM-ORDER1) from aggro.torpor.dk > Orders"]
    T.filters = {}
    local prev = pb
    for _, f in ipairs({ { "craft", L["I can craft"] }, { "mine", L["Mine"] }, { "all", L["All"] } }) do
        local fb = TH.Button(pane, f[2], 70, function() T.filter = f[1]; O.TabRefresh() end, false, 20)
        fb.label = f[2]; fb:SetPoint("RIGHT", prev, "LEFT", -4, 0); prev = fb; T.filters[f[1]] = fb
    end
    local kb = TH.Button(pane, L["Order a kit"], 84, function() O.kitPick = not O.kitPick; O.TabRefresh() end, false, 20)
    kb:SetPoint("RIGHT", prev, "LEFT", -8, 0)
    kb.tip = L["The site's consumable kits (melee, hunter, caster, healer, tank; BIS or Budget) for this character"]
    local h = TH.Text(pane, L["The guild's open orders from aggro.torpor.dk (TorporSync syncs them). Order from the guild in Crafts or Shopping, or a kit; claim all or part with I'll make it, buy your own lines on the AH, fill claims from the AH: it goes up with your next /reload or logout. At the mailbox, COD mails within an order's cap get a Pay COD button."], TH.C.muted)
    h:SetPoint("TOPLEFT", 2, -26); h:SetPoint("RIGHT", pane, "RIGHT", 0, 0)
    T.list = ns.Panels.NewList(pane, "TorporSimOrdersScroll", 12, 22, function(p)
        local b = _G.CreateFrame("Button", nil, p)
        b:SetHeight(22); b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        local hl = TH.Fill(b, { 1, 1, 1, 0.06 }, "HIGHLIGHT"); hl:SetAllPoints()
        for _, k in ipairs({ "b", "a", "c" }) do
            local btn = TH.Button(b, "", 86, function(self) if self.fn then self.fn() end end, false, 18)
            b[k] = btn
        end
        b.b:SetPoint("RIGHT", -4, 0); b.a:SetPoint("RIGHT", b.b, "LEFT", -4, 0); b.c:SetPoint("RIGHT", b.a, "LEFT", -4, 0)
        local function box(w, onText)
            local eb = make("EditBox", b, "InputBoxTemplate")
            eb:SetSize(w, 18); eb:SetAutoFocus(false)
            eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
            eb:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
            eb:SetScript("OnEditFocusLost", function() O.TabRefresh() end) -- shows what the line keeps (out-of-range input is not taken)
            eb:SetScript("OnTextChanged", function(self) if self.line then onText(self.line, self:GetText()) end end)
            return eb
        end
        b.price = box(90, function(l, s) local S = ns.Shop; local c = S and S.ParseCoin and S.ParseCoin(s); if c and c >= 0 and c <= PRICE_MAX then l.price = c end end)
        b.qty = box(40, function(l, s) local n = tonumber(s); if n and n >= 1 and n <= MAX_QTY then l.qty = math.floor(n) end end)
        b.price:SetPoint("RIGHT", -4, 0); b.qty:SetPoint("RIGHT", b.price, "LEFT", -8, 0)
        b.right = TH.Text(b, ""); b.right:SetPoint("RIGHT", -4, 0); b.right:SetWidth(200); b.right:SetJustifyH("RIGHT")
        b.right:SetWordWrap(false)
        b.text = TH.Text(b, ""); b.text:SetPoint("LEFT", 4, 0); b.text:SetPoint("RIGHT", b.right, "LEFT", -8, 0)
        b.text:SetWordWrap(false)
        b:SetScript("OnClick", function(self, btn)
            local r = self.row
            if btn ~= "RightButton" or not r then return end
            if r.kind == "pending" then O.Dismiss(r.key) elseif r.cod and r.key then O.Forget(r.key) end
        end)
        return b
    end, render, 0, -62, 524).fill(22, 0)
end

---------------------------------------------------------------- events
if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "MAIL_SHOW", "MAIL_INBOX_UPDATE", "MAIL_CLOSED", "MAIL_SEND_SUCCESS", "MAIL_FAILED" }) do f:RegisterEvent(e) end
    local G = ns.Guard or function(_, fn) return fn end
    f:SetScript("OnEvent", G("Orders.OnEvent", function(_, e)
        if e == "MAIL_SEND_SUCCESS" then return O.SendDone() end
        if e == "MAIL_FAILED" then return O.SendFailed() end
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
    if type(_G.SendMail) == "function" then pcall(_G.hooksecurefunc, "SendMail", function(to) pcall(O.NoteSend, to) end) end
end
local U = ns.UI
if U and U.AddTab and ns.Panels and ns.Panels.NewList then U.AddTab("orders", L["Orders"], build, O.TabRefresh, O.OpenCount) end
