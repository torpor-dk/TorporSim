-- TorporSim: "John's" page (owner 2026-12-09, a butler page after another addon's screenshots: patterns only, no code, text or art).
-- To-do: John's list of what to do with the bags: JOBS (class spells to train with the trainer and Take Me There, the crafting queue),
-- QUEST ITEMS, SELL (vendor pays more), AUCTION (net each after the cut and deposit), LOOK AT IT (upgrades, unpriced BoEs),
-- WAIT FOR A BETTER PRICE ("John says wait"), KEEP; GOLD GOALS (next class spells, next profession training, riding) covered in order.
-- Bags / Bank / Everyone: an icon grid of the characters' bags and banks as last seen (Chars.lua), grouped by what to do, filter chips,
-- search across characters with a list mode. Not a bag window (the owner uses Baganator); marks go onto Baganator's buttons through its
-- public corner-widget API (Baganator.API.RegisterCornerWidget), no Baganator code.
-- Reused: Sell.Classify / Sell.Row / Sell.EstDeposit and PriceRule.Suggest for the sell / auction / wait verdicts, Crafts.Data and
-- Crafts.Known for the profession training, Queue.Items for the crafting jobs, Chars for the alts. Pure rules tested in
-- tests/butler_test.lua with a fake client. Every client call under pcall; nothing is bought, sold or trained from here.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local B = {}
ns.Butler = B

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function low(s) return type(s) == "string" and s:lower() or "" end
local floor, max, min = math.floor, math.max, math.min
local G = 10000
local function cdb()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    c.butler = type(c.butler) == "table" and c.butler or {}
    return c.butler
end

---------------------------------------------------------------- sections (pure)
B.SECTIONS = { { "jobs", "Jobs" }, { "quest", "Quest items" }, { "sell", "Sell" }, { "auction", "Auction" }, { "look", "Look at it" },
    { "wait", "Wait for a better price" }, { "keep", "Keep" } }
B.LABEL = {}
for _, s in ipairs(B.SECTIONS) do B.LABEL[s[1]] = s[2] end

-- f: an item's facts (B.Facts) -> section key | nil (nothing to do). Order: quest, upgrade, Sell's hide/kept, wait, unpriced BoE, vendor, AH
function B.Categorize(f)
    if f.quest or f.questNeed or f.questStart then return "quest" end
    if f.upgrade then return "look" end
    if f.kind == "hide" then return nil end
    if f.kind then return "keep" end -- class reagent, plan item, Keep, vendor food, removed (x)
    if f.wait then return "wait" end
    if f.boe and not f.price then return "look" end
    if f.vendorBetter then return "sell" end
    if f.price then return "auction" end
end
-- the per-unit value John counts: what the vendor pays when it pays more, else the AH net
local function unit(f) return (f.vendorBetter and f.vendorTotal) or f.net or f.vendorTotal or 0 end
B.Unit = unit

-- Baganator mark: "sell" (vendor or AH), "upgrade", "keep"; nil for the rest
function B.MarkFor(f)
    if not f then return nil end
    if f.upgrade then return "upgrade" end
    local s = B.Categorize(f)
    if s == "sell" or s == "auction" then return "sell" end
    if s == "keep" then return "keep" end
end

-- entries {{id, n}} (ids may repeat) -> {[id] = n}, ids in first-seen order
local function sum(entries)
    local n, order = {}, {}
    for _, e in ipairs(entries) do
        if not n[e.id] then order[#order + 1] = e.id end
        n[e.id] = (n[e.id] or 0) + (num(e.n) or 1)
    end
    return n, order
end

-- the to-do sections: {[key] = {key, label, count, total, items = {{id, n, f, each, total}}}}, footer {items, total} (sell + auction)
function B.ToDo(entries, factsOf)
    local secs, foot = {}, { items = 0, total = 0 }
    for _, s in ipairs(B.SECTIONS) do secs[s[1]] = { key = s[1], label = s[2], count = 0, total = 0, items = {} } end
    local n, order = sum(entries)
    for _, id in ipairs(order) do
        local f = factsOf(id)
        local k = f and B.Categorize(f)
        if k then
            local each = (k == "sell") and (f.vendorTotal or 0) or unit(f)
            local it = { id = id, n = n[id], f = f, each = each, total = each * n[id] }
            local s = secs[k]
            s.items[#s.items + 1] = it; s.count = s.count + 1; s.total = s.total + it.total
            if k == "sell" or k == "auction" then foot.items = foot.items + n[id]; foot.total = foot.total + it.total end
        end
    end
    for _, s in pairs(secs) do table.sort(s.items, function(a, b) if a.total ~= b.total then return a.total > b.total end return a.id < b.id end) end
    return secs, foot
end

---------------------------------------------------------------- gold goals (pure)
-- goals {{cost, ...}} in order; each is covered only after the ones before it. -> goals with need (cumulative), have (0..cost),
-- toGo, ready; met count
function B.Goals(purse, goals)
    purse = num(purse) or 0
    local cum, met = 0, 0
    for _, g in ipairs(goals) do
        local c = num(g.cost) or 0
        g.need = cum + c
        g.have = max(0, min(c, purse - cum))
        g.ready = purse >= g.need
        g.toGo = max(0, g.need - purse)
        if g.ready then met = met + 1 end
        cum = g.need
    end
    return goals, met
end
function B.GoalText(g, coin) return g.ready and ("|cff4CC26A" .. L["Ready"] .. "|r") or string.format(L["%s to go"], coin(g.toGo)) end

-- class trainer services {{name, rank, level, cost}} -> now {n, cost} (level <= level), next {level, n, cost} | nil
function B.SpellsToTrain(services, level)
    level = num(level) or 1
    local now, nl = { n = 0, cost = 0 }, nil
    for _, s in ipairs(services or {}) do
        local lv = num(s.level) or 0
        if lv <= level then now.n, now.cost = now.n + 1, now.cost + (num(s.cost) or 0)
        elseif not nl or lv < nl then nl = lv end
    end
    local nx
    if nl then
        nx = { level = nl, n = 0, cost = 0 }
        for _, s in ipairs(services) do if num(s.level) == nl then nx.n, nx.cost = nx.n + 1, nx.cost + (num(s.cost) or 0) end end
    end
    return now, nx
end
local function plural(n, one, many) return n == 1 and L[one] or L[many] end
local QMARK = "Interface\\Icons\\INV_Misc_QuestionMark"
local function coin(c) local M = ns.Market; return M and M.Coin and M.Coin(floor((num(c) or 0) + 0.5)) or (tostring(c) .. "c") end
function B.SpellGoal(services, level)
    local now, nx = B.SpellsToTrain(services, level)
    if now.n > 0 then return { key = "spells", label = L["Next class spells to train"], n = now.n, cost = now.cost, level = num(level),
        detail = string.format(plural(now.n, "%d spell you can train now", "%d spells you can train now"), now.n) } end
    if nx then return { key = "spells", label = L["Next class spells to train"], n = nx.n, cost = nx.cost, level = nx.level,
        detail = string.format(plural(nx.n, "%d spell at level %d", "%d spells at level %d"), nx.n, nx.level) } end
end

-- a recipe known by this character: Crafts' own matcher (spell id, made item id, name)
local function knows(known, rec)
    local CB = ns.Crafts
    return CB and CB.WhoKnows and CB.WhoKnows(known, rec) == "" or false
end
-- the next training of one profession: the next rank (Crafts data ranks {name, cap, fee, min, level}) and the trainer recipes not yet
-- learned up to the current skill. sk {skill, max}; known: Crafts.Known()[prof]. -> goal | nil
function B.ProfGoal(pname, pd, sk, known, level)
    if type(pd) ~= "table" or type(sk) ~= "table" then return nil end
    local skill, cap = num(sk.skill) or 0, num(sk.max) or 0
    local rank
    for _, r in ipairs(pd.ranks or {}) do if (num(r.cap) or 0) > cap then rank = r; break end end
    local n, fees = 0, 0
    for _, rec in ipairs(pd.recipes or {}) do
        if rec.src == "trainer" and (num(rec.req) or 1) <= skill and not knows(known, rec) then n, fees = n + 1, fees + (num(rec.fee) or 0) end
    end
    if not rank and n == 0 then return nil end
    local label
    if rank and n > 0 then label = string.format(plural(n, "%s %s and %d recipe", "%s %s and %d recipes"), L[rank.name], L[pname], n)
    elseif rank then label = string.format("%s %s", L[rank.name], L[pname])
    else label = string.format(plural(n, "%d %s recipe", "%d %s recipes"), n, L[pname]) end
    local detail
    if rank and skill < (num(rank.min) or 0) then detail = string.format(L["at skill %d"], rank.min)
    elseif rank and (num(level) or 60) < (num(rank.level) or 0) then detail = string.format(L["at level %d"], rank.level) end
    return { key = "prof:" .. pname, label = label, cost = (rank and num(rank.fee) or 0) + fees, recipes = n, rank = rank, detail = detail }
end

-- WoW Forever riding (site/data/ai-forever.json topics#90, #93, #127: Method, Warcraft Tavern, MeinMMO): one Riding skill from your
-- race's riding trainer; Apprentice at 40 = 100g (your race's first mount included), Journeyman at 60 = 1,000g. Honored with your
-- home faction: 10% off the training (Bartering does not apply to training).
B.RIDING = { { name = "Apprentice Riding", spell = 33388, level = 40, cost = 100 * G }, { name = "Journeyman Riding", spell = 33391, level = 60, cost = 1000 * G } }
-- known {[spell id] = true}; honored: the home-faction discount -> goal | nil
function B.RidingGoal(level, known, honored)
    for _, r in ipairs(B.RIDING) do
        if not (known or {})[r.spell] then
            return { key = "riding", label = string.format(L["%s at level %d"], L[r.name], r.level), cost = floor(r.cost * (honored and 0.9 or 1)),
                away = max(0, r.level - (num(level) or 1)), level = r.level }
        end
    end
end

-- the riding goal's link to the Gear tab's Reputation mounts: your race's city, else (a race without a city mount) every mount faction
-- -> { label, onClick } | nil
function B.MountLink()
    local A = ns.Armory
    if not (A and A.OpenMount and A.MyMountFaction) then return nil end
    local race = select(2, pc(_G.UnitRace, "player"))
    local f = A.MyMountFaction(race)
    if f then return { L["Mounts"], function() A.OpenMount(f.i[1] and f.i[1].id) end } end
    return { L["Mounts (Exalted)"], function() A.OpenMount(nil) end }
end

---------------------------------------------------------------- quest needs (pure)
-- quests {{title, objectives = {{text, have, need, done}}}} -> {[item name, lower case] = {title, more}}
function B.QuestNeeds(quests)
    local out = {}
    for _, q in ipairs(quests or {}) do
        for _, o in ipairs(q.objectives or {}) do
            local text = tostring(o.text or "")
            local h, n = text:match("(%d+)%s*/%s*(%d+)")
            local have, need = num(o.have) or num(h) or 0, num(o.need) or num(n) or 0
            local name = text:gsub("%d+%s*/%s*%d+", ""):gsub(":", ""):match("^%s*(.-)%s*$")
            if not o.done and need > have and name ~= "" then out[low(name)] = { title = q.title, more = need - have } end
        end
    end
    return out
end

---------------------------------------------------------------- bags overview (pure)
-- chars: TorporSimDB.chars; view "bags" | "bank" (this character) | "all" -> {{id, n, char, key, where}}
function B.Entries(chars, view, me)
    local out = {}
    for k, e in pairs(type(chars) == "table" and chars or {}) do
        if type(e) == "table" and (view == "all" or k == me) then
            local who = e.name or tostring(k):match("^[^-]+") or k
            local function add(list, where)
                for _, x in ipairs(type(list) == "table" and list or {}) do
                    local id = type(x) == "table" and num(x[1])
                    if id then out[#out + 1] = { id = id, n = num(x[2]) or 1, char = who, key = k, where = where } end
                end
            end
            if view ~= "bank" then add(e.bags, "bags") end
            if view ~= "bags" then add(e.bank, "bank") end
        end
    end
    return out
end
-- list mode: one row per item and character (bags and bank summed), names containing q (any case); sorted by name, then character
function B.Search(entries, q, nameOf)
    q = low(q)
    local by, rows = {}, {}
    for _, e in ipairs(entries) do
        local name = nameOf(e.id) or ("item:" .. e.id)
        if q == "" or low(name):find(q, 1, true) then
            local k = e.id .. "\0" .. tostring(e.key or e.char)
            local r = by[k]
            if not r then r = { id = e.id, n = 0, char = e.char, name = name }; by[k] = r; rows[#rows + 1] = r end
            r.n = r.n + (num(e.n) or 1)
        end
    end
    table.sort(rows, function(a, b) if a.name ~= b.name then return a.name < b.name end return tostring(a.char) < tostring(b.char) end)
    return rows
end

B.CHIPS = { { "upgrade", "Upgrades" }, { "tosell", "To sell" }, { "crafts", "For my crafts" }, { "goals", "For my goals" }, { "gear", "Gear" },
    { "boe", "Binds when worn" }, { "mats", "Materials" }, { "quest", "Quest" }, { "food", "Food" }, { "over1g", "Worth over 1g" }, { "auction", "On auction" } }
-- does item f (n of it) pass chip key
function B.Chip(key, f, n)
    local s = B.Categorize(f)
    if key == "upgrade" then return f.upgrade and true or false
    elseif key == "tosell" then return s == "sell" or s == "auction"
    elseif key == "crafts" then return f.reagent and true or false
    elseif key == "goals" then return (f.wanted or f.questNeed) and true or false
    elseif key == "gear" then return f.cls == 2 or f.cls == 4
    elseif key == "boe" then return f.boe and true or false
    elseif key == "mats" then return f.cls == 7 or f.cls == 5
    elseif key == "quest" then return s == "quest"
    elseif key == "food" then return f.food and true or false
    elseif key == "over1g" then return unit(f) * (num(n) or 1) >= G
    elseif key == "auction" then return f.onAuction and true or false end
    return false
end
-- grid groups by what to do (the to-do order, then everything else); chips {[key] = true}: an item passes when it matches any of them
function B.Grid(entries, factsOf, chips)
    local any = next(chips or {}) ~= nil
    local n, order = sum(entries)
    local groups, byKey = {}, {}
    for _, s in ipairs(B.SECTIONS) do if s[1] ~= "jobs" then byKey[s[1]] = { key = s[1], label = s[1] == "quest" and L["Quest items"] or L[s[2]], items = {} }; groups[#groups + 1] = byKey[s[1]] end end
    byKey.other = { key = "other", label = L["Everything else"], items = {} }; groups[#groups + 1] = byKey.other
    for _, id in ipairs(order) do
        local f = factsOf(id) or {}
        local ok = not any
        if any then for k in pairs(chips) do if B.Chip(k, f, n[id]) then ok = true; break end end end
        if ok then
            local g = byKey[B.Categorize(f) or "other"]
            g.items[#g.items + 1] = { id = id, n = n[id], f = f }
            g.total = (g.total or 0) + unit(f) * n[id]
        end
    end
    local out = {}
    for _, g in ipairs(groups) do if #g.items > 0 then out[#out + 1] = g end end
    return out
end

-- where an item is, for a planned move: {{key, name, place, n}} per character and place, most first
function B.Sources(entries, id)
    local by, out = {}, {}
    for _, e in ipairs(entries) do
        if e.id == id then
            local k = tostring(e.key) .. ":" .. e.where
            local s = by[k]
            if not s then s = { key = e.key, name = e.char, place = e.where, n = 0 }; by[k] = s; out[#out + 1] = s end
            s.n = s.n + (num(e.n) or 1)
        end
    end
    table.sort(out, function(a, b) if a.n ~= b.n then return a.n > b.n end return tostring(a.key) .. a.place < tostring(b.key) .. b.place end)
    return out
end

-- bag-slot sized cells (owner 2026-12-09: "very small"): 40 px icons, 4 px apart; columns that fit a width
B.CELL, B.GAP = 40, 4
function B.Cols(w) return max(1, floor(((num(w) or 0) + B.GAP) / (B.CELL + B.GAP))) end
-- "Auction 6 · ~ 4g 20s" (no total when the group has no value)
function B.GroupHead(g, coin)
    local t = string.format("%s %d", g.label, #g.items)
    if (g.total or 0) > 0 then t = t .. " · ~ " .. coin(g.total) end
    return t
end
-- John's verdict and reason for the tooltip
function B.Verdict(f, coin)
    local s = B.Categorize(f)
    if s == "quest" then
        return f.questNeed and string.format(L["Quest: %s needs %d more"], f.questNeed.title, f.questNeed.more) or (f.questStart and L["Quest: starts a quest"]) or L["Quest: quest item"]
    elseif s == "look" then
        return f.upgrade and string.format(L["Look at it: possible upgrade (+%.1f)"], f.gain or 0) or L["Look at it: binds when equipped, no auction price yet"]
    elseif s == "keep" then return string.format(L["Keep: %s"], f.why or L["marked Keep"])
    elseif s == "wait" then
        local avg, lo = num(f.avg), num(f.lowest)
        if avg and lo and avg > 0 then return string.format(L["Wait: price is %d%% below average"], floor((1 - lo / avg) * 100 + 0.5)) end
        return L["Wait for a better price"]
    elseif s == "sell" then
        if f.net then return string.format(L["Sell to a vendor: it pays %s, the auction about %s"], coin(f.vendorTotal), coin(f.net)) end
        return string.format(L["Sell to a vendor: %s each"], coin(f.vendorTotal))
    elseif s == "auction" then return string.format(L["Auction: you get about %s each"], coin(f.net or f.price)) end
    return L["Nothing to do"]
end
-- right-click on a grid item: "vendor" (Sell item, merchant open), "post" (Auction item, auction house open), else nil
function B.ClickAction(f, env)
    local s = B.Categorize(f)
    if s == "sell" and env.merchant then return "vendor" end
    if s == "auction" and env.ah then return "post" end
end

-- groups flowed left to right and wrapped (owner 2026-12-09: fit the bags without scrolling): a group is its header line plus its icons;
-- the icons shrink 40 -> 34 -> 30 px only when the groups do not fit h; it scrolls only when even 30 px does not fit.
-- groups {{label, items, closed}} -> {cell, places = {{g, x, y, w, h, cols, rows}}, height, fits}
B.SIZES, B.HEAD_H, B.HGAP, B.VGAP = { 40, 34, 30 }, 16, 14, 6
function B.HeadW(g) return #tostring(g.label or "") * 6 + 70 end -- the label, its count and value (a rough width; the font is small)
function B.Flow(groups, w, h, sizes)
    sizes = sizes or B.SIZES
    w, h = num(w) or 600, num(h) or 300
    local out
    for si, c in ipairs(sizes) do
        local step = c + B.GAP
        local maxCols = max(1, floor((w + B.GAP) / step))
        local x, y, shelf, places = 0, 0, 0, {}
        for _, g in ipairs(groups) do
            local n = g.closed and 0 or #g.items
            local cols = max(1, min(n, maxCols))
            local rows = n > 0 and math.ceil(n / cols) or 0
            local gw = min(w, max(B.HeadW(g), n > 0 and cols * step - B.GAP or 0))
            local gh = B.HEAD_H + rows * step
            if x > 0 and x + gw > w then x, y, shelf = 0, y + shelf + B.VGAP, 0 end
            places[#places + 1] = { g = g, x = x, y = y, w = gw, h = gh, cols = cols, rows = rows }
            x, shelf = x + gw + B.HGAP, max(shelf, gh)
        end
        out = { cell = c, places = places, height = y + shelf, fits = y + shelf <= h }
        if out.fits or si == #sizes then return out end
    end
    return out
end

-- the shopping list split: the writ plan's lines (the writs and the items they ask for) and the rest
function B.SplitShopping(lines, writs)
    local isW = {}
    for _, w in ipairs(writs or {}) do isW[w.id] = true; isW[w.ask] = true end
    local wl, other = {}, {}
    for _, l in ipairs(lines or {}) do if isW[l.id] and l.note == L["Craftsman's Writs"] then wl[#wl + 1] = l else other[#other + 1] = l end end
    return wl, other
end
-- today's writs from the writ plan: each writ once a day, none already turned in today; cost = the writ + what it asks for, one each
function B.WritsToday(wl, writs, done, priceOf)
    local inPlan, out = {}, { n = 0, cost = 0, items = {} }
    for _, l in ipairs(wl) do inPlan[l.id] = true end
    for _, w in ipairs(writs or {}) do
        if inPlan[w.id] and not (done or {})[w.id] then
            out.n = out.n + 1
            out.cost = out.cost + (num(priceOf(w.id)) or 0) + (num(priceOf(w.ask)) or 0)
            out.items[#out.items + 1] = w
        end
    end
    return out
end
-- one row for the rest: items still to buy, their cost, how many John says wait for. toBuy(line) -> n; adviceOf(id); priceOf(id)
function B.ShoppingSummary(lines, toBuy, adviceOf, priceOf)
    local out = { n = 0, cost = 0, wait = 0 }
    for _, l in ipairs(lines or {}) do
        local n = num(toBuy(l)) or 0
        if n > 0 then
            out.n = out.n + 1
            out.cost = out.cost + n * (num(priceOf(l.id)) or 0)
            local a = adviceOf(l.id)
            if a and a.verdict == "wait" then out.wait = out.wait + 1 end
        end
    end
    return out
end
-- at most cap job rows, then "Show N more" (expanded: all)
function B.CapJobs(jobs, cap, all)
    if all or #jobs <= cap then return jobs end
    local out = {}
    for i = 1, cap do out[i] = jobs[i] end
    out[#out + 1] = { more = #jobs - cap, text = string.format(L["Show %d more"], #jobs - cap) }
    return out
end

---------------------------------------------------------------- client reads
local function info(id) local CP = ns.Compat; if CP and CP.ItemInfo then return CP.ItemInfo(id) end end
local function meKey() return tostring(pc(_G.UnitName, "player") or "?") .. "-" .. tostring(pc(_G.GetRealmName) or "?") end
local function level() return num(pc(_G.UnitLevel, "player")) or 1 end

-- quest log -> {{title, objectives}}
function B.ReadQuests()
    local CP, out = ns.Compat, {}
    if not (CP and CP.NumQuestLogEntries) then return out end
    for i = 1, min(CP.NumQuestLogEntries() or 0, 60) do
        local title, _, header, id = CP.QuestLogEntry(i)
        if title and not header then out[#out + 1] = { title = title, objectives = CP.QuestObjectives(i, id) } end
    end
    return out
end
-- reagents of the recipes this character knows (Crafts data + Crafts.Known)
local function reagentSet()
    local set, CB = {}, ns.Crafts
    local data = CB and CB.Data and pc(CB.Data)
    local known = CB and CB.Known and pc(CB.Known)
    if not (data and known) then return set end
    for pname, pd in pairs(data.profs or {}) do
        local k = known[pname]
        if k then for _, rec in ipairs(pd.recipes or {}) do
            if CB.WhoKnows(k, rec) == "" then for i = 1, #(rec.r or {}), 2 do local id = num(rec.r[i]); if id then set[id] = true end end end
        end end
    end
    return set
end
-- what is on the auction house: the owned list while it is open, else as last seen
local function onAuction()
    local c, T = cdb(), ns.AuctionTools
    if ns.AH and ns.AH.open and T and T.Owned then
        local set = {}
        for _, a in ipairs(pc(T.Owned) or {}) do set[a.id] = true end
        c.onAuction = set
    end
    return type(c.onAuction) == "table" and c.onAuction or {}
end

-- the shared context for B.Facts: Sell's classify context plus the AH key, cut, wait threshold, quest needs, reagents, auctions
function B.Context()
    local S, M = ns.Sell, ns.Market
    local sc = type(_G.TorporSimCharDB) == "table" and type(_G.TorporSimCharDB.sell) == "table" and _G.TorporSimCharDB.sell or {}
    local LV = ns.Level
    local _, cls = pc(_G.UnitClass, "player")
    local key = S and S.AHKey and S.AHKey() or "Alliance"
    return { class = LV and LV.PlayerClass and LV.PlayerClass() or low(cls), keep = sc.keep or {}, skip = sc.skip or {},
        vendorSeen = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.vendorSeen or {},
        wanted = function(id) return ns.Wanted and pc(ns.Wanted, id) ~= nil or false end,
        key = key, cut = M and M.Cut and M.Cut(key) or 0.05, waitPct = num(sc.waitPct) or 15,
        needs = B.QuestNeeds(B.ReadQuests()), reagents = reagentSet(), onAuction = onAuction() }
end
local function upgradeGain(id)
    local gain = ns.Wanted and pc(ns.Wanted, id) and ns.Delta and pc(ns.Delta, id)
    if not gain and ns.Level and ns.Level.UpgradeGain then gain = pc(ns.Level.UpgradeGain, id) end
    return num(gain)
end
-- one item's facts, per unit. extra = {bound, quest, questStart} from the bag slot. The verdict is Sell's: Classify, PriceRule.Suggest, Row.
function B.Facts(id, ctx, extra)
    extra = extra or {}
    local S, R = ns.Sell, ns.PriceRule
    local name, link, quality, _, _, _, _, _, _, icon, sell, cls, sub, bind = info(id)
    if not (name and icon) and ns.Panels and ns.Panels.GetItem then -- not cached yet (the bank before it is opened): icon by id, the item cache
        local n, lk, ic, q = ns.Panels.GetItem(id)
        name, link, icon, quality = name or n, link or lk, icon or ic, quality or q
    end
    local it = { id = id, qty = 1, name = name, vendor = num(sell) or 0, bound = extra.bound, quest = extra.quest or num(cls) == 12, food = num(cls) == 0 and num(sub) == 5 }
    local kind, why = S.Classify(it, ctx)
    local s = R and R.Suggest and select(2, R.Suggest(id, ctx.key)) or {}
    local r = S.Row(it, s, { cut = ctx.cut, depUnit = S.EstDeposit(it.vendor, 1, 2, ctx.key), waitPct = ctx.waitPct })
    local gain = upgradeGain(id)
    return { id = id, name = name, link = link, icon = icon, quality = num(quality), cls = num(cls), bind = num(bind), kind = kind, why = why,
        wait = r.wait or nil, vendorBetter = r.vendorBetter or nil, price = r.price, net = r.net, vendorTotal = r.vendorTotal, avg = r.avg, lowest = r.lowest,
        upgrade = (gain and gain > 0) or nil, gain = gain, boe = (num(bind) == 2 and not extra.bound) or nil, bound = extra.bound,
        quest = it.quest or nil, questStart = extra.questStart, questNeed = name and (ctx.needs or {})[low(name)] or nil, food = it.food or nil,
        reagent = (ctx.reagents or {})[id], wanted = ctx.wanted and ctx.wanted(id) or nil, onAuction = (ctx.onAuction or {})[id] }
end

-- this character's bags, live -> entries {{id, n}}, slot extras {[id] = {bound, quest, questStart}}, free slots
function B.ReadBags()
    local CC, entries, extra, free = _G.C_Container, {}, {}, 0
    for _, b in ipairs(ns.BagIDs()) do
        free = free + (num(pc(CC and CC.GetContainerNumFreeSlots or _G.GetContainerNumFreeSlots, b)) or 0)
        for s = 1, num(pc(CC and CC.GetContainerNumSlots or _G.GetContainerNumSlots, b)) or 0 do
            local d = pc(CC and CC.GetContainerItemInfo, b, s)
            local id = type(d) == "table" and num(d.itemID)
            if id then
                entries[#entries + 1] = { id = id, n = num(d.stackCount) or 1 }
                local x = extra[id] or { bound = true }
                extra[id] = x
                if not d.isBound then x.bound = nil end
                local q = pc(CC.GetContainerItemQuestInfo, b, s)
                if type(q) == "table" and (q.isQuestItem or q.questID) then
                    x.quest = true
                    if q.questID and not q.isActive then x.questStart = true end
                end
            end
        end
    end
    return entries, extra, free
end

-- sell one stack of id to the open merchant (a right-click: a hardware event)
function B.SellToVendor(id)
    local CC = _G.C_Container
    for _, b in ipairs(ns.BagIDs()) do
        for sl = 1, num(pc(CC and CC.GetContainerNumSlots or _G.GetContainerNumSlots, b)) or 0 do
            local d = pc(CC and CC.GetContainerItemInfo, b, sl)
            if type(d) == "table" and num(d.itemID) == id and not d.isLocked then
                pc(CC and CC.UseContainerItem or _G.UseContainerItem, b, sl)
                return true
            end
        end
    end
    return false
end

-- the class trainer last visited (TRAINER_SHOW / TRAINER_UPDATE at a class trainer): {at, npc, zone, sub, x, y, services}
function B.ScanTrainer()
    if pc(_G.IsTradeskillTrainer) then return end
    local svc = {}
    for i = 1, num(pc(_G.GetNumTrainerServices)) or 0 do
        local name, rank, cat = pc(_G.GetTrainerServiceInfo, i)
        if name and (cat == "available" or cat == "unavailable") then
            svc[#svc + 1] = { name = name, rank = rank or "", level = num(pc(_G.GetTrainerServiceLevelReq, i)) or 0, cost = num(pc(_G.GetTrainerServiceCost, i)) or 0 }
        end
    end
    local W = ns.Way
    local _, x, y = W and W.PlayerPos and W.PlayerPos()
    cdb().trainer = { at = num(pc(_G.time)) or 0, npc = pc(_G.UnitName, "npc"), zone = pc(_G.GetRealZoneText), sub = pc(_G.GetSubZoneText), x = x, y = y, services = svc }
end
function B.Trainer() local t = cdb().trainer; return type(t) == "table" and t or nil end

-- the goals for this character, in order: class spells, profession training, riding
local HOME = { Human = "Stormwind", Dwarf = "Ironforge", Gnome = "Gnomeregan", NightElf = "Darnassus", Orc = "Orgrimmar", Troll = "Darkspear Trolls",
    Tauren = "Thunder Bluff", Scourge = "Undercity", Undead = "Undercity" }
local function honored()
    local _, race = pc(_G.UnitRace, "player")
    local home = HOME[race or ""]
    for _, f in ipairs(home and ns.Rep and pc(ns.Rep.All) or {}) do if f.name and f.name:find(home, 1, true) then return (num(f.st) or 0) >= 6 end end
    return false
end
local function spellKnown(id) return pc(_G.IsPlayerSpell, id) or pc(_G.IsSpellKnown, id) or false end
function B.ReadGoals()
    local goals, lv = {}, level()
    local tr = B.Trainer()
    local sg = tr and B.SpellGoal(tr.services, lv)
    if sg then goals[#goals + 1] = sg end
    local CB = ns.Crafts
    local data = CB and CB.Data and pc(CB.Data)
    if data then
        local known, skills = pc(CB.Known)
        local names = {}
        for p in pairs(skills or {}) do if data.profs[p] then names[#names + 1] = p end end
        table.sort(names)
        for _, p in ipairs(names) do local g = B.ProfGoal(p, data.profs[p], skills[p], (known or {})[p], lv); if g then goals[#goals + 1] = g end end
    end
    local kn = {}
    for _, r in ipairs(B.RIDING) do kn[r.spell] = spellKnown(r.spell) end
    if kn[33391] then kn[33388] = true end
    local rg = B.RidingGoal(lv, kn, honored())
    if rg then goals[#goals + 1] = rg end
    return goals
end

---------------------------------------------------------------- the open path, cached per auction scan (owner 2026-12-09: opening lagged)
-- Prices, buy advice and flips change only with a scan: computed once per scan (AH.Latest().at) and kept. Item facts are kept until the
-- bags change (BAG_UPDATE_DELAYED) or the item data arrives; the context (quest needs, known reagents) and goals until the quest log or
-- the professions change. Nothing here parses PriceHistory more than once per scan.
B.cache = {}
function B.ScanKey() local A = ns.AH; local st = A and A.Latest and pc(A.Latest); return type(st) == "table" and tostring(st.at or "?") or "none", st end
local function cache()
    local k, st = B.ScanKey()
    if B.cache.key ~= k then B.cache = { key = k, st = st, facts = {}, plain = {}, advice = {} } end
    return B.cache
end
-- what = "bags" (item facts) | "ctx" (context, goals and facts) | "item" (one id)
function B.Dirty(what, id)
    local c = B.cache
    if not c.key then return end
    if what == "item" and id then c.facts[id], c.plain[id] = nil, nil; return end
    c.facts, c.plain = {}, {}
    if what == "ctx" then c.ctx, c.goals = nil, nil end
end
function B.Ctx() local c = cache(); c.ctx = c.ctx or B.Context(); return c.ctx end
-- facts of an item in the bags (with the slot's bound/quest flags) or anywhere else (plain)
function B.FactsOf(id, extra)
    local c = cache()
    local t = extra and c.facts or c.plain
    local f = t[id]
    if not f then f = B.Facts(id, B.Ctx(), extra); t[id] = f end
    return f
end
local function priceOf(id)
    local st = cache().st
    local it = type(st) == "table" and type(st.items) == "table" and st.items[id]
    return type(it) == "table" and num(it.min) or nil
end
local function adviceOf(id, need)
    local c, R = cache(), ns.PriceRule
    if c.advice[id] == nil then c.advice[id] = R and R.BuyAdvice and pc(R.BuyAdvice, id, nil, need) or false end
    return c.advice[id] or nil
end
local function itemName(id)
    local n = select(1, info(id))
    if not n and ns.Panels and ns.Panels.GetItem then n = ns.Panels.GetItem(id) end
    return n or ("item:" .. id)
end
local function goTo(tab) return function() if ns.UI and ns.UI.Open then ns.UI.Open(tab) end end end

-- the jobs: class spells, planned moves, flips, today's writs, the shopping list, the crafting queue
function B.Jobs()
    local c, jobs, lv = cache(), {}, level()
    local tr = B.Trainer()
    local now = tr and B.SpellsToTrain(tr.services, lv)
    if now and now.n > 0 then
        local cls = pc(_G.UnitClass, "player") or ""
        local where = tr.sub and tr.sub ~= "" and tr.sub ~= tr.zone and string.format(L["%s in %s"], tr.sub, tr.zone or "?") or (tr.zone or "?")
        jobs[#jobs + 1] = { text = string.format(plural(now.n, "Train %d new spell", "Train %d new spells"), now.n) .. " · " .. string.format(L["%s trainer, %s"], cls, where),
            val = coin(now.cost), icon = "Interface\\Icons\\INV_Misc_Book_11", btn = tr.x and L["Take Me There"] or nil,
            onBtn = function() if ns.Marks and ns.Marks.Set then ns.Marks.Set({ { zone = tr.zone, x = tr.x, y = tr.y, label = tostring(tr.npc or (cls .. " trainer")) } }) end end }
    elseif not tr then
        jobs[#jobs + 1] = { text = L["Visit your class trainer once so John knows your spells"], icon = "Interface\\Icons\\INV_Misc_Book_11" }
    end
    local X = ns.Transfer
    for _, t in ipairs(X and X.Lines(X.DB(), meKey(), coin) or {}) do
        local j = { text = t.text, icon = (t.kind == "bank" or t.kind == "sell") and "Interface\\Icons\\INV_Misc_Bag_10" or "Interface\\Icons\\INV_Letter_15" }
        if t.kind == "bank" or t.kind == "sell" then
            j.sub = X.atBank and "" or L["at your bank"]
            if X.atBank then j.btn, j.onBtn = L["Take out planned items"], function() X.TakeOutNext(); if B.page then B.page:Refresh() end end end
        elseif t.kind == "mail" then
            j.sub = X.atMail and "" or L["at a mailbox"]
            if X.atMail then j.btn, j.onBtn = X.MailButtonText(), function() X.PrepareMail() end end
        end
        if t.kind == "sell" then table.insert(jobs, 1, j) else jobs[#jobs + 1] = j end -- planned sales first: not forgotten
    end
    local R = ns.PriceRule
    if c.flips == nil then c.flips = R and R.FlipsText and pc(R.FlipsText) or false end
    if c.flips then jobs[#jobs + 1] = { text = c.flips, sub = L["buy under vendor price, sell to a vendor"], icon = "Interface\\Icons\\INV_Misc_Coin_02",
        btn = L["Open Market"], onBtn = goTo("market") } end
    local Sh, F = ns.Shop, ns.Favor
    local lines = Sh and Sh.Lines and pc(Sh.Lines) or {}
    local fd = F and F.Data and pc(F.Data)
    local writs = type(fd) == "table" and fd.writs or {}
    local wl, other = B.SplitShopping(lines, writs)
    if #wl > 0 then
        local w = B.WritsToday(wl, writs, F.Done and pc(F.Done) or {}, priceOf)
        if w.n > 0 then
            jobs[#jobs + 1] = { group = "writs", text = string.format(L["Writs for today: %d (~%s)"], w.n, coin(w.cost)), icon = "Interface\\Icons\\INV_Scroll_03",
                btn = L["Favor & Writs"], onBtn = goTo("favor"),
                children = (function() local t = {}; for _, x in ipairs(w.items) do t[#t + 1] = { text = itemName(x.id), sub = string.format(L["asks for %s"], itemName(x.ask)), icon = select(3, ns.Panels and ns.Panels.GetItem and ns.Panels.GetItem(x.id) or nil) } end return t end)() }
        end
    end
    local function toBuy(l) return (num(l.need) or 0) - (num(pc((_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount, l.id, true)) or 0) end
    local sh = B.ShoppingSummary(other, toBuy, function(id) local l; for _, x in ipairs(other) do if x.id == id then l = x end end return adviceOf(id, l and l.need) end, priceOf)
    if sh.n > 0 then
        jobs[#jobs + 1] = { text = string.format(L["Shopping list: %d to buy (~%s)"], sh.n, coin(sh.cost)) .. (sh.wait > 0 and (" · |cffFF9F1C" .. string.format(L["%d say wait"], sh.wait) .. "|r") or ""),
            icon = "Interface\\Icons\\INV_Misc_Bag_08", btn = L["Open Shopping"], onBtn = goTo("shopping") }
    end
    local Q = ns.Queue
    for _, l in ipairs(Q and Q.Items and Q.Items() or {}) do
        jobs[#jobs + 1] = { text = string.format(L["Craft %s"], l.name) .. (l.qty and l.qty > 1 and (" x" .. l.qty) or ""),
            sub = l.orderId and L["for a guild order"] or L["for your own queue"],
            icon = l.itemId and select(3, ns.Panels and ns.Panels.GetItem and ns.Panels.GetItem(l.itemId) or nil) or nil, btn = L["Craft next"],
            onBtn = function() if not (Q.CraftNext and Q.CraftNext()) then pcall(print, "|cffF0B938TorporSim:|r " .. L["Open the profession window to craft."]) end end }
    end
    return jobs
end
-- the to-do's model for this character: {secs, foot, jobs, goals, free}; q: the search
function B.ToDoData(q)
    local c = cache()
    q = low(q)
    local entries, extra, free = B.ReadBags()
    local function factsOf(id) return B.FactsOf(id, extra[id] or {}) end
    local shown = {}
    for _, e in ipairs(entries) do if q == "" or low(factsOf(e.id).name):find(q, 1, true) then shown[#shown + 1] = e end end
    local secs, foot = B.ToDo(shown, factsOf)
    c.goals = c.goals or B.ReadGoals()
    return { secs = secs, foot = foot, jobs = B.Jobs(), goals = c.goals, free = free }
end

---------------------------------------------------------------- Baganator (its public API: Baganator.API.RegisterCornerWidget)
B.marks = {}
local MARK = { sell = { "$", "F0B938", "To sell" }, upgrade = { "+", "4CC26A", "Upgrade" }, keep = { "K", "3FA7FF", "Keep" } }
-- recompute the marks for the bags; Baganator redraws its buttons
function B.RefreshMarks()
    local entries, extra = B.ReadBags()
    local marks, seen = {}, {}
    for _, e in ipairs(entries) do
        if not seen[e.id] then seen[e.id] = true; marks[e.id] = B.MarkFor(B.FactsOf(e.id, extra[e.id] or {})) end
    end
    B.marks = marks
    local API = type(_G.Baganator) == "table" and _G.Baganator.API
    if API and API.RequestItemButtonsRefresh then pcall(API.RequestItemButtonsRefresh) end
end
function B.HookBaganator()
    local API = type(_G.Baganator) == "table" and _G.Baganator.API
    if B.baganator or not (API and type(API.RegisterCornerWidget) == "function") then return false end
    B.baganator = pcall(API.RegisterCornerWidget, L["TorporSim: to sell / upgrade / keep"], "torporsim_john",
        function(fs, d)
            local m = MARK[type(d) == "table" and B.marks[d.itemID] or ""]
            if not m then return false end
            fs:SetText("|cff" .. m[2] .. m[1] .. "|r")
            return true
        end,
        function(button)
            local fs = button:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
            fs.sizeFont = true
            return fs
        end, { corner = "top_left", priority = 1 })
    if B.baganator then pcall(B.RefreshMarks) end
    return B.baganator
end

---------------------------------------------------------------- the page

function B.Build(parent)
    local Th, P = ns.Theme, ns.Panels
    if not (_G.CreateFrame and Th and P and P.NewList) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetAllPoints()
    local V = { view = "todo", rows = {}, closed = {}, open = {}, chips = {}, q = "", listMode = false }
    f.V = V
    -- view buttons: To-do | Bags | Bank | Everyone
    local VIEWS = { { "todo", "To-do" }, { "bags", "Bags" }, { "bank", "Bank" }, { "all", "Everyone" } }
    local vb = {}
    for i, v in ipairs(VIEWS) do
        local b = Th.Button(f, L[v[2]], 72, function() f:SetView(v[1]); f:Refresh() end, false, 20)
        b:SetPoint("TOPLEFT", 6 + (i - 1) * 76, -4)
        vb[v[1]] = b
    end
    local ok, sb = pcall(_G.CreateFrame, "EditBox", nil, f, "InputBoxTemplate")
    if not ok then sb = _G.CreateFrame("EditBox", nil, f) end
    sb:SetSize(180, 20); sb:SetAutoFocus(false); sb:SetPoint("TOPRIGHT", -12, -4)
    local sbHint = Th.Text(f, "", Th.C.muted); sbHint:SetPoint("RIGHT", sb, "LEFT", -6, 0)
    sb:SetScript("OnTextChanged", function(self) V.q = self:GetText() or ""; f:Refresh() end)
    sb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    local modeB = Th.Button(f, "", 60, function() V.listMode = not V.listMode; f:Refresh() end, false, 20)
    modeB:SetPoint("RIGHT", sbHint, "LEFT", -6, 0)
    modeB.tip = L["Grid or list (item, character, count)"]
    -- to-do header: purse, the goals bar, "3 of 4 met"
    local purse = Th.Text(f, "", Th.C.text, true); purse:SetPoint("TOPLEFT", 8, -32)
    local metT = Th.Text(f, "", Th.C.muted); metT:SetPoint("TOPRIGHT", -12, -32)
    local segs, segBox = {}, _G.CreateFrame("Frame", nil, f)
    segBox:SetHeight(6); segBox:SetPoint("TOPLEFT", 8, -50); segBox:SetPoint("TOPRIGHT", -12, -50)
    -- chips (bag views), two rows
    local chipB = {}
    for i, c in ipairs(B.CHIPS) do
        local b = Th.Button(f, "", 10, nil, false, 20)
        function b.paint()
            b:SetText((V.chips[c[1]] and "|cffF0B938" or "") .. L[c[2]] .. (V.chips[c[1]] and "|r" or ""))
            local w = b:GetFontString() and num(b:GetFontString():GetStringWidth())
            b:SetWidth(min(160, floor((w or #c[2] * 6) + 20)))
        end
        b:SetScript("OnClick", function() V.chips[c[1]] = (not V.chips[c[1]]) or nil; b.paint(); f:Refresh() end)
        b.paint()
        chipB[i] = b
    end
    -- chips flow over as many rows as the width needs; -> the y under the last row
    local function flowChips()
        local w = (num(f:GetWidth()) or 576) - 12
        local x, y = 6, -30
        for _, b in ipairs(chipB) do
            local bw = num(b:GetWidth()) or 60
            if x > 6 and x + bw > w then x, y = 6, y - 24 end
            b:ClearAllPoints(); b:SetPoint("TOPLEFT", x, y)
            x = x + bw + 6
        end
        return y - 20
    end
    -- the one list: section heads, items, jobs, goals, grid lines, search rows
    local function makeRow(p)
        local r = Th.Row(p, 24)
        r.btn = Th.Button(r, "", 96, nil, false, 18); r.btn:SetPoint("RIGHT", r.val, "LEFT", -6, 0); r.btn:Hide()
        r.bar = Th.Bar(r, 120, 6); r.bar:SetPoint("RIGHT", r.val, "LEFT", -8, 0); r.bar:Hide()
        r:SetScript("OnClick", function(self)
            local d = self.d
            if not d then return end
            if d.more then V.jobsAll = true; f:Refresh()
            elseif d.group then V.open[d.group] = not V.open[d.group] or nil; f:Refresh()
            elseif d.head and d.key then V.closed[d.key] = not V.closed[d.key] or nil; f:Refresh() end
        end)
        return r
    end
    local function render(r, i)
        local d = V.rows[i]
        r.d = d
        r.tip = d.tip
        r.btn:Hide(); r.bar:Hide()
        r.name:SetWidth(d.head and 360 or 230)
        if d.head then
            r.icon:Hide()
            r.name:SetText("|cffF0B938" .. (V.closed[d.key] and "+ " or "- ") .. d.text:upper() .. "|r  |cff9AA0AD" .. (d.count or "") .. "|r")
            r.sub:SetText(""); r.val:SetText(d.val or "")
            return
        end
        r.icon:Show(); r.icon:SetItem(d.icon or QMARK, d.quality)
        r.name:SetText(d.text or ""); r.sub:SetText(d.sub or ""); r.val:SetText(d.val or "")
        if d.btn then r.btn:SetText(d.btn); r.btn:SetScript("OnClick", d.onBtn); r.btn:Show() end
        if d.goal then r.bar:Show(); r.bar:Set(d.goal.have, d.goal.cost) end
    end
    local list = P.NewList(f, "TorporSimButlerList", 12, 24, makeRow, render, 4, -60, 600).fill(22, 30)
    -- the bag grid (Bags, Bank, Everyone): groups flowed side by side (B.Flow), icons 40 -> 34 -> 30 px to fit; a scroll frame only
    -- scrolls when even 30 px does not fit
    local function onCell(self, button)
        local fx = self.f
        if not fx then return end
        if button ~= "RightButton" then
            if pc(_G.IsShiftKeyDown) then V.sel[fx.id] = (not V.sel[fx.id]) or nil; f:Refresh(); return end -- shift-click: select for "Send selected to..."
            local link = fx.link
            if link and _G.HandleModifiedItemClick then pcall(_G.HandleModifiedItemClick, link) end
            return
        end
        if pc(_G.InCombatLockdown) then return end
        local MF = _G.MerchantFrame
        local act = B.ClickAction(fx, { merchant = MF and pc(MF.IsShown, MF) or false, ah = ns.AH and ns.AH.open or false })
        if act == "vendor" then B.SellToVendor(fx.id)
        elseif act == "post" then local A = ns.AuctionTools; if A and A.SellAll then A.SellAll(fx.id, { price = fx.price }) end
        else f:Pick({ fx.id }) end
    end
    local function cellTip(self)
        local T, fx = _G.GameTooltip, self.f
        if not (T and fx) then return end
        T:SetOwner(self, "ANCHOR_RIGHT")
        if not pc(T.SetItemByID, T, fx.id) then T:AddLine(fx.name or ("item:" .. fx.id), 1, 1, 1) end
        T:AddLine(" ")
        T:AddLine("John: " .. B.Verdict(fx, coin), 0.94, 0.73, 0.22, true)
        local each = unit(fx)
        if each > 0 then T:AddLine(string.format(L["Value: %s each, %s for %d"], coin(each), coin(each * (self.count or 1)), self.count or 1), 1, 1, 1, true) end
        if self.who then T:AddLine(self.who, 0.6, 0.63, 0.68, true) end
        local act = B.Categorize(fx)
        if act == "sell" then T:AddLine(L["Right-click at a merchant: sell it"], 0.3, 0.76, 0.42, true)
        elseif act == "auction" then T:AddLine(L["Right-click at the auction house: post it at John's price"], 0.3, 0.76, 0.42, true) end
        T:AddLine(L["Right-click: send to another character. Shift-click: select several."], 0.6, 0.63, 0.68, true)
        T:Show()
    end
    local gsf = _G.CreateFrame("ScrollFrame", "TorporSimButlerGridScroll", f, "UIPanelScrollFrameTemplate")
    local canvas = _G.CreateFrame("Frame", nil, gsf)
    canvas:SetSize(600, 300); gsf:SetScrollChild(canvas)
    local heads, cells = {}, {}
    local function head(i)
        if heads[i] then return heads[i] end
        local h = _G.CreateFrame("Button", nil, canvas)
        h:SetHeight(B.HEAD_H)
        h.t = Th.Heading(h, "", 11); h.t:SetPoint("LEFT", 0, 0); h.t:SetWordWrap(false)
        h:SetScript("OnClick", function(self) if self.key then V.closed[self.key] = not V.closed[self.key] or nil; f:Refresh() end end)
        heads[i] = h
        return h
    end
    local function cell(i)
        if cells[i] then return cells[i] end
        local c = _G.CreateFrame("Button", nil, canvas)
        c.ic = Th.Icon(c, B.CELL); c.ic:SetAllPoints()
        c.n = c:CreateFontString(nil, "OVERLAY", "NumberFontNormal"); c.n:SetPoint("BOTTOMRIGHT", -2, 2); c.n:SetJustifyH("RIGHT")
        pcall(c.RegisterForClicks, c, "LeftButtonUp", "RightButtonUp")
        c:SetScript("OnClick", onCell)
        c:SetScript("OnEnter", cellTip)
        c:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
        cells[i] = c
        return c
    end
    -- groups -> positions on the canvas (only what is shown gets a frame; pooled)
    local function paintGrid(groups)
        local w, h = num(gsf:GetWidth()) or 600, num(gsf:GetHeight()) or 300
        V.flowW = w
        local fl = B.Flow(groups, w, h)
        V.flow = fl
        local nh, nc = 0, 0
        local step = fl.cell + B.GAP
        for _, pl in ipairs(fl.places) do
            local g = pl.g
            nh = nh + 1
            local hd = head(nh)
            hd.key = "g:" .. g.key
            hd.t:SetText((V.closed[hd.key] and "+ " or "- ") .. B.GroupHead(g, coin))
            hd:ClearAllPoints(); hd:SetPoint("TOPLEFT", canvas, "TOPLEFT", pl.x, -pl.y); hd:SetWidth(pl.w); hd:Show()
            if not g.closed then
                for k, it in ipairs(g.items) do
                    nc = nc + 1
                    local c = cell(nc)
                    local col, row = (k - 1) % pl.cols, floor((k - 1) / pl.cols)
                    c:ClearAllPoints(); c:SetPoint("TOPLEFT", canvas, "TOPLEFT", pl.x + col * step, -(pl.y + B.HEAD_H + row * step))
                    c:SetSize(fl.cell, fl.cell)
                    c.f, c.who, c.count = it.f, it.who, it.n
                    c.n:SetText(it.n > 1 and tostring(it.n) or "")
                    c.ic:SetItem(it.f.icon or QMARK, V.sel[it.id] and 5 or it.f.quality)
                    if c.ic.SetBackdropBorderColor and V.sel[it.id] then c.ic:SetBackdropBorderColor(1, 0.82, 0, 1) end
                    c:Show()
                end
            end
        end
        for i = nh + 1, #heads do heads[i]:Hide() end
        for i = nc + 1, #cells do cells[i]:Hide() end
        canvas:SetSize(w, max(fl.height, 1))
    end
    if gsf.HookScript then gsf:HookScript("OnSizeChanged", function() if V.view ~= "todo" and V.groups then paintGrid(V.groups) end end) end
    -- footer bar
    local footBar = Th.Panel(f, Th.C.panel2, Th.C.border)
    footBar:SetPoint("BOTTOMLEFT", 2, 2); footBar:SetPoint("BOTTOMRIGHT", -2, 2); footBar:SetHeight(24)
    local goldB = Th.Button(footBar, L["Send gold..."], 90, function() f:Pick(nil, true) end, false, 20); goldB:SetPoint("RIGHT", -2, 0)
    goldB.tip = L["Plan gold for another character: it is filled into the mail when you are at a mailbox on the sender"]
    local selB = Th.Button(footBar, L["Send selected to..."], 150, function() local ids = {}; for id in pairs(V.sel) do ids[#ids + 1] = id end; table.sort(ids); f:Pick(ids) end, true, 20)
    selB:SetPoint("RIGHT", goldB, "LEFT", -4, 0)
    f.foot = Th.Text(footBar, "", Th.C.text); f.foot:SetPoint("LEFT", 8, 0); f.foot:SetPoint("RIGHT", selB, "LEFT", -8, 0); f.foot:SetWordWrap(false)
    V.sel, V.src = {}, {}

    -- "Send to...": a small panel over the page (no window). ids: items (their facts and sources from the last bag view); gold: gold mode
    local pk = Th.Panel(f, Th.C.bg, Th.C.gold)
    pk:SetSize(300, 236); pk:SetPoint("CENTER"); pcall(pk.SetFrameLevel, pk, (num(pc(f.GetFrameLevel, f)) or 1) + 20); pk:EnableMouse(true); pk:Hide()
    pk.title = Th.Heading(pk, "", 13); pk.title:SetPoint("TOPLEFT", 10, -10); pk.title:SetPoint("RIGHT", -34, 0); pk.title:SetWordWrap(false)
    local pkX = Th.Button(pk, "X", 22, function() pk:Hide() end, false, 20); pkX:SetPoint("TOPRIGHT", -6, -6)
    pk.from = Th.Button(pk, "", 280, nil, false, 20); pk.from:SetPoint("TOPLEFT", 10, -34)
    pk.from.tip = L["Click: the next character or place that has it"]
    local okq, qb = pcall(_G.CreateFrame, "EditBox", nil, pk, "InputBoxTemplate")
    if not okq then qb = _G.CreateFrame("EditBox", nil, pk) end
    qb:SetSize(70, 20); qb:SetAutoFocus(false); qb:SetPoint("TOPLEFT", 16, -60); pcall(qb.SetNumeric, qb, true)
    pk.qlab = Th.Text(pk, "", Th.C.muted); pk.qlab:SetPoint("LEFT", qb, "RIGHT", 8, 0)
    pk.warn = Th.Text(pk, "", Th.C.text); pk.warn:SetPoint("TOPLEFT", 10, -86); pk.warn:SetPoint("RIGHT", -10, 0); pk.warn:SetWordWrap(true)
    pk.dest = {}
    function f.Pick(_, ids, gold)
        local X = ns.Transfer
        if not X then return end
        local chars = X.Chars()
        local srcs
        if gold then
            srcs = { { key = meKey(), name = pc(_G.UnitName, "player") or "?" } } -- you first, then the alts it can mail to
            for _, c in ipairs(X.Destinations(chars, meKey())) do srcs[#srcs + 1] = c end
        else
            if not ids or #ids == 0 then return end
            srcs = V.src[ids[1]] or {}
        end
        pk.ids, pk.gold, pk.si, pk.srcs = ids, gold, 1, srcs
        local function paint()
            local s = pk.srcs[pk.si]
            local from = s and s.key
            pk.from:SetText(s and string.format(L["From: %s%s"], s.name, s.place and (" (" .. L[s.place] .. ")") or "") or L["From: ?"])
            local warn = {}
            if gold then
                pk.title:SetText(L["Send gold to..."]); pk.qlab:SetText(L["gold"]); qb:Show()
            elseif #ids == 1 then
                local fx = V.facts and V.facts[ids[1]] or {}
                pk.title:SetText(string.format(L["Send %s to..."], fx.name or ("item:" .. ids[1]))); qb:Show()
                pk.qlab:SetText(string.format(L["of %d"], s and s.n or 0))
                if not qb:HasFocus() then qb:SetText(tostring(s and s.n or 1)) end
                local ok, why = X.Mailable(fx)
                if not ok then warn[#warn + 1] = "|cffD92B2B" .. why .. "|r" end
            else
                pk.title:SetText(string.format(L["Send %d selected to..."], #ids)); qb:Hide(); pk.qlab:SetText(L["all of each, from where each has most"])
                for _, id in ipairs(ids) do local ok, why = X.Mailable(V.facts and V.facts[id] or {}); if not ok then warn[#warn + 1] = "|cffD92B2B" .. ((V.facts[id] or {}).name or id) .. ": " .. why .. "|r" end end
            end
            if not gold then warn[#warn + 1] = string.format(L["Postage: %s per stack attached. Nothing is sent until you press Send at a mailbox."], coin(X.POSTAGE)) end
            pk.warn:SetText(table.concat(warn, "\n"))
            local dests = from and X.Destinations(chars, from) or {}
            for i = 1, max(#dests, #pk.dest) do
                local b = pk.dest[i]
                if not b and i <= #dests then
                    b = Th.Button(pk, "", 136, nil, true, 20); pk.dest[i] = b
                    b:SetPoint("TOPLEFT", 10 + ((i - 1) % 2) * 142, -144 - floor((i - 1) / 2) * 24)
                end
                if b and i <= #dests and i <= 6 then
                    local d = dests[i]
                    b:SetText(d.name); b:Show()
                    b:SetScript("OnClick", function()
                        local jobs, errs = X.DB(), {}
                        if gold then
                            local _, why = X.PlanGold(jobs, { gold = (num(qb:GetText()) or 0) * 10000, from = from, to = d.key, at = pc(_G.time) }, chars)
                            if why then errs[#errs + 1] = why end
                        else
                            for _, id in ipairs(ids) do
                                local ss = #ids == 1 and s or (V.src[id] or {})[1]
                                local qty = #ids == 1 and num(qb:GetText()) or (ss and ss.n)
                                if ss then
                                    local _, why = X.Plan(jobs, { item = id, qty = min(qty or 0, ss.n), from = ss.key, place = ss.place, to = d.key, at = pc(_G.time) }, V.facts[id] or {}, chars)
                                    if why then errs[#errs + 1] = ((V.facts[id] or {}).name or id) .. ": " .. why end
                                end
                            end
                        end
                        if #errs > 0 then pk.warn:SetText("|cffD92B2B" .. table.concat(errs, "\n") .. "|r"); return end
                        V.sel = {}
                        pk:Hide(); f:Refresh()
                    end)
                elseif b then b:Hide() end
            end
            if #dests == 0 then pk.warn:SetText(pk.warn:GetText() .. "\n" .. L["No other character on this realm and faction yet: log in on it once."]) end
        end
        pk.from:SetScript("OnClick", function() pk.si = pk.si % max(1, #pk.srcs) + 1; paint() end)
        if gold then qb:SetText("") end
        paint(); pk:Show()
    end

    function f.SetView(_, v) V.view = v end

    local function paintHeader(goals, met)
        local bag = V.view ~= "todo"
        for _, b in ipairs(chipB) do if bag then b:Show() else b:Hide() end end
        if bag then
            local top = flowChips() - 10 -- padding under the chips: the first group head never sits under them
            for _, sf in ipairs({ gsf, list.sf }) do
                sf:ClearAllPoints(); sf:SetPoint("TOPLEFT", f, "TOPLEFT", 4, top); sf:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -22, 30)
            end
        else
            list.sf:ClearAllPoints(); list.sf:SetPoint("TOPLEFT", f, "TOPLEFT", 4, -60); list.sf:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -22, 30)
        end
        if bag then purse:Hide(); metT:Hide(); segBox:Hide(); modeB:Show() else purse:Show(); metT:Show(); segBox:Show(); modeB:Hide() end
        for k, b in pairs(vb) do b:SetText((k == V.view and "|cffF0B938" or "") .. L[({ todo = "To-do", bags = "Bags", bank = "Bank", all = "Everyone" })[k]] .. (k == V.view and "|r" or "")) end
        sbHint:SetText(V.view == "todo" and L["Search your bags"] or L["Search all your characters"])
        modeB:SetText(V.listMode and L["Grid"] or L["List"])
        if bag then return end
        purse:SetText(string.format(L["Purse: %s"], coin(pc(_G.GetMoney) or 0)))
        metT:SetText(#goals > 0 and string.format(L["%d of %d met"], met, #goals) or "")
        local w = (num(segBox:GetWidth()) or 400)
        local sw = #goals > 0 and (w - (#goals - 1) * 3) / #goals or w
        for i = 1, max(#goals, #segs) do
            local t = segs[i]
            if not t and i <= #goals then t = Th.Fill(segBox, Th.C.panel2); segs[i] = t end
            if t then
                if i <= #goals then
                    local c = goals[i].ready and Th.C.green or Th.C.panel2
                    t:SetVertexColor(c[1], c[2], c[3], 1); t:ClearAllPoints(); t:SetPoint("TOPLEFT", (i - 1) * (sw + 3), 0); t:SetSize(max(1, sw), 6); t:Show()
                else t:Hide() end
            end
        end
    end

    local function todoRows()
        local rows = {}
        local d = B.ToDoData(V.q)
        V.free = d.free
        -- jobs: at most 15 rows, then "Show N more"; the writs group opens to its writs
        local jobs = {}
        for _, j in ipairs(d.jobs) do
            jobs[#jobs + 1] = j
            if j.group then
                j.text = (V.open[j.group] and "- " or "+ ") .. j.text:gsub("^[+-] ", "")
                if V.open[j.group] then for _, ch in ipairs(j.children or {}) do jobs[#jobs + 1] = ch end end
            end
        end
        jobs = B.CapJobs(jobs, 15, V.jobsAll)
        rows[#rows + 1] = { head = true, key = "jobs", text = L["Jobs"], count = #d.jobs }
        if not V.closed.jobs then for _, j in ipairs(jobs) do rows[#rows + 1] = j end end
        for _, s in ipairs(B.SECTIONS) do
            local sec = d.secs[s[1]]
            if s[1] ~= "jobs" and sec.count > 0 then
                local val = (s[1] == "sell" or s[1] == "auction" or s[1] == "wait") and coin(sec.total) or ""
                rows[#rows + 1] = { head = true, key = s[1], text = L[s[2]], count = sec.count, val = val }
                if not V.closed[s[1]] then
                    for _, it in ipairs(sec.items) do
                        local fx = it.f
                        local sub
                        if s[1] == "sell" then sub = L["Vendor pays more"]
                        elseif s[1] == "auction" then sub = string.format(L["Auction: you get about %s each"], coin(it.each))
                        elseif s[1] == "wait" and ns.Sell.WaitText then sub = ns.Sell.WaitText(fx, coin)
                        elseif s[1] == "quest" then sub = fx.questNeed and string.format(L["%s needs %d more"], fx.questNeed.title, fx.questNeed.more) or (fx.questStart and L["Starts a quest"]) or L["Quest item"]
                        elseif s[1] == "look" then sub = fx.upgrade and string.format(L["Possible upgrade (+%.1f)"], fx.gain or 0) or L["Binds when equipped: worth checking"]
                        elseif s[1] == "keep" then sub = fx.why or L["Keep"] end
                        rows[#rows + 1] = { text = (fx.name or ("item:" .. it.id)) .. (it.n > 1 and (" x" .. it.n) or ""), sub = sub, icon = fx.icon, quality = fx.quality,
                            val = (it.total > 0 and s[1] ~= "keep") and coin(it.total) or "" }
                    end
                end
            end
        end
        local goals, met = B.Goals(num(pc(_G.GetMoney)) or 0, d.goals)
        rows[#rows + 1] = { head = true, key = "goals", text = L["Gold goals"], count = string.format(L["%d of %d met"], met, #goals) }
        if not V.closed.goals then
            for _, g in ipairs(goals) do
                local away = g.away and g.away > 0 and string.format(plural(g.away, "%d level away", "%d levels away"), g.away) or g.detail
                rows[#rows + 1] = { text = g.label, sub = string.format("%s / %s%s", coin(g.have), coin(g.cost), away and (" · " .. away) or ""), goal = g,
                    val = B.GoalText(g, coin), icon = g.key == "riding" and "Interface\\Icons\\Ability_Mount_RidingHorse" or g.key == "spells" and "Interface\\Icons\\INV_Misc_Book_11" or "Interface\\Icons\\INV_Misc_Note_01" }
                local link = g.key == "riding" and B.MountLink and B.MountLink()
                if link then rows[#rows].btn, rows[#rows].onBtn = link[1], link[2] end
            end
        end
        f.foot:SetText(string.format(plural(d.foot.items, "To sell: %d item, %s", "To sell: %d items, %s"), d.foot.items, coin(d.foot.total)))
        return rows, goals, met
    end

    local function bagRows()
        local C = ns.Chars
        if C and C.Save then pcall(C.Save) end
        local chars = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.chars or {}
        local entries = B.Entries(chars, V.view, meKey())
        local function factsOf(id) return B.FactsOf(id) end
        local function nameOf(id) return factsOf(id).name end
        local rows = {}
        V.isGrid = false
        V.facts, V.src = setmetatable({}, { __index = function(_, id) return factsOf(id) end }), setmetatable({}, { __index = function(t, id) local s = B.Sources(entries, id); rawset(t, id, s); return s end })
        if V.listMode or (V.view == "all" and V.q ~= "") then
            for _, r in ipairs(B.Search(entries, V.q, nameOf)) do
                local fx = factsOf(r.id)
                if not next(V.chips) or (function() for k in pairs(V.chips) do if B.Chip(k, fx, r.n) then return true end end end)() then
                    rows[#rows + 1] = { text = r.name, sub = r.char, val = tostring(r.n), icon = fx.icon, quality = fx.quality }
                end
            end
        else
            local q = low(V.q)
            local shown = {}
            for _, e in ipairs(entries) do if q == "" or low(nameOf(e.id)):find(q, 1, true) then shown[#shown + 1] = e end end
            local groups = B.Grid(shown, factsOf, V.chips)
            for _, g in ipairs(groups) do g.closed = V.closed["g:" .. g.key] end
            V.groups, V.isGrid = groups, true
        end
        local total = 0
        for _, e in pairs(chars) do if type(e) == "table" then total = total + (num(e.money) or 0) end end
        local _, _, free = B.ReadBags()
        f.foot:SetText(string.format(L["Free: %d · Gold: %s · All characters: %s"], free, coin(pc(_G.GetMoney) or 0), coin(total)))
        return rows
    end

    function f.Refresh()
        local okR, err = pcall(function()
            local goals, met = {}, 0
            V.isGrid = false
            if V.view == "todo" then V.rows, goals, met = todoRows()
            else
                local rows = bagRows()
                if V.isGrid then V.grows, V.rows = rows, {} else V.rows, V.grows = rows, {} end
            end
            paintHeader(goals, met)
            list.show(not V.isGrid)
            if V.isGrid then gsf:Show() else gsf:Hide() end
            if V.isGrid then paintGrid(V.groups) else list.update(#V.rows) end
            if next(V.sel) and V.view ~= "todo" then selB:Show() else selB:Hide() end
        end)
        if not okR and ns.Log and ns.Log.Error then pcall(ns.Log.Error, "Butler", err) end
        if not okR then f.foot:SetText("|cffD92B2B" .. tostring(err) .. "|r") end
    end
    B.page = f
    return f
end

---------------------------------------------------------------- wiring
if _G.CreateFrame then
    pcall(function()
        local fr = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_LOGIN", "ADDON_LOADED", "TRAINER_SHOW", "TRAINER_UPDATE", "BAG_UPDATE_DELAYED", "OWNED_AUCTIONS_UPDATED", "AUCTION_OWNED_LIST_UPDATE",
            "QUEST_LOG_UPDATE", "SKILL_LINES_CHANGED", "TRADE_SKILL_CLOSE", "PLAYER_LEVEL_UP" }) do pcall(fr.RegisterEvent, fr, e) end
        local queued = false
        fr:SetScript("OnEvent", (ns.Guard or function(_, fn) return fn end)("Butler.OnEvent", function(_, e, a1)
            if e == "BAG_UPDATE_DELAYED" then B.Dirty("bags")
            elseif e == "QUEST_LOG_UPDATE" or e == "SKILL_LINES_CHANGED" or e == "TRADE_SKILL_CLOSE" or e == "PLAYER_LEVEL_UP" or e == "TRAINER_UPDATE" then B.Dirty("ctx") end
            if e == "PLAYER_LOGIN" or e == "ADDON_LOADED" then B.HookBaganator()
            elseif e == "TRAINER_SHOW" or e == "TRAINER_UPDATE" then B.ScanTrainer()
            elseif e == "OWNED_AUCTIONS_UPDATED" or e == "AUCTION_OWNED_LIST_UPDATE" then onAuction() end
            if (e == "BAG_UPDATE_DELAYED" or e == "PLAYER_LOGIN") and not queued then
                queued = true -- one refresh a second at most (item data arriving for a whole bank: one redraw), never in combat
                local T = _G.C_Timer
                local function run()
                    queued = false
                    if pc(_G.InCombatLockdown) then return end
                    if B.baganator then pcall(B.RefreshMarks) end
                    if B.page and B.page:IsVisible() then B.page:Refresh() end
                end
                if T and T.After then T.After(1, run) else run() end
            end
        end))
    end)
end
-- an item's data arrived (Panels' bus, once per burst): its facts again, so the To-do shows its name and icon, not "item:id" and "?"
function B.OnItemLoaded(ids)
    for id in pairs(type(ids) == "table" and ids or {}) do B.Dirty("item", id) end
    if B.baganator then pcall(B.RefreshMarks) end
    if B.page and B.page:IsVisible() and not pc(_G.InCombatLockdown) then B.page:Refresh() end
end
if ns.Panels and ns.Panels.OnItemLoaded then ns.Panels.OnItemLoaded(B.OnItemLoaded) end
local U = ns.UI
if U and U.AddTab then
    local pg
    U.AddTab("john", L["John's"], function(pane) pg = B.Build(pane); if pg then pg:Refresh() end end, function() if pg then pg:Refresh() end end)
end
return B
