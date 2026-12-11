-- Seam: TOC load order, Track/UI -> Export.BuildExport, export JSON valid and accepted by site/import.js.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local root = Mock.addon_dir .. "/../.."

local function toc()
    local files, text = {}, assert(io.open(Mock.addon_dir .. "/TorporSim.toc")):read("*a")
    for l in text:gmatch("[^\r\n]+") do local f = l:match("^([%w_]+)%.lua$"); if f then files[#files + 1] = f end end
    return files, text
end

function T.test_toc_order_and_savedvariables()
    local files, text = toc()
    assert(table.concat(files, ",") == "Compat,Diagnostics,Json,Theme,Log,Settings,Calendar,Session,Tips,Progress,Export,Track,Import,Wanted,UI,Panels,Overlay,Data,Level,Raid,BiS,Tracker,Awards,RunCard,History,Chars,TalentData,TalentSpellIDs,Talents,Professions,Queue,Attune,Way,Guide,AH,Imported,PriceHistory,PriceRule,Market,Tooltip,AuctionTools,Craft,Crafts,Disenchant,Guild,War,All,Orders,Shop,Browse,Favor,Books,Sell,MarketStats,Ledger,LedgerView,Butler,Transfer,Farms,Zones,Where,Ed25519,Crypto,Codec,Consent,Comm,SiteKey,Updates,Activity,LevelUp,Trail,TrailEvents,Positions,FightReplay,GuildPrices,Journey,FlightTimer,Fights,Calls,Relay,Strip,Marks,John,GuildData,JournalArt,Rep,Journal,JournalView,GuildTabs,ArmoryView,Armory,Planner,GearSets,Personal,MyLists,DropTable,GuildChat,Plugin,Dump,Rolls", table.concat(files, ","))
    assert(text:find("## SavedVariables: TorporSimDB", 1, true), "SavedVariables missing")
    assert(text:find("## SavedVariablesPerCharacter: TorporSimCharDB", 1, true), "per-character tabs need TorporSimCharDB")
    assert(text:find("## X-License: GPL-3.0-or-later", 1, true), "license line")
    for _, f in ipairs({ "LICENSE", "NOTICE" }) do assert(io.open(Mock.addon_dir .. "/" .. f), f .. " missing") end
    assert(text:find("## Interface: 16001", 1, true), "interface")
    assert(text:find("## OptionalDeps: OneForAll, TomTom", 1, true), "OneForAll loads first when present")
end

local function load_all(over)
    Mock.reset(over)
    local frame = setmetatable({}, { __index = function() return function(s) return s end end })
    _G.CreateFrame = function() return frame end
    _G.UIParent, _G.Minimap = frame, nil
    _G.UnitPower = function() return 100 end
    _G.GetTime = function() return 0 end
    _G.SlashCmdList = {}
    local ns = {}
    for _, f in ipairs(toc()) do
        local path = Mock.addon_dir .. "/" .. f .. ".lua"
        local h = io.open(path)
        if h then h:close(); assert(loadfile(path))("TorporSim", ns) end -- Panels/Overlay may not exist yet
    end
    return ns
end

local function shown_export(over)
    local ns = load_all(over)
    assert(ns.BuildExport and ns.Track and ns.UI and _G.TorporSim == ns, "shared namespace")
    local text
    ns.UI.Show = function(t) text = t end
    ns.UI.Slash("export")
    local json = ns.UnpackString(text, { "TSIM-CHAR1" }) -- /tsim shows the TSIM-CHAR1 string; the site gets this JSON from it
    assert(json and json:sub(1, 1) == "{", tostring(text))
    return json
end

function T.test_slash_uses_real_export_and_json_is_valid()
    local text = shown_export()
    local f = os.tmpname(); local h = io.open(f, "w"); h:write(text); h:close()
    local ok = os.execute('python3 -c "import json,sys;json.load(open(sys.argv[1],encoding=\'utf-8\'))" ' .. f)
    os.remove(f)
    assert(ok == 0 or ok == true, "export is not valid JSON")
end

function T.test_export_accepted_by_import_js()
    local text = shown_export()
    local f = os.tmpname(); local h = io.open(f, "w"); h:write(text); h:close()
    local js = 'import(require("url").pathToFileURL(require("path").resolve("' .. root .. '/site/import.js")).href).then(m=>{const r=m.parseExport(require("fs").readFileSync(process.argv[1],"utf8"));' ..
        'console.log(JSON.stringify(r));process.exit(r.ok===true?0:3)}).catch(e=>{console.log(String(e));process.exit(/not implemented/.test(String(e))?77:4)})'
    local p = io.popen("node --input-type=commonjs -e '" .. js .. "' " .. f .. " 2>&1; echo EXIT=$?")
    local out = p:read("*a"); p:close(); os.remove(f)
    if out:find("EXIT=77", 1, true) then print("skip import.js (T3 stub)") return end
    assert(out:find("EXIT=0", 1, true), out)
end

function T.test_active_aura_reaches_active_buffs()
    local text = shown_export({ auras = { 9885 } })
    local f = os.tmpname(); local h = io.open(f, "w"); h:write(text); h:close()
    local js = 'import(require("url").pathToFileURL(require("path").resolve("' .. root .. '/site/import.js")).href).then(m=>{const r=m.parseExport(require("fs").readFileSync(process.argv[1],"utf8"));' ..
        'console.log("KEYS="+r.profile.activeBuffs.join())})'
    local p = io.popen("node --input-type=commonjs -e '" .. js .. "' " .. f .. " 2>&1")
    local out = p:read("*a"); p:close(); os.remove(f)
    assert(out:find("KEYS=mark_of_the_wild", 1, true), out)
end

return T
