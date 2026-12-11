-- TorporSim: trail events for the map replay (TorporSync uploads them with the trail; the site shows them to the owner only).
-- TorporSimDB.chars["Name-Realm"].trail.events = { { t, k, m?, x?, y?, w?, i?, n?, lv?, c?, p? } } (oldest first, at most 2000):
-- k "pvp" = an honourable kill (n, lv, c = the victim), "death" = you died (n, lv, c = the killer, p = 1 when a player).
-- Level-ups and boss kills stay trail marks (l, k). m/x/y/w/i: Trail.Where, instance-aware (inside: m = instance id, i = its name).
-- No combat log on Forever: the victim's name comes from CHAT_MSG_COMBAT_HONOR_GAIN (COMBATLOG_HONORGAIN); the killer is the last
-- hostile unit seen targeting you while you were in combat (no death recap on Classic Era: GetRecapEvents needs a recap id), else
-- none ("Died"). Level and class come from hostile units seen on target, mouseover and nameplates. Events only, no OnUpdate. Own code; only the idea (which events) is from Muddy Boots.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local E = {}
ns.TrailEvents = E

local CAP, SEEN = 2000, 60
local seen, nseen, foe = {}, 0, nil -- name -> { lv, c, p, t }; the last hostile unit seen while in combat

local function now() return (_G.time or os.time)() end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c = pcall(f, ...); if ok then return a, b, c end end
local function TR() return ns.Trail end
local function on() return TR() and TR().Enabled and TR().Enabled() end

-- a hostile unit's name, level and class (player: class file; NPC: classification such as "elite") into the seen cache
function E.See(unit)
    if not pc(_G.UnitExists, unit) or not pc(_G.UnitCanAttack, "player", unit) then return end
    local name = pc(_G.UnitName, unit)
    if type(name) ~= "string" or name == "" then return end
    local player = pc(_G.UnitIsPlayer, unit) and true or false
    local lv = tonumber((pc(_G.UnitLevel, unit)))
    local c = player and select(2, pc(_G.UnitClass, unit)) or pc(_G.UnitClassification, unit)
    if not seen[name] then
        nseen = nseen + 1
        if nseen > SEEN then -- ponytail: drop the oldest by scan; 60 entries, only on a new name
            local old, ot = nil, math.huge
            for k, v in pairs(seen) do if v.t < ot then old, ot = k, v.t end end
            if old then seen[old] = nil; nseen = nseen - 1 end
        end
    end
    seen[name] = { lv = lv and lv > 0 and lv or nil, c = type(c) == "string" and c ~= "" and c or nil, p = player and 1 or nil, t = now() }
    if pc(_G.UnitAffectingCombat, "player") and pc(_G.UnitIsUnit, unit .. "target", "player") then foe = name end -- only a unit on you
end

local function add(k, who, t, pos)
    if not on() then return end
    local tr = TR().Data()
    if type(tr.events) ~= "table" then tr.events = {} end
    local e = { t = t or now(), k = k }
    local map, x, y, w = (pos or {})[1], (pos or {})[2], (pos or {})[3], (pos or {})[4]
    if not pos then map, x, y, w = TR().Where() end
    if map then
        e.m, e.x, e.y, e.w = map, x, y, w and 1 or nil
        if w then local n = pc(_G.GetInstanceInfo); e.i = type(n) == "string" and n:sub(1, 60) or nil end
    end
    if type(who) == "string" and who ~= "" then
        e.n = who:sub(1, 60)
        local s = seen[who]
        if s then e.lv, e.c, e.p = s.lv, s.c, k == "death" and s.p or nil end
    end
    tr.events[#tr.events + 1] = e
    while #tr.events > CAP do table.remove(tr.events, 1) end
    return e
end
E.Add = add

-- "%s dies, honorable kill Rank: %s (Estimated Honor Points: %d)" -> the victim's name
local function victim(msg)
    local f = type(_G.COMBATLOG_HONORGAIN) == "string" and _G.COMBATLOG_HONORGAIN or "%s dies, honorable kill Rank: %s (Estimated Honor Points: %d)"
    local pat = "^" .. f:gsub("[%(%)%.%[%]%*%+%-%?%^%$]", "%%%0"):gsub("%%s", "(.-)"):gsub("%%d", "%%d+") .. "$"
    return (type(msg) == "string" and msg:match(pat)) or nil
end
E.Victim = victim

local function died()
    if not on() then return end
    add("death", foe); foe = nil
end

local H = {
    PLAYER_TARGET_CHANGED = function() E.See("target") end,
    UPDATE_MOUSEOVER_UNIT = function() E.See("mouseover") end,
    NAME_PLATE_UNIT_ADDED = function(unit) E.See(unit) end,
    UNIT_TARGET = function(unit) if unit == "target" or (type(unit) == "string" and unit:find("^nameplate")) then E.See(unit) end end, -- a mob turning on you
    PLAYER_REGEN_DISABLED = function() E.See("target") end,
    PLAYER_REGEN_ENABLED = function() foe = nil end,
    CHAT_MSG_COMBAT_HONOR_GAIN = function(msg) local v = victim(msg); if v then add("pvp", v) end end,
    PLAYER_DEAD = died,
}
function E.OnEvent(event, ...) local h = H[event]; if h then pcall(h, ...) end end
function E.Reset() seen, nseen, foe = {}, 0, nil end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for e in pairs(H) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, ...) E.OnEvent(e, ...) end)
        E.frame = f
    end)
end
return E
