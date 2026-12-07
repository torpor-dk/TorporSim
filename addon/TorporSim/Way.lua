-- TorporSim: attunement step guide and waypoints (/tsim way, clicks in the Attunements tab).
-- Step texts and coordinates are written by the TorporSim authors from game knowledge (Alliance side; no third-party data
-- copied), except the points marked "Questie": NPC spawn coordinates from QuestieDB Forever (GPL-3, the owner's installed copy;
-- credit Questie and its data authors). approx = true: the coordinate is a best guess and the UI says "(approx.)". Map ids are classic uiMapIDs; /tsim probe
-- lists any the client does not know. Waypoints: the game's built-in map pin (C_Map.SetUserWaypoint + super-track = map pin and
-- on-screen distance arrow; no addon needed). The client holds one pin, so several steps = the first as the pin and the rest
-- queued: the next one is pinned when you reach the pin (checked on zone/subzone change), when its quest is turned in, or on
-- "Next waypoint"; the pin is cleared when the last step completes. No pin API (or in combat): TomTom for every step when
-- loaded, else the place in chat. No OnUpdate; every client call is under pcall.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local W = {}
ns.Way = W

W.ZONES = { [1416] = "Alterac Mountains", [1421] = "Silverpine Forest", [1424] = "Hillsbrad Foothills", [1445] = "Dustwallow Marsh",
    [2548] = "Riverglades", [1422] = "Western Plaguelands", [1423] = "Eastern Plaguelands", [1428] = "Burning Steppes", [1429] = "Elwynn Forest",
    [1433] = "Redridge Mountains", [1444] = "Feralas", [1446] = "Tanaris", [1449] = "Un'Goro Crater", [1452] = "Winterspring",
    [1453] = "Stormwind City" }
-- zone name -> uiMapID (the pin needs the id; W.MapID checks it against the client and walks C_Map.GetMapInfo when it differs)
W.MAPS = {}
for id, name in pairs(W.ZONES) do W.MAPS[name] = id end

-- shared points: { map, x, y, approx }
local BRM = { 1428, 29.0, 38.0, true }        -- Blackrock Mountain, from Burning Steppes
local VIGIL_H = { 1428, 85.8, 68.9 }          -- Helendis Riverhorn, Morgan's Vigil
local VIGIL_M = { 1428, 84.5, 68.6 }          -- Marshal Maxwell, Morgan's Vigil
local SOLOMON = { 1433, 29.9, 44.4 }          -- Magistrate Solomon, Lakeshire town hall
local BOLVAR = { 1453, 78.2, 18.1 }           -- Highlord Bolvar Fordragon, Stormwind Keep
local VALORFIST = { 1422, 42.7, 84.0 }        -- Commander Ashlam Valorfist, Chillwind Camp
local ARBINGTON = { 1422, 42.7, 83.8 }        -- Alchemist Arbington, Chillwind Camp
local ANDORHAL = { 1422, 45.0, 68.0, true }
local JACQUES = { 1424, 48.3, 60.0 }          -- Emissary Jacques, Southshore (Questie)
local MODERA = { 1421, 68.6, 45.1 }           -- Image of Archmage Modera, by Dalaran (Questie)
local CELINDRA = { 1416, 14.2, 60.1 }         -- Archmage Celindra, City of Dalaran (Questie)
local VOIDGLARE = { 1424, 61.6, 20.9 }        -- Magus Wordeen Voidglare, Tarren Mill (Questie)
local DUMAS = { 2548, 64.5, 82.0 }            -- Alphonse Dumas, Farholde Keep, Riverglades (Questie)
local KREZA = { 2548, 59.9, 46.0 }            -- Kreza Darkthorn, Rog'mar, Riverglades (Questie)

