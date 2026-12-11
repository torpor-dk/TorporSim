-- Shop.lua: shopping list maths (merge, need - have shared over lines, best AH), the buy state machine with a fake auction API
-- (start -> price update -> confirm; the price guard aborts; the quantity cap holds) and the guild ask line (Orders.AskText).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function load() Mock.reset(); return Mock.load("Shop").Shop end

function T.test_list_merge_need_have_best()
    local S = load()
    local lines = {}
    S.Add(lines, 2589, 10, "craft"); S.Add(lines, 2589, 5, "craft") -- same item and source merge
    S.Add(lines, 2589, 4, "manual"); S.Add(lines, 2592, 3, "level"); S.Add(lines, 2592, 0, "level")
    eq(#lines, 3, "merged, zero ignored"); eq(lines[1].need, 15)
    local have = { [2589] = 17, [2592] = 0 }
    local price = function(id, k) return ({ [2589] = { Alliance = 120, Neutral = 100 }, [2592] = { Alliance = 300 } })[id][k] end
    local rows, tot = S.Rows(lines, function(id) return have[id] end, price, { "Alliance", "Neutral" })
    eq(rows[1].group, "craft"); eq(rows[2].group, "level"); eq(rows[3].group, "manual")
    eq(rows[1].have, 15, "crafting plan gets the bags first"); eq(rows[1].toBuy, 0)
    eq(rows[3].have, 2, "the rest of the 17"); eq(rows[3].toBuy, 2)
    eq(rows[3].best, "Neutral", "cheaper at Blackwater"); eq(rows[3].price, 100); eq(rows[3].total, 200); eq(rows[3].maxEach, 110, "default max = best +10%")
    eq(rows[2].best, "Alliance", "only priced there"); eq(rows[2].total, 900)
    eq(tot.items, 2); eq(tot.cost, 1100); eq(tot.unpriced, 0)
    S.SetSource(lines, "level", { { id = 1, qty = 2 } }, "x"); eq(#lines, 3); eq(lines[3].id, 1, "levelling plan replaced")
    eq(S.ParseCoin("1g 20s 5c"), 12005); eq(S.ParseCoin("35c"), 35); eq(S.ParseCoin("2.5g"), 25000); eq(S.ParseCoin("120"), 120); eq(S.ParseCoin("abc"), nil)
end

-- owner 2026-12-09 in game: the won gloves stayed "to buy 1"; Fine Thread / Gray Dye (vendor) had no price; Dark Leather Gloves
-- needs Fine Leather Gloves as a reagent, so its mats sit under that plan
function T.test_won_vendor_plans()
    local S = load()
    eq(S.HaveWith(0, { qty = 1, base = 0 }), 1, "won, still in the mail"); eq(S.HaveWith(1, { qty = 1, base = 0 }), 1, "mail taken: not twice")
    eq(S.HaveWith(3, nil), 3)
    local n, q = S.ParseWon("You won an auction for Fine Leather Gloves x1 for 6s 75c", "You won an auction for %s"); eq(n, "Fine Leather Gloves"); eq(q, 1)
    n, q = S.ParseWon("You won an auction for |cffffffff|Hitem:2321::|h[Fine Thread]|h|r x20"); eq(n, "Fine Thread"); eq(q, 20)
    eq(S.ParseWon("You have learned Tailoring"), nil)
    local lines = {}
    S.Add(lines, 2312, 1, "craft", "for 1 x Dark Leather Gloves", 4248, 1)
    S.Add(lines, 4340, 1, "craft", nil, 4248, 1); S.Add(lines, 2321, 1, "craft", nil, 4248, 1)
    S.Add(lines, 2321, 2, "craft", nil, 9999, 1); eq(#lines, 4, "same reagent for another craft: own line")
    local have = { [2312] = 1 }
    local vend = { [4340] = 50, [2321] = false }
    local rows, tot = S.Rows(lines, function(id) return have[id] or 0 end, function(id) return id == 2312 and 700 or nil end, { "Alliance" },
        { vendor = function(id) if vend[id] ~= nil then return true, vend[id] or nil end return false end, craft = function(id) return id == 2312 and 900 or nil end })
    eq(rows[1].toBuy, 0, "the won gloves tick off"); eq(rows[1].craft, 900, "craft or buy known")
    eq(rows[2].vendor, true); eq(rows[2].best, "Vendor"); eq(rows[2].price, 50); eq(rows[2].maxEach, nil, "no AH buy for vendor goods")
    eq(rows[3].vendor, true); eq(rows[3].price, nil, "vendor price not seen yet")
    eq(tot.cost, 50 + 0, "vendor price counted"); eq(tot.unpriced, 2)
    local plans = S.Plans(rows, function(id) return id == 4248 and 1 or 0 end, function(id) return id == 4248 and 3000 or nil end)
    eq(#plans, 2); eq(plans[1].id, 4248); eq(plans[1].owned, true, "has the crafted item: ask to drop"); eq(#plans[1].rows, 3)
    local p2 = S.Plans({ { line = { id = 1, ["for"] = 5, forQty = 2 }, toBuy = 2, total = 400 } }, function() return 0 end, function() return 150 end)[1]
    eq(p2.craft, 400); eq(p2.buy, 300); eq(p2.pick, "buy", "the finished item is cheaper")
    assert(S.PlanText(p2, function() return "X" end, tostring):find("buy it, cheaper"))
end

function T.test_won_dedupes_chat_and_event()
    local S = load()
    local count = 0
    _G.GetItemCount = function() return count end
    _G.TorporSimCharDB = {}
    S.Won(7, 1, "buy"); S.Won(7, 1, "chat")
    eq(S.Have(7), 1, "one purchase reported twice")
    count = 1; eq(S.Have(7), 1, "mail taken"); eq(_G.TorporSimCharDB.shopping.won[7], nil, "pending cleared")
    _G.GetItemCount = nil
end

-- a fake C_AuctionHouse behind the api shape S.Buyer takes
local function fakeApi(commodity, results)
    local log = {}
    local api = { missing = {}, log = log }
    function api.commodity() return commodity end
    function api.startCommodity(id, q) log[#log + 1] = "start " .. id .. " " .. q end
    function api.confirmCommodity(id, q) log[#log + 1] = "confirm " .. id .. " " .. q end
    function api.cancelCommodity() log[#log + 1] = "cancel" end
    function api.search(id) log[#log + 1] = "search " .. id end
    function api.results() return results end
    function api.bid(a, b) log[#log + 1] = "bid " .. a .. " " .. b end
    return api
end
local function row(id, toBuy, maxEach) return { line = { id = id }, toBuy = toBuy, maxEach = maxEach } end

function T.test_buy_commodity_start_price_confirm()
    local S = load()
    local api, got = fakeApi(true), nil
    local B = S.Buyer(api, function(id, q) got = id .. ":" .. q end)
    assert(B.Click(row(2589, 20, 130))); eq(api.log[1], "start 2589 20"); eq(B.state, "price")
    B.Click(row(2589, 20, 130)); eq(#api.log, 1, "no second start while waiting")
    B.Event("COMMODITY_PRICE_UPDATED", 120, 2400); eq(B.state, "confirm"); assert(B.text:find("Buy 20"), B.text)
    eq(#api.log, 1, "nothing bought before the second click")
    assert(B.Click(row(2589, 20, 130))); eq(api.log[2], "confirm 2589 20"); eq(B.state, "buying")
    B.Event("COMMODITY_PURCHASE_SUCCEEDED"); eq(B.state, "idle"); eq(got, "2589:20")
end

function T.test_buy_price_guard_aborts()
    local S = load()
    local api = fakeApi(true)
    local B = S.Buyer(api)
    B.Click(row(2589, 20, 110))
    B.Event("COMMODITY_PRICE_UPDATED", 150, 3000)
    eq(B.state, "idle", "over the max: aborted"); eq(api.log[2], "cancel"); assert(B.msg:find("not bought"))
    B.Click(row(2589, 20, 110)); B.Event("COMMODITY_PRICE_UPDATED", 100, 2000); eq(B.state, "confirm")
    B.Event("COMMODITY_PRICE_UPDATED", 200, 4000); eq(B.state, "idle", "price jumped over the max before the confirm click")
    for _, l in ipairs(api.log) do assert(not l:find("^confirm"), "never confirmed") end
    eq(B.Click(row(1, 5, 100), true), false, "not in combat")
    eq(B.Click(row(1, 5, nil)), false, "no max price: no buy")
end

function T.test_buy_item_qty_cap_and_cheapest()
    local S = load()
    local api = fakeApi(false, { { auction = 1, buyout = 900, qty = 10 }, { auction = 2, buyout = 600, qty = 3 }, { auction = 3, buyout = 150, qty = 1 }, { auction = 4, buyout = 500, qty = 1 } })
    local B = S.Buyer(api)
    B.Click(row(4500, 3, 200)); eq(api.log[1], "search 4500")
    B.Event("ITEM_SEARCH_RESULTS_UPDATED")
    eq(B.state, "confirm"); eq(B.q.auction, 3, "10 is over the 3 still to buy; 200 each is the cheapest left"); eq(B.q.qty, 1)
    B.Click(row(4500, 3, 200)); eq(api.log[2], "bid 3 150")
    local B2 = S.Buyer(fakeApi(false, { { auction = 9, buyout = 900, qty = 1 } }))
    B2.Click(row(4500, 1, 200)); B2.Event("ITEM_SEARCH_RESULTS_UPDATED"); eq(B2.state, "idle", "none under the max")
    local api3 = fakeApi(true); api3.missing = { "C_AuctionHouse.PlaceBid" }
    local B3 = S.Buyer(api3); eq(B3.Click(row(1, 1, 1)), false); assert(B3.msg:find("PlaceBid"), "says what the client lacks")
end

function T.test_client_api_reports_missing()
    local S = load()
    _G.C_AuctionHouse = { StartCommoditiesPurchase = function() end }
    local api = S.ClientAPI()
    assert(#api.missing == 6, "lists the absent calls"); _G.C_AuctionHouse = nil
end

function T.test_guild_ask_line()
    Mock.reset()
    local O = Mock.load("Orders").Orders
    local t = O.AskText({ { id = 1, qty = 20, maxEach = 120 }, { id = 2, qty = 0 } }, "Shopping", function(id) return "Item" .. id end)
    eq(t, "WTB (Shopping): 20 x Item1 (1s 20c ea)")
    local many = {}
    for i = 1, 40 do many[i] = { id = i, qty = 5 } end
    local long = O.AskText(many, nil, function() return "Some Long Item Name" end)
    assert(#long <= 255, #long); assert(long:find("more$"), long)
    eq(O.AskText({}, "x"), nil)
    local opened
    _G.ChatFrame_OpenChat = function(s) opened = s end
    O.Ask({ { id = 1, qty = 2 } }, "crafted")
    assert(opened and opened:find("^/g WTB %(crafted%): 2 x "), tostring(opened)); _G.ChatFrame_OpenChat = nil
end

return T
