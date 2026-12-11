-- TorporSim: guild map positions. Opt-in (consent key "position"): my position goes to guildmates over Comm kind "P", theirs come back
-- and are drawn on the world map (WorldMapFrame, and OpenMap's stitched map when OpenMapAPI is there). A syncer client keeps
-- TorporSimDB.guildPos for TorporSync to upload to the site.
-- Body "1;<unix ts>;<m|w>;<uiMapID or instanceID>;<x>;<y>;<zone <= 40>": m = map mode x,y 0-10000; w = world mode (inside dungeons),
-- UnitPosition yards*2 (first return first, like Trail.lua). Source priority: addon (their own TorporSim) > group > roster (zone only).
-- Comm.Pump holds every frame while I am in an instance, so a dungeon position leaves only after I step out (receivers then drop it as old).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local P = {}
ns.Positions = P

P.MAX_ZONE, P.TTL, P.FUTURE, P.DB_TTL = 40, 300, 300, 86400
P.MIN_GAP, P.EVERY, P.HEARTBEAT = 15, 30, 120
P.MOVE_MAP, P.MOVE_WORLD = 100, 20       -- 1% of the map / 10 yards (in 0.5 yard steps)
P.PRIO = { roster = 1, group = 2, addon = 3 }
P.pos = {}                                -- key -> { who, t, src, mode, m, x, y, zone, lv, class }
P.show = true
P.DOT, P.ME = "Interface\\AddOns\\TorporSim\\Media\\map_guildmate.tga", "Interface\\AddOns\\TorporSim\\Media\\map_me.tga"

local function wall() return (_G.time or os.time)() end
local function pc(f, ...) if type(f) ~= "function" then return end; local r = { pcall(f, ...) }; if r[1] then return r[2], r[3], r[4], r[5] end end
-- one name form, "First Surname" (ns.FullName in Export.lua): the site's character key. Cutting at the "-" (as before) gave "Maltahl"
-- for UnitName("player") ("Maltahl", "Furyvein"), which the site never matched, and a second entry for the roster's "Maltahl Furyvein".
local function full(n) return (ns.FullName and ns.FullName(n)) or tostring(n or "") end
local function key(n) return full(n):lower() end
local function unitName(unit) return ns.UnitFullName and ns.UnitFullName(unit) or pc(_G.UnitName, unit) end
local function clean(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("[|;%z\1-\31\127]", ""):gsub("[\128-\255]", "?")) end

---------------------------------------------------------------- mine
local function zoneName() return tostring(pc(_G.GetRealZoneText) or pc(_G.GetZoneText) or ""):gsub("[|;%z\1-\31\127]", ""):sub(1, P.MAX_ZONE) end

-- -> mode, map, x, y | nil
function P.Read()
    local C = _G.C_Map
    local map = C and pc(C.GetBestMapForUnit, "player")
    if type(map) == "number" and type(C.GetPlayerMapPosition) == "function" then
        local pos = pc(C.GetPlayerMapPosition, map, "player")
        if type(pos) == "table" and type(pos.GetXY) == "function" then
            local ok, x, y = pcall(pos.GetXY, pos)
            if ok and type(x) == "number" and type(y) == "number" and not (x == 0 and y == 0) then
                return "m", map, math.max(0, math.min(10000, math.floor(x * 10000 + 0.5))), math.max(0, math.min(10000, math.floor(y * 10000 + 0.5)))
            end
        end
    end
    local ok, x, y, _, id = pcall(_G.UnitPosition or error, "player")
    if ok and type(x) == "number" and type(y) == "number" and type(id) == "number" then
        return "w", id, math.floor(x * 2 + 0.5), math.floor(y * 2 + 0.5)
    end
end

function P.Encode(mode, map, x, y, zone, ts)
    if (mode ~= "m" and mode ~= "w") or type(map) ~= "number" or type(x) ~= "number" or type(y) ~= "number" then return nil end
    if mode == "m" and (x < 0 or x > 10000 or y < 0 or y > 10000) then return nil end
    return string.format("1;%d;%s;%d;%d;%d;%s", ts or wall(), mode, map, x, y, (clean(zone):sub(1, P.MAX_ZONE)))
end

-- -> { t, mode, m, x, y, zone } | nil, reason. Strict: any deviation drops the position.
function P.Parse(body, now)
    if type(body) ~= "string" or #body > 100 then return nil, "size" end
    local ts, mode, m, x, y, zone = body:match("^1;(%d+);([mw]);(%d+);(%-?%d+);(%-?%d+);(.*)$")
    if not ts or #ts > 11 or #m > 6 or #x > 7 or #y > 7 then return nil, "format" end
    ts, m, x, y, now = tonumber(ts), tonumber(m), tonumber(x), tonumber(y), now or wall()
    if #zone > P.MAX_ZONE or zone:find("[%z\1-\31\127|;]") then return nil, "zone" end
    if mode == "m" and (x < 0 or x > 10000 or y < 0 or y > 10000) then return nil, "range" end
    if mode == "w" and (math.abs(x) > 2000000 or math.abs(y) > 2000000) then return nil, "range" end
    if ts > now + P.FUTURE then return nil, "future" end
    if now - ts > P.TTL then return nil, "old" end
    return { t = ts, mode = mode, m = m, x = x, y = y, zone = zone }
end

---------------------------------------------------------------- store
local function persist(e)
    pcall(function()
        if not (ns.Comm and ns.Comm.SyncerFlag and ns.Comm.SyncerFlag()) then return end
        if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
        local db = _G.TorporSimDB.guildPos
        if type(db) ~= "table" then db = {}; _G.TorporSimDB.guildPos = db end
        local now = wall()
        for k, v in pairs(db) do if type(v) ~= "table" or now - (tonumber(v.t) or 0) > P.DB_TTL then db[k] = nil end end
        db[e.who] = { t = e.t, src = e.src, mode = e.mode, m = e.m, x = e.x, y = e.y, zone = e.zone, lv = e.lv, class = e.class }
    end)
end

-- latest wins within a source; a better source always wins; a worse one only once the better is stale
function P.Store(who, e)
    local k = key(who)
    if k == "" then return false end
    e.who = full(who)
    local old, now = P.pos[k], wall()
    if old then
        local fresh = now - old.t <= P.TTL
        if fresh and P.PRIO[old.src] > P.PRIO[e.src] then return false end
        if old.src == e.src and e.t < old.t then return false end
        e.lv, e.class = e.lv or old.lv, e.class or old.class
    end
    P.pos[k] = e
    persist(e)
    P.Refresh()
    return true
end

function P.OnPos(sender, body)
    local e, why = P.Parse(body)
    if not e then return false, why end
    e.src = "addon"
    local k = key(sender)
    local old = P.pos[k]
    if old and old.t == e.t and old.src == "addon" then return false, "dup" end
    return P.Store(sender, e)
end
if ns.Codec and ns.Codec.MAX_CHUNKS then ns.Codec.MAX_CHUNKS.P = 1 end
if ns.Comm then ns.Comm.Register("P", P.OnPos, "position") end

---------------------------------------------------------------- sending (every EVERY s, at least MIN_GAP apart, only when moved or HEARTBEAT passed)
local last                                -- { t (clock), mode, m, x, y }
local function moved(a, mode, m, x, y)
    if not a or a.mode ~= mode or a.m ~= m then return true end
    return math.max(math.abs(a.x - x), math.abs(a.y - y)) >= (mode == "m" and P.MOVE_MAP or P.MOVE_WORLD)
end
function P.Tick(clock)
    clock = clock or (ns.Comm and ns.Comm.Now() or 0)
    if not (ns.Consent and ns.Consent.Get("position") and ns.Comm) then return false, "consent" end
    if last and clock - last.t < P.MIN_GAP then return false, "gap" end
    local mode, m, x, y = P.Read()
    if not mode then return false, "no position" end
    if last and not moved(last, mode, m, x, y) and clock - last.t < P.HEARTBEAT then return false, "still" end
    local zone = zoneName()
    local body = P.Encode(mode, m, x, y, zone)
    if not body then return false, "body" end
    local mid, why = ns.Comm.Send("P", body)
    if not mid then return false, why end
    last = { t = clock, mode = mode, m = m, x = x, y = y }
    local me = unitName("player")
    if me then
        local lv, cls = pc(_G.UnitLevel, "player"), select(2, pc(_G.UnitClass, "player"))
        P.Store(me, { t = wall(), src = "addon", mode = mode, m = m, x = x, y = y, zone = zone, lv = tonumber(lv), class = type(cls) == "string" and cls or nil })
    end
    return true
end
function P.ResetSend() last = nil end

---------------------------------------------------------------- detected: roster (zone only) and group
function P.ScanRoster()
    local num, info = _G.GetNumGuildMembers, _G.GetGuildRosterInfo
    local n = pc(num)
    if type(info) ~= "function" or type(n) ~= "number" then return 0 end
    local me, cnt = key(unitName("player")), 0
    for i = 1, math.min(n, 1000) do
        local ok, name, _, _, lv, _, zone, _, _, online, _, cls = pcall(info, i)
        if ok and type(name) == "string" and online and key(name) ~= me and type(zone) == "string" and zone ~= "" then
            if P.Store(name, { t = wall(), src = "roster", zone = clean(zone):sub(1, P.MAX_ZONE), lv = tonumber(lv), class = type(cls) == "string" and cls or nil }) then cnt = cnt + 1 end
        end
    end
    return cnt
end

function P.ScanGroup()
    local C = _G.C_Map
    if not C or type(C.GetPlayerMapPosition) ~= "function" then return 0 end
    local raid = pc(_G.IsInRaid)
    local n = tonumber(pc(_G.GetNumGroupMembers)) or 0
    if n <= 1 then return 0 end
    local map = pc(C.GetBestMapForUnit, "player")
    if type(map) ~= "number" then return 0 end
    local info = pc(C.GetMapInfo, map)
    local zone = type(info) == "table" and type(info.name) == "string" and clean(info.name):sub(1, P.MAX_ZONE) or ""
    local cnt = 0
    for i = 1, (raid and math.min(n, 40) or math.min(n - 1, 4)) do
        local unit = (raid and "raid" or "party") .. i
        local name = unitName(unit)
        if type(name) == "string" and ns.Comm and ns.Comm.InGuild(name) then
            local pos = pc(C.GetPlayerMapPosition, map, unit)
            local ok, x, y = false
            if type(pos) == "table" and type(pos.GetXY) == "function" then ok, x, y = pcall(pos.GetXY, pos) end
            if ok and type(x) == "number" and type(y) == "number" and not (x == 0 and y == 0) then
                local cls = select(2, pc(_G.UnitClass, unit))
                if P.Store(name, { t = wall(), src = "group", mode = "m", m = map, zone = zone, lv = tonumber(pc(_G.UnitLevel, unit)),
                    class = type(cls) == "string" and cls or nil, x = math.floor(x * 10000 + 0.5), y = math.floor(y * 10000 + 0.5) }) then cnt = cnt + 1 end
            end
        end
    end
    return cnt
end

---------------------------------------------------------------- what to draw
local function colour(cls)
    local t = _G.RAID_CLASS_COLORS and cls and _G.RAID_CLASS_COLORS[cls]
    if type(t) == "table" and t.r then return t.r, t.g, t.b end
    return 0.94, 0.72, 0.22
end

-- vec -> x, y
local function xy(v) if type(v) == "table" and type(v.GetXY) == "function" then local ok, a, b = pcall(v.GetXY, v); if ok then return a, b end end end
local function vec(x, y) return _G.CreateVector2D and pc(_G.CreateVector2D, x, y) end

-- Dungeon map world bounds, learned on the client (the site has no such data): TorporSimDB.mapBounds[uiMapID] = { inst, xMin, xMax, yMin, yMax,
-- x0, y0, x1, y1 } in UnitPosition yards (first return = x); x0,y0 is the map's (0,0) corner, x1,y1 its (1,1) corner. Account-wide.
local function learn(map)
    local C = _G.C_Map
    if type(map) ~= "number" or not C or not _G.CreateVector2D then return false end
    local i0, a = pc(C.GetWorldPosFromMapPos, map, vec(0, 0))
    local i1, b = pc(C.GetWorldPosFromMapPos, map, vec(1, 1))
    local x0, y0 = xy(a); local x1, y1 = xy(b)
    if type(i0) ~= "number" or i0 ~= i1 or not (x0 and y0 and x1 and y1) or (x0 == x1) or (y0 == y1) then return false end
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local db = _G.TorporSimDB
    if type(db.mapBounds) ~= "table" then db.mapBounds = {} end
    db.mapBounds[map] = { inst = i0, xMin = math.min(x0, x1), xMax = math.max(x0, x1), yMin = math.min(y0, y1), yMax = math.max(y0, y1),
        x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
    return true
end
function P.LearnBounds()
    local C = _G.C_Map
    local map = C and pc(C.GetBestMapForUnit, "player")
    if type(map) ~= "number" then return 0 end
    local n = learn(map) and 1 or 0
    local g = type(C.GetMapGroupID) == "function" and pc(C.GetMapGroupID, map)
    local mem = g and type(C.GetMapGroupMembersInfo) == "function" and pc(C.GetMapGroupMembersInfo, g)
    for i, f in ipairs(type(mem) == "table" and mem or {}) do
        if i > 20 then break end
        if type(f) == "table" and f.mapID ~= map and learn(f.mapID) then n = n + 1 end
    end
    return n
end

-- Where e sits on the shown map (0..1) or nil. World-mode (dungeon) points convert to the shown map when it is that dungeon's map.
function P.Place(e, shown)
    if e.x == nil then return nil end
    if e.mode == "m" then
        if e.m == shown then return e.x / 10000, e.y / 10000 end
    elseif e.mode == "w" and _G.C_Map then
        local v = vec(e.x / 2, e.y / 2)
        local x, y = xy(v and type(_G.C_Map.GetMapPosFromWorldPos) == "function" and pc(_G.C_Map.GetMapPosFromWorldPos, e.m, v, shown))
        if x and x >= 0 and x <= 1 and y >= 0 and y <= 1 and not (x == 0 and y == 0) then return x, y end
        local b = type(_G.TorporSimDB) == "table" and type(_G.TorporSimDB.mapBounds) == "table" and _G.TorporSimDB.mapBounds[shown]
        if not x and b and b.inst == e.m then -- learned bounds
            x, y = (e.x / 2 - b.x0) / (b.x1 - b.x0), (e.y / 2 - b.y0) / (b.y1 - b.y0)
            if x >= 0 and x <= 1 and y >= 0 and y <= 1 then return x, y end
        end
    end
end

-- OpenMap's stitched map covers many zones at once: map-mode points go map -> world yards -> its canvas
local function stitched()
    local A = _G.OpenMapAPI
    return type(A) == "table" and type(A.CanvasFromWorldPos) == "function" and pc(A.IsStitched) == true and A or nil
end
function P.PlaceStitched(e, A)
    if e.x == nil or e.mode ~= "m" or not (_G.C_Map and _G.C_Map.GetWorldPosFromMapPos) then return end
    local v = vec(e.x / 10000, e.y / 10000)
    local cont, w = pc(_G.C_Map.GetWorldPosFromMapPos, e.m, v)
    local wx, wy = xy(w)
    if type(cont) ~= "number" or not wx then return end
    local cx, cy = pc(A.CanvasFromWorldPos, cont, wx, wy)
    if type(cx) == "number" and type(cy) == "number" then return cx, cy end
end

-- -> pins { { who, x, y, e } }, roster { names in the shown zone }, zoneName
function P.Visible(shown, now)
    now = now or wall()
    local pins, names, zone = {}, {}, nil
    local info = pc(_G.C_Map and _G.C_Map.GetMapInfo, shown)
    zone = type(info) == "table" and info.name or nil
    local A = stitched()
    local keys = {}
    local me = key(unitName("player"))
    for k in pairs(P.pos) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do
        local e = P.pos[k]
        local age = now - e.t
        if age > P.TTL * 2 and e.src == "roster" or age > P.TTL and e.src ~= "roster" then P.pos[k] = nil
        elseif e.x ~= nil and age <= P.TTL then
            local x, y
            if A then x, y = P.PlaceStitched(e, A) end
            if not x then x, y = P.Place(e, shown) end
            -- Blizzard draws the player on its own map; only OpenMap's stitched map needs our map_me arrow
            if x and (k ~= me or A) then pins[#pins + 1] = { who = e.who, x = x, y = y, e = e, me = k == me or nil } end
        elseif e.src == "roster" and zone and e.zone == zone then names[#names + 1] = e.who end
    end
    return pins, names, zone
end

---------------------------------------------------------------- the map
local pool, used, label = {}, 0, nil
local function canvas()
    local W = _G.WorldMapFrame
    if not W then return end
    local sc = W.ScrollContainer
    return (sc and sc.Child) or (type(W.GetCanvas) == "function" and pc(W.GetCanvas, W)) or nil, W
end

function P.Refresh()
    if not P.drawn then return end
    pcall(P.Draw)
end

function P.Draw()
    local cv, W = canvas()
    if not cv or not _G.CreateFrame then return end
    for i = 1, used do pool[i]:Hide() end
    used = 0
    if label then label:SetText("") end
    if not P.show or not W:IsShown() then return end
    local shown = pc(W.GetMapID, W)
    if type(shown) ~= "number" then return end
    local pins, names, zone = P.Visible(shown)
    local w, h = cv:GetWidth(), cv:GetHeight()
    for _, p in ipairs(pins) do
        used = used + 1
        local f = pool[used]
        if not f then
            f = _G.CreateFrame("Frame", nil, cv)
            f:SetSize(14, 14); f:SetFrameLevel((cv:GetFrameLevel() or 0) + 40)
            f.t = f:CreateTexture(nil, "OVERLAY"); f.t:SetAllPoints()
            f:EnableMouse(true)
            f:SetScript("OnEnter", function(self)
                if _G.GameTooltip then
                    _G.GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                    _G.GameTooltip:SetText(self.who or "")
                    if self.zone and self.zone ~= "" then _G.GameTooltip:AddLine(self.zone, 1, 1, 1) end
                    _G.GameTooltip:Show()
                end
            end)
            f:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
            pool[used] = f
        end
        f.who, f.zone = p.who .. (p.e.lv and (" " .. p.e.lv) or ""), p.e.zone
        if p.me then f.t:SetTexture(P.ME); f.t:SetVertexColor(1, 1, 1) else f.t:SetTexture(P.DOT); f.t:SetVertexColor(colour(p.e.class)) end
        f:ClearAllPoints()
        f:SetPoint("CENTER", cv, "TOPLEFT", p.x * w, -p.y * h)
        f:Show()
    end
    if #names > 0 then
        if not label then
            label = W:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            label:SetPoint("BOTTOMLEFT", W, "BOTTOMLEFT", 14, 8)
            label:SetJustifyH("LEFT")
        end
        local list = table.concat(names, ", ", 1, math.min(#names, 8)) .. (#names > 8 and (" +" .. (#names - 8)) or "")
        label:SetText("In " .. tostring(zone) .. ": " .. list)
    end
end

function P.ToggleMap()
    P.show = not P.show
    if type(_G.TorporSimDB) == "table" then _G.TorporSimDB.guildMapOff = (not P.show) or nil end
    P.Refresh()
    pcall(print, "|cffF0B938TorporSim:|r guild map " .. (P.show and "on" or "off"))
end
function P.Slash(arg) if tostring(arg or ""):lower():match("^guildmap") then P.ToggleMap(); return true end end

local function hookMap()
    local W = _G.WorldMapFrame
    if not W or P.drawn then return end
    P.drawn = true
    if type(_G.TorporSimDB) == "table" and _G.TorporSimDB.guildMapOff then P.show = false end
    pcall(W.HookScript, W, "OnShow", P.Refresh)
    if type(_G.hooksecurefunc) == "function" then pcall(_G.hooksecurefunc, W, "OnMapChanged", P.Refresh) end
    pcall(P.Draw)
end

---------------------------------------------------------------- timers
function P.Loop()
    pcall(P.Tick)
    if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(P.EVERY, P.Loop) end
end
function P.DetectLoop()
    if pc(_G.IsInInstance) then pcall(P.LearnBounds) end
    pcall(hookMap); pcall(P.ScanRoster); pcall(P.ScanGroup)
    if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(60, P.DetectLoop) end
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        pcall(f.RegisterEvent, f, "PLAYER_ENTERING_WORLD")
        pcall(f.RegisterEvent, f, "ZONE_CHANGED_NEW_AREA")
        f:SetScript("OnEvent", function()
            pcall(P.LearnBounds)
            if P.started then return end
            P.started = true
            pcall(hookMap)
            if _G.C_Timer and _G.C_Timer.After then
                _G.C_Timer.After(20 + math.random(0, 10), P.Loop)
                _G.C_Timer.After(15, P.DetectLoop)
            end
        end)
        P.frame = f
    end)
end
return P
