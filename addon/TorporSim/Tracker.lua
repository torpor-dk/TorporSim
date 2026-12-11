-- TorporSim: dungeon/raid tracker. Entering an instance opens a small movable window: the bosses (ns.Instances, Data.lua, plus
-- the plan's drops for that zone) with their drops that are upgrades for you or on the plan's wanted list, killed bosses checked
-- off with their kill time, a run timer, and a loot feed that highlights upgrades. UX inspired by OneForAll by Smoergi.
-- Lean: outside instances only PLAYER_ENTERING_WORLD / ZONE_CHANGED_NEW_AREA; inside a few boss/loot events (no combat log).
-- The clock ticks once a second only while the window shows an unfinished run. No frames are made in combat.
-- A run ends at its last boss or when you leave alive (a corpse run does not end it): a card shows the clear time, bosses,
-- the drops that were upgrades for you and who got them, what you still miss there, and a recap for the chat box (you press
-- Enter; nothing is ever sent). TorporSimCharDB.runs keeps the last 10 cards; /tsim run 2 shows the second newest.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local TR = {}
ns.Tracker = TR

local RESUME, FEED, PER_BOSS, LINES, KEEP, UPS = 3600, 5, 3, 22, 10, 20
local INNER = { "ENCOUNTER_END", "BOSS_KILL", "CHAT_MSG_COMBAT_HOSTILE_DEATH", "CHAT_MSG_COMBAT_FRIENDLY_DEATH", "CHAT_MSG_LOOT", "PLAYER_REGEN_DISABLED", "GROUP_ROSTER_UPDATE", "UNIT_CONNECTION", "PLAYER_FLAGS_CHANGED" }

local Guard = ns.Guard or function(_, f) return f end
local NS = ns.NoSecret or function(v) return v end -- secret values read as absent
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d, e, g, h, i = pcall(f, ...); if ok then return NS(a), NS(b), NS(c), NS(d), NS(e), NS(g), NS(h), NS(i) end end
local function now() return pc(_G.time) or 0 end
local function idOf(s) return type(s) == "string" and tonumber(s:match("item:(%d+)")) or nil end
local function char()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    return _G.TorporSimCharDB
end
local function inCombat() return _G.InCombatLockdown and _G.InCombatLockdown() end

-- a client format string ("%s receives loot: %s.") -> anchored Lua pattern: magic characters escaped, %s -> (.+), %d -> (%d+)
local function fmtPattern(g)
    g = g:gsub("%%%d*%$?([sd])", function(k) return k == "s" and "\1" or "\2" end)
    g = g:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
    g = g:gsub("\1", "(.+)"):gsub("\2", "(%%d+)")
    return "^" .. g .. "$"
end
-- first spec {global name, English fallback, tag} whose pattern matches msg -> spec, captures...
local function scanFmt(msg, specs)
    if type(msg) ~= "string" then return nil end
    for _, sp in ipairs(specs) do
        local g = _G[sp[1]]
        local c = { msg:match(fmtPattern(type(g) == "string" and g or sp[2])) }
        if c[1] then return sp, unpack(c) end
    end
end
-- only real loot lines (not "Bob has selected Need for: [x]" roll lines); tag "self" = "You receive ..."
local LOOT = { { "LOOT_ITEM_SELF_MULTIPLE", "You receive loot: %sx%d.", "self" }, { "LOOT_ITEM_SELF", "You receive loot: %s.", "self" },
    { "LOOT_ITEM_PUSHED_SELF_MULTIPLE", "You receive item: %sx%d.", "self" }, { "LOOT_ITEM_PUSHED_SELF", "You receive item: %s.", "self" },
    { "LOOT_ITEM_MULTIPLE", "%s receives loot: %sx%d." }, { "LOOT_ITEM", "%s receives loot: %s." } }
local DEATH = { { "UNITDIESOTHER", "%s dies." }, { "SELFKILLOTHER", "You have slain %s!" }, { "PARTYKILLOTHER", "%s is slain by %s!" } }

---------------------------------------------------------------- data
-- zone id of the instance you are in (party/raid), or nil: instance map id via Panels.MapIds, else the instance name
function TR.CurrentZone()
    local name, itype, _, _, _, _, _, mapId = pc(_G.GetInstanceInfo)
    if itype ~= "party" and itype ~= "raid" then return nil end
    local MAP = ns.Panels and ns.Panels.MapIds or {}
    for z, m in pairs(MAP) do if m == mapId and ns.Instances and ns.Instances[z] then return z end end
    for z, d in pairs(ns.Instances or {}) do if d[1] == name then return z end end
    local p = _G.TorporSimDB and _G.TorporSimDB.plan -- a zone only the plan knows
    for z, n in pairs(p and p.names and p.names.zone or {}) do if n == name then return z end end
end

-- how much an item is worth to you: gear-value % (Level.lua), the plan's EP gain, or "wanted" for plan items
local function worth(id)
    local w = ns.Wanted and ns.Wanted(id)
    local LV = ns.Level
    local g = LV and LV.UpgradeGain and LV.UpgradeGain(id)
    local pct = g and LV.GearPct and LV.GearPct(g)
    if not g and not w then return nil end
    return { id = id, pct = pct, gain = g, wanted = w and true or false, rank = w and w.rank }
end
TR.Worth = worth

-- bosses of zone `z`: {npc, name, items = {worth...} (best first, upgrades and wanted only), killed = time|nil}
function TR.Bosses(z, kills)
    kills = kills or {}
    local out, byNpc = {}, {}
    local inst = ns.Instances and ns.Instances[z]
    for _, b in ipairs(inst and inst[2] or {}) do
        local e = { npc = b[1], name = b[2], ids = {} }
        for _, id in ipairs(b[3]) do e.ids[#e.ids + 1] = id end
        out[#out + 1] = e; byNpc[b[1]] = e
    end
    local p = _G.TorporSimDB and _G.TorporSimDB.plan
    for _, d in ipairs(p and p.drops or {}) do -- the plan's drops for this zone join their boss (or add it)
        if d[2] == z and d[3] and d[3] > 0 then
            local e = byNpc[d[3]]
            if not e then
                local n = p.names and p.names.npc and p.names.npc[d[3]] or L["Unknown boss"]
                e = { npc = d[3], name = n, ids = {} }; out[#out + 1] = e; byNpc[d[3]] = e
            end
            e.ids[#e.ids + 1] = d[1]
        end
    end
    for _, e in ipairs(out) do
        local items, seen = {}, {}
        local own = ns.OwnedItems and ns.OwnedItems() or {}
        for _, id in ipairs(e.ids) do
            if not seen[id] and not own[id] then
                seen[id] = true
                local w = worth(id)
                if w then items[#items + 1] = w end
            end
        end
        table.sort(items, function(a, b)
            if a.wanted ~= b.wanted then return a.wanted end
            return (a.pct or a.gain or 0) > (b.pct or b.gain or 0)
        end)
        e.items, e.ids = items, nil
        e.killed = kills[e.npc] or kills[e.name]
    end
    return out
end

---------------------------------------------------------------- run state (TorporSimCharDB.run survives /reload)
local run
function TR.Run() return run end

function TR.Enter()
    local z = TR.CurrentZone()
    if not z then
        if run then
            run.last = now()
            if not run.finished and not pc(_G.UnitIsDeadOrGhost, "player") then TR.EndRun(run) end -- a ghost is on a corpse run
            local C, last = ns.Consent, char().runs and char().runs[1]
            if C and C.Answered and not C.Answered("podium") and type(last) == "table" and last.guild and last.t0 == run.t0 and _G.C_Timer and _G.C_Timer.After then
                _G.C_Timer.After(5, function() pcall(C.Ask, "podium") end) -- one question, outside the instance (Ask never asks twice)
            end
        end
        run = nil -- outside: no stale run in the window (char().run keeps it for a resume and the "last run" line)
        TR.SetInside(false)
        return nil
    end
    local saved = char().run
    if type(saved) == "table" and saved.zone == z and now() - (saved.last or 0) < RESUME then run = saved; run.last = now()
    else
        run = { zone = z, t0 = now(), kills = {}, loot = {}, last = now() }
        char().run = run
    end
    TR.SetInside(true)
    TR.Show()
    return run
end

local function allDead(r)
    for _, b in ipairs(TR.Bosses(r.zone, r.kills)) do if not b.killed then return false end end
    return true
end

local function killed(name)
    if not run or not name then return end
    for _, b in ipairs(TR.Bosses(run.zone)) do
        if b.name == name and not run.kills[b.npc] then
            run.kills[b.npc] = now() - run.t0; run.last = now()
            run.splits = run.splits or {}
            run.splits[#run.splits + 1] = { boss = b.name, t = now() - (run.start or run.t0) }
            run.podFor = b.name -- the boss podium is read once out of combat (TR.BossPod)
            local last = allDead(run)
            if last then run.finished = now(); if TR.StopClock then TR.StopClock() end end -- the last boss stops the clock and ends the run
            if not inCombat() then TR.BossPod() end -- finished: no toast, the card shows
            if last then TR.EndRun(run) end
            TR.Refresh()
            return true
        end
    end
end
TR.Killed = killed

-- CHAT_MSG_LOOT: "You receive loot: [x]." / "Name receives loot: [x]." only (the client's LOOT_ITEM* strings; roll lines are
-- ignored); upgrades for you are highlighted
function TR.Loot(msg)
    if not run then return end
    local sp, c1 = scanFmt(msg, LOOT)
    if not sp then return end
    local id = idOf(msg)
    if not id then return end
    local link = msg:match("(|c%x+|Hitem:.-|h|r)") or ("item:" .. id)
    local who = sp[3] == "self" and L["You"] or c1
    local w = worth(id)
    run.loots = run.loots or {}; run.loots[who] = (run.loots[who] or 0) + 1
    table.insert(run.loot, 1, { id = id, link = link, who = who, up = w and true or false, pct = w and w.pct })
    while #run.loot > FEED do table.remove(run.loot) end
    if w then run.ups = run.ups or {}; if #run.ups < UPS then run.ups[#run.ups + 1] = { link = link, who = who, pct = w.pct } end end
    run.last = now()
    TR.Refresh()
end

-- CHAT_MSG_COMBAT_FRIENDLY_DEATH: "Bob dies." / "You die."; only group members count (mobs of a friendly faction are ignored)
function TR.Died(msg)
    if not run or type(msg) ~= "string" then return end
    local sp, name = scanFmt(msg, { { "UNITDIESOTHER", "%s dies." } })
    local who = name
    if not who and msg == (_G.UNITDIESSELF or "You die.") then who = L["You"] end
    if not who then return end
    local mine = who == L["You"] or ns.IsMe(who)
    local units = ns.Awards and ns.Awards.Units and ns.Awards.Units() or { "party1", "party2", "party3", "party4" }
    for _, u in ipairs(units) do if not mine and u ~= "player" and ns.SameName(who, ns.UnitFullName(u)) then mine = true end end
    if not mine then return end
    run.deaths = run.deaths or {}; run.deaths[who] = (run.deaths[who] or 0) + 1
end

function TR.Clock(sec)
    sec = math.max(0, math.floor(sec or 0))
    local f = math.floor
    if sec >= 3600 then return string.format("%d:%02d:%02d", f(sec / 3600), f(sec % 3600 / 60), sec % 60) end
    return string.format("%d:%02d", f(sec / 60), sec % 60)
end

local function zoneName(z)
    local inst = ns.Instances and ns.Instances[z]
    local p = _G.TorporSimDB and _G.TorporSimDB.plan
    return inst and inst[1] or (p and p.names and p.names.zone and p.names.zone[z]) or L["Unknown dungeon"]
end

---------------------------------------------------------------- dungeon timer (M+ style, on this same window)
-- Par and the guild's best come from the site (signed update kind "par" -> TR.SetPar): {[instanceId] = {par, runs, best = {total, splits = {boss = secs}}}}.
-- No par yet: plain elapsed time and splits against your own best (TorporSimCharDB.best). The clock starts at the first combat inside.
local TIERS = { { "gold", 0.6 }, { "silver", 0.8 }, { "bronze", 1.0 } }
local PROVISIONAL = 5
local function timerOn()
    local S = ns.Settings
    return not (S and S.Get and S.Get("timer") == false)
end
local function instOf(z) local MAP = ns.Panels and ns.Panels.MapIds or {}; return MAP[z] or z end
local function pdb() _G.TorporSimDB = _G.TorporSimDB or {}; return _G.TorporSimDB end
function TR.SetPar(t) if type(t) == "table" then pdb().par = t end end
local function parOf(z) local p = pdb().par; p = type(p) == "table" and p[instOf(z)] or (type(p) == "table" and p[tostring(instOf(z))]); return type(p) == "table" and p or nil end
local function bestOf(z)
    local p = parOf(z)
    if p and type(p.best) == "table" then return p.best, true end
    local b = char().best
    b = type(b) == "table" and b[instOf(z)] or nil
    return type(b) == "table" and b or nil, false
end
-- inline medal / record icon for chat-style text: "|T...:size|t"
local MEDIA = "Interface\\AddOns\\TorporSim\\Media\\"
function TR.MedalIcon(tier, size) return tier and ("|T" .. MEDIA .. "medal_" .. tier .. ".tga:" .. (size or 14) .. "|t") or "" end
function TR.RecordIcon(size) return "|T" .. MEDIA .. "record_badge.tga:" .. (size or 14) .. "|t" end
-- medal for a clear time against par: gold <= 60 %, silver <= 80 %, bronze <= 100 %, else nil
function TR.Tier(secs, par)
    if not par or par <= 0 or not secs then return nil end
    for _, t in ipairs(TIERS) do if secs <= par * t[2] then return t[1] end end
end
-- bar segments: for each medal the time left until its limit (negative = missed), and how much of its span is still unspent
function TR.BarState(elapsed, par)
    if not par or par <= 0 then return nil end
    local out, prev = {}, 0
    for _, t in ipairs(TIERS) do
        local lim = par * t[2]
        out[#out + 1] = { tier = t[1], limit = lim, left = lim - elapsed, frac = math.max(0, math.min(1, (lim - math.max(elapsed, prev)) / (lim - prev))), width = (lim - prev) / par }
        prev = lim
    end
    return { segments = out, over = elapsed > par and elapsed - par or nil }
end
-- graphic bar: fill share (elapsed/par, clamped 0-1) and the pace tint: gold <= 60 %, silver <= 80 %, copper <= par, crimson past par
local PACE = { gold = { 1, 0.835, 0.353 }, silver = { 0.784, 0.847, 0.91 }, bronze = { 1, 0.541, 0.239 }, over = { 1, 0.29, 0.29 } } -- FFD55A C8D8E8 FF8A3D FF4A4A
function TR.BarFill(elapsed, par)
    if not par or par <= 0 then return nil end
    local tier = TR.Tier(elapsed, par)
    return math.max(0, math.min(1, elapsed / par)), PACE[tier or "over"], tier or "over"
end
-- timer_bar.tga (512x64): the track inside the gold frame runs from x 30 to 482 of 512, 21 to 43 of 64; the notches sit at 60/80/100 % of it
TR.BAR = { w = 512, h = 64, l = 30, r = 482, t = 21, b = 43 }
-- x offset (px) of a share 0-1 of the track when the art is drawn `width` px wide
function TR.BarX(share, width) local B = TR.BAR; return (B.l + share * (B.r - B.l)) / B.w * width end
local BAR_ROWS = 3 -- text rows the bar takes: labels above the notches, then the bar
local function elapsedOf(r) return math.max(0, (r.finished or now()) - (r.start or r.t0 or now())) end

-- the timer lines of the window: deaths + clock, medal times, boss splits against the best; {} when the timer is off
function TR.TimerLines(r)
    if not r or not timerOn() then return {} end
    local out, el = {}, elapsedOf(r)
    local par = parOf(r.zone)
    local ptime = par and tonumber(par.par)
    local nd = 0
    for _, n in pairs(r.deaths or {}) do nd = nd + n end
    local head = string.format(L["%d deaths"], nd) .. "   " .. TR.Clock(el)
    if ptime then head = head .. " / " .. TR.Clock(ptime) .. ((par.runs or 0) < PROVISIONAL and ("  " .. L["provisional"]) or "") end
    local late = ptime and el > ptime
    out[#out + 1] = { head, 1, late and 0.3 or 1, late and 0.3 or 1 }
    local bs = ptime and TR.BarState(el, ptime)
    if bs and TR.graphic then -- the frame draws the bar over these rows
        out[#out + 1] = { "", 1, 1, 1, bar = { bs = bs, elapsed = el, par = ptime } }
        for _ = 2, BAR_ROWS do out[#out + 1] = { "", 1, 1, 1 } end
    elseif bs then
        local t = {}
        for _, sg in ipairs(bs.segments) do t[#t + 1] = TR.MedalIcon(sg.tier) .. " " .. (sg.left >= 0 and TR.Clock(sg.left) or "-") end
        out[#out + 1] = { table.concat(t, "  "), 0.9, 0.8, 0.3 }
        if bs.over then out[#out + 1] = { "+" .. TR.Clock(bs.over), 1, 0.3, 0.3 } end
    end
    return out
end

-- "[8:40] Boss (-0:27)": the split against the best (guild or yours); nil best = no difference shown
function TR.SplitText(boss, t, best)
    local b = best and best.splits and best.splits[boss]
    local s = string.format("[%s] %s", TR.Clock(t), boss)
    if b then local d = t - b; s = s .. string.format(" (%s%s)", d < 0 and "-" or "+", TR.Clock(math.abs(d))) end
    return s
end

-- "The Deadmines  2:05  1/2" for a run (the clock stops at the last boss or when you left)
local function summary(r)
    local name = zoneName(r.zone)
    local bosses = TR.Bosses(r.zone, r.kills)
    local dead = 0
    for _, b in ipairs(bosses) do if b.killed then dead = dead + 1 end end
    return string.format("%s  %s  %d/%d", name, TR.Clock((r.finished or (r == run and now()) or r.last or r.t0) - r.t0), dead, #bosses), bosses
end

-- the window's text lines: {text, r, g, b}; pure, so tests read it without frames. Header, loot feed, then the bosses (the
-- next unkilled boss lists its upgrade drops, later ones only a count); never more than LINES.
function TR.Lines()
    if not run then
        local out = { { L["No active run"], 1, 0.82, 0 } }
        local last = char().run
        if type(last) == "table" and last.zone then out[#out + 1] = { L["Last run"] .. ": " .. (summary(last)), 0.7, 0.7, 0.7 } end
        return out
    end
    local head, bosses = summary(run)
    local out = { { head, 1, 0.82, 0 } }
    for _, l in ipairs(TR.TimerLines(run)) do out[#out + 1] = l end
    local best = bestOf(run.zone)
    local splitOf = {}
    for _, sp in ipairs(run.splits or {}) do splitOf[sp.boss] = sp.t end
    if #run.loot > 0 then
        out[#out + 1] = { L["Loot"], 1, 0.82, 0 }
        for _, e in ipairs(run.loot) do
            local t = e.who .. ": " .. e.link .. (e.up and ("  " .. (e.pct and string.format("%+.1f%%", e.pct) or L["Upgrade"])) or "")
            if e.up then out[#out + 1] = { t, 0.2, 1, 0.2 } else out[#out + 1] = { t, 0.7, 0.7, 0.7 } end
        end
    end
    local nextShown = false
    for _, b in ipairs(bosses) do
        if b.killed then
            out[#out + 1] = { "|TInterface\\RAIDFRAME\\ReadyCheck-Ready:12|t " .. TR.SplitText(b.name, splitOf[b.name] or b.killed, best), 0.5, 0.8, 0.5 }
        elseif not nextShown then
            nextShown = true
            out[#out + 1] = { "> " .. b.name, 1, 1, 1 }
            for i, it in ipairs(b.items) do
                if i > PER_BOSS then out[#out + 1] = { string.format("      " .. L["+%d more"], #b.items - PER_BOSS), 0.6, 0.6, 0.6 }; break end
                local n = ns.Panels and ns.Panels.GetItem and ns.Panels.GetItem(it.id)
                local tag = it.pct and string.format("%+.1f%%", it.pct) or (it.rank and ("#" .. it.rank)) or L["wanted"]
                out[#out + 1] = { string.format("      %s  %s", n or ("item " .. it.id), tag), 0.2, 1, 0.2 }
            end
        else
            local n = #b.items
            out[#out + 1] = { "   " .. b.name .. (n > 0 and ("  " .. string.format(n == 1 and L["%d upgrade"] or L["%d upgrades"], n)) or ""), 0.9, 0.9, 0.9 }
        end
    end
    while #out > LINES do table.remove(out) end
    return out
end

---------------------------------------------------------------- window
local frame, ticker, pendingShow
local function db() _G.TorporSimDB = _G.TorporSimDB or {}; return _G.TorporSimDB end

local BAR_W = 234
-- bar frame b (see makeBar) for state s on text row `row`; refreshed by paint, so no faster than the tracker's own ticker
function TR.PaintBar(b, s, row)
    local w = BAR_W
    b:ClearAllPoints(); b:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -8 - row * 14); b:Show()
    local share, c = TR.BarFill(s.elapsed, s.par)
    local inL, inR = TR.BarX(0, w), TR.BarX(1, w)
    local u = w / TR.BAR.w
    b.fill:ClearAllPoints()
    b.fill:SetPoint("TOPLEFT", b, "TOPLEFT", inL, -TR.BAR.t * u)
    b.fill:SetSize(math.max(1, (inR - inL) * share), (TR.BAR.b - TR.BAR.t) * u)
    b.fill:SetVertexColor(c[1], c[2], c[3], 1)
    local n = #s.bs.segments
    for i, sg in ipairs(s.bs.segments) do
        local fs = b.labels[i]
        fs:ClearAllPoints()
        fs:SetPoint(i == n and "BOTTOMRIGHT" or "BOTTOM", b, "TOPLEFT", TR.BarX(sg.limit / s.par, w) + (i == n and 6 or 0), 0)
        if i == n and s.bs.over then fs:SetText("+" .. TR.Clock(s.bs.over)); fs:SetTextColor(PACE.over[1], PACE.over[2], PACE.over[3])
        else fs:SetText(TR.MedalIcon(sg.tier, 12) .. " " .. (sg.left >= 0 and TR.Clock(sg.left) or "-")); fs:SetTextColor(1, 1, 1) end
    end
end

-- the bar's frame; nil (text fallback) when the client cannot make textures
local function makeBar(f)
    local ok, b = pcall(function()
        local b = _G.CreateFrame("Frame", nil, f)
        b:SetSize(BAR_W, BAR_W / 8)
        b.fill = b:CreateTexture(nil, "ARTWORK")
        b.fill:SetTexture(MEDIA .. "timer_fill.tga")
        local fr = b:CreateTexture(nil, "OVERLAY")
        fr:SetAllPoints(); fr:SetTexture(MEDIA .. "timer_bar.tga")
        b.labels = {}
        for i = 1, #TIERS do b.labels[i] = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall") end
        return b
    end)
    return ok and b or nil
end

local function paint()
    if not frame or not frame:IsShown() then return end
    local lines = TR.Lines()
    local barAt
    for i, fs in ipairs(frame.lines) do
        local l = lines[i]
        if l then fs:SetText(l[1]); fs:SetTextColor(l[2], l[3], l[4]); fs:Show(); if l.bar then barAt = i end else fs:Hide() end
    end
    if frame.art then frame.art:SetShown(barAt ~= nil) end -- timer_frame panel while a timed run is shown
    if frame.bar then
        if barAt then TR.PaintBar(frame.bar, lines[barAt].bar, barAt) else frame.bar:Hide() end
    end
    frame:SetHeight(16 + math.min(#lines, LINES) * 14)
end

local function tick(on)
    if ticker then ticker:Cancel(); ticker = nil end
    local T = _G.C_Timer
    if on and T and T.NewTicker then ticker = T.NewTicker(1, paint) end
end

local function make()
    local f = _G.CreateFrame("Frame", "TorporSimTracker", _G.UIParent, "BackdropTemplate")
    f:SetSize(250, 120); f:SetMovable(true); f:EnableMouse(true); f:SetClampedToScreen(true); f:RegisterForDrag("LeftButton")
    local pos = db().trackerPos
    if type(pos) == "table" and type(pos[1]) == "string" then f:SetPoint(pos[1], _G.UIParent, pos[2], pos[3], pos[4]) else f:SetPoint("RIGHT", -80, 80) end
    if f.SetBackdrop then f:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } }); f:SetBackdropColor(0, 0, 0, 0.7) end
    f.art = f:CreateTexture(nil, "BACKGROUND"); f.art:SetAllPoints(); f.art:SetTexture(MEDIA .. "timer_frame.tga"); f.art:Hide()
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local p, _, rp, x, y = self:GetPoint()
        db().trackerPos = { p, rp, x, y }
    end)
    f:SetScript("OnMouseUp", function(_, btn) if btn == "RightButton" then TR.Hide() end end) -- right-click: close for this run
    f.lines = {}
    for i = 1, LINES do
        local fs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetPoint("TOPLEFT", 8, -8 - (i - 1) * 14); fs:SetWidth(234); fs:SetJustifyH("LEFT"); fs:SetWordWrap(false)
        f.lines[i] = fs
    end
    f:SetScript("OnHide", function() tick(false) end)
    f.bar = makeBar(f)
    TR.graphic = f.bar ~= nil
    frame = f
    TR.frame = f
    return f
end

function TR.Show(force)
    if not force and (not run or (run.hidden and run.hidden == run.t0)) then return end
    if not _G.CreateFrame then return end
    if not frame and inCombat() then pendingShow = true; return end
    if not frame then make() end
    frame:Show(); paint()
    tick(run and not allDead(run))
end
function TR.StopClock() tick(false) end

function TR.Hide()
    if run then run.hidden = run.t0 end
    if frame then frame:Hide() end
end

function TR.Toggle()
    if frame and frame:IsShown() then return TR.Hide() end
    if not run then run = TR.Enter() end
    if run then run.hidden = nil end
    TR.Show(true) -- outside an instance: "No active run" and the last run
end

-- repaint, at most every half second (bag/gear/plan events come in bursts)
local due
function TR.Refresh()
    if not frame or not frame:IsShown() then return end
    local T = _G.C_Timer
    if not (T and T.After) then return paint() end
    if due then return end
    due = true
    T.After(0.5, function() due = false; paint() end)
end

---------------------------------------------------------------- end-of-run card
local card, cardRec, pendingCard
local CARD_LINES = 12

-- a run's card record -> TorporSimCharDB.runs (newest first, last KEEP; a resumed run replaces its own card), then shown.
-- Runs without a kill leave no card.
function TR.EndRun(r)
    if type(r) ~= "table" or not r.zone or type(r.kills) ~= "table" or not next(r.kills) then return nil end
    local bosses = TR.Bosses(r.zone, r.kills)
    local dead, miss, seen, ups = 0, {}, {}, {}
    for _, b in ipairs(bosses) do
        if b.killed then dead = dead + 1 end
        for _, it in ipairs(b.items) do if it.wanted and not seen[it.id] then seen[it.id] = true; miss[#miss + 1] = it.id end end
    end
    for i, u in ipairs(r.ups or {}) do ups[i] = { link = u.link, who = u.who, pct = u.pct } end
    local rec = { t0 = r.t0, zone = r.zone, name = zoneName(r.zone), secs = math.max(0, (r.finished or now()) - (r.t0 or 0)),
        dead = dead, total = #bosses, ups = ups, miss = miss }
    rec.start, rec.splits, rec.wipes = r.start or r.t0, r.splits, r.wipes
    local RL = ns.Rolls and ns.Rolls.RunLoot -- your loot rolls: { won, passed, greedValue, text } (Rolls.lua; the card shows the text)
    if RL then local ok, x = pcall(RL, r.t0); rec.loot = ok and x or nil end
    if rec.dead == rec.total and timerOn() then -- cleared: medal against par, and the best splits (yours; the guild's come with the par)
        local el = math.max(0, (r.finished or now()) - (r.start or r.t0 or now()))
        local par = parOf(r.zone)
        rec.clock = el
        if par and tonumber(par.par) then rec.par, rec.tier, rec.pct = tonumber(par.par), TR.Tier(el, tonumber(par.par)), math.floor(el / tonumber(par.par) * 100 + 0.5) end
        local b, guild = bestOf(r.zone)
        rec.record = guild and b.total and el < b.total or nil
        local mine = char().best
        if type(mine) ~= "table" then mine = {}; char().best = mine end
        local id = instOf(r.zone)
        if not mine[id] or el < (mine[id].total or math.huge) then
            local sp = {}
            for _, x in ipairs(r.splits or {}) do sp[x.boss] = x.t end
            mine[id] = { total = el, splits = sp }
        end
    end
    local AW, RC = ns.Awards, ns.RunCard
    if AW and RC and RC.Enabled() then -- awards, models and the stored run: all under pcall, never block the plain card
        pcall(function()
            local MAP = ns.Panels and ns.Panels.MapIds or {}
            rec.inst, rec.when, rec.kills = MAP[r.zone] or r.zone, r.finished or now(), r.kills
            local ms, raid = AW.Snapshot(r)
            local present = 0
            for _, m in ipairs(ms) do if not m.away then present = present + 1 end end
            rec.members, rec.raid, rec.size = ms, raid or nil, present
            rec.podium, rec.place = AW.Podium(ms)
            rec.guild = AW.IsGuildRun(ms, raid) or nil
            rec.bossPods = r.bossPods
            rec.awards = AW.Compute(rec)
            rec.banner = AW.Banner(rec)
            RC.Store(rec)
        end)
    end
    local c = char()
    local runs = type(c.runs) == "table" and c.runs or {}
    if type(runs[1]) == "table" and runs[1].t0 == r.t0 then runs[1] = rec else table.insert(runs, 1, rec) end
    while #runs > KEEP do table.remove(runs) end
    c.runs = runs
    TR.ShowCard(1)
    return rec
end

-- theme colour helpers (plain text when Theme.lua is not loaded, as in the unit tests)
local function hex(c, t) local T = ns.Theme; return T and T.Hex and T.Hex(c, t) or tostring(t) end
local function classHex(cls, t) local T = ns.Theme; return T and T.ClassColor and ("|cff" .. T.ClassColor(cls).hex .. tostring(t) .. "|r") or tostring(t) end
local PODIUM_MEDAL = { "gold", "silver", "bronze" }
-- one ranked podium entry {name, class, v} -> medal icon + class-coloured name, bright value (owner 2026-12-11: no plain "1. Ann 20K")
function TR.PodEntry(i, x, size)
    local short = ns.Awards and ns.Awards.Short or tostring
    return TR.MedalIcon(PODIUM_MEDAL[i], size or 14) .. " " .. classHex(x.class, x.name or "?"), hex("white", short(x.v))
end

-- the card's text lines {text, r, g, b, kind, rich}; pure. kind: head, medal, good, status, muted, banner, pod, place, extra, miss;
-- rich: the same text with theme colours (the painter draws it; text stays plain for the recap and the tests); pod lines carry
-- {field, label, top 3} in [6]
function TR.CardLines(rec)
    local clock, bosses = TR.Clock(rec.secs), string.format("%d/%d", rec.dead or 0, rec.total or 0)
    local cleared = rec.dead == rec.total
    local out = { { string.format("%s  %s  %s", rec.name or "?", clock, bosses), 1, 0.82, 0, "head",
            hex("gold", rec.name or "?") .. "    " .. hex("muted", L["Time"]) .. " " .. hex("white", clock) .. "    " .. hex("muted", L["Bosses"]) .. " " .. hex("white", bosses) },
        { cleared and L["Cleared"] or L["Left the instance"], 0.7, 0.7, 0.7, "status", cleared and hex("green", L["Cleared"]) or nil } }
    if #(rec.ups or {}) == 0 then out[#out + 1] = { L["No upgrades dropped for you"], 0.7, 0.7, 0.7, "muted" }
    elseif rec.awards and #rec.awards > 0 then out[#out + 1] = { string.format(L["%d upgrades for you"], #rec.ups), 0.2, 1, 0.2, "good" }
    else
        out[#out + 1] = { L["Upgrades for you"], 1, 0.82, 0, "good" }
        for _, u in ipairs(rec.ups) do
            if #out >= CARD_LINES - 2 then break end
            out[#out + 1] = { string.format("  %s  %s%s", u.link, u.who or "?", u.pct and string.format("  %+.1f%%", u.pct) or ""), 0.2, 1, 0.2, "good" }
        end
    end
    if rec.banner then table.insert(out, 2, { rec.banner, 1, 0.82, 0, "banner" }) end
    if rec.clock then
        local t = rec.tier and (TR.MedalIcon(rec.tier, 20) .. " " .. L[rec.tier:sub(1, 1):upper() .. rec.tier:sub(2)] .. " ") or ""
        t = t .. TR.Clock(rec.clock) .. (rec.pct and string.format(L[" (%d%% of par)"], rec.pct) or "") .. ((rec.wipes or 0) > 0 and ("  " .. string.format(L["%d wipes"], rec.wipes)) or "")
        table.insert(out, 2, { t, 1, 0.82, 0, "medal" })
        if rec.record then table.insert(out, 3, { TR.RecordIcon(18) .. " " .. L["New guild record!"], 0.2, 1, 0.2, "good" }) end
    end
    local AW = ns.Awards
    if AW and AW.PlaceText then
        if rec.raid then -- the raid's top 3 per field (the card has models for the 3 award winners only)
            for _, f in ipairs({ { "dmg", "Damage" }, { "heal", "Healing" } }) do
                local l = rec.podium and rec.podium[f[1]]
                if l then out[#out + 1] = { L[f[2]] .. ": " .. AW.TopText(l), 0.9, 0.9, 0.9, "pod", { f[1], L[f[2]], l } } end
            end
        end
        local pl = AW.PlaceText(rec.place)
        if pl then
            local rich = hex("gold", L["Your placement"] .. ":") .. " " .. pl:gsub("^.-: ", ""):gsub("(#%d+)", function(r) return hex("gold", r) end)
            out[#out + 1] = { pl, 1, 1, 1, "place", rich }
        end
        for _, l in ipairs(AW.CardExtra(rec)) do l[5] = "extra"; out[#out + 1] = l end
    end
    local miss = rec.miss or {}
    if #miss == 0 then out[#out + 1] = { L["Nothing on your list is left here"], 0.7, 0.7, 0.7, "muted" }
    else
        local names = {}
        for i, id in ipairs(miss) do
            if i > 3 then names[#names + 1] = string.format(L["+%d more"], #miss - 3); break end
            names[i] = ns.Panels and ns.Panels.GetItem and ns.Panels.GetItem(id) or ("item " .. id)
        end
        out[#out + 1] = { string.format(L["Still missing here: %s"], table.concat(names, ", ")), 1, 1, 1, "miss",
            hex("muted", L["Still missing here:"]) .. " " .. hex("white", table.concat(names, ", ")) }
    end
    return out
end

-- one chat line (255 bytes max; links are never cut): "TorporSim: The Deadmines 23:15, 5/5 bosses. Upgrades: [x] (Bob)."
function TR.Recap(rec)
    local s = string.format(L["TorporSim: %s %s, %d/%d bosses."], rec.name or "?", TR.Clock(rec.secs), rec.dead or 0, rec.total or 0)
    local first = true
    local aw = ns.Awards and rec.awards and ns.Awards.Text(rec, 120) or ""
    for _, u in ipairs(rec.ups or {}) do
        local part = (first and (" " .. L["Upgrades:"] .. " ") or ", ") .. u.link .. " (" .. (u.who or "?") .. ")"
        if #s + #part > 255 then break end
        s, first = s .. part, false
    end
    if aw ~= "" and #s + #aw + 2 <= 255 then s = s .. " " .. aw .. "." end
    return s
end

-- the title plaque of runcard_bg.tga (1024x512, stretched to the card): inner plate x 382-641, y 21-47 -> 148 px of the 600 px card
TR.PLAQUE_W = 148
function TR.TitleY(cardH) return -cardH * 34 / 512 end
-- the largest font size (16 down to 9) at which `text` fits `w` on one line; measure(text, size) -> width. nil: too long, wrap it
function TR.TitleSize(text, w, measure)
    for s = 16, 9, -1 do if measure(text, s) <= w then return s end end
end
local function fitTitle(fs, text, cardH)
    fs:SetFontObject("GameFontNormalLarge")
    local path, _, flags = fs:GetFont()
    local s
    if type(path) == "string" then
        fs:SetWidth(0) -- measure unbounded: with a set width GetStringWidth stops at it and every name would "fit"
        s = TR.TitleSize(text, TR.PLAQUE_W, function(t, size)
            fs:SetFont(path, size, flags or ""); fs:SetText(t)
            return tonumber(fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth()) or 0
        end)
        fs:SetWidth(TR.PLAQUE_W)
        fs:SetFont(path, s or 10, flags or "")
    end
    fs:SetWordWrap(not s) -- never cut: a name too long for one line at 9 px goes on two at 10 px
    fs:SetText(text); fs:SetTextColor(1, 0.82, 0)
    fs:ClearAllPoints(); fs:SetPoint("CENTER", fs:GetParent(), "TOP", 0, TR.TitleY(cardH))
end

-- the card's scale: at least 1.3 (owner 2026-12-11: "too small"), about 42 % of the screen's width on big screens, never taller
-- than 85 % of the screen. sw, sh: UIParent's size; h: the card's unscaled height
function TR.CardScale(sw, sh, h)
    local k = math.max(1.3, (tonumber(sw) or 0) * 0.42 / 600)
    if (tonumber(sh) or 0) > 0 and (tonumber(h) or 0) > 0 then k = math.min(k, sh * 0.85 / h) end
    return k
end

-- a ranked column (run card and boss toast): gold heading, three rows of medal + class-coloured name and a bright value; pc.fill(label, top3)
local function podColumn(parent, colW)
    local pc = { f = _G.CreateFrame("Frame", nil, parent), rows = {} }
    pc.f:SetSize(colW, 4 + 4 * 17)
    pc.head = pc.f:CreateFontString(nil, "OVERLAY", "GameFontNormal"); pc.head:SetPoint("TOPLEFT", 0, 0); pc.head:SetTextColor(0.94, 0.73, 0.22)
    for r = 1, 3 do
        local nm = pc.f:CreateFontString(nil, "OVERLAY", "GameFontHighlight"); nm:SetPoint("TOPLEFT", 4, -4 - r * 17); nm:SetWidth(colW - 70); nm:SetJustifyH("LEFT"); nm:SetWordWrap(false)
        local v = pc.f:CreateFontString(nil, "OVERLAY", "GameFontHighlight"); v:SetPoint("TOPRIGHT", 0, -4 - r * 17); v:SetWidth(62); v:SetJustifyH("RIGHT")
        pc.rows[r] = { nm, v }
    end
    function pc.fill(label, list)
        pc.head:SetText(label)
        for r = 1, 3 do
            local x = list and list[r]
            if x then local a, b = TR.PodEntry(r, x, 14); pc.rows[r][1]:SetText(a); pc.rows[r][2]:SetText(b); pc.rows[r][1]:Show(); pc.rows[r][2]:Show()
            else pc.rows[r][1]:Hide(); pc.rows[r][2]:Hide() end
        end
        pc.f:Show()
    end
    return pc
end
local podCols, placeBar, infoBg = {}, nil, nil -- the card's podium columns, placement bar and info backdrop (one card per session)
local CENTRED = { head = true, medal = true, status = true, banner = true }
local function muted() local C = ns.Theme and ns.Theme.C; return C and C.muted or { 0.6, 0.63, 0.68 } end
TR.FitTitle = fitTitle
local function paintCard()
    if not card or not cardRec then return end
    local lines = TR.CardLines(cardRec)
    local ban = cardRec.banner
    card.ban:SetShown(ban and true or false); card.banTxt:SetText(ban or "")
    local y, n = 62 + (ban and 64 or 0), 0 -- under the plaque (its bottom edge is 47/512 of the stretched art)
    -- one text line under the last, centred in the card's 520 px text area (left-aligned when `left`)
    local function put(text, c, font, step, left)
        n = n + 1
        local fs = card.lines[n]
        if not fs then fs = card:CreateFontString(nil, "OVERLAY", "GameFontHighlight"); fs:SetWordWrap(false); card.lines[n] = fs end
        fs:SetFontObject(font or "GameFontHighlight"); fs:SetWidth(520); fs:SetJustifyH(left and "LEFT" or "CENTER")
        fs:ClearAllPoints(); fs:SetPoint("TOP", card, "TOP", 0, -y)
        fs:SetText(text); fs:SetTextColor(c[1], c[2], c[3]); fs:Show()
        y = y + step
        return fs
    end
    local pods, rest, quiet = {}, {}, {}
    for _, l in ipairs(lines) do
        local k = l[5]
        if CENTRED[k] then
            if not (k == "banner" and ban) then
                put(l[6] or l[1], k == "status" and muted() or { l[2], l[3], l[4] }, k == "head" and "GameFontHighlightLarge" or "GameFontHighlight", k == "head" and 22 or 17)
            end
        elseif k == "pod" then pods[#pods + 1] = l[6]
        elseif k == "muted" then quiet[#quiet + 1] = l
        else rest[#rest + 1] = l end
    end
    -- Damage | Healing: gold heading, three ranked rows (medal, class-coloured name, bright value) per column
    for i = 1, 2 do local pc = podCols[i]; if pc then pc.f:Hide() end end
    if #pods > 0 then
        y = y + 6
        local colW = 220
        for i, p in ipairs(pods) do
            local pc = podCols[i]
            if not pc then pc = podColumn(card, colW); podCols[i] = pc end
            pc.f:ClearAllPoints(); pc.f:SetPoint("TOP", card, "TOP", #pods == 1 and 0 or (i == 1 and -(colW / 2 + 10) or (colW / 2 + 10)), -y)
            pc.fill(p[2], p[3])
        end
        y = y + 4 + 4 * 17 + 6
    end
    -- your placement on a gold-tinted bar; the loot line with its icon; upgrades and what is still missing
    if not placeBar then placeBar = card:CreateTexture(nil, "ARTWORK"); placeBar:SetColorTexture(0.94, 0.73, 0.22, 0.14) end
    placeBar:Hide()
    for _, l in ipairs(rest) do
        if l[5] == "place" then
            placeBar:ClearAllPoints(); placeBar:SetSize(460, 20); placeBar:SetPoint("TOP", card, "TOP", 0, -(y - 3)); placeBar:Show()
            put(l[6] or l[1], { 1, 1, 1 }, "GameFontHighlight", 22)
        elseif l[5] == "extra" then put("|T" .. MEDIA .. "award_lootgoblin.tga:16|t " .. l[1], { l[2], l[3], l[4] }, "GameFontHighlight", 19)
        else put(l[6] or l[1], { l[2], l[3], l[4] }, "GameFontHighlight", 17) end
    end
    for _, l in ipairs(quiet) do put(l[1], muted(), "GameFontHighlightSmall", 14) end
    for i = n + 1, #card.lines do card.lines[i]:Hide() end
    -- a dark plate behind the info block: readable over the art's bright light rays
    if not infoBg then infoBg = card:CreateTexture(nil, "BORDER"); infoBg:SetColorTexture(0.05, 0.05, 0.07, 0.55) end
    local y0 = 56 + (ban and 64 or 0)
    infoBg:ClearAllPoints(); infoBg:SetSize(500, y - y0 + 4); infoBg:SetPoint("TOP", card, "TOP", 0, -y0)
    local top = y + 6
    local extra = 0
    if ns.Awards and ns.Awards.Paint then
        local on = ns.RunCard and ns.RunCard.Enabled()
        local ok, h = pcall(ns.Awards.Paint, card, on and cardRec or {}, top)
        extra = ok and tonumber(h) or 0
    end
    local h = math.max(320, top + extra + 60)
    card:SetHeight(h)
    local P = _G.UIParent
    card:SetScale(TR.CardScale(P and P.GetWidth and P:GetWidth(), P and P.GetHeight and P:GetHeight(), h))
    fitTitle(card.title, cardRec.name or "?", h)
end

-- a theme button (Theme.lua's flat button) or, without Theme, the Blizzard one
local function cardButton(f, label, w, onClick, primary)
    local T = ns.Theme
    if T and T.Button then return T.Button(f, label, w, onClick, primary, 24) end
    local b = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    b:SetSize(w, 22); b:SetText(label); b:SetScript("OnClick", onClick)
    return b
end

local function makeCard()
    local f = _G.CreateFrame("Frame", "TorporSimRunCard", _G.UIParent)
    f:SetSize(600, 320); f:SetPoint("CENTER", 0, 40); f:SetMovable(true); f:EnableMouse(true); f:SetClampedToScreen(true)
    f:RegisterForDrag("LeftButton"); f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f.bg = f:CreateTexture(nil, "BACKGROUND"); f.bg:SetAllPoints(f); f.bg:SetTexture(MEDIA .. "runcard_bg.tga") -- 2:1 art, stretched to the card
    -- title on the gold plaque at the top centre of the art (fitTitle sizes and places it)
    f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    f.title:SetWidth(TR.PLAQUE_W); f.title:SetJustifyH("CENTER")
    f.ban = f:CreateTexture(nil, "ARTWORK"); f.ban:SetTexture(MEDIA .. "banner.tga"); f.ban:SetSize(256, 64); f.ban:SetPoint("TOP", f, "TOP", 0, -40)
    f.banTxt = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    f.banTxt:SetPoint("CENTER", f.ban, "CENTER", 0, 2); f.banTxt:SetWidth(170); f.banTxt:SetTextColor(1, 0.9, 0.5)
    f:SetScript("OnMouseUp", function(self, btn) if btn == "RightButton" then self:Hide() end end)
    f.lines = {}
    local b = cardButton(f, L["Recap to chat"], 130, Guard("Tracker.Recap", function()
        local t = cardRec and TR.Recap(cardRec)
        -- opens the chat edit box with the line; the player presses Enter (the addon never sends chat)
        if t and _G.ChatFrame_OpenChat then _G.ChatFrame_OpenChat(t) end
    end), true)
    b:SetPoint("BOTTOMLEFT", 40, 30)
    local x = cardButton(f, L["Close"], 80, function() f:Hide() end)
    x:SetPoint("BOTTOMRIGHT", -40, 30)
    card = f
    TR.card = f
    return f
end

function TR.CardRec() return cardRec end

-- show card `i` (1 = newest) of TorporSimCharDB.runs; in combat it waits for PLAYER_REGEN_ENABLED
function TR.ShowCard(i)
    local runs = char().runs
    local rec = type(runs) == "table" and runs[tonumber(i) or 1]
    if type(rec) ~= "table" then return nil end
    cardRec = rec
    if not _G.CreateFrame then return rec end
    if inCombat() then pendingCard = true; return rec end
    if not card then makeCard() end
    paintCard(); card:Show()
    return rec
end

---------------------------------------------------------------- boss podium toast (top 3 damage / healing of the fight, text only, 8 s)
local toast
function TR.ToastLines(p)
    local AW, out = ns.Awards, { p.boss or "?" }
    if p.dmg then out[#out + 1] = L["Damage"] .. ": " .. AW.TopText(p.dmg) end
    if p.heal then out[#out + 1] = L["Healing"] .. ": " .. AW.TopText(p.heal) end
    return out
end
-- the toast (owner 2026-12-11: bigger, with hierarchy): the boss in a gold heading, then Damage | Healing as ranked columns
local function showToast(p)
    if not _G.CreateFrame or inCombat() then return end
    local colW = 220
    if not toast then
        toast = _G.CreateFrame("Frame", "TorporSimBossToast", _G.UIParent, _G.BackdropTemplateMixin and "BackdropTemplate" or nil)
        toast:SetSize(2 * colW + 60, 120); toast:SetPoint("TOP", 0, -120); toast:SetFrameStrata("HIGH")
        local T = ns.Theme
        if T and T.Backdrop and toast.SetBackdrop then T.Backdrop(toast, { 0.05, 0.05, 0.07, 0.88 }, T.C.gold)
        else toast.bg = toast:CreateTexture(nil, "BACKGROUND"); toast.bg:SetAllPoints(); toast.bg:SetColorTexture(0, 0, 0, 0.75) end
        toast.title = T and T.Heading and T.Heading(toast, "", 18) or toast:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        toast.title:SetPoint("TOP", 0, -10); toast.title:SetWidth(2 * colW + 20); toast.title:SetJustifyH("CENTER"); toast.title:SetWordWrap(false)
        toast.cols = { podColumn(toast, colW), podColumn(toast, colW) }
    end
    toast.title:SetText(p.boss or "?")
    local list = {}
    if p.dmg then list[#list + 1] = { L["Damage"], p.dmg } end
    if p.heal then list[#list + 1] = { L["Healing"], p.heal } end
    for i, pc in ipairs(toast.cols) do
        local l = list[i]
        pc.f:ClearAllPoints(); pc.f:SetPoint("TOP", toast, "TOP", #list == 1 and 0 or (i == 1 and -(colW / 2 + 10) or (colW / 2 + 10)), -38)
        if l then pc.fill(l[1], l[2]) else pc.f:Hide() end
    end
    toast.n = (toast.n or 0) + 1
    local n = toast.n
    toast:Show()
    if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(8, function() if toast.n == n then toast:Hide() end end) end
end
-- read the podium of the boss just killed (out of combat: the meter's numbers are readable then); kept on the run (40 max),
-- added to the stored card when the boss was the last one; the toast only while the run goes on (the full card shows at the end)
function TR.BossPod()
    local r = run
    if not r or not r.podFor or not ns.Awards then return nil end
    local boss = r.podFor
    r.podFor = nil
    local ok, p = pcall(ns.Awards.BossPodium, boss)
    if ok and p then
        r.bossPods = r.bossPods or {}
        if #r.bossPods < 40 then r.bossPods[#r.bossPods + 1] = p end
    end
    if r.finished then -- the card was made at the kill: its podium, placement and awards again with readable numbers
        local rec = char().runs and char().runs[1]
        if type(rec) == "table" and rec.t0 == r.t0 and rec.when == r.finished and rec.members then
            rec.bossPods = r.bossPods
            pcall(ns.Awards.Remeter, rec)
            if rec.when and ns.RunCard and ns.RunCard.Enabled() then pcall(ns.RunCard.Store, rec) end
        end
    elseif ok and p then pcall(showToast, p) end
    return ok and p or nil
end

---------------------------------------------------------------- events
local ev, inside
-- who left / went offline / went AFK during the run (cheap, pcall); also polled every 10 s inside
local poll
local watchedAt
function TR.Watch()
    if not (run and not run.finished and ns.Awards and ns.Awards.Watch) or watchedAt == now() then return end
    watchedAt = now()
    pcall(ns.Awards.Watch, run)
end
function TR.SetInside(on)
    if on and not poll and _G.C_Timer and _G.C_Timer.NewTicker then poll = _G.C_Timer.NewTicker(10, TR.Watch)
    elseif not on and poll then pcall(poll.Cancel, poll); poll = nil end
    if inside == on or not ev then inside = on; return end
    inside = on
    for _, e in ipairs(INNER) do if on then pcall(ev.RegisterEvent, ev, e) else pcall(ev.UnregisterEvent, ev, e) end end
    if not on and frame then frame:Hide() end
end

function TR.OnEvent(e, a1, a2, _, _, a5)
    if e == "PLAYER_ENTERING_WORLD" or e == "ZONE_CHANGED_NEW_AREA" then TR.Enter()
    elseif e == "ENCOUNTER_END" then
        if a5 == 1 then killed(a2) elseif a5 == 0 and run and not run.finished then run.wipes = (run.wipes or 0) + 1 end
    elseif e == "BOSS_KILL" then killed(a2)
    elseif e == "CHAT_MSG_COMBAT_HOSTILE_DEATH" then local sp, name = scanFmt(a1, DEATH); killed(sp and name)
    elseif e == "PLAYER_REGEN_DISABLED" then if run and not run.start and not run.finished then run.start = now() end
    elseif e == "CHAT_MSG_COMBAT_FRIENDLY_DEATH" then TR.Died(a1)
    elseif e == "CHAT_MSG_LOOT" then TR.Loot(a1)
    elseif e == "GROUP_ROSTER_UPDATE" or e == "UNIT_CONNECTION" or e == "PLAYER_FLAGS_CHANGED" then TR.Watch()
    elseif e == "PLAYER_REGEN_ENABLED" then
        if pendingShow then pendingShow = false; TR.Show() end
        if run and run.podFor then TR.BossPod() end
        if pendingCard and cardRec then pendingCard = false; if not card then makeCard() end; paintCard(); card:Show() end
    end
end

if _G.CreateFrame then
    ev = _G.CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_REGEN_ENABLED" }) do ev:RegisterEvent(e) end
    ev:SetScript("OnEvent", Guard("Tracker.OnEvent", function(_, e, a1, a2, a3, a4, a5) TR.OnEvent(e, NS(a1), NS(a2), NS(a3), NS(a4), NS(a5)) end))
end
if ns.On then for _, e in ipairs({ "PLAN", "OWNED", "GEAR" }) do ns.On(e, TR.Refresh) end end
