-- TorporSim: reputation helpers shared by the journal's battleground cards (Journal.lua), the Characters snapshot (Chars.lua) and
-- the Reputation page (Armory.lua). Reads the client through Compat.lua (Forever's C_Reputation); a test's own api table keeps the
-- classic names. Standing ids are the game's: 1 Hated .. 4 Neutral, 5 Friendly .. 8 Exalted. Item lists use the packs' 4 Friendly .. 7 Exalted.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local R = {}
ns.Rep = R

local function lc(s) return tostring(s or ""):lower() end
local function okv(ok, ...) if ok then return ... end end
local function call(f, ...) if type(f) ~= "function" then return nil end return okv(pcall(f, ...)) end
local function cp(name, api, classic, ...)
    local CP = ns.Compat
    if (api == nil or api == _G) and CP and CP[name] then return CP[name](...) end
    return call((api or _G)[classic], ...)
end

-- pack standing (4 Friendly .. 7 Exalted) -> label
R.STANDING = { [0] = "Any standing", [3] = "Neutral", [4] = "Friendly", [5] = "Honored", [6] = "Revered", [7] = "Exalted" }
-- game standing id -> label (the client's own FACTION_STANDING_LABELn first)
local GAME = { "Hated", "Hostile", "Unfriendly", "Neutral", "Friendly", "Honored", "Revered", "Exalted" }
function R.Label(st) st = tonumber(st) or 4; return _G["FACTION_STANDING_LABEL" .. st] or GAME[st] or ("standing " .. st) end
-- game standing id -> colour (red hostile, yellow neutral, green friendly and up, teal exalted)
local COL = { { 0.8, 0.13, 0.13 }, { 1, 0, 0 }, { 0.93, 0.4, 0.13 }, { 1, 1, 0 }, { 0, 0.6, 0.1 }, { 0, 0.7, 0.3 }, { 0, 0.75, 0.55 }, { 0, 0.8, 0.8 } }
function R.Color(st) local c = COL[tonumber(st) or 4] or COL[4]; return { c[1], c[2], c[3], hex = string.format("%02X%02X%02X", c[1] * 255, c[2] * 255, c[3] * 255) } end

-- every faction row of the reputation list: { name, st, label, cur, max (within the standing), head (the header above it), id }.
-- Collapsed headers hide their factions from the client's list: those are simply absent.
function R.All(api)
    api = api or _G
    local n = tonumber((cp("NumFactions", api, "GetNumFactions"))) or 0
    local out, head = {}, nil
    for i = 1, math.min(n, 300) do
        local name, _, st, lo, hi, val, _, _, isHeader, _, hasRep, _, isChild, id = cp("FactionInfo", api, "GetFactionInfo", i)
        if name then
            if isHeader and not isChild then head = name end
            if not isHeader or hasRep then
                st = tonumber(st) or 4
                out[#out + 1] = { name = name, st = st, label = R.Label(st), cur = (tonumber(val) or 0) - (tonumber(lo) or 0),
                    max = (tonumber(hi) or 0) - (tonumber(lo) or 0), head = head, id = tonumber(id) }
            end
        end
    end
    return out
end

-- your standing with one faction (by name, any case) -> the R.All row or nil
function R.Standing(name, api)
    for _, f in ipairs(R.All(api)) do if lc(f.name) == lc(name) then return f end end
end

-- reward items grouped by the standing they need: { { st (4..7), label, met, items } } in standing order.
-- rep: your R.Standing row (nil = not met); st 0 (no standing needed) is always met. item.st is the pack's 4 Friendly .. 7 Exalted (the game's id is one higher).
function R.Group(items, rep)
    local by, groups = {}, {}
    for _, it in ipairs(items or {}) do
        local st = tonumber(it.st) or 4
        if not by[st] then
            by[st] = { st = st, label = R.STANDING[st] or ("standing " .. st), met = st <= 0 or (rep and rep.st and rep.st >= st + 1) or false, items = {} }
            groups[#groups + 1] = by[st]
        end
        table.insert(by[st].items, it)
    end
    table.sort(groups, function(a, b) return a.st < b.st end)
    return groups
end

return R
