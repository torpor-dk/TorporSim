-- "Where next": W.WhereToQuest must match the site's whereToQuest (fixture made by tools/where-fixture.mjs from the JS), the
-- plan's dungeons rank by expected upgrade, the page follows a level-up and fits the pane at the minimum window.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local here = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".")

local function setup()
    Mock.reset()
    _G.CreateFrame = nil
    return Mock.load("Json", "Zones", "Where")
end

function T.test_where_to_quest_matches_the_site()
    local ns = setup()
    local fx = dofile(here .. "/fixtures/where_next.lua")
    assert(#fx >= 10)
    for _, c in ipairs(fx) do
        local r = ns.Where.WhereToQuest(ns.Zones, c.level, { faction = c.faction })
        local tag = c.faction .. " " .. c.level
        assert((r.endgame or false) == c.endgame and #r.zones == #c.zones, tag .. ": " .. #r.zones .. " vs " .. #c.zones)
        for i, z in ipairs(c.zones) do
            local g = r.zones[i]
            assert(g.name == z.name and g.hub == z.hub and g.why == z.why and g.levels[1] == z.min and g.levels[2] == z.max,
                tag .. " #" .. i .. ": " .. g.name .. "/" .. tostring(g.hub) .. " vs " .. z.name .. "/" .. tostring(z.hub))
        end
    end
    assert(#ns.Where.WhereToQuest(ns.Zones, 0).zones == 0 and #ns.Where.WhereToQuest(nil, 20).zones == 0)
end

function T.test_dungeons_ranked_by_expected_upgrade_without_zone_zero()
    local ns = setup()
    ns.Instances = { [2017] = { "Scholomance", {} } }
    local d = ns.Where.Dungeons({ runs = { { 0, 9 }, { 1584, 2.5 }, { 2017, 4 } }, names = { zone = { [1584] = "Blackrock Depths" } } })
    assert(#d == 2 and d[1].name == "Scholomance" and d[2].name == "Blackrock Depths", d[1].name)
end

function T.test_level_up_event_level_wins_and_page_fits()
    Mock.reset()
    local handler
    _G.CreateFrame = function()
        return setmetatable({}, { __index = function(_, k)
            if k == "SetScript" then return function(_, n, fn) if n == "OnEvent" then handler = fn end end end
            return function() end
        end })
    end
    _G.UnitLevel = function() return 24 end
    local ns = Mock.load("Json", "Zones", "Where")
    local before = ns.Where.Now().zones[1].name
    handler(nil, "PLAYER_LEVEL_UP", 31)
    local after = ns.Where.Now()
    assert(after.zones[1] and after.zones[1].name ~= before, before)
end

function T.test_card_models_columns_and_item_tiles()
    Mock.reset()
    _G.CreateFrame = nil
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function(q) return q == 1 end }
    local ns = Mock.load("Json", "Zones", "Journal", "Where")
    local W = ns.Where
    assert(W.Cols(560, 250) == 2 and W.Cols(800, 250) == 3 and W.Cols(1200, 250) == 3 and W.Cols(100, 250) == 1)
    -- plan dungeons -> journal cards with quests, wanted badge and the expected gain; a plan name without guild data keeps name + gain
    local p = { runs = { { 1584, 40.84 }, { 77, 2 } }, names = { zone = { [1584] = "Blackrock Depths", [77] = "Nowhere" } } }
    local insts = { { n = "Blackrock Depths", lv = "52-60", b = { { n = "Eviscerator", l = { { id = 9 } } } }, q = { { id = 1 }, { id = 2 } } } }
    local m = { instances = { { name = "Blackrock Depths", bosses = { { name = "Eviscerator", items = { { id = 9, owned = false } } } } } } }
    local c = W.DungeonCards(p, insts, m)
    assert(#c == 2 and c[1].name == "Blackrock Depths" and c[1].lv == "52-60" and c[1].done == 1 and c[1].total == 2)
    assert(c[1].extra == "+40.8 EP expected" and c[1].wanted.total == 1 and c[1].plan == "Blackrock Depths", c[1].extra)
    assert(c[2].name == "Nowhere" and c[2].lv == "" and not c[2].wanted)
    assert(#W.DungeonCards(p, nil, nil) == 2, "no guild data: still the plan's list")
    -- zones -> cards: LV, hub + why on the small line, quest count from zq
    local z = W.ZoneCards({ zones = { { name = "Feralas", levels = { 44, 52 }, hub = "Feathermoon Stronghold", why = "Contested zone (PvP realm); right at your level", nearby = {} } } },
        { Feralas = { {}, {}, {} } })
    assert(z[1].lv == "44-52" and z[1].quests == 3 and z[1].note == "Feathermoon Stronghold\nContested zone (PvP realm) - right at your level", z[1].note)
    assert(W.ZoneCards({ zones = { { name = "X", levels = { 1, 2 }, why = "a", nearby = {} } } }, nil)[1].quests == nil)
    -- all unowned world drops, our AH price first, else TSM
    local t = W.ItemTiles({ world = { items = { { id = 1, owned = true }, { id = 2, price = 500, boe = true }, { id = 3, text = "World drop" }, { id = 4 } } } },
        function(id) return id == 3 and { market = 777 } or nil end)
    assert(#t == 3 and t[1].priceSrc == "AH" and t[2].price == 777 and t[2].priceSrc == "TSM" and t[3].price == nil)
end

local texts = {}
local function newFrame()
    local f = { text = "", shown = false, scripts = {} }
    texts[#texts + 1] = f
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        if k == "ScrollBar" then return nil end
        return function(s) return s end
    end })
end

function T.test_page_builds_and_renders_three_areas()
    Mock.reset()
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent, _G.Minimap, _G.UISpecialFrames, _G.SlashCmdList, _G.GameTooltip = newFrame(), nil, {}, {}, nil
    _G.UnitLevel = function() return 31 end
    local errs = {}
    _G.geterrorhandler = function() return function(e) errs[#errs + 1] = e end end
    local ns = Mock.load("Json", "Export", "Track", "Import", "Wanted", "UI", "Panels", "Zones", "Where", "Journal", "JournalView")
    _G.TorporSimDB = _G.TorporSimDB or {}
    TorporSimDB.plan = { meta = { char = "A" }, set = {}, top = {}, runs = { { 1584, 2.5 } }, drops = {}, names = { zone = { [1584] = "Blackrock Depths" }, npc = {}, token = {} } }
    ns.UI.Open("where")
    ns.Where.Refresh()
    _G.geterrorhandler = nil
    assert(#errs == 0, tostring(errs[1]))
    local txt = {}
    for _, f in ipairs(texts) do txt[#txt + 1] = tostring(f.text) end
    txt = table.concat(txt, "\n")
    assert(txt:find("Blackrock Depths", 1, true) and txt:find("+2.5 EP expected", 1, true) and txt:find("Questing zones for level 31", 1, true), txt)
    assert(ns.UI.TabKeys()[1] == "where", "first page")
    ns.Where.Refresh()
end

return T
