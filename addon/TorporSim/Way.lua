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
    return string.format("%s %.1f, %.1f%s", L[W.ZONES[g.map] or g.zone or ("map " .. g.map)], g.x, g.y, g.approx and (" " .. L["(approx.)"]) or "")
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
-- the one arrow (Marks.lua) points to the first step, whatever pinned it
local function arrowTo(g)
    local zone = W.ZONES[g.map] or g.zone -- g.zone: a point given as a client uiMapID (journal entrances, quest starts)
    if zone and ns.Marks and ns.Marks.Set then pcall(ns.Marks.Set, { { zone = zone, map = g.map, x = g.x, y = g.y, label = g.text } }, false, true) end
end

function W.Set(list)
    if type(list) ~= "table" or #list == 0 then return false, 0 end
    arrowTo(list[1])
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
    if ns.Marks and ns.Marks.Clear then pcall(ns.Marks.Clear, true) end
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


---------------------------------------------------------------- John's route: numbered pins, one current step
-- A route is the answer's pins with `n` (1-30), in order. Marks.lua puts the remaining steps on the world map and minimap and
-- (as before) a waypoint; this adds numbered badges (kind colour, current step ringed) and thin lines on the world map, a waypoint on
-- the CURRENT step, auto-advance (within 0.4% of the map, or the matching QUEST_ACCEPTED / QUEST_TURNED_IN: the quest title
-- is in the step's label) and persistence in TorporSimCharDB.route. A 1 s ticker only while a route is active.
-- Steps with a quest id (plans: W.PlanDungeon/PlanAttune) advance by the quest's state: accepted, objectives complete
-- (QUEST_LOG_UPDATE / QUEST_WATCH_UPDATE), turned in; steps without one on arrival within ROUTE_YARDS.
W.KINDS = { pickup = { 1, 0.82, 0 }, objective = { 1, 0.35, 0.3 }, turnin = { 0.3, 1, 0.3 }, travel = { 0.6, 0.8, 1 }, hearth = { 0.9, 0.6, 1 },
    train = { 1, 0.6, 0.2 }, entrance = { 0.4, 1, 1 }, boss = { 1, 0.1, 0.1 } }
W.KINDS.go = W.KINDS.travel
-- pin art (Media/pin_<kind>.tga, 64x64 teardrop, tip at bottom centre): go uses the travel pin, no kind the objective pin; entrances use map_dungeon
local PIN_KINDS = { pickup = true, turnin = true, objective = true, travel = true, boss = true, entrance = true, hearth = true, train = true }
local PIN_ALIAS = { go = "travel" }
local PIN_FILE = { entrance = "map_dungeon" }
function W.PinKind(kind) kind = PIN_ALIAS[kind] or kind; return PIN_KINDS[kind] and kind or "objective" end
function W.PinArt(kind) kind = W.PinKind(kind); return "Interface\\AddOns\\TorporSim\\Media\\" .. (PIN_FILE[kind] or ("pin_" .. kind)) .. ".tga" end
W.PIN_ANCHOR = "BOTTOM" -- the art's tip: the frame's bottom centre sits on the map point
function W.PinSize(current) return current and 30 or 24 end
-- draw route pin art `art` on frame f for step p (kind, n); current steps are larger and glow. false when the client has no textures.
function W.PinPaint(f, p, current)
    if not (f.t and f.t.SetTexture) then return false end
    local c = W.KINDS[p.kind] or W.KINDS.objective
    f.t:SetTexture(W.PinArt(p.kind)); f.t:SetVertexColor(1, 1, 1, current and 1 or 0.9)
    if f.glow then
        f.glow:SetTexture(W.PinArt(p.kind)); f.glow:SetVertexColor(c[1], c[2], c[3], 0.6)
        f.glow:SetBlendMode("ADD"); f.glow:SetShown(current and true or false)
    end
    return true
end
W.ROUTE_MAX = 30
W.ROUTE_NEAR = 0.4 -- % of the map

local function mapName(id)
    if W.ZONES[id] then return W.ZONES[id] end
    local C = _G.C_Map
    if C and type(C.GetMapInfo) == "function" then
        local ok, i = pcall(C.GetMapInfo, id)
        if ok and type(i) == "table" and type(i.name) == "string" then return i.name end
    end
end

-- raw pins -> validated route steps { n, x, y, map, zone, label, kind }, sorted by n (stable); nil when no pin has a valid n.
-- Bad kind/n is dropped (a pin without n is not part of a route); pins with no place are skipped.
function W.RouteClean(pins)
    if type(pins) ~= "table" then return nil end
    local out = {}
    for k, p in ipairs(pins) do
        if type(p) == "table" then
            local x, y, n = tonumber(p.x), tonumber(p.y), tonumber(p.n)
            local map = tonumber(p.map) or (type(p.zone) == "string" and p.zone ~= "" and W.MapByName(p.zone)) or nil
            local zone = type(p.zone) == "string" and p.zone ~= "" and p.zone or (map and mapName(map))
            if x and y and x >= 0 and x <= 100 and y >= 0 and y <= 100 and n and n >= 1 and n <= W.ROUTE_MAX and n == math.floor(n)
                and map and zone then
                local qs
                if type(p.qs) == "table" then qs = {}; for _, q in ipairs(p.qs) do if tonumber(q) then qs[#qs + 1] = tonumber(q) end end; if #qs == 0 then qs = nil end end
                out[#out + 1] = { n = n, x = x, y = y, map = map, zone = zone, k = k, label = tostring(p.label or ""):sub(1, 60),
                    kind = W.KINDS[p.kind] and p.kind or "objective", q = tonumber(p.q), qs = qs,
                    where = type(p.where) == "string" and p.where:sub(1, 60) or nil, cross = type(p.cross) == "string" and p.cross or nil }
            end
        end
    end
    if #out == 0 then return nil end
    table.sort(out, function(a, b) if a.n ~= b.n then return a.n < b.n end return a.k < b.k end)
    return out
end

W.route = nil -- { pins = { ... }, i = current index }
local ticker, worldHooked
local badges, lines = {}, {}

local function save()
    local db = _G.TorporSimCharDB
    if type(db) ~= "table" then return end
    if not W.route then db.route = nil; return end
    local ps = {}
    for i, p in ipairs(W.route.pins) do ps[i] = { n = p.n, x = p.x, y = p.y, map = p.map, zone = p.zone, label = p.label, kind = p.kind, q = p.q, qs = p.qs, where = p.where, cross = p.cross } end
    db.route = { pins = ps, i = W.route.i, title = W.route.title }
end

-- world map: a numbered badge per step on the shown map, thin lines between consecutive steps that are both on it
function W.RouteDraw()
    local WM = _G.WorldMapFrame
    for _, f in ipairs(badges) do f:Hide() end
    for _, l in ipairs(lines) do l:Hide() end
    if not (W.route and WM and _G.CreateFrame) then return end
    local canvas = (type(WM.GetCanvas) == "function" and WM:GetCanvas()) or (WM.ScrollContainer and WM.ScrollContainer.Child)
    if not canvas then return end
    local cur = type(WM.GetMapID) == "function" and WM:GetMapID() or nil
    local w, h = tonumber(canvas:GetWidth()) or 0, tonumber(canvas:GetHeight()) or 0
    if w <= 0 then return end
    local prev, nl = nil, 0
    for i, p in ipairs(W.route.pins) do
        if p.map == cur then
            local f = badges[i]
            if not f then
                f = _G.CreateFrame("Frame", nil, canvas)
                f:SetFrameLevel((canvas:GetFrameLevel() or 1) + 25)
                f.glow = f:CreateTexture(nil, "BACKGROUND"); f.glow:SetPoint("CENTER", 0, 0)
                f.t = f:CreateTexture(nil, "ARTWORK"); f.t:SetAllPoints()
                f.badge = f:CreateTexture(nil, "OVERLAY"); f.badge:SetSize(14, 12); f.badge:SetPoint("CENTER", f, "TOP", 0, -10)
                f.s = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); f.s:SetPoint("CENTER", f.badge, "CENTER")
                badges[i] = f
            end
            local cu = i == W.route.i
            local sz = W.PinSize(cu)
            f:SetSize(sz, sz)
            if f.glow then f.glow:SetSize(sz * 1.7, sz * 1.7) end
            local c = W.KINDS[p.kind]
            if f.badge and f.badge.SetColorTexture then f.badge:SetColorTexture(0, 0, 0, 0.75) end
            if not W.PinPaint(f, p, cu) and f.t.SetColorTexture then f.t:SetColorTexture(c[1], c[2], c[3], cu and 1 or 0.7) end
            f.s:SetText(p.n)
            f:ClearAllPoints(); f:SetPoint(W.PIN_ANCHOR, canvas, "TOPLEFT", p.x / 100 * w, -p.y / 100 * h)
            f:Show()
            if prev and i > W.route.i and canvas.CreateLine then
                nl = nl + 1
                local l = lines[nl]
                if not l then l = canvas:CreateLine(nil, "ARTWORK"); lines[nl] = l end
                l:SetThickness(1.5); l:SetColorTexture(1, 1, 1, 0.5)
                l:SetStartPoint("TOPLEFT", canvas, prev.x / 100 * w, -prev.y / 100 * h)
                l:SetEndPoint("TOPLEFT", canvas, p.x / 100 * w, -p.y / 100 * h)
                l:Show()
            end
            prev = p
        else
            prev = nil
        end
    end
end

local function hookWorld()
    local WM = _G.WorldMapFrame
    if worldHooked or not WM then return end
    worldHooked = true
    local G = ns.Guard or function(_, fn) return fn end
    local fn = G("Way.Route", function() W.RouteDraw() end)
    if type(_G.hooksecurefunc) == "function" and type(WM.OnMapChanged) == "function" then pc(_G.hooksecurefunc, WM, "OnMapChanged", fn) end
    if type(WM.HookScript) == "function" then pc(WM.HookScript, WM, "OnShow", fn) end
end

-- put the current and later steps on the maps (Marks), the waypoint on the current step, the badges/lines
local function show()
    local r = W.route
    if not r then return end
    local rest = {}
    for i = r.i, math.min(#r.pins, r.i + 23) do local p = r.pins[i]; rest[#rest + 1] = { zone = p.zone, x = p.x, y = p.y, label = p.where or p.label, kind = p.kind, n = p.n, current = i == r.i } end
    if ns.Marks and ns.Marks.Set then pcall(ns.Marks.Set, rest, false) end
    local c = r.pins[r.i]
    native({ map = c.map, x = c.x, y = c.y, text = c.label })
    hookWorld()
    W.RouteDraw()
end

local function stop(msg)
    W.route = nil
    if ticker and type(ticker.Cancel) == "function" then pc(ticker.Cancel, ticker) end
    ticker = nil
    save()
    if ns.Marks and ns.Marks.Clear then pcall(ns.Marks.Clear, true) end
    W.RouteDraw()
    if _G.C_Map then pc(_G.C_Map.ClearUserWaypoint) end
    if msg then print(msg) end
end

function W.RouteShow() if not W.route then return false end show(); return true end -- FlightTimer: re-point after landing
function W.RouteClear() local had = W.route ~= nil; stop(had and L["TorporSim: route cleared"] or nil); return had end

-- "Maraudon quests · step 1 of 15"
function W.StepTitle(r) return string.format(L["%s · step %d of %d"], r.title or L["Route"], r.i, #r.pins) end
local function announce()
    local r = W.route
    local T = ns.Theme
    local c = r.pins[r.i]
    if T and T.Notice then T.Notice(W.StepTitle(r), c.label, T.MEDIA .. "pin_" .. (c.kind == "go" and "travel" or c.kind or "objective") .. ".tga")
    else print(string.format(L["TorporSim: route step %d/%d: %s"], r.i, #r.pins, r.pins[r.i].label)) end
end

function W.RouteNext()
    local r = W.route
    if not r then return false end
    r.i = r.i + 1
    if r.i > #r.pins then stop(L["TorporSim: route done"]); return true end
    save(); show(); announce()
    return true
end

local function track()
    if ticker or not (_G.C_Timer and type(_G.C_Timer.NewTicker) == "function") then return end
    local G = ns.Guard or function(_, fn) return fn end
    local ok, t = pcall(_G.C_Timer.NewTicker, 1, G("Way.RouteTick", function() W.RouteTick() end))
    if ok then ticker = t end
end

-- pins (as John sent them) -> start the route at step 1. -> number of steps, or 0 when no pin has a valid n
function W.RouteStart(pins, i, title)
    local list = W.RouteClean(pins)
    if not list then return 0 end
    W.route = { pins = list, i = math.min(math.max(tonumber(i) or 1, 1), #list), title = title }
    local r = W.route -- steps already done (quest in the log, turned in, on the right continent) are skipped before the first toast
    while r.i < #list and W.StepDone(list[r.i]) do r.i = r.i + 1 end
    save(); show(); track(); announce()
    return #list
end

-- after /reload: the route saved for this character
function W.RouteRestore()
    local db = _G.TorporSimCharDB
    if W.route or type(db) ~= "table" or type(db.route) ~= "table" then return false end
    local list = W.RouteClean(db.route.pins)
    if not list then db.route = nil; return false end
    W.route = { pins = list, i = math.min(math.max(tonumber(db.route.i) or 1, 1), #list), title = db.route.title }
    show(); track()
    return true
end

-- a quest's state: "done" (turned in) | "complete" (objectives done, in the log) | "log" | "todo"
function W.QState(q)
    local C = _G.C_QuestLog
    local function call(f, ...) if type(f) ~= "function" then return nil end local ok, v = pcall(f, ...); if ok then return ns.NoSecret and ns.NoSecret(v) or v end end
    if call(C and C.IsQuestFlaggedCompleted or _G.IsQuestFlaggedCompleted, q) then return "done" end
    local idx = call(C and C.GetLogIndexForQuestID or _G.GetQuestLogIndexByID, q)
    if not (type(idx) == "number" and idx > 0) then return "todo" end
    if call(C and C.IsComplete, q) or call(_G.IsQuestComplete, q) then return "complete" end
    return "log"
end
-- is route step c done? ev/qid: the event that asks ("accept" | "turnin" | "log" | nil) and its quest id.
-- pickup (q): the quest is in the log or done; turnin (q): turned in; any other step with q: objectives complete; with qs (a
-- dungeon's entrance): every one of those quests complete or turned in. Steps without a quest are done on arrival (RouteTick).
function W.StepDone(c, ev, qid)
    if c.cross then return W.PlayerContinent() == c.cross end
    local st = W.QState
    if c.q then
        if c.kind == "pickup" then return (ev == "accept" and qid == c.q) or st(c.q) ~= "todo" end
        if c.kind == "turnin" then return (ev == "turnin" and qid == c.q) or st(c.q) == "done" end
        local s = st(c.q)
        return s == "complete" or s == "done" or (ev == "turnin" and qid == c.q)
    end
    if c.qs then
        for _, q in ipairs(c.qs) do local s = st(q); if s ~= "complete" and s ~= "done" and not (ev == "turnin" and qid == q) then return false end end
        return true
    end
    return false
end
-- skip every step that is done now (one announcement for the step it lands on) -> true when the route moved
function W.RouteAdvance(ev, qid)
    local r = W.route
    if not r then return false end
    local moved = 0
    while r.i <= #r.pins and moved < W.ROUTE_MAX and W.StepDone(r.pins[r.i], ev, qid) do r.i, moved = r.i + 1, moved + 1 end
    if moved == 0 then return false end
    if r.i > #r.pins then stop(L["TorporSim: route done"]); return true end
    save(); show(); announce()
    return true
end
W.ROUTE_YARDS = 10
-- player within ROUTE_YARDS of the step (yards from the map's world size), else within ROUTE_NEAR % of the map
function W.Near(map, x, y, c)
    if not (map and map == c.map) then return false end
    local C = _G.C_Map
    local ok, w, h = false, nil, nil
    if C and type(C.GetMapWorldSize) == "function" then ok, w, h = pcall(C.GetMapWorldSize, map) end
    if ok and tonumber(w) and tonumber(h) and w > 0 and h > 0 then
        return ((x - c.x) / 100 * w) ^ 2 + ((y - c.y) / 100 * h) ^ 2 <= W.ROUTE_YARDS ^ 2
    end
    return (x - c.x) ^ 2 + (y - c.y) ^ 2 <= W.ROUTE_NEAR ^ 2
end
-- every second while a route runs: quest state (catches what events missed), then arrival at a step without a quest
function W.RouteTick()
    local r = W.route
    if not r then return false end
    if W.RouteAdvance() then return true end
    local c = r.pins[r.i]
    if c.q or c.qs or c.cross then return false end
    local map, x, y = W.PlayerPos()
    if W.Near(map, x, y, c) then return W.RouteNext() end
    return false
end

-- QUEST_ACCEPTED (what = "accept") / QUEST_TURNED_IN ("turnin") / QUEST_LOG_UPDATE ("log"): steps with a quest id advance by its state;
-- John's steps (no id) when the current step is that kind and its label names the quest
function W.RouteQuest(what, questID)
    local r = W.route
    local c = r and r.pins[r.i]
    if not c then return false end
    if c.q or c.qs then return W.RouteAdvance(what, tonumber(questID)) end
    if c.kind ~= (what == "accept" and "pickup" or "turnin") then return false end
    local Q = _G.C_QuestLog
    local ok, title = false, nil
    if Q and type(Q.GetTitleForQuestID) == "function" then ok, title = pcall(Q.GetTitleForQuestID, questID) end
    if ok and type(title) == "string" and title ~= "" and c.label:lower():find(title:lower(), 1, true) then return W.RouteNext() end
    return false
end

function W.RouteList()
    local r = W.route
    if not r then return print(L["TorporSim: no route (ask John to plan one)"]) end
    for i, p in ipairs(r.pins) do
        print(string.format("%s%d. [%s] %s - %s %.1f, %.1f", i == r.i and ">> " or "   ", p.n, p.kind, p.label, p.zone, p.x, p.y))
    end
end

-- /tsim route [next|clear]
function W.RouteCommand(arg)
    arg = (arg or ""):lower()
    if arg == "clear" then
        if not W.RouteClear() then print(L["TorporSim: no route (ask John to plan one)"]) end
    elseif arg == "next" then
        if not W.RouteNext() then print(L["TorporSim: no route (ask John to plan one)"]) end
    else W.RouteList() end
end

---------------------------------------------------------------- plans: "Add to plan" on the Where next / Drop list cards -> a route
-- (the same numbered pins and arrow as John's routes, saved per character, listed on Where next as a checklist)
-- boats and zeppelins between the continents (both ways; approx. dock points, game knowledge); side nil = anyone.
-- ponytail: no portals (vanilla Stormwind has no Kalimdor portal); add a row here if Forever opens one.
W.CROSS = {
    { { "Wetlands", 4.6, 57.1, "Menethil Harbor" }, { "Darkshore", 32.4, 43.8, "Auberdine" }, "boat", "A" },
    { { "Wetlands", 5.0, 63.5, "Menethil Harbor" }, { "Dustwallow Marsh", 71.5, 56.4, "Theramore" }, "boat", "A" },
    { { "Stranglethorn Vale", 25.9, 73.1, "Booty Bay" }, { "The Barrens", 63.6, 38.6, "Ratchet" }, "boat" },
    { { "Tirisfal Glades", 60.7, 58.8, "Undercity" }, { "Durotar", 50.8, 13.8, "Orgrimmar" }, "zeppelin", "H" },
    { { "Stranglethorn Vale", 31.6, 29.1, "Grom'gol" }, { "Durotar", 50.6, 12.6, "Orgrimmar" }, "zeppelin", "H" },
}
W.CONTINENT = { Wetlands = "Eastern Kingdoms", ["Stranglethorn Vale"] = "Eastern Kingdoms", ["Tirisfal Glades"] = "Eastern Kingdoms",
    Darkshore = "Kalimdor", ["Dustwallow Marsh"] = "Kalimdor", ["The Barrens"] = "Kalimdor", Durotar = "Kalimdor" }
W.FM = { -- zone -> its (first) Alliance flight master { name, x, y }: travel pack (QuestieDB, GPL-3.0; see NOTICE)
    ["Stormwind City"] = { "Dungar Longdrink", 71.3, 72.2 }, ["Westfall"] = { "Thor", 56.6, 52.6 }, ["Redridge Mountains"] = { "Ariena Stormfeather", 25.5, 59.4 },
    ["Wetlands"] = { "Shellei Brondir", 9.5, 59.7 }, ["Loch Modan"] = { "Thorgrum Borrelson", 33.9, 51 }, ["Ironforge"] = { "Gryth Thurden", 55.5, 47.7 },
    ["Burning Steppes"] = { "Borgus Stoutarm", 84.3, 68.3 }, ["Duskwood"] = { "Felicia Maline", 77.5, 44.3 }, ["Hillsbrad Foothills"] = { "Darla Harris", 49.3, 52.3 },
    ["Arathi Highlands"] = { "Cedrik Prose", 45.7, 46.1 }, ["Stranglethorn Vale"] = { "Gyll", 27.5, 77.8 }, ["Searing Gorge"] = { "Lanie Reed", 37.9, 30.9 },
    ["Teldrassil"] = { "Vesprystus", 58.4, 94 }, ["Darkshore"] = { "Caylais Moonfeather", 36.3, 45.6 }, ["Ashenvale"] = { "Daelyshia", 34.4, 48 },
    ["Feralas"] = { "Thyssiana", 89.5, 45.9 }, ["Dustwallow Marsh"] = { "Baldruc", 67.5, 51.3 }, ["Stonetalon Mountains"] = { "Teloren", 36.4, 7.2 },
    ["Desolace"] = { "Baritanas Skyriver", 64.7, 10.5 }, ["Tanaris"] = { "Bera Stonehammer", 51, 29.3 }, ["The Hinterlands"] = { "Guthrum Thunderfist", 11.1, 46.2 },
    ["Blasted Lands"] = { "Alexandra Constantine", 65.5, 24.3 }, ["Un'Goro Crater"] = { "Gryfe", 45.2, 5.8 }, ["Moonglade"] = { "Sindrayl", 48.1, 67.3 },
    ["Winterspring"] = { "Maethrya", 62.3, 36.6 }, ["Azshara"] = { "Jarrodenus", 11.9, 77.6 }, ["Felwood"] = { "Mishellena", 62.5, 24.2 },
    ["Western Plaguelands"] = { "Bibilfaz Featherwhistle", 42.9, 85.1 }, ["Eastern Plaguelands"] = { "Khaelyn Steelwing", 71.8, 49.6 }, ["Silithus"] = { "Cloud Skydancer", 50.6, 34.5 },
    ["The Barrens"] = { "Bragok", 63.1, 37.2 }, ["Mount Hyjal"] = { "Fayran Elthas", 68.7, 46.8 }, ["Riverglades"] = { "Gretchen Mayberry", 60.6, 81.5 } }
-- where: the short target the arrow shows ("Celebras the Redeemed, Desolace"); the toast shows the label
local function pin(list, zone, x, y, kind, label, q, qs, map, where)
    list[#list + 1] = { n = #list + 1, zone = zone, map = map, x = x, y = y, kind = kind, label = tostring(label or ""):sub(1, 60), q = q, qs = qs,
        where = where and tostring(where):sub(1, 60) or nil }
end
function W.ZoneContinent(name)
    if W.CONTINENT[name] then return W.CONTINENT[name] end
    for _, z in ipairs(type(ns.Zones) == "table" and ns.Zones or {}) do if z.name == name then return z.continent end end
end
-- the player's continent name (walks the map parents to the continent map), nil when unknown
function W.PlayerContinent()
    local C = _G.C_Map
    local map = W.PlayerPos()
    for _ = 1, 8 do
        if not (map and C and type(C.GetMapInfo) == "function") then return nil end
        local ok, i = pcall(C.GetMapInfo, map)
        if not ok or type(i) ~= "table" then return nil end
        if i.mapType == 2 then return i.name end
        map = i.parentMapID
    end
end
-- world position of a zone point (C_Map), nil when the client cannot say
function W.WorldPos(zone, x, y, map)
    local C, V = _G.C_Map, _G.CreateVector2D
    map = map or W.MapByName(zone)
    if not (map and C and type(C.GetWorldPosFromMapPos) == "function" and type(V) == "function") then return nil end
    local ok, _, v = pcall(C.GetWorldPosFromMapPos, map, V(x / 100, y / 100))
    if ok and type(v) == "table" and tonumber(v.x) and tonumber(v.y) then return v end
end
local function dist(a, b) if not (a and b) then return 1e6 end return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end
-- the crossing to another continent for this side: the boat / zeppelin with the shortest player -> dock + dock -> target way
-- (world positions; an unknown leg counts 1e6 yd, ties keep table order). -> { dep, arr, by } or nil
function W.CrossLeg(from, to, side, target)
    local here
    local map, px, py = W.PlayerPos()
    if map then here = W.WorldPos(nil, px, py, map) end
    local tp = target and W.WorldPos(target.zone, target.x, target.y, target.map)
    local best, bd
    for _, c in ipairs(W.CROSS) do
        if not c[4] or c[4] == side then
            for _, dir in ipairs({ { c[1], c[2] }, { c[2], c[1] } }) do
                if W.ZoneContinent(dir[1][1]) == from and W.ZoneContinent(dir[2][1]) == to then
                    local d = dist(here, W.WorldPos(dir[1][1], dir[1][2], dir[1][3])) + dist(W.WorldPos(dir[2][1], dir[2][2], dir[2][3]), tp)
                    if not best or d < bd then best, bd = { dep = dir[1], arr = dir[2], by = c[3] }, d end
                end
            end
        end
    end
    return best
end
-- the plan's first step is on another continent than the player: put the crossing in front (one travel step at the dock, done
-- when the player is on the target's continent)
function W.WithCrossing(pins, from, side)
    local first = pins[1]
    local to = first and W.ZoneContinent(first.zone)
    if not (from and to and from ~= to) then return pins end
    local leg = W.CrossLeg(from, to, side, first)
    if not leg then return pins end
    local out = {}
    pin(out, leg.dep[1], leg.dep[2], leg.dep[3], "travel", string.format("Travel: %s %s -> %s", leg.by, leg.dep[4], leg.arr[4]), nil, nil, nil,
        leg.dep[4] .. " " .. (leg.by == "boat" and "dock" or "zeppelin tower"))
    out[1].cross = to
    for _, p in ipairs(pins) do p.n = #out + 1; out[#out + 1] = p end
    return out
end
-- a questing zone: its flight master (Alliance) or its middle, labelled with the hub (the crossing comes from W.PlanStart)
function W.PlanZone(zone, hub)
    local list = {}
    local fm = W.Side() ~= "H" and W.FM[zone]
    if fm then pin(list, zone, fm[2], fm[3], "travel", "Flight master " .. fm[1] .. (hub and (" - hub: " .. hub) or ""), nil, nil, nil, fm[1] .. ", " .. zone)
    else pin(list, zone, 50, 50, "travel", "Go to " .. zone .. (hub and (" - hub: " .. hub) or ""), nil, nil, nil, hub and (hub .. ", " .. zone) or zone) end
    return list
end
function W.Side()
    local f = _G.UnitFactionGroup
    local ok, v = false, nil
    if type(f) == "function" then ok, v = pcall(f, "player") end
    return ok and v == "Horde" and "H" or "A"
end
-- a dungeon's quests (guild data instance): pick up each one still to get, the entrance (done when every quest's objectives are),
-- then each turn-in. Quests already done are left out; ones in the log skip their pick-up.
function W.PlanDungeon(inst)
    local J = ns.Journal
    local list, open = {}, {}
    if not (J and type(inst) == "table") then return list end
    for _, q in ipairs(J.Quests(inst)) do
        local st = J.QuestStatus(q.id)
        if st ~= "done" then
            open[#open + 1] = q
            local pt = st == "todo" and J.QuestPoint(q.s)
            if pt then pin(list, pt.zone, pt.x, pt.y, "pickup", "Pick up: " .. q.n, q.id, nil, pt.map, pt.text .. ", " .. pt.zone) end
        end
    end
    local e = J.Entrance(inst)
    local qs = {}
    for _, q in ipairs(open) do qs[#qs + 1] = q.id end
    if e then pin(list, e.zone, e.x, e.y, "entrance", inst.n .. (#qs > 0 and ": do the quests" or " entrance"), nil, #qs > 0 and qs or nil, e.map, inst.n .. " entrance, " .. tostring(e.zone)) end
    for _, q in ipairs(open) do
        local pt = J.QuestPoint(q.t)
        if pt then pin(list, pt.zone, pt.x, pt.y, "turnin", "Turn in: " .. q.n, q.id, nil, pt.map, pt.text .. ", " .. pt.zone) end
    end
    return list
end
-- an attunement chain's remaining steps (W.Guide), each done when its quest is turned in
function W.PlanAttune(c, p, side)
    local list = {}
    for _, g in ipairs(W.Guide(c, p, side, W.ROUTE_MAX)) do
        pin(list, W.ZONES[g.map], g.x, g.y, "turnin", g.name .. ": " .. g.text, type(g.key) == "number" and g.key or nil, nil, g.map)
    end
    return list
end
-- start a plan as the route (replaces the current one), with the crossing in front when it starts on another continent -> steps
function W.PlanStart(title, pins)
    local n = W.RouteStart(W.WithCrossing(pins, W.PlayerContinent(), W.Side()), 1, title)
    if n == 0 then print(string.format(L["TorporSim: no places known for %s yet"], title)) end
    if ns.Where and ns.Where.Refresh then pcall(ns.Where.Refresh) end
    return n
end

local UI = ns.UI
if UI and type(UI.Slash) == "function" then
    local old = UI.Slash
    UI.Slash = function(msg)
        local w, r = tostring(msg or ""):match("^%s*(%S+)%s*(.-)%s*$")
        if w and w:lower() == "route" then return W.RouteCommand(r) end
        return old(msg)
    end
    if _G.SlashCmdList then _G.SlashCmdList["TORPORSIM"] = UI.Slash end
    if type(UI.Commands) == "table" then
        UI.Commands[#UI.Commands + 1] = { "Windows & guides", { "route" }, "/tsim route [next|clear]", "John's route: the steps, next step, remove it", function(r) return W.RouteCommand(r) end }
    end
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA", "QUEST_TURNED_IN", "QUEST_ACCEPTED", "PLAYER_ENTERING_WORLD",
        "QUEST_LOG_UPDATE", "QUEST_WATCH_UPDATE" }) do pcall(f.RegisterEvent, f, e) end
    local G = ns.Guard or function(_, fn) return fn end
    f:SetScript("OnEvent", G("Way.OnEvent", function(_, e, q, q2)
        if e == "PLAYER_ENTERING_WORLD" then return W.RouteRestore() end
        if e == "QUEST_ACCEPTED" then return W.RouteQuest("accept", q2 or q) end -- Classic: (index, id); newer clients: (id)
        if e == "QUEST_TURNED_IN" then W.RouteQuest("turnin", q) end
        if e == "QUEST_LOG_UPDATE" or e == "QUEST_WATCH_UPDATE" then return W.RouteQuest("log", nil) end
        if not W.cur then return end
        if W.Check(e == "QUEST_TURNED_IN" and q or nil) and ns.Attune and ns.Attune.TabRefresh then ns.Attune.TabRefresh() end
    end))
end
