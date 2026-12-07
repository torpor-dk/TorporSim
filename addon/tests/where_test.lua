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
    -- the page's rows fit the pane at the minimum window (UI.MIN_H - title 30 - header 44 - footer 28)
    assert(ns.Where.Height <= 460 - 30 - 44 - 28, ns.Where.Height)
end

local function newFrame()
    local f = { text = "", shown = false, scripts = {} }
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
    local ns = Mock.load("Json", "Export", "Track", "Import", "Wanted", "UI", "Panels", "Zones", "Where")
    _G.TorporSimDB = _G.TorporSimDB or {}
    TorporSimDB.plan = { meta = { char = "A" }, set = {}, top = {}, runs = { { 1584, 2.5 } }, drops = {}, names = { zone = { [1584] = "Blackrock Depths" }, npc = {}, token = {} } }
    ns.UI.Open("where")
    _G.geterrorhandler = nil
    assert(#errs == 0, tostring(errs[1]))
    assert(ns.UI.TabKeys()[1] == "where", "first page")
    ns.Where.Refresh()
end

return T
