-- TorporSim: the character's journey (zones, levels, deaths, boss kills, dungeons, reputation, professions, mounts) for the guild site.
-- TorporSimDB.chars["Name-Realm"].journey = { v = 1, events = { { k = kind, t = unix, lv = level, z = zone, sz = subzone?, tx = text (<= 120)?,
-- i = instance?, b = boss?, f = 1 first kill?, kl = killer?, fa = faction?, st = standing?, src = "fj" | "ts" } } }.
-- src "fj": copied (read-only) from ForeverJournal's FJ_Char.events, MIT, author Ugge Zen: data only, no code (see NOTICE). src "ts": our own
-- recording, so the journey goes on without ForeverJournal; an own event is skipped when an fj one of the same kind is within 10 s.
-- Cap 20k events: the oldest non-core kinds go first, level/death/boss/dungeon last. Every client call under pcall.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local J = {}
ns.Journey = J

local CAP, WINDOW, DELAY = 20000, 10, 20
local KEEP = { zone = true, level = true, death = true, boss = true, dungeon = true, rep = true, profession = true, mount = true }
local CORE = { level = true, death = true, boss = true, dungeon = true }
local PROFS = { Alchemy = 1, Blacksmithing = 1, Enchanting = 1, Engineering = 1, Herbalism = 1, Leatherworking = 1, Mining = 1, Skinning = 1,
    Tailoring = 1, Cooking = 1, Fishing = 1, ["First Aid"] = 1 }

local function now() return (_G.time or os.time)() end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c = pcall(f, ...); if ok then return a, b, c end end
local function key() return (pc(_G.UnitName, "player") or "?") .. "-" .. (pc(_G.GetRealmName) or "?") end

local function store()
    _G.TorporSimDB = _G.TorporSimDB or {}
    local d = _G.TorporSimDB
    if type(d.chars) ~= "table" then d.chars = {} end
    local k = key()
    if type(d.chars[k]) ~= "table" then d.chars[k] = {} end
    local e = d.chars[k]
    if type(e.journey) ~= "table" or type(e.journey.events) ~= "table" then e.journey = { v = 1, events = {} } end
    return e.journey
end

-- strings from another addon or the client: no |c |H |T escapes, no control characters, cut
local function clean(s, n)
    if type(s) ~= "string" then return nil end
    s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", ""):gsub("|", ""):gsub("%c", " ")
    s = s:sub(1, n or 60)
    return s ~= "" and s or nil
end

