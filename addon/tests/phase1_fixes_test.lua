-- 4.19 phase 1 small fixes (owner roadmap 2026-12-11): item names that loaded late reach every view (one bus in Panels),
-- gold alignment, truncation, John's input normalisation, the main frame's resize grip and UI scale.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local DAY = 86400
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- a fake frame: any method is a no-op, SetText keeps the text, shown and visible
local function fr()
    return setmetatable({}, { __index = function(t, k)
        if k == "CreateFontString" or k == "CreateTexture" or k == "CreateLine" then return function() return fr() end end
        if k == "GetHeight" or k == "GetWidth" then return function() return 500 end end
        if k == "IsVisible" or k == "IsShown" then return function() return true end end
        if k == "SetText" then return function(self, v) rawset(self, "_text", v) end end
        if k == "GetText" then return function(self) return rawget(self, "_text") end end
        if k == "SetScript" then return function(self, n, fn) rawset(self, "_on" .. n, fn) end end
        if k == "Hide" then return function(self) rawset(self, "_hidden", true) end end
        return function() end
    end })
end

local function browse()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.time = function() return 100 * DAY end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.C_AuctionHouse, _G.C_Timer, _G.C_Item = nil, nil, nil
    return Mock.load("Json", "Panels", "AH", "Market", "Shop", "Browse")
end

