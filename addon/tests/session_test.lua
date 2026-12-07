-- Session.lua: session tracker, records, parent timer, exported history.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local realprint = print
local clock, xp, xpmax, money, said

local function setup()
    Mock.reset()
    clock, xp, xpmax, money, said = 1000000, 0, 1000, 5000, {}
    _G.time = function() return clock end
    _G.UnitXP = function() return xp end
    _G.UnitXPMax = function() return xpmax end
    _G.GetXPExhaustion = function() return 300 end
    _G.GetMoney = function() return money end
    _G.CreateFrame, _G.TorporSimCharDB = nil, nil
    _G.print = function(m) said[#said + 1] = m end
    local ns = Mock.load("Session", "Progress")
    ns.Session.OnEvent("PLAYER_ENTERING_WORLD")
    return ns, ns.Session
end
local function gainxp(S, n) xp = xp + n; S.OnEvent("PLAYER_XP_UPDATE") end
local function joined() return table.concat(said, "\n") end

function T.test_session_xp_rate_and_ttl()
    local _, S = setup()
    clock = clock + 1800; gainxp(S, 250)
    local r = S.Stats()
    assert(r.xp == 250 and r.xph == 500, tostring(r.xph))
    assert(r.ttl == math.floor((1000 - 250) / 500 * 3600), tostring(r.ttl))
    assert(r.rested == 30 and r.pct == 25)
    xp, xpmax = 100, 2000; S.OnEvent("PLAYER_LEVEL_UP"); S.OnEvent("PLAYER_XP_UPDATE") -- 250 -> level up -> 100: +750+100
    assert(S.Stats().xp == 1100 and S.Stats().levels == 1)
end

function T.test_money_delta()
    local _, S = setup()
    money = 8000; S.OnEvent("PLAYER_MONEY")
    money = 7000; S.OnEvent("PLAYER_MONEY")
    local r = S.Stats()
    assert(r.gain == 3000 and r.spent == 1000 and r.net == 2000)
end

function T.test_records_and_new_record_line()
    local _, S = setup()
    _G.TorporSimCharDB = { session = { records = { xph = 100, gold = 10, longest = 99999 } } }
    clock = clock + 600; gainxp(S, 500)
    money = 6000; S.OnEvent("PLAYER_MONEY")
    S.CheckRecords(); S.CheckRecords()
    local j = joined()
    local _, n = j:gsub("New record!", "")
    assert(n == 2, j) -- xph + gold; longest not beaten; once each
    assert(_G.TorporSimCharDB.session.records.xph == 3000)
end

function T.test_last_session_export_bounded()
    local ns, S = setup()
    for i = 1, 30 do S.OnEvent("CHAT_MSG_LOOT", "You receive loot: |cff0070dd|Hitem:" .. i .. ":0|h[X]|h|r.") end
    S.OnEvent("CHAT_MSG_LOOT", "You receive loot: |cffffffff|Hitem:99:0|h[Grey]|h|r.")
    S.OnEvent("CHAT_MSG_LOOT", "Bob receives loot: |cff0070dd|Hitem:98:0|h[X]|h|r.")
    S.OnEvent("QUEST_TURNED_IN"); S.OnEvent("PLAYER_DEAD")
    clock = clock + 300; S.Tick()
    local l = ns.Progress.Export().lastSession
    assert(#l.loot == 20 and l.loot[1].q == 3 and l.loot[20].id == 30, #l.loot)
    assert(l.quests == 1 and l.deaths == 1 and l.durationS == 300 and l.start == 1000000)
end

function T.test_session_history_capped_60_and_short_skipped()
    local ns, S = setup()
    clock = clock + 60; S.Finish()
    assert(ns.Progress.Export().sessions == nil)
    for i = 1, 65 do
        S.Begin(); clock = clock + 200; gainxp(S, 1); S.Finish()
    end
    local h = ns.Progress.Export().sessions
    assert(#h == 60 and h[60].durationS == 200 and h[60].xp == 1 and h[1].start and not h[1].loot)
end

function T.test_parent_timer_warning_and_end()
    local _, S = setup()
    S.SetTimer(30)
    clock = clock + 1000; S.Tick()
    assert(not joined():find("5 minutes left"))
    clock = clock + 500; S.Tick(); S.Tick()
    local _, n = joined():gsub("5 minutes left", "")
    assert(n == 1, joined())
    assert(not joined():find("Time's up"))
    clock = clock + 400; S.Tick()
    assert(joined():find("Time's up, hero"), joined())
    S.Tick()
    local _, m = joined():gsub("Time's up", "")
    assert(m == 1)
end

function T.test_toc_order()
    local text = assert(io.open(Mock.addon_dir .. "/TorporSim.toc")):read("*a")
    assert(text:find("Calendar.lua\r?\nSession.lua\r?\nTips.lua\r?\nProgress.lua"), "Session, Tips after Calendar")
end

for k, f in pairs(T) do T[k] = function() local ok, e = pcall(f); _G.print = realprint; if not ok then error(e, 0) end end end -- tests stub print
return T
