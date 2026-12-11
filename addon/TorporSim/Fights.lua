-- TorporSim: your own damage and DPS per fight, from the combat log, to check the site's sim numbers against real play.
-- Counts you plus your pet, guardians and totems (source is you or flagged mine). A fight runs from PLAYER_REGEN_DISABLED to
-- PLAYER_REGEN_ENABLED, timed first hit to last hit. Only your own numbers: no other player's name is stored.
-- TorporSimCharDB.fights = { recent = {last 50 fights, with spell rows}, bands = { [levelBand] = { best = summary, list = {last 25 long summaries} } } }.
-- A summary is a fight without `spells`. Long fight = 20 s or more. Exported by Progress.lua as progress.fights.
-- No combat log (WoW Forever has no CombatLogGetCurrentEventInfo): the client's damage meter (C_DamageMeter) when it answers, else
-- the damage your target took (UNIT_COMBAT, everyone's hits on it). Those fights carry est = "meter" | "target" and say "estimate".
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local F = {}
ns.Fights = F

local RECENT, LISTCAP, LONG, ROWS, EXPORT = 50, 25, 20, 20, 10
local KIND = { SWING_DAMAGE = 1, SWING_MISSED = 2, RANGE_DAMAGE = 3, SPELL_DAMAGE = 3, SPELL_PERIODIC_DAMAGE = 3, DAMAGE_SHIELD = 3,
    RANGE_MISSED = 4, SPELL_MISSED = 4, SPELL_PERIODIC_MISSED = 4, SPELL_EXTRA_ATTACKS = 5 }
local MINE = _G.COMBATLOG_OBJECT_AFFILIATION_MINE or 1

local cur, pguid, rows, nrows -- the running fight, the player's GUID, its spell rows by key, how many

local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c = pcall(f, ...); if ok then return a, b, c end end
local function say(msg) pcall(print, "|cffF0B938TorporSim:|r " .. msg) end
local function db()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local d = _G.TorporSimCharDB
    if type(d.fights) ~= "table" then d.fights = {} end
    d = d.fights
    if type(d.recent) ~= "table" then d.recent = {} end
    if type(d.bands) ~= "table" then d.bands = {} end
    return d
end
local function r1(x) return math.floor(x * 10 + 0.5) / 10 end
local function band(lv) return tostring(math.floor((tonumber(lv) or 0) / 5) * 5) end

-- "12/34/5": talent points per tree, from the export's talent string
local function spec()
    local s = ns.CollectTalents and pc(ns.CollectTalents)
    if type(s) ~= "string" or s == "" then return nil end
    local out = {}
    for part in (s .. "-"):gmatch("([^-]*)-") do
        local n = 0
        for d in part:gmatch("%d") do n = n + tonumber(d) end
        out[#out + 1] = n
    end
    return table.concat(out, "/")
end

function F.Begin()
    pguid = pc(_G.UnitGUID, "player")
    local ap, pos, neg = pc(_G.UnitAttackPower, "player")
    local link = pc(_G.GetInventoryItemLink, "player", 16)
    cur = { lv = tonumber((pc(_G.UnitLevel, "player"))), spec = spec(), mh = tonumber(type(link) == "string" and link:match("item:(%d+)") or nil),
        ap = ap and (tonumber(ap) or 0) + (tonumber(pos) or 0) + (tonumber(neg) or 0) or nil,
        crit = tonumber((pc(_G.GetCritChance))), hit = tonumber((pc(_G.GetHitModifier))),
        zone = pc(_G.GetRealZoneText), at = (_G.time or os.time)(), dmg = 0, white = 0, wf = 0 }
    rows, nrows = {}, 0
    if not F.frame then return end
    if ns.Compat.CombatLogReader() then pc(F.frame.RegisterEvent, F.frame, "COMBAT_LOG_EVENT_UNFILTERED")
    else pc(F.frame.RegisterEvent, F.frame, "UNIT_COMBAT") end
end

local function target(dguid, dname)
    local t = {}
    if type(dguid) ~= "string" or not (dguid:find("^Creature") or dguid:find("^Vehicle")) then return t end -- players are never named
    t.n = type(dname) == "string" and dname or nil
    if pc(_G.UnitGUID, "target") == dguid then
        t.lv = tonumber((pc(_G.UnitLevel, "target")))
        t.ty = pc(_G.UnitCreatureType, "target")
        local c = pc(_G.UnitClassification, "target")
        if c == "worldboss" or t.lv == -1 or (t.n and t.n:find("Dummy")) then t.boss = true end
    end
    return t
end

local function row(key, name)
    local r = rows[key]
    if not r then r = { n = name, d = 0, h = 0, c = 0, m = 0, g = 0 }; rows[key] = r; nrows = nrows + 1 end
    return r
end

-- one combat log event. Early returns: no fight running, or not yours. No table is made per event once a spell has a row.
function F.CLEU()
    if not cur then return end
    local f = ns.Compat.CombatLogReader()
    if not f then return end
    local ts, sub, _, sg, _, sf, _, dg, dn, _, _, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11 = f()
    local kind = KIND[sub]
    if not kind then return end
    if sg ~= pguid and not (sf and _G.bit.band(sf, MINE) ~= 0) then return end
    if kind == 5 then -- SPELL_EXTRA_ATTACKS
        if sg == pguid and type(a2) == "string" and a2:find("Windfury", 1, true) then cur.wf = cur.wf + 1 end
        return
    end
    if dg == pguid then return end -- not self damage
    local r
    if kind == 1 or kind == 2 then r = row("melee", "Melee") else r = row(a1, a2) end
    if kind == 2 or kind == 4 then r.m = r.m + 1; return end
    local amt, crit, glance
    if kind == 1 then amt, crit, glance = a1, a7, a8 else amt, crit, glance = a4, a10, a11 end
    amt = tonumber(amt) or 0
    r.d = r.d + amt; r.h = r.h + 1
    if crit then r.c = r.c + 1 end
    if glance then r.g = r.g + 1 end
    if kind == 1 then cur.white = cur.white + amt end
    cur.dmg = cur.dmg + amt
    if not cur.first then cur.first = ts; cur.tgt = target(dg, dn) end
    cur.last = ts
end

-- no combat log: damage your target takes (UNIT_COMBAT "target" WOUND), timed by GetTime. Includes other players' hits on it.
function F.UnitCombat(unit, action, _, amount)
    if not cur or unit ~= "target" or action ~= "WOUND" then return end
    if ns.Compat.Secret(amount) then return end
    amount = tonumber(amount)
    if not amount or amount <= 0 then return end
    local t = tonumber((pc(_G.GetTime))) or (_G.time or os.time)()
    cur.dmg = cur.dmg + amount
    if not cur.first then
        cur.first = t
        local g = pc(_G.UnitGUID, "target")
        cur.tgt = target(g, pc(_G.UnitName, "target"))
    end
    cur.last = t
    cur.uc = true
end

local function insert(list, v, cap) list[#list + 1] = v; while #list > cap do table.remove(list, 1) end end
local function summary(fight) local s = {}; for k, v in pairs(fight) do if k ~= "spells" then s[k] = v end end; return s end

function F.End()
    local c = cur
    cur = nil
    if F.frame then pc(F.frame.UnregisterEvent, F.frame, "COMBAT_LOG_EVENT_UNFILTERED"); pc(F.frame.UnregisterEvent, F.frame, "UNIT_COMBAT") end
    if not c then return end
    if not ns.Compat.CombatLogReader() then -- estimate: the client's meter first, else the target's damage taken
        local m = ns.Compat.MeterFight()
        if m then
            c.dmg, c.est = m.dmg, "meter"
            c.first, c.last = 0, m.dur or (c.last and c.first and c.last - c.first) or 1
            for _, r in ipairs(m.spells) do rows[r.n] = r end
        elseif c.uc then c.est = "target"
            rows = {}
        end
        c.uc = nil
    end
    if not c.first or c.dmg <= 0 then return end
    local dur = (tonumber(c.last) or 0) - (tonumber(c.first) or 0)
    c.dur, c.dps, c.special = r1(dur), r1(c.dmg / math.max(dur, 1)), c.dmg - c.white
    c.first, c.last = nil, nil
    local list = {}
    for _, r in pairs(rows) do list[#list + 1] = r end
    table.sort(list, function(a, b) return a.d > b.d end)
    for i = #list, ROWS + 1, -1 do list[i] = nil end
    c.spells = list
    rows = nil
    local d = db()
    insert(d.recent, c, RECENT)
    if c.dur >= LONG then
        local k = band(c.lv)
        local b = d.bands[k]
        if not b then b = { list = {} }; d.bands[k] = b end
        local s = summary(c)
        insert(b.list, s, LISTCAP)
        if not b.best or s.dps > b.best.dps then b.best = s end
    end
end

function F.OnEvent(e)
    if e == "PLAYER_REGEN_DISABLED" then F.Begin()
    elseif e == "PLAYER_REGEN_ENABLED" then F.End() end
end

function F.Last() local r = db().recent; return r[#r] end

-- lower median (by dps) of the band's recent long fights
local function median(b)
    if not b or #b.list == 0 then return nil end
    local l = {}
    for i, s in ipairs(b.list) do l[i] = s end
    table.sort(l, function(x, y) return x.dps < y.dps end)
    return l[math.ceil(#l / 2)]
end

-- { last, best, median } for the level band of lv (default: your level)
function F.Stats(lv)
    local b = db().bands[band(lv or pc(_G.UnitLevel, "player"))]
    return { last = F.Last(), best = b and b.best, median = median(b) }
end

local function simDps()
    local p = _G.TorporSimDB and _G.TorporSimDB.plan
    local v = p and type(p.meta) == "table" and tonumber(p.meta.simDps)
    return v and v > 0 and v or nil
end

local EST = { meter = "estimate from the game's damage meter", target = "estimate: damage your target took, from anyone" }
local function line(f)
    local t = f.tgt and f.tgt.n and (" on " .. f.tgt.n) or ""
    return string.format("%s%s dps (%d damage, %ds)%s%s", f.est and "~" or "", f.dps, f.dmg, f.dur, t, f.est and (" (" .. EST[f.est] .. ")") or "")
end

-- lines for the session panel: "" when no fight is recorded yet
function F.Text()
    local s = F.Stats()
    if not s.last then return "" end
    local out = { "Last fight: " .. line(s.last) }
    if s.median then out[#out + 1] = string.format("Median long fight this level: %s dps (best %s)", s.median.dps, s.best.dps) end
    local sim = simDps()
    if sim then out[#out + 1] = string.format("Sim %s dps%s", sim, s.median and string.format(", real %s%%", math.floor(s.median.dps / sim * 100 + 0.5)) or "") end
    return table.concat(out, "\n")
end

function F.Command()
    local f = F.Last()
    if not f then return say("no fight recorded yet: damage something and leave combat") end
    if f.est then say("Last fight: " .. line(f)) -- no combat log on this client: no white/special/Windfury split
    else say("Last fight: " .. line(f) .. string.format(", white %d, special %d, Windfury %d", f.white, f.special, f.wf)) end
    for i = 1, math.min(5, #f.spells) do
        local r = f.spells[i]
        if f.est then say(string.format("  %s: %d", r.n, r.d))
        else say(string.format("  %s: %d (%d hits, %d crits, %d misses)", r.n, r.d, r.h, r.c, r.m)) end
    end
end

-- progress.fights: the last 10 fights with spell rows, and per level band the best and median long fight (no spell rows)
function F.Export()
    local d = db()
    if #d.recent == 0 then return nil end
    local out = { recent = {}, bands = {}, simDps = simDps() }
    for i = math.max(1, #d.recent - EXPORT + 1), #d.recent do out.recent[#out.recent + 1] = d.recent[i] end
    for k, b in pairs(d.bands) do out.bands[k] = { n = #b.list, best = b.best, median = median(b) } end
    return out
end

---------------------------------------------------------------- wiring
local UI = ns.UI
if UI and UI.Slash then
    local old = UI.Slash
    UI.Slash = function(msg)
        if tostring(msg or ""):match("^%s*(%S*)"):lower() == "dps" then return F.Command() end
        return old(msg)
    end
    if _G.SlashCmdList then _G.SlashCmdList["TORPORSIM"] = UI.Slash end
    if type(UI.Commands) == "table" then
        UI.Commands[#UI.Commands + 1] = { "Session & timer", { "dps" }, "/tsim dps", "your last fight: damage, DPS and the top spells (also in the session panel)", function() return F.Command() end }
    end
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        pc(f.RegisterEvent, f, "PLAYER_REGEN_DISABLED"); pc(f.RegisterEvent, f, "PLAYER_REGEN_ENABLED")
        f:SetScript("OnEvent", function(_, e, ...)
            if e == "COMBAT_LOG_EVENT_UNFILTERED" then pcall(F.CLEU) elseif e == "UNIT_COMBAT" then pcall(F.UnitCombat, ...) else pcall(F.OnEvent, e) end
        end)
        F.frame = f
    end)
end
return F
