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
local INNER = { "ENCOUNTER_END", "BOSS_KILL", "CHAT_MSG_COMBAT_HOSTILE_DEATH", "CHAT_MSG_LOOT" }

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
            if allDead(run) then -- the last boss stops the clock and ends the run
                run.finished = now(); if TR.StopClock then TR.StopClock() end
                TR.EndRun(run)
            end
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
    table.insert(run.loot, 1, { id = id, link = link, who = who, up = w and true or false, pct = w and w.pct })
    while #run.loot > FEED do table.remove(run.loot) end
    if w then run.ups = run.ups or {}; if #run.ups < UPS then run.ups[#run.ups + 1] = { link = link, who = who, pct = w.pct } end end
    run.last = now()
    TR.Refresh()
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
            out[#out + 1] = { string.format("|TInterface\\RAIDFRAME\\ReadyCheck-Ready:12|t %s  %s", b.name, TR.Clock(b.killed)), 0.5, 0.5, 0.5 }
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

local function paint()
    if not frame or not frame:IsShown() then return end
    local lines = TR.Lines()
    for i, fs in ipairs(frame.lines) do
        local l = lines[i]
        if l then fs:SetText(l[1]); fs:SetTextColor(l[2], l[3], l[4]); fs:Show() else fs:Hide() end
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
    local c = char()
    local runs = type(c.runs) == "table" and c.runs or {}
    if type(runs[1]) == "table" and runs[1].t0 == r.t0 then runs[1] = rec else table.insert(runs, 1, rec) end
    while #runs > KEEP do table.remove(runs) end
    c.runs = runs
    TR.ShowCard(1)
    return rec
end

-- the card's text lines {text, r, g, b}; pure
function TR.CardLines(rec)
    local out = { { string.format("%s  %s  %d/%d", rec.name or "?", TR.Clock(rec.secs), rec.dead or 0, rec.total or 0), 1, 0.82, 0 },
        { rec.dead == rec.total and L["Cleared"] or L["Left the instance"], 0.7, 0.7, 0.7 } }
    if #(rec.ups or {}) == 0 then out[#out + 1] = { L["No upgrades dropped for you"], 0.7, 0.7, 0.7 }
    else
        out[#out + 1] = { L["Upgrades for you"], 1, 0.82, 0 }
        for _, u in ipairs(rec.ups) do
            if #out >= CARD_LINES - 2 then break end
            out[#out + 1] = { string.format("  %s  %s%s", u.link, u.who or "?", u.pct and string.format("  %+.1f%%", u.pct) or ""), 0.2, 1, 0.2 }
        end
    end
    local miss = rec.miss or {}
    if #miss == 0 then out[#out + 1] = { L["Nothing on your list is left here"], 0.7, 0.7, 0.7 }
    else
        local names = {}
        for i, id in ipairs(miss) do
            if i > 3 then names[#names + 1] = string.format(L["+%d more"], #miss - 3); break end
            names[i] = ns.Panels and ns.Panels.GetItem and ns.Panels.GetItem(id) or ("item " .. id)
        end
        out[#out + 1] = { string.format(L["Still missing here: %s"], table.concat(names, ", ")), 1, 1, 1 }
    end
    return out
end

-- one chat line (255 bytes max; links are never cut): "TorporSim: The Deadmines 23:15, 5/5 bosses. Upgrades: [x] (Bob)."
function TR.Recap(rec)
    local s = string.format(L["TorporSim: %s %s, %d/%d bosses."], rec.name or "?", TR.Clock(rec.secs), rec.dead or 0, rec.total or 0)
    local first = true
    for _, u in ipairs(rec.ups or {}) do
        local part = (first and (" " .. L["Upgrades:"] .. " ") or ", ") .. u.link .. " (" .. (u.who or "?") .. ")"
        if #s + #part > 255 then break end
        s, first = s .. part, false
    end
    return s
end

local function paintCard()
    if not card or not cardRec then return end
    local lines = TR.CardLines(cardRec)
    for i, fs in ipairs(card.lines) do
        local l = lines[i]
        if l then fs:SetText(l[1]); fs:SetTextColor(l[2], l[3], l[4]); fs:Show() else fs:Hide() end
    end
    card:SetHeight(44 + #lines * 14)
end

local function makeCard()
    local f = _G.CreateFrame("Frame", "TorporSimRunCard", _G.UIParent, "BackdropTemplate")
    f:SetSize(300, 120); f:SetPoint("CENTER", 0, 160); f:SetMovable(true); f:EnableMouse(true); f:SetClampedToScreen(true)
    f:RegisterForDrag("LeftButton"); f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
    if f.SetBackdrop then f:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } }); f:SetBackdropColor(0, 0, 0, 0.8) end
    f:SetScript("OnMouseUp", function(self, btn) if btn == "RightButton" then self:Hide() end end)
    f.lines = {}
    for i = 1, CARD_LINES do
        local fs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetPoint("TOPLEFT", 8, -8 - (i - 1) * 14); fs:SetWidth(284); fs:SetJustifyH("LEFT"); fs:SetWordWrap(false)
        f.lines[i] = fs
    end
    local b = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    b:SetSize(110, 20); b:SetPoint("BOTTOMLEFT", 8, 8); b:SetText(L["Recap to chat"])
    b:SetScript("OnClick", Guard("Tracker.Recap", function()
        local t = cardRec and TR.Recap(cardRec)
        -- opens the chat edit box with the line; the player presses Enter (the addon never sends chat)
        if t and _G.ChatFrame_OpenChat then _G.ChatFrame_OpenChat(t) end
    end))
    local x = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    x:SetSize(60, 20); x:SetPoint("BOTTOMRIGHT", -8, 8); x:SetText(L["Close"])
    x:SetScript("OnClick", function() f:Hide() end)
    card = f
    TR.card = f
    return f
end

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

---------------------------------------------------------------- events
local ev, inside
function TR.SetInside(on)
    if inside == on or not ev then inside = on; return end
    inside = on
    for _, e in ipairs(INNER) do if on then pcall(ev.RegisterEvent, ev, e) else pcall(ev.UnregisterEvent, ev, e) end end
    if not on and frame then frame:Hide() end
end

function TR.OnEvent(e, a1, a2, _, _, a5)
    if e == "PLAYER_ENTERING_WORLD" or e == "ZONE_CHANGED_NEW_AREA" then TR.Enter()
    elseif e == "ENCOUNTER_END" then if a5 == 1 then killed(a2) end
    elseif e == "BOSS_KILL" then killed(a2)
    elseif e == "CHAT_MSG_COMBAT_HOSTILE_DEATH" then local sp, name = scanFmt(a1, DEATH); killed(sp and name)
    elseif e == "CHAT_MSG_LOOT" then TR.Loot(a1)
    elseif e == "PLAYER_REGEN_ENABLED" then
        if pendingShow then pendingShow = false; TR.Show() end
        if pendingCard and cardRec then pendingCard = false; if not card then makeCard() end; paintCard(); card:Show() end
    end
end

if _G.CreateFrame then
    ev = _G.CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_REGEN_ENABLED" }) do ev:RegisterEvent(e) end
    ev:SetScript("OnEvent", Guard("Tracker.OnEvent", function(_, e, a1, a2, a3, a4, a5) TR.OnEvent(e, NS(a1), NS(a2), NS(a3), NS(a4), NS(a5)) end))
end
if ns.On then for _, e in ipairs({ "PLAN", "OWNED", "GEAR" }) do ns.On(e, TR.Refresh) end end
