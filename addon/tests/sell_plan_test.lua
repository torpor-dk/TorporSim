-- Sell page round (owner 2026-12-09): sortable heads, button labels that survive reuse, where an item is, and "plan to sell"
-- (Transfer.lua jobs of kind "sell": bank prompt, take out, List Next first, done on listing, the capital reminder).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function load()
    Mock.reset()
    _G.CreateFrame = nil -- an earlier suite's fake frames: not here
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.UnitName = function() return "Bo" end
    _G.GetRealmName = function() return "Forever" end
    return Mock.load("Json", "AH", "Market", "Sell", "PriceRule", "Transfer")
end

function T.test_sort_heads()
    local S = load().Sell
    local rows = { { id = 1, name = "Wool", value = 50, gross = 60, qty = 5, deposit = 2, trend = 0.1 },
        { id = 2, name = "Axe", value = 900, gross = 1000, qty = 1, deposit = 9, trend = -0.2 },
        { id = 3, name = "Egg", value = 10, gross = 12, qty = 20, deposit = 1 }, { id = 4, name = "Aaa", value = 99999, kind = "kept" } }
    local function ids() local t = {} for i, r in ipairs(rows) do t[i] = r.id end return table.concat(t, ",") end
    S.SortRows(rows, "net", true); eq(ids(), "2,1,3,4", "Net descending, kept last")
    S.SortRows(rows, "name", false); eq(ids(), "2,3,1,4")
    S.SortRows(rows, "qty", true); eq(ids(), "3,1,2,4")
    S.SortRows(rows, "trend", false); eq(ids(), "2,1,3,4", "no trend last")
    S.SortRows(rows, "deposit", false); eq(ids(), "3,1,2,4")
end

function T.test_button_label_survives_reuse_and_disable()
    local ns = load()
    local scripts = {}
    local function fs() local t = { text = "" }; t.SetText = function(self, x) self.text = x end; t.Show = function() end
        return setmetatable(t, { __index = function() return function() end end }) end
    local the
    _G.CreateFrame = function()
        local b = { hooks = {} }
        b.CreateFontString = function() the = fs(); return the end
        b.SetText = function() end -- a native text that a state change drops
        b.HookScript = function(_, k, f) b.hooks[k] = f end
        local stub = setmetatable({}, { __index = function() return function() end end })
        return setmetatable(b, { __index = function() return function() return stub end end })
    end
    local b = ns.Theme.Button({}, "List", 64, nil, true, 18)
    eq(the.text, "List")
    b:SetText("Vendor"); eq(the.text, "Vendor"); eq(b:GetText(), "Vendor")
    the.text = "" -- the client dropped it on a state change
    b.hooks.OnDisable(); eq(the.text, "Vendor", "put back on disable")
    the.text = ""; b.hooks.OnEnable(); eq(the.text, "Vendor", "and on enable")
    b:SetText("Plan"); eq(the.text, "Plan", "a reused row button")
    _G.CreateFrame = nil
end

function T.test_location_text_from_the_bags_and_reagent_bag()
    local ns = load()
    local S = ns.Sell
    _G.Enum = { BagIndex = { ReagentBag = 5 } }
    _G.NUM_BAG_SLOTS = 4
    _G.C_Container = { GetContainerNumSlots = function(b) return (b == 0 or b == 5) and 1 or 0 end,
        GetContainerItemInfo = function(b) return ({ [0] = { itemID = 7, stackCount = 2 }, [5] = { itemID = 2589, stackCount = 40 } })[b] end }
    local items = S.ReadBags()
    eq(items[2589].reagent, true); eq(items[7].reagent, false); eq(items[2589].qty, 40)
    eq(S.Where({ reagent = true }), "in reagent bag"); eq(S.Where({}), "in bags"); eq(S.Where({ bank = true }), "in bank")
    eq(S.Where({ planned = true }), "in bags · ready to list"); eq(S.Where({ bank = true, planned = true }), "in bank · planned")
    _G.Enum, _G.C_Container = nil, nil
end

function T.test_plan_to_sell_bank_prompt_take_out_list_next_and_city_reminder()
    local ns = load()
    local S, X = ns.Sell, ns.Transfer
    local jobs = X.DB()
    local r1, r2 = { id = 7, qty = 3, name = "Silk", value = 30000, bank = true }, { id = 8, qty = 1, name = "Ring", value = 18800, bank = true }
    assert(S.TogglePlan(r1) and S.TogglePlan(r2)); eq(#jobs, 2); assert(r1.planned)
    assert(not S.TogglePlan(r2), "a second click unplans"); eq(#jobs, 1); assert(not r2.planned)
    S.TogglePlan(r2)
    local p = X.SellPrompt(jobs, X.Me()); eq(p.n, 2); eq(p.total, 2); eq(p.value, 48800)
    local t, prog = S.BankPromptText(p, function(c) return ns.Market.Plain(ns.Market.Coin(c)) end)
    eq(t, "John: take out 2 items to sell (~4g 88s)"); eq(prog, "0 / 2")
    eq(X.Lines(jobs, X.Me(), function(c) return tostring(c) end)[1].kind, "sell", "first in John's to-do")
    assert(#X.Mails(jobs, X.Me(), function() return { { bag = 0, slot = 1, count = 3 } } end) == 0, "never mailed to yourself")
    -- the take-out ticks the job when its stack went to the bags
    local nx = X.BankNext(jobs, X.Me(), function(id) return id == 7 and { { bag = -1, slot = 1, count = 3 } } or {} end)
    eq(nx.job.item, 7); X.OnTaken(nx.job, nx.count)
    p = X.SellPrompt(jobs, X.Me()); eq(p.n, 1); eq(p.done, 1)
    eq(select(2, S.BankPromptText(p, tostring)), "1 / 2")
    -- List Next: planned rows first; listing drops the plan
    local rows = { { id = 9, price = 100, qty = 1 }, { id = 7, price = 50, qty = 3, planned = true } }
    eq(S.Next(rows).id, 7)
    eq(S.AHReminderText(rows), "John: 1 planned items ready to list - List Next")
    local q = { rows[2] }; rows[2].pending = 3
    S.OnResult(q, true)
    eq(X.SellJobs(jobs, X.Me())[7], nil, "done when listed"); assert(not rows[2].planned)
    -- the capital reminder: once per visit
    local st = {}
    assert(S.CityReminder(st, "Ironforge", 1)); assert(not S.CityReminder(st, "Ironforge", 1), "once per visit")
    assert(not S.CityReminder(st, "Dun Morogh", 1)); assert(S.CityReminder(st, "Ironforge", 1), "the next visit again")
    assert(not S.CityReminder({}, "Ironforge", 0), "nothing planned: no reminder")
    -- persists per character: SavedVariables, keyed by Name-Realm
    eq(_G.TorporSimDB.transfers.jobs[1].from, "Bo-Forever")
end

return T
