-- TorporSim: map marks for John's answers. Points ({ zone, x, y, label }, x and y = percent of the zone map) come from an answer's `pins`
-- or from coordinates found in its text (M.Parse). Each point gets a pin on the world map and on the minimap (own small frames, no
-- data provider), the game's own waypoint (C_Map.SetUserWaypoint, Way.lua) goes to the nearest one and a small arrow with the distance
-- in yards points to it (TomTom's arrow instead when TomTom is loaded). Positions use C_Map.GetWorldPosFromMapPos for the player and
-- the point, so the maths does not depend on which world axis the client calls north; the minimap scale is the outdoor zoom table.
-- ponytail: indoor minimap zoom is not told apart (pins may sit a little off indoors); no OnUpdate unless a mark is set.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local M = {}
ns.Marks = M

local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local function pc(f, ...) if type(f) ~= "function" then return false end return pcall(f, ...) end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end

---------------------------------------------------------------- maths (pure; tested with fakes)
-- yards across the minimap at zoom 0..5 (outdoors)
M.MINIMAP_YARDS = { [0] = 466 + 2 / 3, 400, 333 + 1 / 3, 266 + 2 / 3, 200, 133 + 1 / 3 }
M.EDGE = 0.95 -- pins beyond this part of the radius are hidden

-- world positions of the point P and of one map percent east (E) and south (S) of it, and of the target T ({x, y} each)
-- -> yards east, yards south of P. Unit vectors from E and S make it independent of the client's axis names and signs.
function M.Rel(P, E, S, T)
    local ex, ey = E.x - P.x, E.y - P.y
    local sx, sy = S.x - P.x, S.y - P.y
    local el, sl = math.sqrt(ex * ex + ey * ey), math.sqrt(sx * sx + sy * sy)
    if el == 0 or sl == 0 then return nil end
    local dx, dy = T.x - P.x, T.y - P.y
    return (dx * ex + dy * ey) / el, (dx * sx + dy * sy) / sl
end

-- yards east/south -> minimap offset in pixels from its centre (y up), true when inside the pin radius.
-- facing = the player's facing (radians, counter-clockwise from north) when the minimap rotates, else nil.
function M.MinimapXY(east, south, yards, radiusPx, facing)
    local e, n = east, -south
    if facing then
        local c, s = math.cos(facing), math.sin(facing)
        e, n = e * c + n * s, -e * s + n * c
    end
    local R = yards / 2
    local k = radiusPx / R
    return e * k, n * k, math.sqrt(east * east + south * south) <= R * M.EDGE
end

-- rotation (radians, counter-clockwise, for Texture:SetRotation) that turns an up-pointing arrow to the target
function M.ArrowRot(east, south, facing)
    return -(math.atan2(east, -south) + (facing or 0))
end

function M.Dist(east, south) return math.sqrt(east * east + south * south) end

-- index of the nearest of `list` (each with .east/.south or nil when unknown); first when none is known
function M.Nearest(list)
    local best, bd
    for i, p in ipairs(list) do
        if p.east then
            local d = M.Dist(p.east, p.south)
            if not bd or d < bd then best, bd = i, d end
        end
    end
    return best or (#list > 0 and 1 or nil)
end

---------------------------------------------------------------- finding coordinates in an answer's text
local zoneNames
local function zones()
    if zoneNames then return zoneNames end
    local seen, out = {}, {}
    local function add(n) if type(n) == "string" and n ~= "" and not seen[n] then seen[n] = true; out[#out + 1] = n end end
    for _, z in ipairs(ns.Zones or {}) do add(z.name) end
    if ns.Way and ns.Way.ZONES then for _, n in pairs(ns.Way.ZONES) do add(n) end end
    for _, n in ipairs({ "Stormwind City", "Orgrimmar", "Ironforge", "Darnassus", "Undercity", "Thunder Bluff", "Eastern Plaguelands", "Western Plaguelands",
        "Burning Steppes", "Searing Gorge", "Blasted Lands", "Badlands", "Azshara", "Felwood", "Moonglade", "Silithus", "Un'Goro Crater", "Tanaris",
        "The Hinterlands", "Stranglethorn Vale", "Teldrassil", "Dun Morogh", "Elwynn Forest", "Tirisfal Glades", "Durotar", "Mulgore" }) do add(n) end
    table.sort(out, function(a, b) return #a > #b end) -- "Western Plaguelands" before any shorter name inside it
    zoneNames = out
    return out
end
function M.ResetZones() zoneNames = nil end

local CUES = { "at", "near", "around", "coords", "coordinates", "location", "located", "spawn", "spawns", "found", "x" }
local function cue(before)
    local w = before:lower():match("(%a+)[%s:,%(]*$")
    for _, c in ipairs(CUES) do if w == c then return true end end
    return false
end
local function levelWord(before)
    local w = before:lower():gsub("[%s%(]+$", ""):match("(%a+)$")
    return w == "level" or w == "levels" or w == "lvl" or w == "lv" or w == "l"
end

-- number pattern: 0-100, up to two decimals
local function num(s)
    local v = tonumber(s)
    return v and v >= 0 and v <= 100 and v or nil
end

-- text -> { { s =, e = (byte range of the coordinates, parentheses excluded), x =, y =, zone = } ... } in text order.
-- zone: the known zone named in the same sentence, else the one named last before it, else `zoneNow`. Skips ranges ("33-34"), levels, money, percent, yards and minutes.
function M.Parse(text, zoneNow)
    text = tostring(text or "")
    local out, lastE = {}, nil
    local pos = 1
    while true do
        local s, e, a, b = text:find("(%d+%.?%d*)%s*[,;/]?%s*(%d+%.?%d*)", pos)
        if not s then break end
        pos = e + 1
        -- the two numbers must be whole tokens: no digit/dot/dash glued to either side, and a separator between them
        local pre, mid = text:sub(math.max(1, s - 1), s - 1), text:sub(s + #a, e - #b)
        local post = text:sub(e + 1, e + 1)
        if b:find("%.$") then b = b:sub(1, -2); e = e - 1; post = "" end -- a full stop after the last number ends the sentence
        local x, y = num(a), num(b)
        local glued = pre:match("[%d%.%-\128-\255/]") or post:match("[%d%.%-%%/]") or post:match("^%a") or mid == ""
        if x and y and not glued and not a:find("%.$") and not b:find("%.$") then
            local before, after = text:sub(1, s - 1), text:sub(e + 1)
            local paren = before:match("%(%s*$") and after:match("^%s*%)")
            local decimal = (a:find("%.") or b:find("%.")) and mid:find(",") -- 27.5, 80.3 (a bare "2.5 3.1" is not a place)
            local bad = levelWord(before) or after:match("^%s*[%%gscm]%f[%A]") or after:match("^%s*yards?") or after:match("^%s*min") or after:match("^%s*%-%s*%d")
                or after:match("^%s*gold") or after:match("^%s*silver") or after:match("^%s*copper") or after:match("^%s*sec") or after:match("^%s*hours?")
            if not bad then
                local chain = lastE and s - lastE <= 12
                if paren or decimal or cue(before:sub(-30)) or chain then
                    out[#out + 1] = { s = s, e = e, x = x, y = y }
                    lastE = e
                end
            end
        end
    end
    -- the zone of each point: named in its sentence (a stop, "!" or "?" followed by a space, or a line break), else the current zone
    local low = text:lower()
    for _, p in ipairs(out) do
        local ss, se = 1, #text
        local i = 1
        while true do
            local a1, b1 = text:find("[%.!%?]%s", i)
            local a2 = text:find("\n", i, true)
            local a, b = a1, b1
            if a2 and (not a or a2 < a) then a, b = a2, a2 end
            if not a or a >= p.s then if a then se = a end break end
            ss = b + 1; i = b + 1
        end
        p.zone = zoneNow
        local bestPos, lastBefore, lastPos
        for _, z in ipairs(zones()) do
            local zs = low:find(z:lower(), ss, true)
            if zs and zs <= se and (not bestPos or zs < bestPos) then bestPos, p.zone = zs, z end
            -- else the zone named last before this sentence (a list of points often follows one mention)
            local from = 1
            while true do
                local zp = low:find(z:lower(), from, true)
                if not zp or zp >= ss then break end
                if not lastPos or zp > lastPos then lastPos, lastBefore = zp, z end
                from = zp + 1
            end
        end
        if not bestPos and lastBefore then p.zone = lastBefore end
    end
    return out
end

---------------------------------------------------------------- marking
M.points = {} -- { zone, x, y, label, map =, wi =, wx =, wy = }

local function mapOf(zone)
    local W = ns.Way
    return W and W.MapByName and W.MapByName(zone) or nil
end

-- map percent -> { x, y } world position + instance id of that map, or nil
local function world(map, x, y)
    local C = _G.C_Map
    if not (C and type(C.GetWorldPosFromMapPos) == "function" and type(_G.CreateVector2D) == "function" and map) then return nil end
    local ok, inst, v = pcall(C.GetWorldPosFromMapPos, map, _G.CreateVector2D(x / 100, y / 100))
    if not ok or type(v) ~= "table" or type(v.x) ~= "number" or type(v.y) ~= "number" then return nil end
    return { x = v.x, y = v.y }, inst
end

local function inInstance() local f = _G.IsInInstance; if type(f) ~= "function" then return false end local ok, v = pcall(f); return ok and v and true or false end
local function facing() local f = _G.GetPlayerFacing; if type(f) ~= "function" then return nil end local ok, v = pcall(f); return ok and tonumber(v) or nil end

-- yards east/south of the player for every point (nil when the client cannot say); also returns the player's map
local function offsets()
    local W = ns.Way
    if not (W and W.PlayerPos) then return nil end
    local map, px, py = W.PlayerPos()
    if not map then return nil end
    M.playerInst = nil
    local P, pi = world(map, px, py)
    M.playerInst = pi
    local E = world(map, px + 1, py)
    local S = world(map, px, py + 1)
    if not (P and E and S) then return nil end
    for _, p in ipairs(M.points) do
        p.east, p.south = nil, nil
        if p.wx and p.wi == pi then p.east, p.south = M.Rel(P, E, S, { x = p.wx, y = p.wy }) end
    end
    return map
end

---- minimap pins
local mini, worldPins = {}, {}
local function newPin(parent, size)
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetSize(size, size)
    local bg = f:CreateTexture(nil, "OVERLAY"); bg:SetAllPoints(); bg:SetColorTexture(0, 0, 0, 0.9)
    local dot = f:CreateTexture(nil, "OVERLAY", nil, 1); dot:SetPoint("TOPLEFT", 1, -1); dot:SetPoint("BOTTOMRIGHT", -1, 1); dot:SetColorTexture(1, 0.82, 0.1, 1)
    f.bg, f.dot = bg, dot
    f:EnableMouse(true)
    f:SetScript("OnEnter", function(self)
        local G = _G.GameTooltip
        if G and self.tip then pc(G.SetOwner, G, self, "ANCHOR_RIGHT"); pc(G.SetText, G, self.tip); pc(G.Show, G) end
    end)
    f:SetScript("OnLeave", function() local G = _G.GameTooltip; if G then pc(G.Hide, G) end end)
    return f
end
-- a step of John's route (p.kind set) wears its pin art, tip at the point, number in a badge, current step larger with a glow; plain marks keep the dot
local dressed = setmetatable({}, { __mode = "k" }) -- frames that have the pin art parts
local function dress(f, p)
    local W = ns.Way
    local art = p.kind and W and W.PinArt and W.PinArt(p.kind)
    if not art then
        if dressed[f] then f.pin:Hide(); f.glow:Hide(); f.badge:Hide(); f.num:SetText(""); f.bg:Show(); f.dot:Show(); f.plainSize = f.plainSize or f:GetWidth(); f:SetSize(f.plainSize, f.plainSize) end
        return false
    end
    if not dressed[f] then
        dressed[f] = true
        f.plainSize = f:GetWidth()
        f.glow = f:CreateTexture(nil, "BACKGROUND"); f.glow:SetPoint("BOTTOM", 0, -2)
        f.pin = f:CreateTexture(nil, "ARTWORK"); f.pin:SetAllPoints()
        f.badge = f:CreateTexture(nil, "OVERLAY"); f.badge:SetSize(12, 10); f.badge:SetPoint("CENTER", f, "TOP", 0, -8)
        f.num = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); f.num:SetPoint("CENTER", f.badge, "CENTER")
    end
    local sz = W.PinSize(p.current)
    f:SetSize(sz, sz); f.glow:SetSize(sz * 1.7, sz * 1.7)
    f.bg:Hide(); f.dot:Hide(); f.pin:Show(); f.badge:Show()
    f.badge:SetColorTexture(0, 0, 0, 0.75); f.num:SetText(p.n or "")
    f.pin:SetTexture(art)
    local c = W.KINDS[p.kind] or W.KINDS.objective
    f.glow:SetTexture(art); f.glow:SetVertexColor(c[1], c[2], c[3], 0.6); f.glow:SetBlendMode("ADD"); f.glow:SetShown(p.current and true or false)
    return true
end
local function tipOf(p) return (p.label and p.label ~= "" and (p.label .. " - ") or "") .. string.format("%s %.1f, %.1f", p.zone or "?", p.x, p.y) end

local function placeMinimap()
    local mm = _G.Minimap
    if not (mm and _G.CreateFrame) then return end
    local show = not inInstance()
    local zoom = type(mm.GetZoom) == "function" and tonumber(mm:GetZoom()) or 0
    local yards = M.MINIMAP_YARDS[zoom] or M.MINIMAP_YARDS[0]
    local radius = (tonumber(mm:GetWidth()) or 140) / 2
    local rot = (_G.GetCVar and _G.GetCVar("rotateMinimap") == "1") and facing() or nil
    for i, p in ipairs(M.points) do
        local f = mini[i]
        if not f then f = newPin(mm, 8); mini[i] = f end
        f.tip = tipOf(p)
        local art = dress(f, p)
        if show and p.east then
            local ox, oy, inside = M.MinimapXY(p.east, p.south, yards, radius, rot)
            if inside then f:ClearAllPoints(); f:SetPoint(art and "BOTTOM" or "CENTER", mm, "CENTER", ox, oy); f:Show() else f:Hide() end
        else f:Hide() end
    end
    for i = #M.points + 1, #mini do mini[i]:Hide() end
end

---- world map pins (frames on the map canvas, shown on the map of their zone and on the maps that contain it, e.g. the continent)
local hooked
-- the point's position (percent) on map `cur`, or nil when it is not on that map
local function posOn(p, cur)
    if p.map and p.map == cur then return p.x, p.y end
    local C = _G.C_Map
    if not (cur and p.wx and C and type(C.GetMapPosFromWorldPos) == "function" and type(_G.CreateVector2D) == "function") then return nil end
    local ok, _, v = pcall(C.GetMapPosFromWorldPos, p.wi, _G.CreateVector2D(p.wx, p.wy), cur)
    if ok and type(v) == "table" and type(v.x) == "number" and type(v.y) == "number" and v.x >= 0 and v.x <= 1 and v.y >= 0 and v.y <= 1 then return v.x * 100, v.y * 100 end
    return nil
end
function M.RefreshWorld()
    local WM = _G.WorldMapFrame
    if not (WM and _G.CreateFrame) then return end
    local canvas = (type(WM.GetCanvas) == "function" and WM:GetCanvas()) or (WM.ScrollContainer and WM.ScrollContainer.Child)
    if not canvas then return end
    local cur = type(WM.GetMapID) == "function" and WM:GetMapID() or nil
    local w, h = tonumber(canvas:GetWidth()) or 0, tonumber(canvas:GetHeight()) or 0
    for i, p in ipairs(M.points) do
        local f = worldPins[i]
        if not f then f = newPin(canvas, 10); f:SetFrameLevel((canvas:GetFrameLevel() or 1) + 20); worldPins[i] = f end
        f.tip = tipOf(p)
        local art = dress(f, p)
        local x, y = posOn(p, cur)
        if art and p.map == cur then x = nil end -- Way.lua draws the route's own pins on their map
        if x and w > 0 then f:ClearAllPoints(); f:SetPoint(art and "BOTTOM" or "CENTER", canvas, "TOPLEFT", x / 100 * w, -y / 100 * h); f:Show() else f:Hide() end
    end
    for i = #M.points + 1, #worldPins do worldPins[i]:Hide() end
end
local function hookWorld()
    if hooked then return end
    local WM = _G.WorldMapFrame
    if not WM then return end
    hooked = true
    local G = ns.Guard or function(_, fn) return fn end
    local fn = G("Marks.World", function() M.RefreshWorld() end)
    if type(_G.hooksecurefunc) == "function" and type(WM.OnMapChanged) == "function" then pc(_G.hooksecurefunc, WM, "OnMapChanged", fn) end
    if type(WM.HookScript) == "function" then pc(WM.HookScript, WM, "OnShow", fn) end
    local canvas = (type(WM.GetCanvas) == "function" and WM:GetCanvas()) or (WM.ScrollContainer and WM.ScrollContainer.Child)
    if canvas and type(canvas.HookScript) == "function" then pc(canvas.HookScript, canvas, "OnSizeChanged", fn) end
end

---- arrow: the one distance arrow (a rotated copy of Media/arrow.tga; not with TomTom: its own arrow follows the TomTom waypoint)
M.ART, M.ART_HERE = "Interface\\AddOns\\TorporSim\\Media\\arrow.tga", "Interface\\AddOns\\TorporSim\\Media\\arrived.tga"
M.ART_GLOW = "Interface\\AddOns\\TorporSim\\Media\\arrow_glow.tga" -- the art keeps its own colours; direction colour goes on this glow behind it
M.ARRIVED, M.SCALE_MIN, M.SCALE_MAX, M.SIZE = 10, 0.6, 2.0, 56 -- yards, scale limits, pixels at scale 1

function M.ClampScale(s) return math.max(M.SCALE_MIN, math.min(M.SCALE_MAX, tonumber(s) or 1)) end

-- turn angle (radians, 0 = dead ahead) -> how far off course, 0..pi
function M.Err(rot)
    local e = math.abs((rot + math.pi) % (2 * math.pi) - math.pi)
    return e
end

-- off-course angle -> r, g, b: green ahead, yellow at the side, red behind
function M.ArrowColor(err)
    local t = math.max(0, math.min(1, err / math.pi))
    if t <= 0.5 then local k = t * 2; return 0.2 + 0.8 * k, 1 - 0.15 * k, 0.3 - 0.2 * k end
    local k = (t - 0.5) * 2
    return 1, 0.85 - 0.65 * k, 0.1 + 0.1 * k
end

-- seconds to walk `d` yards at `speed` yards/s; nil when standing still
function M.ETA(d, speed)
    speed = tonumber(speed)
    if not speed or speed < 0.5 then return nil end
    return d / speed
end
function M.FmtETA(sec)
    sec = math.floor(sec + 0.5)
    return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end

-- everything the arrow shows for a target east/south of the player: { rot, err, r, g, b, dist, eta, arrived }
function M.ArrowState(east, south, fc, speed)
    local d = M.Dist(east, south)
    local rot = M.ArrowRot(east, south, fc)
    local err = M.Err(rot)
    local r, g, b = M.ArrowColor(err)
    local arrived = d <= M.ARRIVED
    return { rot = arrived and 0 or rot, err = err, r = arrived and 0.2 or r, g = arrived and 1 or g, b = arrived and 0.3 or b, dist = d, eta = not arrived and M.ETA(d, speed) or nil, arrived = arrived }
end

local function cfg() -- saved per account: { scale, locked, hidden, pt, rp, x, y }
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.arrow) ~= "table" then d.arrow = {} end
    return d.arrow
end
function M.ArrowCfg() return cfg() end

local arrow
local function applyPos(f)
    local c = cfg()
    f:ClearAllPoints()
    f:SetPoint(c.pt or "TOP", _G.UIParent, c.rp or "TOP", c.x or 0, c.y or -150)
end
local function savePos(f)
    local pt, _, rp, x, y = f:GetPoint()
    if not pt then return end
    local c = cfg()
    c.pt, c.rp, c.x, c.y = pt, rp, x, y
end

local function showMenu(f)
    local c = cfg()
    local list = {
        { text = L["Clear target"], notCheckable = true, func = function() local W = ns.Way; if W and W.route and W.RouteClear then W.RouteClear() end; if W and W.Clear then W.Clear() end; M.Clear() end },
        { text = L["Hide arrow"], notCheckable = true, func = function() c.hidden = true; f:Hide() end },
        { text = c.locked and L["Unlock arrow"] or L["Lock arrow"], notCheckable = true, func = function() c.locked = not c.locked end },
    }
    local EM, CF = _G.EasyMenu, _G.CreateFrame
    if type(EM) == "function" and CF then
        M.menu = M.menu or CF("Frame", "TorporSimArrowMenu", _G.UIParent, "UIDropDownMenuTemplate")
        if pcall(EM, list, M.menu, "cursor", 0, 0, "MENU") then return end
    end
    local MU = _G.MenuUtil -- retail-style clients (Forever) have no EasyMenu
    if type(MU) == "table" and type(MU.CreateContextMenu) == "function" then
        local ok = pcall(MU.CreateContextMenu, f, function(_, root) for _, e in ipairs(list) do root:CreateButton(e.text, e.func) end end)
        if ok then return end
    end
    list[1].func() -- no menu API: the click clears
end

local function click(f, button)
    if f.moved then f.moved = false; return end
    if button == "RightButton" then return showMenu(f) end
    local W = ns.Way
    local r = W and W.route -- left click: the next step of John's route, round again after the last
    if r and #r.pins > 1 and W.RouteStart then W.RouteStart(r.pins, r.i % #r.pins + 1) end
end

local function arrowFrame()
    if arrow then return arrow end
    if not _G.CreateFrame then return nil end
    local f = _G.CreateFrame("Frame", nil, _G.UIParent)
    f:SetSize(150, M.SIZE + 34); f:SetFrameStrata("MEDIUM")
    f:SetScale(M.ClampScale(cfg().scale))
    applyPos(f)
    f:SetMovable(true); f:EnableMouse(true); f:SetClampedToScreen(true); f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) if not cfg().locked then self.moved = true; self:StartMoving() end end)
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); if self.moved then savePos(self) end end)
    f:SetScript("OnMouseUp", function(self, button) click(self, button) end)
    f.tex = f:CreateTexture(nil, "ARTWORK"); f.tex:SetSize(M.SIZE, M.SIZE); f.tex:SetPoint("TOP", 0, 0)
    f.tex:SetTexture(M.ART)
    f.glow = f:CreateTexture(nil, "BACKGROUND"); f.glow:SetSize(M.SIZE * 1.6, M.SIZE * 1.6); f.glow:SetPoint("CENTER", f.tex, "CENTER", 0, 0)
    f.glow:SetTexture(M.ART_GLOW); f.glow:SetBlendMode("ADD"); f.glow:SetAlpha(0.7)
    f.txt = f:CreateFontString(nil, "OVERLAY", "GameFontNormal"); f.txt:SetPoint("TOP", f.tex, "BOTTOM", 0, -2)
    f.sub = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); f.sub:SetPoint("TOP", f.txt, "BOTTOM", 0, -1)
    f:Hide()
    arrow = f
    return f
