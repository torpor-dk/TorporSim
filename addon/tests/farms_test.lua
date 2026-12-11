-- Farms.lua (Market > Farm): search across item, zone and mob; per-kill value and gold per hour; By Zone; level suggestions and top
-- farms; the spots behind Map / Mark all / Add to plan. No client: the pure rules only.
local dir = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local DATA = {
    items = { [2589] = "Linen Cloth", [2592] = "Wool Cloth", [2770] = "Copper Ore", [4306] = "Silk Cloth", [818] = "Tigerseye" },
    counts = { items = 5, spots = 300 },
    rows = {
        { "o", "Copper Ore", "Elwynn Forest", 1, 1, 120, { { 2770, 100, 1.8 } }, "40.1,50.2;60,70" },
        { "m", "Defias Bandit", "Westfall", 15, 16, 40, { { 2589, 25, 1, 40 }, { 818, 8, 1 } }, "50,40;55,45" },
        { "m", "Kobold Miner", "Elwynn Forest", 7, 8, 30, { { 2589, 20, 1 } }, "60,60" },
        { "m", "Shadowhide Gnoll", "Redridge Mountains", 20, 22, 50, { { 2592, 20, 1 }, { 4306, 5, 1 } }, "" },
        { "d", "Trash", "Zul'Farrak", 44, 54, 0, { { 4306, 2, 1 } }, "" },
    },
}
local PRICES = { [2589] = 100, [2592] = 400, [2770] = 50, [4306] = 1000, [818] = 2000 }
local function price(id) return PRICES[id] end

