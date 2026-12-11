-- ns.FullName / ns.SameName / ns.IsMe: one name form ("First Surname") for Forever's name APIs, senders and the roster.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local setup0 = F.setup
F = setmetatable({ setup = function(o) _G.GetRealmName, _G.GetNormalizedRealmName = nil, nil; return setup0(o) end }, { __index = F })

function T.test_full_name_forms()
    local ns = F.setup()
    _G.GetRealmName = function() return "Draenor" end
    eq(ns.FullName("Maltahl"), "Maltahl")
    eq(ns.FullName("Maltahl", "Furyvein"), "Maltahl Furyvein", "UnitName's two returns")
    eq(ns.FullName("Maltahl-Furyvein"), "Maltahl Furyvein")
    eq(ns.FullName("Maltahl Furyvein"), "Maltahl Furyvein")
    eq(ns.FullName("Maltahl Furyvein-PvP"), "Maltahl Furyvein", "ruleset tail")
    eq(ns.FullName("Maltahl Furyvein-RP-PvE"), "Maltahl Furyvein", "hyphenated ruleset")
    eq(ns.FullName("Bob-Draenor"), "Bob", "this realm's tail")
    eq(ns.FullName("Ann Smith-Jones"), "Ann Smith-Jones", "a hyphenated surname stays")
    eq(ns.FullName(nil), nil); eq(ns.FullName(""), nil)
end

function T.test_same_name_and_is_me()
    local ns = F.setup()
    _G.UnitName = function() return "Maltahl", "Furyvein" end
    for _, n in ipairs({ "Maltahl", "maltahl", "Maltahl-Furyvein", "Maltahl Furyvein", "Maltahl Furyvein-PvP" }) do assert(ns.IsMe(n), n) end
    for _, n in ipairs({ "Maltahl Other", "Xenn Wifebane", "Malt", "" }) do assert(not ns.IsMe(n), n) end
    eq(ns.UnitFullName("player"), "Maltahl Furyvein")
    assert(ns.SameName("Xenn", "Xenn Wifebane")); assert(not ns.SameName("Xenn Wifebane", "Xenn Other"))
end

-- the GUILD channel echoes my own addon messages back; Comm drops them before any handler (it compared "Maltahl" to "maltahl furyvein")
function T.test_comm_drops_my_own_echo()
    local ns = F.setup({ members = { "Maltahl Furyvein", "Xenn Wifebane" } })
    _G.UnitName = function() return "Maltahl", "Furyvein" end
    ns.Comm.RefreshRoster()
    ns.Consent.Set("activity", true)
    local got = {}
    ns.Comm.Register("C", function(sender) got[#got + 1] = sender end, "activity")
    local fr = ns.Codec.Frames("C", "abcd1234", "x")[1]
    ns.Comm.OnAddonMsg("TorporSim", fr, "GUILD", "Maltahl Furyvein-PvP")
    eq(#got, 0, "own echo dropped")
    ns.Comm.OnAddonMsg("TorporSim", ns.Codec.Frames("C", "abcd5678", "x")[1], "GUILD", "Xenn Wifebane-PvP")
    eq(got[1], "Xenn Wifebane-PvP", "guildmate with ruleset tail")
end

return F.wrap(T)
