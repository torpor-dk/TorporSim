-- PriceRule.lua against tests/fixtures/pricerule.json, the fixture the site's port (site/guild/pricerule.js, tests/guild-pricerule.test.js)
-- checks too: the addon and the site give the same posting price, vendor floor / warning / flip and buy advice. Plus consent "farms"
-- (TorporSync shares the own loot per mob only after a Yes; off by default).
local here = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".")
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- the fixture's JSON (no nulls, no "[" "]" or "\"k\":" inside strings) as a Lua table
local function fixture()
    local f = assert(io.open(here .. "/../../tests/fixtures/pricerule.json", "r"))
    local s = f:read("*a"); f:close()
    s = s:gsub("%[", "{"):gsub("%]", "}"):gsub('"([%w_]+)"%s*:', '["%1"]=')
    return assert(loadstring("return " .. s))()
end
local function load()
    Mock.reset()
    local cf = _G.CreateFrame
    _G.CreateFrame = nil
    local ns = Mock.load("Settings", "AH", "Market", "PriceRule", "AuctionTools", "Shop", "Sell", "Consent")
    _G.CreateFrame = cf
    ns.Market.Coin = function(c) return tostring(c) .. "c" end
    return ns.PriceRule, ns
end

function T.test_pricerule_matches_the_shared_fixture()
    local R = load()
    local F = fixture()
    for i, c in ipairs(F.rule) do local p, w = R.Rule(c.args.avg, c.args.lowest, c.args.mv, c.args.my); eq(p, c.price, "rule " .. i); eq(w, c.why, "rule " .. i) end
    for i, c in ipairs(F.advice) do
        local r = R.Advice(c.args)
        eq(r.verdict, c.verdict, "advice " .. i); eq(r.fair, c.fair, "advice " .. i); eq(r.n, c.n, "advice " .. i); eq(r.reason, c.reason, "advice " .. i)
    end
    for i, c in ipairs(F.floor) do eq(R.VendorFloor(c.args[1], c.args[2]), c.floor, "floor " .. i) end
    for i, c in ipairs(F.net) do eq(R.AHNet(c.args[2], c.args[3], c.args[1]), c.net, "net " .. i) end
    for i, c in ipairs(F.warn) do eq(R.VendorWarn(c.args[1], c.args[2], c.args[3]) or false, c.warn, "warn " .. i) end
    for i, c in ipairs(F.flip) do local e, t = R.Flip(c.args[1], c.args[2], c.args[3]); eq(e or false, c.each, "flip " .. i); eq(t or false, c.total, "flip " .. i) end
    assert(#F.rule >= 9 and #F.advice >= 11, "the whole fixture was read")
end

function T.test_consent_farms_is_off_until_yes()
    local _, ns = load()
    local C = ns.Consent
    assert(C.TEXT.farms, "a farms question exists")
    eq(C.Get("farms"), false, "off by default")
    C.Command("farms on"); eq(C.Get("farms"), true, "/tsim comms farms on")
    eq(_G.TorporSimDB.comms.consent.farms, true, "TorporSync reads TorporSimDB.comms.consent.farms")
    C.Command("farms off"); eq(C.Get("farms"), false)
end

-- the Settings panel has a "farms" box under the other consent boxes: off by default, a click gives / takes consent
function T.test_settings_box_for_farms_consent()
    local frames = {}
    local function frame(_, name)
        local o = { checked = false, scripts = {}, h = 100 }
        o.Text = { SetText = function(_, s) o.label = s end }
        setmetatable(o, { __index = function(_, k)
            if k == "SetChecked" then return function(self, v) self.checked = v and true or false end end
            if k == "GetChecked" then return function(self) return self.checked end end
            if k == "SetScript" then return function(self, ev, fn) self.scripts[ev] = fn end end
            if k == "GetHeight" then return function(self) return self.h end end
            if k == "SetHeight" then return function(self, v) self.h = v end end
            if k == "CreateFontString" then return function() return setmetatable({}, { __index = function() return function() end end }) end end
            return function() end
        end })
        if name then frames[name] = o; _G[name] = o end
        return o
    end
    Mock.reset()
    _G.CreateFrame = function(kind, name) return frame(kind, name) end
    local ns = Mock.load("Consent", "Settings")
    ns.Settings.Register()
    local cb = frames.TorporSimOptGuildFarms
    assert(cb, "the farms box is on the panel")
    eq(cb.label, "Share my farm loot with the guild (kills and drops per mob)")
    eq(cb.checked, false, "off by default")
    cb.checked = true; cb.scripts.OnClick(cb)
    eq(ns.Consent.Get("farms"), true, "checking it gives consent")
    cb.checked = false; cb.scripts.OnClick(cb)
    eq(ns.Consent.Get("farms"), false)
    _G.CreateFrame = nil
end
return T
