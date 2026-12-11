-- Butler.lua (John's to-do list and the bags overview) with a fake client: the sections, the gold goals (order, "Ready", the bar),
-- the spells to train, the profession and riding goals, quest needs, the cross-character search, the filter chips, the Baganator marks.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local G = 10000
local function load()
    Mock.reset()
    local cf = _G.CreateFrame
    _G.CreateFrame = nil
    local ns = Mock.load("Settings", "AH", "Market", "PriceRule", "AuctionTools", "Shop", "Sell", "GuildData", "Crafts", "Panels", "Butler")
    _G.CreateFrame = cf
    return ns.Butler, ns
end

function T.test_sections()
    local B = load()
    eq(B.Categorize({ quest = true, kind = "hide" }), "quest", "quest item, even soulbound")
    eq(B.Categorize({ questNeed = { title = "X", more = 2 } }), "quest", "needed by a quest")
    eq(B.Categorize({ upgrade = true, price = 100 }), "look", "an upgrade is looked at before it is sold")
    eq(B.Categorize({ kind = "hide" }), nil, "soulbound, no use")
    eq(B.Categorize({ kind = "kept", price = 500 }), "keep", "class reagent / plan / Keep")
    eq(B.Categorize({ kind = "notnow" }), "keep", "vendor food")
    eq(B.Categorize({ wait = true, price = 300, net = 280 }), "wait", "John says wait")
    eq(B.Categorize({ vendorBetter = true, vendorTotal = 50, price = 40 }), "sell", "vendor pays more")
    eq(B.Categorize({ price = 300, net = 280, vendorTotal = 20 }), "auction")
    eq(B.Categorize({ boe = true, vendorBetter = true, vendorTotal = 10 }), "look", "an unpriced BoE is worth a look")
    eq(B.Categorize({ boe = true, price = 900, net = 850 }), "auction", "a priced BoE goes to the auction")
    eq(B.Categorize({}), nil, "nothing known: no section")
    -- the to-do sections: counts and totals; quantities multiply the unit values; the footer counts sell + auction only
    local facts = {
        [1] = { id = 1, name = "Linen", price = 100, net = 90, vendorTotal = 10 },
        [2] = { id = 2, name = "Grey", vendorBetter = true, vendorTotal = 25 },
        [3] = { id = 3, name = "Wait", wait = true, price = 500, net = 470 },
        [4] = { id = 4, name = "Ankh", kind = "kept" },
    }
    local secs, foot = B.ToDo({ { id = 1, n = 5 }, { id = 2, n = 2 }, { id = 3, n = 1 }, { id = 4, n = 3 } }, function(id) return facts[id] end)
    eq(secs.auction.count, 1); eq(secs.auction.total, 450, "5 x 90 net"); eq(secs.auction.items[1].each, 90)
    eq(secs.sell.total, 50, "2 x 25"); eq(secs.wait.count, 1); eq(secs.keep.count, 1)
    eq(foot.items, 7, "5 linen + 2 grey"); eq(foot.total, 500)
    eq(B.MarkFor(facts[1]), "sell"); eq(B.MarkFor(facts[4]), "keep"); eq(B.MarkFor({ upgrade = true }), "upgrade"); eq(B.MarkFor(facts[3]), nil)
end

function T.test_facts_from_the_client()
    local B, ns = load()
    _G.TorporSimCharDB = { sell = { keep = { [7] = true } } }
    _G.GetItemInfo = function(id)
        if id == 5 then return "Boots", nil, 2, 20, 15, nil, nil, nil, "INVTYPE_FEET", "i5", 300, 4, 2, 2 end -- BoE armour
        if id == 6 then return "Rat Tail", nil, 0, 1, 0, nil, nil, nil, "", "i6", 12, 15, 0, 0 end
        if id == 7 then return "Kept Thing", nil, 1, 1, 0, nil, nil, nil, "", "i7", 5, 7, 0, 0 end
        if id == 17030 then return "Ankh", nil, 1, 1, 0, nil, nil, nil, "", "ia", 10, 7, 0, 0 end
    end
    local ctx = B.Context()
    eq(B.Categorize(B.Facts(5, ctx)), "look", "unpriced BoE")
    eq(B.Facts(5, ctx).boe, true); eq(B.Facts(5, ctx).bound, nil)
    eq(B.Categorize(B.Facts(5, ctx, { bound = true })), nil, "a bound pair of boots is nothing to do")
    eq(B.Categorize(B.Facts(6, ctx)), "sell", "vendor trash"); eq(B.Facts(6, ctx).vendorTotal, 12, "unit value")
    eq(B.Categorize(B.Facts(7, ctx)), "keep", "marked Keep on the Sell page")
    eq(B.Categorize(B.Facts(17030, ctx)), "keep", "a shaman's Ankh")
    eq(B.Categorize(B.Facts(6, ctx, { quest = true })), "quest")
    assert(ns.Sell, "Sell is reused")
end

function T.test_gold_goals_order_and_ready()
    local B = load()
    local goals, met = B.Goals(150 * G, { { key = "spells", cost = 30 * G }, { key = "prof", cost = 100 * G }, { key = "ride", cost = 900 * G } })
    eq(met, 2, "30 + 100 covered, 900 not")
    eq(goals[1].ready, true); eq(goals[2].ready, true); eq(goals[3].ready, false)
    eq(goals[2].need, 130 * G, "cumulative: each goal only after the ones before it")
    eq(goals[3].have, 20 * G, "what is left after goals 1 and 2"); eq(goals[3].toGo, 880 * G)
    eq(goals[1].have, 30 * G, "a met goal is full")
    local g2, m2 = B.Goals(20 * G, { { cost = 30 * G }, { cost = 5 * G } })
    eq(m2, 0, "the cheap second goal is not met while the first is not"); eq(g2[2].have, 0); eq(g2[2].toGo, 15 * G); eq(g2[1].toGo, 10 * G)
    local g3, m3 = B.Goals(0, {})
    eq(#g3, 0); eq(m3, 0)
    eq(B.GoalText({ ready = true }, function(c) return c .. "c" end), "|cff4CC26AReady|r")
    eq(B.GoalText({ ready = false, toGo = 5 }, function(c) return c .. "c" end), "5c to go")
end

function T.test_spells_to_train()
    local B = load()
    local svc = { { name = "Lightning Bolt", rank = "Rank 8", level = 56, cost = 3 * G }, { name = "Earth Shock", rank = "Rank 7", level = 58, cost = 4 * G },
        { name = "Chain Heal", rank = "Rank 3", level = 60, cost = 5 * G }, { name = "Totem", level = 62, cost = 6 * G }, { name = "X", level = 62, cost = G } }
    local now, nxt = B.SpellsToTrain(svc, 60)
    eq(now.n, 3); eq(now.cost, 12 * G)
    eq(nxt.level, 62); eq(nxt.n, 2); eq(nxt.cost, 7 * G)
    local n2, x2 = B.SpellsToTrain(svc, 57)
    eq(n2.n, 1); eq(x2.level, 58); eq(x2.n, 1)
    local n3, x3 = B.SpellsToTrain({}, 60)
    eq(n3.n, 0); eq(x3, nil)
    local g = B.SpellGoal(svc, 61)
    eq(g.cost, 12 * G, "trainable now first"); eq(g.n, 3)
    local g2 = B.SpellGoal({ { name = "Totem", level = 62, cost = 6 * G } }, 60)
    eq(g2.cost, 6 * G, "nothing now: the next level's spells"); eq(g2.level, 62)
    eq(B.SpellGoal({}, 60), nil)
end

function T.test_profession_and_riding_goals()
    local B = load()
    local pd = { ranks = { { name = "Apprentice", cap = 75, fee = 10, min = 0, level = 5 }, { name = "Journeyman", cap = 150, fee = 500, min = 50, level = 10 },
        { name = "Expert", cap = 225, fee = 5000, min = 125, level = 20 } },
        recipes = { { s = 1, n = "A", src = "trainer", fee = 100, req = 120 }, { s = 2, n = "B", src = "trainer", fee = 200, req = 140 },
            { s = 3, n = "C", src = "trainer", fee = 300, req = 100 }, { s = 4, n = "D", src = "vendor", req = 1 } } }
    local g = B.ProfGoal("Leatherworking", pd, { skill = 130, max = 150 }, { s3 = "" }, 30)
    eq(g.label, "Expert Leatherworking and 1 recipe"); eq(g.recipes, 1, "A only: B needs 140, C is known, D is a vendor recipe")
    eq(g.cost, 5000 + 100, "rank fee + the trainer recipes up to skill 130")
    local g2 = B.ProfGoal("Leatherworking", pd, { skill = 145, max = 150 }, { s3 = "" }, 30)
    eq(g2.label, "Expert Leatherworking and 2 recipes"); eq(g2.cost, 5300)
    eq(B.ProfGoal("Leatherworking", pd, { skill = 60, max = 150 }, {}, 30).detail, "at skill 125", "the rank needs more skill first")
    eq(B.ProfGoal("Leatherworking", pd, { skill = 225, max = 225 }, { s1 = "", s2 = "", s3 = "" }, 30), nil, "nothing left")
    local r = B.RidingGoal(46, {}, false)
    eq(r.label, "Apprentice Riding at level 40"); eq(r.cost, 100 * G); eq(r.away, 0)
    local r2 = B.RidingGoal(46, { [33388] = true }, true)
    eq(r2.label, "Journeyman Riding at level 60"); eq(r2.cost, 900 * G, "Honored: 10% off"); eq(r2.away, 14)
    eq(B.RidingGoal(60, { [33388] = true, [33391] = true }, false), nil)
end

function T.test_quest_needs()
    local B = load()
    local needs = B.QuestNeeds({ { title = "Darkspear Islands Clash", objectives = { { text = "Tiger Fang: 3/5", have = 3, need = 5 }, { text = "Slay 10", have = 10, need = 10, done = true } } },
        { title = "Other", objectives = { { text = "2/4 Linen Cloth", have = 2, need = 4 } } } })
    eq(needs["tiger fang"].title, "Darkspear Islands Clash"); eq(needs["tiger fang"].more, 2)
    eq(needs["linen cloth"].more, 2, "retail-style text order")
    eq(needs["slay"], nil, "done objectives are not needs")
end

function T.test_cross_character_search()
    local B = load()
    local chars = {
        ["Torpor-Realm"] = { name = "Torpor", bags = { { 1, 5 }, { 2, 1 } }, bank = { { 1, 20 } } },
        ["Alt-Realm"] = { name = "Alt", bags = { { 1, 3 } }, bank = { { 3, 1 } } },
    }
    local names = { [1] = "Linen Cloth", [2] = "Hearthstone", [3] = "Wool Cloth" }
    local function nameOf(id) return names[id] end
    local all = B.Entries(chars, "all", "Torpor-Realm")
    eq(#all, 5)
    eq(#B.Entries(chars, "bags", "Torpor-Realm"), 2); eq(#B.Entries(chars, "bank", "Torpor-Realm"), 1)
    local rows = B.Search(all, "cloth", nameOf)
    eq(#rows, 3, "linen on Torpor (bags + bank together), linen on Alt, wool on Alt")
    eq(rows[1].name, "Linen Cloth"); eq(rows[1].char, "Alt"); eq(rows[1].n, 3)
    eq(rows[2].char, "Torpor"); eq(rows[2].n, 25, "bags and bank summed per character")
    eq(rows[3].name, "Wool Cloth")
    eq(#B.Search(all, "LINEN", nameOf), 2, "case-insensitive")
    eq(#B.Search(all, "", nameOf), 4, "empty query: everything, per item and character")
end

function T.test_filter_chips()
    local B = load()
    local facts = {
        [1] = { id = 1, cls = 7, price = 100, net = 90, reagent = true },                -- cloth: material, to sell, for my crafts
        [2] = { id = 2, cls = 4, boe = true, upgrade = true, vendorTotal = 20000 },     -- BoE upgrade
        [3] = { id = 3, cls = 0, food = true, kind = "notnow" },
        [4] = { id = 4, cls = 12, quest = true },
        [5] = { id = 5, cls = 15, wanted = true, onAuction = true, price = 20000, net = 19000 },
    }
    local function f(id) return facts[id] end
    local entries = { { id = 1, n = 200 }, { id = 2, n = 1 }, { id = 3, n = 4 }, { id = 4, n = 1 }, { id = 5, n = 1 } }
    local function ids(chips) local out = {}; for _, g in ipairs(B.Grid(entries, f, chips)) do for _, it in ipairs(g.items) do out[#out + 1] = it.id end end; table.sort(out); return table.concat(out, ",") end
    eq(ids({}), "1,2,3,4,5", "no chip: all")
    eq(ids({ upgrade = true }), "2"); eq(ids({ tosell = true }), "1,5"); eq(ids({ crafts = true }), "1"); eq(ids({ goals = true }), "5")
    eq(ids({ gear = true }), "2"); eq(ids({ boe = true }), "2"); eq(ids({ mats = true }), "1"); eq(ids({ quest = true }), "4")
    eq(ids({ food = true }), "3"); eq(ids({ auction = true }), "5")
    eq(ids({ over1g = true }), "1,2,5", "200 x 90c = 1g 80s; a 2g vendor item; a 2g auction")
    eq(ids({ food = true, quest = true }), "3,4", "chips add up (any of them)")
    local groups = B.Grid(entries, f, {})
    eq(groups[1].key, "quest", "grouped by what to do, in the to-do order"); eq(groups[1].label, "Quest items")
end

function T.test_page_builds_with_a_fake_client()
    local function newFrame()
        local fr = { text = "", scripts = {} }
        return setmetatable(fr, { __index = function(_, k)
            if k == "SetText" then return function(s, x) s.text = x end end
            if k == "GetText" then return function(s) return s.text end end
            if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
            if k == "IsVisible" or k == "IsShown" then return function() return true end end
            if k == "HasFocus" or k == "GetChecked" then return function() return false end end
            if k == "GetHeight" or k == "GetWidth" or k == "GetStringHeight" or k == "GetStringWidth" then return function() return 300 end end
            if k == "CreateFontString" or k == "CreateTexture" or k == "GetFontString" then return function() return newFrame() end end
            return function(s) return s end
        end })
    end
    Mock.reset()
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent = newFrame()
    _G.GetMoney = function() return 150 * G end
    _G.GetItemInfo = function(id) return "Item" .. id, nil, 1, 1, 1, nil, nil, nil, "", "i", 50, 7, 0, 0 end
    _G.TorporSimDB = { chars = { ["Torpor-Realm"] = { name = "Torpor", class = "shaman", money = 150 * G, bags = { { 1, 2 } } }, ["Alt-Realm"] = { name = "Alt", money = 5 * G, bags = { { 2, 1 } } } } }
    _G.TorporSimCharDB = { butler = { trainer = { at = 1, npc = "Farseer", zone = "Ironforge", sub = "The Forlorn Cavern", services = { { name = "Bolt", level = 60, cost = G } } } } }
    local ns = Mock.load("Diagnostics", "Json", "UI", "Panels", "Settings", "AH", "Market", "PriceRule", "AuctionTools", "Shop", "Sell", "Chars", "GuildData", "Crafts", "Transfer", "Butler")
    local B = ns.Butler
    local pg = assert(B.Build(newFrame()), "the page builds")
    pg:Refresh()
    local todo = pg.V.rows
    assert(#todo > 0, "the to-do list has rows")
    local found
    for _, r in ipairs(todo) do if r.text and r.text:find("Train 1 new spell") then found = r end end
    assert(found, "the jobs section offers the spell"); assert(found.text:find("The Forlorn Cavern in Ironforge"), found.text)
    pg:SetView("bags"); pg:Refresh()
    assert(pg.V.flow and pg.V.flow.cell, "the bag view is laid out by B.Flow")
    for _, pl in ipairs(pg.V.flow.places) do assert(pl.x + pl.w <= pg.V.flowW, "a group never overflows the width") end
    -- plan a move from the grid: the Send to... panel plans a job; the to-do of the source lists it
    _G.TorporSimDB.chars["Torpor-Realm"].realm, _G.TorporSimDB.chars["Alt-Realm"].realm = "Realm", "Realm"
    pg:Pick({ 1 })
    local X = ns.Transfer
    eq(#X.DB(), 0, "nothing planned before a destination is picked")
    pg:SetView("todo"); pg:Refresh()
    X.Plan(X.DB(), { item = 1, qty = 2, from = "Torpor-Realm", place = "bags", to = "Alt-Realm" }, {}, _G.TorporSimDB.chars)
    pg:Refresh()
    local mail
    for _, r in ipairs(pg.V.rows) do if r.text == "Mail to Alt: 2 items" then mail = r end end
    assert(mail, "the source's to-do lists the mail")
    eq(mail.sub, "at a mailbox"); X.atMail = true; pg:Refresh()
    for _, r in ipairs(pg.V.rows) do if r.text == "Mail to Alt: 2 items" then mail = r end end
    eq(mail.btn, "Prepare mail", "at the mailbox: the button")
    X.atMail = false
    pg:Pick(nil, true)
    pg:SetView("all"); pg:Refresh()
    local plain = pg.foot.text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    assert(plain:find("All characters: 155g", 1, true), plain)
    _G.CreateFrame = nil
end

function T.test_baganator_corner_widget()
    local B = load()
    local reg, refreshed
    _G.Baganator = { API = { RegisterCornerWidget = function(label, id, onUpdate, onInit, pos) reg = { label = label, id = id, up = onUpdate, init = onInit, pos = pos } end,
        RequestItemButtonsRefresh = function() refreshed = true end } }
    _G.C_Container = { GetContainerNumSlots = function(b) return b == 0 and 1 or 0 end, GetContainerNumFreeSlots = function() return 0 end,
        GetContainerItemInfo = function() return { itemID = 6, stackCount = 3 } end }
    _G.GetItemInfo = function(id) if id == 6 then return "Rat Tail", nil, 0, 1, 0, nil, nil, nil, "", "i6", 12, 15, 0, 0 end end
    assert(B.HookBaganator(), "registered through the public API")
    eq(reg.id, "torporsim_john"); eq(reg.pos.corner, "top_left"); assert(refreshed, "asks Baganator to redraw")
    eq(B.marks[6], "sell")
    local fs = { SetText = function(s, t) s.t = t end }
    eq(reg.up(fs, { itemID = 6 }), true); assert(fs.t:find("%$"), "the To sell mark")
    eq(reg.up(fs, { itemID = 99 }), false, "no mark")
    eq(B.HookBaganator(), false, "once")
    _G.Baganator, _G.C_Container = nil, nil
end

function T.test_bag_grid_sizes_verdicts_and_clicks()
    local B = load()
    -- the narrowest pane: window 760 - side 160 - 24 = 576; the grid list leaves 4 + 22 -> 550 px
    eq(B.CELL, 40, "bag-slot size icons"); eq(B.Cols(550), 12, "12 icons a row at the narrowest window")
    assert(12 * B.CELL + 11 * B.GAP <= 550, "the row fits")
    eq(B.Cols(1190), 27, "the widest window"); eq(B.Cols(10), 1, "never zero columns")
    -- group totals for the headers
    local facts = { [1] = { id = 1, price = 100, net = 90 }, [2] = { id = 2, price = 300, net = 280 }, [3] = { id = 3, kind = "kept" } }
    local g = B.Grid({ { id = 1, n = 10 }, { id = 2, n = 1 }, { id = 3, n = 2 } }, function(id) return facts[id] end, {})
    eq(g[1].key, "auction"); eq(#g[1].items, 2); eq(g[1].total, 900 + 280, "Auction 2 · about 11s 80c")
    eq(B.GroupHead(g[1], function(c) return c .. "c" end), "Auction 2 · ~ 1180c")
    eq(B.GroupHead({ label = "Keep", items = { 1 }, total = 0 }, function(c) return c .. "c" end), "Keep 1", "no value: no total")
    -- John's verdict and reason on hover
    local c = function(x) return x .. "c" end
    eq(B.Verdict({ wait = true, price = 70, net = 60, avg = 100, lowest = 70 }, c), "Wait: price is 30% below average")
    eq(B.Verdict({ price = 100, net = 90 }, c), "Auction: you get about 90c each")
    eq(B.Verdict({ vendorBetter = true, vendorTotal = 25, net = 10, price = 12 }, c), "Sell to a vendor: it pays 25c, the auction about 10c")
    eq(B.Verdict({ vendorBetter = true, vendorTotal = 25 }, c), "Sell to a vendor: 25c each")
    eq(B.Verdict({ kind = "kept", why = "Class reagent" }, c), "Keep: Class reagent")
    eq(B.Verdict({ upgrade = true, gain = 4.5 }, c), "Look at it: possible upgrade (+4.5)")
    eq(B.Verdict({ boe = true }, c), "Look at it: binds when equipped, no auction price yet")
    eq(B.Verdict({ questNeed = { title = "Clash", more = 2 } }, c), "Quest: Clash needs 2 more")
    eq(B.Verdict({}, c), "Nothing to do")
    -- where an item is (for "Send to..."): per character and place, most first
    local src = B.Sources({ { id = 1, n = 3, key = "A-R", char = "A", where = "bags" }, { id = 1, n = 20, key = "B-R", char = "B", where = "bank" },
        { id = 1, n = 2, key = "A-R", char = "A", where = "bags" }, { id = 2, n = 9, key = "A-R", char = "A", where = "bags" } }, 1)
    eq(#src, 2); eq(src[1].name, "B"); eq(src[1].place, "bank"); eq(src[1].n, 20); eq(src[2].n, 5)
    -- right-click: Sell at a merchant, Auction at the auction house, nothing elsewhere
    local sellF, aucF = { vendorBetter = true, vendorTotal = 25 }, { price = 100, net = 90 }
    eq(B.ClickAction(sellF, { merchant = true }), "vendor"); eq(B.ClickAction(sellF, { ah = true }), nil)
    eq(B.ClickAction(aucF, { ah = true }), "post"); eq(B.ClickAction(aucF, { merchant = true }), nil)
    eq(B.ClickAction({ kind = "kept" }, { merchant = true, ah = true }), nil, "kept items are never sold by a click")
end

-- the default window (840 x 580): pane 840 - 160 - 24 = 656 wide, 580 - (58 + 30 + 40 + 4) - (24 + 4) = 420 high; the grid sits under
-- the view row and two chip rows (84 px) and over the footer bar (30): 656 - 4 - 22 = 630 x 306
local GRID_W, GRID_H = 630, 306
local function groups(sizes)
    local out = {}
    for i, n in ipairs(sizes) do local g = { key = "g" .. i, label = "Group " .. i, items = {} }; for k = 1, n do g.items[k] = { id = k } end; out[i] = g end
    return out
end
function T.test_flow_layout_fits_34_items_without_scrolling()
    local B = load()
    local fl = B.Flow(groups({ 2, 8, 15, 3, 2, 4 }), GRID_W, GRID_H)
    eq(fl.fits, true, "34 items in six groups fit the default window"); eq(fl.cell, 40, "full size when it fits")
    local shelves = {}
    for _, p in ipairs(fl.places) do shelves[p.y] = (shelves[p.y] or 0) + 1; assert(p.x + p.w <= GRID_W, "inside the width") end
    local several = false
    for _, n in pairs(shelves) do if n > 1 then several = true end end
    assert(several, "small groups share a row")
    -- more items: the icons shrink 40 -> 34 -> 30 before anything scrolls
    local mid = B.Flow(groups({ 8, 16, 12, 6, 4, 8 }), GRID_W, GRID_H)
    eq(mid.cell, 34, "54 items: one step smaller"); eq(mid.fits, true)
    local more = B.Flow(groups({ 10, 20, 12, 6, 4, 8 }), GRID_W, GRID_H)
    eq(more.cell, 30, "60 items: the smallest"); eq(more.fits, true)
    local full = B.Flow(groups({ 40, 60, 50, 30, 20, 40 }), GRID_W, GRID_H)
    eq(full.cell, 30, "the smallest size"); eq(full.fits, false, "only now it scrolls"); assert(full.height > GRID_H)
    local closed = groups({ 50 }); closed[1].closed = true
    eq(B.Flow(closed, GRID_W, GRID_H).places[1].rows, 0, "a collapsed group is its header only")
end

function T.test_writs_today_shopping_group_and_job_cap()
    local B = load()
    local W = "Craftsman's Writs"
    local writs = { { id = 100, ask = 200 }, { id = 101, ask = 201 }, { id = 102, ask = 202 } }
    local lines = { { id = 100, need = 3, note = W }, { id = 200, need = 3, note = W }, { id = 101, need = 2, note = W }, { id = 201, need = 2, note = W },
        { id = 102, need = 1, note = W }, { id = 202, need = 1, note = W }, { id = 12190, need = 3 }, { id = 2589, need = 20 }, { id = 4, need = 1 } }
    local wl, other = B.SplitShopping(lines, writs)
    eq(#wl, 6, "the writ plan's lines (writs and what they ask for)"); eq(#other, 3)
    local price = { [100] = 1000, [200] = 500, [101] = 2000, [201] = 100, [102] = 9, [202] = 9, [12190] = 300, [2589] = 10 }
    local w = B.WritsToday(wl, writs, { [102] = true }, function(id) return price[id] end)
    eq(w.n, 2, "one per writ a day, 102 turned in today"); eq(w.cost, 1000 + 500 + 2000 + 100)
    local adv = { [12190] = { verdict = "wait" }, [2589] = { verdict = "buy" } }
    local sh = B.ShoppingSummary(other, function(l) return l.id == 4 and 0 or l.need end, function(id) return adv[id] end, function(id) return price[id] end)
    eq(sh.n, 2, "id 4 is had already"); eq(sh.cost, 900 + 200); eq(sh.wait, 1)
    local jobs = {}
    for i = 1, 20 do jobs[i] = { text = "job " .. i } end
    local capped = B.CapJobs(jobs, 15, false)
    eq(#capped, 16); eq(capped[16].more, 5); eq(capped[16].text, "Show 5 more")
    eq(#B.CapJobs(jobs, 15, true), 20); eq(#B.CapJobs({ jobs[1] }, 15, false), 1)
end

function T.test_open_path_counts_expensive_calls()
    local B, ns = load()
    local R, calls = ns.PriceRule, { advice = 0, flips = 0, suggest = 0 }
    local scanAt = 1
    ns.AH.Latest = function() return { at = scanAt, items = {} } end
    local adv, fl, sug = R.BuyAdvice, R.FlipsText, R.Suggest
    R.BuyAdvice = function(...) calls.advice = calls.advice + 1; return adv(...) end
    R.FlipsText = function(...) calls.flips = calls.flips + 1; return fl(...) end
    R.Suggest = function(...) calls.suggest = calls.suggest + 1; return sug(...) end
    _G.TorporSimCharDB = { shopping = { lines = { { id = 1, need = 2 }, { id = 2, need = 1 }, { id = 3, need = 4 } } } }
    _G.C_Container = { GetContainerNumSlots = function(b) return b == 0 and 2 or 0 end, GetContainerNumFreeSlots = function() return 0 end,
        GetContainerItemInfo = function(_, s) return { itemID = 10 + s, stackCount = 1 } end }
    local function open() B.ToDoData() end
    open()
    eq(calls.advice, 3, "advice once per shopping line"); eq(calls.flips, 1); eq(calls.suggest, 2, "one price per bag item")
    open(); open()
    eq(calls.advice, 3, "a second open reuses the scan's advice"); eq(calls.flips, 1); eq(calls.suggest, 2)
    scanAt = 2; open()
    eq(calls.advice, 6, "a new scan: computed again, once"); eq(calls.flips, 2); eq(calls.suggest, 4)
    R.BuyAdvice, R.FlipsText, R.Suggest = adv, fl, sug
    _G.C_Container = nil
end

function T.test_bank_icon_without_the_item_cache()
    local B, ns = load()
    _G.GetItemInfo = function() return nil end -- not in the client's cache (the bank was not opened this session)
    _G.C_Item = { GetItemIconByID = function(id) return id == 7 and "icon7" or nil end, RequestLoadItemDataByID = function(id) B.requested = id end }
    local f = B.Facts(7, B.Context())
    eq(f.icon, "icon7", "GetItemIconByID needs no cache")
    _G.C_Item = nil
end

return T
