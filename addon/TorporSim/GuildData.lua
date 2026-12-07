-- TorporSim: the guild-only data features. TorporSim itself ships NO pack data; the separate addon TorporSim_Guild (LoadOnDemand, built by
-- tools/build-guild-addon.mjs, downloaded from the members-only aggro.torpor.dk) fills the global TorporSimGuildData. This file holds the logic
-- (no frames): data loading/absent, page models, challenge/achievement progress, calendar maths, tooltip lines, zone lore toast, quest log lines.
-- GuildTabs.lua draws the pages. Without TorporSim_Guild every page shows GD.INSTALL and nothing else. Every client call under pcall. Lua 5.1 only.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local GD = {}
ns.GD = GD

GD.ADDON = "TorporSim_Guild"
GD.INSTALL = "Install TorporSim_Guild from aggro.torpor.dk (guild members)"
GD.state = { exp = {}, talentSpec = nil, period = "week", sec = {} }
local DAY, WEEK, WEEK0 = 86400, 604800, 1577862000 -- 2020-01-01 07:00 UTC, a Wednesday: the site's week number origin
local floor, min, max = math.floor, math.min, math.max

local function now() return (_G.time or os.time)() end
local function lc(s) return tostring(s or ""):lower() end
local function opt(k) local S = ns.Settings; if S and S.Get then return S.Get(k) end; return true end
local function inCombat() local f = _G.InCombatLockdown; if type(f) ~= "function" then return false end; local ok, c = pcall(f); return ok and c and true or false end
local function call(name, ...) local f = _G[name]; if type(f) ~= "function" then return nil end; local ok, a, b = pcall(f, ...); if ok then return a, b end end
local function fit(s, n) local T = ns.Theme; if T and T.Fit then return T.Fit(s, n) end; s = tostring(s or ""); return #s > n and s:sub(1, n - 3) .. "..." or s end
local function chardb()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local d = _G.TorporSimCharDB
    if type(d.guild) ~= "table" then d.guild = {} end
    return d.guild
end

---------------------------------------------------------------- data: installed? loaded?
function GD.Installed()
    local C = _G.C_AddOns
    if type(C) == "table" and type(C.DoesAddOnExist) == "function" then
        local ok, e = pcall(C.DoesAddOnExist, GD.ADDON)
        if ok then return e and true or false end
    end
    local f = (type(C) == "table" and C.GetAddOnInfo) or _G.GetAddOnInfo
    if type(f) ~= "function" then return false end
    local ok, a, _, _, _, reason = pcall(f, GD.ADDON)
    if not ok or a == nil then return false end
    if type(a) == "table" then return a.name ~= nil end -- newer clients return one table
    return reason ~= "MISSING"
end

local function loaded()
    local g = _G.TorporSimGuildData
    if type(g) == "table" and type(g.meta) == "table" then return g end
end
-- the data table, loading TorporSim_Guild on first use (never in combat); nil when it is not installed
function GD.Data()
    local g = loaded()
    if g then return g end
    if GD.loadFailed or inCombat() or not GD.Installed() then return nil end
    local C = _G.C_AddOns
    local load = (type(C) == "table" and C.LoadAddOn) or _G.LoadAddOn
    if type(load) ~= "function" then return nil end
    pcall(load, GD.ADDON)
    g = loaded()
    if not g then GD.loadFailed = true end
    return g
end
function GD.Meta() local d = GD.Data(); return d and d.meta end

---------------------------------------------------------------- time maths (EU reset, Danish month, raid nights)
local function dfc(y, m, d) -- days since 1970-01-01 of a civil date
    if m <= 2 then y = y - 1 end
    local era = floor(y / 400)
    local yoe = y - era * 400
    local doy = floor((153 * (m + (m > 2 and -3 or 9)) + 2) / 5) + d - 1
    return era * 146097 + yoe * 365 + floor(yoe / 4) - floor(yoe / 100) + doy - 719468
end
-- next EU raid reset (Wednesday 07:00 UTC) strictly after t
function GD.NextReset(t)
    t = t or now()
    local x = t - 7 * 3600
    local d = floor(x / DAY)
    local c = (d + ((3 - (d + 4) % 7) % 7)) * DAY + 7 * 3600
    if c <= t then c = c + WEEK end
    return c
end
-- the site's challenge week number (resets Wednesday 07:00 UTC)
function GD.WeekNo(t) return floor((GD.NextReset(t or now()) - WEEK - WEEK0) / WEEK + 0.5) end
local function lastSunday(y, m)
    local d = dfc(y, m, 31)
    return (d - (d + 4) % 7) * DAY + 3600 -- 01:00 UTC on the last Sunday of the 31-day month m
