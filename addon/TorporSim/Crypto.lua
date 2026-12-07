-- TorporSim: SHA-256, HMAC-SHA256, ChaCha20 and the "seal" the relay uses (encrypt-then-MAC), pure Lua 5.1 + the client's bit library.
-- SHA-256 is adapted from Olympus/Sign.lua (Copyright (c) 2026 Olympus addon contributors, MIT, see NOTICE). ChaCha20 follows RFC 8439
-- section 2 (the cipher alone: 32-byte key, 12-byte nonce, 32-bit block counter) and HMAC follows RFC 2104 / FIPS 198-1; both are written
-- from the RFCs and checked against their test vectors (tests/crypto_test.lua).
--
-- Seal (docs/plans/2026-12-07-sync-protocol.md): key is the member's 32-byte relay key. encKey = HMAC(key, "TSIM-SEAL1 enc"),
-- macKey = HMAC(key, "TSIM-SEAL1 mac"). sealed = 0x01 .. nonce(12) .. ChaCha20(encKey, nonce, counter 1, plaintext) ..
-- HMAC-SHA256(macKey, aad .. 0x00 .. 0x01 .. nonce .. ciphertext) (32 bytes). Not authenticated-encryption in one primitive on purpose:
-- Poly1305 needs 130-bit arithmetic that is awkward and slow in doubles; HMAC-SHA256 is exact here and the server can verify it with any library.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local C = {}
ns.Crypto = C

local B = _G.bit
if not B then local ok, b = pcall(require, "bit"); if ok then B = b end end
local band, bor, bxor, bnot, rshift, lshift = B.band, B.bor, B.bxor, B.bnot, B.rshift, B.lshift
local M32 = 4294967296
local char, byte, concat = string.char, string.byte, table.concat
local function u(x) return x % M32 end
local function rrot(x, n) return u(bor(rshift(x, n), lshift(x, 32 - n))) end
local function rol(x, n) return u(bor(lshift(x, n), rshift(x, 32 - n))) end
local function add(...)
    local s = 0
    for i = 1, select("#", ...) do s = s + select(i, ...) end
    return s % M32
end

local K256 = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

