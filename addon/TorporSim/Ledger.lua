-- TorporSim: the gold ledger (owner 2026-12-09): where gold came from and went, mailbox visits, what you bought, and profit by
-- method (crafted / flipped / vendored / farmed / other) with each item's provenance (FIFO: looted, bought or crafted).
-- Layout and wording are our own; the tab set follows another addon's screenshots (patterns only, no code, text or sounds).
-- TorporSimDB.ledger:
--   ev     = raw money events {t, c = "Name-Realm", k = category, a = copper (positive)}, the last 14 days
--   days   = {[c] = {[local day] = {[category] = copper}}}, kept forever (a few categories per character-day)
--   bal    = {[c] = {[local day] = money at the end of that day}} (the TOTAL GOLD line)
--   visits = mailbox visits {t, c, total, src = {[category] = copper}, sales = {{id, name, q, a}}, expired, read}, newest 500
--   bought = auction buys {t, c, id, name, q, paid} (from the "Auction won" invoices), newest 2,000
--   vsales = vendor sales {t, c, id, q, a, m, cost}, newest 2,000
--   lots   = {[id] = {{s = "loot" | "bought" | "crafted", q, u = unit cost | nil, p = profession}}}: FIFO provenance per item
-- Money: PLAYER_MONEY deltas, attributed by what is open or just happened (G.Attribute): merchant (repair after RepairAllItems),
-- quest turn-in, loot money, trade, flight map, trainer, mailbox (money taken: auction sale vs other by the mail; postage/COD),
-- auction house (deposit after posting, else a buy). Anything else: Other. Gold mailed between your own characters (sender or
-- recipient is one of yours) is neither income nor spending.
-- Chat lines (loot, "You create:") are the client's global strings, else English. ponytail: other locales without the globals
-- record no loot/craft provenance (sales then show "no cost known").
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local G = {}
ns.Ledger = G

local floor, max, min = math.floor, math.max, math.min
local DAY = 86400
G.KEEP_DAYS, G.VISITS_MAX, G.LIST_MAX, G.LOTS_MAX = 14, 500, 2000, 40
local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function now() return num(pc(_G.time)) or os.time() end
local function date(fmt, t) return (_G.date or os.date)(fmt, t) end

G.IN = { { "vendor", "Vendor sales" }, { "auction", "Auction sales" }, { "quest", "Quests" }, { "mail", "Mail" }, { "loot", "Loot" },
    { "trade", "Trades" }, { "otherIn", "Other" } }
G.OUT = { { "training", "Training" }, { "postage", "Mail (postage and COD)" }, { "ahbuy", "Auction buys" }, { "vendorbuy", "Vendor buys" },
    { "repair", "Repairs" }, { "flight", "Flights" }, { "deposit", "Auction deposits" }, { "otherOut", "Other" } }
G.ISIN = {}
for _, c in ipairs(G.IN) do G.ISIN[c[1]] = true end
G.COLOR = { vendor = { 0.62, 0.66, 0.74 }, auction = { 0.94, 0.73, 0.22 }, quest = { 0.40, 0.70, 1.00 }, mail = { 0.75, 0.55, 0.95 },
    loot = { 0.30, 0.86, 0.42 }, trade = { 0.30, 0.80, 0.80 }, otherIn = { 0.55, 0.55, 0.55 },
    training = { 0.40, 0.70, 1.00 }, postage = { 0.75, 0.55, 0.95 }, ahbuy = { 0.94, 0.53, 0.12 }, vendorbuy = { 0.62, 0.66, 0.74 },
    repair = { 0.86, 0.30, 0.30 }, flight = { 0.30, 0.80, 0.80 }, deposit = { 0.80, 0.65, 0.30 }, otherOut = { 0.45, 0.45, 0.45 } }

---------------------------------------------------------------- store
function G.DB()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.ledger) ~= "table" then d.ledger = {} end
    local l = d.ledger
    for _, k in ipairs({ "ev", "days", "bal", "visits", "bought", "vsales", "lots", "chars", "opt" }) do if type(l[k]) ~= "table" then l[k] = {} end end
    if l.opt.popup == nil then l.opt.popup = true end
    if l.opt.sound == nil then l.opt.sound = true end
    return l
end
local function realm() return pc(_G.GetRealmName) or "?" end
function G.Me()
    local n, r = pc(_G.UnitFullName, "player")
    return (n or pc(_G.UnitName, "player") or "?") .. "-" .. ((r and r ~= "") and r or realm())