local function trim(ev)
    local over = #ev - CAP
    if over <= 0 then return end
    local out, drop = {}, over
    for _, e in ipairs(ev) do -- oldest non-core first
        if drop > 0 and not CORE[e.k] then drop = drop - 1 else out[#out + 1] = e end
    end
    while drop > 0 and #out > 0 do table.remove(out, 1); drop = drop - 1 end -- ponytail: only core kinds left, then the oldest of them
    for i = #ev, 1, -1 do ev[i] = nil end
    for i, e in ipairs(out) do ev[i] = e end
end

-- own event; skipped when an fj event of the same kind is within WINDOW seconds
function J.Add(k, f)
    if not KEEP[k] then return end
    local ok = pcall(function()
        local ev = store().events
        local t = f.t or now()
        for i = #ev, math.max(1, #ev - 200), -1 do
            local e = ev[i]
            if e.src == "fj" and e.k == k and math.abs((e.t or 0) - t) <= WINDOW then return end
        end
        f.k, f.t, f.src = k, t, "ts"
        f.lv = f.lv or tonumber(pc(_G.UnitLevel, "player"))
        ev[#ev + 1] = f
        trim(ev)
    end)
    return ok
end

-- copy ForeverJournal's events once, then new ones (dedupe by kind + time); FJ_Char is never written
function J.Import()
    local fj = _G.FJ_Char
    if type(fj) ~= "table" or type(fj.events) ~= "table" then return 0 end
    local n = 0
    pcall(function()
        local ev = store().events
        local seen = {}
        for _, e in ipairs(ev) do if e.src == "fj" then seen[e.k .. "\0" .. tostring(e.t)] = true end end
        for _, s in ipairs(fj.events) do
            if type(s) == "table" and KEEP[s.kind] and type(s.t) == "number" and not seen[s.kind .. "\0" .. s.t] then
                seen[s.kind .. "\0" .. s.t] = true
                ev[#ev + 1] = { k = s.kind, t = s.t, lv = tonumber(s.level), z = clean(s.zone), sz = clean(s.subzone), tx = clean(s.text, 120),
                    i = clean(s.instance), b = clean(s.boss), f = s.first and 1 or nil, kl = clean(s.killer), fa = clean(s.faction),
                    st = clean(tostring(s.standing or "")), src = "fj" }
                n = n + 1
            end
        end
        table.sort(ev, function(a, b) return a.t < b.t end) -- stable enough: equal times keep no promised order
        trim(ev)
    end)
    return n
end

function J.Summary()
    local ev, by, first = store().events, {}, nil
    for _, e in ipairs(ev) do
        by[e.k] = (by[e.k] or 0) + 1
        if not first or e.t < first.t then first = e end
    end
    return #ev, by, first
end

function J.Command()
    local n, by, first = J.Summary()
    if n == 0 then return print("TorporSim journey: nothing recorded yet") end
    local ks = {}
    for k, c in pairs(by) do ks[#ks + 1] = k .. " " .. c end
    table.sort(ks)
    print(string.format("TorporSim journey: %d events (%s); first %s, level %s", n, table.concat(ks, ", "), (_G.date or os.date)("%Y-%m-%d", first.t), tostring(first.lv or "?")))
end

-- runtime state for own recording
local lastZone, lastInst, lastHit, standings, profs = nil, nil, nil, nil, nil

local function zone() return clean(pc(_G.GetZoneText)), clean(pc(_G.GetSubZoneText)) end

local function scanFactions()
    local out, n = {}, ns.Compat.NumFactions() or 0
    for i = 1, n do
        local name, _, st = ns.Compat.FactionInfo(i)
        if type(name) == "string" and type(st) == "number" then out[name] = st end
    end
    return out
end
local function scanProfs()
    local out = {}
    for _, p in ipairs(ns.Compat.Professions()) do if PROFS[p.name] then out[p.name] = true end end
    return out
end

local H = {}
function H.ZONE_CHANGED_NEW_AREA()
    local z, sz = zone()
    if not z or z == lastZone then return end
    lastZone = z
    J.Add("zone", { z = z, sz = sz, tx = "Entered " .. z })
end
function H.PLAYER_LEVEL_UP(lv)
    lv = tonumber(lv)
    local z, sz = zone()
    J.Add("level", { lv = lv, z = z, sz = sz, tx = lv and ("Reached level " .. lv) or nil })
end
function H.PLAYER_DEAD()
    local z, sz = zone()
    local kl = lastHit and now() - lastHit.t <= 15 and lastHit.name or nil
    J.Add("death", { z = z, sz = sz, kl = kl, tx = kl and ("Slain by " .. kl) or "Died" })
end
function H.COMBAT_LOG_EVENT_UNFILTERED()
    local f = ns.Compat.CombatLogReader()
    if not f then return end
    local _, sub, _, _, sname, sflags, _, dguid, _, _, _, a, b = f()
    if type(sub) ~= "string" or not sub:find("_DAMAGE$") or type(sname) ~= "string" then return end
    if dguid ~= pc(_G.UnitGUID, "player") or dguid == nil then return end
    if type(sflags) == "number" and _G.bit and _G.COMBATLOG_OBJECT_REACTION_HOSTILE and _G.bit.band(sflags, _G.COMBATLOG_OBJECT_REACTION_HOSTILE) == 0 then return end
    lastHit = { name = clean(sname), t = now() }
end
-- no combat log (Forever): your health changed in combat -> the hostile NPC you target is the likely killer (players never named)
function H.UNIT_HEALTH(unit)
    if unit ~= "player" or ns.Compat.CombatLogReader() or not pc(_G.UnitAffectingCombat, "player") then return end
    if not pc(_G.UnitExists, "target") or pc(_G.UnitIsPlayer, "target") or not pc(_G.UnitCanAttack, "player", "target") then return end
    local n = pc(_G.UnitName, "target")
    if ns.Compat.Secret(n) then return end
    lastHit = { name = clean(n), t = now() }
end
function H.ENCOUNTER_END(_, name, _, _, success)
    if success ~= 1 then return end
    local z, sz = zone()
    J.Add("boss", { b = clean(name), i = clean(pc(_G.GetInstanceInfo)), z = z, sz = sz, tx = clean(name) and ("Defeated " .. clean(name)) or nil })
end
function H.PLAYER_ENTERING_WORLD()
    local inst = pc(_G.IsInInstance) and clean(pc(_G.GetInstanceInfo)) or nil
    if inst and inst ~= lastInst then
        local z, sz = zone()
        J.Add("dungeon", { i = inst, z = z, sz = sz, tx = "Entered " .. inst })
    end
    lastInst = inst
    lastZone = lastZone or (zone())
    if not standings then standings = scanFactions() end
    if not profs then profs = scanProfs() end
    local function go() if pc(_G.InCombatLockdown) then return J.Later(go) end J.Import() end
    J.Later(go)
end
function H.UPDATE_FACTION()
    local cur = scanFactions()
    if standings then
        for name, st in pairs(cur) do
            if standings[name] and standings[name] ~= st then
                local lbl = _G["FACTION_STANDING_LABEL" .. st]
                J.Add("rep", { fa = clean(name), st = clean(type(lbl) == "string" and lbl or tostring(st)), tx = clean(name) .. " standing changed", z = (zone()) })
            end
        end
    end
    standings = cur
end
function H.SKILL_LINES_CHANGED()
    local cur = scanProfs()
    if profs then
        for name in pairs(cur) do
            if not profs[name] then J.Add("profession", { tx = "Learned " .. name, z = (zone()) }) end
        end
    end
    profs = cur
end

function J.Later(fn) local T = _G.C_Timer; if T and T.After then pcall(T.After, DELAY, fn) end end
function J.OnEvent(event, ...) local h = H[event]; if h then pcall(h, ...) end end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for e in pairs(H) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, ...) J.OnEvent(e, ...) end)
        J.frame = f
    end)
end
return J