-- [first quest id of the step, or chain id for key-only chains] = { text, point }
W.STEPS = {
    [4182] = { "Kill black dragonkin in Burning Steppes, then return to Helendis Riverhorn at Morgan's Vigil", VIGIL_H },
    [4183] = { "Take Helendis's report to Magistrate Solomon in Lakeshire", SOLOMON },
    [4184] = { "Bring Solomon's plea to Highlord Bolvar in Stormwind Keep", BOLVAR },
    [4185] = { "Speak with Lady Katrana Prestor beside Bolvar, then report back to him", BOLVAR },
    [4186] = { "Return to Magistrate Solomon in Lakeshire", SOLOMON },
    [4223] = { "Report to Marshal Maxwell at Morgan's Vigil", VIGIL_M },
    [4224] = { "Find Ragged John in northern Burning Steppes and hear his story; back to Maxwell", { 1428, 65.0, 23.8, true } },
    [4241] = { "Find Marshal Windsor in Blackrock Mountain, on a ledge near the Blackrock Depths entrance", BRM },
    [4242] = { "Bring Windsor's news back to Marshal Maxwell at Morgan's Vigil", VIGIL_M },
    [4264] = { "Loot A Crumpled Up Note from Dark Iron mobs in Blackrock Depths; take it to Marshal Windsor", BRM },
    [4282] = { "Blackrock Depths: kill General Angerforge and Golem Lord Argelmach for their documents; back to Windsor", BRM },
    [4322] = { "Blackrock Depths: free Marshal Windsor from the Detention Block and escort him out; turn in to Maxwell", BRM },
    [6402] = { "Meet Squire Rowe outside the gates of Stormwind and wait for Marshal Windsor", { 1429, 32.1, 49.7, true } },
    [6403] = { "Follow Windsor into Stormwind Keep and unmask Lady Prestor; speak with Bolvar", BOLVAR },
    [6501] = { "Take the Dragon's Eye to Haleh at Mazthoril in Winterspring", { 1452, 54.8, 51.4, true } },
    [6502] = { "Kill General Drakkisath in Upper Blackrock Spire for the Blood of the Black Dragon Champion; back to Haleh", { 1452, 54.8, 51.4, true } },
    [7848] = { "Take the Core Fragment inside Blackrock Depths (by the Molten Core portal), then talk to Lothos Riftwaker in Blackrock Mountain", BRM },
    [4742] = { "Talk to Vaelan in Lower Blackrock Spire; bring him the gemstones of War Master Voone, Highlord Omokk and Overlord Wyrmthalak and the Unadorned Seal of Ascension", BRM },
    [4743] = { "Wyrmbog, Dustwallow Marsh: beat Emberstrife, place the Unforged Seal, use the Orb of Draconic Energy on him to forge it; back to Vaelan in Lower Blackrock Spire", { 1445, 56.7, 87.7 } }, -- Emberstrife (Questie)
    [7761] = { "Loot Blackhand's Command from the Scarshield Quartermaster in Blackrock Mountain, then touch Drakkisath's Brand in Upper Blackrock Spire", BRM },
    [5066] = { "Report to Commander Ashlam Valorfist at Chillwind Camp, Western Plaguelands", VALORFIST },
    [5092] = { "Kill Skeletal Flayers and Slavering Ghouls in Western Plaguelands; back to Valorfist", VALORFIST },
    [5097] = { "Mark the four towers around Andorhal with the beacons; back to Valorfist", ANDORHAL },
    [5533] = { "Talk to Alchemist Arbington at Chillwind Camp", ARBINGTON },
    [5537] = { "Collect Skeletal Fragments from skeletons in Andorhal; back to Arbington", ANDORHAL },
    [5538] = { "Bring the Imbued Skeletal Fragments and the gold to Krinkle Goodsteel in Gadgetzan for the mold", { 1446, 51.5, 28.7 } },
    [5801] = { "Take the Skeleton Key Mold and 2 Thorium Bars to the lava lake on top of Fire Plume Ridge, Un'Goro Crater, and forge the key", { 1449, 49.5, 46.0, true } },
    [5803] = { "Kill Araj the Summoner in Andorhal for his scarab; back to Arbington", ANDORHAL },
    [5505] = { "Hand everything to Alchemist Arbington for the Skeleton Key", ARBINGTON },
    [9121] = { "Talk to Archmage Angela Dosantos at Light's Hope Chapel (Argent Dawn Honored or better, plus gold and items)", { 1423, 81.5, 59.8, true } },
    -- City of Dalaran (Forever)
    [92432] = { "Get An Alarming Request from Emissary Jacques in Southshore; report to the Image of Archmage Modera by Dalaran", JACQUES },
    [92458] = { "Modera gives you the Dalaran Sewer Key: collect the Arcane Mote (Shade of the Archmage) inside the City of Dalaran; back to her", MODERA },
    [92459] = { "Speak to Archmage Celindra in the City of Dalaran", CELINDRA },
    [544] = { "Find the traitors and recover their artifacts; back to Magus Wordeen Voidglare in Tarren Mill", VOIDGLARE },
    [93680] = { "Acquire the Dalaran Sewer Key for Magus Voidglare in Tarren Mill", VOIDGLARE },
    [545] = { "Kill 6 Dalaran Summoners and 12 Elemental Slaves; back to Magus Voidglare", VOIDGLARE },
    [92434] = { "Find a way into Dalaran along Lordamere Lake; meet the Image of Archmage Modera", MODERA },
    [96984] = { "Collect the Arcane Mote in the City of Dalaran; bring it to Magus Voidglare in Tarren Mill", VOIDGLARE },
    [97287] = { "Speak with the Image of Archmage Modera near Dalaran", MODERA },
    -- Krol'dok Stronghold (Forever): Tunk the Blacksmith inside drops the Krol'dok Moulding, which starts the chain
    [94980] = { "Loot the Krol'dok Moulding from Tunk in Krol'dok Stronghold; take it to Alphonse Dumas at Farholde Keep", DUMAS },
    [94981] = { "Bring 4 Thick Leather and 12 Iron Bars to Alphonse Dumas for the Krol'dok Compound Key", DUMAS },
    [94973] = { "Loot the Krol'dok Moulding from Tunk in Krol'dok Stronghold; take it to Kreza Darkthorn in Rog'mar", KREZA },
    [94974] = { "Bring 4 Thick Leather and 12 Iron Bars to Kreza Darkthorn for the Krol'dok Compound Key", KREZA },
    strat = { "Kill Magistrate Barthilas in Stratholme (undead side) for the Key to the City", { 1423, 27.0, 11.5, true } },
    dm = { "Kill Pusillin in Dire Maul East for the Crescent Key", { 1444, 64.8, 30.2, true } },
}