end
function M.Arrow() return arrowFrame() end

-- /tsim arrow scale N | lock | unlock | show | hide | reset
function M.ArrowCommand(arg)
    local w, v = tostring(arg or ""):lower():match("^%s*(%S*)%s*(.-)%s*$")
    local c = cfg()
    if w == "scale" and tonumber(v) then
        local old, new = M.ClampScale(c.scale), M.ClampScale(v)
        c.scale = new
        if c.x then c.x, c.y = c.x * old / new, c.y * old / new end -- offsets are in the frame's own scale: keep the spot
        if arrow then arrow:SetScale(new); applyPos(arrow) end
        say(string.format(L["Arrow scale %.1f"], new))
    elseif w == "lock" or w == "unlock" then c.locked = w == "lock"; say(c.locked and L["Arrow locked"] or L["Arrow unlocked"])
    elseif w == "show" then c.hidden = false; M.Update()
    elseif w == "hide" then c.hidden = true; if arrow then arrow:Hide() end
    elseif w == "reset" then c.scale, c.pt, c.rp, c.x, c.y, c.locked, c.hidden = nil, nil, nil, nil, nil, nil, nil
        if arrow then arrow:SetScale(1); applyPos(arrow) end
    else say(L["/tsim arrow scale 0.6-2.0 | lock | unlock | show | hide | reset (drag it to move; click: next route step; right-click: menu)"]) end
