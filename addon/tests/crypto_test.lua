-- Crypto.lua + Ed25519.lua against published vectors: SHA-256 (FIPS 180-4), HMAC-SHA256 (RFC 4231 case 1), ChaCha20 (RFC 8439 2.4.2),
-- Ed25519 (RFC 8032 section 7.1 tests 1 and 2, plus the signatures of "abc"-style tampering), and the seal construction (vector made with node's crypto).
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

function T.test_sha256_and_hmac_vectors()
    local ns = F.setup(); local Ed, C = ns.Ed25519, ns.Crypto
    eq(Ed.ToHex(C.sha256("abc")), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    eq(Ed.ToHex(C.sha256("")), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    eq(Ed.ToHex(C.sha256(string.rep("a", 1000))), "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
    eq(Ed.ToHex(C.hmac(string.rep("\11", 20), "Hi There")), "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7")
    eq(Ed.ToHex(C.hmac(string.rep("k", 100), "x")), Ed.ToHex(C.hmac(C.sha256(string.rep("k", 100)), "x")), "long keys are hashed first")
end

function T.test_chacha20_rfc8439()
    local ns = F.setup(); local Ed, C = ns.Ed25519, ns.Crypto
    local key = {}; for i = 0, 31 do key[#key + 1] = string.char(i) end
    key = table.concat(key)
    local nonce = Ed.FromHex("000000000000004a00000000")
    local pt = "Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it."
    local want = "6e2e359a2568f98041ba0728dd0d6981e97e7aec1d4360c20a27afccfd9fae0bf91b65c5524733ab8f593dabcd62b3571639d624e65152ab8f530c359f0861d807ca0dbf500d6a6156a38e088a22b65e52bc514d16ccf806818ce91ab77937365af90bbf74a35be6b40b8eedf2785e42874d"
    eq(Ed.ToHex(C.chacha20(key, nonce, 1, pt)), want)
    eq(C.chacha20(key, nonce, 1, Ed.FromHex(want)), pt, "decrypt = encrypt")
end

function T.test_ed25519_rfc8032_vectors()
    local ns = F.setup(); local Ed = ns.Ed25519
    local seed1 = Ed.FromHex("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60")
    eq(Ed.ToHex(Ed.PublicKey(seed1)), "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a")
    local sig1 = Ed.FromHex("e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b")
    assert(Ed.Verify(Ed.PublicKey(seed1), "", sig1), "test 1")
    local pk2 = Ed.FromHex("3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c")
    local sig2 = Ed.FromHex("92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00")
    assert(Ed.Verify(pk2, "\114", sig2), "test 2")
    assert(not Ed.Verify(pk2, "\115", sig2), "other message")
    local bad = sig2:sub(1, 63) .. string.char((sig2:byte(64) + 1) % 256)
    assert(not Ed.Verify(pk2, "\114", bad), "flipped signature")
    local pk3 = Ed.FromHex("fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025")
    local sig3 = Ed.FromHex("6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a")
    assert(Ed.Verify(pk3, "\175\130", sig3), "test 3")
    assert(not Ed.Verify(pk2, "\114", sig3), "wrong key")
    assert(not Ed.Verify(pk2, "\114", sig2:sub(1, 63)), "short signature")
end

function T.test_seal_open_round_trip_and_vector()
    local ns = F.setup(); local Ed, C = ns.Ed25519, ns.Crypto
    local key = {}; for i = 0, 31 do key[#key + 1] = string.char(255 - i) end
    key = table.concat(key)
    local nonce = Ed.FromHex("0102030405060708090a0b0c")
    local msg = '{"hello":"world","n":[1,2,3]}'
    local sealed = C.seal(key, msg, "k1.b1", nonce)
    eq(Ed.ToHex(sealed), "010102030405060708090a0b0c03276767ad159514a0a6934f68a81d6e30bb0b4111393a952f98d5bc3a37ddbe2348e830eca6383e32fadcb70be664624aa98cdf24f5e19aa7e150ea8a", "vector from node crypto")
    eq(C.open(key, sealed, "k1.b1"), msg)
    eq(select(2, C.open(key, sealed, "k1.b2")), "mac", "aad is authenticated")
    local flipped = sealed:sub(1, 20) .. string.char((sealed:byte(21) + 1) % 256) .. sealed:sub(22)
    eq(select(2, C.open(key, flipped, "k1.b1")), "mac", "ciphertext is authenticated")
    eq(select(2, C.open(string.rep("x", 32), sealed, "k1.b1")), "mac", "wrong key")
    assert(sealed:find(msg, 1, true) == nil, "not plaintext")
    local big = string.rep("0123456789", 3000)
    eq(C.open(key, C.seal(key, big, ""), ""), big, "multi-block")
    assert(C.nonce() ~= C.nonce(), "nonces differ")
end
return F.wrap(T)
