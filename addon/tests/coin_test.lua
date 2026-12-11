-- owner 2026-12-09: gold, silver and copper colours on every price. One formatter (Theme.Coin / CoinShort; Market.Coin,
-- Panels.Money and Journal.Money go through it) and no page builds its own "12g 34s" text. Orders.Money stays plain: it is
-- for chat lines and edit boxes.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local DIR = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/../TorporSim/"

function T.test_one_coin_formatter_with_the_coin_colours()
    Mock.reset()
    local ns = Mock.load("Json", "Panels", "Market")
    local Th = ns.Theme
    assert(Th.Coin(554385) == "|cffF0B93855g|r |cffC7C7CF43s|r", Th.Coin(554385)) -- from 10g no copper (owner 2026-12-11)
    assert(Th.Coin(94385) == "|cffF0B9389g|r |cffC7C7CF43s|r |cffC8834B85c|r", "under 10g the copper stays")
    assert(Th.CoinShort(484000) == "|cffF0B93848.4g|r" and Th.CoinShort(1400) == "|cffC7C7CF14s|r" and Th.CoinShort(86) == "|cffC8834B86c|r")
    assert(Th.Coin(0) == "|cffC8834B0c|r" and Th.Coin(-250):find("^%-"))
    for _, f in ipairs({ ns.Market.Coin, ns.Panels.Money }) do assert(f(554385) == Th.Coin(554385), "routed through Theme.Coin") end
    assert(ns.Market.CoinShort(1400) == Th.CoinShort(1400))
end

-- no money text built by hand outside the formatter (Orders.lua: plain chat text on purpose)
function T.test_no_page_builds_its_own_money_text()
    local bad = {}
    local pats = { '"%%dg', "%%dg %%ds", "GetCoinText", "GetMoneyString", "GetCoinTextureString", '%.%. "g"', '%.%. "s" end' }
    for name in io.popen('ls "' .. DIR .. '"'):lines() do
        if name:match("%.lua$") and name ~= "Orders.lua" and name ~= "Theme.lua" then
            local n = 0
            for line in io.lines(DIR .. name) do
                n = n + 1
                local c = line:gsub("%-%-.*$", "")
                for _, p in ipairs(pats) do if c:find(p) then bad[#bad + 1] = name .. ":" .. n .. ": " .. line end end
            end
        end
    end
    assert(#bad == 0, "money text built by hand:\n" .. table.concat(bad, "\n"))
end

return T