-- SHA-256 of a string, as 32 bytes.
function C.sha256(msg)
    local len = #msg
    msg = msg .. "\128" .. string.rep("\0", (55 - len) % 64)
    local bits, tail = len * 8, {}
    for i = 7, 0, -1 do tail[#tail + 1] = char(math.floor(bits / 2 ^ (8 * i)) % 256) end
    msg = msg .. concat(tail)
    local h = { 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19 }
    local w = {}
    for chunk = 1, #msg, 64 do
        for i = 0, 15 do
            local a, b, c, d = byte(msg, chunk + i * 4, chunk + i * 4 + 3)
            w[i] = ((a * 256 + b) * 256 + c) * 256 + d
        end
        for i = 16, 63 do
            local s0 = u(bxor(rrot(w[i - 15], 7), rrot(w[i - 15], 18), rshift(w[i - 15], 3)))
            local s1 = u(bxor(rrot(w[i - 2], 17), rrot(w[i - 2], 19), rshift(w[i - 2], 10)))
            w[i] = add(w[i - 16], s0, w[i - 7], s1)
        end
        local a, b, c, d, e, f, g, hh = h[1], h[2], h[3], h[4], h[5], h[6], h[7], h[8]
        for i = 0, 63 do
            local S1 = u(bxor(rrot(e, 6), rrot(e, 11), rrot(e, 25)))
            local ch = u(bxor(band(e, f), band(bnot(e), g)))
            local t1 = add(hh, S1, ch, K256[i + 1], w[i])
            local S0 = u(bxor(rrot(a, 2), rrot(a, 13), rrot(a, 22)))
            local maj = u(bxor(band(a, b), band(a, c), band(b, c)))
            hh, g, f, e, d, c, b, a = g, f, e, add(d, t1), c, b, a, add(t1, S0, maj)
        end
        h[1], h[2], h[3], h[4] = add(h[1], a), add(h[2], b), add(h[3], c), add(h[4], d)
        h[5], h[6], h[7], h[8] = add(h[5], e), add(h[6], f), add(h[7], g), add(h[8], hh)
    end
    local out = {}
    for i = 1, 8 do
        local x = h[i]
        out[i] = char(math.floor(x / 16777216) % 256, math.floor(x / 65536) % 256, math.floor(x / 256) % 256, x % 256)
    end
    return concat(out)
end

function C.hmac(key, msg)
    if #key > 64 then key = C.sha256(key) end
    key = key .. string.rep("\0", 64 - #key)
    local ip, op = {}, {}
    for i = 1, 64 do local k = byte(key, i); ip[i] = char(bxor(k, 0x36)); op[i] = char(bxor(k, 0x5c)) end
    return C.sha256(concat(op) .. C.sha256(concat(ip) .. msg))
end

function C.equal(a, b) -- compares every byte (no early exit)
    if type(a) ~= "string" or type(b) ~= "string" or #a ~= #b then return false end
    local d = 0
    for i = 1, #a do d = bor(d, bxor(byte(a, i), byte(b, i))) end
    return d == 0
end

-- ChaCha20 (RFC 8439 2.3, 2.4): block counter starts at `counter` (RFC 8439 uses 1 for encryption)
local function le32(s, i) local a, b, c, d = byte(s, i, i + 3); return ((d * 256 + c) * 256 + b) * 256 + a end
local function put32(x) return char(x % 256, math.floor(x / 256) % 256, math.floor(x / 65536) % 256, math.floor(x / 16777216) % 256) end
local function qr(s, a, b, c, d)
    s[a] = add(s[a], s[b]); s[d] = rol(bxor(s[d], s[a]), 16)
    s[c] = add(s[c], s[d]); s[b] = rol(bxor(s[b], s[c]), 12)
    s[a] = add(s[a], s[b]); s[d] = rol(bxor(s[d], s[a]), 8)
    s[c] = add(s[c], s[d]); s[b] = rol(bxor(s[b], s[c]), 7)
end
function C.chachaBlock(key, nonce, counter)
    local init = { 0x61707865, 0x3320646e, 0x79622d32, 0x6b206574 }
    for i = 0, 7 do init[5 + i] = le32(key, 1 + i * 4) end
    init[13] = counter % M32
    for i = 0, 2 do init[14 + i] = le32(nonce, 1 + i * 4) end
    local s = {}
    for i = 1, 16 do s[i] = init[i] end
    for _ = 1, 10 do
        qr(s, 1, 5, 9, 13); qr(s, 2, 6, 10, 14); qr(s, 3, 7, 11, 15); qr(s, 4, 8, 12, 16)
        qr(s, 1, 6, 11, 16); qr(s, 2, 7, 12, 13); qr(s, 3, 8, 9, 14); qr(s, 4, 5, 10, 15)
    end
    local out = {}
    for i = 1, 16 do out[i] = put32(add(s[i], init[i])) end
    return concat(out)
end
function C.chacha20(key, nonce, counter, data)
    assert(#key == 32 and #nonce == 12, "chacha20: 32-byte key, 12-byte nonce")
    local out = {}
    for off = 0, #data - 1, 64 do
        local ks = C.chachaBlock(key, nonce, counter + off / 64)
        local n = math.min(64, #data - off)
        local piece = {}
        for i = 1, n do piece[i] = char(bxor(byte(data, off + i), byte(ks, i))) end
        out[#out + 1] = concat(piece)
    end
    return concat(out)
end

local ctr = 0
-- 12 bytes that never repeat for one key: 4 bytes of time, 4 of a counter, 4 random
function C.nonce()
    ctr = ctr + 1
    local t = (_G.time or os.time)()
    return put32(t % M32) .. put32(ctr % M32) .. put32(math.random(0, M32 - 1))
end

local function keys(key)
    return C.hmac(key, "TSIM-SEAL1 enc"), C.hmac(key, "TSIM-SEAL1 mac")
end

-- -> sealed bytes. aad (optional string) is authenticated, not encrypted. nonce only for tests.
function C.seal(key, plain, aad, nonce)
    assert(type(key) == "string" and #key == 32, "seal: key is 32 bytes")
    local ek, mk = keys(key)
    nonce = nonce or C.nonce()
    local ct = C.chacha20(ek, nonce, 1, plain)
    return "\1" .. nonce .. ct .. C.hmac(mk, (aad or "") .. "\0\1" .. nonce .. ct)
end

-- -> plaintext | nil, reason
function C.open(key, sealed, aad)
    if type(key) ~= "string" or #key ~= 32 or type(sealed) ~= "string" or #sealed < 45 or byte(sealed, 1) ~= 1 then return nil, "bad" end
    local ek, mk = keys(key)
    local nonce, ct, tag = sealed:sub(2, 13), sealed:sub(14, -33), sealed:sub(-32)
    if not C.equal(C.hmac(mk, (aad or "") .. "\0\1" .. nonce .. ct), tag) then return nil, "mac" end
    return C.chacha20(ek, nonce, 1, ct)
end
return C
