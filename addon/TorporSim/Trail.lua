-- TorporSim: movement trail for the guild site's replayable map (TorporSync uploads it from SavedVariables only with consent "trail",
-- "Upload my trail", off by default; recording here does not depend on it).
-- TorporSimDB.chars["Name-Realm"].trail = { v = 1, chunks = { { m = uiMapID, s = unix start, i = instance name?, f = 1 if on a taxi, w = 1 world yards,
-- p = points, n = map or instance name, d = "dt,x,y[,mark];..." } }, events = TrailEvents.lua }; inside an instance m = instance id, w = 1, i = its name; x,y are 0-10000, dt seconds since the previous point (first = 0). Marks: d died, k boss
-- kill, l level-up, i in an instance whose position is unknown (x = y = 0; one a minute). Sampled every 3 s with one position read, a point
-- only after >= 0.4% of the map or 60 s of movement; nothing while dead. Caps: ~120k points per character, 60 KB per chunk.
-- Own code; the idea only is from other trail addons. Every client call under pcall.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local T = {}
ns.Trail = T

local STEP, MOVE, IDLE, SPLIT, MAXPTS, MAXLEN = 3, 40, 60, 1800, 120000, 60000

local cur, lastT, lastX, lastY -- the open chunk and its last point (runtime only)

local function now() return (_G.time or os.time)() end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b = pcall(f, ...); if ok then return a, b end end
local function enabled() return not (ns.Settings and ns.Settings.Get and ns.Settings.Get("trail") == false) end
local function key() return (pc(_G.UnitName, "player") or "?") .. "-" .. (pc(_G.GetRealmName) or "?") end

local function trail()
    _G.TorporSimDB = _G.TorporSimDB or {}
    local d = _G.TorporSimDB
    if type(d.chars) ~= "table" then d.chars = {} end
    local k = key()
    if type(d.chars[k]) ~= "table" then d.chars[k] = {} end
    local e = d.chars[k]
    if type(e.trail) ~= "table" or type(e.trail.chunks) ~= "table" then e.trail = { v = 1, chunks = {} } end
    return e.trail
end

-- In an instance (party/raid/pvp): map = the instance id (GetInstanceInfo's 8th return), w = true, x,y only from UnitPosition in the
-- instance's own yards (x2), never a zone or continent map position (the client can hand back the parent zone and project instance
-- coordinates onto it: the replay then jumped across the world). No position inside: nil x,y (an "i" point, the site shows the visit
-- at the entrance). Outside: the uiMapID position; a continent/world map (mapType <= 2, e.g. right after a loading screen) or no
-- position is dropped, never recorded as world yards.
local function instance()
    local ok, inside, ty = pcall(_G.IsInInstance or error)
    if not ok or not inside or ty == "none" then return nil end
    local ok2, name, _, _, _, _, _, _, id = pcall(_G.GetInstanceInfo or error)
    if ok2 and type(id) == "number" then return id, type(name) == "string" and name or nil end
end
local function read()
    local iid = instance()
    if iid then
        local ok, x, y, _, id = pcall(_G.UnitPosition or error, "player")
        if ok and id == iid and type(x) == "number" and type(y) == "number" and (x ~= 0 or y ~= 0) then return iid, math.floor(x * 2 + 0.5), math.floor(y * 2 + 0.5), true end
        return iid, nil, nil, true
    end
    local C = _G.C_Map
    local map = C and type(C.GetBestMapForUnit) == "function" and pc(C.GetBestMapForUnit, "player")
    if type(map) ~= "number" then return nil end
    local info = type(C.GetMapInfo) == "function" and pc(C.GetMapInfo, map)
    if type(info) == "table" and type(info.mapType) == "number" and info.mapType <= 2 then return nil end
    local pos = type(C.GetPlayerMapPosition) == "function" and pc(C.GetPlayerMapPosition, map, "player")
    if type(pos) ~= "table" or type(pos.GetXY) ~= "function" then return nil end
    local ok, x, y = pcall(pos.GetXY, pos)
    if not ok or type(x) ~= "number" or type(y) ~= "number" or (x == 0 and y == 0) then return nil end
    return map, math.max(0, math.min(10000, math.floor(x * 10000 + 0.5))), math.max(0, math.min(10000, math.floor(y * 10000 + 0.5)))
end
T.Where = read -- map, x, y, w (TrailEvents.lua)
T.Data = function() return trail() end
T.Enabled = function() return enabled() end

local function trim(tr)
    local total = 0
    for _, c in ipairs(tr.chunks) do total = total + (c.p or 0) end
    while total > MAXPTS and #tr.chunks > 1 do total = total - (table.remove(tr.chunks, 1).p or 0) end
