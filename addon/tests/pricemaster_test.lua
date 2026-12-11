-- PriceHistory + the guild master history (TorporSim_Guild/PriceMaster.lua, written by TorporSync): source "guild" beneath our own points.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local DAY = 86400
local NOW = 1765000000 - 1765000000 % DAY + 10 * 3600
local TODAY = math.floor(NOW / DAY)
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function setup(master)
    Mock.reset()
    _G.time = function() return NOW end
    _G.InCombatLockdown = function() return false end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetItemInfo = function() return nil end
    _G.TorporSimDB = {}
    _G.TorporSimPriceMaster = master
    return Mock.load("Json", "Export", "AH", "PriceHistory")
end
local function day(P, d, mn, avg, mx, n) return P.E36(d) .. "," .. P.E36(mn) .. "," .. P.E36(avg) .. "," .. P.E36(mx) .. "," .. P.E36(avg) .. ",3," .. P.E36(n) .. ";" end

function T.test_master_fills_history_beneath_own_points()
    local ns = setup()
    local P = ns.PriceHistory
    _G.TorporSimPriceMaster = { v = 1, realm = "", ah = { Alliance = { [13446] = day(P, TODAY - 100, 100, 120, 150, 4) .. day(P, TODAY - 50, 200, 210, 220, 2) .. day(P, TODAY, 999, 999, 999, 9) } } }
    -- no own data at all: the guild's history, oldest first, source "guild"
    local r = P.Range(13446, "Alliance")
    eq(#r, 3); eq(r[1].source, "guild"); eq(r[1].daily, true); eq(r[1].min, 100); eq(r[2].avg, 210)
    -- one own scan today: today's own point wins, the guild's older days stay beneath it
    P.Record({ ah = "Alliance", realm = "PvP" }, { [13446] = { min = 500, median = 505, qty = 2, mv = 502 } }, NOW)
    r = P.Range(13446, "Alliance")
    eq(#r, 3, "guild days 100 and 50 ago + our scan"); eq(r[3].source, nil, "own point"); eq(r[3].min, 500)
    assert(r[1].at < r[2].at and r[2].at < r[3].at, "oldest first")
    -- Stats over all of it: weighted by scans (guild n 4 + 2, ours 1)
    local s = P.Stats(13446, "Alliance")
    eq(s.n, 7); eq(s.min, 100); eq(s.max, 500)
    -- a window: only the last 60 days
    eq(#P.Range(13446, "Alliance", NOW - 60 * DAY), 3, "the point of day -100 stands for its span up to day -50, inside the window")
    -- a weekly guild point (days 30..36 ago) gives way to one own day inside its week
    _G.TorporSimPriceMaster.ah.Alliance[7] = day(P, TODAY - 36, 50, 50, 50, 7) .. day(P, TODAY - 29, 60, 60, 60, 7)
    eq(#P.Range(7, "Alliance"), 2)
    _G.TorporSimDB.ph.ah[_G.GetRealmName() .. "-Alliance"][7] = { d = P.E36(TODAY - 33) .. ",9,9,9,9,1,1;" }
    local r7 = P.Range(7, "Alliance")
    eq(#r7, 2, "own day + the next guild week"); eq(r7[1].min, 9); eq(r7[2].source, "guild")
    -- recent guild days are single days: an own scan in a gap hides none of them
    _G.TorporSimPriceMaster.ah.Alliance[8] = day(P, TODAY - 6, 1, 1, 1, 1) .. day(P, TODAY - 2, 2, 2, 2, 1)
    _G.TorporSimDB.ph.ah[_G.GetRealmName() .. "-Alliance"][8] = { d = P.E36(TODAY - 4) .. ",9,9,9,9,1,1;" }
    eq(#P.Range(8, "Alliance"), 3)
    -- a window starting inside a guild week still shows that week
    eq(#P.Range(7, "Alliance", (TODAY - 31) * DAY), 1)
    -- another AH or item: nothing
    eq(#P.Range(13446, "Horde"), 0); eq(#P.Range(1, "Alliance"), 0)
end

function T.test_master_of_another_realm_type_is_ignored_and_bad_shapes_are_safe()
    local ns = setup()
    local P = ns.PriceHistory
    _G.GetRealmName = function() return "PvP" end
    _G.TorporSimPriceMaster = { realm = "pve", ah = { Alliance = { [5] = day(P, TODAY - 3, 1, 1, 1, 1) } } }
    eq(#P.Range(5, "Alliance"), 0, "a PvE guild's prices are not ours")
    _G.TorporSimPriceMaster.realm = "pvp"
    eq(#P.Range(5, "Alliance"), 1)
    for _, bad in ipairs({ "x", { ah = "x" }, { ah = { Alliance = "x" } }, { ah = { Alliance = { [5] = 7 } } }, { ah = { Alliance = { [5] = "garbage;;,," } } } }) do
        _G.TorporSimPriceMaster = bad
        eq(#P.Range(5, "Alliance"), 0)
    end
    _G.TorporSimPriceMaster, _G.GetRealmName = nil, nil
end

function T.test_rollup_tags_days_with_scans_not_ours()
    local ns = setup()
    local P = ns.PriceHistory
    local old = NOW - 20 * DAY
    local r = { r = P.E36(old) .. ",64,64,1,64;" .. P.E36(old + 3600) .. ",c8,c8,1,c8,gBo;" .. P.E36(old + DAY) .. ",64,64,1,64;" .. P.E36(old + DAY + 60) .. ",64,64,1,64,i;" .. P.E36(old + 2 * DAY) .. ",64,64,1,64;" }
    P.Rollup(r, NOW)
    local d = P.ParseDaily(r.d)
    eq(#d, 3); eq(d[1].mixed, true, "a guildmate's scan in it"); eq(d[2].mixed, true, "an imported scan in it"); eq(d[3].mixed, nil, "all ours")
    assert(r.d:find(",m;") and select(2, r.d:gsub(",m;", "")) == 2, r.d)
end

return T
