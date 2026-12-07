-- TorporSim: the question channel of /john. The game cannot flush its chat log, but Screenshot() writes Screenshots/WoWScrnShot_*.jpg at
-- once. So a question is drawn as a strip of big black/white cells across the top of the screen for two frames, Screenshot() is called, and
-- TorporSync (torporsync/src/strip.rs) decodes the file and deletes it. Format: docs/plans/2026-12-07-sync-protocol.md section 6.
--   grid    = COLS columns; row 0 and the last row are white (quiet zone); column 0 and COLS-1 are white.
--   finder  = every content row starts with cells B W B (cols 1..3) and ends with B W B (cols COLS-4..COLS-2).
--   data    = cols 4..COLS-5 (152 bits = 19 bytes per row), MSB first, black = 1, rows read top to bottom, zero padded.
--   bytes   = VERSION(1) LEN(2, big endian) CRC32(4, big endian, of the payload) PAYLOAD.
-- Cell size = floor(physical screen width / COLS) pixels, so JPEG 8x8 blocks stay clean. Nothing protected is touched; every client call is under pcall.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local S = {}
ns.Strip = S

S.COLS, S.VERSION, S.FIN, S.MAX_PAYLOAD = 160, 1, 3, 2000
S.BPR = math.floor((S.COLS - 2 * (S.FIN + 1)) / 8) -- (160 - 8) / 8 = 19 bytes per row
S.SHOW_FRAMES, S.GUARD = 2, 1

local function u32(n) return string.char(math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256) end