end

-- name of the continent a point's map belongs to (walks parentMapID; mapType 2), else its zone name
local function continentOf(p)
    local C = _G.C_Map
    local id = p.map
    for _ = 1, 8 do
        local ok, info = pcall(C and C.GetMapInfo or function() end, id)
        if not ok or type(info) ~= "table" then break end
        if info.mapType == 2 and info.name then return info.name end
        if not info.parentMapID or info.parentMapID == 0 then break end
        id = info.parentMapID
    end
    return p.zone or "?"
end

-- inside an instance: yards east/south of the player from UnitPosition (world x grows north, y west), nil when the target is elsewhere
local function unitOffset(p)
    local f = _G.UnitPosition
    if type(f) ~= "function" or not p.wx then return nil end
    local ok, uy, ux, _, inst = pcall(f, "player")
    if not ok or type(ux) ~= "number" or type(uy) ~= "number" or inst ~= p.wi then return nil end
    return -(p.wy - uy), -(p.wx - ux)
end

local function speed() local f = _G.GetUnitSpeed; if type(f) ~= "function" then return nil end local ok, v = pcall(f, "player"); return ok and tonumber(v) or nil end

-- pulse while arrived (own OnUpdate only then)
local function pulse(f, on)
    if f.pulsing == on then return end
    f.pulsing = on
    if not on then f:SetScript("OnUpdate", nil); f:SetAlpha(1); return end
    local t = 0
    f:SetScript("OnUpdate", function(self, dt) t = t + (tonumber(dt) or 0); self:SetAlpha(0.65 + 0.35 * math.sin(t * 6)) end)
