-- AH scan (AH.lua) and professions (Professions.lua): aggregation, the scan flow on both client APIs, history, chunking, and
-- the strings decoded by aggro.torpor.dk's own decoder (aggro-guild server/providers/addon.js parseAddon, run with node).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local said, realprint = {}, print
-- the addon's chat lines are recorded (not printed); everything else (the runner) prints as usual
_G.print = function(s, ...) if type(s) == "string" and s:find("^TorporSim") then said[#said + 1] = s else realprint(s, ...) end end
local PROF_API = { "GetTradeSkillLine", "GetNumTradeSkills", "GetTradeSkillInfo", "GetTradeSkillRecipeLink", "GetTradeSkillItemLink",
    "GetCraftDisplaySkillLine", "GetNumCrafts", "GetCraftInfo", "GetCraftItemLink", "GetNumSkillLines", "GetSkillLineInfo" }
local function setup(over)
    Mock.reset(over)
    for k in pairs(said) do said[k] = nil end
    for _, k in ipairs(PROF_API) do _G[k] = nil end
    _G.InCombatLockdown = function() return false end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.C_AuctionHouse, _G.QueryAuctionItems, _G.GetNumAuctionItems, _G.GetAuctionItemInfo, _G.CanSendAuctionQuery = nil, nil, nil, nil, nil
    _G.TorporSimCharDB = nil
    _G.GetMinimapZoneText, _G.GetSubZoneText, _G.GetZoneText = nil, nil, nil
    T.clock = 1765000000
    _G.time = function() return T.clock end
    return Mock.load("Json", "Export", "Import", "Professions", "AH")
end
local function heard(sub) for _, s in ipairs(said) do if s:find(sub, 1, true) then return true end end return false end

-- rows: {itemId, count, buyout (whole stack, 0 = bid only)}
local function classic(rows)
    local asked
    _G.CanSendAuctionQuery = function() return true, true end
    _G.QueryAuctionItems = function(...) asked = select(7, ...) end
    _G.GetNumAuctionItems = function() return #rows, #rows end
    _G.GetAuctionItemInfo = function(_, i)
        local r = rows[i]
        return "Item", 1, r[2], 1, true, 1, nil, 1, 1, r[3], 0, false, nil, "x", "x", 0, r[1], true
    end
    return function() return asked end
end

function T.test_median_and_qty()
    local ns = setup()
    local A, acc = ns.AH, {}
    A.Add(acc, 1, 1, 10); A.Add(acc, 1, 1, 20); A.Add(acc, 1, 1, 30)       -- 10,20,30 -> 20
    A.Add(acc, 2, 1, 10); A.Add(acc, 2, 1, 20)                            -- tie -> lower: 10
    A.Add(acc, 3, 5, 50); A.Add(acc, 3, 1, 100)                           -- stack of 5 at 10 each + 1 at 100 -> 10
    A.Add(acc, 4, 20, 0)                                                  -- bid only: no price
    A.Add(acc, 5, 3, 10); A.Add(acc, 5, 2, 0)                             -- 10/3 -> 3 per unit; qty counts the bid-only stack
    A.Add(acc, 6, Mock.SECRET, 99); A.Add(acc, 6, 1, Mock.SECRET)         -- secret: count skipped, buyout read as absent
    local s = A.Summarize(acc)
    assert(s[1].min == 10 and s[1].median == 20 and s[1].qty == 3, "item 1")
    assert(s[2].median == 10, "item 2 lower median")
    assert(s[3].min == 10 and s[3].median == 10 and s[3].qty == 6, "item 3 weighted")
    assert(s[4] == nil, "bid-only item has no price")
    assert(s[5].min == 3 and s[5].qty == 5, "item 5")
    assert(s[6] == nil, "secret values never priced")
end

function T.test_classic_getall_scan_saves_and_respects_cooldown()
    local ns = setup()
    local A = ns.AH
    local rows = {}
    for i = 1, 1203 do rows[i] = { 100 + i % 7, 2, 40 + i % 7 * 10 } end
    local asked = classic(rows)
    A.Command("")
    assert(heard("no scan yet"), "closed AH, nothing scanned")
    A.OnEvent("AUCTION_HOUSE_SHOW")
    _G.InCombatLockdown = function() return true end
    A.Command("")
    assert(heard("not in combat"))
    _G.InCombatLockdown = function() return false end
    A.Command("")
    assert(asked() == true, "QueryAuctionItems getAll flag")
    assert(A.Running())
    A.OnEvent("AUCTION_ITEM_LIST_UPDATE")
    _G.InCombatLockdown = function() return true end
    A.Step() -- combat: no work
    _G.InCombatLockdown = function() return false end
    local steps = 0
    while A.Running() do A.Step(); steps = steps + 1 end
    assert(steps == 3, "500 rows per step: " .. steps)
    local st = _G.TorporSimDB.ah["Realm-Alliance"]
    assert(st.realm == "Realm" and st.faction == "Alliance" and st.at == T.clock)
    local it = st.items[100] -- i % 7 == 0: 2 per stack at 40 -> 20 per unit
    assert(it.min == 20 and it.median == 20 and it.qty == 2 * 171, it.qty)
    assert(#st.hist[100] == 1)
    -- cooldown: the next full scan only after 15 min, the last scan is shown meanwhile
    T.clock = T.clock + 60
    A.Command("")
    assert(heard("the next full scan is allowed in 14:00"), table.concat(said, "|"))
    assert(not A.Running())
end

function T.test_neutral_auction_house_kept_apart()
    local ns = setup()
    local A = ns.AH
    A.Save({ [7] = { min = 10, median = 10, qty = 1 } }, T.clock - 86400) -- yesterday's alliance scan
    _G.GetMinimapZoneText = function() return "Booty Bay" end
    classic({ { 7, 1, 500 } })
    A.OnEvent("AUCTION_HOUSE_SHOW"); A.Command(""); A.OnEvent("AUCTION_ITEM_LIST_UPDATE")
    while A.Running() do A.Step() end
    assert(heard("Neutral auction house scan done"), table.concat(said, "|"))
    local db = _G.TorporSimDB.ah
    assert(db["Realm-Neutral"].items[7].min == 500 and #db["Realm-Neutral"].hist[7] == 1, "neutral scan + its own history")
    assert(db["Realm-Alliance"].items[7].min == 10 and #db["Realm-Alliance"].hist[7] == 1, "alliance scan untouched")
    local t = ns.JsonDecode(assert(ns.UnpackString(A.Strings()[1], { "TSIM-AH1" })))
    assert(t.faction == "neutral" and t.items[1].min == 500, "the latest scan: neutral")
    assert(ns.JsonDecode(ns.UnpackString(A.Strings(db["Realm-Alliance"])[1], { "TSIM-AH1" })).faction == "alliance")
    -- the getAll cooldown is the client's: the alliance AH in Stormwind refuses a scan too
    _G.GetMinimapZoneText = function() return "Trade District" end
    T.clock = T.clock + 60
    A.Command("")
    assert(heard("the next full scan is allowed in 14:00") and not A.Running())
end

function T.test_replicate_api_and_ah_closed()
    local ns = setup()
    local A = ns.AH
    local rows = { { 7, 1, 500 }, { 7, 4, 800 } }
    local asked = false
    _G.C_AuctionHouse = {
        ReplicateItems = function() asked = true end,
        GetNumReplicateItems = function() return #rows end,
        GetReplicateItemInfo = function(i) local r = rows[i + 1]; return "Item", 1, r[2], 1, true, 1, nil, 1, 1, r[3], 0, false, nil, "x", "x", 0, r[1], true end,
    }
    A.OnEvent("AUCTION_HOUSE_SHOW")
    A.Command("")
    assert(asked and A.Running())
    A.OnEvent("AUCTION_ITEM_LIST_UPDATE") -- the classic event does not finish a replicate scan
    A.OnEvent("AUCTION_HOUSE_CLOSED")
    assert(not A.Running() and heard("scan stopped"))
    T.clock = T.clock + 901
    A.OnEvent("AUCTION_HOUSE_SHOW")
    A.Command("")
    A.OnEvent("REPLICATE_ITEM_LIST_UPDATE")
    A.Step()
    local it = _G.TorporSimDB.ah["Realm-Alliance"].items[7]
    assert(it.min == 200 and it.median == 200 and it.qty == 5, it.min .. " " .. it.median)
end

function T.test_history_one_point_per_day_14_days()
    local ns = setup()
    local A, day = ns.AH, 86400
    local t0 = T.clock
    for d = 0, 19 do
        A.Save({ [9] = { min = d, median = d, qty = 1 } }, t0 + d * day)
        A.Save({ [9] = { min = d + 100, median = d, qty = 1 } }, t0 + d * day + 60) -- same day: replaces
    end
    A.Save({ [10] = { min = 1, median = 1, qty = 1 } }, t0 + 40 * day) -- item 9 not seen for 21 days: dropped
    local h = _G.TorporSimDB.ah["Realm-Alliance"].hist
    assert(h[9] == nil, "older than 14 days")
    A.Save({ [9] = { min = 1, median = 1, qty = 1 } }, t0)
    for d = 1, 19 do A.Save({ [9] = { min = d, median = d, qty = 1 } }, t0 + d * day) end
    assert(#h[9] == 14 and h[9][14][2] == 19 and h[9][1][2] == 6, #h[9])
end

function T.test_chunks_stay_under_server_cap_and_round_trip()
    local ns = setup()
    local A, items = ns.AH, {}
    for id = 1, 9000 do items[id] = { min = 123456789, median = 234567890, qty = 1000 } end
    local st = A.Save(items, T.clock)
    local list = A.Strings(st)
    assert(#list == 3, #list)
    local seen = 0
    for _, s in ipairs(list) do
        assert(#s < 256 * 1024, #s)
        local json = assert(ns.UnpackString(s, { "TSIM-AH1" }))
        local t = ns.JsonDecode(json)
        assert(t.v == 1 and t.at == T.clock and t.realm == "Realm" and t.faction == "alliance")
        seen = seen + #t.items
    end
    assert(seen == 9000)
    assert(A.Command("2") == list[2], "/tsim ah 2 shows part 2")
end

---------------------------------------------------------------- professions
local function tradeskill(name, rank, rows)
    _G.GetTradeSkillLine = function() return name, rank, 300 end
    _G.GetNumTradeSkills = function() return #rows end
    _G.GetTradeSkillInfo = function(i) return rows[i].name, rows[i].type or "optimal" end
    _G.GetTradeSkillRecipeLink = function(i) return rows[i].spell and ("|cffffd000|Henchant:" .. rows[i].spell .. "|h[R]|h|r") end
    _G.GetTradeSkillItemLink = function(i) return rows[i].item and ("|cffffffff|Hitem:" .. rows[i].item .. "::::::::60|h[I]|h|r") end
end

function T.test_professions_scan_merge_and_export()
    local ns = setup()
    local P = ns.Professions
    tradeskill("Alchemy", 150, { { name = "Potions", type = "header" }, { spell = 2330, item = 118 }, { spell = 3170, item = 3382 } })
    P.Scan("trade")
    -- collapsed header the next time: the earlier recipes stay, the new one is added
    tradeskill("Alchemy", 160, { { spell = 7181, item = 3825 } })
    P.Scan("trade")
    -- enchanting through GetCraft*: the enchant link carries the spell id, no item
    _G.GetCraftDisplaySkillLine = function() return "Enchanting", 75, 150 end
    _G.GetNumCrafts = function() return 2 end
    _G.GetCraftInfo = function(i) if i == 1 then return "Bracer", nil, "header" end return "Minor Health", nil, "optimal" end
    _G.GetCraftItemLink = function() return "|cffffffff|Henchant:7418|h[Enchant Bracer - Minor Health]|h|r" end
    P.Scan("craft")
    local d = _G.TorporSimCharDB.professions
    assert(#d.Alchemy.recipes == 3 and d.Alchemy.skill == 160, #d.Alchemy.recipes)
    assert(d.Enchanting.recipes[1].spellId == 7418 and d.Enchanting.recipes[1].itemId == nil)
    local out = ns.BuildExport({})
    assert(out:find('"professions":[{"name":"Alchemy","recipes":[{"itemId":3825,"spellId":7181},{"itemId":118,"spellId":2330},'
        .. '{"itemId":3382,"spellId":3170}],"skill":160},{"name":"Enchanting","recipes":[{"spellId":7418}],"skill":75}]', 1, true), out)
    -- dropped and relearned: lower skill starts over; a profession no longer in the skill lines is not exported
    tradeskill("Alchemy", 5, { { spell = 2330, item = 118 } })
    P.Scan("trade")
    assert(#d.Alchemy.recipes == 1)
    _G.GetNumSkillLines = function() return 2 end
    _G.GetSkillLineInfo = function(i) return ({ "Professions", "Alchemy" })[i] end
    local e = P.Export()
    assert(#e == 1 and e[1].name == "Alchemy")
    -- in combat, no window, a broken API: nothing read, nothing raised
    _G.InCombatLockdown = function() return true end
    assert(P.Scan("trade") == nil)
    _G.InCombatLockdown = function() return false end
    _G.GetTradeSkillLine = function() return "UNKNOWN", 0, 0 end
    assert(P.Read("trade") == nil)
    _G.GetTradeSkillLine = function() error("boom") end
    assert(P.Read("trade") == nil)
    _G.TorporSimCharDB = nil
end

function T.test_no_professions_key_without_cache()
    local ns = setup()
    assert(not ns.BuildExport({}):find("professions", 1, true))
end

---------------------------------------------------------------- the server's decoder
local server = os.getenv("AGGRO_GUILD") or (Mock.addon_dir .. "/../../../aggro-guild")
function T.test_server_decoder_reads_ah_and_professions()
    local dec = server .. "/server/providers/addon.js"
    if not io.open(dec) then print("skip: no aggro-guild decoder at " .. dec) return end
    -- a Forever character: first name + surname, on the EU PvP realm
    local ns = setup({ name = "Maltahl Furyvein", globals = { GetRealmName = function() return "EU PvP" end, GetCurrentRegion = function() return 3 end } })
    local A = ns.AH
    classic({ { 2589, 20, 2000 }, { 2589, 5, 1000 }, { 2592, 1, 37 }, { 9999, 3, 0 } })
    A.OnEvent("AUCTION_HOUSE_SHOW"); A.Command(""); A.OnEvent("AUCTION_ITEM_LIST_UPDATE")
    while A.Running() do A.Step() end
    local ah = assert(A.Strings()[1])
    tradeskill("Tailoring", 120, { { spell = 2387, item = 2568 }, { item = 4343 } })
    ns.Professions.Scan("trade")
    local char = ns.PackString("TSIM-CHAR1", ns.BuildExport({}))
    local dir = os.getenv("HOME") .. "/.cache/claude-tmp/addon-ah"
    os.execute('mkdir -p "' .. dir .. '"')
    local f = dir .. "/strings.txt"
    local h = io.open(f, "w"); h:write(ah, "\n", char, "\n"); h:close()
    local js = 'const { pathToFileURL } = await import("node:url"); const fs = await import("node:fs");' ..
        'const m = await import(pathToFileURL(process.argv[1]).href);' ..
        'for (const s of fs.readFileSync(process.argv[2], "utf8").split("\\n").filter(Boolean)) console.log("OUT=" + JSON.stringify(m.parseAddon(s)));'
    local p = io.popen("node --input-type=module -e '" .. js .. "' '" .. dec .. "' '" .. f .. "' 2>&1; echo EXIT=$?")
    local out = p:read("*a"); p:close(); os.remove(f)
    _G.TorporSimCharDB = nil -- no cached professions leak into later test files
    assert(out:find("EXIT=0", 1, true), out)
    -- 2589: 20 at 100 + 5 at 200 -> min 100, median 100, qty 25; 9999 bid only: not sent
    assert(out:find('"kind":"ah","at":' .. T.clock .. ',"faction":"alliance","items":[{"id":2589,"min":100,"median":100,"qty":25},{"id":2592,"min":37,"median":37,"qty":1}]', 1, true), out)
    assert(out:find('"professions":[{"name":"tailoring","recipes":[{"spellId":2387,"itemId":2568}]}]', 1, true), out)
    assert(out:find('"name":"Maltahl","surname":"Furyvein","realm":"pvp","class":"shaman"', 1, true), out)
end

return T
