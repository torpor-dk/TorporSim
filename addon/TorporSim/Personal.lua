-- TorporSim: the export's `personal` block (owner 2026-12-09), only with consent "personal" (off by default; /tsim comms personal on|off
-- or the Settings box). The guild site's Me page shows it to this member only. Bags, bank and gold live only here: Export.lua puts
-- false in its place while consent is off and Relay.lua drops it, so only TorporSync's own upload of the export carries it.
-- Each field is read under pcall from its page's own model (Chars, Planner, GearSets, Rep, Armory, Books, Favor, Crafts, Ledger,
-- Butler, Transfer): a missing module loses only its field. Compact summaries with caps, never raw logs.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local P = {}
ns.Personal = P

local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function try(f) local ok, v = pcall(f); if ok then return v end end
local floor, min = math.floor, math.min
local function cap(list, n) local out = {}; for i = 1, min(#list, n) do out[i] = list[i] end return out end
local function slots(t) local out = {}; for k, v in pairs(type(t) == "table" and t or {}) do if num(k) and num(v) then out[tostring(k)] = num(v) end end return out end
P.LIMIT = 56 * 1024

local function me()
    local C, d = ns.Chars, _G.TorporSimDB
    local k = C and C.Key and C.Key()
    return type(d) == "table" and type(d.chars) == "table" and k and type(d.chars[k]) == "table" and d.chars[k] or {}
end
local function pairsOf(list, n)
    local out = {}
    for _, it in ipairs(type(list) == "table" and list or {}) do
        if #out >= n then break end
        if num(it[1]) then out[#out + 1] = { num(it[1]), num(it[2]) or 1 } end
    end
    return out
end

---------------------------------------------------------------- readers
function P.Sets()
    local out = {}
    for _, s in ipairs(ns.GearSets.All()) do
        if #out >= 20 then break end
        if type(s) == "table" then out[#out + 1] = { n = tostring(s.name or "?"), spec = s.spec and tostring(s.spec) or nil, i = slots(s.items) } end
    end
    return out
end
function P.Rep()
    local out = {}
    for _, f in ipairs(ns.Rep.All()) do if #out >= 60 then break end out[#out + 1] = { f.name, f.st, f.cur, f.max } end
    return out
end
-- quests of the armory pack's special chains that this character has done
function P.Quests()
    local A, out, seen = ns.Armory, {}, {}
    local d = A.Data()
    for _, c in ipairs(d and d.quests or {}) do
        for _, s in ipairs(c.s or {}) do
            local q = num(s.q)
            if q and not seen[q] and #out < 300 and A.QuestDone(q) then seen[q] = true; out[#out + 1] = q end
        end
    end
    table.sort(out)
    return out
end
local BOOK = { turned = "done", bag = "bags", bank = "bank", quest = "log", manual = "ticked" }
function P.Books()
    local Bk, out, n = ns.Books, {}, 0
    local books = Bk.Data()
    local st = Bk.Statuses(books)
    for _, b in ipairs(books or {}) do -- pack order, at most 60
        local v = BOOK[st[b.id]]
        if v and n < 60 and not out[tostring(b.id)] then out[tostring(b.id)] = v; n = n + 1 end
    end
    return out
end
-- the Writs tab: today's writs of the plan it shows (Within N days, else Quickest) and the writs done today
function P.Writs()
    local F = ns.Favor
    local c = type(_G.TorporSimCharDB) == "table" and type(_G.TorporSimCharDB.favor) == "table" and _G.TorporSimCharDB.favor or {}
    local goal = c.rgoal or "Honored"
    local done = F.Done()
    local plans = F.WritPlans(F.WritRows(), F.GoalRep(goal, (F.Rep())), done, c.within or 7)
    local p = plans and (plans.within or plans.quickest)
    local today, doneL = {}, {}
    for _, s in ipairs(p and p.take or {}) do if s.day == 1 and #today < 20 then today[#today + 1] = s.w.id end end
    for id in pairs(done) do if num(id) then doneL[#doneL + 1] = num(id) end end
    table.sort(doneL)
    return { goal = goal, today = today, done = doneL }
end

-- Crafts: per profession with data and a skill, what the Prof. levelling page shows (Next Point, Road to 300, what you need)
local function sellPrice(id) return num(select(11, pc((_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo, id))) end
local function stockOf(id)
    local Sh = ns.Shop
    if Sh and Sh.Have then return num(pc(Sh.Have, id)) or 0 end
    return num(pc((_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount, id, true)) or 0
end
local function favKey(rec) return rec.s and ("s" .. rec.s) or tostring(rec.n) end -- Crafts.lua's skip key
function P.Craft(CB, data, prof, sk, known, ranks, env)
    local pd = data.profs[prof]
    local skill = CB.FromSkill(nil, sk)
    local c0 = type(_G.TorporSimCharDB) == "table" and type(_G.TorporSimCharDB.levelUp) == "table" and _G.TorporSimCharDB.levelUp or {}
    local recs = {}
    for _, rec in ipairs(pd.recipes or {}) do recs[#recs + 1] = { rec = rec, learned = CB.WhoKnows(known[prof], rec) == "" } end
    local bc = {}
    local function bd(rec) bc[rec] = bc[rec] or CB.Breakdown(rec, prof, env, ranks); return bc[rec] end
    local function cost(rec) local b = bd(rec); return not b.partial and b.cost or nil end
    local function back(rec)
        local b = bd(rec)
        local v = rec.i and sellPrice(rec.i)
        return math.max(b.gross and (b.gross - b.cut) or 0, (v or 0) * (b.made or 1))
    end
    local seen = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.vendorSeen
    local function learnCost(rec) return CB.LearnCost(rec, ranks, seen, sellPrice) end
    local out = { prof = prof, skill = skill, max = sk.max, next = {}, route = {}, missing = {} }
    for _, r in ipairs((CB.NextPoint(recs, skill, { talents = ranks, cost = cost, back = back, learnCost = learnCost, learnNext = true }))) do
        if #out.next >= 5 then break end
        out.next[#out.next + 1] = { r.rec.i or r.rec.s, r.rec.n, r.colour }
    end
    -- the road as the page plans it: from where it started (kept per profession), to the page's target
    local to = num(c0.to) or 300
    local road = type(c0.road) == "table" and c0.road[prof]
    local from = (type(road) == "table" and road.to == to and (num(road.from) or 0) <= skill) and num(road.from) or skill
    local skips = type(c0.skip) == "table" and c0.skip[prof] or {}
    local makers = CB.Makers(data)
    local deMats = ns.Disenchant and ns.Disenchant.MATS or nil
    local route = CB.Route(recs, { from = from, to = to, cap = sk.max and from <= sk.max and sk.max or nil, ranks = pd.ranks, talents = ranks,
        cost = cost, learnCost = learnCost, vendorRecipes = true, pick = c0.pick or "cost", back = back, ownOnly = c0.ownOnly ~= false,
        foreign = function(rec) return #CB.Foreign(rec, prof, makers, deMats, stockOf) > 0 end,
        specOK = function(rec) return not rec.spec end, skip = function(rec) return skips[favKey(rec)] end })
    local steps = CB.Progress(route.steps, skill, sk.max)
    local left, todo = 0, {}
    for _, st in ipairs(steps) do
        if st.kind == "craft" then
            todo[#todo + 1] = st
            if #out.route < 40 then out.route[#out.route + 1] = { k = "craft", n = st.rec.n, item = st.rec.i, crafts = st.crafts, from = st.from, to = st.to, left = st.left, done = st.done or nil } end
            if not st.done then left = left + (st.leftCost or 0) + (st.learn or 0) end
        elseif st.kind == "train" then
            if #out.route < 40 then out.route[#out.route + 1] = { k = "train", n = st.rank.name, from = st.at, to = st.rank.cap, done = st.done or nil } end
            if not st.done then left = left + (st.rank.fee or 0) end
        end
    end
    local mats = CB.ToGet(todo, { have = stockOf, price = function(id) return (CB.MatPrice(id, env)) end,
        makerOf = function(id) return makers[id] and makers[id][prof] end, makeCost = function(id) return env.crafted(id) end })
    for _, m in ipairs(mats) do if m.toget > 0 and #out.missing < 60 then out.missing[#out.missing + 1] = { m.id, m.need, m.have } end end
    out.cost = not route.unpriced and floor(left + 0.5) or nil
    return out
end
function P.Crafts()
    local CB = ns.Crafts
    local data = CB.Data()
    if not data then return {} end
    local known, skills = CB.Known()
    local ranks = CB.MyRanks()
    local env = CB.Env(data, ranks)
    local names = {}
    for p, sk in pairs(skills) do if data.profs[p] and type(sk) == "table" and num(sk.skill) then names[#names + 1] = p end end
    table.sort(names)
    while #names > 6 do names[#names] = nil end
    local out = {}
    for _, p in ipairs(names) do local ok, c = pcall(P.Craft, CB, data, p, skills[p], known, ranks, env); if ok and c then out[#out + 1] = c end end
    return out
end

-- Ledger: the last 30 days, every character of the account
function P.Ledger()
    local G = ns.Ledger
    local t = num(pc(_G.time)) or os.time()
    local from, to = G.Bounds("30d", t)
    local date = _G.date or os.date
    local function day(d) return date("%Y-%m-%d", G.DayStart(d) + 43200) end
    local tot = G.Totals(from, to)
    local days = {}
    for _, d in ipairs(tot.days) do
        local i, o = 0, 0
        for cat, a in pairs(tot.perDay[d]) do if G.ISIN[cat] then i = i + a else o = o + a end end
        days[#days + 1] = { day(d), i, o }
    end
    local _, m = G.ByMethod(G.Sales(from, to))
    local _, v = G.Visits(from, to)
    local bal = {}
    for _, p in ipairs(G.GoldLine(from, to)) do bal[#bal + 1] = { day(p.day), p.v } end
    local function last(l) local o = {}; for i = math.max(1, #l - 29), #l do o[#o + 1] = l[i] end return o end
    return { days = last(days), method = { crafted = m.crafted, flipped = m.flipped, vendored = m.vendored, farmed = m.farmed, other = m.other },
        mail = { visits = v.n, total = v.total }, bal = last(bal) }
end

-- John's to-do: Sell + Auction (biggest first), Wait; alt = the planned mails to alts (Transfer.lua) of this character
function P.Todo()
    local out = { sell = {}, wait = {}, alt = {} }
    local ok, d = pcall(ns.Butler.ToDoData)
    local secs = ok and type(d) == "table" and d.secs or {}
    local sell = {}
    for _, k in ipairs({ "sell", "auction" }) do for _, it in ipairs(secs[k] and secs[k].items or {}) do sell[#sell + 1] = it end end
    table.sort(sell, function(a, b) local x, y = (a.each or 0) * (a.n or 1), (b.each or 0) * (b.n or 1); if x ~= y then return x > y end return a.id < b.id end)
    for _, it in ipairs(cap(sell, 30)) do out.sell[#out.sell + 1] = { it.id, it.n, floor((num(it.each) or 0) + 0.5) } end
    for _, it in ipairs(cap(secs.wait and secs.wait.items or {}, 30)) do out.wait[#out.wait + 1] = { it.id, it.n, floor((num(it.each) or 0) + 0.5) } end
    local X = ns.Transfer
    if X then
        local mine = X.Me()
        for _, j in ipairs(X.DB()) do
            if #out.alt >= 30 then break end
            if j.from == mine and j.state == "open" and num(j.item) then out.alt[#out.alt + 1] = { num(j.item), num(j.qty) or 1, tostring(j.toName or j.to or "?") } end
        end
    end
    return out
end

-- {"id": [name, quality]} for the ids the client knows
function P.Names(p)
    local info = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    local out, seen = {}, {}
    local function add(id)
        id = num(id)
        if not id or seen[id] then return end
        seen[id] = true
        local n, _, q = pc(info, id)
        if type(n) == "string" and n ~= "" then out[tostring(id)] = { n, num(q) or 1 } end
    end
    for _, k in ipairs({ "bags", "bank" }) do for _, it in ipairs(p[k] or {}) do add(it[1]) end end
    for _, k in ipairs({ "sell", "wait", "alt" }) do for _, it in ipairs(p.todo and p.todo[k] or {}) do add(it[1]) end end
    for _, c in ipairs(p.crafts or {}) do for _, m in ipairs(c.missing or {}) do add(m[1]) end end
    for _, id in pairs(p.plan or {}) do add(id) end
    for _, s in ipairs(p.sets or {}) do for _, id in pairs(s.i or {}) do add(id) end end
    return next(out) and out or nil
end

-- over `limit` bytes of JSON: names go first, then the bank shrinks, then the bags, then the crafts' routes, then their missing lists
function P.Fit(p, limit)
    limit = limit or P.LIMIT
    local function size() local l = p.lists; p.lists = nil; local n = #ns.Json.encode(p); p.lists = l; return n end -- the lists are not trimmed: they never count
    if size() <= limit then return p end
    p.names = nil
    for _, k in ipairs({ "bank", "bags" }) do
        local l = p[k] or {}
        while #l > 0 and size() > limit do for _ = 1, min(10, #l) do l[#l] = nil end end
    end
    for _, k in ipairs({ "route", "missing" }) do
        if size() <= limit then break end
        for _, c in ipairs(p.crafts or {}) do c[k] = nil end
    end
    return p
end

function P.Export()
    local e = me()
    local p = { v = 1, at = num(pc(_G.time)) or os.time() }
    p.money = num(e.money) or num(pc(_G.GetMoney))
    p.bags, p.bank, p.bankAt = pairsOf(e.bags, 200), pairsOf(e.bank, 300), num(e.bankAt)
    local c = type(_G.TorporSimCharDB) == "table" and _G.TorporSimCharDB or {}
    p.plan = slots(c.planner)
    p.sets = try(P.Sets)
    p.rep = try(P.Rep)
    p.quests = try(P.Quests)
    p.books = try(P.Books)
    p.writs = try(P.Writs)
    p.crafts = try(P.Crafts)
    p.ledger = try(P.Ledger)
    p.todo = try(P.Todo)
    p.lists = try(function() return ns.MyLists.Export() end) -- the Shopping and Plan-to-sell lists (MyLists.lua: the site's Me > Gold)
    p.rolls = try(function() return ns.Rolls.Export() end) -- your loot rolls per run with John's verdict (Rolls.lua; not for John's training)
    p.names = try(function() return P.Names(p) end)
    return P.Fit(p)
end

-- consent off: the export's personal is {off = T}, T = when it went off (TorporSimDB.comms.personalOffAt; the site deletes only what
-- it captured at or before T, so a stale alt copy cannot wipe data sent after consent came back). Cleared while consent is on.
local function comms()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.comms) ~= "table" then d.comms = {} end
    return d.comms
end
function P.Off()
    local c = comms()
    if not num(c.personalOffAt) then c.personalOffAt = num(pc(_G.time)) or os.time() end
    return { off = c.personalOffAt }
end
-- no cached export of any character of the account (TorporSimDB.chars[k].charJson, what TorporSync and /tsim all upload) keeps a
-- personal block or the old false: rewritten with {off = T}; one that does not decode is dropped (the next logout writes it again)
function P.Scrub()
    if ns.Consent and ns.Consent.Get("personal") then comms().personalOffAt = nil; return end
    local m = P.Off()
    local d = _G.TorporSimDB
    for _, e in pairs(type(d) == "table" and type(d.chars) == "table" and d.chars or {}) do
        local j = type(e) == "table" and e.charJson
        if type(j) == "string" and j:find('"personal":', 1, true) then
            local ok, t = pcall(function() return ns.JsonDecode(j) end)
            if not (ok and type(t) == "table") then e.charJson = nil
            elseif not (type(t.personal) == "table" and t.personal.off == m.off and next(t.personal, next(t.personal)) == nil) then
                t.personal = m; e.charJson = ns.Json.encode(t)
            end
        end
    end
end
if ns.On then ns.On("CONSENT", P.Scrub) end
if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        pcall(f.RegisterEvent, f, "PLAYER_LOGIN")
        f:SetScript("OnEvent", function(self) self:UnregisterEvent("PLAYER_LOGIN"); pcall(P.Scrub) end)
    end)
end

---------------------------------------------------------------- settings box (Settings.lua build, under the guild prices box)
function P.SettingsRow(parent, y)
    local C = ns.Consent
    local cb = _G.CreateFrame("CheckButton", "TorporSimOptPersonal", parent, "InterfaceOptionsCheckButtonTemplate")
    cb:SetPoint("TOPLEFT", 16, y)
    local t = cb.Text or _G.TorporSimOptPersonalText
    if t then t:SetText(L["Show my bags, gold and plans on my Me page (only me)"]) end
    local function on() return C and C.Get("personal") or false end
    cb:SetScript("OnClick", function(self) if C then C.Set("personal", self:GetChecked() and true or false) end end)
    cb:SetScript("OnShow", function(self) self:SetChecked(on()) end)
    cb:SetChecked(on())
    return 28
end

return P
