-- TorporSim: guide runner for TSIM-GUIDE1 strings (docs/plans/2026-12-07-john-trained.md "John guides -> addon").
-- A guide = { title, steps = { { t = go|kill|loot|talk|accept|turnin|note, text, zone, x, y, npc?, item?, n?, quest? } } } made by the site
-- from pack facts. It comes from /tsim import (Import.lua dispatches TSIM-GUIDE1 here) or from an inbox answer's `guide` field (John.lua).
-- One guide is active at a time (TorporSimDB.guide.active, survives /reload) and the last 5 wait in the history. The current step has a
-- pin (TomTom when it is loaded, else the game's own map pin + distance arrow, Way.lua) and the step list window shows it with a
-- direction word. A step completes by itself when: you arrive (go, talk), QUEST_ACCEPTED / quest in the log (accept), QUEST_TURNED_IN
-- (turnin), the quest objective count is reached (kill), the item count is reached (loot); notes are manual. Manual Back/Next always work.
-- Attunement steps stay in Way.lua. No OnUpdate: events, one 2 s ticker while a guide is active, coalesced bag/quest checks.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local G = {}
ns.Guide = G

G.MAX_STEPS, G.MAX_STRING, G.HISTORY = 60, 16384, 5
G.ARRIVE = 1.5 -- map percent (about 40 yards on a typical zone map) when the client cannot give yards
G.ARRIVE_YARDS = 35
local TYPES = { go = true, kill = true, loot = true, talk = true, accept = true, turnin = true, note = true }
local BAD = L["Invalid guide string: copy the whole guide string (TSIM-GUIDE1) again"]

local function now() return (_G.time or os.time)() end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function pc(f, ...) if type(f) ~= "function" then return false end return pcall(f, ...) end

---------------------------------------------------------------- decode
local function num(v) return type(v) == "number" and v == v and v > -math.huge and v < math.huge and v or nil end
local function uint(v, max) v = num(v); return v and v >= 1 and v == math.floor(v) and v <= max and v or nil end
-- shown text: "|" would start a colour/link escape in the game's fonts; punctuation the fonts cannot draw becomes ASCII
local function shown(v, max)
    if type(v) ~= "string" then return nil end
    v = v:sub(1, max)
    if ns.Plain then v = ns.Plain(v) end
    return (v:gsub("|", "||"))
end

local function cleanStep(e)
    if type(e) ~= "table" or not TYPES[e.t] then return nil end
    local text = shown(e.text, 200)
    if not text or text == "" then return nil end
    local st = { t = e.t, text = text }
    local zone = shown(e.zone, 48)
    if zone and zone ~= "" then st.zone = zone end
    local x, y = num(e.x), num(e.y)
    if x and y and x >= 0 and x <= 100 and y >= 0 and y <= 100 then st.x, st.y = x, y end -- a step without a known place gets no waypoint
    st.npc = shown(e.npc, 48)
    st.item = uint(e.item, 4294967295) or shown(e.item, 48)
    st.n, st.quest = uint(e.n, 9999), uint(e.quest, 4294967295)
    return st
end

-- -> { title, steps } | nil, message
function G.Decode(s)
    if type(s) ~= "string" then return nil, BAD end
    if not ns.UnpackString then return nil, L["Import is not loaded"] end
    local json, err = ns.UnpackString(s, { "TSIM-GUIDE1" }, G.MAX_STRING)
    if not json then
        if err == L["Not a TorporSim string"] then return nil, BAD end
        return nil, err
    end
    local ok, t = pcall(ns.JsonDecode, json)
    if not ok or type(t) ~= "table" or type(t.steps) ~= "table" then return nil, BAD end
    local steps = {}
    for i = 1, math.min(#t.steps, 4 * G.MAX_STEPS) do
        local st = cleanStep(t.steps[i])
        if st and #steps < G.MAX_STEPS then steps[#steps + 1] = st end
    end
    if #steps == 0 then return nil, L["This guide has no steps"] end
    return { title = shown(t.title, 80) or L["Guide"], steps = steps }
end

---------------------------------------------------------------- saved state
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB.guide
    if type(d) ~= "table" then d = {}; _G.TorporSimDB.guide = d end
    if type(d.history) ~= "table" then d.history = {} end
    return d
end
local function valid(g)
    if type(g) ~= "table" or type(g.title) ~= "string" or type(g.steps) ~= "table" or #g.steps == 0 then return false end
    g.i = math.max(1, math.min(#g.steps, math.floor(tonumber(g.i) or 1)))
    return true
end
function G.Active()
    local d = db()
    if d.active ~= nil and not valid(d.active) then d.active = nil end
    return d.active
end
function G.History()
    local d = db()
    local keep = {}
    for _, g in ipairs(d.history) do if valid(g) and #keep < G.HISTORY then keep[#keep + 1] = g end end
    d.history = keep
    return keep
end
function G.Step() local a = G.Active(); return a and a.steps[a.i] end
local function key(g) return g.title .. "\n" .. #g.steps end

local function archive(g)
    if not g then return end
    local h = G.History()
    for i = #h, 1, -1 do if key(h[i]) == key(g) then table.remove(h, i) end end
    table.insert(h, 1, g)
    while #h > G.HISTORY do table.remove(h) end
end

---------------------------------------------------------------- position, distance, direction
function G.MapOf(st)
    local W = ns.Way
    return st and st.zone and W and W.MapByName and W.MapByName(st.zone) or nil
end

-- yards between two points of one map when the client can tell
local function yards(map, x1, y1, x2, y2)
    local C, V = _G.C_Map, _G.CreateVector2D
    if not (C and type(C.GetWorldPosFromMapPos) == "function" and type(V) == "function") then return nil end
    local ok, _, a = pcall(C.GetWorldPosFromMapPos, map, V(x1 / 100, y1 / 100))
    local ok2, _, b = pcall(C.GetWorldPosFromMapPos, map, V(x2 / 100, y2 / 100))
    if not (ok and ok2 and type(a) == "table" and type(b) == "table") then return nil end
    local dx, dy = (a.x or 0) - (b.x or 0), (a.y or 0) - (b.y or 0)
    return math.sqrt(dx * dx + dy * dy)
end

-- -> distance (yards when known, else map percent), isYards | nil when the step has no place or the player is on another map
function G.Distance(st, env)
    if not (st and st.x and st.y and env and env.x and env.y) then return nil end
    local m = G.MapOf(st)
    if not m or env.map ~= m then return nil end
    local y = yards(m, env.x, env.y, st.x, st.y)
    if y then return y, true end
    local dx, dy = env.x - st.x, env.y - st.y
    return math.sqrt(dx * dx + dy * dy), false
end

local function arrived(st, env)
    local d, isYards = G.Distance(st, env)
    return d ~= nil and d <= (isYards and G.ARRIVE_YARDS or G.ARRIVE)
end

local NAMES = { [0] = "ahead", "ahead-right", "right", "behind-right", "behind", "behind-left", "left", "ahead-left" }
-- direction word to the step from where the player faces (GetPlayerFacing is counter-clockwise from north; map y grows southwards)
function G.Bearing(env, st)
    local f = _G.GetPlayerFacing
    if type(f) ~= "function" or not (env and env.x and st and st.x) then return nil end
    local ok, facing = pcall(f)
    facing = ok and num(facing)
    if not facing then return nil end
    local theta = math.atan2(st.x - env.x, -(st.y - env.y)) -- clockwise from north
    local sector = math.floor((theta + facing) / (math.pi / 4) + 0.5) % 8
    return NAMES[sector]
end

---------------------------------------------------------------- completion rules
-- env: map, x, y (player, map percent), accepted / turnedIn (quest id of the event being handled), inLog(q), flagged(q),
-- objective(q, npc) -> { fulfilled, required } | nil, count(item)
function G.StepDone(st, env)
    if type(st) ~= "table" or type(env) ~= "table" then return false end
    local t, q = st.t, st.quest
    if t == "go" or t == "talk" then return arrived(st, env) end
    if t == "accept" then return q ~= nil and (env.accepted == q or env.inLog(q) or env.flagged(q)) end
    if t == "turnin" then return q ~= nil and (env.turnedIn == q or env.flagged(q)) end
    if t == "kill" then
        local o = q and env.objective(q, st.npc)
        if not o or (o.required or 0) <= 0 then return false end
        return o.fulfilled >= (st.n or o.required)
    end
    if t == "loot" then return st.item ~= nil and env.count(st.item) >= (st.n or 1) end
    return false
end

function G.Env(ev)
    local W = ns.Way
    local map, x, y
    if W and W.PlayerPos then map, x, y = W.PlayerPos() end
    local Q = _G.C_QuestLog
    return { map = map, x = x, y = y, accepted = ev and ev.accepted, turnedIn = ev and ev.turnedIn,
        inLog = function(q)
            local ok, i = pc(Q and Q.GetLogIndexForQuestID, q)
            return ok and i ~= nil and i ~= 0 or false
        end,
        flagged = function(q)
            local ok, v = pc(Q and Q.IsQuestFlaggedCompleted, q)
            return ok and v == true
        end,
        objective = function(q, npc)
            local ok, list = pc(Q and Q.GetQuestObjectives, q)
            if not ok or type(list) ~= "table" or #list == 0 then return nil end
            local pick = list[1]
            if npc then
                local lo = npc:lower()
                for _, o in ipairs(list) do if type(o.text) == "string" and o.text:lower():find(lo, 1, true) then pick = o; break end end
            end
            return { fulfilled = tonumber(pick.numFulfilled) or 0, required = tonumber(pick.numRequired) or 0, finished = pick.finished }
        end,
        count = function(item)
            local ok, n = pc((_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount, item)
            return ok and tonumber(n) or 0
        end }
end

---------------------------------------------------------------- pin (TomTom when loaded, else the game's own pin)
local function clearPin()
    local T = _G.TomTom
    if G.uid ~= nil and type(T) == "table" then pc(T.RemoveWaypoint, T, G.uid) end
    G.uid = nil
    if G.pinned and _G.C_Map then pc(_G.C_Map.ClearUserWaypoint) end
    G.pinned, G.pinWait = false, false
end

function G.Pin()
    clearPin()
    local st = G.Step()
    if not (st and st.x and st.y) then return false end
    local map = G.MapOf(st)
    if not map then return false end
    local T = _G.TomTom
    if type(T) == "table" and type(T.AddWaypoint) == "function" then
        local ok, uid = pcall(T.AddWaypoint, T, map, st.x / 100, st.y / 100, { title = "TorporSim: " .. st.text, persistent = false })
        if ok and uid ~= nil and uid ~= false then G.uid = uid; return true end
    end
    local W = ns.Way
    if W and W.Native and W.Native({ map = map, x = st.x, y = st.y, text = st.text }) then G.pinned = true; return true end
    G.pinWait = inCombat() -- the pin API is refused in combat: try again when it ends
    return false
end

---------------------------------------------------------------- running
local function refresh() if G.Refresh then pcall(G.Refresh) end end

local function ensureTicker()
    local C = _G.C_Timer
    if G.Active() then
        if not G.ticker and C and type(C.NewTicker) == "function" then
            local ok, t = pcall(C.NewTicker, 2, ns.Guard and ns.Guard("Guide.Tick", function() G.Tick() end) or function() G.Tick() end)
            if ok then G.ticker = t end
        end
    elseif G.ticker then
        pc(G.ticker.Cancel, G.ticker); G.ticker = nil
    end
end

local function moved()
    G.Pin(); refresh(); ensureTicker()
end

function G.Finish()
    local d = db()
    local a = G.Active()
    if a then
        a.i, a.done = #a.steps, true
        d.active = nil
        archive(a)
        say(string.format(L["Guide done: %s"], a.title))
    end
    clearPin(); refresh(); ensureTicker()
end

-- complete the current step(s) the world already satisfies; one event only completes one step. -> true when it moved
function G.Check(ev)
    local a = G.Active()
    if not a then return false end
    local env = G.Env(ev or {})
    local did = false
    for _ = 1, #a.steps do
        if not G.StepDone(a.steps[a.i], env) then break end
        did = true
        env.accepted, env.turnedIn = nil, nil
        if a.i >= #a.steps then G.Finish(); return true end
        a.i = a.i + 1
    end
    if did then moved() end
    return did
end

function G.Next()
    local a = G.Active()
    if not a then return false end
    if a.i >= #a.steps then G.Finish(); return true end
    a.i = a.i + 1; moved()
    return true
end
function G.Back()
    local a = G.Active()
    if not a or a.i <= 1 then return false end
    a.i = a.i - 1; moved()
    return true
end
function G.Goto(k)
    local a = G.Active()
    k = tonumber(k)
    if not a or not k or k < 1 or k > #a.steps or k ~= math.floor(k) then return false end
    a.i = k; moved()
    return true
end

function G.Start(g)
    local d = db()
    local a = G.Active()
    if a and key(a) ~= key(g) then archive(a) end
    d.active = { title = g.title, steps = g.steps, i = 1, at = now() }
    moved()
    G.Check({})
    if G.Open then pcall(G.Open) end
end

function G.Import(s)
    local g, err = G.Decode(s)
    if not g then return false, err end
    G.Start(g)
    return true, string.format(L["Guide \"%s\" started: %d steps"], g.title, #g.steps)
end

function G.Resume(k)
    local h = G.History()
    local g = h[tonumber(k) or 0]
    if not g then return false end
    table.remove(h, tonumber(k))
    local a = G.Active()
    if a then archive(a) end
    g.done = nil
    db().active = g
    moved()
    if G.Open then pcall(G.Open) end
    return true
end

function G.Clear()
    local a = G.Active()
    if a then
        db().active = nil
        if a.i > 1 then archive(a) end
    end
    clearPin(); refresh(); ensureTicker()
end

-- the 2 s ticker: arrival checks (go/talk) and the direction line
function G.Tick()
    if not G.Active() or inCombat() then return end
    G.Check({})
    refresh()
end

-- bag / quest-log events come in bursts: one check 0.5 s after the first
function G.Flush() G.later = false; G.Check({}) end
local function later()
    if G.later then return end
    G.later = true
    local C = _G.C_Timer
    if C and type(C.After) == "function" then C.After(0.5, ns.Guard and ns.Guard("Guide.Flush", G.Flush) or G.Flush) end
end

function G.OnEvent(e, a, b)
    if e == "PLAYER_ENTERING_WORLD" then
        if G.Active() then moved() end
    elseif not G.Active() then return
    elseif e == "PLAYER_REGEN_ENABLED" then
        if G.pinWait then G.Pin() end
    elseif e == "QUEST_ACCEPTED" then G.Check({ accepted = b or a }) -- Classic: (index, id); Mainline: (id)
    elseif e == "QUEST_TURNED_IN" then G.Check({ turnedIn = a })
    elseif e == "UNIT_QUEST_LOG_CHANGED" then if a == "player" then later() end
    elseif e == "BAG_UPDATE" or e == "QUEST_LOG_UPDATE" or e == "QUEST_WATCH_UPDATE" then later()
    elseif e == "ZONE_CHANGED" or e == "ZONE_CHANGED_INDOORS" or e == "ZONE_CHANGED_NEW_AREA" then G.Check({}); refresh()
    end
end

---------------------------------------------------------------- window
local ROW_H, VISIBLE = 22, 9
local TH = ns.Theme

local function rowText(i, st, cur)
    local base = string.format("%d. %s", i, st.text)
    if i < cur then return TH.Hex("muted", base) end
    if i == cur then return TH.Hex("gold", base) end
    return base
end

local function infoText()
    local a, st = G.Active(), G.Step()
    if not st then return L["No guide running. Paste a guide string with /tsim import, or ask John."] end
    local env = G.Env({})
    local bits = { string.format(L["Step %d/%d"], a.i, #a.steps) .. " - " .. (L[st.t] or st.t) }
    if st.zone then bits[#bits + 1] = st.zone .. (st.x and string.format(" %.1f, %.1f", st.x, st.y) or "") end
    local d, isYards = G.Distance(st, env)
    if d then
        local dir = G.Bearing(env, st)
        bits[#bits + 1] = (isYards and string.format(L["%d yd"], d) or string.format(L["%.1f off"], d)) .. (dir and (" " .. L[dir]) or "")
    elseif st.x and env.map and G.MapOf(st) and env.map ~= G.MapOf(st) then bits[#bits + 1] = L["other zone"] end
    return table.concat(bits, "  |  ")
end

function G.Refresh()
    local w = G.win
    if not w or not w:IsShown() then return end
    local a = G.Active()
    w.title:SetText(a and a.title or L["Guide"])
    w.info:SetText(infoText())
    local items = {}
    if G.mode == "history" then
        for k, g in ipairs(G.History()) do items[k] = { text = string.format("%d. %s (%d/%d)%s", k, g.title, g.i, #g.steps, g.done and " - done" or ""), pick = k } end
    elseif a then
        for i, st in ipairs(a.steps) do items[i] = { text = rowText(i, st, a.i), pick = i } end
    end
    for i, it in ipairs(items) do
        local r = w.rows[i]
        if not r then
            r = _G.CreateFrame("Button", nil, w.child)
            r:SetHeight(ROW_H); r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H); r:SetPoint("RIGHT", 0, 0)
            r.fs = r:CreateFontString(nil, "OVERLAY", "TorporBody"); r.fs:SetPoint("LEFT", 6, 0); r.fs:SetPoint("RIGHT", -6, 0)
            r.fs:SetJustifyH("LEFT"); r.fs:SetWordWrap(false)
            r:SetScript("OnClick", function(self)
                if G.mode == "history" then G.Resume(self.pick); G.mode = "steps"; G.Refresh() else G.Goto(self.pick) end
            end)
            w.rows[i] = r
        end
        r.pick = it.pick; r.fs:SetText(it.text); r:Show()
    end
    for i = #items + 1, #w.rows do w.rows[i]:Hide() end
    w.child:SetHeight(math.max(ROW_H, #items * ROW_H))
    w.empty:SetText(#items == 0 and (G.mode == "history" and L["No earlier guides yet."] or L["No guide running. Paste a guide string with /tsim import, or ask John."]) or "")
    pc(w.back.SetEnabled, w.back, a ~= nil and a.i > 1); pc(w.next.SetEnabled, w.next, a ~= nil)
end

function G.Window()
    if G.win then return G.win end
    local CF = _G.CreateFrame
    if type(CF) ~= "function" or not TH then return nil end
    local ok, f = pcall(function()
        local f = TH.Panel(_G.UIParent, TH.C.bg, TH.C.border)
        f:SetSize(380, 340); f:SetPoint("CENTER", _G.UIParent, "CENTER", 260, 0)
        f:SetFrameStrata("DIALOG"); f:SetClampedToScreen(true); f:SetMovable(true); f:EnableMouse(true)
        f:RegisterForDrag("LeftButton"); f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
        TH.Accent(f, "LEFT", 3)
        f.title = TH.Heading(f, L["Guide"], 14); f.title:SetPoint("TOPLEFT", 14, -10); f.title:SetPoint("RIGHT", -34, 0)
        local close = TH.Button(f, "X", 22, function() f:Hide() end, false, 20); close:SetPoint("TOPRIGHT", -6, -6)
        close.tip = L["Close (Esc)"]
        f.info = TH.Text(f, "", TH.C.text, true); f.info:SetPoint("TOPLEFT", 14, -34); f.info:SetPoint("RIGHT", -12, 0); f.info:SetWordWrap(true)
        local sf = CF("ScrollFrame", "TorporSimGuideScroll", f, "UIPanelScrollFrameTemplate")
        sf:SetPoint("TOPLEFT", 12, -68); sf:SetPoint("BOTTOMRIGHT", -30, 40)
        f.child = CF("Frame", nil, sf); f.child:SetSize(318, ROW_H); sf:SetScrollChild(f.child)
        f.rows = {}
        f.empty = TH.Text(f, "", TH.C.muted); f.empty:SetPoint("TOPLEFT", 14, -76); f.empty:SetPoint("RIGHT", -14, 0)
        f.back = TH.Button(f, L["Back"], 60, function() G.Back() end); f.back:SetPoint("BOTTOMLEFT", 12, 10)
        f.next = TH.Button(f, L["Next"], 60, function() G.Next() end, true); f.next:SetPoint("LEFT", f.back, "RIGHT", 6, 0)
        f.pin = TH.Button(f, L["Pin"], 44, function() if not G.Pin() then say(L["No waypoint for this step"]) end end); f.pin:SetPoint("LEFT", f.next, "RIGHT", 6, 0)
        f.pin.tip = L["Set the map pin for this step again"]
        f.hist = TH.Button(f, L["History"], 64, function() G.mode = G.mode == "history" and "steps" or "history"; G.Refresh() end); f.hist:SetPoint("LEFT", f.pin, "RIGHT", 6, 0)
        f.stop = TH.Button(f, L["End"], 44, function() G.Clear() end); f.stop:SetPoint("BOTTOMRIGHT", -12, 10)
        f.stop.tip = L["Stop this guide (it stays in the history)"]
        f:SetScript("OnShow", function() TH.FadeIn(f, ns.Settings and ns.Settings.Get("reduceMotion")); G.Refresh() end)
        f:Hide()
        if _G.UISpecialFrames then table.insert(_G.UISpecialFrames, "TorporSimGuideFrame") end
        return f
    end)
    if not ok or not f then return nil end
    G.win = f
    return f
end

-- out of combat only: frames are created then; in combat the window waits for PLAYER_REGEN_ENABLED
function G.Open()
    if inCombat() and not G.win then G.openAfter = true; return end
    local w = G.Window()
    if not w then return end
    G.mode = "steps"
    w:Show(); G.Refresh()
end
function G.Toggle() if G.win and G.win:IsShown() then G.win:Hide() else G.Open() end end

function G.Command(arg)
    arg = (arg or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local w = arg:lower()
    if w == "" then return G.Open() end
    if w == "next" then return G.Next() elseif w == "back" then return G.Back() elseif w == "clear" or w == "end" then return G.Clear() end
    if w == "history" then G.Open(); G.mode = "history"; return G.Refresh() end
    local ok, msg = G.Import(arg)
    say(msg)
    return ok
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE", "QUEST_WATCH_UPDATE",
            "UNIT_QUEST_LOG_CHANGED", "BAG_UPDATE", "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA" }) do pcall(f.RegisterEvent, f, e) end
        local guard = ns.Guard or function(_, fn) return fn end
        f:SetScript("OnEvent", guard("Guide.OnEvent", function(_, e, a, b)
            if e == "PLAYER_REGEN_ENABLED" and G.openAfter then G.openAfter = nil; G.Open() end
            G.OnEvent(e, a, b)
        end))
        G.frame = f
    end)
end

return G
