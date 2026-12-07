-- TorporSim: "Where next" page, the addon side of the site's "Where should I go next?" card. Three areas: 1. dungeons ranked by
-- the imported plan's runs (expected upgrade), 2. questing zones for your level now (ns.Zones, Zones.lua; updates on level up),
-- 3. BoEs and world drops from the plan (the Drop list's third area). W.WhereToQuest is a port of site/guild/zones.js
-- whereToQuest and must give the same results (tests/where_test.lua checks a fixture made by the JS).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local W = {}
ns.Where = W

local MAX_LV, EARLY = 60, 2
local ENEMY = { Alliance = "Horde", Horde = "Alliance" }

-- zones (ns.Zones rows) -> {endgame = true} at 60, else {zones = the best `max` for `level`}: the faction's own and contested zones,
-- never the enemy's; best = the level about a third into the zone's band, own faction beats contested by one level.
-- o = {faction = "Alliance", max = 4, zoneLevels = {dungeon = {minEnter, recMin, recMax}}}
function W.WhereToQuest(zones, level, o)
    o = o or {}
    local faction, max, zl = o.faction or "Alliance", o.max or 4, o.zoneLevels or {}
    level = tonumber(level)
    if not level or level <= 0 then return { zones = {} } end
    if level >= MAX_LV then return { endgame = true, zones = {} } end
    local cand = {}
    for _, z in ipairs(zones or {}) do
        if z.faction ~= ENEMY[faction] and z.min - EARLY <= level and level <= z.max then
            local s = math.abs(level - (z.min + (z.max - z.min) / 3)) + (z.faction == faction and 0 or 1)
            cand[#cand + 1] = { z = z, s = s }
        end
    end
    table.sort(cand, function(a, b)
        if a.s ~= b.s then return a.s < b.s end
        if a.z.min ~= b.z.min then return a.z.min < b.z.min end
        return a.z.name < b.z.name
    end)
    local out = {}
    for i = 1, math.min(max, #cand) do
        local z = cand[i].z
        local hub
        for j = #z.hubs, 1, -1 do if z.hubs[j][2] <= level + EARLY then hub = z.hubs[j]; break end end
        hub = hub or z.hubs[1]
        local why = (z.faction == faction and (faction .. " zone") or "Contested zone (PvP realm)") .. "; "
            .. (level < z.min and "a level or two early, still doable" or level >= z.max - 1 and "nearly outgrown: finish the quests here and move on" or "right at your level")
        local nearby = {}
        for _, d in ipairs(z.dungeons or {}) do
            local l = zl[d]
            if l and l[1] <= level and level <= l[3] then nearby[#nearby + 1] = d end
        end
        out[#out + 1] = { id = z.id, name = z.name, levels = { z.min, z.max }, faction = z.faction, hub = hub and hub[1] or nil,
            why = why, nearby = nearby, forever = z.forever or nil }
    end
    return { zones = out }
end

-- the plan's dungeons, best expected upgrade first: {{zone, name, gain}} (zone 0, an old plan's empty run, is not a dungeon)
function W.Dungeons(p)
    local out = {}
    for _, r in ipairs(type(p) == "table" and p.runs or {}) do
        if r[1] and r[1] ~= 0 then
            local inst = ns.Instances and ns.Instances[r[1]]
            local name = (p.names and p.names.zone and p.names.zone[r[1]]) or (inst and inst[1]) or L["Unknown dungeon"]
            out[#out + 1] = { zone = r[1], name = name, gain = tonumber(r[2]) or 0 }
        end
    end
    table.sort(out, function(a, b) if a.gain ~= b.gain then return a.gain > b.gain end return a.name < b.name end)
    return out
end

local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a = pcall(f, ...); if ok then return ns.NoSecret and ns.NoSecret(a) or a end end
-- PLAYER_LEVEL_UP carries the new level before UnitLevel returns it
local function level() local l = tonumber(pc(_G.UnitLevel, "player")); if l and W.newLevel and W.newLevel > l then return W.newLevel end return l end
local function faction() local f = pc(_G.UnitFactionGroup, "player"); return (f == "Horde" or f == "Alliance") and f or "Alliance" end
function W.Now() return W.WhereToQuest(ns.Zones, level(), { faction = faction() }) end

---------------------------------------------------------------- page
local DUN, QZ, BOE = 4, 3, 3 -- rows that fit the pane at the minimum window (W.Height)
local V = {}

local function open(key) local U = ns.UI; if U and U.Open then U.Open(key) end end

function W.Refresh()
    if not V.pane then return end
    local T = ns.Theme
    local p = _G.TorporSimDB and _G.TorporSimDB.plan
    -- 1. dungeons
    local d = W.Dungeons(p)
    for i, row in ipairs(V.dun) do
        local e = d[i]
        if e then
            row.name:SetText(e.name); row.val:SetText(string.format(L["+%.1f expected"], e.gain)); row:Show()
        else row:Hide() end
    end
    V.dunNone:SetText(#d == 0 and L["Import a plan from wowsim.torpor.dk to rank the dungeons for your gear."] or "")
    -- 2. questing zones
    local lv = level()
    local q = W.Now()
    V.qHead:SetText(lv and string.format(L["Questing zones for level %d"], lv) or L["Questing zones"])
    for i, row in ipairs(V.qz) do
        local z = q.zones[i]
        if z then
            row.name:SetText(z.name .. (z.forever and ("  " .. T.Hex("muted", L["Forever"])) or ""))
            row.val:SetText(string.format(L["lvl %d-%d"], z.levels[1], z.levels[2]))
            row.sub:SetText((z.hub and (string.format(L["Hub: %s"], z.hub) .. " · ") or "") .. L[z.why])
            row:Show()
        else row:Hide() end
    end
    V.qNone:SetText(q.endgame and L["Level 60: dungeons, raids and reputation from here."] or (#q.zones == 0 and L["No zone data for your level."] or ""))
    -- 3. BoEs and world drops (the Drop list's model)
    local P = ns.Panels
    local m = P and P.DropModel and P.DropEnv and P.DropModel(p, P.DropEnv())
    local items = {}
    for _, it in ipairs(m and m.world and m.world.items or {}) do if not it.owned then items[#items + 1] = it end end
    for i, row in ipairs(V.boe) do
        local it = items[i]
        if it then
            local n = P.GetItem and P.GetItem(it.id)
            row.name:SetText((it.boe and (T.Hex("gold", "BoE") .. " ") or "") .. (n or ("item " .. it.id)))
            row.val:SetText(it.price and P.Money and P.Money(it.price) or "")
            row.sub:SetText(it.text or "")
            row:Show()
        else row:Hide() end
    end
    V.boeNone:SetText(#items == 0 and L["Nothing from world drops on your list."] or (#items > BOE and string.format(L["+%d more in the Drop list"], #items - BOE) or ""))
end

local function line(parent, two)
    local T = ns.Theme
    local f = CreateFrame("Button", nil, parent)
    f:SetHeight(two and 30 or 16)
    f.name = T.Text(f, "", T.C.text, true); f.name:SetPoint("TOPLEFT", 8, -1); f.name:SetPoint("RIGHT", -110, 0); f.name:SetWordWrap(false)
    f.val = T.Text(f, "", T.C.gold); f.val:SetPoint("TOPRIGHT", -4, -2); f.val:SetWidth(104); f.val:SetJustifyH("RIGHT")
    if two then
        f.sub = T.Text(f, "", T.C.muted); f.sub:SetPoint("TOPLEFT", 8, -16); f.sub:SetPoint("RIGHT", -4, 0); f.sub:SetWordWrap(false)
    end
    return f
end

local function stack(pane, list, n, two, after, dy)
    local prev = after
    for i = 1, n do
        local r = line(pane, two)
        r:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", prev == after and 0 or 0, i == 1 and -(dy or 4) or 0)
        r:SetPoint("RIGHT", pane, "RIGHT", 0, 0)
        list[i] = r; prev = r
    end
    return prev
end

local function build(pane)
    local T = ns.Theme
    V.pane = pane
    local h1 = T.Section(pane, L["Dungeons for your plan"], 0, 0)
    local open1 = T.Button(pane, L["Drop list"], 80, function() open("liste") end); open1:SetPoint("TOPRIGHT", 0, 2)
    open1.tip = L["Bosses and their drops for each dungeon"]
    h1.line:SetPoint("RIGHT", open1, "LEFT", -6, 0)
    V.dun = {}
    V.dunNone = T.Text(pane, "", T.C.muted); V.dunNone:SetPoint("TOPLEFT", h1, "BOTTOMLEFT", 8, -6)
    -- anchor frames: the sections sit at fixed offsets so an empty list does not move the next one
    local a1 = CreateFrame("Frame", nil, pane); a1:SetSize(1, 1); a1:SetPoint("TOPLEFT", h1, "BOTTOMLEFT", 0, 0)
    stack(pane, V.dun, DUN, false, a1, 4)
    V.qHead = T.Section(pane, L["Questing zones"], 0, -(18 + DUN * 16 + 12))
    V.qz = {}
    V.qNone = T.Text(pane, "", T.C.muted); V.qNone:SetPoint("TOPLEFT", V.qHead, "BOTTOMLEFT", 8, -6)
    local a2 = CreateFrame("Frame", nil, pane); a2:SetSize(1, 1); a2:SetPoint("TOPLEFT", V.qHead, "BOTTOMLEFT", 0, 0)
    stack(pane, V.qz, QZ, true, a2, 4)
    local h3 = T.Section(pane, L["BoEs and world drops"], 0, -(2 * 18 + DUN * 16 + QZ * 30 + 24))
    V.boe = {}
    V.boeNone = T.Text(pane, "", T.C.muted); V.boeNone:SetPoint("TOPLEFT", h3, "BOTTOMLEFT", 8, -6 - BOE * 30)
    local a3 = CreateFrame("Frame", nil, pane); a3:SetSize(1, 1); a3:SetPoint("TOPLEFT", h3, "BOTTOMLEFT", 0, 0)
    stack(pane, V.boe, BOE, true, a3, 4)
end
W.Height = 3 * 18 + DUN * 16 + QZ * 30 + BOE * 30 + 24 + 20 -- px the page needs (tests: fits the pane at the minimum window)

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    f:RegisterEvent("PLAYER_LEVEL_UP")
    f:SetScript("OnEvent", (ns.Guard or function(_, fn) return fn end)("Where.OnEvent", function(_, _, newLevel)
        W.newLevel = tonumber(newLevel)
        if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
    end))
end
local U = ns.UI
if U and U.AddTab then U.AddTab("where", L["Where next"], build, W.Refresh) end
