-- Shared setup for comm_test / crypto_test / updates_test / relay_test: fake guild chat API + the comms modules loaded in TOC order.
-- producer(): the site's signed-update producer. Fake by default (a test Ed25519 key signs); SUPERLITE_REAL=1 reads a fixture the real
-- server wrote (TSIM_SITE_FIXTURE=<file with "fp", "pk" (hex) and "messages" (payload lines)>); skips when none is given.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local F = { Mock = Mock }

F.SEED = "9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60" -- RFC 8032 test 1 (a test key, never the site's)
F.NOW = 1765000000

-- the runner has no teardown: F.wrap(T) restores _G after every test (print, time, the chat fakes, ...)
function F.wrap(T)
    for name, fn in pairs(T) do
        if type(fn) == "function" and name:find("^test_") then
            T[name] = function()
                local snap = {}
                for k, v in pairs(_G) do snap[k] = v end
                local ok, err = pcall(fn)
                for k in pairs(_G) do if snap[k] == nil then _G[k] = nil end end
                for k, v in pairs(snap) do _G[k] = v end
                if not ok then error(err, 0) end
            end
        end
    end
    return T
end

function F.setup(opts)
    opts = opts or {}
    Mock.reset({ name = "Me" })
    local g = _G
    F.sent, F.popups, F.printed, F.clock = {}, {}, {}, 1000
    g.TorporSimDB, g.TorporSimSync = nil, nil
    g.time = function() return F.NOW end
    g.GetTime = function() return F.clock end
    g.print = function(...) local t = {}; for i = 1, select("#", ...) do t[i] = tostring((select(i, ...))) end; F.printed[#F.printed + 1] = table.concat(t, " ") end
    g.IsInGuild = function() return opts.noGuild ~= true end
    F.members = opts.members or { "Me-Realm", "Alice-Realm", "Bob-Realm", "Cy-Realm", "Dee-Realm" }
    g.GetNumGuildMembers = function() return #F.members end
    g.GetGuildRosterInfo = function(i) return F.members[i] end
    g.UnitName = function() return "Me" end
    g.InCombatLockdown = function() return F.combat == true end
    g.IsInInstance = function() return F.instance == true end
    F.combat, F.instance = false, false
    g.StaticPopupDialogs = {}
    g.StaticPopup_Show = function(which, text) F.popups[#F.popups + 1] = { which = which, text = text, dlg = g.StaticPopupDialogs[which] }; return {} end -- the frame shown
    g.CreateFrame, g.C_Timer = nil, nil
    local ns = Mock.load("Json", "Import", "Export", "Ed25519", "Crypto", "Codec", "Consent", "Comm", "SiteKey", "Market", "Updates", "Relay")
    ns.Comm.raw = function(text) F.sent[#F.sent + 1] = text; return true end
    ns.Comm.RefreshRoster()
    F.ns = ns
    local Ed = ns.Ed25519
    F.seed = Ed.FromHex(F.SEED)
    F.pk = Ed.PublicKey(F.seed)
    F.fp = Ed.ToHex(ns.Crypto.sha256(F.pk)):sub(1, 16)
    ns.SiteKeys[1] = { fp = F.fp, pk = Ed.ToHex(F.pk) }
    return ns
end

-- payload of kind "U" for message table m, signed by the test key
function F.signed(m, seed)
    local ns = F.ns
    local json = ns.Json.encode(m)
    local sig = ns.Ed25519.Sign(seed or F.seed, ns.Updates.DOMAIN .. json, F.pk)
    return F.fp .. "." .. ns.Ed25519.ToB64(sig) .. "." .. ns.Ed25519.ToB64(json)
end

function F.producer()
    if os.getenv("SUPERLITE_REAL") == "1" then
        local path = os.getenv("TSIM_SITE_FIXTURE")
        local fh = path and io.open(path, "rb")
        if not fh then return nil end -- no real signer fixture yet (server task): the fake covers it
        local fx = F.ns.JsonDecode(fh:read("*a")); fh:close()
        return { fp = fx.fp, pk = fx.pk, messages = fx.messages, real = true }
    end
    return nil
end

-- every frame the fake client sent, as received by `to` from `from`
function F.deliver(from, drain)
    local frames = F.sent; F.sent = {}
    for _, t in ipairs(frames) do F.ns.Comm.OnAddonMsg("TorporSim", t, "GUILD", from or "Alice-Realm") end
    return #frames
end
return F
