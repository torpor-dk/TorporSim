-- TorporSim: the Dungeons & Raids History page's data. The runs themselves are RunCard.lua's (TorporSimDB.chars[me].runs: inst,
-- title, when, dur, bosses, deaths, splits); this file adds what a run card does not keep, recorded while ns.Tracker has a run:
--   TorporSimCharDB.hist[t0] = { t0, start, mobs, xp, gold (copper), loot = { {id, link, who} }, rolls = { {id, link, who, roll, kind} } }
--   mine = { {id, link, pick, john, why, value, auto} }: your own roll choices and John's verdict (Rolls.lua; personal data)
-- No combat log on Forever: mobs and XP come from the XP chat line, gold from PLAYER_MONEY, loot and rolls from CHAT_MSG_LOOT.
-- ponytail: the chat patterns are the English client's; other locales record no mobs/loot/rolls (runs still show).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local H = {}
ns.History = H
local CAP, LOOTCAP, PENDCAP = 60, 40, 200

local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a = pcall(f, ...); if ok then return a end end
local function cdb() _G.TorporSimCharDB = _G.TorporSimCharDB or {}; local c = _G.TorporSimCharDB; c.hist = type(c.hist) == "table" and c.hist or {}; return c.hist end
local function key() return (pc(_G.UnitName, "player") or "?") .. "-" .. (pc(_G.GetRealmName) or "?") end
local function runs()
    local c = type(_G.TorporSimDB) == "table" and type(_G.TorporSimDB.chars) == "table" and _G.TorporSimDB.chars[key()]
    return c and type(c.runs) == "table" and c.runs or {}
end

-- the recorder's entry for the tracker's live run (nil outside a run)
local function live()
    local TR = ns.Tracker
    local r = TR and TR.Run and TR.Run()
    if type(r) ~= "table" or not r.t0 or r.finished then return nil end
    local h = cdb()
    local e = h[r.t0]
    if not e then
        e = { t0 = r.t0, mobs = 0, xp = 0, gold = 0, loot = {}, rolls = {}, pend = {} }
        h[r.t0] = e
        local ks = {}
        for t in pairs(h) do ks[#ks + 1] = t end
        table.sort(ks)
        for i = 1, #ks - CAP do h[ks[i]] = nil end
    end
    e.start = r.start or r.t0
    return e
end

H.Live = live -- Rolls.lua writes your own roll choices (e.mine) into the live run
H.Entries = cdb

local money
local function itemId(link) return tonumber(tostring(link or ""):match("item:(%d+)")) end
function H.OnEvent(ev, msg)
    if ev == "PLAYER_MONEY" then
        local m = tonumber(pc(_G.GetMoney))
        local e = live()
        if m and money and e and m > money then e.gold = e.gold + (m - money) end
        money = m
        return
    end
    local e = live()
    if not e or type(msg) ~= "string" then return end
    if ev == "CHAT_MSG_COMBAT_XP_GAIN" then
        local xp = tonumber(msg:match("dies, you gain (%d+) experience"))
        if xp then e.mobs, e.xp = e.mobs + 1, e.xp + xp end
    elseif ev == "CHAT_MSG_LOOT" then
        local link = msg:match("(|c%x+|Hitem:.-|h|r)")
        local id = itemId(link)
        if not id then return end
        local kind, roll, by = msg:match("^(%a+) Roll %- (%d+) for .- by (.+)$")
        if kind then
            e.pend = e.pend or {}
            local who = by == "You" and (pc(_G.UnitName, "player") or by) or by
            local key = id .. ":" .. who
            if not e.pend[key] then
                if (e.pendN or 0) >= PENDCAP then return end -- unresolved rolls (all passed) cannot pile up in SavedVariables
                e.pendN = (e.pendN or 0) + 1
            end
            e.pend[key] = { roll = tonumber(roll), kind = kind:lower() }
            return
        end
        local winner = msg:match("^(.-) won: ")
        if winner then
            if winner == "You" then winner = pc(_G.UnitName, "player") or winner end
            local p = (e.pend or {})[id .. ":" .. winner] or {}
            if #e.rolls < LOOTCAP then e.rolls[#e.rolls + 1] = { id = id, link = link, who = winner, roll = p.roll, kind = p.kind } end
            local pre = id .. ":" -- the item is decided: its roll lines are done
            for k in pairs(e.pend or {}) do if k:sub(1, #pre) == pre then e.pend[k] = nil; e.pendN = math.max(0, (e.pendN or 1) - 1) end end
            return
        end
        local who = msg:match("^You receive loot") and (pc(_G.UnitName, "player") or "You") or msg:match("^(.-) receives? loot")
        if who and #e.loot < LOOTCAP then e.loot[#e.loot + 1] = { id = id, link = link, who = who } end
    end
end

-- the recorder's entry for a stored run: the newest one that began at or before the run's start (within 3 hours)
local function extras(r)
    local best
    local s = r.start or r.when or 0
    for t, e in pairs(cdb()) do
        if (e.start == s or (t <= s and t >= s - 3 * 3600)) and (not best or t > best.t0) then best = e end
    end
    return best
end

-- the player's runs, newest first: { { r = RunCard entry, h = recorder extras or nil } }
function H.Runs()
    local out, rs = {}, runs()
    for i = #rs, 1, -1 do out[#out + 1] = { r = rs[i], h = extras(rs[i]) } end
    return out
end

-- runs of one instance: { n, best (s), avg (s) }
function H.Aggregate(list, inst)
    local n, sum, best = 0, 0, nil
    for _, r in ipairs(list) do
        r = r.r or r
        if r.inst == inst and (r.dur or 0) > 0 then
            n, sum = n + 1, sum + r.dur
            if not best or r.dur < best then best = r.dur end
        end
    end
    return { n = n, best = best, avg = n > 0 and math.floor(sum / n + 0.5) or nil }
end

function H.Delete(id)
    local rs = runs()
    for i, r in ipairs(rs) do
        if r.id == id then
            local e = extras(r)
            if e then cdb()[e.t0] = nil end
            table.remove(rs, i)
            return true
        end
    end
end

if type(_G.CreateFrame) == "function" then
    local f = _G.CreateFrame("Frame")
    if f and f.RegisterEvent then
        for _, e in ipairs({ "PLAYER_MONEY", "PLAYER_ENTERING_WORLD", "CHAT_MSG_COMBAT_XP_GAIN", "CHAT_MSG_LOOT" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, ev, msg)
            if ev == "PLAYER_ENTERING_WORLD" then money = tonumber(pc(_G.GetMoney)); return end
            pcall(H.OnEvent, ev, msg)
        end)
    end
end