end

local function placeArrow()
    local f = arrowFrame()
    if not f then return end
    local p = M.points[M.target or 0]
    local S = ns.Settings
    local hideFight = S and S.Get and S.Get("arrowHideCombat") and _G.InCombatLockdown and _G.InCombatLockdown()
    if M.tomtom or not p or cfg().hidden or hideFight then pulse(f, false); f:Hide(); return end
    local label = p.label or p.zone or ""
    if inInstance() then
        local e, s = unitOffset(p)
        if not e then pulse(f, false); f.tex:Hide(); if f.glow then f.glow:Hide() end; f.txt:SetText(L["Map unavailable inside"]); f.sub:SetText(label); f:Show(); return end
        p = { east = e, south = s, label = p.label, zone = p.zone }
    elseif not p.east and p.wi and M.playerInst and p.wi ~= M.playerInst then -- another continent: no distance, say so
        pulse(f, false); f.tex:Hide(); if f.glow then f.glow:Hide() end; f.txt:SetText(string.format(L["Target is on %s"], continentOf(p))); f.sub:SetText(label .. " - " .. L["far away"]); f:Show()
        return
    end
    local fc = facing()
    if not (p.east and fc) then pulse(f, false); f:Hide(); return end
    local st = M.ArrowState(p.east, p.south, fc, speed())
    f.tex:Show()
    f.tex:SetTexture(st.arrived and M.ART_HERE or M.ART)
    pc(f.tex.SetRotation, f.tex, st.rot)
    if f.glow then f.glow:Show(); f.glow:SetVertexColor(st.r, st.g, st.b) else f.tex:SetVertexColor(st.r, st.g, st.b) end
    f.txt:SetText(string.format(L["%d yd"], math.floor(st.dist + 0.5)))
    f.sub:SetText(label .. (st.eta and (" - " .. M.FmtETA(st.eta)) or ""))
    f:Show()
    pulse(f, st.arrived)
