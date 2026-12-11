-- Orders.lua, guild part: the synced open orders (signed update "orders", one row per line), the outbox TorporSync uploads
-- (TorporSimDB.ordersOut: new orders with a price, "I'll make it" claims), dedupe, Sync.lua answers, the draft from Crafts/Shopping, the tab rows.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local NOW = 1765000000

local synced
local function setup(o)
    o = o or {}
    Mock.reset({ name = o.me or "Maltahl" })
    _G.TorporSimDB, _G.TorporSimCharDB, _G.TorporSimSync = nil, nil, nil
    _G.time = function() return NOW end
    _G.GetItemInfo = function(id) return "Item" .. id end
    synced = o.rows or {}
    local ns = Mock.load("Json", "Export", "Orders")
    ns.Updates = { Get = function(kind) if kind == "orders" then return { ts = NOW, d = { items = synced } } end end }
    ns.Crafts = { Known = function() return { Alchemy = { i13446 = "", i13444 = "Altie" } } end }
    ns.PriceRule = { Suggest = function(id) if id == 13446 then return 15000, {} end return nil, { mv = 777 } end }
    ns.UI = { Open = function(k) ns.opened = k end }
    return ns, ns.Orders
end
local function row(o) local r = { id = 42, i = 13446, q = 5, r = 5, p = 12000, by = "Mem Ber", at = NOW - 3 * 3600 }; for k, v in pairs(o or {}) do r[k] = v end; return r end
local function find(rows, pat) for _, r in ipairs(rows) do if r.text:find(pat) then return r end end end
local function count(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end

function T.test_outbox_write_and_dedupe()
    local _, O = setup()
    local oid, how = O.CreateOrder({ { id = 13446, qty = 5, price = 12000 } })
    assert(oid and oid:find("^%w+$") and #oid == 12 and how == nil, tostring(oid))
    local e = _G.TorporSimDB.ordersOut[oid]
    eq(e.kind, "order"); eq(e.char, "Maltahl"); eq(e.t, NOW); eq(#e.lines, 1); eq(e.lines[1].itemId, 13446); eq(e.lines[1].qty, 5); eq(e.lines[1].price, 12000)
    -- the same order again: not queued twice
    local again, dupe = O.CreateOrder({ { id = 13446, qty = 5, price = 12000 } })
    eq(again, oid, "same oid"); eq(dupe, "dupe"); eq(count(_G.TorporSimDB.ordersOut), 1)
    -- another price is another order; bad lines are left out, one line per item
    local o2 = O.CreateOrder({ { id = 13446, qty = 5, price = 13000 }, { id = 13446, qty = 1, price = 1 }, { id = 1, qty = 0, price = 1 }, { id = 2, qty = 201, price = 1 },
        { id = 3, qty = 1, price = -5 }, { id = 4, qty = 1, price = 1.5 }, { id = 5, qty = 1, price = 1e8 + 1 }, { id = 6, qty = 2, price = 0 } })
    assert(o2 and o2 ~= oid)
    local l = _G.TorporSimDB.ordersOut[o2].lines
    eq(#l, 2, "only the valid lines"); eq(l[2].itemId, 6); eq(l[2].price, 0, "free is a price")
    local none, err = O.CreateOrder({ { id = 1, qty = 0, price = 1 } }); assert(not none and err:find("Nothing"), tostring(err))
    -- claims dedupe on order + item
    local c1 = O.Claim(row()); local c2, d2 = O.Claim(row())
    eq(c1, c2, "claim once"); eq(d2, "dupe")
    -- the outbox is capped
    for i = 1, 30 do O.CreateOrder({ { id = 100 + i, qty = 1, price = 1 } }) end
    eq(count(_G.TorporSimDB.ordersOut), 20, "at most 20 waiting")
    local full, ferr = O.CreateOrder({ { id = 999, qty = 1, price = 1 } }); assert(not full and ferr:find("full"), tostring(ferr))
end

function T.test_list_rendering_from_synced_rows_and_filters()
    local _, O = setup({ rows = {
        row(),
        row({ id = 41, i = 13444, q = 4, r = 1, p = false, by = "Morrabelle Lightbrook", f = "Wynna:3:sent", at = NOW - 120 }),
        row({ id = 40, i = 9999, by = "Maltahl", src = "addon", o = "myorder001", at = NOW - 3 * 86400 }),
        { id = 39 }, -- an old server's { id } row: ignored
        row({ id = 38, i = 7777, by = "Grimbo", r = 0, f = "Maltahl:5:claimed" }),
    } })
    local rows = O.GuildRows("all")
    local h = find(rows, "Guild orders"); assert(h and h.head and h.text:find("%(4%)"), h and h.text)
    local a = find(rows, "Item13446")
    assert(a.text:find("5 x Item13446 for Mem Ber") and a.text:find("1g 20s each") and a.text:find("open") and a.text:find("3h"), a.text)
    assert(a.right:find("you can craft"), a.right)
    eq(a.a[1], "Whisper"); eq(a.b[1], "I'll make it")
    local b = find(rows, "Item13444")
    assert(b.text:find("free") and b.text:find("1 left") and b.text:find("2m"), b.text)
    assert(b.right:find("Altie can craft") and b.right:find("claimed: Wynna 3"), b.right)
    local mine = find(rows, "Item9999"); assert(mine.text:find("3d") and mine.b[1] == "Cancel order", "no claim on my own order: Cancel order")
    local done = find(rows, "Item7777"); assert(done.text:find("all claimed") and done.b == nil, done.text)
    -- filters: mine = my orders and my claims; craft = I or an alt know the recipe
    local function items(f) local t = {}; for _, r in ipairs(O.GuildRows(f)) do if r.kind == "guild" then t[#t + 1] = r.r.i end end; return table.concat(t, ",") end
    eq(items("all"), "13446,13444,9999,7777")
    eq(items("mine"), "9999,7777")
    eq(items("craft"), "13446,13444")
    -- whisper uses the roster's form of the name
    _G.GetNumGuildMembers = function() return 1 end
    _G.GetGuildRosterInfo = function() return "Mem Ber-PvP" end
    local told; _G.ChatFrame_SendTell = function(n) told = n end
    a.a[2](); eq(told, "Mem Ber-PvP")
    _G.GetNumGuildMembers, _G.GetGuildRosterInfo, _G.ChatFrame_SendTell = nil, nil, nil
    -- nothing synced yet
    synced = {}
    local e = O.GuildRows("all"); assert(find(e, "No open guild orders"), "empty text")
end

function T.test_claim_flow_pending_uploaded_listed()
    local _, O = setup({ rows = { row() } })
    local r = O.Synced()[1]
    local oid = O.Claim(r)
    local e = _G.TorporSimDB.ordersOut[oid]
    eq(e.kind, "claim"); eq(e.orderId, 42); eq(e.itemId, 13446); eq(e.char, "Maltahl")
    local rows = O.GuildRows("all")
    eq(find(rows, "Item13446 for").b, nil, "no second claim while one waits")
    local p = find(rows, "I'll make it: order #42"); assert(p and p.kind == "pending" and p.right == "pending upload" and p.key == oid, p and p.right)
    -- TorporSync uploaded it (Sync.lua acked "o.<oid>"): uploaded, still waiting for the list
    _G.TorporSimSync = { syncer = true, acked = { "kid1.bid1", "o." .. oid } }
    p = find(O.GuildRows("all"), "I'll make it: order #42"); assert(p.right:find("uploaded"), p.right)
    -- the next synced list shows the claim (co): the outbox entry goes
    synced = { row({ r = 0, f = "Maltahl:5:claimed", co = "zzzzzz1," .. oid }) }
    rows = O.GuildRows("all")
    eq(_G.TorporSimDB.ordersOut[oid], nil, "listed: gone from the outbox")
    assert(not find(rows, "I'll make it: order"), "no pending row")
    -- an order is listed by its outbox id (o)
    local o2 = O.CreateOrder({ { id = 5, qty = 1, price = 1 } })
    synced = { row({ i = 5, by = "Maltahl", o = o2 }) }
    O.Reconcile(); eq(_G.TorporSimDB.ordersOut[o2], nil)
    -- refused for good: shown with the reason, kept until dismissed (right-click), and not queued as a duplicate of a new try
    local o3 = O.Claim(row({ id = 77 }))
    _G.TorporSimSync = { acked = { "x." .. o3 .. ".over_remaining" } }
    p = find(O.GuildRows("all"), "order #77"); assert(p.right:find("refused: over remaining"), p.right)
    eq(_G.TorporSimDB.ordersOut[o3].refused, "over_remaining")
    local o4 = O.Claim(row({ id = 77 })); assert(o4 and o4 ~= o3, "a refused entry is no duplicate")
    O.Dismiss(o3); eq(_G.TorporSimDB.ordersOut[o3], nil)
    -- stored but never listed (closed, or past the list's 40 rows): gone a day after the ack
    local o5 = O.Claim(row({ id = 88 }))
    _G.TorporSimSync = { acked = { "o." .. o5 } }
    O.Reconcile(NOW + 3600); eq(_G.TorporSimDB.ordersOut[o5].up, NOW + 3600, "ack time kept")
    O.Reconcile(NOW + 3600 + 86401); eq(_G.TorporSimDB.ordersOut[o5], nil, "dropped a day after the ack")
    -- 7 days without an answer: dropped
    O.Reconcile(NOW + 8 * 86400); eq(_G.TorporSimDB.ordersOut[o4], nil)
end

function T.test_order_draft_from_crafts_and_shopping()
    local ns, O = setup()
    O.Order({ { id = 13446, qty = 3 } }, "crafted")
    eq(ns.opened, "orders", "opens the Orders tab (no new window)")
    eq(O.draft.lines[1].price, 15000, "PriceRule.Suggest"); eq(O.draft.lines[1].qty, 3)
    O.Order({ { id = 13444, qty = 250, maxEach = 900 }, { id = 13446, qty = 7 }, { id = 2, qty = 1 } }, "shopping list")
    eq(#O.draft.lines, 3); eq(O.draft.lines[1].qty, 7, "same item: replaced"); eq(O.draft.lines[2].qty, 200, "qty capped"); eq(O.draft.lines[2].price, 900, "max each wins")
    eq(O.draft.lines[3].price, 777, "no suggestion: the market value")
    local rows = O.GuildRows("all")
    local head = find(rows, "New guild order"); assert(head and head.a[1] == "Create order" and head.b[1] == "Chat line", "draft header")
    eq(#(function() local t = {}; for _, r in ipairs(rows) do if r.kind == "draft" then t[#t + 1] = r end end; return t end)(), 3)
    -- the chat line stays as the second way
    local opened; _G.ChatFrame_OpenChat = function(s) opened = s end
    head.b[2](); assert(opened and opened:find("^/g WTB %(shopping list%): 7 x Item13446 %(1g 50s ea%)"), tostring(opened)); _G.ChatFrame_OpenChat = nil
    local oid = O.Submit()
    assert(oid and O.draft == nil, "queued, draft closed")
    eq(#_G.TorporSimDB.ordersOut[oid].lines, 3)
    O.Order({}, "x"); eq(O.draft, nil, "nothing to ask: no draft")
end

function T.test_tab_rows_render_buttons_and_edit_boxes()
    local ns, O = setup({ rows = { row() } })
    local function frame()
        local f = { scripts = {}, shown = true }
        return setmetatable(f, { __index = function(_, k)
            if k == "SetText" then return function(s, x) s.text = x; if s.scripts.OnTextChanged then s.scripts.OnTextChanged(s) end end end
            if k == "GetText" then return function(s) return s.text end end
            if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
            if k == "Show" then return function(s) s.shown = true end end
            if k == "Hide" then return function(s) s.shown = false end end
            if k == "SetShown" then return function(s, v) s.shown = v and true or false end end
            if k:find("^Create") then return function() return frame() end end
            if k:find("^%l") or k == "HasFocus" then return nil end -- fields (line, fn, row): nil as on a real frame; HasFocus: set per test
            return function(s) return s end
        end })
    end
    _G.CreateFrame = function() return frame() end
    local built, rows = nil, {}
    ns.UI = { AddTab = function(key, _, build, refresh) built = { key, build, refresh } end, Open = function() end }
    ns.Panels = { NewList = function(_, _, _, _, makeRow, render)
        local l = {}
        l.fill = function() return l end
        l.update = function(n) for i = 1, n do rows[i] = rows[i] or makeRow(frame()); render(rows[i], i) end end
        return l
    end }
    ns.Shop = { ParseCoin = function(s) return tonumber((s or ""):match("^(%d+)g$")) and tonumber(s:match("^(%d+)g$")) * 10000 or nil end }
    assert(loadfile(Mock.addon_dir .. "/Orders.lua"))("TorporSim", ns)
    local O2 = ns.Orders
    ns.Updates = { Get = function() return { d = { items = synced } } end }
    eq(built[1], "orders")
    built[2](frame()); built[3]()
    local g
    for _, r in ipairs(rows) do if r.row and r.row.kind == "guild" then g = r end end
    assert(g and g.a.shown and g.a.text == "Whisper" and g.b.shown and g.b.text == "I'll make it" and g.qty.shown and g.qty.text == "5" and not g.price.shown and not g.c.shown, "guild row buttons and the claim quantity box")
    g.b.scripts.OnClick(g.b)
    eq(count(_G.TorporSimDB.ordersOut), 1, "I'll make it queues a claim")
    -- a draft: qty and price boxes edit the line
    O2.Order({ { id = 13446, qty = 2 } })
    local d
    for _, r in ipairs(rows) do if r.row and r.row.kind == "draft" then d = r end end
    assert(d and d.qty.shown and d.price.shown and d.qty.text == "2" and d.price.text == "1g 50s", "draft row")
    d.qty:SetText("4"); d.price:SetText("2g"); d.qty:SetText("abc")
    eq(O2.draft.lines[1].qty, 4); eq(O2.draft.lines[1].price, 20000)
    -- a refresh while the player types leaves the box alone; focus lost shows what the line keeps
    d.qty.HasFocus = function() return true end; d.qty:SetText("25")
    O2.TabRefresh(); eq(d.qty.text, "25", "not overwritten while typing")
    d.qty.HasFocus = nil; d.qty:SetText("250"); d.qty.scripts.OnEditFocusLost(d.qty)
    eq(O2.draft.lines[1].qty, 25); eq(d.qty.text, "25", "out of range: the kept value is shown again")
    -- right-click on a pending row removes it
    local p
    for _, r in ipairs(rows) do if r.row and r.row.kind == "pending" then p = r end end
    assert(p, "pending row"); p.scripts.OnClick(p, "RightButton")
    eq(count(_G.TorporSimDB.ordersOut), 0)
end

-- both ways (2026-12-09): the line status from the site (st), claims with ids (cl "id:Name:qty:status:at:g"), Mark sent / Mark done / Unclaim / Cancel order
local function guildRow(rows, pat) for _, r in ipairs(rows) do if r.kind == "guild" and r.text:find(pat) then return r end end end
function T.test_status_lifecycle_and_claims_both_ways()
    local ns, O = setup({ rows = {
        row({ id = 50, st = "claimed", r = 0, f = "Bo Stone:5:claimed", cl = "7:Bo Stone:5:claimed:" .. (NOW - 600) .. ":1" }),
        row({ id = 51, i = 13444, st = "claimed", r = 0, cl = "8:Maltahl:5:claimed:" .. (NOW - 60) .. ":0" }),
        row({ id = 52, i = 2, by = "Maltahl", st = "sent", r = 3, q = 5, cl = "9:Bo Stone:2:sent:" .. (NOW - 7200) .. ":0" }),
        row({ id = 53, i = 3, st = "cancelled", r = 0 }),
        row({ id = 54, i = 4, st = "done", r = 0, cl = "10:Bo Stone:5:paid:" .. NOW .. ":0" }),
    } })
    -- the same words as the site
    eq(O.STATUS.open, "open"); eq(O.STATUS.claimed, "claimed"); eq(O.STATUS.sent, "crafted/sent"); eq(O.STATUS.done, "done"); eq(O.STATUS.cancelled, "cancelled")
    local s = O.Synced()
    eq(s[5].claims[1].id, 7); eq(s[5].claims[1].n, "Bo Stone"); eq(s[5].claims[1].q, 5); eq(s[5].claims[1].s, "claimed"); eq(s[5].claims[1].g, true); eq(s[5].st, "claimed")
    local rows = O.GuildRows("all")
    -- someone else's in-game claim on someone else's order: who, and that it was made in game
    local a = guildRow(rows, "order #50") or guildRow(rows, "Item13446")
    assert(a.text:find("claimed"), a.text); assert(a.right:find("Bo Stone 5 %(in game%)"), a.right)
    eq(a.b, nil, "nothing left to claim")
    -- my claim: Mark sent, Unclaim
    local m = guildRow(rows, "Item13444")
    eq(m.a[1], "Mark sent"); eq(m.b[1], "Unclaim")
    local oid = m.a[2]()
    local e = _G.TorporSimDB.ordersOut[oid]
    eq(e.kind, "status"); eq(e.orderId, 51); eq(e.claimId, 8); eq(e.status, "sent"); eq(e.char, "Maltahl")
    local again, how = m.a[2](); eq(again, oid); eq(how, "dupe")
    assert(not guildRow(O.GuildRows("all"), "Item13444").a or guildRow(O.GuildRows("all"), "Item13444").a[1] ~= "Mark sent", "no second Mark sent while one waits")
    local p = find(O.GuildRows("all"), "Mark sent: order #51"); assert(p and p.kind == "pending", "outbox row")
    -- the next list shows it sent: the outbox entry goes, and Mark done is offered
    synced[2] = row({ id = 51, i = 13444, st = "sent", r = 0, cl = "8:Maltahl:5:sent:" .. (NOW - 60) .. ":0" })
    rows = O.GuildRows("all")
    eq(_G.TorporSimDB.ordersOut[oid], nil, "status reached: gone from the outbox")
    m = guildRow(rows, "Item13444"); assert(m.text:find("crafted/sent"), m.text); eq(m.a[1], "Mark done")
    local d = _G.TorporSimDB.ordersOut[m.a[2]()]; eq(d.status, "paid"); eq(d.claimId, 8)
    -- my order: Mark done on the sent claim, Cancel order
    local mine = guildRow(rows, "Item2")
    eq(mine.a[1], "Mark done"); eq(mine.b[1], "Cancel order")
    local x = _G.TorporSimDB.ordersOut[mine.a[2]()]; eq(x.claimId, 9); eq(x.status, "paid")
    local c = _G.TorporSimDB.ordersOut[mine.b[2]()]; eq(c.kind, "cancel"); eq(c.orderId, 52)
    -- closed on the site: the status, and no claim button
    local can = guildRow(rows, "Item3"); assert(can.text:find("cancelled"), can.text); eq(can.b, nil)
    local done = guildRow(rows, "Item4"); assert(done.text:find("done"), done.text); eq(done.b, nil)
    -- the server's current shape: one string per claim (a table); 9 claims all kept
    local many = {}
    for i = 1, 9 do many[i] = (100 + i) .. ":Longname Surnamington:1:claimed:" .. NOW .. ":0" end
    synced = { row({ id = 60, cl = many }) }
    eq(#O.Synced()[1].claims, 9, "array cl")
    -- an acked Unclaim leaves the outbox (the server lists no cancelled claims, so the list can never show it)
    synced = { row({ id = 61, st = "claimed", r = 0, cl = { "120:Maltahl:5:claimed:" .. NOW .. ":0" } }) }
    local un = guildRow(O.GuildRows("all"), "Item13446").b[2]()
    eq(_G.TorporSimDB.ordersOut[un].status, "cancelled")
    _G.TorporSimSync = { acked = { "o." .. un } }
    O.Reconcile(); eq(_G.TorporSimDB.ordersOut[un], nil, "acked unclaim dropped")
    _G.TorporSimSync = nil
    -- an old server (no st, no cl): as before
    synced = { row() }
    local old = guildRow(O.GuildRows("all"), "Item13446"); assert(old.text:find("open"), old.text); eq(old.b[1], "I'll make it")
end

function T.test_toast_when_someone_will_make_my_order()
    local ns, O = setup({ rows = { row({ by = "Maltahl", st = "claimed", r = 0, cl = "9:Bo Stone:5:claimed:" .. NOW .. ":1" }),
        row({ id = 43, by = "Mem Ber", cl = "11:Bo Stone:1:claimed:" .. NOW .. ":1" }) } })
    local said = {}
    ns.Theme.Notice = function(title, text) said[#said + 1] = title .. "|" .. (text or "") end
    O.Notify()
    eq(#said, 1, "only my orders"); assert(said[1]:find("Bo Stone will make your Item13446"), said[1])
    O.Notify(); eq(#said, 1, "once")
    synced[1].cl = "9:Bo Stone:5:sent:" .. NOW .. ":1"
    O.Notify(); eq(#said, 2); assert(said[2]:find("Bo Stone sent your Item13446"), said[2])
    -- my own claim on my own order: no toast
    synced[1].cl = "9:Bo Stone:5:sent:" .. NOW .. ":1,12:Maltahl:1:claimed:" .. NOW .. ":0"
    O.Notify(); eq(#said, 2)
end

function T.test_mail_to_the_requester_suggests_done()
    local ns, O = setup({ rows = { row({ id = 51, i = 13444, by = "Mem Ber", st = "sent", r = 0, cl = "8:Maltahl:5:sent:" .. NOW .. ":0" }) } })
    local shown
    _G.StaticPopupDialogs = {}
    _G.StaticPopup_Show = function(k, a, b, data) shown = { k = k, a = a, b = b, data = data }; return {} end
    local att = { [1] = { "Item13444", 13444, "tex", 5 } }
    _G.GetSendMailItem = function(i) local x = att[i]; if x then return x[1], x[2], x[3], x[4] end end
    -- another recipient, or another item: nothing
    O.NoteSend("Someone Else"); O.SendDone(); eq(shown, nil)
    att[1] = { "Item1", 1, "tex", 1 }; O.NoteSend("Mem Ber"); O.SendDone(); eq(shown, nil)
    -- the item to the requester (first name only, or Name-Realm): suggest done; Yes queues paid for my claim
    att[1] = { "Item13444", 13444, "tex", 5 }
    O.NoteSend("Mem"); O.SendDone()
    assert(shown and shown.k == "TORPORSIM_ORDER_DONE" and tostring(shown.a):find("Item13444") and tostring(shown.b):find("Mem Ber"), "popup")
    _G.StaticPopupDialogs.TORPORSIM_ORDER_DONE.OnAccept(nil, shown.data)
    local e; for _, x in pairs(_G.TorporSimDB.ordersOut) do e = x end
    eq(e.kind, "status"); eq(e.claimId, 8); eq(e.status, "paid")
    -- a failed send (no SendDone) leaves nothing behind for the next one
    shown = nil; O.NoteSend("Mem Ber-Realm"); O.SendFailed(); O.SendDone(); eq(shown, nil)
end

-- kit orders and orders from the AH (2026-12-09): the site's consumable kits in the addon, partial claims, Buy on AH myself, Fill from AH,
-- the COD mail form
function T.test_kit_orders_synced_partial_claim_and_order_a_kit()
    local ns, O = setup({ rows = { row({ id = 70, i = 13444, q = 5, r = 3, p = 11000, by = "Mem Ber", k = "healer", t = "bis",
        cl = { "201:Bo Stone:2:claimed:" .. NOW .. ":0:11000" } }) } })
    local s = O.Synced()[1]
    eq(s.kit, "healer"); eq(s.tier, "bis"); eq(s.claims[1].p, 11000, "claim price each")
    local g = guildRow(O.GuildRows("all"), "Item13444")
    assert(g.text:find("Healer kit %(BIS%)") and g.text:find("2/5 filled") and g.text:find("max COD 1g 10s each"), g.text)
    -- a partial claim: the quantity box (what is left by default), then I'll make it
    eq(g.line.qty, 3); g.line.qty = 2
    g = guildRow(O.GuildRows("all"), "Item13444"); eq(g.line.qty, 2, "a refresh keeps the typed quantity")
    local oid = g.b[2]()
    eq(_G.TorporSimDB.ordersOut[oid].qty, 2, "part of the line")
    eq(O.Claim(O.Synced()[1], 9), nil, "more than what is left: refused here")
    -- Order a kit: the picker, then a draft of the kit's lines (prices left to the server: market + cap)
    O.kitPick = true
    local pick = find(O.GuildRows("all"), "Healer")
    assert(pick and pick.a[1] == "BIS" and pick.b[1] == "Budget", "kit picker row")
    pick.a[2]()
    eq(O.draft.kit, "healer"); eq(O.draft.tier, "bis"); eq(#O.draft.lines, #O.KITS.healer.bis); eq(O.draft.lines[1].price, nil)
    eq(O.kitPick, false, "picker closed")
    O.draft.lines[1].qty = 2
    local k = _G.TorporSimDB.ordersOut[O.Submit()]
    eq(k.kit, "healer"); eq(k.tier, "bis"); eq(k.lines[1].qty, 2); eq(k.lines[1].price, nil)
end

function T.test_buy_on_ah_myself_moves_the_line_to_shopping()
    local ns, O = setup({ rows = { row({ id = 71, i = 13446, q = 5, r = 5, p = 12000, by = "Maltahl" }) } })
    local added = {}
    ns.Shop = { AddItem = function(id, qty, src, note) local l = { id = id, need = qty, src = src, note = note }; added[#added + 1] = l; return l end }
    ns.PriceRule.BuyAdvice = function(id) if id == 13446 then return { verdict = "buy", fair = 10500 } end end
    local mine = guildRow(O.GuildRows("all"), "Item13446")
    eq(mine.a[1], "Buy on AH myself"); eq(mine.b[1], "Cancel order")
    local oid = mine.a[2]()
    local e = _G.TorporSimDB.ordersOut[oid]
    eq(e.kind, "selfbuy"); eq(e.orderId, 71); eq(e.itemId, 13446); eq(e.on, true)
    eq(#added, 1); eq(added[1].id, 13446); eq(added[1].need, 5); eq(added[1].max, 10500, "max price = the market (John's fair price)")
    -- the site says buying: the outbox entry goes; the row offers it back to the guild
    synced = { row({ id = 71, i = 13446, q = 5, r = 0, p = 12000, by = "Maltahl", st = "buying" }) }
    local rows = O.GuildRows("all")
    eq(_G.TorporSimDB.ordersOut[oid], nil)
    local b = guildRow(rows, "Item13446"); assert(b.text:find("buying on AH"), b.text); eq(b.a[1], "Back to the guild")
    eq(_G.TorporSimDB.ordersOut[b.a[2]()].on, false)
end

function T.test_fill_from_ah_and_the_cod_mail_form()
    Mock.reset({ name = "Maltahl" })
    _G.TorporSimDB, _G.TorporSimCharDB, _G.TorporSimSync = nil, nil, nil
    _G.time = function() return NOW end
    _G.GetItemInfo = function(id) return "Item" .. id end
    synced = { row({ id = 72, i = 13444, q = 5, r = 0, p = 11000, by = "Mem Ber", st = "claimed", cl = { "300:Maltahl:3:claimed:" .. NOW .. ":1:10000" } }) }
    local ns = Mock.load("Json", "Export", "Transfer", "Orders")
    local O = ns.Orders
    ns.Updates = { Get = function(kind) if kind == "orders" then return { ts = NOW, d = { items = synced } } end end }
    ns.Crafts = { Known = function() return {} end }
    local added = {}
    ns.Shop = { AddItem = function(id, qty, src, note) local l = { id = id, need = qty, src = src, note = note }; added[#added + 1] = l; return l end,
        Lines = function() return added end }
    -- Fill from AH: the claim's qty, at most the agreed COD each minus the margin (the filler never buys at a loss)
    local g = guildRow(O.GuildRows("all"), "Item13444")
    eq(g.c[1], "Fill from AH")
    g.c[2]()
    eq(added[1].need, 3); eq(added[1].max, math.floor(10000 * (1 - O.FILL_MARGIN)))
    g.c[2](); eq(#added, 1, "a second click adds nothing")
    -- at the mailbox: Prepare COD mail fills recipient, the items and the COD amount (qty x agreed price); Send stays the player's
    local set, attached, cod, checked = {}, {}, nil, {}
    local function box(k) return { SetText = function(_, v) set[k] = v end } end
    _G.SendMailFrame, _G.SendMailNameEditBox, _G.SendMailSubjectEditBox = {}, box("to"), box("subject")
    _G.SendMailMoney = {}
    _G.SendMailCODButton = { SetChecked = function(_, v) checked.cod = v end }
    _G.SendMailSendMoneyButton = { SetChecked = function(_, v) checked.money = v end }
    _G.MoneyInputFrame_SetCopper = function(f, c) if f == _G.SendMailMoney then cod = c end end
    _G.ClickSendMailItemButton = function(i) attached[#attached + 1] = i end
    _G.C_Container = { GetContainerNumSlots = function(b) return b == 0 and 2 or 0 end,
        GetContainerItemInfo = function(b, s) if b == 0 then return ({ { itemID = 13444, stackCount = 3 }, { itemID = 13444, stackCount = 5 } })[s] end end,
        PickupContainerItem = function() end }
    ns.Transfer.atMail = true; O.mailOpen = true
    local tab; _G.MailFrameTab_OnClick = function(_, i) tab = i end
    g = guildRow(O.GuildRows("all"), "Item13444")
    eq(g.c[1], "Prepare COD mail")
    -- not in the guild roster: no mailable name, nothing filled
    assert(not g.c[2](), "no roster name"); eq(set.to, nil)
    _G.GetNumGuildMembers = function() return 1 end
    _G.GetGuildRosterInfo = function() return "Mem Ber-PvP" end
    -- in combat: nothing
    _G.InCombatLockdown = function() return true end
    assert(not g.c[2](), "combat"); _G.InCombatLockdown = nil
    assert(g.c[2](), "filled")
    eq(tab, 2, "the send tab"); eq(set.to, "Mem Ber-PvP", "the roster's mailable name"); eq(#attached, 1, "the stack of 3"); eq(cod, 30000, "3 x 1g"); eq(checked.cod, true); eq(checked.money, false)
    -- a later plain mail (Transfer) clears the COD amount: never sent as gold
    ns.Transfer.FillMail({ to = "Alt", items = {}, money = 0 }); eq(cod, 0); eq(checked.cod, false)
    -- no stack of the right size: say so, fill nothing
    _G.C_Container.GetContainerItemInfo = function(b, s) if b == 0 and s == 1 then return { itemID = 13444, stackCount = 5 } end end
    attached, cod = {}, nil
    assert(not g.c[2](), "needs a split"); eq(#attached, 0); eq(cod, nil)
end

return T
