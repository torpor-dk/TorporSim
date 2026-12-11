-- Market > Stats: the chart model (range, lowest point, average shown), the hover line, learning text, heat colours, the item list.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local DAY, H = 86400, 3600
local NOW = 1765000000 - 1765000000 % DAY + 10 * H

local function setup()
    Mock.reset()
    _G.time = function() return NOW end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetItemInfo = function() return nil end
    _G.TorporSimDB = {}
    return Mock.load("Json", "AH", "PriceHistory", "Market", "MarketStats")
end
local function plain(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

function T.test_chart_model_range_low_and_average()
    local ns = setup()
    local S = ns.MarketStats
    local pts = {
        { at = NOW - 40 * DAY, min = 50, qty = 1, daily = true },
        { at = NOW - 3 * DAY, min = 200, qty = 10 },
        { at = NOW - 2 * DAY, min = 100, qty = 30 },
        { at = NOW - H, min = 150, qty = 20 },
    }
    local m = S.Model(pts, 7, NOW)
    assert(#m.pts == 3 and m.lo == 100 and m.hi == 200 and m.low == 2 and m.avg == 150 and m.qmax == 30)
    local all = S.Model(pts, false, NOW)
    assert(#all.pts == 4 and all.lo == 50 and all.low == 1)
    assert(#S.Model(pts, 1, NOW).pts == 1)
end

function T.test_hover_line()
    local ns = setup()
    local S = ns.MarketStats
    local at = os.time({ year = 2026, month = 12, day = 5, hour = 21 }) -- a Saturday, 9pm local
    local s = plain(S.Tip({ at = at, min = 188, qty = 18781 }, 176))
    assert(s == "Sat 9pm, cheapest listed 1s 88c, listed 18,781, average shown 1s 76c", s)
end

function T.test_learning_and_best_times()
    local ns = setup()
    local S = ns.MarketStats
    assert(S.LearnText(3, 2) == "learning (3 of 8 hours, 2 of 5 days)")
    assert(S.LearnText(8, 5) == nil)
    assert(S.BestText({ wday = 3, hour = 3 }) == "Buy Tue 3am" and S.BestText({ wday = 1, hour = 12 }) == "Buy Sun 12pm")
end

function T.test_heat_colours_green_cheap_gold_dear()
    local ns = setup()
    local S = ns.MarketStats
    local g, y = S.HeatColor(0.8, 0.8, 1.2), S.HeatColor(1.2, 0.8, 1.2)
    assert(g[2] > g[1] and y[1] > y[3] and y[2] > y[3], "green low, gold high")
    assert(S.HeatColor(nil)[4] == 1, "no data: dark cell")
end

function T.test_item_list_from_book_and_sales_with_prices()
    local ns = setup()
    local S, P = ns.MarketStats, ns.PriceHistory
    ns.AH.Save({ [7] = { min = 90, median = 95, qty = 4, mv = 92 } }, NOW - H, "Alliance")
    P.Outcome({ k = "sold", id = 8, q = 1, u = 50, at = NOW - DAY })
    local items = S.Items("Alliance", "", function(id) return "Item" .. id end)
    assert(#items == 2 and items[1].id == 7 and items[1].price == 90 and items[2].id == 8 and items[2].price == nil)
    assert(P.Last(7, "Alliance").min == 90, "the newest point from the string's tail")
    assert(#S.Items("Alliance", "item8", function(id) return "Item" .. id end) == 1)
    local perDay, qw, cw = S.SoldNumbers(8, NOW)
    assert(math.abs(perDay - 1 / 14) < 1e-9 and qw == 1 and cw == 50)
    local days = S.Days({ { at = NOW - DAY, min = 5 }, { at = NOW - DAY + 60, min = 3 } }, 90, NOW)
    assert(#days == 90 and days[89].min == 3 and days[90].min == nil)
end

function T.test_silk_cloth_found_with_names_loading_later()
    local ns = setup()
    local S, P = ns.MarketStats, ns.PriceHistory
    local st = ns.AH.Store("Alliance")
    for d = 5, 1, -1 do P.Record(st, { [4306] = { min = 50 + d, qty = 900 }, [4305] = { min = 900, qty = 20 } }, NOW - d * DAY) end
    ns.AH.Save({ [4339] = { min = 2000, qty = 3 } }, NOW, "Alliance") -- the newest scan: only the robe
    local known = { [4305] = "Bolt of Silk Cloth", [4339] = "Black Mageweave Robe" } -- Silk Cloth not cached yet
    local function raw(id) return known[id] end
    local ix = S.BuildIndex("Alliance")
    assert(#ix.list == 3, "every item with history, not only the newest scan's")
    local hits = S.Search(ix, "silk clot", raw)
    assert(#hits == 1 and hits[1].id == 4305)
    known[4306] = "Silk Cloth" -- the name arrives
    hits = S.Search(ix, "Silk Clot", raw)
    assert(#hits == 2 and hits[1].name == "Bolt of Silk Cloth" and hits[2].name == "Silk Cloth", hits[2] and hits[2].name)
    assert(#S.Search(ix, "", raw) == 3)
end

function T.test_thin_history_says_so_and_keeps_the_range()
    local ns = setup()
    local S = ns.MarketStats
    local m = S.Model({ { at = NOW - 2 * H, min = 5, qty = 1 }, { at = NOW - H, min = 6, qty = 1 } }, 7, NOW)
    assert(m.t0 == NOW - 7 * DAY and m.t1 == NOW, "the axis is the chosen 7 days")
    assert(m.thin and m.thin:find("Not enough history for 7d yet: 2 scans, ", 1, true), m.thin)
    local full = {}
    for d = 6, 0, -1 do full[#full + 1] = { at = NOW - d * DAY, min = 5, qty = 1 } end
    assert(S.Model(full, 7, NOW).thin == nil)
    assert(S.Model(full, false, NOW).t0 == NOW - 6 * DAY, "All: the points' span")
end

local function newFrame()
    local f = { text = "", shown = true, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "IsVisible" or k == "IsShown" then return function() return true end end
        if k == "GetHeight" or k == "GetWidth" or k == "GetStringHeight" then return function() return 700 end end
        if k == "CreateFontString" or k == "CreateTexture" or k == "CreateLine" then return function() return newFrame() end end
        return function(s) return s end
    end })
end
function T.test_page_builds_and_paints_with_a_fake_client()
    Mock.reset()
    local cf = _G.CreateFrame
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent = newFrame()
    _G.time = function() return NOW end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetItemInfo = function(id) return "Item" .. tostring(id), nil, 1 end
    _G.TorporSimDB = {}
    local ok, err = pcall(function()
        local ns = Mock.load("Json", "UI", "Panels", "AH", "PriceHistory", "Market", "MarketStats")
        for d = 20, 0, -1 do ns.AH.Save({ [7] = { min = 90 + d, median = 95, qty = 40 - d, mv = 92 } }, NOW - d * DAY, "Alliance") end
        ns.PriceHistory.Outcome({ k = "sold", id = 7, q = 2, u = 120, at = NOW - DAY })
        local pg = assert(ns.MarketStats.Build(newFrame()))
        pg:Refresh()
        for _, r in ipairs(ns.MarketStats.RANGES) do ns.MarketStats.SetRange(r[1]); pg:Paint() end
        -- typing 8 letters fast runs one search, 0.3 s after the last
        local timers = {}
        _G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
        local n0 = ns.MarketStats.searchCount
        for i = 1, 8 do pg.eb:SetText(("silk clo"):sub(1, i)); pg.eb.scripts.OnTextChanged(pg.eb) end
        assert(ns.MarketStats.searchCount == n0, "no search while typing")
        for _, fn in ipairs(timers) do fn() end
        assert(ns.MarketStats.searchCount == n0 + 1, "one search: " .. (ns.MarketStats.searchCount - n0))
        _G.C_Timer = nil
    end)
    _G.CreateFrame = cf
    assert(ok, err)
end

return T