end
-- local calendar day number (the "Today" range is the player's day, not UTC)
local tzCache = {}
function G.TZ(t)
    local h = floor(t / 3600)
    if tzCache[h] then return tzCache[h] end
    local l, u = date("*t", t), date("!*t", t)
    local off = (l.hour - u.hour) * 3600 + (l.min - u.min) * 60
    if l.year ~= u.year then off = off + (l.year > u.year and DAY or -DAY)
    elseif l.yday ~= u.yday then off = off + (l.yday > u.yday and DAY or -DAY) end
    tzCache[h] = off
    return off
end
function G.Day(t) return floor((t + G.TZ(t)) / DAY) end
function G.DayStart(d) local t = d * DAY; return t - G.TZ(t) end

-- your characters: everyone the addon has seen (Chars.lua's list + the ledger's own), by "Name-Realm" and by bare name
function G.IsOwn(name)
    if type(name) ~= "string" or name == "" then return false end
    local l = G.DB()
    local base = name:match("^[^-]+")
    local function test(k) local b = tostring(k):match("^[^-]+"); return k == name or (not name:find("-", 1, true) and b == base) end
    for k in pairs(l.chars) do if test(k) then return true end end
    for k in pairs(type(_G.TorporSimDB.chars) == "table" and _G.TorporSimDB.chars or {}) do if test(k) then return true end end
    return false
end

---------------------------------------------------------------- money attribution (pure; ctx is the event state)
-- ctx: merchant, trade, taxi, trainer, mailbox, ah (windows open) and times of the last repair, quest, loot money, auction post,
-- own-character send; mailQ = money taken from mails, in order {money, kind = "auction" | "own" | "mail", sale}.
-- -> category ("own" = between your characters: not counted), the matching mail entry
local function recent(x, t) return x and t - x <= 3 end
function G.Attribute(delta, ctx, t)
    if not delta or delta == 0 then return nil end
    if delta > 0 then
        if ctx.mailbox then
            local q, pick = ctx.mailQ or {}, nil
            for i, m in ipairs(q) do if m.money == delta then pick = table.remove(q, i); break end end
            if not pick and #q > 0 then pick = table.remove(q, 1) end
            if pick then return pick.kind == "auction" and "auction" or pick.kind == "own" and "own" or "mail", pick end
            return "mail"
        end
        if ctx.trade then return "trade" end
        if recent(ctx.quest, t) then return "quest" end
        if recent(ctx.loot, t) then return "loot" end
        if ctx.merchant then return "vendor" end
        return "otherIn"
    end
    if ctx.mailbox then return recent(ctx.sendOwn, t) and "own" or "postage" end
    if ctx.merchant then return recent(ctx.repair, t) and "repair" or "vendorbuy" end
    if ctx.taxi then return "flight" end
    if ctx.trainer then return "training" end
    if ctx.ah then return recent(ctx.post, t) and "deposit" or "ahbuy" end
    return "otherOut"
end

-- one money event: raw (14 days) + the day's total; own-character transfers are left out
function G.Record(cat, amt, t, c)
    if not cat or cat == "own" or not amt or amt <= 0 then return end
    local l = G.DB()
    c = c or G.Me()
    l.ev[#l.ev + 1] = { t = t, c = c, k = cat, a = amt }
    local cut, drop = t - G.KEEP_DAYS * DAY, 0
    while l.ev[drop + 1] and l.ev[drop + 1].t < cut do drop = drop + 1 end
    if drop > 0 then local keep = {}; for i = drop + 1, #l.ev do keep[#keep + 1] = l.ev[i] end; l.ev = keep end
    local dc = l.days[c] or {}; l.days[c] = dc
    local d = G.Day(t)
    local e = dc[d] or {}; dc[d] = e
    e[cat] = (e[cat] or 0) + amt
end
function G.Balance(money, t, c)
    if not num(money) then return end
    local l = G.DB()
    c = c or G.Me()
    l.chars[c] = true
    local b = l.bal[c] or {}; l.bal[c] = b
    b[G.Day(t)] = money
end

---------------------------------------------------------------- ranges and totals
G.RANGES = { { "session", "Session" }, { "today", "Today" }, { "7d", "7d" }, { "30d", "30d" }, { "3m", "3m" }, { "year", "Year" }, { "all", "All" }, { "pick", "Pick dates" } }
-- -> from, to (unix). pick = {from, to} (unix days start/end)
function G.Bounds(key, t, session, pick)
    t = t or now()
    local today = G.DayStart(G.Day(t))
    if key == "session" then return session or today, t end
    if key == "today" then return today, t end
    if key == "7d" then return today - 6 * DAY, t end
    if key == "30d" then return today - 29 * DAY, t end
    if key == "3m" then return today - 89 * DAY, t end
    if key == "year" then return today - 364 * DAY, t end
    if key == "pick" and type(pick) == "table" and pick[1] then return pick[1], pick[2] or t end
    return 0, t
end
-- "2026-12-01" -> unix start of that local day
function G.ParseDate(s)
    local y, m, d = tostring(s or ""):match("^%s*(%d%d%d%d)%-(%d%d?)%-(%d%d?)%s*$")
    if not y then return nil end
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    if m < 1 or m > 12 or d < 1 or d > 31 then return nil end
    -- days since 1970-01-01 of a civil date (H. Hinnant's days_from_civil)
    if m <= 2 then y = y - 1 end
    local era = floor(y / 400)
    local yoe = y - era * 400
    local doy = floor((153 * (m + (m > 2 and -3 or 9)) + 2) / 5) + d - 1
    return G.DayStart(era * 146097 + yoe * 365 + floor(yoe / 4) - floor(yoe / 100) + doy - 719468)
end
local function inScope(c, char) return not char or c == char end
-- -> {in = {[cat] = copper}, out = {...}, inSum, outSum, net, perDay = {[day] = {[cat] = copper}}, days = sorted day list}
-- Session (from inside the last 14 days, not on a day edge): the raw events; else the day totals
function G.Totals(from, to, char, exact)
    local l = G.DB()
    local r = { ["in"] = {}, out = {}, inSum = 0, outSum = 0, perDay = {} }
    local function add(cat, a, d)
        local side = G.ISIN[cat] and r["in"] or r.out
        side[cat] = (side[cat] or 0) + a
        if G.ISIN[cat] then r.inSum = r.inSum + a else r.outSum = r.outSum + a end
        local pd = r.perDay[d] or {}; r.perDay[d] = pd
        pd[cat] = (pd[cat] or 0) + a
    end
    if exact then
        for _, e in ipairs(l.ev) do if e.t >= from and e.t <= to and inScope(e.c, char) then add(e.k, e.a, G.Day(e.t)) end end
    else
        local d0, d1 = G.Day(from), G.Day(to)
        for c, dc in pairs(l.days) do
            if inScope(c, char) then for d, e in pairs(dc) do if d >= d0 and d <= d1 then for cat, a in pairs(e) do add(cat, a, d) end end end end
        end
    end
    r.net = r.inSum - r.outSum
    r.days = {}
    for d in pairs(r.perDay) do r.days[#r.days + 1] = d end
    table.sort(r.days)
    return r
end
-- the TOTAL GOLD line: {day, copper} for each day from..to, each character's last known balance carried forward
function G.GoldLine(from, to, char)
    local l = G.DB()
    local d0, d1 = G.Day(from), G.Day(to)
    local out = {}
    local chars = {}
    for c, b in pairs(l.bal) do if inScope(c, char) then chars[#chars + 1] = b end end
    if #chars == 0 then return out end
    local first
    for _, b in ipairs(chars) do for d in pairs(b) do if not first or d < first then first = d end end end
    d0 = max(d0, first or d1)
    if d1 - d0 > 400 then d0 = d1 - 400 end -- ponytail: a year+ of daily points is plenty for a line 600 px wide
    for d = d0, d1 do
        local sum, any = 0, false
        for _, b in ipairs(chars) do
            local v
            for k = d, (first or d) , -1 do if b[k] then v = b[k]; break end end
            if v then sum, any = sum + v, true end
        end
        if any then out[#out + 1] = { day = d, v = sum } end
    end
    return out
end

---------------------------------------------------------------- provenance (FIFO per item)
function G.AddLot(id, src, q, u, prof)
    id, q = num(id), num(q)
    if not id or not q or q <= 0 then return end
    local l = G.DB()
    local lots = l.lots[id] or {}; l.lots[id] = lots
    local last = lots[#lots]
    if last and last.s == src and last.u == u and last.p == prof then last.q = last.q + q
    else lots[#lots + 1] = { s = src, q = q, u = u, p = prof } end
    while #lots > G.LOTS_MAX do table.remove(lots, 1) end
end
local METHOD = { loot = "farmed", bought = "flipped", crafted = "crafted" }
-- takes q units, oldest first -> {m = method of most of them, cost = copper (nil when any unit has no known cost), prof}
function G.Take(id, q)
    id, q = num(id), num(q) or 1
    local lots = id and G.DB().lots[id] or {}
    local left, cost, known, by = q, 0, true, {}
    local prof
    while left > 0 and lots[1] do
        local x = lots[1]
        local n = min(left, x.q)
        x.q, left = x.q - n, left - n
        by[x.s] = (by[x.s] or 0) + n
        if x.u then cost = cost + x.u * n else known = false end
        if x.s == "crafted" then prof = prof or x.p end
        if x.q <= 0 then table.remove(lots, 1) end
    end
    if left > 0 then known = false; by.none = (by.none or 0) + left end
    local best, bn = "none", -1
    for s, n in pairs(by) do if n > bn or (n == bn and s < best) then best, bn = s, n end end
    return { m = METHOD[best] or "other", cost = known and floor(cost + 0.5) or nil, prof = best == "crafted" and prof or nil }
end

-- an "Auction won" invoice (PriceHistory.ReadMail): a buy and a lot at what was paid
function G.Bought(r)
    if type(r) ~= "table" then return end
    local l = G.DB()
    local q = num(r.q) or 1
    l.bought[#l.bought + 1] = { t = r.at or now(), c = r.c or G.Me(), id = r.id, name = r.name, q = q, paid = num(r.paid) or 0 }
    while #l.bought > G.LIST_MAX do table.remove(l.bought, 1) end
    if r.id then G.AddLot(r.id, "bought", q, floor((num(r.paid) or 0) / q + 0.5)) end
end
function G.VendorSale(id, q, amt, t, c)
    local l = G.DB()
    local tk = G.Take(id, q)
    l.vsales[#l.vsales + 1] = { t = t or now(), c = c or G.Me(), id = num(id), q = num(q) or 1, a = num(amt) or 0, m = "vendored", cost = tk.cost }
    while #l.vsales > G.LIST_MAX do table.remove(l.vsales, 1) end
end

---------------------------------------------------------------- sales (AH from PriceHistory + vendor), aggregates
-- -> {t, c, id, name, q, gross, net, m, prof, cost, kind = "ah" | "vendor", r = the record}, oldest first
G.CUT = 0.05
function G.Sales(from, to, char)
    local out = {}
    local P = ns.PriceHistory
    for _, x in ipairs(P and P.DB().sales or {}) do
        if x.k == "sold" and x.at >= from and x.at <= to and inScope(x.c, char) then
            local q = x.q or 1
            local gross = (x.u or 0) * q
            out[#out + 1] = { t = x.at, c = x.c, id = x.id, name = x.name, q = q, gross = gross, net = num(x.money) or floor(gross * (1 - G.CUT) + 0.5),
                m = x.m or "other", prof = x.prof, cost = x.cost, kind = "ah", r = x }
        end
    end
    for _, x in ipairs(G.DB().vsales) do
        if x.t >= from and x.t <= to and inScope(x.c, char) then
            out[#out + 1] = { t = x.t, c = x.c, id = x.id, q = x.q, gross = x.a, net = x.a, m = "vendored", cost = x.cost, kind = "vendor", r = x }
        end
    end
    table.sort(out, function(a, b) return a.t < b.t end)
    return out
end
local function key(s) return s.id or s.name or "?" end

-- profit by method: groups (one per crafting profession, Flipped, Vendored, Farmed, Other) with item rows
G.METHODS = { { "flipped", "Flipped" }, { "vendored", "Vendored" }, { "farmed", "Farmed" }, { "other", "Other sales" } }
function G.ByMethod(sales)
    local groups, gi = {}, {}
    local tot = { ["in"] = 0, cost = 0, profit = 0, noCost = 0, n = #sales, crafted = 0, flipped = 0, vendored = 0, farmed = 0, other = 0 }
    for _, s in ipairs(sales) do
        local gk = s.m == "crafted" and ("prof:" .. tostring(s.prof or "?")) or s.m
        local g = gi[gk]
        if not g then
            local label = s.m == "crafted" and tostring(s.prof or "Crafted") or nil
            for _, m in ipairs(G.METHODS) do if m[1] == gk then label = m[2] end end
            g = { key = gk, label = label or gk, m = s.m, n = 0, ["in"] = 0, cost = 0, profit = 0, items = {}, ii = {} }
            gi[gk] = g; groups[#groups + 1] = g
        end
        local it = g.ii[key(s)]
        if not it then it = { id = s.id, name = s.name, n = 0, ["in"] = 0, cost = 0, profit = 0, noCost = 0 }; g.ii[key(s)] = it; g.items[#g.items + 1] = it end
        local p = s.net - (s.cost or 0)
        for _, x in ipairs({ g, it }) do x.n, x["in"], x.cost, x.profit = x.n + s.q, x["in"] + s.net, x.cost + (s.cost or 0), x.profit + p end
        if not s.cost then it.noCost = it.noCost + 1; tot.noCost = tot.noCost + 1 end
        tot["in"], tot.cost, tot.profit = tot["in"] + s.net, tot.cost + (s.cost or 0), tot.profit + p
        local mk = tot[s.m] and s.m or "other"
        tot[mk] = tot[mk] + p
    end
    local order = { flipped = 2, vendored = 3, farmed = 4, other = 5 }
    table.sort(groups, function(a, b)
        local oa, ob = order[a.key] or 1, order[b.key] or 1
        if oa ~= ob then return oa < ob end
        return a.label < b.label
    end)
    for _, g in ipairs(groups) do table.sort(g.items, function(a, b) return a.profit > b.profit end); g.ii = nil end
    return groups, tot
end
-- one item's income by method (the Stats page's "Last 30 Days by Method")
function G.ItemByMethod(id, from, to)
    local out = { crafted = { n = 0, ["in"] = 0 }, flipped = { n = 0, ["in"] = 0 }, farmed = { n = 0, ["in"] = 0 }, vendored = { n = 0, ["in"] = 0 }, other = { n = 0, ["in"] = 0 } }
    for _, s in ipairs(G.Sales(from, to or now())) do
        if s.id == id then local o = out[s.m] or out.other; o.n, o["in"] = o.n + s.q, o["in"] + s.net end
    end
    return out
end

-- by item: {rank, id, name, sold (qty), sales (count), in, each, last}, by income
function G.ByItem(sales)
    local rows, ix = {}, {}
    for _, s in ipairs(sales) do
        local r = ix[key(s)]
        if not r then r = { id = s.id, name = s.name, sold = 0, sales = 0, ["in"] = 0, last = 0 }; ix[key(s)] = r; rows[#rows + 1] = r end
        r.sold, r.sales, r["in"], r.last = r.sold + s.q, r.sales + 1, r["in"] + s.net, max(r.last, s.t)
    end
    table.sort(rows, function(a, b) if a["in"] ~= b["in"] then return a["in"] > b["in"] end return (a.id or 0) < (b.id or 0) end)
    for i, r in ipairs(rows) do r.rank, r.each = i, r.sold > 0 and r["in"] / r.sold or 0 end
    return rows
end

-- bought: rows and the cards (spent, items bought in N buys, most bought)
function G.BoughtRows(from, to, char, query, nameOf)
    local rows, by = {}, {}
    local s = { spent = 0, items = 0, buys = 0 }
    query = (query or ""):lower()
    for _, b in ipairs(G.DB().bought) do
        if b.t >= from and b.t <= to and inScope(b.c, char) then
            local n = (nameOf and b.id and nameOf(b.id)) or b.name or ("#" .. tostring(b.id))
            if query == "" or tostring(n):lower():find(query, 1, true) then
                rows[#rows + 1] = { t = b.t, c = b.c, id = b.id, name = n, q = b.q, paid = b.paid, each = b.q > 0 and b.paid / b.q or 0 }
                s.spent, s.items, s.buys = s.spent + b.paid, s.items + b.q, s.buys + 1
                local k = b.id or n
                by[k] = by[k] or { id = b.id, name = n, q = 0 }
                by[k].q = by[k].q + b.q
            end
        end
    end
    for _, x in pairs(by) do if not s.most or x.q > s.most.q then s.most = x end end
    table.sort(rows, function(a, b) return a.t > b.t end)
    return rows, s
end

---------------------------------------------------------------- mailbox visits
function G.VisitStart(t, c) G.visit = { t = t or now(), c = c or G.Me(), total = 0, src = {}, sales = {}, expired = 0, read = 0 }; return G.visit end
function G.VisitMoney(cat, amt, sale)
    local v = G.visit
    if not v or not cat or cat == "own" then return end
    v.total = v.total + amt
    v.src[cat] = (v.src[cat] or 0) + amt
    if cat == "auction" and sale then v.sales[#v.sales + 1] = { id = sale.id, name = sale.name, q = sale.q or 1, a = amt } end
end
-- ends the visit: kept when it brought anything in or ended any auction -> the visit
function G.VisitEnd()
    local v = G.visit
    G.visit = nil
    if not v or (v.total <= 0 and #v.sales == 0 and v.expired == 0) then return nil end
    local l = G.DB()
    l.visits[#l.visits + 1] = v
    while #l.visits > G.VISITS_MAX do table.remove(l.visits, 1) end
    return v
end
function G.Best(v)
    local b
    for _, s in ipairs(v and v.sales or {}) do if not b or s.a > b.a then b = s end end
    return b
end
-- visits in range, newest first; best = the biggest haul (flagged); footer numbers
function G.Visits(from, to, char)
    local rows, best, total = {}, nil, 0
    for _, v in ipairs(G.DB().visits) do
        if v.t >= from and v.t <= to and inScope(v.c, char) then
            rows[#rows + 1] = v
            total = total + v.total
            if not best or v.total > best.total then best = v end
        end
    end
    table.sort(rows, function(a, b) return a.t > b.t end)
    for _, v in ipairs(rows) do v.isBest = (v == best) or nil end
    return rows, { n = #rows, total = total, best = best }
end
-- the "Everything" panel over a range (AH outcomes + visits)
function G.Everything(from, to, char)
    local P = ns.PriceHistory
    local e = { sold = 0, expired = 0, takenIn = 0, cut = 0, profit = 0, costed = 0, sales = 0, items = 0, read = 0 }
    local seen = {}
    for _, x in ipairs(P and P.DB().sales or {}) do
        if x.at >= from and x.at <= to and inScope(x.c, char) then
            if x.k == "sold" then
                local q = x.q or 1
                local gross = (x.u or 0) * q
                local net = num(x.money) or floor(gross * (1 - G.CUT) + 0.5)
                e.sold, e.sales = e.sold + q, e.sales + 1
                e.takenIn, e.cut = e.takenIn + net, e.cut + max(0, gross - net)
                e.profit = e.profit + net - (x.cost or 0)
                if x.cost then e.costed = e.costed + 1 end
                local k = x.id or x.name
                if k and not seen[k] then seen[k] = true; e.items = e.items + 1 end
            elseif x.k == "expired" then e.expired = e.expired + 1 end
        end
    end
    local ended = e.sales + e.expired
    e.pct = ended > 0 and e.sales / ended or nil
    e.avg = e.sales > 0 and e.takenIn / e.sales or nil
    for _, v in ipairs(G.DB().visits) do if v.t >= from and v.t <= to and inScope(v.c, char) then e.read = e.read + (v.read or 0) end end
    return e
end
function G.Chars()
    local l, set, out = G.DB(), {}, {}
    for c in pairs(l.chars) do set[c] = true end
    for c in pairs(l.days) do set[c] = true end
    for c in pairs(set) do out[#out + 1] = c end
    table.sort(out)
    return out
end

---------------------------------------------------------------- the popup's count-up (pure)
-- ease-out cubic from 0 to total over dur seconds; exactly total at the end
function G.CountUp(total, el, dur)
    dur = dur or 1.5
    if el >= dur then return total end
    local x = 1 - el / dur
    return floor(total * (1 - x * x * x))
end
-- a ticker: :Tick(dt) -> value; onDone runs once, right after the value reaches the total
function G.Counter(total, dur, onDone)
    local c = { el = 0, done = false, v = 0 }
    function c.Tick(dt)
        if c.done then return total end
        c.el = c.el + (dt or 0)
        c.v = G.CountUp(total, c.el, dur)
        if c.v == total and c.el >= (dur or 1.5) then c.done = true; if onDone then onDone() end end
        return c.v
    end
    return c
end
-- the coin sound once (a built-in game sound; off in the ledger's options)
G.SOUND = 120 -- SOUNDKIT.LOOT_WINDOW_COIN_SOUND
function G.Ding()
    if not G.DB().opt.sound then return false end
    local K = _G.SOUNDKIT
    pc(_G.PlaySound, (K and K.LOOT_WINDOW_COIN_SOUND) or G.SOUND, "SFX")
    return true
end

---------------------------------------------------------------- the client
local ctx = { mailQ = {} }
G.ctx = ctx
local money
local function pat(fmt, fallback)
    fmt = type(fmt) == "string" and fmt or fallback
    return "^" .. fmt:gsub("([%%%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"):gsub("%%%%s", "(.+)"):gsub("%%%%d", "(%%d+)") .. "$"
end
local function linkId(s) return num(tostring(s or ""):match("item:(%d+)")) end
-- crafted cost per unit: the recipe's reagents at today's prices (Crafts' breakdown), and its profession
function G.CraftCost(id)
    local CB = ns.Crafts
    local data = CB and CB.Data and pc(CB.Data)
    if not data then return nil end
    local ranks = CB.MyRanks and pc(CB.MyRanks)
    local env
    for pname, pd in pairs(data.profs or {}) do
        for _, rec in ipairs(pd.recipes or {}) do
            if rec.i == id then
                env = env or CB.Env(data, ranks)
                local b = CB.Breakdown(rec, pname, env, ranks)
                return (not b.partial and b.made > 0) and floor(b.cost / b.made + 0.5) or nil, pname
            end
        end
    end
end
-- a loot-channel line: loot -> lot "loot" (cost 0), "You create:" -> lot "crafted" at the mats' cost now
function G.LootLine(msg)
    if type(msg) ~= "string" then return end
    local tries = {
        { _G.LOOT_ITEM_SELF_MULTIPLE, "You receive loot: %sx%d.", "loot" }, { _G.LOOT_ITEM_SELF, "You receive loot: %s.", "loot" },
        { _G.LOOT_ITEM_CREATED_SELF_MULTIPLE, "You create: %sx%d.", "crafted" }, { _G.LOOT_ITEM_CREATED_SELF, "You create: %s.", "crafted" },
    }
    for _, x in ipairs(tries) do
        local link, n = msg:match(pat(x[1], x[2]))
        local id = link and linkId(link)
        if id then
            local q = num(n) or 1
            if x[3] == "crafted" then local u, prof = (G.craftCost or G.CraftCost)(id); G.AddLot(id, "crafted", q, u, prof)
            else G.AddLot(id, "loot", q, 0) end
            return x[3], id, q
        end
    end
end

-- a mail about to give its money (TakeInboxMoney / AutoLootMailItem): what kind of money it is
function G.MailTake(i)
    local _, _, sender, subject, m = pc(_G.GetInboxHeaderInfo, i)
    m = num(m) or 0
    if G.visit then G.visit.read = G.visit.read + 1 end
    if m <= 0 then return end
    local inv, iname, _, _, _, _, _, _, _, count = pc(_G.GetInboxInvoiceInfo, i)
    local kind, sale = "mail", nil
    if inv == "seller" then
        kind = "auction"
        local _, link = pc(_G.GetItemInfo, iname or "")
        sale = { name = iname, q = num(count) or 1, id = linkId(link) }
    elseif G.IsOwn(sender) then kind = "own" end
    ctx.mailQ[#ctx.mailQ + 1] = { money = m, kind = kind, sale = sale, subject = subject }
end

function G.OnMoney(t)
    t = t or now()
    local m = num(pc(_G.GetMoney))
    if not m then return end
    if money then
        local delta = m - money
        local cat, mail = G.Attribute(delta, ctx, t)
        if cat then
            G.Record(cat, math.abs(delta), t)
            if ctx.mailbox and delta > 0 then G.VisitMoney(cat, delta, mail and mail.sale) end
        end
    end
    money = m
    G.Balance(m, t)
end

-- the popup after collecting auction money: when the mailbox closes, or when the last AH sale mail with money is taken
local function ahMoneyLeft()
    for i = 1, num(pc(_G.GetInboxNumItems)) or 0 do
        local _, _, _, _, m = pc(_G.GetInboxHeaderInfo, i)
        if (num(m) or 0) > 0 and pc(_G.GetInboxInvoiceInfo, i) == "seller" then return true end
    end
    return false
end
function G.MaybePopup(v, closing)
    if not v or v.shown or (v.src.auction or 0) <= 0 or not G.DB().opt.popup then return false end
    if not closing and ahMoneyLeft() then return false end
    v.shown = true
    if ns.LedgerView and ns.LedgerView.Popup then pcall(ns.LedgerView.Popup, v) end
    return true
end
-- PriceHistory.ReadMail's new records: expired auctions count in the visit
function G.OnMailRecords(list)
    if not G.visit then return end
    for _, r in ipairs(list or {}) do if type(r) == "table" and r.k == "expired" then G.visit.expired = G.visit.expired + 1 end end
end

local H = {}
H.PLAYER_ENTERING_WORLD = function() money = num(pc(_G.GetMoney)); G.session = G.session or now(); G.Balance(money, now()) end
H.PLAYER_MONEY = function() G.OnMoney() end
H.MERCHANT_SHOW = function() ctx.merchant = true end
H.MERCHANT_CLOSED = function() ctx.merchant = false end
H.TRADE_SHOW = function() ctx.trade = true end
H.TRADE_CLOSED = function() local T = _G.C_Timer; if T and T.After then pcall(T.After, 1, function() ctx.trade = false end) else ctx.trade = false end end
H.TAXIMAP_OPENED = function() ctx.taxi = true end
H.TAXIMAP_CLOSED = function() local T = _G.C_Timer; if T and T.After then pcall(T.After, 1, function() ctx.taxi = false end) else ctx.taxi = false end end
H.TRAINER_SHOW = function() ctx.trainer = true end
H.TRAINER_CLOSED = function() ctx.trainer = false end
H.AUCTION_HOUSE_SHOW = function() ctx.ah = true end
H.AUCTION_HOUSE_CLOSED = function() ctx.ah = false end
H.AUCTION_HOUSE_AUCTION_CREATED = function() ctx.post = now() end
H.QUEST_TURNED_IN = function() ctx.quest = now() end
H.CHAT_MSG_MONEY = function() ctx.loot = now() end
H.CHAT_MSG_LOOT = function(msg) G.LootLine(msg) end
H.MAIL_SHOW = function() ctx.mailbox = true; ctx.mailQ = {}; G.VisitStart() end
H.MAIL_INBOX_UPDATE = function() if G.visit then G.MaybePopup(G.visit, false) end end
H.MAIL_CLOSED = function()
    if not ctx.mailbox then return end -- the client sends MAIL_CLOSED twice
    ctx.mailbox = false
    local v = G.VisitEnd()
    G.MaybePopup(v, true)
end
function G.OnEvent(e, a1) local f = H[e]; if f then f(a1) end end

-- hooks (after the call): repair, money taken from a mail, gold sent, a post, vendor sales from the bags
local function hook(tbl, name, fn)
    if type(tbl) == "table" and type(tbl[name]) == "function" and type(_G.hooksecurefunc) == "function" then
        pcall(_G.hooksecurefunc, tbl, name, function(...) pcall(fn, ...) end)
    end
end
function G.Hooks()
    hook(_G, "RepairAllItems", function() ctx.repair = now() end)
    hook(_G, "TakeInboxMoney", function(i) G.MailTake(i) end)
    hook(_G, "AutoLootMailItem", function(i) G.MailTake(i) end)
    hook(_G, "SendMail", function(to) if G.IsOwn(to) then ctx.sendOwn = now() end end)
    hook(_G.C_AuctionHouse, "PostItem", function() ctx.post = now() end)
    hook(_G.C_AuctionHouse, "PostCommodity", function() ctx.post = now() end)
    local function sold(bag, slot)
        if not ctx.merchant then return end
        local C = _G.C_Container
        local info = C and C.GetContainerItemInfo and pc(C.GetContainerItemInfo, bag, slot)
        local id, q = type(info) == "table" and num(info.itemID), type(info) == "table" and num(info.stackCount) or 1
        if not id then return end
        local price = num(select(11, pc((_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo, id)))
        if price and price > 0 then G.VendorSale(id, q, price * q) end
    end
    hook(_G.C_Container, "UseContainerItem", sold)
    hook(_G, "UseContainerItem", sold)
end

if type(_G.CreateFrame) == "function" then
    local f = _G.CreateFrame("Frame")
    if f and f.RegisterEvent then
        for e in pairs(H) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, a1) pcall(G.OnEvent, e, a1) end)
        G.Hooks()
    end
end
