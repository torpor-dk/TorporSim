-- TorporSim: flight timer (owner 2026-12-09). A small bar while on a flight path: flight-master icon, destination in gold, zone
-- under it, a big m:ss countdown and a gold progress bar; past zero "+0:05" in grey; "Arrived" then a 2 s fade on landing.
-- Detection: hooksecurefunc("TakeTaxiNode") (never replaced, never called), boarding/landing by UnitOnTaxi("player").
-- Duration: the median of my last 5 flights of that route (TorporSimDB.flights["src>dst"]), else per hop (learned or straight-line
-- yards at 32 yd/s, shown "~0:45"). The right button "Request stop" calls TaxiRequestEarlyLanding from its OnClick only (a hardware
-- click, like the game's own leave button); no such API -> no button. Settings: flightTimer, flightLock, flightArrow.
-- ponytail: no guild sharing of route times; GuildPrices' wire/consent/quota machinery is not trivial to reuse for this.
-- The owner's own recorded times: OneForAllDB.flightTimes ("src>dst" = seconds, recorded by his client) fill routes we have not
-- flown (FT.Import, re-run before each flight; never overwrites ours). OneForAll draws its own flight bar, so ours starts hidden
-- when it (or Leatrix Plus' flight bar) is loaded, with one chat note; /tsim flight on|off decides for good.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local FT = {}
ns.FlightTimer = FT

FT.SPEED = 32   -- yd/s, the classic flight speed
FT.PATH = 1.6   -- flight paths bend: real time / straight-line time (owner 2026-12-09: 1:08 flown vs 0:42 straight). Forever has no
                -- taxi path points (no C_TaxiMap path API in the dump), so a factor; the learned time replaces it after one flight.
FT.KEEP = 5     -- learned flights per route
FT.FADE = 2     -- seconds of "Arrived"
FT.BOARD = 10   -- seconds to wait for UnitOnTaxi after TakeTaxiNode
FT.STEP = 0.25  -- countdown repaint
FT.ICON = "Interface\\Minimap\\Tracking\\FlightMaster"
FT.STOP_ICON = "Interface\\AddOns\\TorporSim\\Media\\arrow.tga" -- our own gold arrow, turned to point down (Forever drew the vehicle exit art red/broken)

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function now() return num(pc(_G.GetTime)) or 0 end
local function setting(k) local S = ns.Settings; if S and S.Get then return S.Get(k) end return k ~= "flightLock" end
local function store()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.flights) ~= "table" then d.flights = {} end
    return d
end

---------------------------------------------------------------- pure: learning, estimate, text
function FT.Median(l)
    local t = {}
    for _, v in ipairs(l) do t[#t + 1] = v end
    if #t == 0 then return nil end
    table.sort(t)
    local m = math.floor((#t + 1) / 2)
    return #t % 2 == 1 and t[m] or (t[m] + t[m + 1]) / 2
end
function FT.Known(from, to)
    local l = from and to and store().flights[from .. ">" .. to]
    return type(l) == "table" and FT.Median(l) or nil
end
function FT.Learn(from, to, secs)
    secs = num(secs)
    if not (from and to and secs and secs > 0) then return end
    local f, k = store().flights, from .. ">" .. to
    local l = type(f[k]) == "table" and f[k] or {}
    l[#l + 1] = math.floor(secs + 0.5)
    while #l > FT.KEEP do table.remove(l, 1) end
    f[k] = l
end
function FT.Estimate(yards) yards = num(yards); return yards and yards * FT.PATH / FT.SPEED or nil end
-- seconds left -> "0:32" ("~0:32" when estimated); below zero -> "+0:05"
function FT.Fmt(rem, est)
    local s, pre = rem >= 0 and math.ceil(rem) or math.floor(-rem), rem >= 0 and (est and "~" or "") or "+"
    return string.format("%s%d:%02d", pre, math.floor(s / 60), s % 60)
end

-- hops {{from, to, yards}} + route src/dst -> cum (seconds at the end of each hop, nil when a hop is unknown), est flags per hop
function FT.Plan(src, dst, hops)
    local cum, est, sum, any = {}, {}, 0, false
    for i, h in ipairs(hops) do
        local k = FT.Known(h.from, h.to)
        local s = k or FT.Estimate(h.yards)
        if not s then sum = nil end
        if sum then sum = sum + s; any = any or not k; cum[i], est[i] = sum, any end
    end
    local full = #hops > 1 and FT.Known(src, dst)
    if full then -- the learned whole route wins; hops keep their share of it
        for i = 1, #hops do
            cum[i] = sum and sum > 0 and cum[i] * full / sum or (i == #hops and full or nil)
            est[i] = false
        end
    end
    return cum, est
end

-- the owner's routes recorded by OneForAll -> ours, where we have none. -> routes added
function FT.Import()
    local src = type(_G.OneForAllDB) == "table" and _G.OneForAllDB.flightTimes
    if type(src) ~= "table" then return 0 end
    local f, n = store().flights, 0
    for k, v in pairs(src) do
        v = num(v)
        if type(k) == "string" and k:find("^.+>.+$") and v and v > 5 and v < 3600 and type(f[k]) ~= "table" then f[k] = { math.floor(v + 0.5) }; n = n + 1 end
    end
    return n
end

-- another addon that draws a flight bar -> its name
FT.OTHERS = {
    { "OneForAll", function() return type(_G.OneForAllDB) == "table" and type(_G.OneForAllDB.flightTimes) == "table" end },
    { "Leatrix Plus", function() return type(_G.LeaPlusDB) == "table" and _G.LeaPlusDB.ShowFlightTimes == "On" end },
}
function FT.Other() for _, o in ipairs(FT.OTHERS) do if pc(o[2]) then return o[1] end end end
-- our bar on? An explicit choice (Settings box, /tsim flight on|off) wins; unset + another bar -> off, with one note ever
function FT.Enabled()
    local d = store()
    local set = nil
    if type(d.settings) == "table" then set = d.settings.flightTimer end
    if set ~= nil then return set and true or false end
    local o = FT.Other()
    if not o then return setting("flightTimer") end
    if not d.flightNoted then
        d.flightNoted = true
        pcall(print, "|cffF0B938TorporSim:|r flight timer hidden: " .. o .. " shows one. /tsim flight on to show ours.")
    end
    return false
end
function FT.Command(arg)
    arg = tostring(arg or ""):lower():match("^%s*(%a*)")
    local S = ns.Settings
    if S and S.Set and (arg == "on" or arg == "off") then S.Set("flightTimer", arg == "on") end
    pcall(print, "TorporSim flight timer is " .. (FT.Enabled() and "on" or "off") .. " (/tsim flight on|off)")
end

---------------------------------------------------------------- the flight
local function split(name) local a, b = tostring(name or ""):match("^(.-),%s*(.+)$"); return a or name or "?", b or "" end
local function yards(a, b)
    local ax, ay = pc(_G.TaxiNodePosition, a)
    local bx, by = pc(_G.TaxiNodePosition, b)
    local C = _G.C_Map
    local w, h = pc(C and C.GetMapWorldSize, pc(_G.GetTaxiMapID))
    ax, ay, bx, by, w, h = num(ax), num(ay), num(bx), num(by), num(w), num(h)
    if not (ax and ay and bx and by and w and h and w > 0 and h > 0) then return nil end
    return math.sqrt(((bx - ax) * w) ^ 2 + ((by - ay) * h) ^ 2)
end

-- what the taxi map says about node `index` (call while it is open: from the TakeTaxiNode hook)
function FT.Route(index)
    local src
    for i = 1, num(pc(_G.NumTaxiNodes)) or 0 do if pc(_G.TaxiNodeGetType, i) == "CURRENT" then src = i; break end end
    local r = { src = src and pc(_G.TaxiNodeName, src), dst = pc(_G.TaxiNodeName, index), hops = {} }
    if not r.dst then return nil end
    local n = num(pc(_G.GetNumRoutes, index)) or 1
    for h = 1, math.max(1, n) do
        local a = num(pc(_G.TaxiGetNodeSlot, index, h, true)) or (h == 1 and src) or nil
        local b = num(pc(_G.TaxiGetNodeSlot, index, h, false)) or (h == n and index) or nil
        r.hops[h] = { from = a and pc(_G.TaxiNodeName, a), to = b and pc(_G.TaxiNodeName, b), yards = a and b and yards(a, b) or nil }
    end
    r.cum, r.est = FT.Plan(r.src, r.dst, r.hops)
    return r
end

local frame
local function paintTime(text, grey)
    local C = ns.Theme and ns.Theme.C or {}
    local c = grey and C.muted or C.white or { 1, 1, 1 }
    frame.time:SetText(text); frame.time:SetTextColor(c[1], c[2], c[3])
end
local function paint()
    local c, f = FT.cur, frame
    if not (c and f) then return end
    local elapsed = c.startAt and now() - c.startAt or 0
    local i = c.stopHop or #c.hops
    local target = c.cum[i]
    if target then
        local rem = target - elapsed
        paintTime(FT.Fmt(rem, c.est[i]), rem < 0)
        f.bar:Set(elapsed, target)
    else
        paintTime(FT.Fmt(elapsed), false) -- unknown length: count up
        f.bar:Set(0, 1)
    end
end

function FT.Tick(t)
    local c, f = FT.cur, frame
    if not (c and f) then return end
    t = t or now()
    if c.doneAt then
        local a = 1 - (t - c.doneAt) / FT.FADE
        if a <= 0 then FT.cur = nil; f:Hide() else f:SetAlpha(a) end
        return
    end
    local on = pc(_G.UnitOnTaxi, "player") and true or false
    if not c.startAt then
        if on then c.startAt = t elseif t - c.takenAt > FT.BOARD then FT.cur = nil; f:Hide(); return end
    elseif not on then
        if not c.stopHop and t - c.startAt > 5 then FT.Learn(c.src, c.dst, t - c.startAt) end
        c.doneAt = t
        paintTime("Arrived", false)
        local W = ns.Way
        if setting("flightArrow") and W and W.route and W.RouteShow then pcall(W.RouteShow) end
        return
    end
    paint()
end

-- the button's OnClick only: a hardware click, like the game's own taxi leave button
function FT.RequestStop()
    local c = FT.cur
    if not (c and c.startAt and not c.doneAt) or type(_G.TaxiRequestEarlyLanding) ~= "function" then return false end
    pcall(_G.TaxiRequestEarlyLanding)
    local elapsed = now() - c.startAt
    local i = #c.hops
    for h = 1, #c.hops do if c.cum[h] and c.cum[h] > elapsed then i = h; break end end
    c.stopHop = i
    frame.dest:SetText("Landing at " .. (split(c.hops[i].to or c.dst)))
    frame.zone:SetText(select(2, split(c.hops[i].to or c.dst)))
    paint()
    return true
end

local function build()
    local T = ns.Theme
    if frame or not (T and _G.CreateFrame and _G.UIParent) then return frame end
    local f = T.Panel(_G.UIParent, T.C.bg, T.C.gold)
    f:SetSize(240, 58); f:SetFrameStrata("MEDIUM"); f:SetClampedToScreen(true)
    local pos = store().flightPos
    if type(pos) == "table" and type(pos[1]) == "string" then f:SetPoint(pos[1], _G.UIParent, pos[2], pos[3], pos[4]) else f:SetPoint("TOP", 0, -120) end
    f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) if not setting("flightLock") then self:StartMoving() end end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local p, _, rp, x, y = self:GetPoint()
        if p then store().flightPos = { p, rp, x, y } end
    end)
    f.icon = f:CreateTexture(nil, "ARTWORK"); f.icon:SetSize(28, 28); f.icon:SetPoint("LEFT", 8, 2); f.icon:SetTexture(FT.ICON)
    f.dest = T.Heading(f, "", 13); f.dest:SetPoint("TOPLEFT", 42, -8); f.dest:SetWidth(120)
    f.zone = T.Text(f, "", T.C.muted); f.zone:SetPoint("TOPLEFT", f.dest, "BOTTOMLEFT", 0, -2); f.zone:SetWidth(120)
    f.time = T.Text(f, "", T.C.white, true); f.time:SetPoint("RIGHT", -36, 6); f.time:SetJustifyH("RIGHT")
    pcall(f.time.SetFontObject, f.time, "GameFontHighlightLarge")
    f.bar = T.Bar(f, 224, 4); f.bar:SetPoint("BOTTOMLEFT", 8, 7); f.bar:SetPoint("BOTTOMRIGHT", -8, 7)
    local b = T.Panel(f, T.C.panel, T.C.gold, "Button") -- 20 px, gold border
    b:SetSize(20, 20); b:SetPoint("RIGHT", -8, 4)
    b.tex = b:CreateTexture(nil, "ARTWORK"); b.tex:SetPoint("TOPLEFT", 2, -2); b.tex:SetPoint("BOTTOMRIGHT", -2, 2)
    local ok, set = pcall(b.tex.SetTexture, b.tex, FT.STOP_ICON)
    if ok and set ~= false then pcall(b.tex.SetRotation, b.tex, math.pi)
    else -- the texture did not load: plain "Stop"
        b.tex:Hide(); b:SetSize(36, 20)
        b.label = T.Text(b, "Stop", T.C.gold); b.label:SetPoint("CENTER")
    end
    local hl = T.Fill(b, { 1, 1, 1, 0.15 }, "HIGHLIGHT"); hl:SetAllPoints()
    b:RegisterForClicks("LeftButtonUp")
    b:SetScript("OnClick", function() FT.RequestStop() end)
    b:SetScript("OnEnter", function(self)
        local GT = _G.GameTooltip
        if not GT then return end
        GT:SetOwner(self, "ANCHOR_BOTTOM"); GT:SetText("Request stop"); GT:AddLine("Land at the next flight master on the route.", 1, 1, 1, true); GT:Show()
    end)
    b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    f.stop = b
    local acc = 0
    f:SetScript("OnUpdate", function(_, dt) -- only while the bar is shown, i.e. while flying
        acc = acc + (tonumber(dt) or 0)
        if FT.cur and FT.cur.doneAt then FT.Tick() return end
        if acc >= FT.STEP then acc = 0; FT.Tick() end
    end)
    f:Hide()
    frame = f
    FT.frame = f
    return f
end

function FT.OnTake(index)
    if not FT.Enabled() then return end
    FT.Import()
    local r = FT.Route(index)
    local f = r and build()
    if not f then return end
    r.takenAt = now()
    FT.cur = r
    local name, zone = split(r.dst)
    f.dest:SetText(name); f.zone:SetText(zone)
    if type(_G.TaxiRequestEarlyLanding) == "function" then f.stop:Show() else f.stop:Hide() end
    f:SetAlpha(1); f:Show()
    paint()
end

if type(_G.hooksecurefunc) == "function" and type(_G.TakeTaxiNode) == "function" then
    pcall(_G.hooksecurefunc, "TakeTaxiNode", function(index) pcall(FT.OnTake, index) end)
end
if _G.CreateFrame then
    pcall(function()
        local e = _G.CreateFrame("Frame")
        e:RegisterEvent("PLAYER_CONTROL_GAINED")
        e:SetScript("OnEvent", function() pcall(FT.Tick) end)
    end)
end
return FT
