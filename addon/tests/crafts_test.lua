-- Crafts.lua: legacy talent effects, skill-up colour and chance, profit after the AH cut, price sources, the Crafts list filters,
-- where-to-learn order, the cheapest levelling route (training rows, gaps) and the shopping list; both pages build and fill.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function near(a, b, what) assert(math.abs(a - b) < 1e-9, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function load() Mock.reset(); return Mock.load("Crafts").Crafts end

local RANKS = { { name = "Apprentice", cap = 75, fee = 10, min = 0, level = 5 }, { name = "Journeyman", cap = 150, fee = 500, min = 50, level = 10 },
    { name = "Expert", cap = 225, fee = 5000, min = 125, level = 20 }, { name = "Artisan", cap = 300, fee = 50000, min = 200, level = 35 } }

function T.test_talent_ranks_and_effects()
    local C = load()
    local r = C.Ranks({ chef = 3 }, { chef = 1, barter = 2, overtime = 9 })
    eq(r.chef, 3, "manual wins"); eq(r.barter, 2, "detected"); eq(r.overtime, 5, "clamped to max")
    eq(C.Ranks(nil, nil).chef, 0)
    near(C.Yield("Cooking", r), 1.3, "Master Chef 3: +30% output"); eq(C.Yield("Tailoring", r), 1, "cooking only")
    near(C.VendorMult({ barter = 2 }), 0.9, "Bartering 2: -10%")
    eq(#C.TalentLines("Tailoring", r, false), 1, "only Working Overtime applies")
    eq(#C.TalentLines("Cooking", r, true), 3)
end

function T.test_colour_and_chance()
    local C = load()
    local r = { req = 10, y = 45, g = 57, gr = 70 }
    eq(C.Colour(5, r), "unlearned"); eq(C.Colour(10, r), "optimal"); eq(C.Colour(50, r), "medium"); eq(C.Colour(60, r), "easy"); eq(C.Colour(70, r), "trivial")
    eq(C.Colour(10, { req = 1, y = 0, g = 0, gr = 0 }), "unknown", "no skill-up data")
    eq(C.Chance(5, r), 0); eq(C.Chance(30, r), 1)
    near(C.Chance(45, r), 1, "yellow starts at 1"); near(C.Chance(60, r), 10 / 25); eq(C.Chance(70, r), 0)
    near(C.Chance(60, r, { overtime = 5 }), 10 / 25 + 0.2, "Working Overtime 5: +20%")
    eq(C.Chance(70, r, { overtime = 5 }), 0, "grey stays grey"); eq(C.Chance(30, r, { overtime = 5 }), 1, "never past 1")
end

local function env(prices, vend, have)
    return { auction = function(id) return prices[id] end, vendor = function(id) if vend and vend[id] then return vend[id], "Vendor est." end end,
        have = function(id) return (have or {})[id] or 0 end }
end

function T.test_breakdown_profit_after_cut()
    local C = load()
    local rec = { i = 100, n = "Vest", r = { 1, 2, 2, 1 } } -- 2x item 1, 1x item 2
    local b = C.Breakdown(rec, "Tailoring", env({ [100] = 1000, [1] = 100 }, { [2] = 30 }, { [1] = 5, [2] = 4 }), {})
    eq(b.cost, 230); eq(b.gross, 1000); eq(b.cut, 50); eq(b.profit, 720); near(b.margin, 720 / 230)
    eq(b.mats[2].src, "Vendor est."); assert(b.vendorUsed); eq(b.canCraft, 2, "5 of item 1 = two crafts")
    assert(not b.partial)
    local p = C.Breakdown(rec, "Tailoring", env({ [100] = 1000, [1] = 100 }), {})
    assert(p.partial and p.cost == 200, "an unpriced reagent marks the row partial")
    local cook = C.Breakdown({ i = 7, c = 2, r = { 1, 1 } }, "Cooking", env({ [7] = 100, [1] = 10 }), { chef = 5 })
    near(cook.made, 3, "2 made x 1.5"); eq(cook.gross, 300)
    local cheap = { auction = function() return 50 end, vendor = function() return 40, "Vendor" end, crafted = function() return 45 end }
    local each, src = C.MatPrice(1, cheap); eq(each, 40); eq(src, "Vendor", "the cheapest source wins")
end

function T.test_rows_filters_and_sort()
    local C = load()
    local e = env({ [100] = 1000, [101] = 100, [102] = 500, [1] = 100 })
    local entries = {
        { rec = { i = 100, n = "Vest", r = { 1, 2 } }, prof = "Tailoring", learned = true },
        { rec = { i = 101, n = "Cheap", r = { 1, 2 } }, prof = "Tailoring", learned = true },
        { rec = { i = 102, n = "Altthing", r = { 1, 1 } }, prof = "Cooking", by = "Brakk" },
        { rec = { i = 103, n = "Nopricey", r = { 1, 1 } }, prof = "Tailoring" },
    }
    local rows, c = C.Rows(entries, e, {}, {})
    eq(#rows, 2, "learned only by default"); eq(rows[1].rec.n, "Vest", "profit first"); eq(c.profitable, 1)
    eq(#C.Rows(entries, e, {}, { alts = true }), 3)
    local all = C.Rows(entries, e, {}, { alts = true, showUnlearned = true })
    eq(#all, 4); eq(all[4].rec.n, "Nopricey", "no price sorts last")
    eq(#C.Rows(entries, e, {}, { showUnlearned = true, priced = true }), 3, "fully priced")
    eq(#C.Rows(entries, e, {}, { alts = true, profitable = true }), 2)
    eq(#C.Rows(entries, e, {}, { alts = true, prof = "Cooking" }), 1)
    eq(#C.Rows(entries, e, {}, { query = "linen", nameOf = function(id) return id == 1 and "Linen Cloth" or nil end }), 2, "search matches reagents")
end

function T.test_learn_and_nearest()
    local C = load()
    local pd = { ranks = RANKS, trainers = { { name = "A", zone = "Zed", x = 1, y = 1, mask = 1 }, { name = "B", zone = "Elwynn", x = 1, y = 1, mask = 3 } } }
    local l = C.Learn({ src = "trainer", req = 80, fee = 900 }, pd)
    eq(#l.locs, 1, "a Journeyman recipe: only trainers that teach Journeyman"); eq(l.locs[1].name, "B"); eq(l.fee, 900)
    eq(#C.Learn({ src = "trainer", req = 10 }, pd).locs, 2)
    eq(C.Learn({ src = "drop" }, pd).kind, "drop"); eq(C.Learn({}, pd).kind, "unknown")
    local n = C.Nearest({ { name = "far", map = 1, x = 90, y = 90 }, { name = "other", map = 2, zone = "A", x = 1, y = 1 }, { name = "near", map = 1, x = 10, y = 10 } }, { map = 1, x = 12, y = 12 })
    eq(n[1].name, "near"); eq(n[2].name, "far"); eq(n[3].name, "other")
end

function T.test_route_cheapest_with_training_and_shopping()
    local C = load()
    local cheap = { s = 1, i = 11, n = "Cheap", src = "trainer", fee = 50, req = 1, y = 40, g = 50, gr = 60, r = { 1, 1 } }
    local dear = { s = 2, i = 12, n = "Dear", src = "start", req = 1, y = 70, g = 80, gr = 90, r = { 2, 1 } }
    local vend = { s = 3, i = 13, n = "Vendored", src = "vendor", ri = 99, req = 50, y = 100, g = 120, gr = 140, r = { 1, 1 } }
    local prices = { cheap = 10, dear = 100, vendored = 5 }
    local function cost(rec) return prices[rec.n:lower()] end
    local recs = { { rec = cheap }, { rec = dear, learned = true }, { rec = vend } }
    local r = C.Route(recs, { from = 1, to = 100, ranks = RANKS, cost = cost, learnCost = function(rec) return rec.fee or 7 end })
    local kinds = {}
    for _, s in ipairs(r.steps) do kinds[#kinds + 1] = s.kind == "craft" and s.rec.n .. ":" .. s.from .. "-" .. s.to or s.kind .. ":" .. tostring(s.at or s.from) end
    eq(table.concat(kinds, ","), "train:1,Cheap:1-50,train:50,Cheap:50-59,Dear:59-90,gap:90", "no vendor recipes: Dear until grey, then nothing")
    assert(r.steps[2].crafts > 49, "yellow points take more than one craft"); eq(r.train, 10 + 50 + 500, "Apprentice + Cheap's fee + Journeyman")
    local v = C.Route(recs, { from = 1, to = 100, ranks = RANKS, cost = cost, vendorRecipes = true, learnCost = function(rec) return rec.fee or 7 end })
    local last = v.steps[#v.steps]
    eq(last.rec.n, "Vendored", "vendor recipes on: the cheap vendor recipe from 50"); eq(v.reach, 100); eq(v.train, 10 + 50 + 500 + 7)
    local k = C.Route(recs, { from = 1, to = 100, cap = 75, ranks = RANKS, cost = cost, knownOnly = true })
    eq(k.steps[1].rec.n, "Dear", "known only"); eq(k.steps[1].kind, "craft", "cap given: Apprentice already trained")
    -- shopping: crafts x reagents, minus what you have
    local list = C.Shopping(v.steps, function(id) return id == 1 and 20 or 0 end, function(id) return id == 1 and 3 or nil end, RANKS)
    local need1 = 0
    for _, s in ipairs(v.steps) do if s.kind == "craft" and s.rec.r[1] == 1 then need1 = need1 + s.crafts end end
    eq(list[1].id, 1); eq(list[1].need, need1); eq(list[1].toget, need1 - 20); eq(list[1].total, 3 * (need1 - 20))
    eq(#C.Shopping(v.steps, nil, nil, RANKS, 4), 0, "no Artisan steps")
    eq(C.GroupOf(RANKS, 74), 1); eq(C.GroupOf(RANKS, 75), 2); eq(C.GroupOf(RANKS, 300), 4)
end

-- both pages build with a fake frame API and fill from fake guild data
local function newFrame()
    local f = { text = "", shown = true, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "IsVisible" or k == "IsShown" then return function() return true end end
        if k == "HasFocus" then return function() return false end end
        if k == "GetHeight" or k == "GetWidth" or k == "GetStringHeight" then return function() return 100 end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        return function(s) return s end
    end })
end
function T.test_pages_build_and_fill()
    Mock.reset()
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent = newFrame()
    _G.GetItemInfo = function(id) return "Item" .. id, nil, 1, nil, nil, nil, nil, nil, nil, nil, 4 end
    _G.TorporSimCharDB = { professions = { Tailoring = { skill = 40, max = 75, recipes = { { spellId = 1, itemId = 11 } } } } }
    _G.TorporSimGuildData = { meta = { build = "x" }, craft = { names = { [1] = "Linen" }, vend = { [1] = true }, profs = { Tailoring = { ranks = RANKS,
        trainers = { { name = "T", zone = "Elwynn Forest", x = 1, y = 2, mask = 15 } },
        recipes = { { s = 1, i = 11, n = "Bolt", src = "start", req = 1, y = 25, g = 37, gr = 50, r = { 1, 2 } },
            { s = 2, i = 12, n = "Shirt", src = "trainer", fee = 100, req = 30, y = 60, g = 70, gr = 80, r = { 11, 1, 1, 1 } } } } } } }
    local ns = Mock.load("Json", "UI", "Panels", "AH", "Market", "AuctionTools", "GuildData", "Crafts", "Orders", "Shop", "Browse")
    ns.Market.View, ns.Market.Detail = nil, nil -- Market's own views are tested in market_ui_test; the fake frames cannot draw them
    local C = ns.Crafts
    eq(C.Data().profs.Tailoring.recipes[1].n, "Bolt")
    local cp = assert(C.BuildCrafts(newFrame()))
    cp.S.unpriced = true -- no auction prices in this fake client
    cp:Refresh()
    eq(#cp.S.rows, 1, "the learned recipe"); assert(cp.S.sel, "first row selected")
    cp.S.tab = "all"; cp:Refresh()
    eq(#cp.S.rows, 2, "All Recipes")
    for _, t in ipairs({ "time", "learn", "shuffle", "mine" }) do cp.S.tab = t; cp:Refresh() end
    eq(#cp.S.rows, 1)
    local lp = assert(C.BuildLevel(newFrame()))
    lp:Refresh()
    eq(lp.S.prof, "Tailoring"); eq(lp.S.tab, "road"); assert(#lp.S.steps >= 2, "steps"); assert(#lp.S.mats >= 1, "materials")
    lp.S.tab = "next"; lp:Refresh(); assert(#lp.S.rows >= 1, "Next Point rows")
    lp.S.tab = "learn"; lp:Refresh(); eq(lp.S.rows[1].rec.n, "Shirt", "Learn Next")
    -- Take Me There: the arrow and the pin (Way.Set)
    local set
    ns.Way = { Set = function(list) set = list; return true end, MapByName = function() return 1415 end }
    assert(lp.Go({ { zone = "Elwynn Forest", x = 1, y = 2, name = "T" } }, "Shirt")); eq(set[1].map, 1415); eq(set[1].x, 1)
    assert(not lp.Go({}, "x"), "no place: no pin")
    ns.Way = nil
    -- the shopping list page: a craft's missing reagents in, sections and rows out
    eq(#C.Missing(C.Data().profs.Tailoring.recipes[2], 3, function() return 1 end), 2, "both reagents short for 3 crafts")
    ns.Shop.AddItem(1, 6, "craft"); ns.Shop.AddItem(11, 2, "manual")
    local sp = assert(ns.Shop.Build(newFrame()))
    sp:Refresh()
    eq(#sp.V.rows, 4, "two sections, two lines"); assert(sp.V.rows[1].sec and sp.V.rows[2].line, "section then line")
    local bp = assert(ns.Browse.Build(newFrame())); bp:Paint() -- builds and paints closed (no AH)
    _G.CreateFrame, _G.UIParent, _G.GetItemInfo, _G.TorporSimGuildData = nil, nil, nil, nil
end

-- owner 2026-12-08 in game: From skill showed 1, Known only found nothing, vendor spices priced at 79g
function T.test_default_profession_and_from_skill()
    local C = load()
    local list = { "Alchemy", "Cooking", "First Aid", "Leatherworking" }
    eq(C.DefaultProf(list, { Leatherworking = { skill = 90 }, Cooking = { skill = 145 } }), "Cooking", "first learned, not the first in the list")
    eq(C.DefaultProf(list, {}), "Alchemy"); eq(C.DefaultProf(list, { Cooking = {} }, "First Aid"), "First Aid", "the chosen one")
    eq(C.FromSkill(nil, { skill = 145, max = 225 }), 145); eq(C.FromSkill("60", { skill = 145 }), 60, "typed wins"); eq(C.FromSkill(nil, nil), 1)
end

function T.test_live_skills_and_recipe_matching()
    local C = load()
    _G.GetProfessions = function() return nil, nil, nil, 4, 5, 6 end
    _G.GetProfessionInfo = function(i) return ({ [4] = "Fishing", [5] = "Cooking", [6] = "First Aid" })[i], "icon", i * 30, 225 end
    _G.UnitName = function() return "Maltahl" end; _G.GetRealmName = function() return "Furyvein" end
    _G.TorporSimDB = {}
    _G.TorporSimCharDB = { professions = { Cooking = { skill = 100, max = 150, recipes = { { spellId = 7751 }, { itemId = 2680 }, { spellId = 999999, name = "Goblin Deviled Clams" } } } } }
    local known, skills, read = C.Known()
    eq(skills.Cooking.skill, 150, "live skill over the stored one"); eq(skills["First Aid"].max, 225, "no window opened: still known")
    assert(read.Cooking and not read["First Aid"], "read only where the window was opened")
    eq(C.WhoKnows(known.Cooking, { s = 7751, n = "Brilliant Smallfish" }), "", "by spell id")
    eq(C.WhoKnows(known.Cooking, { s = 1, i = 2680, n = "Spiced Wolf Meat" }), "", "by created item")
    eq(C.WhoKnows(known.Cooking, { s = 2, i = 5527, n = "goblin deviled CLAMS" }), "", "by name, any case")
    eq(C.WhoKnows(known.Cooking, { s = 3, i = 4, n = "Other" }), nil)
    _G.GetProfessions, _G.GetProfessionInfo, _G.UnitName, _G.GetRealmName = nil, nil, nil, nil
end

function T.test_vendor_reagents_priced_from_the_vendor_and_outliers_guarded()
    local C = load()
    local e = { auction = function() return 799904 end, vendor = function(id) if id == 2692 then return 400, "Vendor est." end end,
        vendorItem = function(id) return id == 2692 or id == 159 end }
    local each, src = C.MatPrice(2692, e); eq(each, 400); eq(src, "Vendor est.", "Hot Spices: the vendor, not a 79g listing")
    eq(C.MatPrice(159, e), nil, "a vendor item without a vendor price yet: no price, never the AH's")
    eq(C.MatPrice(2589, e), 799904, "other reagents: the AH")
    eq(C.GuardAuction(500000, 1200), 1200, "over 3x TSM: an outlier, TSM's market value instead")
    eq(C.GuardAuction(3000, 1200), 3000); eq(C.GuardAuction(nil, 1200), 1200); eq(C.GuardAuction(800, nil), 800); eq(C.GuardAuction(nil, nil), nil)
end

function T.test_professions_reads_the_forever_profession_window()
    Mock.reset()
    _G.TorporSimCharDB = {}
    local learned = { [2538] = true, [7751] = true }
    _G.C_TradeSkillUI = { IsTradeSkillReady = function() return true end,
        GetBaseProfessionInfo = function() return { professionName = "Cooking", skillLevel = 145, maxSkillLevel = 225, parentProfessionID = 0 } end,
        GetAllRecipeIDs = function() return { 2538, 7751, 8604 } end,
        GetRecipeInfo = function(id) return { name = "R" .. id, learned = learned[id] or false } end,
        GetRecipeItemLink = function(id) return id == 2538 and "|cffffffff|Hitem:2679::::|h[Charred Wolf Meat]|h|r" or nil end,
        GetRecipeSchematic = function(id) return { outputItemID = id == 7751 and 6290 or 0 } end }
    local ns = Mock.load("Professions")
    local p = ns.Professions.Scan("trade")
    eq(p.skill, 145); eq(#p.recipes, 2, "learned only")
    eq(p.recipes[1].spellId, 2538); eq(p.recipes[1].itemId, 2679); eq(p.recipes[2].itemId, 6290, "item from the schematic"); eq(p.recipes[2].name, "R7751")
    eq(_G.TorporSimCharDB.professions.Cooking.skill, 145)
    _G.C_TradeSkillUI = nil
end

-- owner 2026-12-08 (window ~1110 px, and the smallest), 2026-12-09 (eight columns): the list grows to 55% when the columns need it,
-- columns never overlap the name, the detail keeps 260 px
function T.test_craft_layout_no_overlap_any_width()
    local C = load()
    for _, set in ipairs({ "mine", "time", "learn", "shuffle", "timeNoPace" }) do
        for w = 576, 1400, 4 do
            local lo = C.CraftLayout(w, 560, C.COLSETS[set], C.DROPS[set])
            local used = 0
            for _, c in ipairs(lo.cols) do used = used + c.w + 2; assert(c.r + c.w <= lo.lw - 22, "column inside the list at " .. w) end
            assert(lo.nameW >= 60, set .. " name column at " .. w .. ": " .. lo.nameW)
            assert(C.FIXED + lo.nameW + used <= lo.lw, "fits at " .. w)
            assert(lo.dw >= 260 and lo.lw + lo.dw + 34 <= w, "detail at " .. w)
            assert(lo.chartH >= 110)
        end
    end
    local big = C.CraftLayout(926, 600) -- the owner's 1110 px window
    eq(#big.cols, 7, "all eight columns (craft + 7) at 1110 px, Demand and Stock inside the list"); assert(big.lw <= 926 * 0.45)
    assert(big.cols[1].r + big.cols[1].w <= big.lw - 22, "Stock inside the right edge")
    eq(C.CraftLayout(1300, 600).mode, "two", "wide: both auction houses side by side")
    local small = C.CraftLayout(576, 400)
    eq(small.mode, "stack"); assert(#small.cols >= 2 and #small.cols < 7, "narrow: Demand, Disenchant, Stock dropped first")
    eq(small.cols[1].key, "profit", "profit stays")
end

function T.test_sort_rows_by_column_both_ways()
    local C = load()
    local function r(n, cost, profit, id) return { rec = { n = n, i = id }, b = { cost = cost, profit = profit } } end
    local rows = { r("B", 10, 5, 1), r("a", 30, nil, 2), r("C", 20, 50, 3) }
    local function names(t) local o = {} for i, x in ipairs(t) do o[i] = x.rec.n end return table.concat(o, ",") end
    eq(names(C.SortRows(rows, "profit", true)), "C,B,a", "profit high first, no value last")
    eq(names(C.SortRows(rows, "profit", false)), "B,C,a", "reversed; no value still last")
    eq(names(C.SortRows(rows, "cost", false)), "B,C,a"); eq(names(C.SortRows(rows, "item", false)), "a,B,C", "name, any case")
    eq(names(C.SortRows(rows, "listed", true, function(id) return ({ 5, nil, 9 })[id] end)), "C,B,a")
end

-- owner: "crafts only show cooking": only the Cooking window had been opened, so only Cooking had a recipe list
function T.test_three_professions_learned_unread_and_unlearned()
    local C = load()
    _G.GetProfessions = function() return 1, 2, nil, nil, 3, nil end
    _G.GetProfessionInfo = function(i) return ({ "Leatherworking", "First Aid", "Cooking" })[i], "i", 100, 150 end
    _G.UnitName = function() return "Maltahl" end; _G.GetRealmName = function() return "" end
    _G.TorporSimDB = {}
    _G.TorporSimCharDB = { professions = { Cooking = { skill = 100, max = 150, recipes = { { spellId = 1, itemId = 11, name = "Stew" } } } } }
    local data = { profs = {
        Cooking = { recipes = { { s = 1, i = 11, n = "Stew", r = {} }, { s = 2, i = 12, n = "Pie", r = {} } } },
        Leatherworking = { recipes = { { s = 21, i = 31, n = "Boots", r = {} }, { s = 22, i = 32, n = "Belt", r = {} } } },
        ["First Aid"] = { recipes = { { s = 41, i = 51, n = "Bandage", r = {} } } } } }
    local e = C.Entries(data, function(id) return id == 21 or id == 41 or id == 2 end)
    local by = {}
    for _, x in ipairs(e) do by[x.rec.n] = x.learned end
    assert(by.Stew and by.Boots and by.Bandage, "unread professions: known recipe spells count as learned")
    assert(not by.Pie, "a read profession trusts its list, not the spell probe"); assert(not by.Belt)
    local env = { auction = function() return nil end }
    eq(#C.Rows(e, env, {}, {}), 3, "learned across three professions")
    eq(#C.Rows(e, env, {}, { showUnlearned = true }), 5, "Not learned + All professions: every recipe")
    eq(#C.Rows(e, env, {}, { showUnlearned = true, prof = "Leatherworking" }), 2)
    _G.GetProfessions, _G.GetProfessionInfo, _G.UnitName, _G.GetRealmName = nil, nil, nil, nil
end

-- Forever has only the C_* calls (Compat.lua): skills via GetProfessions, merchant prices via C_MerchantFrame, item links via C_Item
function T.test_forever_c_only_client()
    Mock.reset()
    _G.GetNumSkillLines, _G.GetSkillLineInfo, _G.GetMerchantItemInfo, _G.GetItemInfo = nil, nil, nil, nil
    _G.GetProfessions = function() return 1, nil, nil, nil, 2 end
    _G.GetProfessionInfo = function(i) return ({ "Leatherworking", "Cooking" })[i], "icon", i * 50, 150 end
    _G.GetMerchantNumItems = function() return 1 end
    _G.GetMerchantItemLink = function() return "|Hitem:2321::|h[Fine Thread]|h" end
    _G.C_MerchantFrame = { GetItemInfo = function() return { price = 200, stackCount = 2 } end }
    _G.C_Item = { GetItemInfo = function(id) return "Fine Thread", "|Hitem:" .. id .. "|h[Fine Thread]|h" end }
    _G.TorporSimDB = {}
    local ns = Mock.load("Market", "Crafts")
    local C = ns.Crafts
    local sk = C.LiveSkills()
    eq(sk.Leatherworking.skill, 50); eq(sk.Cooking.max, 150)
    C.ReadMerchant(); eq(_G.TorporSimDB.vendorSeen[2321], 100, "per item from C_MerchantFrame")
    local linked
    _G.ChatEdit_InsertLink = function(l) linked = l; return true end
    assert(ns.Market.LinkItem(2321)); assert(linked:find("item:2321"), linked)
    _G.GetProfessions, _G.GetProfessionInfo, _G.GetMerchantNumItems, _G.GetMerchantItemLink, _G.C_MerchantFrame, _G.C_Item, _G.ChatEdit_InsertLink = nil, nil, nil, nil, nil, nil, nil
end


-- owner 2026-12-09: the Crafts profit table (My Crafts / All Recipes / Your Time / Recipes to Learn / Shuffles)
function T.test_profit_margin_and_sort_with_favourites_and_demand()
    local C = load()
    local e = env({ [100] = 1000, [101] = 300, [102] = 2000, [1] = 100, [2] = 10 })
    local entries = {
        { rec = { s = 1, i = 100, n = "Vest", r = { 1, 2 } }, prof = "Tailoring", learned = true },     -- 950 - 200 = 750, 375%
        { rec = { s = 2, i = 101, n = "Gloves", r = { 2, 2 } }, prof = "Tailoring", learned = true },   -- 285 - 20 = 265, 1325%
        { rec = { s = 3, i = 102, n = "Robe", r = { 1, 10 } }, prof = "Tailoring", learned = true },    -- 1900 - 1000 = 900, 90%
    }
    local rows = C.Rows(entries, e, {}, {})
    local function names(t) local o = {} for i, x in ipairs(t) do o[i] = x.rec.n end return table.concat(o, ",") end
    eq(names(rows), "Robe,Vest,Gloves", "profit, high first"); eq(rows[1].b.profit, 900); near(rows[1].b.margin, 0.9)
    eq(names(C.SortRows(rows, "margin", true)), "Gloves,Vest,Robe", "margin")
    local by = {}
    for _, r in ipairs(rows) do by[r.rec.n] = r end
    by.Gloves.fav = true
    eq(names(C.SortRows(rows, "fav", true)), "Gloves,Robe,Vest", "favourites first, then profit")
    by.Vest.demand, by.Gloves.demand = "Low", "High"
    eq(names(C.SortRows(rows, "demand", true)), "Gloves,Vest,Robe", "High > Low > none")
    rows[1].stock, rows[2].stock = 3, 9
    eq(C.SortRows(rows, "stock", true)[1].stock, 9, "row values sort too")
    local sm = C.Summary(rows)
    eq(sm.best.rec.n, "Robe", "best right now"); eq(sm.pays, 3); eq(sm.n, 3)
    eq(C.FavKey(entries[1].rec), "s1")
    -- filters: craftable now, maxed, equipment upgrades
    local have = env({ [100] = 1000, [101] = 300, [102] = 2000, [1] = 100, [2] = 10 }, nil, { [2] = 2 })
    eq(names(C.Rows(entries, have, {}, { craftable = true })), "Gloves", "only Gloves' reagents are in the bags")
    eq(#C.Rows(entries, e, {}, { maxed = function(rec) return rec.i == 100 end }), 2, "a maxed craft is hidden")
    local cloak = { rec = { s = 9, i = 109, n = "Cloak", r = { 1, 1 } }, prof = "Tailoring" }
    eq(#C.Rows({ entries[1], cloak }, e, {}, { upgrade = function(id) return id == 109 end }), 0, "My Crafts: an unlearned upgrade stays out (owner 2026-12-09)")
    eq(names(C.Rows({ entries[1], cloak }, e, {}, { showUnlearned = true, upgrade = function(id) return id == 109 end })), "Cloak", "All Recipes: upgrades, learned or not")
    assert(C.Maxed(20, 20) and C.Maxed(1, 1) and not C.Maxed(19, 20) and not C.Maxed(0, nil))
end

function T.test_demand_from_price_history_or_dash()
    local C = load()
    eq(C.Demand(5, "Alliance"), nil, "no PriceHistory yet")
    _G.TorporSim.PriceHistory = { Demand = function(id, ah) return id == 5 and ah == "Neutral" and "High" or "low" end }
    eq(C.Demand(5, "Neutral"), "High"); eq(C.Demand(6, "Alliance"), "Low")
    _G.TorporSim.PriceHistory = { Demand = function() error("boom") end }
    eq(C.Demand(5), nil, "an error is no demand")
    _G.TorporSim.PriceHistory = nil
end

function T.test_your_time_verdicts()
    local C = load()
    -- 2x AH mat at 100 + 1 vendor mat at 30; sells 1000 (cut 5%)
    local b = C.Breakdown({ i = 100, r = { 1, 2, 2, 1 } }, "Tailoring", env({ [100] = 1000, [1] = 100 }, { [2] = 30 }), {})
    local t = C.YourTime(b, 0.05)
    eq(t.farmCraft, 950 - 30, "product after the cut, vendor mats bought"); eq(t.farmSell, 190, "200 of farmed mats after the cut")
    eq(t.buyCraft, 720); eq(t.verdict, "craft")
    local cheap = C.Breakdown({ i = 100, r = { 1, 2 } }, "Tailoring", env({ [100] = 150, [1] = 100 }), {})
    eq(C.YourTime(cheap, 0.05).verdict, "mats", "the mats are worth more than the craft")
    eq(C.YourTime(C.Breakdown({ i = 100, r = { 1, 1 } }, "Tailoring", env({ [1] = 5 }), {})).verdict, "nodata", "no sale price")
    local vend = C.Breakdown({ i = 100, r = { 2, 1 } }, "Tailoring", env({ [100] = 100 }, { [2] = 30 }), {})
    local v = C.YourTime(vend)
    eq(v.verdict, "craft"); eq(v.farmCraft, nil, "nothing to farm: no farm columns")
    local p = C.YourTime(b, 0.05, 400) -- 400c an hour: 200c of mats take half an hour
    near(p.hours, 0.5); eq(p.farmCraft / p.hours, 1840)
    eq(C.GoldPerHour({ dur = 1800, gain = 5000 }), 10000); eq(C.GoldPerHour({ dur = 600, gain = 5000 }), nil, "under 15 minutes")
    eq(C.GoldPerHour({ dur = 1800, gain = 0 }), nil)
end

function T.test_recipes_to_learn_and_shuffles_and_queue()
    local C = load()
    local pd = { ranks = RANKS, trainers = { { name = "T", zone = "Stormwind City", x = 1, y = 1, mask = 15 } } }
    local data = { profs = { Leatherworking = pd } }
    local entries = {
        { rec = { s = 1, i = 10, n = "Known", src = "trainer", fee = 50, r = { 1, 1 } }, prof = "Leatherworking", learned = true },
        { rec = { s = 2, i = 11, n = "Train me", src = "trainer", fee = 90, req = 10, r = { 1, 1 } }, prof = "Leatherworking" },
        { rec = { s = 3, i = 12, n = "Buy me", src = "vendor", ri = 77, r = { 1, 1 }, v = { { name = "V", zone = "Duskwood", x = 1, y = 1 } } }, prof = "Leatherworking" },
        { rec = { s = 4, i = 13, n = "Other prof", src = "trainer", fee = 1, r = { 1, 1 } }, prof = "Alchemy" },
    }
    local e = env({ [11] = 500, [12] = 900, [1] = 10 })
    local rows = C.ToLearn(entries, e, {}, { skills = { Leatherworking = { skill = 50 } }, data = data,
        learnCost = function(rec) return C.LearnCost(rec, {}, { [77] = 1234 }, nil) end })
    eq(#rows, 2, "unknown recipes in my professions only"); eq(rows[1].rec.n, "Buy me", "by profit")
    eq(rows[1].learn, 1234, "vendor price as seen"); eq(rows[1].kind, "vendor"); eq(rows[2].learn, 90); eq(rows[2].locs[1].zone, "Stormwind City")
    eq(C.LearnCost({ src = "vendor", ri = 5 }, { barter = 2 }, nil, function() return 100 end), 360, "4x vendor sell, Bartering 2")
    -- shuffles: a reagent priced as "Crafted" (cheaper made than bought)
    local leather = { auction = function(id) return ({ [20] = 1000, [21] = 300 })[id] end, crafted = function(id) if id == 21 then return 120 end end }
    local sh = C.Shuffles((C.Rows({ { rec = { s = 5, i = 20, n = "Kit", r = { 21, 2 } }, prof = "Leatherworking", learned = true },
        { rec = { s = 6, i = 22, n = "Plain", r = { 1, 1 } }, prof = "Leatherworking", learned = true } }, leather, {}, {})))
    eq(#sh, 1); eq(sh[1].via, 21, "via the crafted reagent"); eq(sh[1].b.cost, 240)
    -- queue all: merges into Queue.lua's shape, same spell adds up
    local q, n = C.QueueAdd({ items = { { spellId = 5, name = "Kit", qty = 2 } } }, { { spellId = 5, qty = 3 }, { spellId = 6, itemId = 22, name = "Plain", qty = 1 }, { qty = 4 } })
    eq(n, 2); eq(#q.items, 2); eq(q.items[1].qty, 5); eq(q.items[2].name, "Plain")
    local big = { items = {} }
    for i = 1, 60 do C.QueueAdd(big, { { spellId = i, qty = 1 } }) end
    eq(#big.items, 50, "Queue.lua keeps 50 lines")
end

function T.test_dropdown_menu_or_next()
    local C = load()
    local got
    local e = { { text = "a", func = function() got = "a" end }, { text = "b", on = true, func = function() got = "b" end }, { text = "c", func = function() got = "c" end } }
    _G.MenuUtil = nil
    eq(C.Menu({}, e), "next"); eq(got, "c", "no MenuUtil: the next one")
    local made = {}
    _G.MenuUtil = { CreateContextMenu = function(_, gen) gen(nil, { CreateButton = function(_, t) made[#made + 1] = t end }) end }
    eq(C.Menu({}, e), "menu"); eq(#made, 3)
    _G.MenuUtil = nil
end


-- owner 2026-12-09: the Level Up helper (Next Point, Road to 300, Learn Next) and "Add what's missing"
function T.test_skill_up_bands_and_crafts_per_point()
    local C = load()
    local r = { req = 100, y = 120, g = 130, gr = 140, r = {} }
    local recs = { { rec = r, learned = true } }
    local function band(sk) local rows = C.NextPoint(recs, sk, { showGrey = true }); return rows[1] and rows[1].band, rows[1] and rows[1].per end
    eq((band(110)), "Guaranteed"); local b, per = band(125); eq(b, "Likely"); near(per, 20 / 15, "yellow: 1 to 2 crafts a point")
    b, per = band(135); eq(b, "Small"); near(per, 4, "green: 5 of 20 left, 4 crafts a point"); eq((band(140)), "None")
    eq(#C.NextPoint(recs, 140, {}), 0, "grey hidden by default"); eq(#C.NextPoint(recs, 90, { showGrey = true }), 0, "too low")
end

function T.test_next_point_filters_and_counts()
    local C = load()
    local kit = { s = 1, i = 50, n = "Kit", req = 1, y = 30, g = 40, gr = 50, r = { 1, 1 } }
    local armor = { s = 2, i = 51, n = "Armor", req = 1, y = 30, g = 40, gr = 50, r = { 50, 2 } }
    local new = { s = 3, i = 52, n = "New", src = "trainer", fee = 900, req = 5, y = 15, g = 40, gr = 50, r = { 1, 1 } }
    local recs = { { rec = kit, learned = true }, { rec = armor, learned = true }, { rec = new } }
    local o = { cost = function(rec) return ({ Kit = 10, Armor = 30, New = 5 })[rec.n] end, back = function(rec) return rec.n == "Armor" and 25 or 0 end,
        learnCost = function(rec) return rec.fee end, canCraft = function(rec) return rec.n == "Kit" and 3 or 0 end, money = 500 }
    local rows, n = C.NextPoint(recs, 10, o)
    eq(#rows, 2, "learned only"); eq(rows[1].rec.n, "Armor", "lowest real cost first (30 - 25)"); eq(rows[1].real, 5); eq(n.optimal, 2); eq(n.learn, 1)
    o.learnNext = true; eq(#C.NextPoint(recs, 10, o), 3)
    o.canAfford = true; eq(#C.NextPoint(recs, 10, o), 2, "900 to learn is over 500")
    o.canAfford, o.craftable = nil, true; eq(#C.NextPoint(recs, 10, o), 1)
    o.craftable, o.subOnly = nil, true; local s = C.NextPoint(recs, 10, o); eq(#s, 1); eq(s[1].rec.n, "Kit", "Kit is Armor's reagent")
    local ln = C.LearnNext({ { rec = new }, { rec = { s = 4, n = "Later", req = 60, gr = 90, src = "vendor" } }, { rec = kit, learned = true } }, 10, { learnCost = function(r) return r.fee end })
    eq(#ln, 2); eq(ln[1].rec.n, "New", "in the order you can learn them"); eq(ln[1].learn, 900)
end

function T.test_road_cheapest_across_cap_training_and_pick_modes()
    local C = load()
    local a = { s = 1, i = 11, n = "A", src = "start", req = 1, y = 60, g = 70, gr = 80, r = { 1, 1 } }
    local b = { s = 2, i = 12, n = "B", src = "trainer", fee = 100, req = 50, y = 140, g = 150, gr = 160, r = { 2, 1 } }
    local d = { s = 3, i = 13, n = "D", src = "trainer", fee = 100, req = 125, y = 230, g = 260, gr = 300, r = { 3, 1 } }
    local recs = { { rec = a, learned = true }, { rec = b }, { rec = d } }
    local cost = { A = 10, B = 20, D = 40 }
    local r = C.Route(recs, { from = 1, to = 300, ranks = RANKS, cost = function(rec) return cost[rec.n] end, learnCost = function(rec) return rec.fee end })
    local t = {}
    for _, s in ipairs(r.steps) do if s.kind == "train" then t[#t + 1] = s.rank.name .. "@" .. s.at end end
    eq(table.concat(t, ","), "Apprentice@1,Journeyman@50,Expert@125,Artisan@200", "every cap trained when the skill allows")
    eq(r.reach, 300); eq(r.train, 10 + 500 + 5000 + 50000 + 100 + 100)
    for _, s in ipairs(r.steps) do if s.kind == "craft" then assert(s.per and s.per > 0, "cost per point kept for the why") end end
    eq(C.WhyText({ per = 2300 }, "cost", function(c) return c .. "c" end), "cheapest per point: 2300c")
    -- fewest crafts: an orange recipe over a cheaper yellow one
    local y = { s = 5, n = "Yellowcheap", src = "start", req = 1, y = 1, g = 30, gr = 40, r = {} }
    local o = { s = 6, n = "Orangedear", src = "start", req = 1, y = 30, g = 35, gr = 40, r = {} }
    local two = { { rec = y, learned = true }, { rec = o, learned = true } }
    local function first(pick) return C.Route(two, { from = 10, to = 11, cap = 75, cost = function(rec) return rec.n == "Yellowcheap" and 1 or 100 end, pick = pick }).steps[1].rec.n end
    eq(first("cost"), "Yellowcheap"); eq(first("crafts"), "Orangedear")
    -- most profit: what selling the result gives back counts
    eq(C.Route(two, { from = 10, to = 11, cap = 75, cost = function(rec) return rec.n == "Yellowcheap" and 1 or 100 end, back = function(rec) return rec.n == "Orangedear" and 99 or 0 end, pick = "profit" }).steps[1].rec.n, "Orangedear")
end

function T.test_road_specialty_stop_and_skip()
    local C = load()
    local a = { s = 1, n = "Plain", src = "start", req = 1, y = 245, g = 248, gr = 250, r = {} }
    local sp = { s = 2, n = "Dragonscale Breastplate", src = "trainer", spec = "Dragonscale", req = 240, y = 280, g = 290, gr = 300, r = {} }
    local recs = { { rec = a, learned = true }, { rec = sp } }
    local r = C.Route(recs, { from = 240, to = 300, cap = 300, specOK = function(rec) return not rec.spec end })
    local last = r.steps[#r.steps]
    eq(last.kind, "gap"); eq(last.why, "specialty"); eq(last.from, 250)
    eq((C.StepLines(last, {})), "The road stops at 250. Learn a specialty to get more recipes.")
    eq(C.Route(recs, { from = 240, to = 300, cap = 300 }).reach, 300, "with the specialty")
    local s = C.Route(recs, { from = 240, to = 300, cap = 300, skip = function(rec) return rec.n == "Plain" end })
    eq(s.steps[1].rec.n, "Dragonscale Breastplate", "Skip leaves a recipe out")
end

-- owner 2026-12-09: "It's leatherworking." The Mystic kits really take Soul Dust and Lesser Mana Potion (client SpellReagents 1255096)
function T.test_mystic_kit_reagents_and_own_profession_toggle()
    local C = load()
    local heavyKit = { s = 3780, i = 4265, n = "Heavy Armor Kit", src = "trainer", req = 150, y = 170, g = 180, gr = 190, r = { 4234, 5 } }
    local mystic = { s = 1255096, i = 252452, n = "Mystic Heavy Armor Kit", src = "vendor", req = 135, y = 155, g = 165, gr = 175, r = { 4265, 1, 11083, 2, 3385, 2 } }
    local plain = { s = 9, i = 9, n = "Plain Belt", src = "trainer", req = 135, y = 155, g = 165, gr = 175, r = { 4234, 6 } }
    local potion = { s = 3230, i = 3385, n = "Lesser Mana Potion", r = { 785, 1 } }
    local data = { profs = { Leatherworking = { recipes = { heavyKit, mystic, plain } }, Alchemy = { recipes = { potion } } } }
    local makers = C.Makers(data)
    local de = { [11083] = true }
    local f = C.Foreign(mystic, "Leatherworking", makers, de)
    eq(#f, 2, "Soul Dust and the potion; the Heavy Armor Kit is leatherworking's own")
    eq(f[1].id, 11083); eq(f[1].prof, "Enchanting"); eq(f[2].id, 3385); eq(f[2].prof, "Alchemy")
    eq(#C.Foreign(mystic, "Leatherworking", makers, de, function(id) return 5 end), 0, "in your bags: not foreign")
    eq(#C.Foreign(potion, "Alchemy", makers, de), 0)
    local recs = { { rec = mystic, learned = true }, { rec = plain, learned = true } }
    local cost = function(rec) return rec.n == "Plain Belt" and 100 or 90 end
    local foreign = function(rec) return #C.Foreign(rec, "Leatherworking", makers, de) > 0 end
    local function pick(own) return C.Route(recs, { from = 140, to = 141, cap = 225, cost = cost, foreign = foreign, ownOnly = own }).steps[1] end
    eq(pick(true).rec.n, "Plain Belt", "toggle on: plain leatherworking")
    eq(pick(false).rec.n, "Plain Belt", "toggle off: 90 is not 20% under 100")
    cost = function(rec) return rec.n == "Plain Belt" and 100 or 50 end
    local st = pick(false); eq(st.rec.n, "Mystic Heavy Armor Kit", "toggle off: clearly cheaper wins"); assert(st.foreign)
    eq(pick(true).rec.n, "Plain Belt", "toggle on: still plain")
    eq(C.Route({ recs[1] }, { from = 140, to = 141, cap = 225, cost = cost, foreign = foreign, ownOnly = true }).steps[1].rec.n, "Mystic Heavy Armor Kit",
        "toggle on, nothing else gives a point: the Mystic kit rather than a gap")
end

function T.test_add_whats_missing_dedupe_intermediates_alts_and_progress()
    local C = load()
    local kit = { s = 1, i = 4265, n = "Heavy Armor Kit", r = { 4234, 5 } }
    local mystic = { s = 2, i = 252452, n = "Mystic Heavy Armor Kit", r = { 4265, 1, 11083, 2 } }
    local steps = { { kind = "craft", from = 150, to = 160, crafts = 10, rec = kit, learned = true }, { kind = "craft", from = 160, to = 170, crafts = 8, rec = mystic, learned = true } }
    -- progress: at 155 half of step 1 is done
    local pr, cur, n = C.Progress(steps, 155, 225)
    eq(cur, 1); eq(n, 2); eq(pr[1].left, 5, "current-skill recalculation"); eq(pr[2].left, 8)
    eq(C.Progress(steps, 160, 225)[1].done, true)
    local lines = { { id = 4234, need = 10, src = "level" } }
    local o = { have = function(id) return id == 4234 and 3 or 0 end, listed = function(id) return C.ListedQty(lines, id) end,
        alts = function(id) return id == 11083 and { { name = "Bankalt", n = 4 } } or {} end, price = function(id) return ({ [4234] = 100, [11083] = 50, [4265] = 9999 })[id] end }
    local list, tot = C.ToGet(pr, o)
    local by = {}
    for _, m in ipairs(list) do by[m.id] = m end
    eq(by[4234].need, 25); eq(by[4234].have, 3); eq(by[4234].listed, 10, "already on the list"); eq(by[4234].toget, 12)
    eq(by[4265].made, 5, "the kits step 1 makes"); eq(by[4265].step, 1); eq(by[4265].toget, 3, "8 needed, 5 made by the road")
    eq(by[11083].alts[1].name, "Bankalt"); eq(by[11083].toget, 12, "16 - 4 on the alt")
    eq(tot.items, 12 + 3 + 12); eq(tot.skipHave, 3); eq(tot.skipListed, 10)
    eq(C.PreviewText(tot, function(c) return c .. "c" end), "Adds 27 items, about " .. (12 * 100 + 3 * 9999 + 12 * 50) .. "c (skips 3 you have and 10 already on the list)")
    -- a second click tops up only: once the missing ones are listed, nothing is missing
    lines[#lines + 1] = { id = 4234, need = 12 }; lines[#lines + 1] = { id = 4265, need = 3 }; lines[#lines + 1] = { id = 11083, need = 12 }
    eq(select(2, C.ToGet(pr, o)).items, 0, "no double up")
    -- an intermediate this profession makes cheaper than the AH: its reagents instead ("make it"), else "buy: cheaper than making"
    local only = { { kind = "craft", from = 160, to = 170, crafts = 8, rec = mystic, learned = true } }
    local mk = { price = function(id) return ({ [4234] = 100, [11083] = 50, [4265] = 9999 })[id] end, makerOf = function(id) return id == 4265 and kit or nil end, makeCost = function() return 500 end }
    local l2 = C.ToGet(only, mk)
    local b2 = {}
    for _, m in ipairs(l2) do b2[m.id] = m end
    eq(b2[4265].note, "make"); eq(b2[4265].toget, 0); eq(b2[4234].need, 40, "8 kits x 5 leather")
    mk.makeCost = function() return 20000 end
    local l3 = C.ToGet(only, mk)
    eq(l3[1].note, "buy"); eq(l3[1].toget, 8)
    -- alt stock from the Characters snapshots
    local alts = C.AltStock({ ["Me-R"] = { bags = { { 9, 5 } } }, ["Bankalt-R"] = { name = "Bankalt", bags = { { 9, 1 } }, bank = { { 9, 3 } } } }, 9, "Me-R")
    eq(#alts, 1); eq(alts[1].name, "Bankalt"); eq(alts[1].n, 4)
end

function T.test_step_lines_texts()
    local C = load()
    local st = { kind = "craft", from = 186, to = 190, crafts = 4, chance = 1, rec = { n = "Rockscale Cod", c = 1, r = { 8365, 1 } } }
    local l1, l2, l3 = C.StepLines(st, { nameOf = function() return "Raw Rockscale Cod" end, have = function() return 0 end, alts = function() return { { name = "Bankalt", n = 1 } } end,
        where = { kind = "vendor", zone = "Hillsbrad Foothills" }, back = 14, coin = function(c) return c .. "c" end })
    eq(l1, "Make 4 Rockscale Cod (every craft)")
    eq(l2, "needs 4 Raw Rockscale Cod, Bankalt has 1, buy 3")
    eq(l3, "you don't know this recipe yet, buy it from a vendor in Hillsbrad Foothills · sells for about 14c each, so it pays some back")
    local tr = { kind = "train", at = 125, rank = { name = "Expert", cap = 225, fee = 5000 } }
    local a, b = C.StepLines(tr, { prof = "Leatherworking", coin = function(c) return c .. "c" end, trainer = "Darnassus" })
    eq(a, "Train Expert Leatherworking at 125"); eq(b, "raises your cap to 225, 5000c, Leatherworking trainer in Darnassus")
    local q = C.StepLines({ kind = "train", at = 225, rank = { name = "Artisan", cap = 300, quest = 6610 } }, { prof = "Cooking", questName = "Clamlette Surprise", npc = "Dirge Quikcleave", npcZone = "Tanaris" })
    eq(q, "Learn Artisan Cooking: start with the quest Clamlette Surprise from Dirge Quikcleave in Tanaris")
end


-- owner 2026-12-09 "something seems off": Lionheart Helm 515g from 2 listings, +3558%, Shuffles listing the whole recipe book
function T.test_robust_sell_price_with_two_outlier_listings()
    local C = load()
    -- seven days of ~10g, then two silly listings at 515g: the median holds
    local v, thin = C.RobustSell({ mv7 = { 100000, 98000, 102000, 101000, 99000, 5150000, 5150000 }, now = 5150000, listings = 12 })
    eq(v, 101000, "median of the week, not the last scan"); eq(thin, nil)
    eq(C.RobustSell({ mv7 = { 100000 }, tsm = { market = 60000, historical = 80000 }, listings = 9 }), 60000, "capped by TSM's lower")
    eq(C.RobustSell({ now = 7000 }), 7000, "no history: this scan")
    eq(C.RobustSell({}), nil)
end

function T.test_thin_market_flag_price_and_sort()
    local C = load()
    local v, thin = C.RobustSell({ mv7 = { 5150000 }, now = 5150000, listings = 2, tsm = { historical = 300000 }, avg14 = 450000 })
    eq(thin, true, "2 listings"); eq(v, 300000, "the lower of TSM historical and the 14-day average")
    local _, low = C.RobustSell({ mv7 = { 1000 }, listings = 40, demand = "Low" }); eq(low, true, "low demand is thin too")
    eq(select(2, C.RobustSell({ mv7 = { 1000 }, listings = 40, demand = "High" })), nil)
    -- a Breakdown carries it; Hide thin markets; shown, thin rows sort below the liquid ones
    local e = { auction = function(id) return ({ [1] = 10 })[id] end, sell = function(id) return ({ [100] = 5000, [101] = 300 })[id] end,
        thin = function(id) return id == 100 end }
    local entries = { { rec = { i = 100, n = "Helm", r = { 1, 1 } }, prof = "Blacksmithing", learned = true }, { rec = { i = 101, n = "Bar", r = { 1, 1 } }, prof = "Blacksmithing", learned = true } }
    local rows = C.Rows(entries, e, {}, {})
    eq(rows[1].rec.n, "Bar", "profit 5000 but thin: below the liquid 300"); assert(rows[2].b.thin)
    eq(#C.Rows(entries, e, {}, { hideThin = true }), 1)
    eq(C.PctText(35.58), "> 999%"); eq(C.PctText(1.27), "127%"); eq(C.PctText(nil), "-"); eq(C.PctText(9.99), "999%")
end

function T.test_blackwater_profit_uses_the_15_percent_cut()
    local C = load()
    local b = C.Breakdown({ i = 100, r = { 1, 1 } }, "Tailoring", { auction = function(id) return id == 100 and 1000 or 100 end, cut = 0.15 }, {})
    eq(b.cut, 150); eq(b.profit, 750)
end

function T.test_shuffles_only_chains_from_known_recipes()
    local C = load()
    local leather = { auction = function(id) return ({ [20] = 1000, [21] = 300, [22] = 900 })[id] end, crafted = function(id) if id == 21 or id == 23 then return 120 end end }
    local rows = C.Rows({ { rec = { s = 5, i = 20, n = "Kit", r = { 21, 2 } }, prof = "Leatherworking", learned = true },
        { rec = { s = 7, i = 22, n = "Unmakeable", r = { 23, 2 } }, prof = "Leatherworking", learned = true } }, leather, {}, {})
    local sh = C.Shuffles(rows, function(id) return id == 21 end)
    eq(#sh, 1, "a chain needs the intermediate to be one you can make"); eq(sh[1].rec.n, "Kit")
end

return T
