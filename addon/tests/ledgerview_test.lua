-- Ledger page and the Mail Collected popup: every tab paints with a fake client; the popup waits in combat, shows after it,
-- counts up to the exact total and dings once.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local NOW = os.time({ year = 2026, month = 12, day = 9, hour = 15 })
local function newFrame()
    local f = { text = "", shown = true, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "GetScript" then return function(s, n) return s.scripts[n] end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsVisible" or k == "IsShown" then return function(s) return s.shown end end
        if k == "GetHeight" or k == "GetWidth" or k == "GetStringHeight" or k == "GetStringWidth" then return function() return 600 end end
        if k == "CreateFontString" or k == "CreateTexture" or k == "CreateLine" or k == "GetFontString" then return function() return newFrame() end end
        return function(s) return s end
    end })
end

function T.test_tabs_paint_and_popup_waits_for_combat_then_counts_and_dings()
    Mock.reset()
    local cf = _G.CreateFrame
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent = newFrame()
    _G.time = function() return NOW end
    _G.GetItemInfo = function() return nil end
    _G.TorporSimDB = {}
    local ok, err = pcall(function()
        local ns = Mock.load("Json", "UI", "Panels", "AH", "PriceHistory", "Market", "Ledger", "LedgerView")
        local G, V = ns.Ledger, ns.LedgerView
        G.Record("vendor", 500, NOW - 3600, "Me-Realm"); G.Record("repair", 90, NOW - 1800, "Me-Realm"); G.Balance(10000, NOW, "Me-Realm")
        G.Bought({ id = 5, name = "Ore", q = 3, paid = 300, at = NOW - 60 })
        ns.PriceHistory.Outcome({ k = "sold", id = 5, q = 2, u = 200, at = NOW - 30, money = 380 })
        G.VisitStart(NOW - 10, "Me-Realm"); G.VisitMoney("auction", 380, { id = 5, name = "Ore", q = 2 }); local v = G.VisitEnd()
        local pg = assert(V.Build(newFrame()))
        for _, t in ipairs(V.TABS) do
            for _, r in ipairs(G.RANGES) do pg.S.range = r[1]; pg:Tab(t[1]) end
        end
        pg.S.char = "Me-Realm"; pg:Tab("gold")
        local rows, panel, foot = V.Model("visits", 0, NOW, nil, { now = NOW })
        assert(#rows == 1 and rows[1].cells.tag:find("best haul") and foot:find("1 visits", 1, true), foot)
        -- the popup: in combat it waits
        _G.InCombatLockdown = function() return true end
        assert(V.Popup(v) == "waiting")
        _G.InCombatLockdown = function() return false end
        local dings = 0
        _G.PlaySound = function() dings = dings + 1 end
        local f = assert(V.Popup(v))
        local tick = f.scripts.OnUpdate
        for _ = 1, 40 do if f.scripts.OnUpdate then tick(f, 0.05) end end
        local plain = f.total.text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        assert(plain == "3s 80c" and dings == 1, plain)
    end)
    _G.CreateFrame = cf
    assert(ok, err)
end

return T