end

-- ~10 Hz while there are marks (no OnUpdate otherwise)
local driver
local function ensureDriver()
    if driver or not _G.CreateFrame then return end
    driver = _G.CreateFrame("Frame")
    local acc = 0
    driver:SetScript("OnUpdate", (ns.Guard or function(_, f) return f end)("Marks.Update", function(_, dt)
        acc = acc + (tonumber(dt) or 0)
        if acc >= 0.1 then acc = 0; M.Update() end
    end))
end
local function stopDriver()
    if driver then driver:SetScript("OnUpdate", nil); driver = nil end
end

function M.Update()
    if #M.points == 0 then return end
    offsets()
    M.target = M.Nearest(M.points)
    placeMinimap()
    placeArrow()
end

local function tomtomClear()
    local T = _G.TomTom
    if type(T) == "table" and type(T.RemoveWaypoint) == "function" then for _, uid in ipairs(M.uids or {}) do pc(T.RemoveWaypoint, T, uid) end end
    M.uids, M.tomtom = {}, false
end

function M.Clear(quiet)
    local had = #M.points > 0 or M.waypoint
    M.points, M.target = {}, nil
    tomtomClear()
    if M.waypoint then local C = _G.C_Map; if C then pc(C.ClearUserWaypoint) end; M.waypoint = false end
    for _, f in ipairs(mini) do f:Hide() end
    for _, f in ipairs(worldPins) do f:Hide() end
    if arrow then pulse(arrow, false); arrow:Hide() end
    stopDriver()
    if had and not quiet then say(L["Marks cleared."]) end
