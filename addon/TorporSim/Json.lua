-- TorporSim: minimal JSON encoder (no decoder needed in game).
-- Keys are written sorted so the output is stable. An empty table is an array.
-- Non-ASCII is written as \uXXXX (UTF-8 decoded, surrogate pairs for > U+FFFF),
-- so the paste survives any clipboard or code page.
local _, ns = ...
ns = ns or {}
_G.TorporSim = ns

-- Secret values (Midnight-style: UnitPower & co in combat, tainted code): compare/arith/concat on them raises, so every game
-- number goes through ns.Safe (nil when secret), other values through ns.NoSecret.
function ns.IsSecret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
function ns.NoSecret(v) if ns.IsSecret(v) then return nil end return v end
function ns.Safe(v) if ns.IsSecret(v) then return nil end return tonumber(v) end
-- pcall-once guard for OnEvent/OnUpdate bodies: the first error disables the handler (`off` runs once, e.g. to clear an
-- OnUpdate) and is kept in ns.errors[name] for /tsim probe, so one bug can never spam thousands of errors.
ns.errors = ns.errors or {}
function ns.Guard(name, fn, off)
  local dead
  return function(...)
    if dead then return end
    local ok, err = pcall(fn, ...)
    if not ok then
      dead = true; ns.errors[name] = tostring(err)
      if off then pcall(off) end
    end
  end
end

local Json = {}
ns.Json = Json

local ESC = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t", ["\b"] = "\\b", ["\f"] = "\\f" }

local function u(cp) return string.format("\\u%04x", cp) end

function Json.string(s)
    s = tostring(s)
    local out, i, n = {}, 1, #s
    while i <= n do
        local c = s:byte(i)
        local ch = s:sub(i, i)
        if ESC[ch] then
            out[#out + 1] = ESC[ch]; i = i + 1
        elseif c < 0x20 or c == 0x7f then
            out[#out + 1] = u(c); i = i + 1
        elseif c < 0x80 then
            out[#out + 1] = ch; i = i + 1
        else
            local len = (c >= 0xF0 and c < 0xF8 and 4) or (c >= 0xE0 and c < 0xF0 and 3) or (c >= 0xC2 and c < 0xE0 and 2) or 0
            local cp
            if len > 0 and i + len - 1 <= n then
                cp = (len == 2 and c - 0xC0) or (len == 3 and c - 0xE0) or (c - 0xF0)
                for k = 1, len - 1 do
                    local cc = s:byte(i + k)
                    if cc < 0x80 or cc > 0xBF then cp = nil; break end
                    cp = cp * 64 + (cc - 0x80)
                end
            end
            if cp and cp <= 0x10FFFF then
                if cp >= 0x10000 then
                    cp = cp - 0x10000
                    out[#out + 1] = u(0xD800 + math.floor(cp / 0x400)) .. u(0xDC00 + cp % 0x400)
                else
                    out[#out + 1] = u(cp)
                end
                i = i + len
            else
                out[#out + 1] = u(0xFFFD); i = i + 1 -- invalid byte
            end
        end
    end
    return '"' .. table.concat(out) .. '"'
end

function Json.number(v)
    v = tonumber(v)
    if not v or v ~= v or v == math.huge or v == -math.huge then return "null" end
    -- %.0f, not %d: WoW's %d errors past 2^31 ("integer overflow attempting to store")
    if v == math.floor(v) and math.abs(v) < 1e15 then return string.format("%.0f", v) end
    local s = string.format("%.4f", v):gsub("0+$", ""):gsub("%.$", "")
    return s
end

local function is_array(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n == #t
end

local function enc(v, depth)
    local t = type(v)
    if t == "string" then return Json.string(v) end
    if t == "number" then return Json.number(v) end
    if t == "boolean" then return v and "true" or "false" end
    if t ~= "table" or depth > 20 then return "null" end
    local out = {}
    if is_array(v) then
        for i = 1, #v do out[i] = enc(v[i], depth + 1) end
        return "[" .. table.concat(out, ",") .. "]"
    end
    local keys = {}
    for k, val in pairs(v) do
        local vt = type(val)
        if type(k) == "string" and (vt == "string" or vt == "number" or vt == "boolean" or vt == "table") then keys[#keys + 1] = k end
    end
    table.sort(keys)
    for _, k in ipairs(keys) do out[#out + 1] = Json.string(k) .. ":" .. enc(v[k], depth + 1) end
    return "{" .. table.concat(out, ",") .. "}"
end

function Json.encode(v) return enc(v, 0) end
