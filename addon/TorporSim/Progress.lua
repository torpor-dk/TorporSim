-- TorporSim: character progress, exported in TSIM-CHAR1 as `progress: { done, log, reps, xp, bind, money, skills, spells, trainer, lockouts, kills, loot, xpZones, res, items, achievements, stats, fights }` (Export.lua).
-- done = completed quest ids as ascending ranges "1-3,7"; log = quest log entries with objectives; reps = faction standings;
-- skills = weapon skills only. Every client call is under pcall: a missing API loses only its own field. Lua 5.1 only.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local P = {}
ns.Progress = P

local NS = ns.NoSecret or function(v) return v end -- secret values read as absent

-- pcall a global by name; returns the results, or nothing when the API is missing or errors
local function call(name, ...)
    local f = _G[name]
    if type(f) ~= "function" then return end
    local r = { pcall(f, ...) }
    if not r[1] then return end
    return unpack(r, 2)
end

-- tonumber of a call's first result; tonumber() with no value errors on 5.1
local function num(...) return tonumber((...)) end

function P.Ranges(ids)
    local a, seen = {}, {}
    for _, v in ipairs(ids) do
        v = tonumber(v)
        if v and not seen[v] then seen[v] = true; a[#a + 1] = v end
    end
    table.sort(a)
    local out, i = {}, 1
    while i <= #a do
        local j = i
        while a[j + 1] == a[j] + 1 do j = j + 1 end
        out[#out + 1] = (j > i) and (a[i] .. "-" .. a[j]) or tostring(a[i])
        i = j + 1
    end
    return table.concat(out, ",")
end

local function done_quests()
    local ids
    local C = _G.C_QuestLog
    if type(C) == "table" and type(C.GetAllCompletedQuestIDs) == "function" then
        local ok, l = pcall(C.GetAllCompletedQuestIDs)
        if ok and type(l) == "table" then ids = l end
    end
    if not ids and type(_G.GetQuestsCompleted) == "function" then
        local ok, m = pcall(_G.GetQuestsCompleted)
        if ok and type(m) == "table" then
            ids = {}
            for id, v in pairs(m) do if v then ids[#ids + 1] = id end end
        end
    end
    return ids and P.Ranges(ids) or nil
end

local function quest_log()
    local CP = ns.Compat
    local n = CP.NumQuestLogEntries()
    if not n then return nil end
    local log = {}
    for i = 1, n do
        local _, _, header, id = CP.QuestLogEntry(i)
        id = tonumber(id)
        if not header and id and id > 0 then
            local obj = {}
            for _, o in ipairs(CP.QuestObjectives(i, id)) do
                local name, have, need = o.text:match("^(.-):%s*(%d+)%s*/%s*(%d+)%s*$")
                if not name then have, need, name = o.text:match("^(%d+)%s*/%s*(%d+)%s+(.-)$") end -- retail text: "3/10 Boar Meat"
                if name then
                    obj[#obj + 1] = { text = name, have = tonumber(have), need = tonumber(need), done = o.done }
                else
                    obj[#obj + 1] = { text = o.text, have = o.have or (o.done and 1 or 0), need = o.need or 1, done = o.done }
                end
            end
            log[#log + 1] = { id = id, obj = obj }
        end
    end
    return log
end

local function reps()
    local n = ns.Compat.NumFactions()
    if not n then return nil end
    local out = {}
    for i = 1, n do
        local name, _, standing, bmin, bmax, val, _, _, header, _, hasRep, _, _, id = ns.Compat.FactionInfo(i)
        if name and (not header or hasRep) and tonumber(standing) then
            out[#out + 1] = {
                id = tonumber(id) or 0, name = name,
                standing = _G["FACTION_STANDING_LABEL" .. standing] or tostring(standing),
                tier = standing - 1, value = (val or 0) - (bmin or 0), max = (bmax or 0) - (bmin or 0),
            }
        end
    end
    return out
end

local function weapon_skills()
    local n = num(call("GetNumSkillLines"))
    if not n then return nil end
    local out, inside = {}, false
    for i = 1, n do
        local name, header, _, rank, _, _, max = call("GetSkillLineInfo", i)
        if header then
            inside = (name == "Weapon Skills")
        elseif inside and name then
            out[#out + 1] = { name = name, rank = rank or 0, max = max or 0 }
        end
    end
    return out
end

-- last `cap` entries of a list (oldest dropped first); nil when empty
local function tail(list, cap)
    if type(list) ~= "table" or #list == 0 then return nil end
    local out = {}
    for i = math.max(1, #list - cap + 1), #list do out[#out + 1] = list[i] end
    return out
end

-- C_SpellBook on retail-style clients (Forever), GetSpellTabInfo/GetSpellName on classic ones
local function spellTab(t)
    local SB = _G.C_SpellBook
    if type(SB) == "table" and SB.GetSpellBookSkillLineInfo then
        local ok, i = pcall(SB.GetSpellBookSkillLineInfo, t)
        if ok and type(i) == "table" then return nil, nil, i.itemIndexOffset, i.numSpellBookItems end
        return
    end
    return call("GetSpellTabInfo", t)
end
local function spellName(i)
    local SB = _G.C_SpellBook
    if type(SB) == "table" and SB.GetSpellBookItemName then
        local ok, name, sub = pcall(SB.GetSpellBookItemName, i, (_G.Enum and _G.Enum.SpellBookSpellBank and _G.Enum.SpellBookSpellBank.Player) or 0)
        if ok then return name, sub end
        return
    end
    return call("GetSpellName", i, "spell")
end
local function spells()
    local SB = _G.C_SpellBook
    local tabs = num(call("GetNumSpellTabs")) or (type(SB) == "table" and SB.GetNumSpellBookSkillLines and num(select(2, pcall(SB.GetNumSpellBookSkillLines))))
    if not tabs then return nil end
    local best, order = {}, {}
    for t = 1, tabs do
        local _, _, off, cnt = spellTab(t)
        for i = (off or 0) + 1, (off or 0) + (cnt or 0) do
            local name, rank = spellName(i)
            if name then
                local r = tonumber(tostring(rank or ""):match("(%d+)")) or 0
                if not best[name] then best[name] = r; order[#order + 1] = name
                elseif r > best[name] then best[name] = r end
            end
        end
    end
    local out = {}
    for _, name in ipairs(order) do out[#out + 1] = { name = name, rank = best[name] } end
    return tail(out, 400)
end

local function lockouts()
    local n = num(call("GetNumSavedInstances"))
    if not n then return nil end
    local t = tonumber((call("time"))) or os.time()
    local out = {}
    for i = 1, n do
        local name, id, secs = call("GetSavedInstanceInfo", i)
        if name and tonumber(secs) then out[#out + 1] = { name = name, id = tonumber(id) or 0, reset = t + tonumber(secs) } end
    end
    return tail(out, 40)
end

local function resistances()
    local names, out, any = { "fire", "nature", "frost", "shadow", "arcane" }, {}, false
    for i, k in ipairs(names) do
        local _, v = call("UnitResistance", "player", i + 1)
        v = tonumber(v)
        if v then out[k] = v; any = true end
    end
    return any and out or nil
end

-- bags 0-4 (all items, stacks merged per id) + the Log bank scan
local function items(bank)
    local by, list = {}, {}
    local function add(id, n, count, cons, loc)
        local key = loc .. id
        local r = by[key]
        if not r then
            r = { id = id, n = n, count = 0, loc = loc, cons = cons or nil }
            by[key] = r; list[#list + 1] = r
        end
        r.count = r.count + count
    end
    for _, bag in ipairs(ns.BagIDs()) do
        for slot = 1, num(ns.Compat.BagSlots(bag)) or 0 do
            local link = ns.Compat.BagLink(bag, slot)
            local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
            if id then
                local count = ns.Compat.BagCount(bag, slot)
                local nm, _, _, _, _, ty = ns.Compat.ItemInfo(id)
                add(id, nm or link:match("%[(.-)%]") or "", tonumber(count) or 1, ty == "Consumable", "bag")
            end
        end
    end
    for _, b in ipairs(bank or {}) do add(b.id, b.n, b.count or 1, b.cons, "bank") end
    return tail(list, 400)
end

-- in-game achievements { id, done, at? } (cap 500) and statistics { cat, name, qty } (cap 400); absent API = nil. Only when the client has the API.
local function achievements()
    local cats = call("GetCategoryList")
    if type(cats) ~= "table" then return nil end
    local out = {}
    for _, c in ipairs(cats) do
        for i = 1, num(call("GetCategoryNumAchievements", c)) or 0 do
            local id, _, _, done, month, day, year = call("GetAchievementInfo", c, i)
            id = tonumber(id)
            if id and #out < 500 then
                local e = { id = id, done = done and true or false }
                if done and tonumber(month) and tonumber(day) and tonumber(year) then
                    e.at = string.format("%04d-%02d-%02d", 2000 + tonumber(year) % 100, month, day)
                end
                out[#out + 1] = e
            end
        end
    end
    return #out > 0 and out or nil
end

local function statistics()
    local cats = call("GetStatisticsCategoryList")
    if type(cats) ~= "table" then return nil end
    local out = {}
    for _, c in ipairs(cats) do
        local cname = call("GetCategoryInfo", c)
        for i = 1, num(call("GetCategoryNumAchievements", c)) or 0 do
            local id, name = call("GetAchievementInfo", c, i)
            local v = id and tonumber((tostring(call("GetStatistic", id) or ""):gsub("[,%.%s]", "")))
            if v and type(name) == "string" and type(cname) == "string" and #out < 400 then out[#out + 1] = { cat = cname, name = name, qty = v } end
        end
    end
    return #out > 0 and out or nil
end

local function logged()
    local L = ns.Log
    if type(L) ~= "table" or type(L.Get) ~= "function" then return {} end
    local ok, g = pcall(L.Get)
    return (ok and type(g) == "table") and g or {}
end

function P.Export()
    local p = {}
    p.done = done_quests()
    p.log = quest_log()
    p.reps = reps()
    local cur, max = num(call("UnitXP", "player")), num(call("UnitXPMax", "player"))
    if cur and max then p.xp = { cur = cur, max = max, rested = num(call("GetXPExhaustion")) or 0 } end
    p.bind = call("GetBindLocation")
    p.money = num(NS(call("GetMoney")))
    p.skills = weapon_skills()
    p.spells = spells()
    p.lockouts = lockouts()
    p.res = resistances()
    local g = logged()
    local tr = g.trainer
    if type(tr) == "table" and type(tr.services) == "table" and #tr.services > 0 then
        p.trainer = { at = tr.at, services = tail(tr.services, 150) }
    end
    p.kills = tail(g.kills, 200)
    if ns.Log and ns.Log.KillTotals then local ok, t = pcall(ns.Log.KillTotals); if ok and #t > 0 then p.killTotals = t end end
    p.loot = tail(g.loot, 300)
    p.xpZones = tail(g.xpZones, 300)
    p.items = items(g.bank)
    p.achievements = achievements()
    p.stats = statistics()
    local cal = ns.Calendar
    if type(cal) == "table" and cal.Get then local ok, l = pcall(cal.Get); if ok then p.calendar = l end end
    local ss = ns.Session
    if type(ss) == "table" then
        local ok, l = pcall(ss.LastSession); if ok then p.lastSession = l end
        local ok2, h = pcall(ss.History); if ok2 then p.sessions = h end
    end
    if ns.Fights then local ok, f = pcall(ns.Fights.Export); if ok then p.fights = f end end
    if next(p) == nil then return nil end
    return p
end

return P
