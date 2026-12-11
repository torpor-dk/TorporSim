-- TorporSim: wire format of the guild addon channel. Pure functions, no WoW API (tests/comm_test.lua).
-- Adapted from Olympus (Olympus/Codec.lua: tilde-separated, versioned messages; Comm.lua: chunking). Copyright (c) 2026 Olympus addon
-- contributors, MIT (see NOTICE). Our own frame shape, because every payload here is binary-as-base64url and may exceed 255 bytes.
--
--   frame   = VER "|" KIND "|" MID "|" I "|" N "|" BODY      (<= 255 bytes; BODY printable ASCII 32..126)
--   VER     = "1" (protocol version, one digit)    KIND = one letter    MID = 4..12 chars [A-Za-z0-9]
--   I, N    = chunk number (1-based) and chunk count, both 1..999
-- A payload longer than BODY_MAX is cut into N frames with the same MID. Frames of one MID arrive in order on the guild channel,
-- but the assembler accepts any order and drops duplicates.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local K = {}
ns.Codec = K

K.PROTO = 1
K.BODY_MAX = 220
K.MAX_FRAME = 255

-- kind -> max chunks accepted for it (also the cap for sending)
K.MAX_CHUNKS = { H = 1, U = 80, B = 400, C = 1, P = 1 }

local function printable(s) return type(s) == "string" and not s:find("[^\32-\126]") end
K.printable = printable

function K.NewId()
    local t = {}
    local chars = "abcdefghijklmnopqrstuvwxyz0123456789"
    for i = 1, 8 do local r = math.random(1, #chars); t[i] = chars:sub(r, r) end
    return table.concat(t)
end

-- -> { frames } | nil, reason
function K.Frames(kind, mid, payload)
    if type(kind) ~= "string" or not kind:find("^%a$") then return nil, "kind" end
    if type(mid) ~= "string" or not mid:find("^%w+$") or #mid < 4 or #mid > 12 then return nil, "id" end
    if not printable(payload) then return nil, "payload" end
    local n = math.max(1, math.ceil(#payload / K.BODY_MAX))
    if n > (K.MAX_CHUNKS[kind] or 1) then return nil, "too big" end
    local out = {}
    for i = 1, n do
        out[i] = table.concat({ K.PROTO, kind, mid, i, n, payload:sub((i - 1) * K.BODY_MAX + 1, i * K.BODY_MAX) }, "|")
    end
    return out
end

-- -> { ver, kind, mid, i, n, body } | nil, reason ("newer" for a later protocol version, "bad" for anything malformed)
function K.Parse(text)
    if type(text) ~= "string" or #text > K.MAX_FRAME or not printable(text) then return nil, "bad" end
    local v, kind, mid, i, n, body = text:match("^(%d)|(%a)|(%w+)|(%d+)|(%d+)|(.*)$")
    if not v then return nil, "bad" end
    v, i, n = tonumber(v), tonumber(i), tonumber(n)
    if v > K.PROTO then return nil, "newer" end
    if v < 1 or #mid < 4 or #mid > 12 or i < 1 or n < 1 or n > 999 or i > n then return nil, "bad" end
    if n > (K.MAX_CHUNKS[kind] or 0) or #body > K.BODY_MAX then return nil, "bad" end
    return { ver = v, kind = kind, mid = mid, i = i, n = n, body = body }
end

-- Reassembly with caps. A = K.Assembler(); A:Add(sender, frame, now) -> payload | nil. Partial messages idle (no new chunk) for TTL are dropped;
-- at most PER_SENDER partials per sender and MAX_PARTIAL overall (the oldest goes first); at most MAX_BYTES per message.
function K.Assembler(opts)
    opts = opts or {}
    local A = { ttl = opts.ttl or 90, perSender = opts.perSender or 2, maxPartial = opts.maxPartial or 8, maxBytes = opts.maxBytes or 100000, parts = {} }
    local function drop(key) A.parts[key] = nil end
    function A:Prune(now)
        for k, p in pairs(self.parts) do if now - p.t > self.ttl then drop(k) end end
    end
    function A:Count() local n = 0; for _ in pairs(self.parts) do n = n + 1 end; return n end
    function A:Add(sender, f, now)
        if f.n == 1 then return f.body end
        self:Prune(now)
        local key = sender .. "\0" .. f.mid
        local p = self.parts[key]
        if p and (p.n ~= f.n or p.kind ~= f.kind) then drop(key); p = nil end
        if not p then
            local function oldestOf(who)
                local ok, ot = nil, math.huge
                for k, q in pairs(self.parts) do if (not who or q.sender == who) and q.t < ot then ok, ot = k, q.t end end
                return ok
            end
            local mine = 0
            for _, q in pairs(self.parts) do if q.sender == sender then mine = mine + 1 end end
            if mine >= self.perSender then drop(oldestOf(sender)) end
            if self:Count() >= self.maxPartial then drop(oldestOf(nil)) end
            p = { sender = sender, kind = f.kind, n = f.n, got = 0, bytes = 0, c = {}, t = now }
            self.parts[key] = p
        end
        if p.c[f.i] then return nil end
        p.c[f.i] = f.body; p.got = p.got + 1; p.bytes = p.bytes + #f.body
        p.t = now -- TTL counts from the last new chunk: a 400-frame blob at 2 frames/s takes 200 s
        if p.bytes > self.maxBytes then drop(key); return nil end
        if p.got == p.n then drop(key); return table.concat(p.c) end
    end
    return A
end
return K