-- owner 2026-12-11: Cheap upgrades kept "#10" after the item loaded (the ContinueOnItemLoad callback redrew only Panels' own lists)
local function cheapBody()
    local loaded = {}
    _G.GetItemInfo = function(id) if loaded[id] then return "Helm " .. id, "item:" .. id, 2, 20 end end
    local cbs = {}
    _G.Item = { CreateFromItemID = function(_, id) return { ContinueOnItemLoad = function(_, cb) cbs[id] = cb end } end }
    local ns = browse()
    local B = ns.Browse
    _G.CreateFrame = function() return fr() end
    ns.Market.Detail = function() local d = fr(); rawset(d, "SetItem", function() end); rawset(d, "Resize", function() end); return d end
    local rows = {}
    ns.Panels.NewList = function(_, _, _, _, make, render)
        local l = { update = function(n) for i = 1, n do rows[i] = rows[i] or make(fr()); render(rows[i], i) end end }
        l.fill = function() return l end
        return l
    end
    ns.Planner = { CheapList = function() return { { c = { id = 10, lvl = 20 }, g = 4, price = 5000, per = 8, slot = 1 } } end }
    ns.Level = { PlayerLevel = function() return 22 end }
    ns.AH.Save({ [10] = { min = 4800, qty = 2, mv = 5000 } }, 100 * DAY - 60, "Alliance", nil)
    local pg = B.BuildCheap(fr())
    pg:Refresh()
    eq(rows[1].name:GetText(), "#10", "not loaded yet")
    assert(cbs[10], "the page asked the client for the item")
    loaded[10] = true; cbs[10]() -- only the ContinueOnItemLoad callback, no GET_ITEM_INFO_RECEIVED
    eq(rows[1].name:GetText(), "Helm 10", "the row redraws with the name")
    eq(ns.Panels.Cached(10), "Helm 10", "and the item cache keeps it")
end
function T.test_cheap_upgrades_redraw_names_when_the_item_loads()
    local ok, err = pcall(cheapBody)
    _G.CreateFrame, _G.Item, _G.GetItemInfo = nil, nil, nil
    assert(ok, err)
end

-- John's To-do: an item's facts (name, icon) are read again when its data arrives on either event
function T.test_johns_todo_forgets_facts_of_an_item_that_loaded()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB, _G.C_Timer = {}, {}, nil
    local ns = Mock.load("Json", "Panels", "AH", "Market", "Sell", "PriceRule", "Butler")
    local B = ns.Butler
    B.cache = { key = "none", facts = { [5] = { name = nil } }, plain = { [5] = { name = nil }, [6] = { name = "Kept" } }, advice = {} }
    ns.Panels.ItemLoaded(5)
    eq(B.cache.facts[5], nil); eq(B.cache.plain[5], nil, "item 5 is read again")
    eq(B.cache.plain[6].name, "Kept", "other items stay cached")
end

-- gold: labels left, values right with an 8 px gap; no copper from 10g
function T.test_gold_cells_have_a_gap_and_no_copper_from_10g()
    Mock.reset()
    local ns = Mock.load("Json", "Panels", "Market")
    local M = ns.Market
    for _, cw in ipairs({ 135, 214, 275, 345 }) do
        local cl = M.CellLayout(cw)
        assert(cl.lw + 8 + cl.vw <= cw + 0.5, "an 8 px gap at " .. cw)
    end
    eq(M.Plain(M.Coin(554385)), "55g 43s", "55g: no copper")
    eq(M.Plain(M.Coin(100005)), "10g", "exactly 10g")
    eq(M.Plain(M.Coin(99985)), "9g 99s 85c", "under 10g: copper stays")
end

-- Cheap upgrades' detail: the item is one to buy; the page's own Buy and Add to shopping list act on it, so the detail draws no
-- Post, Cancel or a third buy button over them (UI harness 2026-12-11: "Buy / Add to shopping list" sat on top of those two)
function T.test_cheap_detail_has_no_action_buttons()
    Mock.reset()
    _G.TorporSimDB = {}
    local ns = Mock.load("Json", "Panels", "AH", "Market")
    _G.CreateFrame = function() return fr() end
    local ok, err = pcall(function()
        local v = ns.Market.Detail(fr(), { buy = true })
        assert(rawget(v.post, "_hidden"), "no Post / buy button in the detail")
        assert(rawget(v.cancel, "_hidden"), "no Cancel")
        eq(ns.Market.Detail(fr(), {}).post:GetText(), "Post", "the Market's own detail still posts")
    end)
    _G.CreateFrame = nil
    assert(ok, err)
end

-- Dungeons & Raids, narrow pane: every mode button holds its label ("Attuneme..." at 84 px)
function T.test_journal_nav_buttons_fit_their_labels()
    Mock.reset()
    _G.TorporSimDB = {}
    local ns = Mock.load("Json", "Panels", "JournalView")
    for _, l in ipairs({ "Dungeons", "Raids", "History", "Attunements", "PvP" }) do
        assert(ns.JournalView.NavButtonW(l) >= #l * 7 + 12, l .. " fits")
    end
    assert(ns.JournalView.NavButtonW("Attunements") > 84, "wider than the old fixed button")
end

-- Characters header: "Online now · zone · 87% rested" is one line that ends at the frame edge, never wrapping onto the XP bar
function T.test_characters_where_line_never_wraps_onto_the_xp_bar()
    Mock.reset()
    local made = {}
    local function nf()
        local f = { pts = {}, wrap = true }
        return setmetatable(f, { __index = function(_, k)
            if k == "SetText" then return function(x, v) x.text = v end end
            if k == "SetPoint" then return function(x, p) x.pts[#x.pts + 1] = p end end
            if k == "SetWordWrap" then return function(x, v) x.wrap = v end end
            if k == "GetStringWidth" then return function() return 90 end end
            if k == "SetWidth" then return function(x, v) x.w = v end end
            if k == "CreateFontString" or k == "CreateTexture" then return function() local x = nf(); made[#made + 1] = x; return x end end
            if k == "GetChecked" or k == "IsShown" then return function() return false end end
            return function(x) return x end
        end })
    end
    _G.time = function() return 1000000 end
    _G.CreateFrame = function() return nf() end
    _G.UIParent, _G.UISpecialFrames, _G.SlashCmdList, _G.TorporSimCharDB, _G.C_Timer = nf(), {}, {}, nil, nil
    _G.UnitXP, _G.UnitXPMax, _G.GetXPExhaustion = function() return 300 end, function() return 1000 end, function() return 870 end
    _G.GetRealZoneText = function() return "Ironforge" end
    local ok, err = pcall(function()
        local ns = Mock.load("Json", "Export", "Track", "Import", "Wanted", "UI", "Panels", "ArmoryView")
        _G.TorporSimDB = {}
        assert(loadfile(Mock.addon_dir .. "/Chars.lua"))("TorporSim", ns)
        ns.UI.Open("chars")
        local where
        for _, f in ipairs(made) do
            local t = tostring(f.text or "")
            if t:find("Online now", 1, true) and t:find("rested", 1, true) then where = f end
        end
        assert(where, "the header's where line")
        eq(where.wrap, false, "one line")
        local right = false
        for _, p in ipairs(where.pts) do if p == "RIGHT" then right = true end end
        assert(right, "ends at the frame's right edge")
    end)
    _G.CreateFrame, _G.UIParent, _G.time, _G.UnitXP, _G.UnitXPMax, _G.GetXPExhaustion, _G.GetRealZoneText = nil, nil, nil, nil, nil, nil, nil
    _G.TorporSimDB = nil
    assert(ok, err)
end

-- John reads "Coldbringer ?" as "Coldbringer?": trimmed, whitespace collapsed, no space before punctuation, before lookup and send
function T.test_john_normalises_the_question()
    Mock.reset()
    _G.TorporSimDB = {}
    local ns = Mock.load("Json", "John")
    local J = ns.John
    eq(J.Normalize("  Coldbringer ?  "), "Coldbringer?")
    eq(J.Normalize("where   is\tthe  trainer , John !"), "where is the trainer, John!")
    eq((J.Links("  Coldbringer ?")), "Coldbringer?", "the send path")
    eq((J.Links("drops |cff1eff00|Hitem:123::|h[Blade]|h|r ?")), "drops [Blade]?", "with an item link")
end

-- the main window's scale: 50 % to 150 %, a Settings button steps it 10 % and wraps, saved in TorporSimDB.ui.scale
function T.test_ui_scale_50_to_150_and_settings_step()
    Mock.reset()
    _G.TorporSimDB, _G.CreateFrame = {}, nil
    local ns = Mock.load("Json", "UI", "Settings")
    local U, S = ns.UI, ns.Settings
    eq(U.SetScale(0.2), 0.5); eq(U.SetScale(9), 1.5); eq(TorporSimDB.ui.scale, 1.5, "saved")
    eq(S.StepScale(1), 0.5, "150 % up wraps to 50 %")
    eq(S.StepScale(-1), 1.5, "50 % down wraps to 150 %")
    U.SetScale(1); eq(S.StepScale(1), 1.1); eq(S.StepScale(-1), 1); eq(TorporSimDB.ui.scale, 1)
end

return T