end
function GD.CphOffset(t) -- seconds Copenhagen is ahead of UTC (CET/CEST)
    local y = tonumber((_G.date or os.date)("!%Y", t))
    return (t >= lastSunday(y, 3) and t < lastSunday(y, 10)) and 7200 or 3600
end
-- the site's monthly period: calendar month in Europe/Copenhagen; no = year*12+month0
function GD.MonthNo(t)
    t = t or now()
    local p = (_G.date or os.date)("!*t", t + GD.CphOffset(t))
    return p.year * 12 + p.month - 1
end
function GD.MonthEnd(t)
    local no = GD.MonthNo(t or now()) + 1
    local u = dfc(floor(no / 12), no % 12 + 1, 1) * DAY
    return u - GD.CphOffset(u - 7200)
end
function GD.Dur(s)
    s = max(0, floor(s))
    local d, h, m = floor(s / DAY), floor(s % DAY / 3600), floor(s % 3600 / 60)
    if d > 0 then return string.format("%dd %dh", d, h) end
    if h > 0 then return string.format("%dh %dm", h, m) end
    return string.format("%dm", max(1, m))
end
local DOW = { Sun = 1, Mon = 2, Tue = 3, Wed = 4, Thu = 5, Fri = 6, Sat = 7 }
-- the next n dates (local clock) on the guild's raid nights (meta.nights, e.g. {"Sun","Mon"}): { {t = midday of the day, label} }
function GD.NextNights(nights, t, n)
    local want, out = {}, {}
    for _, k in ipairs(type(nights) == "table" and nights or {}) do want[DOW[k] or 0] = true end
    t = t or now()
    for i = 0, 20 do
        local p = (_G.date or os.date)("*t", t + i * DAY)
        if want[p.wday] then out[#out + 1] = { t = t + i * DAY, label = (_G.date or os.date)("%a %d %b", t + i * DAY) } end
        if #out >= (n or 3) then break end
    end
    return out
end

---------------------------------------------------------------- counters: the site's rules (challenges.js counters/haveOf) over killTotals
function GD.Ents() -- lifetime boss kills [{zone, name, n}] from Log.lua
    local L = ns.Log
    if not (L and L.KillTotals) then return {} end
    local ok, t = pcall(L.KillTotals)
    return ok and type(t) == "table" and t or {}
end
local function bump(t, k, n) t[k] = (t[k] or 0) + n end
function GD.Counters(ents, level, ri)
    ri = ri or {}
    local byInst, byBoss = {}, {}
    for name, i in pairs(ri) do
        byInst[lc(name)] = name
        for _, b in ipairs(i.b or {}) do if not byBoss[lc(b)] then byBoss[lc(b)] = name end end
    end
    local c = { level = tonumber(level) or 0, bosses = 0, dungeonBosses = 0, raidBosses = 0, raidZones = {}, instBosses = {}, bossKills = {}, kills = {} }
    local per = {}
    for _, k in ipairs(ents or {}) do
        local inst = byInst[lc(k.zone)] or byBoss[lc(k.name)]
        local n = k.n or 1
        if inst then
            c.bosses = c.bosses + n; bump(c.instBosses, inst, n); bump(c.bossKills, lc(k.name), n)
            if ri[inst].raid then c.raidBosses = c.raidBosses + n; bump(c.raidZones, inst, n) else c.dungeonBosses = c.dungeonBosses + n end
            if #(ri[inst].b or {}) > 0 then per[inst] = per[inst] or {}; bump(per[inst], lc(k.name), n) end
        end
    end
    for inst, m in pairs(per) do
        local lo
        for _, b in ipairs(ri[inst].b) do local v = m[lc(b)] or 0; if not lo or v < lo then lo = v end end
        c.kills[inst] = lo or 0 -- full clears: the least-killed boss
    end
    return c
end
local function dlt(a, b) return max(0, (tonumber(a) or 0) - (tonumber(b) or 0)) end
local function sub(cur, base, f, key) return max(0, ((cur[f] or {})[key] or 0) - ((base[f] or {})[key] or 0)) end
local function sumKills(cur, base, ri, raid)
    local s = 0
    for inst, v in pairs(cur.kills) do if (ri[inst] and ri[inst].raid and true or false) == raid then s = s + dlt(v, base.kills[inst]) end end
    return s
end
-- progress made since `base` for one rule, and what is needed; nil when the addon cannot count that rule (the site shows it)
function GD.Have(rule, cur, base, ri)
    if type(rule) ~= "table" or not cur or not base then return nil end
    ri = ri or {}
    local t, need = rule.type, tonumber(rule.n) or 1
    if t == "level" then return dlt(cur.level, base.level), need
    elseif t == "bosses" then return dlt(cur.bosses, base.bosses), need
    elseif t == "dungeonBosses" then return dlt(cur.dungeonBosses, base.dungeonBosses), need
    elseif t == "raidBosses" then return (rule.zone and sub(cur, base, "raidZones", rule.zone) or dlt(cur.raidBosses, base.raidBosses)), need
    elseif t == "instance" then return sub(cur, base, "kills", rule.name), need
    elseif t == "boss" then return sub(cur, base, "bossKills", lc(rule.name)), need
    elseif t == "bossSet" then
        if type(rule.names) ~= "table" or #rule.names == 0 then return nil end
        local lo
        for _, n in ipairs(rule.names) do local v = sub(cur, base, "bossKills", lc(n)); if not lo or v < lo then lo = v end end
        return lo, need
    elseif t == "instancesHit" then
        local h = 0
        for _, n in ipairs(rule.names or {}) do if sub(cur, base, "instBosses", n) > 0 then h = h + 1 end end
        return h, need
    elseif t == "dungeons" then return sumKills(cur, base, ri, false), need
    elseif t == "raidClears" then return sumKills(cur, base, ri, true), need
    end
    return nil
end
-- lifetime progress for a guild achievement rule: have, need (nil = tracked on the site only)
function GD.AchHave(rule, cur)
    if type(rule) ~= "table" or not cur then return nil end
    local t = rule.type
    if t == "level" then return cur.level, tonumber(rule.n) or 1
    elseif t == "kills" or t == "bossKills" then return cur.bossKills[lc(rule.boss)] or 0, tonumber(rule.n) or 1
    elseif t == "instanceClear" then return cur.kills[rule.instance] or 0, 1
    elseif t == "instanceClears" then return cur.kills[rule.instance] or 0, tonumber(rule.n) or 1
    end
end

-- baseline of the kill counters at the start of the current week/month (first seen = first login in the period, as on the site)
function GD.EnsureBase(t)
    if not GD.Installed() and not loaded() then return end
    t = t or now()
    local g = chardb()
    if type(g.base) ~= "table" then g.base = {} end
    local lvl = tonumber(call("UnitLevel", "player")) or 0
    for kind, no in pairs({ week = GD.WeekNo(t), month = GD.MonthNo(t) }) do
        local b = g.base[kind]
        if type(b) ~= "table" or b.no ~= no then
            local e = {}
            for i, k in ipairs(GD.Ents()) do e[i] = { zone = k.zone, name = k.name, n = k.n } end
            g.base[kind] = { no = no, lvl = lvl, e = e }
        end
    end
end

---------------------------------------------------------------- tooltip / quest / lore lines
local function pct(p)
    p = tonumber(p) or 0
    if p >= 10 then return string.format("%d%%", floor(p + 0.5)) end
    return (string.format("%.1f", p):gsub("%.0$", "")) .. "%"
end
-- "Drop: 12% from Rattlecage Skeleton (n=40), 5% from Boss": observed loot windows (Everloot), best two sources
function GD.DropLine(id)
    local d = GD.Data()
    local t = d and type(d.drops) == "table" and d.drops[tonumber(id)]
    if type(t) ~= "table" or not t[1] then return nil end
    local s = string.format("Drop: %s from %s (n=%d)", pct(t[1].p), t[1].s, t[1].w or 0)
    if t[2] then s = s .. string.format(", %s from %s", pct(t[2].p), t[2].s) end
    return s
end
-- quest log tooltip lines: chain + step, where it starts, the next step
function GD.QuestLines(qid)
    local d = GD.Data()
    qid = tonumber(qid)
    if not d or not qid then return nil end
    local out, qc = {}, type(d.qchain) == "table" and d.qchain[qid]
    local ch = qc and type(d.chains) == "table" and d.chains[qc[1]]
    if ch and ch.s then
        out[#out + 1] = string.format("Chain: %s, step %d/%d", ch.n, qc[2], #ch.s)
        if qc[2] > 1 and ch.s[1] then out[#out + 1] = "Starts: " .. ch.s[1].n .. (ch.s[1].z and (" (" .. ch.s[1].z .. ")") or "") end
        local nx = ch.s[qc[2] + 1]
        out[#out + 1] = nx and ("Next: " .. nx.n .. " - " .. fit(nx.t, 90)) or ("Last step" .. (ch.item and (": " .. ch.item) or ""))
    end
    local st = type(d.qstart) == "table" and d.qstart[qid]
    if st then out[#out + 1] = string.format("Dungeon quest: %s, starts with %s", st[1], fit(st[2], 70)) end
    local g = type(d.qgist) == "table" and d.qgist[qid]
    if #out > 0 and g then out[#out + 1] = fit(g, 120) end
    return #out > 0 and out or nil
end
function GD.Lore(zone)
    local d = GD.Data()
    local l = d and type(d.lore) == "table" and d.lore.zones
    return type(l) == "table" and l[tostring(zone or "")] or nil
end

---------------------------------------------------------------- page models: { head = string, rows = {...}, btns = { {label, fn} } } or { msg = GD.INSTALL }
local function absent() return { msg = GD.INSTALL, rows = {} } end
local function lo(range) return tonumber(tostring(range or ""):match("^(%d+)")) or 0 end
local function hi(range) return tonumber(tostring(range or ""):match("(%d+)%s*$")) or 0 end
local function playerLevel() return tonumber(call("UnitLevel", "player")) or 1 end

-- instances only the Horde can enter (inside Orgrimmar; Ruins of Lordaeron is open to the Alliance): never listed for an Alliance player (the builder drops them from the data too)
GD.HORDE_ONLY = { ["Ragefire Chasm"] = true }
function GD.Instances(d, faction)
    local list = {}
    for _, i in ipairs(d.inst or {}) do
        if not (faction == "Alliance" and GD.HORDE_ONLY[i.n]) then list[#list + 1] = i end
    end
    return list
end
local function faction() local f = call("UnitFactionGroup", "player"); return f == "Horde" and "Horde" or "Alliance" end
GD.Faction = faction
function GD.DungeonModel(d, level, exp, fac)
    local list = GD.Instances(d, fac or faction())
    local function mine(i) return level >= lo(i.lv) - 2 and level <= max(hi(i.lv), lo(i.lv)) + 2 end
    table.sort(list, function(a, b)
        local ma, mb = mine(a), mine(b)
        if ma ~= mb then return ma end
        if lo(a.lv) ~= lo(b.lv) then return lo(a.lv) < lo(b.lv) end
        return a.n < b.n
    end)
    local rows = {}
    for _, i in ipairs(list) do
        local open = exp[i.n]
        rows[#rows + 1] = { k = "inst", key = i.n, name = (open and "- " or "+ ") .. i.n, sub = (i.r and "Raid - " or "") .. (i.loc or ""), val = i.lv ~= "" and ("lvl " .. i.lv) or "", hot = mine(i),
            tip = { i.n, i.d } }
        if open then
            for _, b in ipairs(i.b or {}) do
                rows[#rows + 1] = { k = "boss", ind = 1, name = b.n, sub = b.lv and ("lvl " .. b.lv) or "", val = #(b.l or {}) .. " items", tip = { b.n, d.lore and d.lore.bosses and d.lore.bosses[b.n] } }
                for _, l in ipairs(b.l or {}) do
                    rows[#rows + 1] = { k = "loot", ind = 2, itemId = l.id, name = l.n, sub = l.s, val = l.p and pct(l.p) or "", tip = l.p and { l.n, string.format("Drops %s of loot windows (%d seen)", pct(l.p), l.w or 0) } or nil }
                end
            end
            for _, q in ipairs(i.q or {}) do
                rows[#rows + 1] = { k = "quest", ind = 1, name = "Quest: " .. q.n, sub = "Start: " .. (q.npc or ""), val = q.lv and ("lvl " .. q.lv) or "", tip = { q.n, q.o, q.z and ("Zone: " .. q.z) or nil } }
            end
        end
    end
    return { head = "Dungeons & raids - click one to open it", rows = rows, count = #list }
end

local function myTree(d, class)
    local best = d.talents and d.talents.best and d.talents.best[class]
    return best and best[1] and best[1].n
end
-- the player's own spec: the imported plan's ("shaman-enhancement" -> "Enhancement"), else the tree with most points, else nil
local function mySpec(class)
    local p = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.plan
    local sp = p and type(p.meta) == "table" and type(p.meta.spec) == "string" and p.meta.spec
    if sp and sp ~= "" and sp ~= "?" then
        local c, rest = sp:match("^(%a+)%-(.+)$")
        if not c or c:upper() == class then return lc(rest or sp) end
    end
    local LV = ns.Level
    if LV and LV.SpecName then local ok, n = pcall(LV.SpecName); if ok and type(n) == "string" and n ~= "?" then return lc(n) end end
end
local function popRow(b) -- the build summary repeats the points and the tree names the row already shows: keep the counts
    local sub = tostring(b.sum or ""):gsub("^[%d/]+%s*%b()[,%s]*", ""):gsub(",?%s*as of .*$", "")
    return { k = "talent", name = b.n, sub = sub, val = table.concat(b.pts or {}, "/"), tip = { b.n, b.sum, "Code: " .. tostring(b.code) } }
end
function GD.TalentModel(d, class)
    local T = d.talents or {}
    local best, pop = T.best and T.best[class], T.pop and T.pop[class]
    if not best then return { head = "No talent data for your class", rows = {} } end
    local mine = mySpec(class)
    local rows = { { k = "sec", name = "Sim best (wowsim)" } }
    local order = {}
    for _, e in ipairs(best) do if mine and lc(e.n) == mine then table.insert(order, 1, e) else order[#order + 1] = e end end
    for _, e in ipairs(order) do
        rows[#rows + 1] = { k = "talent", name = e.n, sub = e.str, val = table.concat(e.pts or {}, "/"), tip = { e.n .. " " .. table.concat(e.pts or {}, "/"), "Talent string: " .. tostring(e.str), "Best simmed build for this tree" } }
    end
    local specs = {}
    for name in pairs(pop or {}) do specs[#specs + 1] = name end
    table.sort(specs)
    local sel = GD.state.talentSpec
    if not (sel and pop and pop[sel]) then
        sel = nil
        for _, n in ipairs(specs) do if mine and lc(n) == mine then sel = n end end -- your own spec first
        if not sel then sel = myTree(d, class); if not (sel and pop and pop[sel]) then sel = specs[1] end end
    end
    GD.state.talentSpec = sel
    rows[#rows + 1] = { k = "sec", name = "Popular build (Talents Forever): " .. tostring(sel), tip = { "Popular builds from Talents Forever", "Your own spec is shown first" } }
    for _, b in ipairs(sel and pop[sel] or {}) do
        rows[#rows + 1] = popRow(b)
        local lvl = tonumber(b.f) or 10
        for i = 1, #(b.o or {}), 2 do
            local n = b.o[i + 1]
            rows[#rows + 1] = { k = "step", ind = 1, name = b.o[i] .. (n > 1 and (" x" .. n) or ""), val = n > 1 and string.format("lvl %d-%d", lvl, lvl + n - 1) or ("lvl " .. lvl) }
            lvl = lvl + n
        end
    end
    local others = {}
    for _, n in ipairs(specs) do if n ~= sel then others[#others + 1] = n end end
    if #others > 0 then rows[#rows + 1] = { k = "sec", name = "Other specs" } end
    for _, n in ipairs(others) do
        rows[#rows + 1] = { k = "sec", ind = 1, name = n }
        for _, b in ipairs(pop[n]) do local r = popRow(b); r.ind = 1; rows[#rows + 1] = r end
    end
    local function cycle() local ix = 1; for i, s in ipairs(specs) do if s == sel then ix = i end end; GD.state.talentSpec = specs[ix % #specs + 1] end
    return { head = "Your class: " .. class:sub(1, 1) .. class:sub(2):lower(), rows = rows, btns = #specs > 1 and { { "Next spec", cycle } } or nil }
end

local function sectionFits(id, race, class)
    race, class = lc(race), lc(class)
    for tag in id:gmatch("not%-(%a+)") do if tag == race or tag == class then return false end end
    local pos = {}
    for _, tag in ipairs({ "nightelf", "hunter", "dwarf", "gnome", "human" }) do
        local s = id:find(tag, 1, true)
        if s and id:sub(max(1, s - 4), s - 1) ~= "not-" then pos[#pos + 1] = tag end
    end
    if #pos == 0 then return true end
    for _, tag in ipairs(pos) do if tag == race or tag == class then return true end end
    return false
end
GD.SectionFits = sectionFits
local PAGE = 10
local MAX_QUESTS = 10
-- above the levels our route covers: the Where-next questing zones for the level and up to 10 quests you can take there now (d.zq = per zone
-- { {level, min level, name, giver, objective}, ... } from the builder's quest pack)
function GD.BeyondRoute(d, level)
    local lo_, hi_
    for _, s in ipairs(d.route or {}) do lo_ = min(lo_ or s.lo, s.lo); hi_ = max(hi_ or s.hi, s.hi) end
    local head = lo_ and string.format("Our route covers %d-%d; for your level:", lo_, hi_) or "No levelling route in the data; for your level:"
    local W = ns.Where
    local q = W and W.WhereToQuest and ns.Zones and W.WhereToQuest(ns.Zones, level, { faction = faction() }) or { zones = {} }
    local rows = {}
    if q.endgame then return { head = head, rows = { { k = "sec", name = "Level 60: dungeons, raids and reputation from here" } } } end
    if #q.zones == 0 then return { head = head, rows = { { k = "sec", name = "No zone data for your level" } } } end
    local pool = {}
    for zi, z in ipairs(q.zones) do
        for _, e in ipairs(type(d.zq) == "table" and d.zq[z.name] or {}) do
            if (tonumber(e[2]) or 0) <= level and (tonumber(e[1]) or 0) >= level - 4 and (tonumber(e[1]) or 0) <= level + 2 then
                pool[#pool + 1] = { zi = zi, e = e, gap = math.abs(e[1] - level) }
            end
        end
    end
    table.sort(pool, function(a, b) if a.gap ~= b.gap then return a.gap < b.gap end; if a.zi ~= b.zi then return a.zi < b.zi end; return a.e[3] < b.e[3] end)
    local byZone = {}
    for i = 1, min(#pool, MAX_QUESTS) do local p = pool[i]; byZone[p.zi] = byZone[p.zi] or {}; table.insert(byZone[p.zi], p.e) end
    rows[#rows + 1] = { k = "sec", name = "Where to quest at level " .. level }
    for zi, z in ipairs(q.zones) do
        rows[#rows + 1] = { k = "zone", name = z.name, sub = z.hub and ("Hub: " .. z.hub) or "", val = string.format("lvl %d-%d", z.levels[1], z.levels[2]), tip = { z.name, z.why } }
        table.sort(byZone[zi] or {}, function(a, b) if a[1] ~= b[1] then return a[1] < b[1] end; return a[3] < b[3] end)
        for _, e in ipairs(byZone[zi] or {}) do
            rows[#rows + 1] = { k = "quest", ind = 1, name = e[3], sub = e[4] and ("From " .. e[4]) or "", val = "lvl " .. e[1], tip = { e[3], e[5], e[4] and ("Start: " .. e[4] .. ", " .. z.name) or nil } }
        end
    end
    if #pool == 0 then rows[#rows + 1] = { k = "sec", name = type(d.zq) == "table" and "No quests listed for these zones" or "Update TorporSim_Guild from aggro.torpor.dk for quests" } end
    return { head = head, rows = rows }
end
function GD.LevelModel(d, level, race, class, cursor)
    local pick
    for _, s in ipairs(d.route or {}) do
        if level >= s.lo and level <= s.hi and sectionFits(s.id, race, class) then pick = pick or s; if s.k == "speedrun" then pick = s; break end end
    end
    if not pick then
        for _, s in ipairs(d.route or {}) do if s.lo > level and sectionFits(s.id, race, class) and (not pick or s.lo < pick.lo) then pick = s end end
    end
    if not pick then return GD.BeyondRoute(d, level) end
    local g = chardb()
    g.cur = type(g.cur) == "table" and g.cur or {}
    local at = max(1, min(cursor or g.cur[pick.id] or 1, #pick.s))
    local rows = {}
    for i = at, min(#pick.s, at + 39) do
        local kind, rest = pick.s[i]:match("^(%a[%a ]-):%s*(.*)$")
        rows[#rows + 1] = { k = "step", name = rest or pick.s[i], sub = kind or "", val = tostring(i) }
    end
    local function move(delta) g.cur[pick.id] = max(1, min(#pick.s, at + delta)) end
    return { head = string.format("%s (lvl %d-%d), steps %d-%d of %d", pick.n, pick.lo, pick.hi, at, min(#pick.s, at + 39), #pick.s), rows = rows,
        btns = { { "Back", function() move(-PAGE) end }, { "Next 10", function() move(PAGE) end } } }
end

function GD.ChallengeModel(d, kind, t, cur, base)
    local C = ns.Updates and ns.Updates.Challenges and ns.Updates.Challenges(d.chal) or d.chal or {}
    local no = kind == "month" and GD.MonthNo(t) or GD.WeekNo(t)
    local ids = C[kind] and C[kind][no]
    local reset = kind == "month" and GD.MonthEnd(t) or GD.NextReset(t)
    local rows = {}
    if type(ids) ~= "table" then return { head = "No challenge data for this period: update TorporSim_Guild from aggro.torpor.dk", rows = rows } end
    local b = base and base[kind]
    local baseC = b and b.no == no and GD.Counters(b.e, b.lvl, d.ri) or nil
    local track
    for _, id in ipairs(ids) do
        local c = C.pool and C.pool[id]
        if c then
            if c.t ~= track then track = c.t; rows[#rows + 1] = { k = "sec", name = track } end
            local have, need
            if baseC then have, need = GD.Have(c.r, cur, baseC, d.ri) end
            local val, done = "site sync", false
            if have then done = have >= need; val = string.format("%d/%d", min(have, need), need) end
            rows[#rows + 1] = { k = "chal", name = c.n, sub = c.d, val = val, done = done,
                tip = { c.n, c.d, have and nil or "Counted on aggro.torpor.dk (last site sync)" } }
        end
    end
    local label = kind == "month" and "This month" or "This week"
    return { head = string.format("%s - resets in %s", label, GD.Dur(reset - t)), rows = rows,
        btns = { { kind == "month" and "Show week" or "Show month", function() GD.state.period = kind == "month" and "week" or "month" end } } }
end

function GD.AchModel(d, cur)
    local rows, more = {}, 0
    local list = {}
    for _, a in ipairs(d.ach or {}) do
        local have, need = GD.AchHave(a.r, cur)
        if have then
            if have < need then list[#list + 1] = { a = a, have = have, need = need, f = have / need } end
        else more = more + 1 end
    end
    table.sort(list, function(x, y) if x.f ~= y.f then return x.f > y.f end; return x.a.id < y.a.id end)
    for i = 1, min(#list, 60) do
        local e = list[i]
        rows[#rows + 1] = { k = "ach", name = e.a.n, sub = e.a.d, val = string.format("%d/%d", min(e.have, e.need), e.need), tip = { e.a.n, e.a.d, tostring(e.a.p or 0) .. " points - " .. tostring(e.a.c) } }
    end
    if more > 0 then rows[#rows + 1] = { k = "sec", name = more .. " more are tracked on aggro.torpor.dk" } end
    return { head = "Next achievements for you (counted in game since TorporSim 4.14)", rows = rows }
end

function GD.CalendarModel(d, t, cal)
    local reset = GD.NextReset(t)
    local rows = { { k = "cal", name = "EU raid reset", sub = (_G.date or os.date)("%a %H:%M", reset) .. " local (07:00 UTC)", val = "in " .. GD.Dur(reset - t),
        tip = { "EU raid reset", "Wednesday 07:00 UTC = " .. (_G.date or os.date)("%a %H:%M", reset) .. " your time" } } }
    rows[#rows + 1] = { k = "cal", name = "Monthly challenges renew", sub = "the 1st, Danish time", val = "in " .. GD.Dur(GD.MonthEnd(t) - t) }
    local nights = GD.NextNights(d.meta and d.meta.nights, t, 4)
    if #nights > 0 then rows[#rows + 1] = { k = "sec", name = "Raid nights (time by poll on the site)" } end
    for _, n in ipairs(nights) do rows[#rows + 1] = { k = "cal", name = "Raid night", sub = "Check the sign-up on aggro.torpor.dk", val = n.label } end
    local shown = 0
    for _, e in ipairs(type(cal) == "table" and cal or {}) do
        if tonumber(e.start) and e.start >= t - DAY and e.start <= t + 30 * DAY and shown < 8 then
            if shown == 0 then rows[#rows + 1] = { k = "sec", name = "Game calendar" } end
            shown = shown + 1
            rows[#rows + 1] = { k = "cal", name = tostring(e.title), sub = e.kind, val = (_G.date or os.date)("%d %b", e.start) }
        end
    end
    local U = ns.Updates
    local site
    if U and U.CalendarRows then
        for _, r in ipairs(U.CalendarRows(t)) do
            rows[#rows + 1] = r
            if r.k == "sec" and tostring(r.name):find("Guild events", 1, true) then site = true end
        end
    end
    -- the builder cannot read the site's events (they live in its database): they come with TorporSync or the signed site updates
    if not site then rows[#rows + 1] = { k = "sec", name = "Guild events arrive with TorporSync or the next TorporSim_Guild download" } end
    return { head = "Guild calendar", rows = rows }
end

-- model of one page; nil + GD.INSTALL when the data addon is missing
function GD.Model(key, t)
    local d = GD.Data()
    if not d then return absent() end
    t = t or now()
    local level = playerLevel()
    local _, class = call("UnitClass", "player")
    local _, race = call("UnitRace", "player")
    class, race = tostring(class or "WARRIOR"), tostring(race or "Human")
    if key == "dungeons" then return GD.DungeonModel(d, level, GD.state.exp)
    elseif key == "talents" then return GD.TalentModel(d, class)
    elseif key == "level" then return GD.LevelModel(d, level, race, class)
    elseif key == "challenges" or key == "achievements" then
        local cur = GD.Counters(GD.Ents(), level, d.ri)
        if key == "achievements" then return GD.AchModel(d, cur) end
        return GD.ChallengeModel(d, GD.state.period, t, cur, chardb().base)
    elseif key == "calendar" then return GD.CalendarModel(d, t, type(_G.TorporSimDB) == "table" and _G.TorporSimDB.calendar)
    end
    return absent()
end

---------------------------------------------------------------- features: item tooltip, quest tooltip, zone lore toast, slash
local added = setmetatable({}, { __mode = "k" })
local function addItem(tip, id, guard)
    if not opt("guildDrops") or not id then return end
    if guard and added[tip] == id then return end
    local line = GD.DropLine(id)
    if not line then return end
    added[tip] = id
    tip:AddLine("|cffF0B938TorporSim|r |cff9AA0AD" .. line .. "|r")
    if tip.Show then tip:Show() end
end
GD.AddItemLine = addItem
local hooked
function GD.HookTooltips()
    if hooked then return end
    hooked = true
    local TDP, E = _G.TooltipDataProcessor, _G.Enum
    if TDP and TDP.AddTooltipPostCall and E and E.TooltipDataType then
        pcall(TDP.AddTooltipPostCall, E.TooltipDataType.Item, function(tip, data)
            pcall(function()
                if tip ~= _G.GameTooltip and tip ~= _G.ItemRefTooltip then return end
                local id = data and tonumber(data.id)
                if not id then local _, link = tip:GetItem(); id = tonumber(tostring(link or ""):match("item:(%d+)")) end
                addItem(tip, id)
            end)
        end)
        if E.TooltipDataType.Quest then
            pcall(TDP.AddTooltipPostCall, E.TooltipDataType.Quest, function(tip, data)
                pcall(function() if tip == _G.GameTooltip then GD.AddQuestLines(tip, data and data.id) end end)
            end)
        end
    else
        for _, name in ipairs({ "GameTooltip", "ItemRefTooltip" }) do
            local tip = _G[name]
            if tip and tip.HookScript and (not tip.HasScript or tip:HasScript("OnTooltipSetItem")) then
                pcall(tip.HookScript, tip, "OnTooltipSetItem", function(t) pcall(function() local _, link = t:GetItem(); addItem(t, tonumber(tostring(link or ""):match("item:(%d+)")), true) end) end)
                pcall(tip.HookScript, tip, "OnTooltipCleared", function(t) added[t] = nil end)
            end
        end
    end
    -- quest log rows (classic quest log and the map quest log): post-hooks only
    for _, fn in ipairs({ "QuestMapLogTitleButton_OnEnter", "QuestLogTitleButton_OnEnter" }) do
        if type(_G[fn]) == "function" and _G.hooksecurefunc then
            pcall(_G.hooksecurefunc, fn, function(self)
                pcall(function()
                    local id = self.questID
                    if not id and self.questLogIndex and _G.C_QuestLog and _G.C_QuestLog.GetQuestIDForLogIndex then id = _G.C_QuestLog.GetQuestIDForLogIndex(self.questLogIndex) end
                    GD.AddQuestLines(_G.GameTooltip, id)
                end)
            end)
        end
    end
end
function GD.AddQuestLines(tip, qid)
    if not opt("guildQuests") or not tip or not qid then return end
    local lines = GD.QuestLines(qid)
    if not lines then return end
    tip:AddLine(" ")
    for i, l in ipairs(lines) do tip:AddLine((i == 1 and "|cffF0B938TorporSim|r " or "") .. l, 0.6, 0.63, 0.68, true) end
    if tip.Show then tip:Show() end
end

-- once per zone per character; bounded
function GD.ZoneToast(zone)
    if not opt("guildLore") or not zone or zone == "" then return false end
    local g = chardb()
    g.zones = type(g.zones) == "table" and g.zones or {}
    if g.zones[zone] then return false end
    local text = GD.Lore(zone)
    if not text then return false end
    local n = 0
    for _ in pairs(g.zones) do n = n + 1 end
    if n >= 200 then g.zones = {} end
    g.zones[zone] = true
    local T = ns.Theme
    if T and T.Toast then T.Toast(zone, fit(text, 130), opt("reduceMotion")) end
    return true
end
local pendingZone
function GD.OnEvent(e)
    if e == "PLAYER_ENTERING_WORLD" then
        GD.EnsureBase()
        if opt("guildDrops") or opt("guildQuests") then if GD.Installed() then GD.HookTooltips() end end
    end
    if e == "PLAYER_REGEN_ENABLED" then
        if pendingZone then local z = pendingZone; pendingZone = nil; GD.ZoneToast(z) end
        return
    end
    if e == "ZONE_CHANGED_NEW_AREA" or e == "PLAYER_ENTERING_WORLD" then
        if not GD.Installed() and not loaded() then return end
        local inInst = call("IsInInstance")
        if inInst then return end
        local zone = call("GetRealZoneText") or call("GetZoneText")
        if inCombat() then pendingZone = zone; return end
        if not GD.Data() then return end
        GD.ZoneToast(zone)
    end
end

function GD.Command(arg)
    arg = lc(arg)
    local U = ns.UI
    local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
    local fs = arg:match("^font%s*(%d+)")
    if fs then
        local v = ns.Settings and ns.Settings.Set and ns.Settings.Set("fontScale", tonumber(fs))
        if ns.Theme and ns.Theme.ApplyFontScale then ns.Theme.ApplyFontScale(v) end
        return say("font size " .. tostring(v) .. "%")
    end
    if arg == "status" or arg == "info" then
        local m = GD.Meta()
        return say(m and ("TorporSim_Guild data from " .. tostring(m.build) .. "; newer data: aggro.torpor.dk (Me page)") or GD.INSTALL)
    end
    if not GD.Data() then say(GD.INSTALL) end
    if U and U.Open then pcall(U.Open, "gdungeons") end
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_REGEN_ENABLED" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e) pcall(GD.OnEvent, e) end)
        GD.frame = f
    end)
end
return GD
