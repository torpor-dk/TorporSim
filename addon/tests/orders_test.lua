-- Orders.lua: TSIM-ORDER1 decode (fixture written by aggro-guild server/raid-orders.js orderString), COD matching, the
-- mailbox "Pay COD" list, payment through the game's own COD popup, remaining qty.
-- Fixture: cd aggro-guild && node --input-type=module -e 'import {orderString} from "./server/raid-orders.js"; console.log(orderString({
--   orderId: 42, recipient: "Maltahl Furyvein", lines: [{itemId: 13457, qty: 5, maxCopperEach: 26400}, {itemId: 13452, qty: 10,
--   maxCopperEach: 0}, {itemId: 20007, qty: 3, maxCopperEach: 1100}], claims: [{from: "Bøtte Ærø", itemId: 13457, qty: 3,
--   copperEach: 25000}, {from: "Grimbo", itemId: 13457, qty: 2, copperEach: 26400}, {from: "Grimbo", itemId: 13452, qty: 10,
--   copperEach: 0}, {from: "Grimbo", itemId: 20007, qty: 3, copperEach: 1000}]}))' > tests/fixtures/order1.txt
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function fixture()
    local f = assert(io.open(Mock.addon_dir .. "/../tests/fixtures/order1.txt", "rb")); local s = f:read("*a"); f:close()
    return (s:gsub("%s+$", ""))
end
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local frames
local function newFrame()
    local f = { text = "", shown = false, scripts = {}, events = {}, enabled = true }
    frames[#frames + 1] = f
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "RegisterEvent" then return function(s, e) s.events[e] = true end end
        if k == "Enable" then return function(s) s.enabled = true end end
        if k == "Disable" then return function(s) s.enabled = false end end
        if k == "SetEnabled" then return function(s, v) s.enabled = v and true or false end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        if k == "GetChecked" then return function() return false end end
        if type(k) == "string" and k:match("^[A-Z]") then return function(s) return s end end
    end })
end
local function fire(ev, ...)
    for i = #frames, 1, -1 do
        local f = frames[i]
        if f.events[ev] and f.scripts.OnEvent then f.scripts.OnEvent(f, ev, ...) end
    end
end