end

local function open(map, t, w)
    local tr = trail()
    local inst = w and pc(_G.GetInstanceInfo) or nil -- i = instance name: only instance chunks
    cur = { m = map, s = t, w = w and 1 or nil, i = type(inst) == "string" and inst:sub(1, 60) or nil, p = 0, d = "" }
    local name = type(inst) == "string" and inst
    if not w then
        local C = _G.C_Map
        local info = C and pc(C.GetMapInfo, map)
        name = type(info) == "table" and type(info.name) == "string" and info.name or name
    end
    cur.n = type(name) == "string" and name:sub(1, 60) or nil
    tr.chunks[#tr.chunks + 1] = cur
    trim(tr)
    lastT, lastX, lastY = t, nil, nil
end

local function add(t, x, y, mark)
    if #cur.d >= MAXLEN then return end -- ponytail: a full chunk is only replaced on the next map change / 30 min; ~7000 points
    cur.d = cur.d .. (cur.p > 0 and ";" or "") .. string.format("%d,%d,%d", cur.p > 0 and math.max(0, t - lastT) or 0, x, y) .. (mark and ("," .. mark) or "")
    cur.p = cur.p + 1
    lastT, lastX, lastY = t, x, y
    if cur.p % 500 == 0 then trim(trail()) end
end

-- the chunk for this map, opened when none, another map, older than 30 min or full
local function chunk(map, t, w)
    if not cur or cur.m ~= map or (cur.w == 1) ~= (w == true) or t - cur.s >= SPLIT or #cur.d >= MAXLEN then open(map, t, w) end
    if pc(_G.UnitOnTaxi, "player") then cur.f = 1 end
end

function T.Sample(t)
    t = t or now()
    if not enabled() or pc(_G.UnitIsDeadOrGhost, "player") then return end
    local ok = pcall(function()
        local map, x, y, w = read()
        if not map then return end
        chunk(map, t, w)
        if not x then
            if cur.p == 0 or t - lastT >= IDLE then add(t, 0, 0, "i") end -- in an instance without a position: a point a minute, so the visit has a length
        elseif not lastX or math.max(math.abs(x - lastX), math.abs(y - lastY)) >= (w and 6 or MOVE)
            or (t - lastT >= IDLE and (x ~= lastX or y ~= lastY)) then
            add(t, x, y)
        end
    end)
    return ok
end

-- a marked point at the current position (0,0 when unknown): "d" died, "k" boss kill, "l" level-up
function T.Mark(mark, t)
    t = t or now()
    if not enabled() then return end
    pcall(function()
        local map, x, y, w = read()
        if not map then return end
        chunk(map, t, w)
        add(t, x or 0, y or 0, mark)
    end)
end

function T.Close() cur, lastT, lastX, lastY = nil, nil, nil, nil end

-- points today / total
function T.Counts(t)
    local day, today, total = (_G.date or os.date)("%Y%m%d", t or now()), 0, 0
    for _, c in ipairs(trail().chunks) do
        total = total + (c.p or 0)
        if (_G.date or os.date)("%Y%m%d", c.s or 0) == day then today = today + (c.p or 0) end
    end
    return today, total
end

function T.Command(arg)
    arg = (arg or ""):lower():match("^%s*(%a*)")
    if ns.Settings and ns.Settings.Set and (arg == "on" or arg == "off") then ns.Settings.Set("trail", arg == "on") end
    local today, total = T.Counts()
    print(string.format("TorporSim trail: %d points today, %d total; recording is %s (/tsim trail on|off)", today, total, enabled() and "on" or "off"))
end

local H = {
    PLAYER_DEAD = function() T.Mark("d") end,
    PLAYER_LEVEL_UP = function() T.Mark("l") end,
    ENCOUNTER_END = function(_, _, _, _, success) if success == 1 then T.Mark("k") end end,
    PLAYER_ENTERING_WORLD = function() T.Sample() end,
    PLAYER_LOGOUT = function() T.Close() end,
}
function T.OnEvent(event, ...) local h = H[event]; if h then pcall(h, ...) end end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for e in pairs(H) do pcall(f.RegisterEvent, f, e) end
        local acc = 0
        f:SetScript("OnEvent", function(_, e, ...) T.OnEvent(e, ...) end)
        f:SetScript("OnUpdate", function(_, dt)
            acc = acc + (tonumber(dt) or 0)
            if acc >= STEP then acc = 0; T.Sample() end
        end)
        T.frame = f
    end)
end
return T
