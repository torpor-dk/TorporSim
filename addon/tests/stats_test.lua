-- Progress.lua: in-game achievements and statistics (only when the client has the API). Fake client by default.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function setup()
    Mock.reset()
    for _, k in ipairs({ "GetCategoryList", "GetStatisticsCategoryList", "GetCategoryNumAchievements", "GetAchievementInfo", "GetStatistic", "GetCategoryInfo" }) do _G[k] = nil end
    return Mock.load("Progress")
end

function T.test_export_achievements_and_stats_when_api_present()
    local ns = setup()
    local items = { [1] = { { 10, "Level 10", 10, true, 11, 4, 26 }, { 11, "Level 20", 10, false } }, [7] = { { 300, "Total deaths" }, { 301, "Fish caught" }, { 302, "Bad" } } }
    _G.GetCategoryList = function() return { 1 } end
    _G.GetStatisticsCategoryList = function() return { 7 } end
    _G.GetCategoryInfo = function(c) return c == 7 and "Deaths" or "General" end
    _G.GetCategoryNumAchievements = function(c) return #items[c] end
    _G.GetAchievementInfo = function(c, i) return unpack(items[c][i]) end
    _G.GetStatistic = function(id) return ({ [300] = "1,234", [301] = "7", [302] = "--" })[id] end
    local p = ns.Progress.Export()
    assert(#p.achievements == 2 and p.achievements[1].id == 10 and p.achievements[1].done == true and p.achievements[1].at == "2026-11-04")
    assert(p.achievements[2].done == false and p.achievements[2].at == nil)
    assert(#p.stats == 2 and p.stats[1].cat == "Deaths" and p.stats[1].name == "Total deaths" and p.stats[1].qty == 1234 and p.stats[2].qty == 7)
end

function T.test_absent_api_no_field()
    local ns = setup()
    local p = ns.Progress.Export()
    assert(p == nil or (p.achievements == nil and p.stats == nil))
    _G.GetCategoryList = function() error("boom") end
    _G.GetStatisticsCategoryList = function() return { 1 } end
    _G.GetCategoryNumAchievements = function() error("boom") end
    p = ns.Progress.Export()
    assert(p == nil or (p.achievements == nil and p.stats == nil))
end

return T
