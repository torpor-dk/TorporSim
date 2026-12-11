-- Transfer.lua (planned moves between characters) with a fake client: job creation, the bound-item block, mail batching to 12,
-- tick-off on send, the to-do lines on the source and the receiver, the bank take-out, gold.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function load() Mock.reset(); local ns = Mock.load("Transfer"); return ns.Transfer end
local CHARS = {
    ["Main-Realm"] = { name = "Maltahl", realm = "Realm", faction = "Alliance", bags = { { 1, 2 } } },
    ["Alt-Realm"] = { name = "Alt", realm = "Realm", faction = "Alliance", bank = { { 1, 40 } } },
    ["Horde-Realm"] = { name = "Grunt", realm = "Realm", faction = "Horde" },
    ["Far-Other"] = { name = "Far", realm = "Other", faction = "Alliance" },
    ["New-Realm"] = { name = "Newbie", realm = "Realm" },
}

function T.test_destinations_same_realm_and_faction()
    local X = load()
    local d = X.Destinations(CHARS, "Alt-Realm")
    local names = {}
    for _, c in ipairs(d) do names[#names + 1] = c.name end
    eq(table.concat(names, ","), "Maltahl,Newbie", "same realm; the other faction and realm left out; faction not seen yet: offered")
end

function T.test_job_creation_and_bound_block()
    local X = load()
    local jobs = {}
    local j = assert(X.Plan(jobs, { item = 1, qty = 5, from = "Alt-Realm", place = "bank", to = "Main-Realm" }, { name = "Linen", bind = 0 }, CHARS))
    eq(#jobs, 1); eq(j.item, 1); eq(j.qty, 5); eq(j.from, "Alt-Realm"); eq(j.place, "bank"); eq(j.to, "Main-Realm"); eq(j.state, "open")
    eq(j.toName, "Maltahl"); eq(j.fromName, "Alt"); eq(j.baseTo, 2, "the receiver has 2 already: done when it has 7")
    local ok, why = X.Plan(jobs, { item = 2, qty = 1, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, { name = "Sword", bound = true }, CHARS)
    eq(ok, nil); eq(why, "Soulbound: it can't be mailed")
    eq(select(2, X.Plan(jobs, { item = 3, qty = 1, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, { name = "Helm", bind = 1 }, CHARS)), "Soulbound: it can't be mailed", "bind on pickup")
    eq(select(2, X.Plan(jobs, { item = 4, qty = 1, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, { name = "Note", bind = 4 }, CHARS)), "Quest items can't be mailed")
    assert(X.Plan(jobs, { item = 5, qty = 1, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, { name = "Boots", bind = 2 }, CHARS), "BoE is fine")
    eq(select(2, X.Plan(jobs, { item = 1, qty = 0, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, {}, CHARS)), "Pick a quantity")
    eq(select(2, X.Plan(jobs, { item = 1, qty = 1, from = "Alt-Realm", place = "bags", to = "Alt-Realm" }, {}, CHARS)), "Pick another character")
    eq(#jobs, 2)
    local g = assert(X.PlanGold(jobs, { gold = 50 * 10000, from = "Alt-Realm", to = "Main-Realm" }, CHARS))
    eq(g.gold, 500000); eq(#jobs, 3)
end

function T.test_mail_batching_to_12()
    local X = load()
    local jobs = {}
    for id = 1, 14 do X.Plan(jobs, { item = id, qty = 1, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, {}, CHARS) end
    X.Plan(jobs, { item = 99, qty = 25, from = "Alt-Realm", place = "bank", to = "Main-Realm" }, {}, CHARS) -- still in the bank: not mailed yet
    X.PlanGold(jobs, { gold = 1000, from = "Alt-Realm", to = "Main-Realm" }, CHARS)
    local function stacks(id) return { { bag = 0, slot = id, count = 1 } } end
    local mails = X.Mails(jobs, "Alt-Realm", stacks)
    eq(#mails, 2, "14 attachments: 12 + 2"); eq(#mails[1].items, 12); eq(#mails[2].items, 2)
    eq(mails[1].to, "Maltahl"); eq(mails[1].subject, "TorporSim: 12 items"); eq(mails[1].postage, 12 * 30, "30c per item")
    eq(mails[1].money, 1000, "the gold rides on the first mail"); eq(mails[2].money, 0)
    -- stacks: the smallest that cover the planned quantity
    local j2 = {}
    X.Plan(j2, { item = 7, qty = 15, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, {}, CHARS)
    local m2 = X.Mails(j2, "Alt-Realm", function() return { { bag = 0, slot = 1, count = 20 }, { bag = 0, slot = 2, count = 10 }, { bag = 1, slot = 1, count = 5 } } end)
    eq(#m2[1].items, 2, "10 + 5"); eq(m2[1].items[1].count + m2[1].items[2].count, 15)
    eq(#X.Mails(j2, "Main-Realm", stacks), 0, "nothing to mail from the receiver")
end

function T.test_tick_off_on_send_and_receive()
    local X = load()
    local jobs = {}
    X.Plan(jobs, { item = 1, qty = 5, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, {}, CHARS)
    X.Plan(jobs, { item = 2, qty = 1, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, {}, CHARS)
    local mails = X.Mails(jobs, "Alt-Realm", function(id) return { { bag = 0, slot = id, count = id == 1 and 5 or 1 } } end)
    local m = mails[1]
    m.before = { [1] = 5, [2] = 1 }
    eq(X.TickSent(jobs, m, function(id) return id == 1 and 0 or 1 end), 1, "only the items that left the bags")
    eq(jobs[1].state, "sent"); eq(jobs[2].state, "open", "item 2 is still in the bags")
    -- receiver: incoming until the items arrive (it had 2)
    eq(X.TickReceived(jobs, "Main-Realm", function() return 4 end, 0), 0); eq(jobs[1].state, "sent")
    eq(X.TickReceived(jobs, "Main-Realm", function() return 7 end, 0), 1); eq(#jobs, 1, "the arrived job is gone")
end

function T.test_todo_lines_on_source_and_receiver()
    local X = load()
    local jobs = {}
    X.Plan(jobs, { item = 1, qty = 3, from = "Alt-Realm", place = "bank", to = "Main-Realm" }, {}, CHARS)
    X.Plan(jobs, { item = 2, qty = 2, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, {}, CHARS)
    X.PlanGold(jobs, { gold = 500000, from = "Alt-Realm", to = "Main-Realm" }, CHARS)
    local coin = function(c) return c .. "c" end
    local src = X.Lines(jobs, "Alt-Realm", coin)
    eq(src[1].text, "Take out of the bank: 3 items"); eq(src[1].kind, "bank")
    eq(src[2].text, "Mail to Maltahl: 5 items and 500000c"); eq(src[2].kind, "mail")
    eq(#X.Lines(jobs, "Main-Realm", coin), 0, "nothing incoming before it is sent")
    for _, j in ipairs(jobs) do j.state = "sent" end
    local rcv = X.Lines(jobs, "Main-Realm", coin)
    eq(rcv[1].text, "Incoming from Alt: 5 items and 500000c (check your mail)")
    eq(#X.Lines(jobs, "Alt-Realm", coin), 0, "sent: off the source's list")
    -- take out of the bank: one stack per click, the job moves to the bags when all is out
    local j = jobs[1]; j.state = "open"
    local nextSlot = X.BankNext(jobs, "Alt-Realm", function() return { { bag = -1, slot = 4, count = 2 }, { bag = 5, slot = 1, count = 1 } } end)
    eq(nextSlot.bag, -1); eq(nextSlot.slot, 4)
    X.OnTaken(j, 2); eq(j.place, "bank"); X.OnTaken(j, 1); eq(j.place, "bags", "all out")
end

return T