local function load()
    _G.TorporSim = nil
    local placed, plan = {}, {}
    _G.TorporSimDB = nil
    local subs = {}
    _G.TorporSim = {
        On = function(ev, fn) subs[ev] = subs[ev] or {}; table.insert(subs[ev], fn) end, subs = subs,
        GD = { Data = function() return { farms = DATA } end },
        Marks = { Set = function(p) placed[#placed + 1] = p; return #p end },
        Way = { PlanStart = function(title, pins) plan[#plan + 1] = { title = title, pins = pins }; return #pins end },
    }
    assert(loadfile(dir .. "/../TorporSim/Farms.lua"))("TorporSim", _G.TorporSim)
    return _G.TorporSim.Farms, placed, plan
end

function T.test_search_item_zone_mob()
    local F = load()
    local r = F.Search(F.Data(), "linen")
    eq(#r, 2, "linen: two droppers"); eq(r[1].drop[1], 2589); eq(r[2].drop[1], 2589)
    r = F.Search(F.Data(), "  ELWYNN ")
    eq(#r, 2, "a zone keeps every drop of its rows")
    r = F.Search(F.Data(), "defias")
    eq(#r, 2, "a mob: both of its drops"); eq(r[2].drop[1], 818)
    eq(#F.Search(F.Data(), "zul'farrak"), 1, "a dungeon by name")
    eq(#F.Search(F.Data(), ""), 0, "empty search: the empty state")
    eq(#F.Search(nil, "x"), 0, "no guild data")
end

function T.test_per_kill_and_gold_per_hour()
    local F = load()
    eq(F.PerKill({ 2589, 25, 1 }, 100), 25, "25% x 1 x 1s")
    eq(F.PerKill({ 2770, 100, 1.8 }, 50), 90, "a node: 1.8 ore")
    eq(F.PerKill({ 2589, 25, 1 }, nil), nil, "no price, no value")
    local res = F.Rank(F.Search(F.Data(), "defias"), price, 16)
    eq(res[1].drop[1], 818, "best per kill first: 8% x 20s = 160c"); eq(res[1].value, 160)
    eq(res[2].value, 25)
    eq(res[1].gph, 160 * 70, "mob level 16 (middle 15.5 -> 16) at level 16: 70 kills/hour")
    eq(F.PerHour(DATA.rows[1], 90, 10), 90 * 15, "ore: 15 nodes an hour")
    eq(F.PerHour(DATA.rows[5], 20, 50), nil, "no dungeon rate per kill")
    eq(F.KillsPerHour(-10), 110); eq(F.KillsPerHour(5), 55)
    eq(F.DropText({ 2589, 25, 1, 40 }, "m"), "25%"); eq(F.DropText({ 2589, 20, 1 }, "m"), "~20%"); eq(F.DropText({ 2770, 100, 1.8 }, "o"), "100% x1.8")
    eq(F.DropText({ 4306, 2.5, 1 }, "d"), "2.5%")
end

function T.test_by_zone_groups()
    local F = load()
    local g = F.ByZone(F.Rank(F.Search(F.Data(), "cloth"), price, 15))
    local heads = {}
    for _, e in ipairs(g) do if e.head then heads[#heads + 1] = e.head .. "=" .. e.n end end
    eq(table.concat(heads, ","), "Redridge Mountains=2,Westfall=1,Elwynn Forest=1,Zul'Farrak=1", "zones in best-value order (ties by source name)")
end

-- sections: what shows depends on the level and the gathering skills
local SEC = {
    items = { [2447] = "Peacebloom", [3355] = "Wild Steelbloom", [4234] = "Heavy Leather", [9640] = "Vice Grips", [8146] = "Wicked Claw", [2589] = "Linen Cloth" },
    rows = {
        { "h", "Peacebloom", "Badlands", 1, 1, 30, { { 2447, 100, 1.5 } }, "10,10;20,20" },
        { "h", "Wild Steelbloom", "Badlands", 115, 115, 24, { { 3355, 100, 1.5 } }, "30,30" },
        { "h", "Peacebloom", "Elwynn Forest", 1, 1, 12, { { 2447, 100, 1.5 } }, "40,40" },
        { "s", "Coyote", "Badlands", 35, 36, 20, { { 4234, 100, 1 } }, "50,50" },
        { "m", "Defias Bandit", "Westfall", 15, 16, 40, { { 2589, 25, 1, 40 } }, "50,40" },
        { "d", "Antu'sul", "Zul'Farrak", 44, 54, 0, { { 9640, 12.5, 1 } }, "" },
        { "d", "Trash", "Zul'Farrak", 44, 54, 0, { { 8146, 0.4, 1 } }, "" },
        { "d", "Boss", "Deadmines", 18, 23, 0, { { 9640, 10, 1 } }, "" },
    },
}
local SP = { [2447] = 100, [3355] = 300, [4234] = 500, [9640] = 50000, [8146] = 2000, [2589] = 100 }
local function sp(id) return SP[id] end
local function ids(cards) local t = {}; for _, c in ipairs(cards) do t[#t + 1] = c.name end return table.concat(t, ",") end
function T.test_sections_by_level_and_skill()
    local F = load()
    -- level 16, Herbalism 100 only: Badlands herbs (Peacebloom; Steelbloom needs 115; Elwynn has 12 < 20 points), no skinning, Defias
    local s = F.Sections(SEC, { level = 16, skills = { herbalism = 100 }, price = sp })
    eq(s[1].id, "gather"); eq(ids(s[1].cards), "Badlands"); eq(s[1].cards[1].what, "Herbalism")
    eq(s[1].cards[1].perUnit, 150 * 30 / 30, "only what the skill gathers counts"); eq(s[1].cards[1].gph, 150 * 20)
    eq(s[1].sub, "Herbalism 100: herbs and ore by zone, skinnable mobs in your level range")
    eq(ids(s[2].cards), "Defias Bandit"); eq(s[2].sub, "You are level 16: normal mobs from level 8 to 17")
    eq(#s[3].cards, 0, "no dungeon has 16 in its recommended range"); eq(#s[4].cards, 0, "nothing soloable at 16")
    -- level 40 with Skinning 225: the Coyotes (35-36, skill 180) join, Herbalism 150 adds Steelbloom to Badlands
    s = F.Sections(SEC, { level = 40, skills = { herbalism = 150, skinning = 225 }, price = sp })
    eq(ids(s[1].cards), "Coyote,Badlands", "skinning 500c x 90/h beats herbs")
    assert(math.abs(s[1].cards[2].perUnit - (150 * 30 + 450 * 24) / 54) < 1e-6, "spawn-weighted node value"); eq(s[1].cards[1].perHour, 90)
    eq(#s[2].cards, 0, "Defias (15-16) is under the window")
    eq(F.Sections(SEC, { level = 40, skills = { skinning = 175 }, price = sp })[1].cards[1], nil, "skinning 175 < 180")
    -- level 46: Zul'Farrak (44-54) as a group dungeon, "reported"; Deadmines (top 23) soloable from 38
    s = F.Sections(SEC, { level = 46, skills = {}, price = sp })
    eq(ids(s[3].cards), "Zul'Farrak"); eq(s[3].cards[1].tag, "reported"); eq(s[3].cards[1].gph, 200000, "15-25g: 20g/h")
    eq(ids(s[4].cards), "Deadmines"); eq(s[4].cards[1].tag, "AH prices", "every value from our prices")
    eq(s[4].cards[1].gph, (5000 + 30 * F.CoinPerKill(20)) * 2, "boss 10% x 5g + 30 trash coin, twice an hour")
    eq(s[1].sub, "No gathering profession found: Herbalism, Mining or Skinning show their farms here")
end

function T.test_top_eight_and_show_more()
    local F = load()
    local cards = {}
    for i = 1, 11 do cards[i] = { name = "c" .. i, gph = 100 - i } end
    local shown, more = F.Cut(cards)
    eq(#shown, 8); eq(more, 3); eq(shown[8].name, "c8")
    shown, more = F.Cut(cards, true); eq(#shown, 11); eq(more, 0)
    shown, more = F.Cut({ cards[1] }); eq(#shown, 1); eq(more, 0)
    eq(F.Cols(300), 2); eq(F.Cols(700), 3); eq(F.Cols(2000), 4)
end

function T.test_card_buttons_only_with_spots()
    local F = load()
    local res = F.Rank(F.Search(F.Data(), "silk"), price, 20)
    local byKind = {}
    for _, e in ipairs(res) do byKind[e.row[1]] = F.EntryCard(e, DATA.items) end
    eq(F.HasSpots(byKind.d), false, "dungeon: no spots"); eq(F.HasSpots(byKind.m), false, "a mob row without spots")
    local c = F.EntryCard(F.Search(F.Data(), "defias")[1], DATA.items)
    eq(F.HasSpots(c), true); eq(#c.spots, 2)
    local s = F.Sections(SEC, { level = 46, skills = {}, price = sp })
    eq(F.HasSpots(s[3].cards[1]), false, "dungeon cards have no spots")
end
function T.test_level_window()
    local F = load()
    assert(F.InWindow(16, DATA.rows[2]), "15-16 at 16")
    assert(not F.InWindow(16, DATA.rows[4]), "20-22 is over +1")
    assert(F.InWindow(21, DATA.rows[4]))
    assert(F.InWindow(5, DATA.rows[1]), "copper (skill 1) is for level 0+")
    eq(F.LevelText(DATA.rows[1]), "skill 1"); eq(F.LevelText(DATA.rows[2]), "15-16")
end

function T.test_map_mark_all_and_plan()
    local F, placed, plan = load()
    F.Mark(DATA.rows[2])
    eq(#placed[1], 2); eq(placed[1][1].zone, "Westfall"); eq(placed[1][1].x, 50); eq(placed[1][2].y, 45)
    F.MarkAll(F.Search(F.Data(), "elwynn"))
    eq(#placed[2], 3, "every spot of the shown rows, once per row")
    F.Plan(DATA.rows[1])
    eq(plan[1].title, "Farm: Copper Ore node"); eq(#plan[1].pins, 1); eq(plan[1].pins[1].x, 40.1); eq(plan[1].pins[1].zone, "Elwynn Forest")
    eq(#F.PlanPins(DATA.rows[4]), 0, "no spots, no plan")
end

-- the page with fake frames: the empty state (chips, top farms), then a search (rows, By Zone heads)
local function newFrame()
    local f = { text = "", shown = false, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "SetShown" then return function(s, v) s.shown = v and true or false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        return function(s) return s end
    end })
end
function T.test_page_builds_sections_and_search()
    local F = load()
    local ns = _G.TorporSim
    local made = {}
    local function mk() local f = newFrame(); made[#made + 1] = f; return f end
    _G.CreateFrame = function() return mk() end
    _G.UnitLevel = function() return 46 end
    ns.GD.Data = function() return { farms = SEC } end
    ns.Theme = { C = {}, Text = mk, Fill = mk, Panel = mk, Heading = mk,
        Section = function() local h = mk(); h.isHead = true; h.line = mk(); return h end,
        Icon = function() local i = mk(); i.SetItem = function(self, t) self.item = t end; return i end,
        Bar = function() local b = mk(); b.Set = function(self, h, t) self.frac = (t or 0) > 0 and h / t or 0 end; return b end,
        Button = function(_, label, _, fn) local b = mk(); b.text = label or ""; b.scripts.OnClick = fn; return b end }
    local rendered = {}
    ns.Panels = { NewList = function(_, _, _, _, makeRow, render) local l = {}
        function l.fill() return l end
        function l.show() end
        function l.update(n) rendered = {}; for i = 1, n do local r = makeRow(newFrame()); render(r, i); rendered[i] = r end end
        return l end }
    ns.Market = { PriceAt = function(id) return SP[id] end, Coin = function(c) return tostring(c) .. "c" end }
    local f = F.Build(newFrame())
    f.Refresh()
    local cards, heads = {}, {}
    for _, x in ipairs(made) do
        if rawget(x, "card") and x.shown then cards[#cards + 1] = x end
        if rawget(x, "isHead") and x.shown then heads[#heads + 1] = x.text end
    end
    eq(table.concat(heads, ","), "Your top farms · after your auction scan,Gathering,Open-world mob farms,Group dungeons,Dungeon farms (solo),Craft to sell")
    eq(#cards, 2, "Zul'Farrak (group) and Deadmines (solo) at 46")
    for _, c in ipairs(cards) do
        eq(c.map.shown, false, c.card.name .. ": no spots, no Map"); eq(c.plan.shown, false)
        eq(c.tag.text, c.card.tag); assert(c.bar.frac == 1, "the best of its section fills the bar")
    end
    -- a search: cards with Map / + Plan where the row has spots; the List toggle shows the table
    local box
    for _, x in ipairs(made) do if x.scripts.OnTextChanged then box = x end end
    box.text = "badlands"; box.scripts.OnTextChanged(box)
    cards = {}
    for _, x in ipairs(made) do if rawget(x, "card") and x.shown then cards[#cards + 1] = x end end
    eq(#cards, 3, "Peacebloom, Steelbloom, Coyote")
    for _, c in ipairs(cards) do eq(c.map.shown, true); eq(c.plan.shown, true) end
    for _, x in ipairs(made) do if x.text == "List" and x.scripts.OnClick then x.scripts.OnClick(x) end end
    eq(#rendered, 3, "the table: three rows")
    _G.CreateFrame, _G.UnitLevel = nil, nil
end

-- values: the better of the AH net (cut + deposit) and the vendor; greys / BoP vendor; thin: vendor; no AH data: the site's estimate
local ITEMS = { -- id = {quality, bop, vendor, gear, ah, robust, thin, est}
    [1] = { 1, false, 90, false, 100 },          -- AH 100 -> 95 net < vendor 90? no: 95 > 90 -> AH
    [2] = { 1, false, 98, false, 100 },          -- 95 < 98 -> vendor
    [3] = { 0, false, 5, false, 500 },           -- grey: vendor
    [4] = { 2, true, 40, true, 9000 },           -- BoP: vendor
    [5] = { 2, false, 300, true, nil, 5000, true }, -- thin BoE green: vendor
    [6] = { 1, false, nil, false, nil, nil, nil, 1000 }, -- no AH data: the site estimate
    [7] = { 2, false, nil, true, nil, 4000, true }, -- thin, no vendor: x sell-through
}
local function src(dep)
    return { info = function(id) local t = ITEMS[id]; if not t then return nil end return t[1], t[2], t[3], t[4] end,
        ah = function(id) return ITEMS[id] and ITEMS[id][5] end, robust = function(id) local t = ITEMS[id]; return t and t[6], t and t[7] end,
        est = function(id) return ITEMS[id] and ITEMS[id][8] end, deposit = function() return dep or 0 end }
end
function T.test_value_best_of_ah_net_and_vendor()
    local F = load()
    local v = F.Valuer({ src = src() })
    local p, s = v(1); eq(p, 95); eq(s, "ah", "AH 100 - 5% = 95 beats vendor 90")
    p, s = v(2); eq(p, 98); eq(s, "vendor", "vendor 98 beats the AH net 95")
    p, s = v(3); eq(p, 5); eq(s, "vendor", "grey")
    p, s = v(4); eq(p, 40); eq(s, "vendor", "bind on pickup")
    p, s = v(5); eq(p, 300); eq(s, "vendor", "thin market: the vendor price, the AH one is not counted")
    p, s = v(6); eq(p, 950); eq(s, "est", "no AH data of ours: the site's estimate, marked")
    p, s = v(7); eq(p, 4000 * 0.95 * 0.5); eq(s, "ah", "thin, no vendor price: the AH net x sell-through")
    p = F.Valuer({ src = src(10) })(2); eq(p, 98, "the deposit lowers the AH net further")
    p, s = F.Valuer({ src = src(), key = "Neutral" })(1); eq(p, 90); eq(s, "vendor", "Blackwater's 15% cut: 85 < 90")
    -- the Value dropdown
    p, s = F.Valuer({ src = src(), mode = "ah" })(2); eq(p, 95); eq(s, "ah", "AH only")
    p, s = F.Valuer({ src = src(), mode = "vendor" })(1); eq(p, 90); eq(s, "vendor", "vendor only")
    eq(F.Valuer({ src = src(), mode = "vendor" })(6), nil, "vendor only: no vendor price, worth nothing")
    p = F.Valuer({ src = src(), mode = "ah" })(5); eq(p, 5000 * 0.95 * 0.5, "AH only on a thin market: discounted, not the vendor")
end

function T.test_gold_per_hour_ah_prices_vs_estimate()
    local F = load()
    local data = { items = {}, rows = { { "m", "Bandit", "Westfall", 15, 16, 40, { { 1, 50, 1, 40 } }, "50,40" }, { "m", "Thug", "Westfall", 15, 16, 40, { { 6, 50, 1 } }, "50,41" } } }
    local cards = F.MobCards(data, { level = 16, price = F.Valuer({ src = src() }) })
    local by = {}
    for _, c in ipairs(cards) do by[c.name] = c end
    eq(by.Bandit.gph, 0.5 * 95 * 70, "our AH net x 50% x 70 kills"); eq(by.Bandit.tag, "AH prices")
    eq(by.Thug.gph, 0.5 * 950 * 70); eq(by.Thug.tag, "estimate", "the site's estimate")
    eq(cards[1].name, "Thug", "ranked by the values")
    eq(F.ChipText(by.Bandit.items[1]), "AH 95"); eq(F.ChipText(by.Thug.items[1]), "~ 950")
    eq(F.ChipText({ unit = 85, src = "vendor" }), "Vendor 85")
    eq(F.SplitText({ ah = 1400, vendor = 800 }), "(AH 1400 · vendor 800)"); eq(F.SplitText({ ah = 5 }), "")
end

function T.test_recompute_after_scan_event()
    local F = load()
    local ns = _G.TorporSim
    local n = 0
    F.page = { IsVisible = function() return true end, Refresh = function() n = n + 1 end }
    _G.TorporSimDB = { farmLoot = { Bandit = { k = 25, c = 0, i = { [1] = 25 } }, Thug = { k = 25, c = 0, i = { [2] = 25 } } } }
    ns.AH = { Latest = function() return { at = 100 } end }
    local price = 100
    F.Sources = function() return { info = function() return 1, false, nil, false end, ah = function(id) return id == 1 and price or 50 end,
        robust = function() end, est = function() end, deposit = function() return 0 end } end
    for _, fn in ipairs(ns.subs.MARKET) do fn() end
    eq(n, 1, "the shown page refreshed after the scan")
    eq(_G.TorporSimDB.farmRank.cur[1], "Bandit")
    price = 10
    ns.AH.Latest = function() return { at = 200 } end
    for _, fn in ipairs(ns.subs.MARKET) do fn() end
    eq(n, 2); eq(_G.TorporSimDB.farmRank.cur[1], "Thug", "re-ranked with the new prices")
    eq(_G.TorporSimDB.farmRank.prev[1], "Bandit", "the previous scan's order kept for the chips")
end

function T.test_header_icons_and_generic_drops()
    local F = load()
    local rows = {}
    for i = 1, 30 do rows[i] = { "m", "Mob" .. i, "Z", 10, 11, 10, { { 2589, 20, 1 } }, "" } end -- Linen from 30 mobs: generic
    local data = { rows = rows, dicons = { Deadmines = "achievement_boss_edwinvancleef" } }
    assert(F.Generic(data)[2589], "an item 30 mob rows drop is generic")
    local top = F.TopItems({ { id = 2589, value = 50 }, { id = 818, value = 40 }, { id = 2592, value = 5 } }, F.Generic(data), 4)
    eq(top[1].id, 2589, "a generic drop stays when it is the most valuable"); eq(#top, 3)
    top = F.TopItems({ { id = 818, value = 40 }, { id = 2589, value = 30 }, { id = 2592, value = 5 } }, F.Generic(data), 4)
    eq(top[1].id, 818); eq(top[2].id, 2592, "the generic drop is skipped when it is not the top")
    local h = F.HeaderIcon({ kind = "mob", icon = "ability_hunter_pet_wolf", items = { { id = 2589 } } }, data)
    eq(h.tex, "Interface\\Icons\\ability_hunter_pet_wolf", "the creature family / type icon")
    h = F.HeaderIcon({ kind = "mob", items = { { id = 2589 }, { id = 818 } } }, data)
    eq(h.item, 818, "no type icon: the most valuable non-generic item")
    h = F.HeaderIcon({ kind = "gather", gather = "h", items = { { id = 2447 } } }, data)
    eq(h.item, 2447); eq(h.badge, "Interface\\Icons\\Trade_Herbalism", "the profession badge")
    eq(F.HeaderIcon({ kind = "skin", gather = "s", items = { { id = 4234 } } }, data).badge, "Interface\\Icons\\INV_Misc_Pelt_Wolf_01")
    h = F.HeaderIcon({ kind = "dungeon", name = "Deadmines" }, data, function() return "art.blp", "screen", 2 end)
    eq(h.tex, "art.blp", "the Journal art"); eq(h.coords[1], 0.25, "cropped to a square"); eq(h.coords[2], 0.75)
    h = F.HeaderIcon({ kind = "dungeon", name = "Deadmines" }, data, function() return nil end)
    eq(h.tex, "Interface\\Icons\\achievement_boss_edwinvancleef", "no art: the boss icon")
end

function T.test_card_layout_narrowest_width_no_overlap()
    local F = load()
    for _, cw in ipairs({ F.MIN_CARD, 180, 260, 400 }) do
        local b = F.CardLayout(cw)
        local boxes = { b.icon, b.name, b.sub, b.gph, b.bar, b.detail, b.tag, b.map, b.plan }
        for _, c in ipairs(b.chips) do boxes[#boxes + 1] = c.icon; boxes[#boxes + 1] = c.label end
        for i, x in ipairs(boxes) do
            assert(x[1] >= 0 and x[1] + x[3] <= cw and x[2] >= 0 and x[2] + x[4] <= F.CARD_H and x[3] > 0, cw .. ": box " .. i .. " outside the card")
            for j = i + 1, #boxes do
                local y = boxes[j]
                local apart = x[1] + x[3] <= y[1] or y[1] + y[3] <= x[1] or x[2] + x[4] <= y[2] or y[2] + y[4] <= x[2]
                assert(apart, cw .. ": boxes " .. i .. " and " .. j .. " overlap")
            end
        end
        assert(b.name[3] >= 80, "the name keeps room for two lines")
    end
    eq(#F.CardLayout(F.MIN_CARD).chips, 2); eq(#F.CardLayout(400).chips, 4)
end

-- your own loot: each corpse once, skinning apart, per kill maths, the 20-kill switch, rank movement
local G1, G2 = "Creature-0-1-2-3-116-0001", "Creature-0-1-2-3-116-0002"
function T.test_loot_dedupe_by_guid()
    local F = load()
    eq(F.NpcOf(G1), 116); eq(F.NpcOf("Player-1-0002"), nil)
    local db, seen, names = {}, {}, { [116] = "Defias Bandit" }
    local w1 = { { money = true, sources = { { guid = G1, qty = 120 } } }, { id = 2589, qty = 2, sources = { { guid = G1, qty = 2 } } } }
    eq(F.RecordLoot(db, seen, w1, "kill", names), 1)
    eq(F.RecordLoot(db, seen, w1, "kill", names), 0, "LOOT_READY + LOOT_OPENED, or a reopened corpse: counted once")
    -- area loot: two corpses in one window
    local w2 = { { id = 2589, qty = 3, sources = { { guid = G1, qty = 1 }, { guid = G2, qty = 2 } } } }
    eq(F.RecordLoot(db, seen, w2, "kill", names), 1, "only the new corpse")
    local r = db["Defias Bandit"]
    eq(r.k, 2); eq(r.c, 120); eq(r.i[2589], 4, "2 + the new corpse's 2")
    eq(F.RecordLoot(db, seen, { { id = 4234, qty = 1, sources = { { guid = G1, qty = 1 } } } }, "skin", names), 1, "skinning the same corpse: its own source")
    eq(r.sk.k, 1); eq(r.sk.i[4234], 1); eq(r.k, 2)
    eq(F.RecordLoot(db, seen, { { id = 1, qty = 1, sources = { { guid = "Creature-0-1-2-3-999-1", qty = 1 } } } }, "kill", names), 0, "a mob outside the pack")
end

function T.test_own_per_kill_and_twenty_kill_switch()
    local F = load()
    local price = function(id) return ({ [2589] = 100, [818] = 2000 })[id], "ah" end
    local v, parts, split = F.OwnValue({ k = 4, c = 400, i = { [2589] = 8, [818] = 1 } }, price)
    eq(v, (400 + 8 * 100 + 2000) / 4, "(coin + items x value) / kills"); eq(split.coin, 100); eq(#parts, 2)
    local data = { items = {}, rows = { { "m", "Defias Bandit", "Westfall", 15, 16, 40, { { 2589, 25, 1 } }, "50,40" } } }
    _G.TorporSimDB = { farmLoot = { ["Defias Bandit"] = { k = 19, c = 0, i = { [818] = 19 } } } }
    local ctx = { level = 16, price = price, own = function(n, sk) return F.OwnFor(n, price, sk) end }
    local c = F.MobCards(data, ctx)[1]
    eq(c.perUnit, 25, "19 kills: still the estimate (25% x 1s)"); assert(not c.ownKills)
    eq(F.OwnRanking(F.Own(), price)[1].learning, true, "under 20: learning")
    _G.TorporSimDB.farmLoot["Defias Bandit"] = { k = 23, c = 230, i = { [818] = 23 } }
    c = F.MobCards(data, ctx)[1]
    eq(c.perUnit, 2010, "23 kills: your own drops"); eq(c.tag, "your data, 23 kills"); eq(c.ownKills, 23)
end

function T.test_rank_movement_after_price_change()
    local F = load()
    _G.TorporSimDB = { farmLoot = { A = { k = 20, c = 0, i = { [1] = 20 } }, B = { k = 20, c = 0, i = { [2] = 20 } }, C = { k = 20, c = 0, i = { [3] = 20 } },
        L = { k = 3, c = 900, i = {} } } }
    local P = { 300, 200, 100 }
    local price = function(id) return P[id], "ah" end
    local l, moved = F.Rerank(price, 1)
    eq(l[1].name, "A"); eq(l[4].name, "L", "learning mobs after the 20-kill ones"); assert(not moved, "no previous scan")
    P = { 100, 200, 300 }
    l, moved = F.Rerank(price, 2)
    assert(moved); eq(l[1].name, "C"); eq(l[1].move, 2, "+2"); eq(l[3].name, "A"); eq(l[3].move, -2); eq(l[2].move, 0)
    l = F.Rerank(price, 2)
    eq(l[1].move, 2, "the same scan again: still against the previous scan")
end

-- the post-scan popup: the title on a #1 change, the footer sentence, never in combat or instances, the setting
function T.test_popup_title_footer_and_when()
    local F = load()
    local list = { { name = "Bandit", perKill = 750, kills = 30 }, { name = "Thug", perKill = 652, kills = 25 } }
    eq(F.PopupTitle(list, "Thug"), "New top farm · after your auction scan", "#1 changed")
    eq(F.PopupTitle(list, "Bandit"), "Your top farms · after your auction scan")
    eq(F.PopupTitle(list, nil), "Your top farms · after your auction scan", "the first scan")
    eq(F.Footer(list, "Thug"), "Bandit is your best farm now: 750 a kill, 15% more than Thug.", "750 / 652 = +15%")
    eq(F.Footer(list, "Bandit"), "Bandit stays your best farm: 750 a kill, 15% more than Thug.")
    eq(F.Footer({ list[1] }, nil), "Bandit is your best farm now: 750 a kill.")
    eq(F.CanPopup({}), true)
    eq(F.CanPopup({ combat = true }), false, "never in combat"); eq(F.CanPopup({ instance = true }), false, "never in instances")
    eq(F.CanPopup({ setting = false }), false, "Show top farms after a scan: off")
    -- with a client: in combat it does not show
    _G.CreateFrame = function() error("no frame may be made in combat") end
    _G.InCombatLockdown = function() return true end
    _G.TorporSim.Theme = {}
    eq(F.ShowPopup(list, "Thug"), false)
    _G.CreateFrame, _G.InCombatLockdown = nil, nil
end

-- farm lines on mob tooltips
local function plain(t) return (t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local TIPROW = { "m", "Great Goretusk", "Redridge Mountains", 16, 18, 40, { { 723, 50, 1 }, { 2589, 20, 1 } }, "30,40" }
local function tipCtx(F, own, rank)
    return { own = own, row = TIPROW, rank = rank, price = function(id) return ({ [723] = 60, [2589] = 100, [4304] = 500 })[id], "ah" end,
        quality = function(id) return ({ [5000] = 2, [5001] = 3 })[id] or 1 end, itemName = function(id) return ({ [723] = "Goretusk Liver", [4304] = "Thick Leather" })[id] end }
end
function T.test_tooltip_learning_learned_and_no_data()
    local F = load()
    local l = F.MobTipLines(tipCtx(F, nil))
    eq(#l, 2); eq(plain(l[1]), "Kills: 0/20"); assert(l[1]:find("|cffD92B2B", 1, true), "red while learning")
    eq(plain(l[2]), "Per kill: ~50 · Top: Goretusk Liver 50%", "the pack's drops: 50% x 60c + 20% x 1s")
    l = F.MobTipLines(tipCtx(F, { k = 7, c = 0, i = { [5000] = 1 } }))
    eq(plain(l[2]), "Greens: ~1 in 7 kills")
    l = F.MobTipLines(tipCtx(F, { k = 23, c = 230, i = { [4304] = 6, [5000] = 1, [5001] = 1 } }, 3))
    eq(plain(l[1]), "Kills: 23 · your data"); assert(not l[1]:find("|cffD92B2B", 1, true))
    eq(plain(l[2]), "Greens: 1 in 23 kills  Blues: 1 in 23")
    eq(plain(l[3]), "Per kill: " .. F.Gold((230 + 6 * 500) / 23) .. " · Top: Thick Leather 26%", "your loot from 20 kills")
    eq(plain(l[4]), "#3 of your top farms"); eq(#l, 4, "at most 4 lines")
    local c = tipCtx(F, nil); c.row = nil
    eq(#F.MobTipLines(c), 0, "no data: no lines")
end

function T.test_tooltip_skips_players_and_hooks_without_replacing()
    local F = load()
    local G = "Creature-0-1-2-3-157-0001"
    _G.TorporSimGuildData = { farms = { npcs = { [157] = "Great Goretusk" }, rows = { TIPROW }, items = {} } }
    _G.UnitIsPlayer = function(u) return u == "player2" end
    _G.UnitPlayerControlled = function(u) return u == "pet" end
    _G.UnitGUID = function(u) return u == "mob" and G or "Player-1-0002" end
    _G.UnitReaction = function() return 2 end
    eq(F.UnitTipLines("player2"), nil, "a player: no lines"); eq(F.UnitTipLines("pet"), nil, "a pet: no lines")
    local l = F.UnitTipLines("mob")
    eq(plain(l[1]), "Kills: 0/20")
    assert(F.UnitTipLines("mob") == l, "cached per npc")
    _G.UnitReaction = function() return 5 end; F.ClearTipCache()
    eq(F.UnitTipLines("mob"), nil, "a friendly NPC: no lines")
    -- hooks: the post-call, else HookScript; GameTooltip's functions stay the same
    local setUnit, addLine = function() end, function() end
    local hooked = {}
    _G.GameTooltip = { SetUnit = setUnit, AddLine = addLine, HookScript = function(_, ev, fn) hooked[ev] = fn end }
    F.hooked = nil
    eq(F.HookTips(), "script"); assert(hooked.OnTooltipSetUnit, "OnTooltipSetUnit hooked")
    assert(_G.GameTooltip.SetUnit == setUnit and _G.GameTooltip.AddLine == addLine, "no tooltip function replaced")
    local post
    _G.TooltipDataProcessor = { AddTooltipPostCall = function(kind, fn) post = { kind, fn } end }
    _G.Enum = { TooltipDataType = { Unit = 2 } }
    F.hooked = nil
    eq(F.HookTips(), "post"); eq(post[1], 2)
    _G.TorporSimGuildData, _G.UnitIsPlayer, _G.UnitPlayerControlled, _G.UnitGUID, _G.UnitReaction, _G.GameTooltip, _G.TooltipDataProcessor, _G.Enum = nil
end

return T