end

-- mark points ({ zone, x, y, label }); keep = add to the existing marks (shift-click), else replace them.
-- -> number of points marked
function M.Set(points, keep, noTomTom)
    if not keep then M.Clear(true) end
    cfg().hidden = false
    local n = 0
    for _, q in ipairs(points or {}) do
        local x, y = tonumber(q.x), tonumber(q.y)
        local map = tonumber(q.map) or (type(q.zone) == "string" and mapOf(q.zone)) -- a client uiMapID wins over a name lookup
        if x and y and map and #M.points < 24 then
            local p = { zone = q.zone, x = x, y = y, label = q.label, map = map, kind = q.kind, n = q.n, current = q.current }
            local w, inst = world(map, x, y)
            if w then p.wx, p.wy, p.wi = w.x, w.y, inst end
            M.points[#M.points + 1] = p
            n = n + 1
        elseif x and y and not map then
            say(string.format(L["John named a place this client cannot find on the map: %s"], tostring(q.zone)))
        end
    end
    if #M.points == 0 then return 0 end
    offsets()
    M.target = M.Nearest(M.points)
    local g = M.points[M.target]
    -- the game's own waypoint on the nearest point (refused in combat); TomTom's arrow when it is loaded
    local W = ns.Way
    if g and W and W.Native and W.Native({ map = g.map, x = g.x, y = g.y, text = g.label or "John" }) then M.waypoint = true end
    local T = _G.TomTom
    tomtomClear()
    if g and not noTomTom and type(T) == "table" and type(T.AddWaypoint) == "function" then
        local ok, uid = pcall(T.AddWaypoint, T, g.map, g.x / 100, g.y / 100, { title = "John: " .. (g.label or g.zone), persistent = false })
        if ok and uid then M.uids, M.tomtom = { uid }, true end
    end
    hookWorld()
    M.RefreshWorld()
    placeMinimap()
    placeArrow()
    ensureDriver()
    return n
end

local UI = ns.UI
if UI and type(UI.Slash) == "function" then
    local old = UI.Slash
    UI.Slash = function(msg)
        local w, r = tostring(msg or ""):match("^%s*(%S+)%s*(.-)%s*$")
        if w and w:lower() == "arrow" then return M.ArrowCommand(r) end
        return old(msg)
    end
    if _G.SlashCmdList then _G.SlashCmdList["TORPORSIM"] = UI.Slash end
    if type(UI.Commands) == "table" then
        UI.Commands[#UI.Commands + 1] = { "Windows & guides", { "arrow" }, "/tsim arrow scale 0.6-2.0|lock|unlock|show|hide|reset", "the direction arrow: size, lock its place, hide it", function(r) return M.ArrowCommand(r) end }
    end
end

return M