-- inbox: list of { sender, cod, items = { {itemId, count}, ... } }
local inbox, calls, printed
local function setup(o)
    o = o or {}
    Mock.reset({ name = o.me or "Maltahl" })
    frames, inbox, calls, printed = {}, o.inbox or {}, { popup = {}, take = {} }, {}
    _G.TorporSimCharDB = nil
    _G.print = function(s) printed[#printed + 1] = s end
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent, _G.Minimap, _G.UISpecialFrames, _G.SlashCmdList = newFrame(), nil, {}, {}
    _G.InCombatLockdown = function() return o.combat or false end
    _G.GetItemInfo = function(id) return "Item" .. id end
    _G.time = function() return 1765000000 end
    _G.MailFrame = newFrame()
    _G.GetInboxNumItems = function() return #inbox end
    _G.GetInboxHeaderInfo = function(i)
        local m = inbox[i]
        if m then return nil, nil, m.sender, "subj", 0, m.cod, 3, #m.items, false, false, false, true, false end
    end
    -- classic-era order: name, itemID, texture, count, quality, canUse
    _G.GetInboxItem = function(i, a) local it = inbox[i] and inbox[i].items[a]; if it then return "Item" .. it[1], it[1], 133, it[2], 1, true end end
    _G.GetInboxItemLink = function(i, a) local it = inbox[i] and inbox[i].items[a]; if it then return "|cffffffff|Hitem:" .. it[1] .. "::::::::60|h[x]|h|r" end end
    _G.ATTACHMENTS_MAX_RECEIVE = 12
    -- FrameXML: the mail row button opens the mail; the attachment click shows the game's COD popup, its OK calls TakeInboxItem
    _G.InboxFrame = { pageNum = 1, openMailID = nil }
    _G.INBOXITEMS_TO_DISPLAY = 7
    for r = 1, 7 do _G["MailItem" .. r .. "Button"] = { Click = function() _G.InboxFrame.openMailID = r end } end
    _G.OpenMailAttachment_OnClick = function(_, a) calls.popup[#calls.popup + 1] = { mail = _G.InboxFrame.openMailID, att = a } end
    _G.TakeInboxItem = function(i, a) calls.take[#calls.take + 1] = { i, a } end
    _G.hooksecurefunc = function(name, fn) local old = _G[name]; _G[name] = function(...) old(...); fn(...) end end
    return Mock.load("Json", "Export", "Track", "Import", "Wanted", "UI", "Panels", "Orders")
end
local function wrap(f) return function()
    local p = _G.print
    local ok, err = pcall(f)
    _G.print, _G.InCombatLockdown, _G.hooksecurefunc, _G.TakeInboxItem, _G.OpenMailAttachment_OnClick = p, nil, nil, nil, nil
    _G.GetInboxNumItems, _G.GetInboxHeaderInfo, _G.GetInboxItem, _G.GetInboxItemLink, _G.InboxFrame, _G.MailFrame = nil, nil, nil, nil, nil, nil
    assert(ok, err)
end end

T.test_decode_server_string = wrap(function()
    local ns = setup()
    local o = assert(ns.Orders.Decode(fixture()))
    eq(o.orderId, 42, "orderId"); eq(o.recipient, "Maltahl Furyvein")
    eq(#o.lines, 3, "lines"); eq(o.lines[1].itemId, 13457); eq(o.lines[1].qty, 5); eq(o.lines[1].maxCopperEach, 26400)
    eq(o.lines[2].maxCopperEach, 0, "free line")
    eq(#o.claims, 4, "claims"); eq(o.claims[1].from, "B\195\184tte \195\134r\195\184", "UTF-8 name"); eq(o.claims[2].copperEach, 26400)
    -- damaged / wrong strings fail with a message, never raise
    local s = fixture()
    local bad = s:sub(1, -2) .. (s:sub(-1) == "0" and "1" or "0")
    local x, err = ns.Orders.Decode(bad); assert(not x and err:find("Checksum"), tostring(err))
    x, err = ns.Orders.Decode(s:gsub("TSIM%-ORDER1", "TSIM-PLAN1")); assert(not x and err, "plan prefix")
    x, err = ns.Orders.Decode(ns.PackString("TSIM-ORDER1", '{"v":1,"orderId":1,"lines":"x"}')); assert(not x and err, "bad payload")
end)

T.test_import_several_per_character_and_keep_paid = wrap(function()
    local ns = setup()
    local other = ns.PackString("TSIM-ORDER1", '{"v":1,"orderId":7,"recipient":"Maltahl","lines":[{"itemId":5,"qty":1,"maxCopperEach":10}],"claims":[]}')
    local ok, msg = ns.Orders.Import("junk\n" .. fixture() .. "\n  " .. other .. "\n")
    assert(ok, msg); assert(msg:find("2"), msg)
    local db = _G.TorporSimCharDB.orders
    assert(db["42"] and db["7"], "stored per character")
    db["42"].lines[1].paidQty = 2
    assert(ns.Orders.Import(fixture()))
    eq(_G.TorporSimCharDB.orders["42"].lines[1].paidQty, 2, "reload keeps what was paid")
    ok, msg = ns.Orders.Import("nothing here"); assert(not ok and msg, "no strings")
end)

T.test_match_rules = wrap(function()
    local ns = setup()
    assert(ns.Orders.Import(fixture()))
    local M = ns.Orders.Match
    local function m(sender, cod, items) return M({ sender = sender, cod = cod, items = items }) end
    local r = m("Grimbo", 52800, { { 13457, 2 } })
    assert(r.ok, r.reason); eq(r.cap, 52800, "cap = count x max"); eq(r.key, "42")
    _G.GetNormalizedRealmName = function() return "PvP" end
    r = m("Grimbo-PvP", 26400, { { 13457, 1 } }); assert(r.ok, "name-realm (own realm), partial qty: " .. tostring(r.reason))
    r = m("Grimbo-OtherRealm", 26400, { { 13457, 1 } }); assert(not r.ok, "same name from another realm is not the claimant")
    _G.GetNormalizedRealmName = nil
    r = m("Grimbo-PvP", 26400, { { 13457, 1 } }); assert(not r.ok, "own realm unknown: realm-suffixed sender refused")
    r = m("grimbo", 1, { { 13457, 1 } }); assert(r.ok, "case-insensitive")
    r = m("B\195\184tte", 75000, { { 13457, 3 } }); assert(r.ok, "first name of First Surname: " .. tostring(r.reason))
    r = m("B\195\184tte \195\134r\195\184", 75000, { { 13457, 3 } }); assert(r.ok, "full name")
    r = m("Grimbo", 26401, { { 13457, 1 } }); assert(not r.ok and r.reason:find("over cap"), "over cap: " .. tostring(r.reason))
    r = m("Grimbo", 1, { { 13452, 10 } }); assert(not r.ok and r.reason:find("over cap"), "free line: COD 1c is over cap")
    r = m("Stranger", 100, { { 13457, 1 } }); assert(not r.ok and r.reason:find("not in order"), "wrong sender")
    r = m("B\195\184tte Other", 100, { { 13457, 1 } }); assert(not r.ok, "other surname is another character")
    r = m("Grimbo", 52800, { { 13457, 2 }, { 9999, 1 } }); assert(not r.ok and r.reason:find("not in order"), "extra item")
    r = m("B\195\184tte", 1000, { { 20007, 1 } }); assert(not r.ok and r.reason:find("not in order"), "item the sender did not claim")
    r = m("Grimbo", 1000, { { 13457, 6 } }); assert(not r.ok and r.reason:find("more than"), "more than ordered")
    eq(m("Grimbo", 0, { { 13457, 1 } }), nil, "COD 0 is not a COD mail")
    r = m("Grimbo", 100, {}); assert(not r.ok, "no items")
    -- an order for another character is never paid here
    local ns2 = setup({ me = "Someoneelse" })
    assert(ns2.Orders.Import(fixture()))
    r = ns2.Orders.Match({ sender = "Grimbo", cod = 100, items = { { 13457, 1 } } }); assert(not r.ok and r.reason:find("Maltahl"), tostring(r.reason))
end)

local function rowFor(ns, i) for _, row in ipairs(ns.Orders.rows or {}) do if row.shown and row.index == i then return row end end end

T.test_mailbox_list_buttons_and_pay = wrap(function()
    local ns = setup({ inbox = {
        { sender = "Grimbo", cod = 52800, items = { { 13457, 2 } } },
        { sender = "Grimbo", cod = 99999, items = { { 13457, 1 } } },
        { sender = "Stranger", cod = 100, items = { { 13457, 1 } } },
        { sender = "Grimbo", cod = 0, items = { { 13457, 1 } } },
    } })
    assert(ns.Orders.Import(fixture()))
    fire("MAIL_SHOW")
    local ok1, over, stranger = rowFor(ns, 1), rowFor(ns, 2), rowFor(ns, 3)
    assert(ok1 and over and stranger, "a row per COD mail")
    assert(not rowFor(ns, 4), "COD 0 has no row")
    assert(ok1.btn.enabled and ok1.btn.shown and ok1.btn.text:find("Pay COD 5g 28s"), ok1.btn.text)
    assert(not over.btn.enabled, "over cap: no pay button"); assert(over.label.text:find("over cap"), over.label.text)
    assert(not stranger.btn.enabled and stranger.label.text:find("not in order"), stranger.label.text)
    -- clicking a disabled-state row pays nothing
    over.btn.scripts.OnClick(over.btn); eq(#calls.popup, 0, "over cap never opens the popup")
    -- click: opens mail 1 and the game's COD popup; nothing taken until the player confirms
    ok1.btn.scripts.OnClick(ok1.btn)
    eq(#calls.popup, 1, "game popup"); eq(calls.popup[1].mail, 1); eq(calls.popup[1].att, 1); eq(#calls.take, 0, "never auto-confirms")
    eq(ns.Orders.Remaining("42", 13457), 5, "nothing recorded before OK")
    -- the player clicks OK: FrameXML calls TakeInboxItem; while the mail still has its COD (bags full, no money) nothing counts
    _G.TakeInboxItem(1, 1)
    eq(#calls.take, 1)
    fire("MAIL_INBOX_UPDATE"); eq(ns.Orders.Remaining("42", 13457), 5, "COD still on the mail: not paid")
    inbox[1].cod = 0 -- the server took the money
    fire("MAIL_INBOX_UPDATE")
    eq(ns.Orders.Remaining("42", 13457), 3, "remaining after pay")
    local line = _G.TorporSimCharDB.orders["42"].lines[1]
    eq(line.paidQty, 2); eq(line.paidCopper, 52800)
    assert(not rowFor(ns, 1), "paid mail has no row")
    -- a second take of the same mail (other attachment) is not counted twice
    _G.TakeInboxItem(1, 1); fire("MAIL_INBOX_UPDATE"); eq(ns.Orders.Remaining("42", 13457), 3, "counted once")
    local rows = ns.Orders.TabRows()
    assert(rows[2].text:find("3/5") and rows[2].right:find("paid 2 %(5g 28s%)"), rows[2].text .. " | " .. rows[2].right)
    -- remaining limits the next mail: 4 more is more than ordered now
    eq(ns.Orders.Match({ sender = "Grimbo", cod = 100, items = { { 13457, 4 } } }).ok, false)
end)

T.test_mail_changed_or_combat_pays_nothing = wrap(function()
    local ns = setup({ inbox = { { sender = "Grimbo", cod = 52800, items = { { 13457, 2 } } } } })
    assert(ns.Orders.Import(fixture()))
    fire("MAIL_SHOW")
    local row = rowFor(ns, 1)
    inbox[1].cod = 999999 -- the mail list changed under the button
    row.btn.scripts.OnClick(row.btn); eq(#calls.popup, 0, "re-checked at click")
    inbox[1].cod = 52800
    _G.InCombatLockdown = function() return true end
    row.btn.scripts.OnClick(row.btn); eq(#calls.popup, 0, "not in combat")
    fire("MAIL_INBOX_UPDATE") -- no error in combat
end)

T.test_missing_mail_apis_no_error = wrap(function()
    local ns = setup({ inbox = { { sender = "Grimbo", cod = 52800, items = { { 13457, 2 } } } } })
    assert(ns.Orders.Import(fixture()))
    _G.GetInboxItem, _G.GetInboxItemLink, _G.OpenMailAttachment_OnClick = nil, nil, nil
    fire("MAIL_SHOW")
    _G.GetInboxNumItems = function() error("boom") end
    fire("MAIL_INBOX_UPDATE")
    _G.GetInboxNumItems = nil
    fire("MAIL_SHOW")
end)

T.test_slash_order_and_tab = wrap(function()
    local ns = setup()
    ns.UI.Slash("order")
    assert(ns.UI.hint.text:find("TSIM%-ORDER1"), ns.UI.hint.text)
    ns.UI.edit:SetText(fixture())
    ns.UI.importBtn.scripts.OnClick()
    assert(ns.UI.status.text:find("1 order"), ns.UI.status.text)
    assert(_G.TorporSimCharDB.orders["42"])
    local rows = ns.Orders.TabRows()
    assert(rows[1].text:find("42") and rows[1].text:find("Maltahl Furyvein"), rows[1].text)
    assert(rows[2].text:find("Item13457") and rows[2].text:find("5/5"), rows[2].text)
    assert(rows[2].right:find("Grimbo 2") and rows[2].right:find("B\195\184tte \195\134r\195\184 3"), rows[2].right)
    assert(rows[3].text:find("free"), rows[3].text)
end)

return T
