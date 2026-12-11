-- Leveling upgrades (Level.lua + Data.lua), bag/bank candidates, TSIM-CHAR1 / TSIM-RAID1 / TSIM-PLAN1 strings, English-only text.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local root = Mock.addon_dir .. "/../.."

local function setup(over)
    over = over or {}
    Mock.reset({ globals = over.globals })
    _G.CreateFrame, _G.GameTooltip, _G.C_Timer, _G.GetItemStats = nil, nil, nil, nil
    for k, v in pairs(over.globals or {}) do _G[k] = v end
    local level = over.level or 60
    _G.UnitLevel = function() return level end
    if over.gear then _G.GetInventoryItemLink = function(_, slot) local id = over.gear[slot]; return id and ("|Hitem:" .. id .. ":0:0:0:0:0:0:0:60|h[x]|h") end end
    if over.bags then
        local links = {}
        for i, id in ipairs(over.bags) do links[i] = "|Hitem:" .. id .. ":0:0:0:0:0:0:0:60|h[b]|h" end
        Mock.with_bags(links)
    end
    local ns = {}
    local files = { "Compat", "Json", "Export", "Import", "Wanted" }
    if not over.data then files[#files + 1] = "Data" end
    for _, f in ipairs(files) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    if over.data then ns.ItemData = over.data end
    assert(loadfile(Mock.addon_dir .. "/Level.lua"))("TorporSim", ns)
    assert(loadfile(Mock.addon_dir .. "/Raid.lua"))("TorporSim", ns)
    _G.TorporSim = ns
    return ns
end

function T.test_level20_shaman_gets_only_usable_items_sorted()
    local ns = setup({ level = 20 })
    local list = ns.Level.Candidates(20)
    assert(#list > 50, #list)
    local slots = {}
    for i, c in ipairs(list) do
        assert(c.lvl <= 20, c.id .. " needs level " .. c.lvl)
        assert(c.kind ~= "mail" and c.kind ~= "plate", c.id .. " " .. c.kind) -- shamans wear mail from 40
        assert(c.kind ~= "sword" and c.kind ~= "bow" and c.kind ~= "wand", c.id .. " " .. c.kind)
        if c.slot == "offHand" then assert(c.kind == "shield" or c.kind == "offhand", c.id) end
        if i > 1 then assert(list[i - 1].score >= c.score, "not sorted at " .. i) end
        slots[c.slot] = true
    end
    for _, s in ipairs({ "head", "chest", "legs", "finger", "twoHand", "offHand" }) do assert(slots[s], "no " .. s) end
    -- soon list: the next 5 levels join, nothing beyond
    local soon = ns.Level.Candidates(20, nil, true)
    local extra = 0
    for _, c in ipairs(soon) do assert(c.lvl <= 25, c.id); if c.lvl > 20 then extra = extra + 1 end end
    assert(extra > 0)
    -- at 40 mail becomes wearable
    local mail = false
    for _, c in ipairs(ns.Level.Candidates(40)) do if c.kind == "mail" then mail = true; break end end
    assert(mail, "no mail at 40")
end

function T.test_rows_show_upgrade_source_and_gain()
    local ns = setup({ level = 20, gear = { [10] = 100 }, data = {
        "100;hands;10;leather;;agi=5;Quest: Old Gloves",
        "101;hands;18;leather;;agi=9,sta=3;Shadowfang Keep - Rethilgore (12.0%)",
        "102;hands;23;leather;;agi=20;Vendor: Someone (Darnassus)",
        "103;hands;40;mail;;agi=50;Quest: Mail",
        "104;hands;30;leather;;agi=60;Quest: Too high" } })
    local rows = ns.Level.Rows(20)
    local hands
    for _, r in ipairs(rows) do if r.slot == 10 then hands = r end end
    assert(hands.equippedId == 100)
    assert(hands.best.id == 101 and hands.best.src:find("Rethilgore", 1, true), tostring(hands.best and hands.best.id))
    assert(math.abs(hands.best.gain - 4) < 1e-9 and math.floor(hands.best.pct + 0.5) == 80, hands.best.gain) -- melee: agi 1, sta 0
    assert(hands.soon.id == 102 and hands.soon.lvl == 23)
    -- tooltip lines: now, soon, too high, wrong armor
    local l1, l2 = ns.Level.TooltipLines(101)
    assert(l1 == "TorporSim: Upgrade +4.0 (+80%) for Hands", l1)
    assert(l2 == "- Shadowfang Keep - Rethilgore (12.0%)", l2)
    assert(ns.Level.TooltipLines(102):find("Upgrade at level 23: +15.0", 1, true))
    assert(ns.Level.TooltipLines(104) == nil and ns.Level.TooltipLines(103) == nil and ns.Level.TooltipLines(100) == nil)
end

function T.test_bag_item_that_beats_equipped_is_upgrade_from_bags()
    local ns = setup({ level = 30, gear = { [1] = 200 }, bags = { 201 }, data = {
        "200;head;20;cloth;;int=5;Quest: A", "201;head;25;leather;;agi=30;Quest: B", "202;head;28;leather;;agi=10;Quest: C" } })
    local head = ns.Level.Rows(30)[1]
    assert(head.slot == 1 and head.best.id == 201, tostring(head.best and head.best.id))
    assert(head.best.src == "In your bags", head.best.src)
    -- bank cache counts too
    ns = setup({ level = 30, gear = { [1] = 200 }, data = { "200;head;20;cloth;;int=5;Quest: A", "203;head;25;leather;;agi=40;Quest: D" } })
    _G.TorporSimDB = { bank = { ["Torpor-Realm"] = { at = 1, items = { { id = 203, count = 1, loc = "bank" } } } } }
    head = ns.Level.Rows(30)[1]
    assert(head.best.id == 203 and head.best.src == "In your bank", head.best.src)
end

function T.test_plan_pawn_weights_win_over_defaults()
    local ns = setup({ level = 30, data = { "300;neck;20;;;int=10;Quest: Int", "301;neck;20;;;str=4;Quest: Str" } })
    assert(ns.Level.Candidates(30)[1].id == 301) -- default enhancement weights: str 2
    _G.TorporSimDB = { plan = { pawn = '( Pawn: v1: "x": Class=shaman, Intellect=1, Strength=0.1 )' } }
    local w, label = ns.Level.Weights()
    assert(w.int == 1 and label == "plan weights", label)
    assert(ns.Level.Candidates(30)[1].id == 300)
    _G.TorporSimDB.plan.pawn = '( Pawn: v1: "x": Class=mage, Intellect=1 )' -- another class's plan: ignored
    assert(ns.Level.Candidates(30)[1].id == 301)
    assert(ns.Level.Role("shaman", "05-0-5005") == "healer" and ns.Level.Role("shaman", "") == "melee")
end

function T.test_char_string_round_trip_and_crc()
    local ns = setup()
    local s = ns.PackString("TSIM-CHAR1", ns.BuildExport({}))
    assert(s:find("^TSIM%-CHAR1:[%w+/=]+%.%x%x%x%x%x%x%x%x$"), s)
    local json = assert(ns.UnpackString(s, { "TSIM-CHAR1" }))
    local t = ns.JsonDecode(json)
    assert(t.level == 60 and t.class == "shaman" and t.talents == "0530031-053030310051212251-05")
    assert(t.gear.items[2].random_suffix == -12 and t.gear.items[2].enchant == 2564)
    local bad = s:gsub(":(.)", function(c) return ":" .. (c == "A" and "B" or "A") end, 1)
    local j2, err = ns.UnpackString(bad, { "TSIM-CHAR1" })
    assert(j2 == nil and err:find("^Checksum mismatch"), err)
    assert(select(2, ns.UnpackString(s, { "TSIM-RAID1" })) == "Not a TorporSim string")
    -- the plan decoder takes the new TSIM-PLAN1 name and the old TSIM1 name
    local f = assert(io.open(root .. "/tests/fixtures/plan-export.txt", "rb")); local old = f:read("*a"); f:close()
    local body = old:match("^[%w%-]+:([^.]+)%.")
    assert(ns.ImportPlan(old))
    assert(ns.ImportPlan("TSIM-PLAN1:" .. body .. string.format(".%08x", ns.crc32(body))))
    assert(ns.ImportPlan("TSIM1:" .. body .. string.format(".%08x", ns.crc32(body))))
    local ok, msg = ns.ImportPlan("TSIM-PLAN1:" .. body .. ".00000000")
    assert(not ok and msg:find("^Checksum mismatch"), msg)
end

function T.test_raid_inspect_round_trip()
    local ns = setup()
    local names = { player = "Torpor", party1 = "Bob", party2 = "Far", party3 = "Off" }
    _G.UnitName = function(u) return names[u] end
    _G.UnitClass = function(u) if u == "party1" then return "Mage", "MAGE" end return "Shaman", "SHAMAN" end
    _G.UnitLevel = function(u) return u == "party1" and 27 or 60 end
    _G.GetNumGroupMembers = function() return 4 end
    _G.IsInRaid = function() return false end
    _G.UnitIsUnit = function(a, b) return a == b end
    _G.UnitIsConnected = function(u) return u ~= "party3" end
    _G.CheckInteractDistance = function(u) return u ~= "party2" end
    _G.CanInspect = function() return true end
    _G.UnitGUID = function(u) return "GUID-" .. u end
    local inspected, timers, printed = {}, {}, {}
    _G.NotifyInspect = function(u) inspected[#inspected + 1] = u end
    _G.ClearInspectPlayer = function() end
    _G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
    _G.GetTalentInfo = function(tab, i, inspect) if inspect then return "T", "", 1, i, tab == 1 and 1 or 0 end end
    _G.GetNumTalentTabs = function() return 3 end
    _G.GetNumTalents = function() return 2 end
    local oldPrint = print
    _G.print = function(s) printed[#printed + 1] = s end
    ns.Raid.Start()
    assert(#inspected == 1 and inspected[1] == "party1")
    ns.Raid.OnInspectReady("GUID-someone-else") -- not ours: ignored
    assert(ns.Raid.Running().pending)
    ns.Raid.OnInspectReady("GUID-party1")
    for _, fn in ipairs(timers) do fn() end -- throttle delay + the stale timeout (no effect)
    _G.print = oldPrint
    assert(ns.Raid.Running() == nil and ns.Raid.last)
    local all = table.concat(printed, "\n")
    assert(all:find("skipped Far (out of range)", 1, true) and all:find("skipped Off (offline)", 1, true), all)
    assert(all:find("1/1 Bob", 1, true) and all:find("done, 2 members exported (2 skipped)", 1, true), all)
    assert(ns.Raid.last:find("^TSIM%-RAID1:"))
    local t = assert(ns.Raid.Decode(ns.Raid.last))
    assert(t.v == 1 and #t.members == 2)
    local me, bob = t.members[1], t.members[2]
    assert(me.name == "Torpor" and me.class == "shaman" and me.level == 60 and me.talents == "0530031-053030310051212251-05")
    assert(type(me.bags) == "table")
    assert(bob.name == "Bob" and bob.class == "mage" and bob.level == 27 and bob.realm == "Realm" and bob.race == "Dwarf")
    assert(bob.talents == "11--", bob.talents) -- inspect talents: GetTalentInfo(tab, i, true)
    local axe = bob.items[2]
    assert(axe.id == 23456 and axe.enchant == 2564 and axe.suffix == -12 and axe.slot == 16, axe.id)
    assert(bob.items[1].slot == 1)
    -- damaged string
    local bad = ns.Raid.last:sub(1, -2) .. (ns.Raid.last:sub(-1) == "0" and "1" or "0")
    local r, err = ns.Raid.Decode(bad)
    assert(r == nil and err:find("^Checksum mismatch"), err)
end

-- no Danish left in the addon: no æøå anywhere, no common Danish words in code, strings or comments
function T.test_english_only()
    local WORDS = { "til", "fra", "og", "ikke", "Ingen", "snart", "Eksport", "Eksportér", "Importér", "tasker", "Tasker", "hjælp",
        "Vis", "vis", "Skjul", "Bedst", "ønsker", "Henter", "plads", "dropper", "Kopiér", "Venstreklik", "Højreklik", "Træk", "Seneste",
        "kampe", "Kontrolsum", "streng", "lavet", "ændret", "Hoved", "Skulder", "Bryst", "Bælte", "Fødder", "Hænder", "Ryg", "liste",
        "Drop-liste", "Planen", "importeret", "Indsæt", "Tryk", "kopiere", "eller", "med", "har", "den", "dit", "fanen", "Alle", "Del" }
    local p = io.popen('ls "' .. Mock.addon_dir .. '"/*.lua "' .. Mock.addon_dir .. '"/*.toc')
    local bad = {}
    for file in p:lines() do
        if not file:find("/Data%.lua$") and not file:find("/Imported%.lua$") then -- generated item/zone names (English game data); the owner's own imported scans (base 36)
            local f = assert(io.open(file, "rb")); local s = f:read("*a"); f:close()
            if s:find("[\195][\166\184\165\134\152\133]") then bad[#bad + 1] = file .. ": æøå" end
            s = s:gsub('"liste"', ""):gsub("Del'lynar", ""):gsub("local ALIAS = [^\n]*", "") -- saved tab key and the old command alias stay for compatibility
            for _, w in ipairs(WORDS) do
                if s:find("%f[%wæøå]" .. w .. "%f[^%wæøå]") then bad[#bad + 1] = file:match("[^/]+$") .. ": " .. w end
            end
        end
    end
    p:close()
    assert(#bad == 0, table.concat(bad, ", "))
end

-- the GameTooltip hook (bags, loot, vendor, quest rewards all go through OnTooltipSetItem) adds the leveling line
function T.test_tooltip_hook_shows_leveling_upgrade()
    local hooks, added = {}, {}
    local tip = { HookScript = function(_, ev, fn) hooks[ev] = fn end, AddLine = function(_, l) added[#added + 1] = l end,
        GetItem = function() return "x", "|Hitem:101:0:0:0:0:0:0:0:20|h[x]|h" end }
    local ns = setup({ level = 20, gear = { [10] = 100 }, globals = { GameTooltip = tip },
        data = { "100;hands;10;leather;;agi=5;Quest: Old", "101;hands;18;leather;;agi=9;Quest: New Gloves" } })
    hooks.OnTooltipSetItem(tip)
    assert(added[1] == "TorporSim: Upgrade +4.0 (+80%) for Hands" and added[2] == "- Quest: New Gloves", tostring(added[1]))
    hooks.OnTooltipCleared(tip); added = {}
    _G.TorporSimDB = { ui = { tip = "off" } }
    hooks.OnTooltipSetItem(tip)
    assert(#added == 0)
end

return T
