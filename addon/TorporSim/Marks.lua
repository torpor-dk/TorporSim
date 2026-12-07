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
M.arrowOn = false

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
    f:EnableMouse(true)
    f:SetScript("OnEnter", function(self)
        local G = _G.GameTooltip
        if G and self.tip then pc(G.SetOwner, G, self, "ANCHOR_RIGHT"); pc(G.SetText, G, self.tip); pc(G.Show, G) end
    end)
    f:SetScript("OnLeave", function() local G = _G.GameTooltip; if G then pc(G.Hide, G) end end)
    return f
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
        if show and p.east then
            local ox, oy, inside = M.MinimapXY(p.east, p.south, yards, radius, rot)
            if inside then f:ClearAllPoints(); f:SetPoint("CENTER", mm, "CENTER", ox, oy); f:Show() else f:Hide() end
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
        local x, y = posOn(p, cur)
        if x and w > 0 then f:ClearAllPoints(); f:SetPoint("CENTER", canvas, "TOPLEFT", x / 100 * w, -y / 100 * h); f:Show() else f:Hide() end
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

---- arrow (not with TomTom: its own arrow follows the TomTom waypoint)
local arrow
local function arrowFrame()
    if arrow then return arrow end
    if not _G.CreateFrame then return nil end
    local f = _G.CreateFrame("Frame", nil, _G.UIParent)
    f:SetSize(48, 64); f:SetPoint("TOP", _G.UIParent, "TOP", 0, -150); f:SetFrameStrata("MEDIUM")
    f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f.tex = f:CreateTexture(nil, "ARTWORK"); f.tex:SetSize(36, 36); f.tex:SetPoint("TOP", 0, 0)
    f.tex:SetTexture("Interface\\Minimap\\ROTATING-MINIMAPARROW")
    f.txt = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); f.txt:SetPoint("TOP", f.tex, "BOTTOM", 0, -2)
    f:Hide()
    arrow = f
    return f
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

local function placeArrow()
    local f = arrowFrame()
    if not f then return end
    local p = M.points[M.target or 0]
    local fc = facing()
    if M.tomtom or inInstance() or not p then f:Hide(); return end
    if not p.east and p.wi and M.playerInst and p.wi ~= M.playerInst then -- another continent: no distance, say so
        f.tex:Hide(); f.txt:SetText(string.format(L["On %s - travel first"], continentOf(p))); f:Show()
        return
    end
    if not (p.east and fc) then f:Hide(); return end
    f.tex:Show()
    pc(f.tex.SetRotation, f.tex, M.ArrowRot(p.east, p.south, fc))
    f.txt:SetText(string.format(L["%d yd"], math.floor(M.Dist(p.east, p.south) + 0.5)))
    f:Show()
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
    if arrow then arrow:Hide() end
    stopDriver()
    if had and not quiet then say(L["Marks cleared."]) end
end

-- mark points ({ zone, x, y, label }); keep = add to the existing marks (shift-click), else replace them.
-- -> number of points marked
function M.Set(points, keep)
    if not keep then M.Clear(true) end
    local n = 0
    for _, q in ipairs(points or {}) do
        local x, y = tonumber(q.x), tonumber(q.y)
        local map = type(q.zone) == "string" and mapOf(q.zone)
        if x and y and map and #M.points < 24 then
            local p = { zone = q.zone, x = x, y = y, label = q.label, map = map }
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
    if g and type(T) == "table" and type(T.AddWaypoint) == "function" then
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

return M