-- payload -> matrix: rows of 0/1 (1 = black), COLS wide
function S.Matrix(payload)
    payload = tostring(payload or "")
    local crc = ns.crc32 and ns.crc32(payload)
    assert(crc, "Import.lua (crc32) must load before Strip.lua")
    assert(#payload <= 65535, "payload too long")
    local bytes = string.char(S.VERSION, math.floor(#payload / 256), #payload % 256) .. u32(crc) .. payload
    local rows = {}
    local function newRow()
        local r = {}
        for c = 1, S.COLS do r[c] = 0 end
        return r
    end
    rows[1] = newRow()
    local n = math.ceil(#bytes / S.BPR)
    for i = 0, n - 1 do
        local r = newRow()
        r[2], r[4], r[S.COLS - 3], r[S.COLS - 1] = 1, 1, 1, 1 -- finders B W B at 0-based cols 1..3 and COLS-4..COLS-2
        for k = 0, S.BPR * 8 - 1 do
            local byte = bytes:byte(i * S.BPR + math.floor(k / 8) + 1)
            if byte and math.floor(byte / 2 ^ (7 - k % 8)) % 2 == 1 then r[S.FIN + 2 + k] = 1 end
        end
        rows[#rows + 1] = r
    end
    rows[#rows + 1] = newRow()
    return rows
end

-- black horizontal runs {row, col, len} (0-based) for drawing: one texture per run
function S.Runs(m)
    local out = {}
    for y, r in ipairs(m) do
        local x = 1
        while x <= #r do
            if r[x] == 1 then
                local e = x
                while r[e + 1] == 1 do e = e + 1 end
                out[#out + 1] = { y - 1, x - 1, e - x + 1 }
                x = e + 1
            else x = x + 1 end
        end
    end
    return out
end

---------------------------------------------------------------- screen geometry
local function call(name, ...)
    local f = _G[name]
    if type(f) ~= "function" then return nil end
    local r = { pcall(f, ...) }
    if not r[1] then return nil end
    return unpack(r, 2)
end

local function physical()
    local w, h = call("GetPhysicalScreenSize")
    if tonumber(w) and tonumber(h) and w > 0 and h > 0 then return w, h end
    local sw, sh, sc = call("GetScreenWidth"), call("GetScreenHeight"), _G.UIParent and call("GetEffectiveScale") or 1
    if tonumber(sw) and tonumber(sh) then return sw * (sc or 1), sh * (sc or 1) end
    return 1280, 720
end

-- cell size in whole screen pixels
function S.CellPx()
    local w = physical()
    return math.max(4, math.floor(w / S.COLS))
end

-- payload bytes that fit in at most half the screen height, capped at MAX_PAYLOAD
function S.Capacity()
    local _, h = physical()
    local rows = math.floor(h * 0.5 / S.CellPx()) - 2
    return math.max(0, math.min(S.MAX_PAYLOAD, rows * S.BPR - 7))
end

---------------------------------------------------------------- capture
local queue, busy, token = {}, false, 0
local cur, saved = nil, {}
local frame, blackPool, white
local suppressUntil = 0
local filterInstalled

local function nowS() return (_G.GetTime or os.time)() end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end

local function successPattern()
    local fmt = _G.SCREENSHOT_SUCCESS
    if type(fmt) ~= "string" then return nil end
    return "^" .. fmt:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"):gsub("%%%%s", ".+") .. "$"
end
local function sysFilter(_, _, msg)
    if nowS() > suppressUntil or type(msg) ~= "string" then return false end
    local p = successPattern()
    if p and msg:find(p) then suppressUntil = 0; return true end -- swallow only our own capture's message, once
    return false
end
local function installFilter()
    if filterInstalled then return end
    local add = _G.ChatFrame_AddMessageEventFilter
    if type(add) ~= "function" then return end
    filterInstalled = true
    pcall(add, "CHAT_MSG_SYSTEM", sysFilter)
end

local function setCVar(name, v)
    local get, set = _G.GetCVar, _G.SetCVar
    if type(get) ~= "function" or type(set) ~= "function" then return end
    local ok, old = pcall(get, name)
    if not ok or old == nil then return end
    saved[#saved + 1] = { name, old }
    pcall(set, name, v)
end
local function restoreCVars()
    for i = #saved, 1, -1 do pcall(_G.SetCVar, saved[i][1], saved[i][2]); saved[i] = nil end
end

local function draw(m, px)
    local CF = _G.CreateFrame
    if type(CF) ~= "function" or not _G.UIParent then return false end
    if not frame then
        frame = CF("Frame", nil, _G.UIParent)
        frame:SetFrameStrata("TOOLTIP"); frame:SetFrameLevel(100)
        frame:SetPoint("TOPLEFT", _G.UIParent, "TOPLEFT", 0, 0)
        white = frame:CreateTexture(nil, "BACKGROUND"); white:SetColorTexture(1, 1, 1, 1); white:SetAllPoints(frame)
        blackPool = {}
        frame:SetScript("OnUpdate", function() S.OnUpdate() end)
    end
    local _, ph = physical()
    local okS, es = pcall(frame.GetEffectiveScale, frame)
    es = okS and tonumber(es) or 1
    local unit = px / ((ph / 768) * es) -- UI units of one cell
    frame:SetSize(unit * S.COLS, unit * #m)
    local runs = S.Runs(m)
    for i, r in ipairs(runs) do
        local t = blackPool[i]
        if not t then
            t = frame:CreateTexture(nil, "ARTWORK"); t:SetColorTexture(0, 0, 0, 1)
            pcall(t.SetSnapToPixelGrid, t, true); pcall(t.SetTexelSnappingBias, t, 0)
            blackPool[i] = t
        end
        t:ClearAllPoints(); t:SetPoint("TOPLEFT", frame, "TOPLEFT", r[2] * unit, -r[1] * unit); t:SetSize(r[3] * unit, unit); t:Show()
    end
    for i = #runs + 1, #blackPool do blackPool[i]:Hide() end
    frame.shown = true
    frame:Show()
    return true
end

local function finish()
    token = token + 1
    cur = nil
    if frame then pcall(frame.Hide, frame) end
    busy = false
    S.frames = nil
    if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(0.5, S.Pump) else S.Pump() end
end
S.Finish = finish

-- screenshot CVars for the strip, set once while nothing is being captured (PLAYER_LOGIN) and restored at PLAYER_LOGOUT
local prepared = false
function S.Prepare()
    if prepared then return end
    prepared = true
    setCVar("screenshotQuality", "10")
    setCVar("screenshotFormat", "png") -- only when the client has this CVar (GetCVar gave a value)
end
function S.Restore() restoreCVars(); prepared = false end

-- the capture of the first queued payload
local function start(payload)
    local okM, m = pcall(S.Matrix, payload) -- before any CVar is touched: an error here must leave nothing to restore
    if not okM then busy = false; return false end
    installFilter()
    suppressUntil = nowS() + 2
    -- no CVar is touched here: changing screenshot CVars right around Screenshot() hung the GPU on D3D12 (vkd3d, owner's PC,
    -- gx.log "GPU Hung" 3 s after each question). They are set once at login (S.Prepare) and put back at logout.
    if not draw(m, S.CellPx()) then busy = false; return false end
    S.frames, cur = 0, payload
    token = token + 1
    local mine = token
    if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(S.GUARD + 0.5, function() if busy and token == mine then finish() end end) end
    return true
end

-- two frames shown, then Screenshot(); the strip hides on SCREENSHOT_SUCCEEDED/FAILED (or the guard timer)
function S.OnUpdate()
    if not S.frames then return end
    S.frames = S.frames + 1
    if S.frames == S.SHOW_FRAMES then
        S.frames = S.SHOW_FRAMES + 1
        local ok = pcall(_G.Screenshot)
        S.shots = (S.shots or 0) + 1
        if not ok then finish() return end
        token = token + 1
        local mine = token
        if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(S.GUARD, function() if busy and token == mine then finish() end end) end
    end
end

function S.Pump()
    if busy or #queue == 0 or inCombat() then return end
    busy = true
    local payload = table.remove(queue, 1)
    if not start(payload) then S.Pump() end
end

-- queue one payload; it is drawn out of combat (queued until PLAYER_REGEN_ENABLED)
function S.Send(payload)
    queue[#queue + 1] = payload
    S.Pump()
end
function S.Busy() return busy end
function S.Queued() return #queue end

function S.OnEvent(e)
    if e == "PLAYER_LOGIN" then S.Prepare()
    elseif e == "PLAYER_LOGOUT" then S.Restore()
    elseif e == "PLAYER_REGEN_ENABLED" then S.Pump()
    elseif (e == "SCREENSHOT_SUCCEEDED" or e == "SCREENSHOT_FAILED") and busy and cur and S.frames and S.frames > S.SHOW_FRAMES then finish() end
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_LOGOUT", "PLAYER_REGEN_ENABLED", "SCREENSHOT_SUCCEEDED", "SCREENSHOT_FAILED" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", (ns.Guard or function(_, fn) return fn end)("Strip.OnEvent", function(_, e) S.OnEvent(e) end))
        S.events = f
    end)
end

return S