local function first(q) if type(q) == "table" then return q[1] end return q end

-- -> { {key, name, text, map, x, y, approx}, ... }: the next step and up to n - 1 after it (n default 3); {} when done
function W.Guide(c, p, side, n)
    n = n or 3
    local out = {}
    if not p or p.done then return out end
    local function add(key, name)
        local s = W.STEPS[key]
        if not s then return end
        local pt = s[2]
        out[#out + 1] = { key = key, name = name, text = s[1], map = pt[1], x = pt[2], y = pt[3], approx = pt[4] or false }
    end
    if #c.steps == 0 then add(c.id, c.name); return out end
    local started = false
    for _, s in ipairs(c.steps) do
        if not s[3] or s[3] == side then
            local q = first(s[1])
            if q == p.next then started = true end
            if started and #out < n then add(q, s[2]) end
        end
    end
    return out
end

-- "Burning Steppes 85.8, 68.9 (approx.)"
function W.Where(g)
    return string.format("%s %.1f, %.1f%s", L[W.ZONES[g.map] or ("map " .. g.map)], g.x, g.y, g.approx and (" " .. L["(approx.)"]) or "")
end

local function pc(f, ...) if type(f) ~= "function" then return false end return pcall(f, ...) end

-- the client's uiMapID for a step's zone: the table's id when the client names it the same (or cannot say), else the first map
-- of that name found by walking C_Map.GetMapInfo (cached; a miss keeps the table's id, e.g. on a non-English client)
local found = {}
function W.MapID(g)
    local name = W.ZONES[g.map]
    local C = _G.C_Map
    if not (name and C and type(C.GetMapInfo) == "function") then return g.map end
    if found[name] then return found[name] end
    local ok, info = pcall(C.GetMapInfo, g.map)
    if ok and type(info) == "table" and info.name == name then found[name] = g.map; return g.map end
    found[name] = g.map
    for id = 1, 3000 do
        local ok2, i2 = pcall(C.GetMapInfo, id)
        if ok2 and type(i2) == "table" and i2.name == name and (i2.mapType == nil or i2.mapType == 3) then found[name] = id; break end
    end
    return found[name]
end

-- uiMapID for a zone name (the table above, else the first map of that name the client knows; cached, nil when unknown). Guide.lua.
local byName = {}
function W.MapByName(name)
    if type(name) ~= "string" or name == "" then return nil end
    if W.MAPS[name] then return W.MapID({ map = W.MAPS[name] }) end
    if byName[name] ~= nil then return byName[name] or nil end
    local C = _G.C_Map
    byName[name] = false
    if C and type(C.GetMapInfo) == "function" then
        for id = 1, 3000 do
            local ok, i = pcall(C.GetMapInfo, id)
            if ok and type(i) == "table" and i.name == name and (i.mapType == nil or i.mapType == 3) then byName[name] = id; break end
        end
    end
    return byName[name] or nil
end

-- the player's map and position (percent of the map) -> map, x, y | nil
function W.PlayerPos()
    local C = _G.C_Map
    if not (C and type(C.GetBestMapForUnit) == "function" and type(C.GetPlayerMapPosition) == "function") then return nil end
    local ok, map = pcall(C.GetBestMapForUnit, "player")
    if not ok or not map then return nil end
    local ok2, pos = pcall(C.GetPlayerMapPosition, map, "player")
    if not ok2 or type(pos) ~= "table" or type(pos.GetXY) ~= "function" then return nil end
    local ok3, x, y = pcall(pos.GetXY, pos)
    x, y = ns.Safe and ns.Safe(x) or tonumber(x), ns.Safe and ns.Safe(y) or tonumber(y)
    if not ok3 or not x or not y then return nil end
    return map, x * 100, y * 100
end

-- native: one map pin, super-tracked; false when the client has no API, cannot place it there, or in combat
local function native(g)
    local C, P = _G.C_Map, _G.UiMapPoint
    if not (C and P and type(C.SetUserWaypoint) == "function" and type(P.CreateFromCoordinates) == "function") then return false end
    if _G.InCombatLockdown and _G.InCombatLockdown() then return false end
    local map = W.MapID(g)
    if type(C.CanSetUserWaypointOnMap) == "function" then
        local ok, can = pcall(C.CanSetUserWaypointOnMap, map)
        if ok and can == false then return false end
    end
    local ok, point = pcall(P.CreateFromCoordinates, map, g.x / 100, g.y / 100)
    if not ok or not point or not pc(C.SetUserWaypoint, point) then return false end
    local S = _G.C_SuperTrack
    if S then pc(S.SetSuperTrackedUserWaypoint, true) end
    return true
end

W.Native = native -- Guide.lua pins its steps the same way
local function tomtom(g)
    local T = _G.TomTom
    if type(T) ~= "table" or type(T.AddWaypoint) ~= "function" then return false end
    local ok, uid = pcall(T.AddWaypoint, T, g.map, g.x / 100, g.y / 100, { title = "TorporSim: " .. g.text, persistent = false })
    return ok and uid ~= nil and uid ~= false
end

-- the pinned step (W.cur) and the steps queued after it
W.cur, W.queue = nil, {}

-- waypoints for a list of guide steps -> native (bool), tomtom (count); prints one line. The pin goes to the first step and the
-- rest wait in W.queue; without a pin, TomTom gets every step, else chat shows the place.
function W.Set(list)
    if type(list) ~= "table" or #list == 0 then return false, 0 end
    if native(list[1]) then
        W.cur, W.queue = list[1], {}
        for i = 2, #list do W.queue[i - 1] = list[i] end
        print(string.format(L["TorporSim: map pin at %s - %s"], W.Where(list[1]), L[list[1].text])
            .. (#W.queue > 0 and string.format(L[" (%d more queued)"], #W.queue) or ""))
        return true, 0
    end
    W.cur, W.queue = nil, {}
    local tt = 0
    for _, g in ipairs(list) do if tomtom(g) then tt = tt + 1 end end
    if tt > 0 then
        print(string.format(L["TorporSim: waypoint %s - %s"], W.Where(list[1]), L[list[1].text]) .. string.format(L[" (TomTom: %d)"], tt))
    else
        print(string.format(L["TorporSim: no waypoint API here (TomTom not loaded); go to %s - %s"], W.Where(list[1]), L[list[1].text]))
    end
    return false, tt
end

-- remove the pin and the queue
function W.Clear()
    W.cur, W.queue = nil, {}
    local C = _G.C_Map
    if C then pc(C.ClearUserWaypoint) end
end

-- pin the next queued step (the "Next waypoint" button); clears the pin after the last one
function W.Next()
    if #W.queue == 0 then
        local had = W.cur ~= nil
        W.Clear()
        if had then print(L["TorporSim: last waypoint done, map pin cleared"]) end
        return false
    end
    return W.Set(W.queue)
end

-- a guide step is complete: its quest is turned in (turnedIn) or flagged done, or a key-only chain's key is carried
local function stepDone(g, turnedIn)
    local A = ns.Attune
    if type(g.key) == "number" then
        if g.key == turnedIn then return true end
        local done = A and A.QuestReader and A.QuestReader()
        return done and done(g.key) or false
    end
    for _, c in ipairs(A and A.CHAINS or {}) do
        if c.id == g.key and c.item then return A.HasItem(c.item) end
    end
    return false
end

-- player within ~5% of the map from the pin, on the pin's map
local function reached(g)
    local C = _G.C_Map
    if not (C and type(C.GetBestMapForUnit) == "function" and type(C.GetPlayerMapPosition) == "function") then return false end
    local ok, map = pcall(C.GetBestMapForUnit, "player")
    if not ok or map ~= W.MapID(g) then return false end
    local ok2, pos = pcall(C.GetPlayerMapPosition, map, "player")
    if not ok2 or type(pos) ~= "table" then return false end
    local ok3, x, y = pcall(pos.GetXY, pos)
    if not ok3 or not tonumber(x) or not tonumber(y) then return false end
    local dx, dy = x * 100 - g.x, y * 100 - g.y
    return dx * dx + dy * dy <= 25
end

-- event check (zone/subzone change, quest turned in): drop completed queued steps; when the pinned step is complete or reached,
-- pin the next one (or clear the pin after the last). -> true when the pin moved
function W.Check(turnedIn)
    if not W.cur then return false end
    local keep = {}
    for _, g in ipairs(W.queue) do if not stepDone(g, turnedIn) then keep[#keep + 1] = g end end
    W.queue = keep
    if stepDone(W.cur, turnedIn) or reached(W.cur) then W.Next(); return true end
    return false
end

-- WoW: Forever chains only (Attune.FOREVER)
local ALIAS = { ony = "onyxia", onyxia = "onyxia", ubrs = "ubrs", scholo = "scholo", scholomance = "scholo", strat = "strat",
    stratholme = "strat", dm = "dm", diremaul = "dm", dal = "dalaran", dalaran = "dalaran", kroldok = "kroldok", krol = "kroldok" }

local function sideOf() return ns.Attune and ns.Attune.Side and ns.Attune.Side() end

-- /tsim way: list; /tsim way <attune>: waypoint to its next step
function W.Command(arg)
    local A = ns.Attune
    local all = A and A.All()
    if not all then return print(L["TorporSim: this client cannot tell completed quests (/tsim probe)"]) end
    arg = (arg or ""):lower()
    if arg == "" then
        print(L["TorporSim attunements (/tsim way <name> sets a waypoint):"])
        for _, c in ipairs(A.CHAINS) do
            local p = all[c.id]
            if p then
                local short = c.id == "onyxia" and "ony" or c.id
                print(string.format("  %s - %s: %s", short, L[c.name], p.done and L["Done"]
                    or string.format("%d/%d %s %s", p.step, p.of, L["Next:"], L[p.nextText or "?"])))
            end
        end
        return
    end
    local id = ALIAS[arg]
    for _, c in ipairs(A.CHAINS) do
        if c.id == id then
            local p = all[c.id]
            if not p then return print(L["TorporSim: that attunement is not for your faction"]) end
            if p.done then return print(string.format(L["TorporSim: %s is done"], L[c.name])) end
            local g = W.Guide(c, p, sideOf(), 1)
            if #g == 0 then return print(L["TorporSim: no guide for that step yet"]) end
            return W.Set(g)
        end
    end
    print(L["TorporSim: /tsim way ony|ubrs|scholo|strat|dm|dalaran|kroldok"])
end

-- /tsim probe line
function W.Probe()
    local C = _G.C_Map
    local miss = {}
    if C and type(C.GetMapInfo) == "function" then
        for id in pairs(W.ZONES) do local ok, i = pcall(C.GetMapInfo, id); if not ok or type(i) ~= "table" then miss[#miss + 1] = id end end
        table.sort(miss)
    end
    return string.format("waypoints: native %s, super-track %s, TomTom %s, unknown map ids: %s",
        type(C and C.SetUserWaypoint) == "function" and type(_G.UiMapPoint) == "table" and "yes" or "no",
        type(_G.C_SuperTrack) == "table" and "yes" or "no", type(_G.TomTom) == "table" and "yes" or "no",
        #miss == 0 and "none" or table.concat(miss, ","))
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA", "QUEST_TURNED_IN" }) do f:RegisterEvent(e) end
    local G = ns.Guard or function(_, fn) return fn end
    f:SetScript("OnEvent", G("Way.OnEvent", function(_, e, q)
        if not W.cur then return end
        if W.Check(e == "QUEST_TURNED_IN" and q or nil) and ns.Attune and ns.Attune.TabRefresh then ns.Attune.TabRefresh() end
    end))
end
