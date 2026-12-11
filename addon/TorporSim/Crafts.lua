-- TorporSim: the Market tab's "Crafts" and "Prof. levelling" pages (owner 2026-12-08; layout ideas after Forever Craft Assistant, which is
-- MIT, but no code, text, data or art taken from it: written from scratch). Data: TorporSim_Guild's Crafts.lua (OneForAll recipes and rank
-- fees, WhatsTraining/OneForAll trainers, CMaNGOS vendor lists; built by tools/build-guild-addon.mjs). Prices: our scans (Market.Price),
-- else TradeSkillMaster's market value; vendor prices seen at a merchant, else an estimate (4x what the vendor pays, "Vendor est.").
-- Legacy talents (WoW Forever account perks) are read from C_Traits by name, or set by hand in Settings; they change the sums:
-- Master Chef +10% cooking output per rank, Bartering -5% vendor prices per rank, Working Overtime +4% skill-up chance per rank.
-- Pure maths first (tested in tests/crafts_test.lua), then the two pages. Every client call under pcall; nothing is bought or crafted.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local CB = {}
ns.Crafts = CB

local function pass(ok, ...) if ok then return ... end end
-- every return value: GetItemInfo's sell price is the 11th (owner 2026-12-08: a 5-value cut made every vendor estimate nil)
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max
local CUT = 0.05
CB.CUT, CB.VENDOR_X = CUT, 4 -- the AH keeps 5%; a vendor sells most trade goods for about 4x what it pays for them

---------------------------------------------------------------- legacy talents (pure)
CB.TALENTS = {
    { key = "chef", name = "Master Chef", max = 5, per = 0.10, text = "+%d%% cooking output" },
    { key = "barter", name = "Bartering", max = 2, per = 0.05, text = "-%d%% vendor prices" },
    { key = "overtime", name = "Working Overtime", max = 5, per = 0.04, text = "+%d%% skill-up chance" },
}
local TAL = {}
for _, t in ipairs(CB.TALENTS) do TAL[t.key] = t end
-- manual (Settings) wins over detected; -> {chef, barter, overtime} ranks, clamped
function CB.Ranks(manual, detected)
    local out = {}
    for _, t in ipairs(CB.TALENTS) do
        local v = type(manual) == "table" and num(manual[t.key]) or nil
        if v == nil then v = type(detected) == "table" and num(detected[t.key]) or 0 end
        out[t.key] = max(0, min(t.max, floor(v)))
    end
    return out
end
-- expected items per craft multiplier (Master Chef: a chance per rank of an extra result, cooking only)
function CB.Yield(prof, ranks) return prof == "Cooking" and 1 + TAL.chef.per * ((ranks or {}).chef or 0) or 1 end
function CB.VendorMult(ranks) return 1 - TAL.barter.per * ((ranks or {}).barter or 0) end
-- lines for the talents that change this recipe's sums
function CB.TalentLines(prof, ranks, usesVendor)
    ranks = ranks or {}
    local out = {}
    local function add(k) local t = TAL[k]; out[#out + 1] = string.format("%s %d/%d: " .. L[t.text], L[t.name], ranks[k], t.max, floor(t.per * ranks[k] * 100 + 0.5)) end
    if prof == "Cooking" and (ranks.chef or 0) > 0 then add("chef") end
    if usesVendor and (ranks.barter or 0) > 0 then add("barter") end
    if (ranks.overtime or 0) > 0 then add("overtime") end
    return out
end

---------------------------------------------------------------- skill-up colour and chance (pure)
-- r = {req, y, g, gr} from the data; gr 0 = no skill-up data
function CB.Colour(skill, r)
    if not (r and num(r.gr) and r.gr > 0) then return "unknown" end
    if skill < (r.req or 1) then return "unlearned" end
    if skill < (r.y or 0) then return "optimal" end
    if skill < (r.g or 0) then return "medium" end
    if skill < r.gr then return "easy" end
    return "trivial"
end
CB.HEX = { optimal = "ffff8040", medium = "ffffff00", easy = "ff40bf40", trivial = "ff808080", unlearned = "ffd92b2b", unknown = "ff9aa0ad" }
CB.COLOUR_NAME = { optimal = "Orange", medium = "Yellow", easy = "Green", trivial = "Grey", unlearned = "Too low", unknown = "Unknown" }
-- chance of a skill point from one craft at `skill`: 1 until yellow, then falls in a line to 0 at grey (classic rule); Working Overtime
-- adds 4% per rank (never past 1, never to a grey recipe)
function CB.Chance(skill, r, ranks)
    if not (r and num(r.gr) and r.gr > 0) or skill < (r.req or 1) or skill >= r.gr then return 0 end
    local y = r.y or 0
    local c = (skill < y or r.gr <= y) and 1 or (r.gr - skill) / (r.gr - y)
    return min(1, c + TAL.overtime.per * ((ranks or {}).overtime or 0))
end

---------------------------------------------------------------- prices and the profit breakdown (pure)
-- env: auction(id) -> copper | nil; vendor(id) -> copper, kind ("Vendor" | "Vendor est.") | nil; crafted(id) -> copper per item | nil;
-- have(id) -> count. The cheapest source wins.
-- A reagent a vendor sells (vendorItem) is priced from the vendor only: AH listings of vendor goods are often absurd (owner 2026-12-08:
-- Hot Spices at 79g); no vendor price yet = no price.
function CB.MatPrice(id, env)
    local best, src
    local function try(v, s) v = num(v); if v and (not best or v < best) then best, src = v, s end end
    if env.vendorItem and env.vendorItem(id) then
        if env.vendor then local v, k = env.vendor(id); try(v, k or "Vendor") end
        return best, src
    end
    try(env.auction and env.auction(id), "Auction")
    if env.vendor then local v, k = env.vendor(id); try(v, k or "Vendor") end
    try(env.crafted and env.crafted(id), "Crafted")
    return best, src
end
-- rec = data recipe {i, c, r = {id, n, ...}}; -> {sell, made, gross, cut, cost, profit, margin, mats = {{id, n, each, total, src, have}},
-- partial (a reagent without a price), canCraft, vendorUsed}
function CB.Breakdown(rec, prof, env, ranks)
    local b = { made = (rec.c or 1) * CB.Yield(prof, ranks), mats = {}, cost = 0, canCraft = nil }
    b.sell = rec.i and env.auction and num((env.sell or env.auction)(rec.i)) or nil
    b.thin = b.sell and env.thin and env.thin(rec.i) or nil
    local r = rec.r or {}
    for i = 1, #r - 1, 2 do
        local id, n = r[i], r[i + 1]
        local each, src = CB.MatPrice(id, env)
        local have = env.have and num(env.have(id)) or 0
        local m = { id = id, n = n, each = each, total = each and each * n or nil, src = src, have = have }
        b.mats[#b.mats + 1] = m
        if each then b.cost = b.cost + m.total else b.partial = true end
        if src == "Vendor" or src == "Vendor est." then b.vendorUsed = true end
        local can = floor(have / max(1, n))
        b.canCraft = b.canCraft and min(b.canCraft, can) or can
    end
    b.cost = floor(b.cost + 0.5)
    if b.sell then
        b.gross = floor(b.sell * b.made + 0.5)
        b.cut = b.gross - floor(b.gross * (1 - (env.cutOf and env.cutOf(rec.i) or env.cut or CUT)))
        b.profit = b.gross - b.cut - b.cost
        b.margin = b.cost > 0 and b.profit / b.cost or nil
    end
    return b
end

-- the Crafts list. entries: {{rec, prof, learned (this character), by (an alt's name)}}; o = {query, prof, showUnlearned, alts,
-- profitable, priced, nameOf(id)}. -> rows (sorted: profit, high first; no price last), counts {n, profitable}
function CB.Rows(entries, env, ranks, o)
    o = o or {}
    local q = tostring(o.query or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    local nameOf = o.nameOf or function() return nil end
    local function hit(e)
        if q == "" then return true end
        if tostring(e.rec.n or ""):lower():find(q, 1, true) then return true end
        local r = e.rec.r or {}
        for i = 1, #r - 1, 2 do local n = nameOf(r[i]); if n and n:lower():find(q, 1, true) then return true end end
        return false
    end
    local out, nprof = {}, 0
    for _, e in ipairs(entries) do
        -- o.upgrade(id): equipment upgrades only; o.maxed(rec): true hides it; o.craftable: reagents for one in the bags; o.hideThin
        local ok = (not o.prof or e.prof == o.prof) and (e.learned or (o.alts and e.by) or o.showUnlearned)
            and (not o.upgrade or (e.rec.i and o.upgrade(e.rec.i))) and not (o.maxed and o.maxed(e.rec))
        if ok and hit(e) then
            local b = CB.Breakdown(e.rec, e.prof, env, ranks)
            if (not o.priced or (b.sell and not b.partial)) and (not o.profitable or (b.profit and b.profit > 0 and not b.partial))
                and (not o.craftable or (b.canCraft or 0) > 0) and not (o.hideThin and b.thin) then
                out[#out + 1] = { rec = e.rec, prof = e.prof, learned = e.learned, by = e.by, b = b }
                if b.profit and b.profit > 0 and not b.partial then nprof = nprof + 1 end
            end
        end
    end
    CB.SortRows(out, "profit", true) -- thin markets below the liquid ones
    return out, { n = #out, profitable = nprof }
end

-- one auction house's side of the "Profit breakdown, for one craft": title, sells for, its cut, reagent cost, profit, margin (lines)
function CB.SideLines(b, title, cut, fmt)
    local t = { "|cffF0B938" .. title .. "|r" }
    local function line(a, v) t[#t + 1] = "|cff9AA0AD" .. a .. "|r  " .. v end
    line(L["Sells for"], b.sell and fmt.coin(b.sell) or L["no price"])
    line(string.format(L["AH cut %d%%"], floor((cut or CUT) * 100 + 0.5)), b.cut and ("-" .. fmt.coin(b.cut)) or "-")
    line(L["Reagents"], (b.partial and "|cffFF9F1C" .. L["partly unpriced"] .. "|r " or "") .. fmt.coin(b.cost))
    line(L["Profit"], fmt.profit(b.profit))
    line(L["Margin"], fmt.pct(b.margin))
    return t
end

-- an auction price against TSM's market value: over 3x TSM's is an outlier (one odd listing), so TSM's is used; either alone as is
function CB.GuardAuction(p, ref)
    p, ref = num(p), num(ref)
    if p and ref and p > ref * 3 then return ref end
    return p or ref
end

-- what a craft really sells for (owner 2026-12-09: "Lionheart Helm sells 515g, +127%" from 2 listings). o = {mv7 = {market values of
-- the last 7 days}, now (this scan's), tsm = {market, historical}, avg14, listings (auctions up), demand}. The median of the 7 days
-- (else now), capped by the lower of TSM's market and historical. A thin market (under 3 listings, or Low demand): the lower of TSM
-- historical and our 14-day average instead, when either is known. -> price | nil, thin
function CB.RobustSell(o)
    local list = {}
    for _, v in ipairs(o.mv7 or {}) do v = num(v); if v and v > 0 then list[#list + 1] = v end end
    table.sort(list)
    local v
    if #list > 0 then local m = (#list + 1) / 2; v = (list[floor(m)] + list[ceil(m)]) / 2 else v = num(o.now) end
    local t = type(o.tsm) == "table" and o.tsm or {}
    local cap = (num(t.market) and num(t.historical)) and min(t.market, t.historical) or num(t.market) or num(t.historical)
    if v and cap then v = min(v, cap) end
    local thin = (num(o.listings) ~= nil and o.listings < 3) or o.demand == "Low"
    if thin then
        local h, a = num(t.historical), num(o.avg14)
        local alt = (h and a) and min(h, a) or h or a
        if alt then v = v and min(v, alt) or alt end
    end
    return v and floor(v + 0.5) or nil, thin or nil
end
-- margins past 999% read "> 999%" (a thin listing, or a near-free reagent)
function CB.PctText(m, signed)
    if not m then return "-" end
    if m > 9.99 then return "> 999%" end
    return signed and signed(m) or (floor(m * 100 + 0.5) .. "%")
end

-- the flip route: every reagent from the cheaper AH (eF: the faction env, eN: the neutral one), the product sold on the AH that
-- pays more after its cut. Vendor / crafted reagents as on the faction side.
function CB.FlipEnv(eF, eN)
    local e = { vendor = eF.vendor, crafted = eF.crafted, have = eF.have, flip = true }
    function e.auction(id) local a, b = eF.auction(id), eN.auction(id); return (a and b) and min(a, b) or a or b end
    local function best(id)
        local a, b = (eF.sell or eF.auction)(id), (eN.sell or eN.auction)(id)
        if a and (not b or a * (1 - eF.cut) >= b * (1 - eN.cut)) then return a, eF.cut, eF.key, eF end
        if b then return b, eN.cut, eN.key, eN end
    end
    function e.sell(id) return (best(id)) end
    function e.thin(id) local x = select(4, best(id)); return x and x.thin and x.thin(id) or nil end
    function e.cutOf(id) return (select(2, best(id))) end
    function e.sellKey(id) return (select(3, best(id))) end
    return e
end
-- "Buy reagents on Blackwater, sell on Alliance: +4s each" for a flip breakdown b (CB.FlipEnv), nil without a sale price
function CB.FlipText(rec, b, eF, eN, fmt)
    if not (b.sell and b.profit) then return nil end
    local keys, n = {}, 0
    for _, m in ipairs(b.mats) do
        if m.src == "Auction" then
            local a, x = eF.auction(m.id), eN.auction(m.id)
            local k = (a and (not x or a <= x)) and eF.key or eN.key
            if not keys[k] then keys[k] = true; n = n + 1 end
        end
    end
    local function nm(k) return k == "Neutral" and L["Blackwater"] or L[k or "?"] end
    local buy = n == 0 and L["Reagents from vendors"] or n > 1 and L["Buy reagents on both"] or string.format(L["Buy reagents on %s"], nm(next(keys)))
    return string.format(L["%s, sell on %s: %s each"], buy, nm(CB.FlipEnv(eF, eN).sellKey(rec.i)), fmt(b.profit))
end

---------------------------------------------------------------- where to learn (pure)
-- the rank a recipe needs (index into ranks): the first whose cap is above the learn skill
function CB.RankFor(ranks, req)
    for i, r in ipairs(ranks or {}) do if (req or 1) < (r.cap or 0) then return i end end
    return #(ranks or {})
end
-- locs {{map, x, y, zone, name}}; pos {map, x, y} | nil -> same map first by distance, then by zone and name. ponytail: other zones are not
-- ordered by travel distance; a continent graph would do that
function CB.Nearest(locs, pos)
    local out = {}
    for _, l in ipairs(locs or {}) do out[#out + 1] = l end
    local function d(l) if pos and l.map == pos.map and l.x and pos.x then return (l.x - pos.x) ^ 2 + (l.y - pos.y) ^ 2 end end
    table.sort(out, function(a, b)
        local da, db = d(a), d(b)
        if (da == nil) ~= (db == nil) then return da ~= nil end
        if da and da ~= db then return da < db end
        if tostring(a.zone) ~= tostring(b.zone) then return tostring(a.zone) < tostring(b.zone) end
        return tostring(a.name) < tostring(b.name)
    end)
    return out
end
-- -> {kind, text, locs} for a recipe: trainer (fee), vendor (recipe item), drop, quest, start, unknown
function CB.Learn(rec, pd)
    local k = rec.src
    if k == "trainer" then
        local bit = 2 ^ (CB.RankFor(pd.ranks, rec.req) - 1)
        local locs = {}
        for _, t in ipairs(pd.trainers or {}) do
            if floor((t.mask or 15) / bit) % 2 == 1 then locs[#locs + 1] = { zone = t.zone, x = t.x, y = t.y, name = t.name } end
        end
        return { kind = "trainer", fee = rec.fee, locs = locs }
    elseif k == "vendor" then
        local locs = {}
        for _, v in ipairs(rec.v or {}) do locs[#locs + 1] = { map = v.map, zone = v.zone, x = v.x, y = v.y, name = v.name } end
        return { kind = "vendor", item = rec.ri, locs = locs }
    end
    return { kind = k or "unknown", item = rec.ri, locs = {} }
end

---------------------------------------------------------------- levelling route (pure)
-- recs: {{rec, learned}}; o = {from, to, cap (trained cap; default: the rank of `from`), ranks (profession ranks from the data),
-- talents, cost(rec) -> copper per craft | nil, learnCost(rec) -> copper | nil, vendorRecipes, knownOnly,
-- pick ("cost" lowest cost per point | "crafts" fewest crafts | "profit" lowest cost after selling the result back), back(rec) -> copper
-- one craft gives back, foreign(rec) -> true when it needs another profession's goods you do not carry, ownOnly (those only when
-- nothing else gives a point), specOK(rec) -> false when it needs a specialty you lack, skip(rec) -> true: left out}.
-- Each skill point takes the recipe with the best score per point; an unpriced recipe only when nothing priced is usable.
-- -> {steps = {{kind = "craft" | "train" | "gap", from, to, rec, crafts, each, cost, learn, per, foreign}}, mats, train, total, reach}
local UNPRICED = 1e12
CB.FOREIGN_X = 1.2 -- ponytail: another profession's goods must be 20% cheaper per point to win (owner 2026-12-09: "it's leatherworking")
function CB.Route(recs, o)
    local from, to = floor(num(o.from) or 1), floor(num(o.to) or 300)
    local pr = o.ranks or {}
    local cap = num(o.cap)
    if not cap then cap = from <= 1 and 0 or ((pr[CB.GroupOf(pr, from)] or {}).cap or 300) end -- skill 1 without a cap: Apprentice still to train
    local out = { steps = {}, mats = 0, train = 0, total = 0, unpriced = false }
    local usable, specs = {}, {}
    for _, e in ipairs(recs) do
        local s = e.rec.src
        if (e.learned or (not o.knownOnly and (s == "trainer" or s == "start" or (s == "vendor" and o.vendorRecipes)))) and not (o.skip and o.skip(e.rec)) then
            local u = { rec = e.rec, learned = e.learned, each = o.cost and num(o.cost(e.rec)) or nil, back = o.back and num(o.back(e.rec)) or 0,
                foreign = o.foreign and o.foreign(e.rec) and true or nil }
            if o.specOK and not o.specOK(e.rec) then specs[#specs + 1] = u else usable[#usable + 1] = u end
        end
    end
    local function score(u, c)
        local each = u.each or UNPRICED
        local a, b
        if o.pick == "crafts" then a, b = floor(1000 / c + 0.5), each / c
        elseif o.pick == "profit" then a, b = (u.each and (each - u.back) or UNPRICED) / c, 0
        else a, b = each / c, 0 end
        if u.foreign and a > 0 then a = a * CB.FOREIGN_X end
        return a, b
    end
    local function pickAt(s, own)
        local best, ba, bb, bc
        for _, u in ipairs(usable) do
            if not (own and u.foreign) then
                local c = CB.Chance(s, u.rec, o.talents)
                if c > 0 then
                    local a, b = score(u, c)
                    if not best or a < ba or (a == ba and (b < bb or (b == bb and tostring(u.rec.n) < tostring(best.rec.n)))) then best, ba, bb, bc = u, a, b, c end
                end
            end
        end
        return best, bc
    end
    local paid, last = {}, nil
    local s = from
    while s < to do
        for _, r in ipairs(pr) do -- train the next rank as soon as the skill allows (before the cap stops the climb)
            if r.cap > cap and s >= r.min then
                out.steps[#out.steps + 1] = { kind = "train", at = s, rank = r }
                out.train = out.train + (r.fee or 0); cap = r.cap; last = nil
            end
        end
        if s >= cap then out.steps[#out.steps + 1] = { kind = "gap", from = s, to = to, why = "cap" }; break end
        local best, bc
        if o.ownOnly then best, bc = pickAt(s, true) end
        if not best then best, bc = pickAt(s, false) end
        if not best then
            local spec = false
            for _, u in ipairs(specs) do if CB.Chance(s, u.rec, o.talents) > 0 then spec = true end end
            out.steps[#out.steps + 1] = { kind = "gap", from = s, to = to, why = spec and "specialty" or "none" }; break
        end
        if last and last.u == best then last.to = s + 1; last.exp = last.exp + 1 / bc
        else
            last = { kind = "craft", from = s, to = s + 1, u = best, rec = best.rec, each = best.each, exp = 1 / bc, learned = best.learned,
                foreign = best.foreign, per = best.each and best.each / bc or nil, perBack = best.each and (best.each - best.back) / bc or nil, chance = bc }
            local key = best.rec.s or best.rec.n
            if not best.learned and not paid[key] then
                paid[key] = true
                last.learn = o.learnCost and num(o.learnCost(best.rec)) or nil
                out.train = out.train + (last.learn or 0)
            end
            out.steps[#out.steps + 1] = last
        end
        s = s + 1
    end
    for _, st in ipairs(out.steps) do
        if st.kind == "craft" then
            st.crafts = ceil(st.exp - 1e-9)
            st.cost = st.each and st.each * st.crafts or nil
            if st.cost then out.mats = out.mats + st.cost else out.unpriced = true end
            st.u = nil
        end
    end
    out.reach = s
    out.total = out.mats + out.train
    return out
end
-- rank group of a skill value: 1 Apprentice (1-74) ... 4 Artisan
function CB.GroupOf(ranks, skill)
    for i, r in ipairs(ranks or {}) do if skill < r.cap then return i end end
    return #(ranks or {})
end
-- reagents for n crafts of rec that the bags (and bank) do not cover: {{id, need, have}} with need = all n crafts take
function CB.Missing(rec, n, have)
    local out, r = {}, rec and rec.r or {}
    for i = 1, #r - 1, 2 do
        local need, h = r[i + 1] * n, have and num(have(r[i])) or 0
        if h < need then out[#out + 1] = { id = r[i], need = need, have = h } end
    end
    return out
end
-- materials for the craft steps (only rank group g when given): {{id, need, have, toget, each, total}} sorted by name order of first use;
-- have(id) counts bags (and bank when known); price(id) -> each | nil
function CB.Shopping(steps, have, price, ranks, g)
    local list, by = {}, {}
    for _, st in ipairs(steps or {}) do
        if st.kind == "craft" and (not g or CB.GroupOf(ranks, st.from) == g) then
            local r = st.rec.r or {}
            for i = 1, #r - 1, 2 do
                local id = r[i]
                local m = by[id]
                if not m then m = { id = id, need = 0 }; by[id] = m; list[#list + 1] = m end
                m.need = m.need + r[i + 1] * st.crafts
            end
        end
    end
    for _, m in ipairs(list) do
        m.have = have and num(have(m.id)) or 0
        m.toget = max(0, m.need - m.have)
        m.each = price and num(price(m.id)) or nil
        m.total = m.each and m.each * m.toget or nil
    end
    return list
end


---------------------------------------------------------------- Level Up (pure): skill-up bands, next point, learn next, progress, what to get
CB.BAND = { optimal = "Guaranteed", medium = "Likely", easy = "Small", trivial = "None", unlearned = "Too low", unknown = "Unknown" }
CB.BAND_RANK = { optimal = 3, medium = 2, easy = 1, trivial = 0 }
-- {[item id] = {[profession] = recipe}}: who makes what
function CB.Makers(data)
    local m = {}
    for pname, pd in pairs(data and data.profs or {}) do
        for _, r in ipairs(pd.recipes or {}) do if r.i then m[r.i] = m[r.i] or {}; m[r.i][pname] = m[r.i][pname] or r end end
    end
    return m
end
-- reagents of rec that only another profession makes (alchemy potions), or that come from disenchanting (deMats: Enchanting):
-- {{id, prof}}; have(id) > 0 leaves it out (you carry it)
function CB.Foreign(rec, prof, makers, deMats, have)
    local out, r = {}, rec.r or {}
    for i = 1, #r - 1, 2 do
        local id = r[i]
        local by = makers and makers[id]
        if not (by and by[prof]) then
            local p
            if by then for q in pairs(by) do if not p or q < p then p = q end end end
            if not p and deMats and deMats[id] and prof ~= "Enchanting" then p = "Enchanting" end
            if p and p ~= prof and not (have and (num(have(id)) or 0) >= r[i + 1]) then out[#out + 1] = { id = id, prof = p } end
        end
    end
    return out
end
-- Next Point: every recipe that can give a point at `skill`. recs {{rec, learned}}; o = {talents, cost(rec), back(rec), learnCost(rec),
-- canCraft(rec) -> n, money, showGrey, craftable, subOnly (makes another recipe's reagent), learnNext (unlearned ones you could learn
-- now), canAfford}. -> rows {rec, learned, colour, band, chance, per (crafts per point), cost, real, learn}, counts
function CB.NextPoint(recs, skill, o)
    o = o or {}
    local sub = {}
    if o.subOnly then for _, e in ipairs(recs) do local r = e.rec.r or {}; for i = 1, #r - 1, 2 do sub[r[i]] = true end end end
    local out, n = {}, { optimal = 0, medium = 0, easy = 0, learn = 0 }
    for _, e in ipairs(recs) do
        local rec = e.rec
        local col = CB.Colour(skill, rec)
        if not e.learned and col ~= "unlearned" and col ~= "trivial" and col ~= "unknown" and rec.src ~= "drop" then n.learn = n.learn + 1 end
        local ok = CB.BAND_RANK[col] and (col ~= "trivial" or o.showGrey) and (e.learned or o.learnNext)
            and (not o.subOnly or (rec.i and sub[rec.i])) and (not o.craftable or (o.canCraft and (o.canCraft(rec) or 0) > 0))
        if ok then
            local c = CB.Chance(skill, rec, o.talents)
            local cost = o.cost and num(o.cost(rec)) or nil
            local learn = (not e.learned) and o.learnCost and num(o.learnCost(rec)) or nil
            if not o.canAfford or ((cost or 0) + (learn or 0) <= (num(o.money) or 0) and (cost or learn)) then
                local back = o.back and num(o.back(rec)) or 0
                out[#out + 1] = { rec = rec, learned = e.learned, colour = col, band = CB.BAND[col], chance = c, per = c > 0 and 1 / c or nil,
                    cost = cost, real = cost and cost - back or nil, learn = learn }
                if e.learned and n[col] then n[col] = n[col] + 1 end
            end
        end
    end
    table.sort(out, function(a, b)
        local ra, rb = CB.BAND_RANK[a.colour], CB.BAND_RANK[b.colour]
        if ra ~= rb then return ra > rb end
        if (a.real == nil) ~= (b.real == nil) then return a.real ~= nil end
        if a.real and a.real ~= b.real then return a.real < b.real end
        return tostring(a.rec.n) < tostring(b.rec.n)
    end)
    return out, n
end
-- Learn Next: recipes not learned yet that still give points above `skill`, in the order you can learn them (skill needed, then cost)
function CB.LearnNext(recs, skill, o)
    o = o or {}
    local out = {}
    for _, e in ipairs(recs) do
        local r = e.rec
        if not e.learned and num(r.gr) and r.gr > skill and r.src ~= "start" then
            out[#out + 1] = { rec = r, learn = o.learnCost and num(o.learnCost(r)) or nil, colour = CB.Colour(max(skill, r.req or 1), r), now = (r.req or 1) <= skill }
        end
    end
    table.sort(out, function(a, b)
        if (a.rec.req or 1) ~= (b.rec.req or 1) then return (a.rec.req or 1) < (b.rec.req or 1) end
        if (a.learn or 0) ~= (b.learn or 0) then return (a.learn or 0) < (b.learn or 0) end
        return tostring(a.rec.n) < tostring(b.rec.n)
    end)
    return out
end
-- progress on a road planned from an earlier skill: steps up to `skill` are done, the current one keeps the crafts still to make
-- (its share of the range), the rest as planned. Training done once the cap is there. -> steps (copies), current index, count
function CB.Progress(steps, skill, cap)
    local out, cur = {}, nil
    for i, st in ipairs(steps) do
        local c = {}
        for k, v in pairs(st) do c[k] = v end
        if st.kind == "craft" then
            if st.to <= skill then c.done = true; c.left = 0
            elseif st.from < skill then c.left = ceil(st.crafts * (st.to - skill) / (st.to - st.from) - 1e-9)
            else c.left = st.crafts end
            c.leftCost = c.each and c.each * c.left or nil
        elseif st.kind == "train" then c.done = (num(cap) or 0) >= st.rank.cap end
        if not c.done and not cur and st.kind ~= "gap" then cur = i end
        out[i] = c
    end
    return out, cur or #out, #out
end
-- what to get for the steps still to do (owner 2026-12-09: "so I don't have to buy too much"). o = {have(id) bags + bank + won in the
-- mail, alts(id) -> {{name, n}} (the all-characters view), listed(id) -> already on the shopping list, price(id) -> each,
-- makerOf(id) -> a recipe of this profession that makes it, makeCost(id) -> copper to make one}. Items the road itself makes are
-- "made in step N" (their reagents are in that step already); an item this profession can make is made when that is cheaper
-- (its reagents join the list), else "buy: cheaper than making". -> list {id, need, made, step, have, alts, listed, toget, each,
-- total, note, make}, totals {items, cost, skipHave, skipListed}
function CB.ToGet(steps, o)
    o = o or {}
    local list, by, made, at = {}, {}, {}, {}
    local function add(id, n, i)
        local m = by[id]
        if not m then m = { id = id, need = 0, first = i }; by[id] = m; list[#list + 1] = m end
        m.need = m.need + n
        return m
    end
    for i, st in ipairs(steps or {}) do
        local left = st.left or st.crafts or 0
        if st.kind == "craft" and not st.done and left > 0 then
            local r = st.rec.r or {}
            for j = 1, #r - 1, 2 do add(r[j], r[j + 1] * left, i) end
            if st.rec.i then made[st.rec.i] = (made[st.rec.i] or 0) + left * (st.rec.c or 1); at[st.rec.i] = at[st.rec.i] or i end
        end
    end
    local tot = { items = 0, cost = 0, skipHave = 0, skipListed = 0 }
    local i = 1
    while i <= #list do
        local m = list[i]
        local need = m.need
        if made[m.id] and at[m.id] < (m.first or 0) then -- made by an earlier step of the road
            m.made = min(need, made[m.id]); m.step = at[m.id]; need = need - m.made
        end
        m.have = min(need, o.have and num(o.have(m.id)) or 0); need = need - m.have
        m.alts = {}
        if o.alts and need > 0 then
            for _, a in ipairs(o.alts(m.id) or {}) do
                local take = min(need, num(a.n) or 0)
                if take > 0 then m.alts[#m.alts + 1] = { name = a.name, n = take }; need = need - take end
            end
        end
        m.listed = min(need, o.listed and num(o.listed(m.id)) or 0); need = need - m.listed
        m.each = o.price and num(o.price(m.id)) or nil
        local mk = need > 0 and not m.made and o.makerOf and o.makerOf(m.id)
        if mk then
            local mc = o.makeCost and num(o.makeCost(m.id))
            if mc and (not m.each or mc < m.each) then
                m.make, m.note = true, "make"
                local crafts = ceil(need / (mk.c or 1))
                local r = mk.r or {}
                for j = 1, #r - 1, 2 do add(r[j], r[j + 1] * crafts, nil) end
                need = 0
            elseif mc then m.note = "buy" end
        end
        m.toget = max(0, need)
        m.total = m.each and m.each * m.toget or nil
        tot.items = tot.items + m.toget; tot.cost = tot.cost + (m.total or 0)
        tot.skipHave = tot.skipHave + m.have; tot.skipListed = tot.skipListed + m.listed
        i = i + 1
    end
    return list, tot
end
-- the shopping list's quantity of an item (any source): what "Add what's missing" tops up to
function CB.ListedQty(lines, id)
    local n = 0
    for _, l in ipairs(lines or {}) do if l.id == id then n = n + (num(l.need) or 0) end end
    return n
end
-- the other characters' bags and bank (Characters page snapshots): {{name, n}}, most first
function CB.AltStock(chars, id, me)
    local out = {}
    for k, e in pairs(type(chars) == "table" and chars or {}) do
        if k ~= me and type(e) == "table" then
            local n = 0
            for _, list in ipairs({ e.bags, e.bank }) do
                for _, it in ipairs(type(list) == "table" and list or {}) do if it[1] == id then n = n + (num(it[2]) or 0) end end
            end
            if n > 0 then out[#out + 1] = { name = e.name or k:match("^[^-]+") or k, n = n } end
        end
    end
    table.sort(out, function(a, b) if a.n ~= b.n then return a.n > b.n end return tostring(a.name) < tostring(b.name) end)
    return out
end

---------------------------------------------------------------- the Crafts tabs (pure): demand, summary, your time, to learn, shuffles, queue
CB.DEMAND_RANK = { High = 3, Some = 2, Low = 1 }
-- ns.PriceHistory.Demand(itemID, ah) (another page's; "-" until it exists) -> "High" | "Some" | "Low" | nil
function CB.Demand(id, ah)
    local PH = ns.PriceHistory
    local v = id and type(PH) == "table" and pc(PH.Demand, id, ah) or nil
    if type(v) == "table" then v = v.level or v.text or v[1] end
    v = type(v) == "string" and v:lower() or nil
    return v == "high" and "High" or v == "some" and "Some" or v == "low" and "Low" or nil
end
-- the summary cards: the best paying row, how many rows pay
function CB.Summary(rows)
    local best, pays = nil, 0
    for _, r in ipairs(rows) do
        local p = r.b and r.b.profit
        if p and p > 0 and not r.b.partial then pays = pays + 1; if not best or p > best.b.profit then best = r end end
    end
    return { best = best, pays = pays, n = #rows }
end
function CB.Ago(sec)
    sec = num(sec)
    if not sec then return nil end
    if sec < 60 then return L["just now"] end
    if sec < 3600 then return string.format(L["%dm ago"], floor(sec / 60)) end
    if sec < 86400 then return string.format(L["%dh ago"], floor(sec / 3600)) end
    return string.format(L["%dd ago"], floor(sec / 86400))
end
-- the player's gold/hour (copper): this session's gold gained, once it has run 15 minutes; nil = not measured
function CB.GoldPerHour(st)
    if st == nil then local Se = ns.Session; st = Se and pc(Se.Stats) end
    if type(st) == "table" and (num(st.dur) or 0) >= 900 and (num(st.gain) or 0) > 0 then return floor(st.gain / st.dur * 3600) end
end
-- Your Time, for one breakdown b: farm the AH reagents and craft (sell the product, vendor reagents bought), farm them and sell them
-- (after the cut), or buy everything and craft (the profit). gph: copper per hour -> hours it takes to farm the reagents' worth.
-- -> {farmCraft, farmSell, buyCraft, hours, verdict = "craft" | "mats" | "nodata" | "skip"}
CB.VERDICT = { craft = "Craft it", mats = "Sell the mats", nodata = "Not enough data", skip = "Not worth it" }
CB.VERDICT_RANK = { craft = 3, mats = 2, skip = 1 }
function CB.YourTime(b, cut, gph)
    cut = cut or CUT
    local t = { buyCraft = (not b.partial) and b.profit or nil }
    if not b.sell or b.partial then t.verdict = "nodata"; return t end
    local farm, vend = 0, 0
    for _, m in ipairs(b.mats) do
        if m.src == "Auction" or m.src == "Crafted" then farm = farm + (m.total or 0) else vend = vend + (m.total or 0) end
    end
    if farm <= 0 then t.verdict = b.profit > 0 and "craft" or "skip"; return t end
    t.farmCraft = b.gross - b.cut - vend
    t.farmSell = floor(farm * (1 - cut))
    if num(gph) and gph > 0 then t.hours = farm / gph end
    t.verdict = t.farmCraft > t.farmSell and "craft" or "mats"
    return t
end
-- what learning a recipe costs: the trainer's fee; a vendor recipe as seen at the vendor, else ~4x what a vendor pays for it
function CB.LearnCost(rec, ranks, seen, sellOf)
    if rec.src == "trainer" then return rec.fee end
    if rec.src == "vendor" and rec.ri then
        if type(seen) == "table" and seen[rec.ri] then return seen[rec.ri] end
        local s = sellOf and num(sellOf(rec.ri))
        return s and s > 0 and floor(s * CB.VENDOR_X * CB.VendorMult(ranks) + 0.5) or nil
    end
end
-- Recipes to Learn: recipes this character does not know, in the professions it has (every profession when it has none known);
-- o = {skills, prof, data, learnCost(rec), query}. -> rows {rec, prof, by, b, learn, kind, locs} by profit, high first
function CB.ToLearn(entries, env, ranks, o)
    o = o or {}
    local has = next(o.skills or {}) ~= nil
    local q = tostring(o.query or ""):lower()
    local out = {}
    for _, e in ipairs(entries) do
        if not e.learned and e.rec.src ~= "start" and (not has or o.skills[e.prof]) and (not o.prof or o.prof == e.prof)
            and (q == "" or tostring(e.rec.n or ""):lower():find(q, 1, true)) then
            local lr = CB.Learn(e.rec, o.data and o.data.profs and o.data.profs[e.prof] or {})
            out[#out + 1] = { rec = e.rec, prof = e.prof, by = e.by, b = CB.Breakdown(e.rec, e.prof, env, ranks),
                learn = o.learnCost and o.learnCost(e.rec) or nil, kind = lr.kind, locs = lr.locs }
        end
    end
    return CB.SortRows(out, "profit", true)
end
-- Shuffles: crafts whose cheapest reagent comes from another craft (hides -> cured hide -> armor kit -> sell) and that pay; row.via =
-- that reagent. canMake(id) -> true when the player knows (or may learn, "Include unlearned") a recipe making it; rows are the
-- player's own recipes already (owner 2026-12-09: not the whole recipe list)
function CB.Shuffles(rows, canMake)
    local out = {}
    for _, r in ipairs(rows) do
        local via
        for _, m in ipairs(r.b.mats) do if m.src == "Crafted" and (type(canMake) ~= "function" or canMake(m.id)) then via = m.id; break end end
        if via and r.b.profit and r.b.profit > 0 and not r.b.partial then r.via = via; out[#out + 1] = r end
    end
    return CB.SortRows(out, "profit", true)
end
-- "maxed": you already hold a full stack of the product (one, for gear)
function CB.Maxed(have, stack) have = num(have) or 0; return have > 0 and have >= max(1, num(stack) or 1) end
-- crafts onto the crafting queue (TorporSimCharDB.queue, Queue.lua's shape): lines {spellId, itemId, name, qty}; the same spell adds
-- up (200 at most), 50 lines at most. -> queue, lines added
function CB.QueueAdd(q, lines)
    q = type(q) == "table" and q or {}
    q.items = type(q.items) == "table" and q.items or {}
    local by, n = {}, 0
    for _, l in ipairs(q.items) do if l.spellId then by[l.spellId] = l end end
    for _, l in ipairs(lines) do
        local qty = floor(num(l.qty) or 0)
        if l.spellId and qty > 0 then
            local e = by[l.spellId]
            if e then e.qty = min(200, e.qty + qty); n = n + 1
            elseif #q.items < 50 then
                e = { spellId = l.spellId, itemId = l.itemId, name = l.name, qty = min(200, qty) }
                q.items[#q.items + 1] = e; by[l.spellId] = e; n = n + 1
            end
        end
    end
    return q, n
end

---------------------------------------------------------------- client side: data, known recipes, prices
local function cdb() if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end return _G.TorporSimCharDB end
local function adb() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end return _G.TorporSimDB end
function CB.Data()
    local GD = ns.GD
    local g = GD and GD.Data and pc(GD.Data)
    local c = type(g) == "table" and g.craft
    return type(c) == "table" and type(c.profs) == "table" and c or nil
end
local function meKey() return tostring(pc(_G.UnitName, "player") or "?") .. "-" .. tostring(pc(_G.GetRealmName) or "?") end
-- the account-wide copy of each character's known recipes (Professions.lua keeps them per character)
function CB.Mirror()
    local p = cdb().professions
    if type(p) ~= "table" or next(p) == nil then return end
    local d = adb()
    d.craftAlts = type(d.craftAlts) == "table" and d.craftAlts or {}
    d.craftAlts[meKey()] = { name = pc(_G.UnitName, "player"), profs = p }
end
-- {[prof] = {["s"..spell | "i"..item] = owner name ("" = me)}}, my skill per profession
-- the character's professions now: GetProfessions/GetProfessionInfo (Forever), else the skill lines (classic); {[name] = {skill, max}}
function CB.LiveSkills()
    local out, CP = {}, ns.Compat
    for _, p in ipairs(CP and CP.Professions and CP.Professions() or {}) do
        if num(p.rank) then out[p.name] = { skill = num(p.rank), max = num(p.max) } end
    end
    return out
end
-- recipe key by name (lower case): the last fallback when spell and item ids differ between the data and the client
local function nameKey(n) return type(n) == "string" and n ~= "" and ("n" .. n:lower()) or nil end
-- -> known {[prof] = {[key] = owner ("" = me)}}, skill {[prof] = {skill, max}} (live, else as last read), read {[prof] = true when this
-- character's recipe list has been read from the profession window}
function CB.Known()
    local out, skill, read = {}, {}, {}
    local function add(who, profs)
        for pname, p in pairs(type(profs) == "table" and profs or {}) do
            if type(p) == "table" and type(p.recipes) == "table" then
                local t = out[pname] or {}; out[pname] = t
                for _, r in ipairs(p.recipes) do
                    if type(r) == "table" then -- three keys, any of them nil (an ipairs over {nil, ...} would stop at once)
                        local ks = { r.spellId and ("s" .. r.spellId) or false, r.itemId and ("i" .. r.itemId) or false, nameKey(r.name) or false }
                        for _, k in ipairs(ks) do if k and (t[k] == nil or who == "") then t[k] = who end end
                    end
                end
                if who == "" then skill[pname] = { skill = num(p.skill), max = num(p.max) }; read[pname] = #p.recipes > 0 or nil end
            end
        end
    end
    local me = meKey()
    for k, a in pairs(type(adb().craftAlts) == "table" and adb().craftAlts or {}) do
        if k ~= me and type(a) == "table" then add(tostring(a.name or k:match("^[^-]+") or k), a.profs) end
    end
    add("", cdb().professions)
    for pname, v in pairs(CB.LiveSkills()) do skill[pname] = v end
    return out, skill, read
end
-- who knows a data recipe: by recipe spell id, else created item id, else name
function CB.WhoKnows(t, rec)
    if not t then return nil end
    local a, b, c = rec.s and t["s" .. rec.s], rec.i and t["i" .. rec.i], nameKey(rec.n) and t[nameKey(rec.n)]
    if a == "" or b == "" or c == "" then return "" end
    return a or b or c
end
local whoKnows = CB.WhoKnows
-- talent ranks: manual (TorporSimCharDB.legacy) over detected (TorporSimCharDB.legacyFound)
function CB.MyRanks() local c = cdb(); return CB.Ranks(c.legacy, c.legacyFound) end

local function itemCount(id, bank) return num(pc((_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount, id, bank)) or 0 end
local function sellPrice(id) return num(select(11, pc((_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo, id))) end
-- the price environment for the sums; crafted = the cheapest known/trainer recipe making the item (one level deep).
-- key: the auction house ("Alliance" | "Horde" | "Neutral"; default the player's faction): its prices and its cut (5%, neutral 15%);
-- TSM fills gaps on the faction AH only (TSM has no neutral list for Forever)
function CB.Env(data, ranks, key)
    local M = ns.Market
    local seen = type(adb().vendorSeen) == "table" and adb().vendorSeen or {}
    local vm = CB.VendorMult(ranks)
    local A = ns.AH
    local mine = A and A.Mine and pc(A.Mine) or nil
    key = key or mine
    local env = { key = key, cut = M and M.Cut and M.Cut(key) or CUT }
    local ac, cc = {}, {} -- per refresh: thousands of rows ask for the same reagents
    function env.auction(id)
        if ac[id] == nil then
            -- the scan's market value (cheapest 15% average) first, else the price history; TSM's market value guards it
            local st = A and A.Latest and pc(A.Latest, key)
            local e = type(st) == "table" and type(st.items) == "table" and st.items[id]
            local p = type(e) == "table" and num(e.mv) or (M and M.PriceAt and pc(M.PriceAt, id, key))
            local t = key ~= "Neutral" and M and M.TSM and pc(M.TSM, id)
            ac[id] = CB.GuardAuction(p, t and t.market) or false
        end
        return ac[id] or nil
    end
    -- what a crafted item sells for: CB.RobustSell over the 7-day history (PriceHistory), TSM, this scan's listings and demand.
    -- Reagents keep env.auction (what buying them costs now). ponytail: one history parse per product and refresh
    local sc = {}
    function env.sell(id)
        if sc[id] == nil then
            local PH = ns.PriceHistory
            local st = A and A.Latest and pc(A.Latest, key)
            local e = type(st) == "table" and type(st.items) == "table" and st.items[id]
            local nowP = type(e) == "table" and num(e.mv) or (M and M.PriceAt and pc(M.PriceAt, id, key))
            local now = num(pc(_G.time)) or 0
            local mv7 = {}
            local pts = type(PH) == "table" and pc(PH.Range, id, key, now - 7 * 86400)
            for _, p in ipairs(type(pts) == "table" and pts or {}) do mv7[#mv7 + 1] = num(p.mv) or num(p.avg) or num(p.min) end
            local s14 = type(PH) == "table" and pc(PH.Stats, id, key, 14 * 86400)
            local t = key ~= "Neutral" and M and M.TSM and pc(M.TSM, id)
            local v, thin = CB.RobustSell({ mv7 = mv7, now = nowP, tsm = t, avg14 = type(s14) == "table" and s14.avg or nil,
                listings = type(e) == "table" and (num(e.n) or num(e.qty)) or nil, demand = CB.Demand(id, key) })
            sc[id] = { v or false, thin }
        end
        return sc[id][1] or nil
    end
    function env.thin(id) env.sell(id); return sc[id][2] end
    function env.vendor(id)
        if seen[id] then return seen[id], "Vendor" end
        if data and data.vend and data.vend[id] then
            local s = sellPrice(id)
            if s and s > 0 then return max(1, floor(s * CB.VENDOR_X * vm + 0.5)), "Vendor est." end
            local C = _G.C_Item -- not cached yet: ask for it (GET_ITEM_INFO_RECEIVED redraws the craft pages)
            if C and C.RequestLoadItemDataByID then pc(C.RequestLoadItemDataByID, id) end
        end
    end
    function env.vendorItem(id) return seen[id] ~= nil or (data and data.vend and data.vend[id]) and true or false end
    function env.have(id) return itemCount(id, false) end
    local makers
    function env.crafted(id)
        if cc[id] ~= nil then return cc[id] or nil end
        if not makers then
            makers = {}
            for pname, pd in pairs(data and data.profs or {}) do
                for _, r in ipairs(pd.recipes) do if r.i then local l = makers[r.i] or {}; makers[r.i] = l; l[#l + 1] = { r, pname } end end
            end
        end
        local best
        local flat = { auction = env.auction, vendor = env.vendor } -- one level deep: no crafted-of-crafted
        for _, m in ipairs(makers[id] or {}) do
            local b = CB.Breakdown(m[1], m[2], flat, ranks)
            if not b.partial and #b.mats > 0 then local each = b.cost / b.made; if not best or each < best then best = each end end
        end
        cc[id] = best and floor(best + 0.5) or false
        return cc[id] or nil
    end
    return env
end
-- every recipe of the data with who knows it -> entries for CB.Rows
-- isSpell(id) -> true when the character knows the spell: for a profession it has but whose window was never opened (no recipe list
-- read yet), a recipe the character knows as a spell counts as learned (IsPlayerSpell; nil on clients without it)
function CB.Entries(data, isSpell)
    local known, skills, read = CB.Known()
    isSpell = isSpell or function(id) return pc(_G.IsPlayerSpell, id) or pc(_G.IsSpellKnown, id) end
    local out = {}
    for pname, pd in pairs(data and data.profs or {}) do
        local probe = skills[pname] and not read[pname]
        for _, rec in ipairs(pd.recipes) do
            local w = whoKnows(known[pname], rec)
            if w == nil and probe and rec.s and isSpell(rec.s) then w = "" end
            out[#out + 1] = { rec = rec, prof = pname, learned = w == "", by = (w and w ~= "") and w or nil }
        end
    end
    return out
end

-- merchant prices as seen (they already include Bartering): TorporSimDB.vendorSeen[id] = copper per item
function CB.ReadMerchant()
    local n = num(pc(_G.GetMerchantNumItems)) or 0
    local d = adb()
    d.vendorSeen = type(d.vendorSeen) == "table" and d.vendorSeen or {}
    for i = 1, min(n, 200) do
        local price, qty
        local MF = _G.C_MerchantFrame -- Forever: C_MerchantFrame.GetItemInfo (a table); classic: GetMerchantItemInfo
        local t = MF and MF.GetItemInfo and pc(MF.GetItemInfo, i)
        if type(t) == "table" then price, qty = t.price, t.stackCount else _, _, price, qty = pc(_G.GetMerchantItemInfo, i) end
        local id = num(tostring(pc(_G.GetMerchantItemLink, i) or ""):match("item:(%d+)"))
        price, qty = num(price), num(qty) or 1
        if id and price and price > 0 and qty > 0 then d.vendorSeen[id] = floor(price / qty + 0.5) end
    end
end

-- legacy talents from C_Traits: walk tree ids for nodes whose definition spell is one of ours (by name). Ranks go to
-- TorporSimCharDB.legacyFound; the tree id is kept so later reads look in one place. ponytail: the scan stops at TREE_MAX ids
local TREE_MAX, TREE_STEP = 3000, 200
local byName = {}
for _, t in ipairs(CB.TALENTS) do byName[t.name:lower()] = t.key end
local function readTree(T, tree)
    local cfg = pc(T.GetConfigIDByTreeID, tree)
    local nodes = cfg and pc(T.GetTreeNodes, tree)
    if type(nodes) ~= "table" then return nil end
    local found, n = {}, 0
    for _, node in ipairs(nodes) do
        local ni = pc(T.GetNodeInfo, cfg, node)
        for _, entry in ipairs(type(ni) == "table" and ni.entryIDs or {}) do
            local ei = pc(T.GetEntryInfo, cfg, entry)
            local di = type(ei) == "table" and ei.definitionID and pc(T.GetDefinitionInfo, ei.definitionID)
            if type(di) == "table" then
                local name = di.overrideName
                if not name or name == "" then name = di.spellID and (pc(_G.GetSpellInfo, di.spellID) or (_G.C_Spell and pc(_G.C_Spell.GetSpellName, di.spellID))) end
                local k = type(name) == "string" and byName[name:lower()]
                if k then
                    local active = type(ni.activeEntry) == "table" and ni.activeEntry.entryID
                    found[k] = (active == nil or active == entry) and (num(ni.activeRank) or num(ni.currentRank) or 0) or 0
                    n = n + 1
                end
            end
        end
    end
    return n > 0 and found or nil
end
function CB.Detect(done)
    local T = _G.C_Traits
    if CB.detecting or type(T) ~= "table" or type(T.GetConfigIDByTreeID) ~= "function" then return false end
    local c = cdb()
    local tree = num(c.legacyTree)
    if tree then
        local f = readTree(T, tree)
        if f then c.legacyFound = f; if done then pcall(done) end; return true end
    end
    CB.detecting = true
    local id = 1
    local function chunk()
        for t = id, min(TREE_MAX, id + TREE_STEP - 1) do
            local f = readTree(T, t)
            if f then c.legacyFound, c.legacyTree, CB.detecting = f, t, false; if done then pcall(done) end; return end
        end
        id = id + TREE_STEP
        if id > TREE_MAX then CB.detecting = false; return end
        local Ti = _G.C_Timer
        if Ti and Ti.After then pcall(Ti.After, 0.1, chunk) else chunk() end
    end
    chunk()
    return true
end

-- Settings rows: one button per talent, click steps the rank 0 .. max, then back to "auto" (detected)
function CB.SettingsRows(parent, y)
    local CF = _G.CreateFrame
    if type(CF) ~= "function" then return 0 end
    local btns = {}
    local function paint()
        local c, r = cdb(), CB.MyRanks()
        for _, b in ipairs(btns) do
            local t, manual = b.t, type(c.legacy) == "table" and c.legacy[b.t.key]
            pcall(b.SetText, b, string.format("%s: %d/%d %s", L[t.name], r[t.key], t.max, manual and "" or L["(auto)"]))
        end
    end
    local head = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    head:SetPoint("TOPLEFT", 20, y); head:SetText(L["Legacy talents (crafting sums; auto = read from the game)"])
    for i, t in ipairs(CB.TALENTS) do
        local b = CF("Button", "TorporSimOptLegacy" .. t.key, parent, "UIPanelButtonTemplate")
        b:SetSize(220, 22); b:SetPoint("TOPLEFT", 20, y - 4 - i * 24)
        b.t = t
        b:SetScript("OnClick", function()
            local c = cdb()
            c.legacy = type(c.legacy) == "table" and c.legacy or {}
            local v = c.legacy[t.key]
            if v == nil then v = 0 elseif v >= t.max then v = nil else v = v + 1 end
            c.legacy[t.key] = v
            paint()
            if CB.page and CB.page:IsVisible() then pcall(CB.page.Refresh, CB.page) end
        end)
        btns[#btns + 1] = b
    end
    paint()
    parent:HookScript("OnShow", paint)
    return 4 + #CB.TALENTS * 24 + 24
end

---------------------------------------------------------------- shared UI bits
local QMARK = "Interface\\Icons\\INV_Misc_QuestionMark"
local function coin(c) local M = ns.Market; return c and M and M.Coin and M.Coin(floor(c + 0.5)) or (c and tostring(floor(c)) .. "c") or "-" end
local function itemInfo(id, data)
    if not id then return nil end
    local M = ns.Market
    local n, ic, q
    if M and M.Info then n, ic, q = M.Info(id) end
    if not ic then ic = pc((_G.C_Item and _G.C_Item.GetItemIconByID) or _G.GetItemIcon, id) end
    return n or (data and data.names and data.names[id]), ic, q
end
local function itemTip(owner, id)
    local G = _G.GameTooltip
    if not (id and G) then return end
    G:SetOwner(owner, "ANCHOR_RIGHT"); pcall(G.SetHyperlink, G, "item:" .. id); G:Show()
end
local function pin(locs, label)
    local W = ns.Way
    if not (W and W.Set) then return end
    local list = {}
    for i, l in ipairs(locs) do
        if i > 5 then break end
        local map = l.map or (W.MapByName and W.MapByName(l.zone))
        if map and l.x and l.y then list[#list + 1] = { map = map, x = l.x, y = l.y, text = (l.name or "") .. (label and (" - " .. label) or "") } end
    end
    if #list > 0 then pcall(W.Set, list) end
end
local function playerPos() local W = ns.Way; local m, x, y = W and W.PlayerPos and W.PlayerPos(); return m and { map = m, x = x, y = y } or nil end
local function locsWithMaps(locs)
    local W = ns.Way
    for _, l in ipairs(locs) do if not l.map and W and W.MapByName then l.map = W.MapByName(l.zone) end end
    return locs
end
local function toggle(parent, label, get, set, x, y, onChange)
    local Th = ns.Theme
    local b = Th.Button(parent, "", 10, nil, false, 18)
    local function paint() b:SetText((get() and "|cff4CC26A[x]|r " or "[ ] ") .. L[label]) ; local w = tonumber(b:GetFontString() and b:GetFontString():GetStringWidth()); b:SetWidth(math.floor((w or (#label * 6 + 24)) + 12)) end
    b:SetScript("OnClick", function() set(not get()); paint(); onChange() end)
    b:SetPoint("TOPLEFT", x, y)
    paint()
    return b
end
local function profIcon(pd)
    local r = pd and pd.ranks and pd.ranks[1]
    return r and r.spell and (pc(_G.GetSpellTexture, r.spell) or (_G.C_Spell and pc(_G.C_Spell.GetSpellTexture, r.spell))) or QMARK
end
local function sortedProfs(data)
    local t = {}
    for p in pairs(data and data.profs or {}) do t[#t + 1] = p end
    table.sort(t)
    return t
end
local function profitText(p) local M = ns.Market; return M and M.Signed and M.Signed(p) or (p and tostring(floor(p)) .. "c") or "-" end
local function short(c) local M = ns.Market; return c and M and M.CoinShort and M.CoinShort(floor(c + 0.5)) or coin(c) end
local LEARN_TEXT = { trainer = "Trainer", vendor = "Vendor recipe", drop = "World drop", quest = "Quest reward", start = "Known from the start", unknown = "Source unknown" }

---------------------------------------------------------------- the Crafts page
-- tabs: My Crafts | All Recipes | Your Time | Recipes to Learn | Shuffles | Disenchant (Disenchant.lua draws that one). Columns per
-- tab {key, label, width}, all sortable; DROPS: the columns given up first when the list is narrow.
CB.TABS = { { "mine", "My Crafts" }, { "all", "All Recipes" }, { "time", "Your Time" }, { "learn", "Recipes to Learn" }, { "shuffle", "Shuffles" }, { "de", "Disenchant" } }
CB.COLSETS = {
    mine = { { "cost", "Cost", 40 }, { "sell", "Sells", 42 }, { "de", "Disench.", 42 }, { "profit", "Profit", 44 }, { "margin", "Margin", 42 }, { "demand", "Demand", 38 }, { "stock", "Stock", 28 } },
    time = { { "farmCraft", "Farm + craft", 60 }, { "farmSell", "Farm + sell mats", 60 }, { "buyCraft", "Buy + craft", 56 }, { "best", "Best", 84 } },
    timeNoPace = { { "buyCraft", "Buy + craft", 56 }, { "best", "Best", 84 } },
    learn = { { "learn", "Learn", 44 }, { "where", "Where", 112 }, { "profit", "Profit", 48 } },
    shuffle = { { "cost", "Cost", 42 }, { "sell", "Sells", 44 }, { "profit", "Profit", 46 }, { "margin", "Margin", 44 } },
}
CB.COLSETS.all = CB.COLSETS.mine
CB.DROPS = { mine = { "demand", "de", "stock", "margin", "sell" }, time = { "buyCraft", "farmSell", "farmCraft" }, learn = { "where" }, shuffle = { "margin", "sell" } }
CB.DROPS.all, CB.DROPS.timeNoPace = CB.DROPS.mine, {}
CB.COLS = CB.COLSETS.mine
-- the toggles each tab shows: {state key, label, tooltip}
CB.TOGGLES = {
    craftable = { "Craftable now", "Only crafts you carry the reagents for" },
    unpriced = { "Show unpriced", "Also crafts with no sale price or an unpriced reagent" },
    allChars = { "All characters", "Also recipes your other characters know" },
    maxed = { "Show maxed", "Also crafts you already hold a full stack of (one, for gear)" },
    upgrades = { "Show equipment upgrades", "Only crafted gear that is an upgrade for this character (All Recipes: learned or not)" },
    hideThin = { "Hide thin markets", "Hides crafts whose item has under 3 listings or low demand: their price is a guess. Shown, they sort below the liquid ones" },
    unlearnedChains = { "Include unlearned", "Also chains through recipes you could learn at your skill now" },
    pace = { "Only with your farming pace", "Farm columns per hour at the gold/hour this session measured (Session, after 15 minutes)" },
}
CB.TOGGLES_OF = { mine = { "craftable", "unpriced", "allChars", "maxed", "upgrades", "hideThin" }, all = { "craftable", "unpriced", "maxed", "upgrades", "hideThin" },
    time = { "allChars", "pace" }, learn = { "unpriced" }, shuffle = { "unlearnedChains", "hideThin" } }
CB.SORTS = { { "profit", true, "Profit: Best" }, { "margin", true, "Margin: Best" }, { "demand", true, "Demand: High" }, { "cost", false, "Cost: Lowest" },
    { "fav", true, "Favourites first" }, { "item", false, "Name" } }
-- a dropdown: the client's context menu (MenuUtil), else a click picks the entry after the current one. entries {text, func, on}
function CB.Menu(owner, entries)
    local MU = _G.MenuUtil
    if type(MU) == "table" and type(MU.CreateContextMenu) == "function" and pcall(MU.CreateContextMenu, owner, function(_, root)
        for _, e in ipairs(entries) do root:CreateButton((e.on and "|cffF0B938> |r" or "") .. e.text, e.func) end
    end) then return "menu" end
    for i, e in ipairs(entries) do if e.on then entries[i % #entries + 1].func(); return "next" end end
    if entries[1] then entries[1].func() end
    return "next"
end
local function favKey(rec) return rec.s and ("s" .. rec.s) or tostring(rec.n) end
CB.FavKey = favKey
-- the Crafts / Prof. levelling pages for a pane w px wide: list width lw (~55%, at least minL) and detail width dw (the rest,
-- at least 250, scroll bar 34 aside); nameW: the recipe name column (the 5 number columns take 238)
function CB.Layout(w, minL)
    minL = minL or 372
    local lw = math.max(minL, math.floor(w * 0.55))
    if w - lw - 34 < 250 then lw = math.max(minL, w - 34 - 250) end
    return { lw = lw, dw = math.max(250, w - lw - 34), nameW = math.max(100, lw - 22 - 238 - 30) }
end
-- run fn once per resize burst of frame f (OnSizeChanged fires on every pixel while dragging)
local function onResize(f, fn)
    local due = false
    f:SetScript("OnSizeChanged", function()
        if due then return end
        due = true
        local T = _G.C_Timer
        local function go()
            due = false
            local w = tonumber(f:GetWidth()) or 0
            if w > 100 then pcall(fn, w) end
        end
        if T and T.After then pcall(T.After, 0.05, go) else go() end
    end)
end
-- Detail (owner 2026-12-08): the two auction houses side by side ("two", panel width pw) or one above the other ("stack"); chart at least 110 px.
-- the list takes 40% of the pane, more (up to 45%) when the tab's columns need it; the detail the rest (at least 260). Columns from
-- the row's right edge; the name takes the rest (cut with an ellipsis); under 60 px, the tab's DROPS go first.
local FIXED = 22 + 36 + 8 -- scroll bar, star + icon, padding
CB.FIXED = FIXED
function CB.CraftLayout(w, h, cols, drop)
    cols, drop = cols or CB.COLSETS.mine, drop or CB.DROPS.mine
    local all = 0
    for _, c in ipairs(cols) do all = all + c[3] + 2 end
    local lw = math.max(320, floor(w * 0.40), math.min(FIXED + 60 + all, floor(w * 0.45)))
    local dw = w - lw - 34
    if dw < 260 then dw = 260; lw = math.max(240, w - 34 - dw) end
    local on = {}
    for _, c in ipairs(cols) do on[c[1]] = true end
    local function fit()
        local used, out, right = 0, {}, 2
        for i = #cols, 1, -1 do
            local c = cols[i]
            if on[c[1]] then out[#out + 1] = { key = c[1], label = c[2], w = c[3], r = right }; right = right + c[3] + 2; used = used + c[3] + 2 end
        end
        return out, lw - FIXED - used
    end
    local out, nameW = fit()
    for _, k in ipairs(drop) do
        if nameW >= 60 then break end
        on[k] = nil; out, nameW = fit()
    end
    local o = { lw = lw, dw = dw, cols = out, nameW = nameW, chartH = math.max(110, math.min(160, floor(((h or 500) - 330) / 2))) }
    if dw >= 2 * 240 + 12 then o.mode, o.pw = "two", floor((dw - 12) / 2) else o.mode, o.pw = "stack", dw end
    return o
end
-- sort rows by key ("item" | "cost" | "sell" | "profit" | "margin" | "listed"); desc; rows without a value always last; ties by name.
-- listed(id) -> count for "listed"
-- other keys: a value on the row (de, stock, learn, where, best, farmCraft ...), else on its breakdown; "fav": favourites first;
-- "demand": High > Some > Low. Ties: profit, high first, then name.
function CB.SortRows(rows, key, desc, listed)
    local function val(r)
        if key == "item" then return tostring(r.rec.n or ""):lower() end
        if key == "listed" then return r.rec.i and listed and listed(r.rec.i) or nil end
        if key == "fav" then return r.fav and 1 or 0 end
        if key == "demand" then return CB.DEMAND_RANK[r.demand or ""] end
        if r[key] ~= nil then return r[key] end
        return r.b and r.b[key]
    end
    local demote = key == "profit" or key == "margin"
    table.sort(rows, function(a, b)
        local va, vb = val(a), val(b)
        if (va == nil) ~= (vb == nil) then return va ~= nil end
        local ta, tb = demote and a.b and a.b.thin or false, demote and b.b and b.b.thin or false
        if ta ~= tb then return not ta end -- a thin market's profit is a guess: below the liquid ones
        if va ~= nil and va ~= vb then if desc then return va > vb end return va < vb end
        local pa, pb = a.b and a.b.profit, b.b and b.b.profit
        if (pa == nil) ~= (pb == nil) then return pa ~= nil end
        if pa and pa ~= pb then return pa > pb end
        return tostring(a.rec.n) < tostring(b.rec.n)
    end)
    return rows
end
-- one auction house's profit breakdown for one craft: {{label, value}} (Sells for, AH cut, Reagent cost, Profit, Margin)
function CB.SideRows(b, cut, fmt)
    return { { L["Sells for"], b.sell and fmt.coin(b.sell) or "|cffD92B2B" .. L["no price"] .. "|r" },
        { string.format(L["AH cut %d%%"], floor((cut or CUT) * 100 + 0.5)), b.cut and ("-" .. fmt.coin(b.cut)) or "-" },
        { L["Reagent cost"], (b.partial and "|cffFF9F1C*|r " or "") .. fmt.coin(b.cost) },
        { L["Profit"], fmt.profit(b.profit) }, { L["Margin"], fmt.pct(b.margin) } }
end
local SIDE_H = 5 * 13 + 8 -- the breakdown's height in each panel
local STAR = "Interface\\COMMON\\ReputationStar"
local DEMAND_HEX = { High = "ff4CC26A", Some = "ffF0D040", Low = "ff9AA0AD" }
local VERDICT_HEX = { craft = "ff4CC26A", mats = "ffF0B938", nodata = "ff9AA0AD", skip = "ffD92B2B" }
local WHERE_SHORT = { trainer = "Trainer", vendor = "Vendor", drop = "Drop", quest = "Quest", start = "Start", unknown = "Unknown" }
local function stackOf(id) return num(select(8, pc((_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo, id))) end
function CB.BuildCrafts(parent)
    local Th, P = ns.Theme, ns.Panels
    if not (_G.CreateFrame and Th and P and P.NewList) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetAllPoints()
    local cdbv = cdb()
    local saved = type(cdbv.craftSort) == "table" and cdbv.craftSort or {}
    cdbv.craftFav = type(cdbv.craftFav) == "table" and cdbv.craftFav or {}
    local S = { tab = saved.tab or "mine", query = "", prof = nil, allChars = false, craftable = false, unpriced = false, maxed = false, upgrades = false,
        pace = false, hideThin = true, unlearnedChains = false, rows = {}, sort = saved.key or "profit", desc = saved.desc ~= false, fav = cdbv.craftFav }
    if S.tab == "de" and not ns.Disenchant then S.tab = "mine" end
    f.S = S
    local function save() cdb().craftSort = { key = S.sort, desc = S.desc, tab = S.tab } end
    local function colKey() return S.tab == "time" and S.pace and not S.gph and "timeNoPace" or S.tab end
    local lo = CB.CraftLayout(tonumber(f:GetWidth()) or 700, tonumber(f:GetHeight()) or 500, CB.COLSETS[colKey()], CB.DROPS[colKey()])
    -- the tab strip over the whole page; body: the list | detail of the craft tabs; the Disenchant tab draws its own page
    local tabBtns = {}
    local tx = 4
    local relayout
    for _, t in ipairs(CB.TABS) do
        local b = Th.Button(f, L[t[2]], 10, function()
            S.tab = t[1]; save(); if relayout then relayout() end; f:Refresh(true)
        end, false, 20)
        local fs = b:GetFontString()
        local w = math.floor((tonumber(fs and fs:GetStringWidth()) or (#t[2] * 6)) + 18)
        b:SetWidth(w); b:SetPoint("TOPLEFT", tx, -2); tx = tx + w + 3
        b.key = t[1]
        if t[1] == "de" and not ns.Disenchant then b:Hide() end
        tabBtns[#tabBtns + 1] = b
    end
    local function paintTabs()
        for _, b in ipairs(tabBtns) do
            local on = b.key == S.tab
            if b.SetBackdropBorderColor then local c = on and Th.C.gold or Th.C.border; b:SetBackdropBorderColor(c[1], c[2], c[3], 1) end
        end
    end
    local body = _G.CreateFrame("Frame", nil, f)
    body:SetPoint("TOPLEFT", 0, -26); body:SetPoint("BOTTOMRIGHT")
    local left = _G.CreateFrame("Frame", nil, body)
    left:SetPoint("TOPLEFT"); left:SetPoint("BOTTOMLEFT"); left:SetWidth(lo.lw)
    local ok, sb = pcall(_G.CreateFrame, "EditBox", nil, left, "SearchBoxTemplate")
    if not ok then sb = _G.CreateFrame("EditBox", nil, left, "InputBoxTemplate") end
    sb:SetSize(120, 20); sb:SetPoint("TOPLEFT", 6, -2); sb:SetAutoFocus(false)
    local typed = 0
    sb:HookScript("OnTextChanged", function(self)
        S.query = self:GetText() or ""; typed = typed + 1
        local me, T = typed, _G.C_Timer
        if T and T.After then pcall(T.After, 0.3, function() if me == typed then f:Refresh() end end) else f:Refresh() end
    end)
    sb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    if type(sb.Instructions) == "table" then pcall(sb.Instructions.SetText, sb.Instructions, L["Search items or reagents"]) end
    -- profession dropdown
    local profBtn = Th.Button(left, "", 104, nil, false, 20); profBtn:SetPoint("TOPLEFT", 130, -2)
    profBtn.tip = L["Profession"]
    local function profLabel() profBtn:SetText((S.prof and L[S.prof] or L["All professions"]) .. " v") end
    profBtn:SetScript("OnClick", function(self)
        local e = { { text = L["All professions"], on = S.prof == nil, func = function() S.prof = nil; profLabel(); f:Refresh(true) end } }
        for _, p in ipairs(sortedProfs(CB.Data())) do e[#e + 1] = { text = L[p], on = S.prof == p, func = function() S.prof = p; profLabel(); f:Refresh(true) end } end
        CB.Menu(self, e)
    end)
    profLabel()
    -- sort dropdown ("Profit: Best"); the column heads sort too
    local sortBtn = Th.Button(left, "", 104, nil, false, 20); sortBtn:SetPoint("LEFT", profBtn, "RIGHT", 4, 0)
    local function sortLabel()
        local t = L["Sort"]
        for _, s in ipairs(CB.SORTS) do if s[1] == S.sort and s[2] == S.desc then t = L[s[3]] end end
        sortBtn:SetText(t .. " v")
    end
    sortBtn:SetScript("OnClick", function(self)
        local e = {}
        for _, s in ipairs(CB.SORTS) do e[#e + 1] = { text = L[s[3]], on = S.sort == s[1] and S.desc == s[2], func = function() S.sort, S.desc = s[1], s[2]; save(); f:Refresh(true) end } end
        CB.Menu(self, e)
    end)
    -- which auction house the list prices: default the open one, else the player's faction; click: the other one
    local function ahKey()
        local A = ns.AH
        local mine = A and A.Mine and pc(A.Mine) or "Alliance"
        return S.ah or (A and A.open and A.openKey) or mine, mine
    end
    local ahBtn = Th.Button(left, "", 84, nil, false, 20); ahBtn:SetPoint("LEFT", sortBtn, "RIGHT", 4, 0)
    ahBtn.tip = L["The auction house whose prices the list uses (Blackwater = neutral, 15% cut), or Flip: reagents from the cheaper one, sold on the better one. Click: the next"]
    local function ahLabel() local k = ahKey(); ahBtn:SetText(k == "Neutral" and L["AH: Blackwater"] or k == "Flip" and L["AH: Flip"] or (L["AH: "] .. L[k])) end
    ahBtn:SetScript("OnClick", function() local k, mine = ahKey(); S.ah = k == "Neutral" and "Flip" or k == "Flip" and mine or "Neutral"; ahLabel(); f:Refresh(true) end)
    ahLabel()
    -- toggles: the tab's own, flowing over one or two lines
    local toggles = {}
    for k, t in pairs(CB.TOGGLES) do
        local b = toggle(left, t[1], function() return S[k] end, function(v) S[k] = v end, 4, -26, function() if k == "pace" and relayout then relayout() end; f:Refresh(true) end)
        b.tip = L[t[2]]
        toggles[k] = b
    end
    local function flow()
        for _, b in pairs(toggles) do b:Hide() end
        local x, y = 4, -26
        for _, k in ipairs(CB.TOGGLES_OF[S.tab] or {}) do
            local b = toggles[k]
            local w = tonumber(b:GetWidth()) or 90
            if x > 4 and x + w > lo.lw - 8 then x, y = 4, y - 20 end
            b:ClearAllPoints(); b:SetPoint("TOPLEFT", x, y); b:Show(); x = x + w + 4
        end
    end
    -- summary cards (My Crafts, All Recipes) or the tab's note
    local cards = {}
    for i = 1, 3 do
        local t = Th.Text(left, "", Th.C.muted); t:SetWordWrap(false)
        local v = Th.Text(left, "", Th.C.text); v:SetWordWrap(false)
        cards[i] = { t = t, v = v }
    end
    local note = Th.Text(left, "", Th.C.muted); note:SetPoint("TOPLEFT", 4, -70); note:SetJustifyV("TOP")
    local head = Th.Text(left, "", Th.C.muted); head:SetPoint("TOPLEFT", 4, -100); head:SetJustifyV("TOP"); if head.SetMaxLines then head:SetMaxLines(2) end
    -- sortable column heads: click sorts, click again reverses; the active one gold with an arrow
    local heads = {}
    local function headBtn(key, label)
        local b = _G.CreateFrame("Button", nil, left)
        b:SetHeight(14)
        b.t = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); b.t:SetAllPoints(); b.t:SetWordWrap(false)
        b.label, b.key = L[label], key
        b:SetScript("OnClick", function()
            if S.sort == b.key then S.desc = not S.desc else S.sort, S.desc = b.key, b.key ~= "item" and b.key ~= "where" end
            save(); f:Refresh(true)
        end)
        heads[key] = b
        return b
    end
    headBtn("item", "Craft"):SetPoint("TOPLEFT", 40, -128)
    heads.item.t:SetJustifyH("LEFT")
    local KEYS = {}
    for _, set in pairs(CB.COLSETS) do for _, c in ipairs(set) do if not heads[c[1]] then headBtn(c[1], c[2]).t:SetJustifyH("RIGHT"); KEYS[#KEYS + 1] = c[1] end end end
    local function paintHeads()
        local M = ns.Market
        for k, b in pairs(heads) do
            local on = S.sort == k
            local arrow = on and M and M.Icon and M.Icon(S.desc and "market_down" or "market_up", 10) or ""
            b.t:SetText(on and (arrow .. b.label) or b.label)
            Th.SetColor(b.t, on and Th.C.gold or Th.C.muted)
        end
    end
    local empty = Th.Text(left, "", Th.C.text); empty:SetPoint("TOPLEFT", 4, -148)
    local made = {} -- rows made so far: their columns follow the layout
    local function placeRow(r)
        r.name:SetWidth(lo.nameW); r.sub:SetWidth(lo.nameW)
        for _, t in pairs(r.cols) do t:Hide() end
        r.bar:Hide(); r.barCol = nil
        for _, c in ipairs(lo.cols) do
            local t = r.cols[c.key]; t:ClearAllPoints(); t:SetPoint("RIGHT", -c.r, c.key == "margin" and 2 or 0); t:SetWidth(c.w); t:Show()
            if c.key == "margin" then r.barCol = c end
        end
    end
    local function cell(row, k)
        local b = row.b
        if k == "cost" then return b.partial and (short(b.cost) .. "|cffFF9F1C*|r") or short(b.cost) end
        if k == "sell" then return b.sell and short(b.sell) or "-" end
        if k == "de" then return row.de and short(row.de) or "-" end
        if k == "profit" then return profitText(b.profit) .. ((S.stale and b.profit) and "|cffFF9F1C!|r" or "") end
        if k == "margin" then return CB.PctText(b.margin, ns.Market and ns.Market.PctSigned) end
        if k == "demand" then return row.demand and ("|c" .. DEMAND_HEX[row.demand] .. L[row.demand] .. "|r") or "-" end
        if k == "stock" then return (row.stock or 0) > 0 and tostring(row.stock) or "-" end
        if k == "farmCraft" or k == "farmSell" then
            local v = row[k]
            if v == nil then return "-" end
            if S.pace and row.hours and row.hours > 0 then return short(v / row.hours) .. L["/h"] end
            return profitText(v)
        end
        if k == "buyCraft" then return profitText(row.buyCraft) end
        if k == "best" then return "|c" .. VERDICT_HEX[row.verdict or "nodata"] .. L[CB.VERDICT[row.verdict or "nodata"]] .. "|r" end
        if k == "learn" then return row.learn and short(row.learn) or "-" end
        if k == "where" then return row.where or "-" end
        return ""
    end
    local function makeRow(p)
        local r = Th.Row(p, 26)
        r.icon:SetSize(20, 20); r.icon:ClearAllPoints(); r.icon:SetPoint("LEFT", 18, 0)
        r.val:Hide(); r.sub:ClearAllPoints(); r.sub:SetPoint("TOPLEFT", r.icon, "BOTTOMRIGHT", 6, 9)
        r.name:ClearAllPoints(); r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 6, 1)
        r.star = _G.CreateFrame("Button", nil, r); r.star:SetSize(13, 13); r.star:SetPoint("LEFT", 3, 0)
        r.star.t = r.star:CreateTexture(nil, "ARTWORK"); r.star.t:SetAllPoints(); r.star.t:SetTexture(STAR); r.star.t:SetTexCoord(0, 0.5, 0, 0.5)
        r.star:SetScript("OnClick", function()
            local row = r.row
            if not row then return end
            local k = favKey(row.rec)
            S.fav[k] = (not S.fav[k]) or nil; row.fav = S.fav[k]
            f.Render()
        end)
        r.cols = {}
        for _, k in ipairs(KEYS) do
            local t = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); t:SetJustifyH("RIGHT"); t:SetWordWrap(false)
            r.cols[k] = t
        end
        r.bar = Th.Fill(r, Th.C.green, "ARTWORK"); r.bar:SetHeight(3)
        placeRow(r)
        made[#made + 1] = r
        r:SetScript("OnClick", function(self) if self.row then S.sel = self.row; f:ShowDetail(); f.Render() end end)
        r:SetScript("OnEnter", function(self)
            if self.row and self.row.rec.i then itemTip(self, self.row.rec.i) end
            local G = _G.GameTooltip
            if S.stale and G and G:IsShown() then pcall(G.AddLine, G, "! " .. S.stale, 1, 0.62, 0.11); G:Show() end
            if self.row and self.row.b.thin and G and G:IsShown() then
                pcall(G.AddLine, G, L["Thin market: under 3 listings or low demand. The price is the lower of TSM historical and the 14-day average, so the profit is a guess."], 0.6, 0.63, 0.68, true); G:Show()
            end
        end)
        return r
    end
    local function render(r, i)
        local row = S.rows[i]
        r.row = row
        local data = CB.Data()
        local n, ic, q = itemInfo(row.rec.i, data)
        if not row.rec.i then ic = row.rec.ic and row.rec.ic or QMARK end
        r.icon:SetItem(ic or QMARK, q)
        r.name:SetText(row.rec.n or n or "?")
        local c = row.b.thin and Th.C.muted or q and Th.QualityColor(q) or Th.C.text
        r.name:SetTextColor(c[1], c[2], c[3])
        local sub = row.learned and L[row.prof] or row.by and ("|cff7FB8FF" .. row.by .. "|r") or ("|cff9AA0AD" .. L["not learned"] .. "|r")
        if row.via then sub = string.format(L["via %s"], (itemInfo(row.via, data)) or ("#" .. row.via)) .. " · " .. sub end
        if row.up then sub = "|cff40e060^ " .. L["upgrade"] .. "|r · " .. sub end
        if row.b.thin then sub = "|cff9AA0AD" .. L["thin market"] .. "|r · " .. sub end
        r.sub:SetText(sub)
        r.star.t:SetDesaturated(not row.fav); r.star.t:SetAlpha(row.fav and 1 or 0.3)
        for _, c2 in ipairs(lo.cols) do r.cols[c2.key]:SetText(cell(row, c2.key)) end
        local m = row.b.margin
        if r.barCol and m then
            local w = math.max(1, math.floor(r.barCol.w * math.min(1, math.abs(m)) + 0.5))
            local col = m >= 0 and Th.C.green or Th.C.red
            r.bar:ClearAllPoints(); r.bar:SetPoint("BOTTOMRIGHT", -r.barCol.r, 3); r.bar:SetWidth(w)
            r.bar:SetVertexColor(col[1], col[2], col[3], 0.8); r.bar:Show()
        else r.bar:Hide() end
        if S.sel and S.sel.rec == row.rec then r.bg:Show() else r.bg:Hide() end
    end
    local list = P.NewList(left, "TorporSimCraftsScroll", 10, 26, makeRow, render, 0, -144, lo.lw).fill(22, 24)
    -- footer: Queue All (the shown crafts that pay and that this character knows go on the crafting queue)
    local queueBtn = Th.Button(left, L["Queue All"], 90, function()
        local lines = {}
        for _, r in ipairs(S.rows) do
            if r.learned and r.rec.s and r.b.profit and r.b.profit > 0 and not r.b.partial then
                lines[#lines + 1] = { spellId = r.rec.s, itemId = r.rec.i, name = r.rec.n, qty = math.max(1, r.b.canCraft or 0) }
            end
        end
        local c = cdb()
        local q, n = CB.QueueAdd(c.queue, lines)
        c.queue = q
        if ns.Queue and ns.Queue.Refresh then pcall(ns.Queue.Refresh) end
        print(string.format(L["TorporSim: %d crafts on the crafting queue (open the profession window to craft them)"], n))
    end, false, 20)
    queueBtn:SetPoint("BOTTOMLEFT", 4, 2)
    queueBtn.tip = L["Puts every shown craft that pays and that you know on the crafting queue: as many as your bags allow, at least one"]
    local foot = Th.Text(left, "", Th.C.muted); foot:SetPoint("LEFT", queueBtn, "RIGHT", 8, 0); foot:SetWordWrap(false)

    -- detail (scrolls): item header once; the two auction houses (Market.Detail without its header), each with this craft's
    -- breakdown under its title; then reagents (both AHs), can-craft, talents, where to learn it; Search / Link, Post / Cancel
    local sf = _G.CreateFrame("ScrollFrame", "TorporSimCraftsDetail", body, "UIPanelScrollFrameTemplate")
    local d = _G.CreateFrame("Frame", nil, sf); d:SetSize(lo.dw, 900); sf:SetScrollChild(d)
    d.icon = Th.Icon(d, 32); d.icon:SetPoint("TOPLEFT", 0, -2); d.icon:EnableMouse(true)
    d.icon:SetScript("OnEnter", function(self) if S.sel and S.sel.rec.i then itemTip(self, S.sel.rec.i) end end)
    d.icon:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    d.name = Th.Text(d, "", Th.C.text, true); d.name:SetPoint("TOPLEFT", 40, -2); d.name:SetWordWrap(false)
    d.sub = Th.Text(d, "", Th.C.muted); d.sub:SetPoint("TOPLEFT", 40, -20); d.sub:SetWordWrap(false)
    local M0 = ns.Market
    local dv = M0 and M0.Detail and M0.Detail(d, { noHeader = true, extra = SIDE_H })
    if dv then dv:SetPoint("TOPLEFT", 0, -42) end
    -- breakdown text in each panel's slot: labels left, values right
    local function side(panel)
        local k = Th.Text(panel, "", Th.C.muted); k:SetPoint("TOPLEFT", 0, panel.slot - 2); k:SetJustifyV("TOP"); k:SetSpacing(1)
        local v = Th.Text(panel, "", Th.C.text); v:SetPoint("TOPRIGHT", panel, "TOPRIGHT", 0, panel.slot - 2); v:SetJustifyH("RIGHT"); v:SetJustifyV("TOP"); v:SetSpacing(1)
        return { k = k, v = v }
    end
    local sideF = dv and side(dv.fac)
    local sideN = dv and side(dv.neu)
    local mid = dv and dv.mid or d
    -- the shared middle: Items per craft; Reagents | Alliance | Blackwater | Have; can craft; talents; where to learn; Show on map
    local top = Th.Text(mid, "", Th.C.text); top:SetPoint("TOPLEFT", 0, 0); top:SetJustifyV("TOP"); top:SetSpacing(2)
    local rh = {} -- reagent table heads: name | faction | neutral | have
    local RW = { 0, 92, 92, 34 } -- name takes the rest
    local function rcells(y, color)
        local c = {}
        for i = 1, 4 do
            local t = mid:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); t:SetWordWrap(false); t:SetJustifyH(i == 1 and "LEFT" or "RIGHT")
            if color then Th.SetColor(t, color) end
            c[i] = t
        end
        return c
    end
    local rrows = {}
    local bottom = Th.Text(mid, "", Th.C.text); bottom:SetJustifyV("TOP"); bottom:SetSpacing(2)
    local mapBtn = Th.Button(mid, L["Show on map"], 110, function() if S.locs and #S.locs > 0 then pin(S.locs, S.sel and S.sel.rec.n) end end, false, 20)
    -- plan the craft: N crafts -> reagents still missing to the shopping list, or the item itself; ask the guild; sell the crafted ones
    local plan = _G.CreateFrame("Frame", nil, mid); plan:SetSize(400, 46)
    local nl = Th.Text(plan, L["Crafts"], Th.C.muted); nl:SetPoint("TOPLEFT", 0, -4)
    local okN, nBox = pcall(_G.CreateFrame, "EditBox", nil, plan, "InputBoxTemplate")
    if okN and nBox then nBox:SetSize(34, 20); nBox:SetPoint("LEFT", nl, "RIGHT", 8, 0); nBox:SetAutoFocus(false); nBox:SetNumeric(true); nBox:SetText("1")
        nBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end); nBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end) else nBox = nil end
    local function crafts() return math.max(1, math.floor(tonumber(nBox and nBox:GetText()) or 1)) end
    local function shop() return ns.Shop end
    local matsBtn = Th.Button(plan, L["Mats to shopping list"], 140, function()
        local row = S.sel; if not (row and shop()) then return end
        local n = 0
        for _, m in ipairs(CB.Missing(row.rec, crafts(), function(id) return itemCount(id, true) end)) do shop().AddItem(m.id, m.need, "craft", string.format(L["for %d x %s"], crafts(), row.rec.n or "?"), row.rec.i, crafts() * (row.rec.c or 1)); n = n + 1 end
        if n == 0 then print(L["TorporSim: you already carry every reagent for that"]) end
    end, false, 20)
    matsBtn:SetPoint("LEFT", nBox or nl, "RIGHT", 8, 0)
    local itemBtn = Th.Button(plan, L["Item to shopping list"], 130, function()
        local row = S.sel; if row and row.rec.i and shop() then shop().AddItem(row.rec.i, crafts() * (row.rec.c or 1), "manual") end
    end, false, 20)
    itemBtn:SetPoint("LEFT", matsBtn, "RIGHT", 4, 0)
    -- a guild order (Orders.Order: a draft in the Orders tab with qty and price, then the outbox TorporSync uploads), or the chat line (Orders.Ask)
    local function ask(chat)
        local row = S.sel; local O = ns.Orders
        local f = O and (chat and O.Ask or O.Order)
        if row and row.rec.i and f then f({ { id = row.rec.i, qty = crafts() * (row.rec.c or 1) } }, L["crafted"]) end
    end
    local askBtn = Th.Button(plan, L["Order from the guild"], 130, function() ask() end, false, 20)
    askBtn:SetPoint("TOPLEFT", 0, -26)
    askBtn.tip = L["A guild order with your price each: set qty and price in the Orders tab; it goes to aggro.torpor.dk with your next /reload or logout (TorporSync)"]
    local chatBtn = Th.Button(plan, L["Chat"], 50, function() ask(true) end, false, 20)
    chatBtn:SetPoint("LEFT", askBtn, "RIGHT", 4, 0)
    chatBtn.tip = L["Opens guild chat with a want-to-buy line instead"]
    local sellBtn = Th.Button(plan, "", 200, function()
        local row = S.sel; local A = ns.AuctionTools
        if row and row.rec.i and A and A.SellAll then A.SellAll(row.rec.i); f.ShowDetail() end
    end, false, 20)
    sellBtn:SetPoint("LEFT", chatBtn, "RIGHT", 4, 0)
    local dempty = Th.Text(d, L["Pick a recipe to see what one craft costs and makes."], Th.C.muted); dempty:SetPoint("TOPLEFT", 0, -4)
    local function placeCells(c, y, w)
        local right = 0
        for i = 4, 2, -1 do c[i]:ClearAllPoints(); c[i]:SetPoint("TOPRIGHT", mid, "TOPRIGHT", -right, y); c[i]:SetWidth(RW[i]); right = right + RW[i] + 6 end
        c[1]:ClearAllPoints(); c[1]:SetPoint("TOPLEFT", 0, y); c[1]:SetWidth(math.max(60, w - right))
    end

    -- the middle's text for the selected row; -> height
    local function paintMid(row, bF, bN, data, pd, ranks)
        local w = lo.dw
        local rec, b = row.rec, row.b
        local yl = CB.Yield(row.prof, ranks)
        top:SetWidth(w)
        top:SetText(L["Items per craft"] .. "  |cffffffff" .. (yl > 1 and string.format("%.2f (%s x%.2f)", b.made, L["Master Chef"], yl) or tostring(b.made)) .. "|r")
        local y = -20
        if not rh[1] then rh = rcells(y, Th.C.gold) end
        local M = ns.Market
        rh[1]:SetText(L["Reagents"]); rh[2]:SetText(L[S.mine or "Faction"]); rh[3]:SetText(L["Blackwater"]); rh[4]:SetText(L["Have"])
        placeCells(rh, y, w)
        for _, c in ipairs(rrows) do for i = 1, 4 do c[i]:Hide() end end
        for i, m in ipairs(b.mats) do
            y = y - 14
            local c = rrows[i] or rcells(y); rrows[i] = c
            local mf, mn2 = bF.mats[i] or m, bN.mats[i] or m
            local mname, mic = itemInfo(m.id, data)
            local function cell(a, o)
                if not a.each then return "|cffD92B2B" .. L["no price"] .. "|r" end
                local txt = (a.src and a.src ~= "Auction" and ("|cff9AA0AD" .. L[a.src] .. "|r ") or "") .. short(a.each * m.n)
                return (o.each and a.each < o.each) and ("|cff4CC26A" .. M.Plain(txt) .. "|r") or txt
            end
            c[1]:SetText(string.format("%d x |T%s:12|t %s", m.n, tostring(mic or QMARK), mname or ("#" .. m.id)))
            c[2]:SetText(cell(mf, mn2)); c[3]:SetText(cell(mn2, mf))
            c[4]:SetText((m.have >= m.n and "|cff4CC26A" or "|cffD92B2B") .. m.have .. "|r")
            placeCells(c, y, w)
            for k = 1, 4 do c[k]:Show() end
        end
        local t = { string.format(L["You can craft %d with what you carry"], b.canCraft or 0) }
        local route = S.envF and S.envN and CB.FlipText(rec, CB.Breakdown(rec, row.prof, CB.FlipEnv(S.envF, S.envN), ranks), S.envF, S.envN, profitText)
        if route then table.insert(t, 1, "|cffF0B938" .. L["Best route"] .. "|r  " .. route .. (S.stale and (" |cffFF9F1C! " .. S.stale .. "|r") or "")); table.insert(t, 2, "") end
        local tl = CB.TalentLines(row.prof, ranks, b.vendorUsed)
        if #tl > 0 then t[#t + 1] = ""; t[#t + 1] = "|cffF0B938" .. L["Legacy talents"] .. "|r"; for _, l in ipairs(tl) do t[#t + 1] = l end end
        t[#t + 1] = ""
        t[#t + 1] = "|cffF0B938" .. L["Where to learn it"] .. "|r"
        local lr = CB.Learn(rec, pd)
        t[#t + 1] = string.format(L["Learn at skill %d"], rec.req or 1) .. " · " .. L[LEARN_TEXT[lr.kind] or lr.kind]
            .. (lr.fee and (" · " .. string.format(L["fee %s"], coin(lr.fee))) or "")
            .. (lr.kind == "vendor" and lr.item and sellPrice(lr.item) and (" · ~" .. coin(sellPrice(lr.item) * CB.VENDOR_X * CB.VendorMult(ranks))) or "")
        S.locs = CB.Nearest(locsWithMaps(lr.locs), playerPos())
        for i, l in ipairs(S.locs) do
            if i > 4 then t[#t + 1] = string.format(L["... and %d more"], #S.locs - 4); break end
            t[#t + 1] = string.format("%s, %s %.1f, %.1f", l.name or "?", L[l.zone or "?"], l.x or 0, l.y or 0)
        end
        bottom:ClearAllPoints(); bottom:SetPoint("TOPLEFT", 0, y - 18); bottom:SetWidth(w)
        bottom:SetText(table.concat(t, "\n"))
        local bh = tonumber(bottom:GetStringHeight()) or 120
        mapBtn:ClearAllPoints(); mapBtn:SetPoint("TOPLEFT", 0, y - 22 - bh)
        if #S.locs > 0 then mapBtn:Enable() else mapBtn:Disable() end
        plan:ClearAllPoints(); plan:SetPoint("TOPLEFT", 0, y - 22 - bh - 26); plan:SetWidth(w)
        local own = rec.i and itemCount(rec.i, false) or 0
        local open = ns.AH and ns.AH.open
        sellBtn:SetText(own > 0 and string.format(L["Sell all %d of these"], own) or L["Sell all of these"])
        sellBtn:SetEnabled((own > 0 and open) and true or false)
        sellBtn.tip = own == 0 and L["None in your bags"] or not open and L["Open the auction house to sell"] or L["Posts them at the suggested price for this auction house, one click per post"]
        itemBtn:SetEnabled(rec.i and true or false); askBtn:SetEnabled(rec.i and true or false); chatBtn:SetEnabled(rec.i and true or false)
        return -(y - 22 - bh) + 24 + 52
    end

    function f.ShowDetail()
        pcall(function()
            local row = S.sel
            local parts = { d.icon, d.name, d.sub }
            if not row then
                for _, p in ipairs(parts) do p:Hide() end; if dv then dv:Hide() end; dempty:Show(); return
            end
            for _, p in ipairs(parts) do p:Show() end
            dempty:Hide()
            local data = CB.Data()
            local pd = data and data.profs[row.prof] or {}
            local ranks = CB.MyRanks()
            local _, skills = CB.Known()
            local sk = skills[row.prof] and skills[row.prof].skill
            local rec, b = row.rec, row.b
            local n, ic, q = itemInfo(rec.i, data)
            d.icon:SetItem(rec.i and ic or QMARK, q)
            d.name:SetText(rec.n or n or "?")
            local c = q and Th.QualityColor(q) or Th.C.text
            d.name:SetTextColor(c[1], c[2], c[3])
            local col = sk and CB.Colour(sk, rec) or "unknown"
            d.sub:SetText(string.format("%s · |c%s%s|r · %s", L[row.prof], CB.HEX[col], sk and (L[CB.COLOUR_NAME[col]] .. " " .. L["skill-up"]) or L["skill unknown"],
                row.learned and L["learned"] or row.by and string.format(L["known by %s"], row.by) or L["not learned"]))
            if not dv then return end
            local bF = S.envF and CB.Breakdown(rec, row.prof, S.envF, ranks) or b
            local bN = S.envN and CB.Breakdown(rec, row.prof, S.envN, ranks) or b
            local fmt = { coin = short, profit = profitText, pct = function(m) return CB.PctText(m, ns.Market and ns.Market.PctSigned) end }
            for _, x in ipairs({ { sideF, bF, S.envF }, { sideN, bN, S.envN } }) do
                local ks, vs = {}, {}
                for _, r in ipairs(CB.SideRows(x[2], x[3] and x[3].cut, fmt)) do ks[#ks + 1] = r[1]; vs[#vs + 1] = r[2] end
                x[1].k:SetText(table.concat(ks, "\n")); x[1].v:SetText(table.concat(vs, "\n"))
            end
            local midH = paintMid(row, bF, bN, data, pd, ranks)
            dv.Resize({ dw = lo.dw, pw = lo.pw, chartH = lo.chartH, mode = lo.mode, mid = midH })
            dv:Show()
            if rec.i and ns.Market.SetFocus then ns.Market.SetFocus(rec.i) else dv:SetItem(nil) end
            d:SetHeight(42 + (tonumber(dv:GetHeight()) or 600) + 10)
        end)
    end
    function f.Render() pcall(list.update, #S.rows) end
    -- the Disenchant tab: Disenchant.lua's page in place of the list | detail
    local dePage
    local function showDE(on)
        if on and not dePage and ns.Disenchant and ns.Disenchant.Build then
            dePage = ns.Disenchant.Build(f)
            if dePage then dePage:ClearAllPoints(); dePage:SetPoint("TOPLEFT", 0, -26); dePage:SetPoint("BOTTOMRIGHT") end
        end
        if on then body:Hide() else body:Show() end
        if dePage then if on then dePage:Show() else dePage:Hide() end end
        return dePage
    end
    -- the rows of the current tab, decorated with what its columns show
    local function tabRows(data, env, ranks, skills, key)
        local entries = CB.Entries(data)
        local nameOf = function(id) return (itemInfo(id, data)) end
        local rows
        if S.tab == "learn" then
            local seen = adb().vendorSeen
            rows = CB.ToLearn(entries, env, ranks, { skills = skills, prof = S.prof, data = data, query = S.query,
                learnCost = function(rec) return CB.LearnCost(rec, ranks, seen, sellPrice) end })
            if not S.unpriced then local t = {}; for _, r in ipairs(rows) do if r.b.sell and not r.b.partial then t[#t + 1] = r end end; rows = t end
            local pos = playerPos()
            for _, r in ipairs(rows) do
                local l = CB.Nearest(locsWithMaps(r.locs), pos)[1]
                r.where = L[WHERE_SHORT[r.kind] or r.kind] .. (l and l.zone and (", " .. L[l.zone]) or "")
                r.locs = nil
            end
        elseif S.tab == "shuffle" then
            -- chains the player can do: known recipes (Include unlearned: also those learnable at the skill now), the reagent made by one too
            local function can(e) return e.learned or (S.unlearnedChains and skills[e.prof] and (e.rec.req or 1) <= (skills[e.prof].skill or 0)
                and (e.rec.src == "trainer" or e.rec.src == "vendor" or e.rec.src == "start")) end
            local mine, makes = {}, {}
            for _, e in ipairs(entries) do if can(e) then mine[#mine + 1] = e; if e.rec.i then makes[e.rec.i] = true end end end
            rows = CB.Shuffles((CB.Rows(mine, env, ranks, { query = S.query, prof = S.prof, nameOf = nameOf, showUnlearned = true, hideThin = S.hideThin })),
                function(id) return makes[id] end)
        else
            local time = S.tab == "time"
            local LV = ns.Level
            rows = CB.Rows(entries, env, ranks, { query = S.query, prof = S.prof, nameOf = nameOf,
                showUnlearned = S.tab == "all", alts = S.tab == "all" or S.allChars,
                craftable = not time and S.craftable, priced = not time and not S.unpriced, hideThin = not time and S.hideThin,
                upgrade = (not time and S.upgrades) and function(id) return LV and LV.UpgradeGain and pc(LV.UpgradeGain, id) end or nil,
                maxed = (not time and not S.maxed) and function(rec) return rec.i and CB.Maxed(itemCount(rec.i, true), stackOf(rec.i)) end or nil })
            local D = ns.Disenchant
            local price = function(id) return (CB.MatPrice(id, env)) end
            for _, r in ipairs(rows) do
                if time then
                    local t = CB.YourTime(r.b, env.cut, S.gph)
                    r.farmCraft, r.farmSell, r.buyCraft, r.hours, r.verdict = t.farmCraft, t.farmSell, t.buyCraft, t.hours, t.verdict
                    r.best = CB.VERDICT_RANK[t.verdict]
                else
                    r.up = S.upgrades or nil
                    r.stock = r.rec.i and itemCount(r.rec.i, true) or nil
                    r.demand = CB.Demand(r.rec.i, key)
                    r.de = r.rec.i and D and D.ItemValue and pc(D.ItemValue, r.rec.i, price) or nil
                end
            end
        end
        for _, r in ipairs(rows) do r.fav = S.fav[favKey(r.rec)] end
        return CB.SortRows(rows, S.sort, S.desc)
    end
    function f.Refresh(_, top2)
        pcall(function()
            paintTabs()
            if showDE(S.tab == "de") then if dePage.Refresh then dePage:Refresh() end; return end
            CB.Mirror()
            paintHeads(); profLabel(); sortLabel(); flow()
            local data = CB.Data()
            if not data then
                S.rows = {}; head:SetText(""); note:SetText(""); foot:SetText("")
                empty:SetText(ns.GD and ns.GD.INSTALL or L["Install TorporSim_Guild for recipe data"]); empty:Show(); list.update(0); return
            end
            local ranks = CB.MyRanks()
            local key, mine = ahKey()
            ahLabel()
            S.key, S.mine = key, mine
            S.envF, S.envN = CB.Env(data, ranks, mine), CB.Env(data, ranks, "Neutral") -- both for the detail; the list prices one
            local env = key == "Neutral" and S.envN or key == "Flip" and CB.FlipEnv(S.envF, S.envN) or S.envF
            -- profits from a scan older than a day get an amber "!" (row tooltip says why)
            local M = ns.Market
            local A = ns.AH
            S.stale = nil
            local at
            for _, k in ipairs(key == "Flip" and { mine, "Neutral" } or { key }) do
                local st = A and A.Latest and pc(A.Latest, k)
                S.stale = S.stale or (st and M and M.StaleText and M.StaleText(k, st.at)) or nil
                if st and num(st.at) then at = math.max(at or 0, st.at) end
            end
            S.gph = CB.GoldPerHour()
            local _, skills, read = CB.Known()
            local rows = tabRows(data, env, ranks, skills, key == "Flip" and mine or key)
            S.rows = rows
            -- professions this character has whose recipe list was never read (the game only tells it with the window open)
            local unread = {}
            for _, p in ipairs(sortedProfs(data)) do if skills[p] and not read[p] and (not S.prof or S.prof == p) then unread[#unread + 1] = L[p] end end
            S.unread = unread
            local sm = CB.Summary(rows)
            local cardsOn = S.tab == "mine" or S.tab == "all"
            for _, c in ipairs(cards) do if cardsOn then c.t:Show(); c.v:Show() else c.t:Hide(); c.v:Hide() end end
            if cardsOn then
                note:SetText("")
                cards[1].t:SetText(L["Best right now"])
                cards[1].v:SetText(sm.best and (tostring(sm.best.rec.n) .. "  " .. profitText(sm.best.b.profit)) or "-")
                cards[2].t:SetText(L["Crafts that pay"]); cards[2].v:SetText(string.format(L["%d of %d"], sm.pays, sm.n))
                local now = num(pc(_G.time))
                cards[3].t:SetText(L["Prices read"]); cards[3].v:SetText(at and now and CB.Ago(now - at) or L["no scan yet"])
            elseif S.tab == "time" then
                note:SetText(S.gph and string.format(L["Your farming pace this session: %s an hour. Farm columns: what the reagents you farm bring in."], coin(S.gph))
                    or (S.pace and L["No farming pace measured yet (a session of 15 minutes with gold looted): the farm columns are hidden."])
                    or L["Farm + craft: farm the AH reagents, craft, sell. Farm + sell mats: sell what you farmed. Buy + craft: the profit."])
            elseif S.tab == "learn" then note:SetText(L["Recipes you do not know yet in your professions: what learning costs, where, and what one craft pays."])
            elseif S.tab == "shuffle" then
                note:SetText(#rows > 0 and L["Chains: a reagent made by another craft is cheaper than buying it (leather to armor kit to sell)."]
                    or L["No chains that pay at these prices. More to come."])
            end
            local h = S.tab == "shuffle" and string.format(L["%d chains"], sm.n) or string.format(L["%d recipes · %d profitable"], sm.n, sm.pays)
            if #unread > 0 then h = h .. "  |cffFF9F1C" .. string.format(L["open %s once to read your recipes"], table.concat(unread, ", ")) .. "|r" end
            head:SetText(h)
            local q = 0
            for _, r in ipairs(rows) do if r.learned and r.rec.s and r.b.profit and r.b.profit > 0 and not r.b.partial then q = q + 1 end end
            foot:SetText(string.format(L["%d known crafts that pay"], q)); queueBtn:SetEnabled(q > 0)
            if #rows == 0 then
                empty:SetText(S.tab == "shuffle" and L["More to come"] or #unread > 0 and string.format(L["Open your %s window once so TorporSim can read your recipes (or try All Recipes)."], table.concat(unread, ", "))
                    or L["No recipes here. Open each profession once (the game tells TorporSim what you know), or try All Recipes."]); empty:Show()
            else empty:Hide() end
            if S.sel then
                local keep
                for _, r in ipairs(rows) do if r.rec == S.sel.rec then keep = r end end
                S.sel = keep
            end
            S.sel = S.sel or rows[1]
            if top2 then list.scrollTo(0) else list.update(#rows) end
            f.ShowDetail()
        end)
    end
    -- follow the window and the tab: list | detail split, columns, both panels, cards
    relayout = function(w, h)
        w, h = w or tonumber(f:GetWidth()) or 700, h or tonumber(f:GetHeight()) or 500
        lo = CB.CraftLayout(w, h, CB.COLSETS[colKey()] or CB.COLSETS.mine, CB.DROPS[colKey()] or {})
        left:SetWidth(lo.lw); head:SetWidth(lo.lw - 26); empty:SetWidth(lo.lw - 30); note:SetWidth(lo.lw - 26); foot:SetWidth(lo.lw - 110)
        local cw = math.floor((lo.lw - 26) / 3)
        for i, c in ipairs(cards) do
            c.t:ClearAllPoints(); c.t:SetPoint("TOPLEFT", 4 + (i - 1) * cw, -70); c.t:SetWidth(cw - 6)
            c.v:ClearAllPoints(); c.v:SetPoint("TOPLEFT", 4 + (i - 1) * cw, -84); c.v:SetWidth(cw - 6)
        end
        heads.item:SetWidth(lo.nameW)
        for k, b in pairs(heads) do if k ~= "item" then b:Hide() end end
        for _, c in ipairs(lo.cols) do
            local b = heads[c.key]; b.label = L[c.label]
            b:ClearAllPoints(); b:SetPoint("TOPRIGHT", left, "TOPRIGHT", -22 - c.r, -128); b:SetWidth(c.w); b:Show()
        end
        for _, r in ipairs(made) do placeRow(r) end
        flow()
        sf:ClearAllPoints(); sf:SetPoint("TOPLEFT", lo.lw + 10, -2); sf:SetPoint("BOTTOMRIGHT", -24, 2)
        d:SetWidth(lo.dw); d.name:SetWidth(lo.dw - 40); d.sub:SetWidth(lo.dw - 40); dempty:SetWidth(lo.dw)
        f.ShowDetail(); f.Render()
    end
    relayout(tonumber(f:GetWidth()) or 700, tonumber(f:GetHeight()) or 500)
    onResize(f, function(w) relayout(w, tonumber(f:GetHeight()) or 500) end)
    CB.page = f
    return f
end

---------------------------------------------------------------- the Level Up page (Next Point | Road to 300 | Learn Next)
local TARGETS = { 150, 225, 300 }
CB.COST_W = 58
CB.PICKS = { { "cost", "Lowest cost" }, { "crafts", "Fewest crafts" }, { "profit", "Most profit" } }
-- the profession the page opens on: the chosen one, else the first this character has learned, else the first in the list
function CB.DefaultProf(list, skills, chosen)
    if chosen then return chosen end
    for _, p in ipairs(list) do if skills and skills[p] then return p end end
    return list[1]
end
-- the route starts at the typed skill, else the character's skill in that profession, else 1
function CB.FromSkill(typed, sk) return num(typed) or (sk and num(sk.skill)) or 1 end
-- the words of one road step (pure). o = {prof, nameOf(id), have(id), alts(id) -> {{name, n}}, back (copper one craft gives back),
-- where = {kind, zone, name, fee} (unlearned recipe), coin(c), trainer (name, zone), book/quest names}. -> line1, line2, line3
function CB.StepLines(st, o)
    local coinf, nm = o.coin or tostring, o.nameOf or function(id) return "#" .. tostring(id) end
    if st.kind == "train" then
        local r = st.rank
        local rn = string.format("%s %s", L[r.name], L[o.prof or ""])
        if r.quest then
            return string.format(L["Learn %s: start with the quest %s from %s"], rn, o.questName or ("#" .. r.quest), o.npc or L["the quest giver"])
                .. (o.npcZone and (" " .. string.format(L["in %s"], L[o.npcZone])) or ""), string.format(L["raises your cap to %d"], r.cap), nil
        elseif r.item then
            return string.format(L["Learn %s: buy %s from %s"], rn, o.bookName or ("#" .. r.item), o.npc or L["a vendor"])
                .. (o.npcZone and (" " .. string.format(L["in %s"], L[o.npcZone])) or ""), string.format(L["raises your cap to %d, %s"], r.cap, coinf(r.fee or 0)), nil
        end
        return string.format(L["Train %s at %d"], rn, st.at), string.format(L["raises your cap to %d, %s, %s trainer%s"], r.cap, coinf(r.fee or 0), L[o.prof or ""],
            o.trainer and (" " .. string.format(L["in %s"], L[o.trainer])) or ""), nil
    elseif st.kind == "gap" then
        if st.why == "specialty" then return string.format(L["The road stops at %d. Learn a specialty to get more recipes."], st.from), nil, nil end
        if st.why == "cap" then return string.format(L["The road stops at %d: train the next rank first."], st.from), nil, nil end
        return string.format(L["The road stops at %d: no recipe gives a point here."], st.from), nil, nil
    end
    local rec, n = st.rec, st.left or st.crafts
    local every = (st.chance or 0) >= 1 and L["every craft"] or string.format(L["about %.1f crafts a point"], 1 / max(0.01, st.chance or 1))
    local l1 = string.format(L["Make %d %s (%s)"], n, rec.n or "?", every)
    local parts, r = {}, rec.r or {}
    for j = 1, #r - 1, 2 do
        local need = r[j + 1] * n
        local h = min(need, o.have and num(o.have(r[j])) or 0)
        local t = string.format(L["needs %d %s"], need, nm(r[j]))
        local rest = need - h
        if h > 0 then t = t .. ", " .. string.format(L["you have %d"], h) end
        for _, a in ipairs(o.alts and o.alts(r[j]) or {}) do
            if rest <= 0 then break end
            local take = min(rest, a.n); rest = rest - take
            t = t .. ", " .. string.format(L["%s has %d"], a.name, take)
        end
        t = t .. (rest > 0 and (", " .. string.format(L["buy %d"], rest)) or "")
        parts[#parts + 1] = t
    end
    local l3 = {}
    if not st.learned and o.where then
        local w = o.where
        local zone = w.zone and (" " .. string.format(L["in %s"], L[w.zone])) or ""
        l3[#l3 + 1] = w.kind == "vendor" and (L["you don't know this recipe yet, buy it from a vendor"] .. zone)
            or w.kind == "trainer" and (L["you don't know this recipe yet, learn it from a trainer"] .. zone .. (w.fee and (" (" .. coinf(w.fee) .. ")") or ""))
            or (L["you don't know this recipe yet"] .. " (" .. L[LEARN_TEXT[w.kind] or w.kind] .. ")")
    end
    if (o.back or 0) > 0 then l3[#l3 + 1] = string.format(L["sells for about %s each, so it pays some back"], coinf(o.back / max(1, rec.c or 1))) end
    if o.why then l3[#l3 + 1] = o.why end
    return l1, table.concat(parts, " · "), #l3 > 0 and table.concat(l3, " · ") or nil
end
-- why the planner chose a step: "cheapest per point: 23s"
function CB.WhyText(st, pick, coinf)
    coinf = coinf or tostring
    if pick == "crafts" then return st.chance and string.format(L["fewest crafts: %.1f a point"], 1 / max(0.01, st.chance)) or nil end
    if pick == "profit" then return st.perBack and string.format(L["lowest cost after selling back: %s a point"], coinf(max(0, st.perBack))) or nil end
    return st.per and string.format(L["cheapest per point: %s"], coinf(st.per)) or nil
end
-- the "Add what's missing" preview: "Adds 23 items, about 45g (skips 4 you have and 2 already on the list)"
function CB.PreviewText(tot, coinf)
    coinf = coinf or tostring
    if tot.items <= 0 then return L["Nothing missing: bags, bank, mail and the shopping list cover it"] end
    return string.format(L["Adds %d items, about %s (skips %d you have and %d already on the list)"], tot.items, coinf(tot.cost), tot.skipHave, tot.skipListed)
end
local BAND_HEX = { optimal = "ffff8040", medium = "ffffff00", easy = "ff40bf40", trivial = "ff808080" }
function CB.BuildLevel(parent)
    local Th, P = ns.Theme, ns.Panels
    if not (_G.CreateFrame and Th and P and P.NewList) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetAllPoints()
    local c0 = cdb()
    c0.levelUp = type(c0.levelUp) == "table" and c0.levelUp or {}
    local SV = c0.levelUp
    SV.road = type(SV.road) == "table" and SV.road or {}
    SV.skip = type(SV.skip) == "table" and SV.skip or {}
    local S = { prof = nil, to = SV.to or 300, pick = SV.pick or "cost", tab = SV.tab or "road", vendorRecipes = true, knownOnly = false, ownOnly = SV.ownOnly ~= false,
        allChars = false, craftable = false, showGrey = false, subOnly = false, learnNext = true, canAfford = false, g = nil, rows = {}, mats = {}, steps = {} }
    f.S = S
    local function save() SV.to, SV.pick, SV.tab, SV.ownOnly = S.to, S.pick, S.tab, S.ownOnly end
    -- top: profession icons, the skill readout, the tabs
    local icons = {}
    local data0 = CB.Data()
    for i, p in ipairs(sortedProfs(data0)) do
        local b = _G.CreateFrame("Button", nil, f)
        b:SetSize(24, 24); b:SetPoint("TOPLEFT", 2 + (i - 1) * 27, -2)
        b.icon = Th.Icon(b, 24); b.icon:SetAllPoints(); b.icon:SetItem(profIcon(data0.profs[p]))
        b.p = p
        b:SetScript("OnClick", function() S.prof = p; f:Refresh() end)
        b:SetScript("OnEnter", function(self)
            local G = _G.GameTooltip
            if not G then return end
            G:SetOwner(self, "ANCHOR_TOP"); G:AddLine(L[p], 1, 1, 1)
            local sk = S.skills and S.skills[p]
            G:AddLine(sk and string.format("%d/%d", sk.skill or 0, sk.max or 0) or L["Not learned on this character"], 0.6, 0.63, 0.68)
            G:Show()
        end)
        b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
        icons[#icons + 1] = b
    end
    local ix = 8 + #icons * 27
    local readout = Th.Heading(f, "", 16); readout:SetPoint("TOPLEFT", ix, -6)
    local tabs = {}
    local tx = 2
    for _, t in ipairs({ { "next", "Next Point" }, { "road", "Road to 300" }, { "learn", "Learn Next" } }) do
        local b = Th.Button(f, L[t[2]], 90, function() S.tab = t[1]; save(); f:Refresh() end, false, 20)
        b:SetPoint("TOPLEFT", tx, -30); tx = tx + 93; b.key = t[1]; tabs[#tabs + 1] = b
    end
    -- controls row (the tab's own)
    local ctl = _G.CreateFrame("Frame", nil, f); ctl:SetPoint("TOPLEFT", 0, -54); ctl:SetPoint("TOPRIGHT", 0, -54); ctl:SetHeight(44)
    local function refresh() f:Refresh() end
    local roadCtl, nextCtl = {}, {}
    local stopL = Th.Text(ctl, L["Stop at"], Th.C.muted); stopL:SetPoint("TOPLEFT", 4, -4); roadCtl[#roadCtl + 1] = stopL
    local tb = {}
    for i, v in ipairs(TARGETS) do
        tb[i] = Th.Button(ctl, tostring(v), 34, function() S.to = v; save(); refresh() end, false, 18)
        tb[i]:SetPoint("TOPLEFT", 50 + (i - 1) * 36, -2); roadCtl[#roadCtl + 1] = tb[i]
    end
    local pickBtn = Th.Button(ctl, "", 130, nil, false, 18); pickBtn:SetPoint("TOPLEFT", 162, -2); roadCtl[#roadCtl + 1] = pickBtn
    pickBtn:SetScript("OnClick", function(self)
        local e = {}
        for _, p in ipairs(CB.PICKS) do e[#e + 1] = { text = L[p[2]], on = S.pick == p[1], func = function() S.pick = p[1]; save(); refresh() end } end
        CB.Menu(self, e)
    end)
    local startBtn = Th.Button(ctl, L["Start the road here"], 120, function() if S.prof then SV.road[S.prof] = nil end; refresh() end, false, 18)
    startBtn:SetPoint("TOPLEFT", 296, -2); startBtn.tip = L["Plans the road again from your skill now (steps done so far are forgotten)"]; roadCtl[#roadCtl + 1] = startBtn
    local unskip = Th.Button(ctl, L["Undo skips"], 80, function() if S.prof then SV.skip[S.prof] = nil end; refresh() end, false, 18)
    unskip:SetPoint("TOPLEFT", 420, -2); roadCtl[#roadCtl + 1] = unskip
    local x = 4
    for _, t in ipairs({ { "Vendor recipes", "vendorRecipes" }, { "Known only", "knownOnly" }, { "Only my profession's materials", "ownOnly" }, { "All characters", "allChars" } }) do
        local b = toggle(ctl, t[1], function() return S[t[2]] end, function(v) S[t[2]] = v; save() end, x, -24, refresh)
        if t[2] == "ownOnly" then b.tip = L["Leaves out recipes that need another profession's goods (enchanting dust, alchemy potions) unless you carry them; used only when nothing else gives a point"] end
        x = x + (tonumber(b:GetWidth()) or 100) + 4; roadCtl[#roadCtl + 1] = b
    end
    x = 4
    for _, t in ipairs({ { "Craftable now", "craftable" }, { "Show grey", "showGrey" }, { "Sub-crafts only", "subOnly" }, { "Learn next", "learnNext" }, { "Can afford", "canAfford" } }) do
        local b = toggle(ctl, t[1], function() return S[t[2]] end, function(v) S[t[2]] = v end, x, -4, refresh)
        x = x + (tonumber(b:GetWidth()) or 100) + 4; nextCtl[#nextCtl + 1] = b
    end
    local LW = 420
    local stepTxt = Th.Text(f, "", Th.C.gold); stepTxt:SetPoint("TOPLEFT", 4, -100); stepTxt:SetWordWrap(false)
    local segs = {}
    local segBox = _G.CreateFrame("Frame", nil, f); segBox:SetPoint("TOPLEFT", 120, -104); segBox:SetSize(LW - 130, 6)
    local foot = Th.Text(f, "", Th.C.text); foot:SetPoint("BOTTOMLEFT", 4, 4); foot:SetWordWrap(false)
    -- Road: the steps (three lines each, Skip / Take Me There / Queue Step)
    local left = _G.CreateFrame("Frame", nil, f)
    left:SetPoint("TOPLEFT", 0, -114); left:SetPoint("BOTTOMLEFT", 0, 22); left:SetWidth(LW)
    local function go(locs, label)
        if locs and #locs > 0 then pin(locs, label); return true end
        print(L["TorporSim: no place known for that"])
        return false
    end
    f.Go = go
    local function queueStep(st)
        if not (st and st.rec and st.rec.s) then return end
        local c = cdb()
        local q, n = CB.QueueAdd(c.queue, { { spellId = st.rec.s, itemId = st.rec.i, name = st.rec.n, qty = st.left or st.crafts } })
        c.queue = q
        if ns.Queue and ns.Queue.Refresh then pcall(ns.Queue.Refresh) end
        print(string.format(L["TorporSim: %d crafts on the crafting queue (open the profession window to craft them)"], n > 0 and (st.left or st.crafts) or 0))
    end
    local function makeStep(p)
        local r = Th.Row(p, 46)
        r.icon:SetSize(20, 20); r.icon:ClearAllPoints(); r.icon:SetPoint("TOPLEFT", 4, -4)
        r.val:ClearAllPoints(); r.val:SetPoint("TOPRIGHT", -4, -4); r.val:SetWidth(CB.COST_W)
        r.name:ClearAllPoints(); r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 6, 0); r.name:SetPoint("RIGHT", r.val, "LEFT", -4, 0)
        r.sub:ClearAllPoints(); r.sub:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -2); r.sub:SetPoint("RIGHT", r, "RIGHT", -4, 0)
        r.l3 = r:CreateFontString(nil, "OVERLAY", "TorporMuted"); r.l3:SetJustifyH("LEFT"); r.l3:SetWordWrap(false)
        r.l3:SetPoint("TOPLEFT", r.sub, "BOTTOMLEFT", 0, -2); r.l3:SetPoint("RIGHT", r, "RIGHT", -150, 0)
        r.skip = Th.Button(r, L["Skip"], 40, function() local st = r.st; if st and st.rec and S.prof then SV.skip[S.prof] = SV.skip[S.prof] or {}; SV.skip[S.prof][favKey(st.rec)] = true; refresh() end end, false, 16)
        r.goB = Th.Button(r, L["Take Me There"], 84, function() local st = r.st; if st then go(st.locs, st.label) end end, false, 16)
        r.queue = Th.Button(r, L["Queue Step"], 66, function() queueStep(r.st) end, false, 16)
        r.queue:SetPoint("BOTTOMRIGHT", -4, 3); r.goB:SetPoint("RIGHT", r.queue, "LEFT", -2, 0); r.skip:SetPoint("RIGHT", r.goB, "LEFT", -2, 0)
        r:SetScript("OnEnter", nil)
        return r
    end
    local function renderStep(r, i)
        local d = S.steps[i]
        r.st = d
        r.bg:SetShown(i % 2 == 0)
        r.icon:SetItem(d.icon or QMARK, d.q)
        r.name:SetText(d.name or ""); r.sub:SetText(d.sub or ""); r.l3:SetText(d.l3 or ""); r.val:SetText(d.val or "")
        r:SetAlpha(d.done and 0.45 or 1)
        local craft = d.kind == "craft"
        r.skip:SetShown(craft and not d.done); r.queue:SetShown(craft and not d.done and d.learned and true or false)
        r.goB:SetShown(d.locs and #d.locs > 0 and not d.done or false)
    end
    local stepList = P.NewList(left, "TorporSimLevelRoad", 8, 46, makeStep, renderStep, 0, 0, LW).fill(22, 0)
    -- Next Point / Learn Next: one row per recipe; columns from the right; Take Me There at the end
    local PC = { { "band", 62 }, { "cost", 44 }, { "real", 50 }, { "learn", 44 }, { "where", 118 } }
    local plainBox = _G.CreateFrame("Frame", nil, f)
    plainBox:SetPoint("TOPLEFT", 0, -114); plainBox:SetPoint("BOTTOMRIGHT", 0, 22)
    local ph = {}
    local function phead(key, label, r0, w)
        local t = Th.Text(plainBox, L[label], Th.C.gold); t:SetJustifyH(key == "name" and "LEFT" or "RIGHT"); t:SetWidth(w)
        if key == "name" then t:SetPoint("TOPLEFT", 30, 0) else t:SetPoint("TOPRIGHT", -r0, 0) end
        ph[key] = t
    end
    local function plainCols()
        local out, right = {}, 22 + 26
        for i = #PC, 1, -1 do out[PC[i][1]] = { r = right, w = PC[i][2] }; right = right + PC[i][2] + 4 end
        return out
    end
    local PCOL = plainCols()
    phead("name", "Recipe", 0, 160)
    for k, c in pairs(PCOL) do phead(k, ({ band = "Skill up", cost = "Cost", real = "Real cost", learn = "Learn", where = "Where" })[k], c.r, c.w) end
    local function makePlain(p)
        local r = Th.Row(p, 24)
        r.val:Hide(); r.sub:Hide()
        r.cols = {}
        for k, c in pairs(PCOL) do
            local t = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); t:SetJustifyH("RIGHT"); t:SetWordWrap(false); t:SetWidth(c.w)
            t:SetPoint("RIGHT", -(c.r - 22), 0); r.cols[k] = t
        end
        r.name:SetPoint("RIGHT", r, "RIGHT", -(PCOL.where.r - 22 + PCOL.where.w + 4), 0)
        r.goB = Th.Button(r, ">", 22, function() local d = r.d; if d then go(d.locs, d.rec.n) end end, false, 18)
        r.goB:SetPoint("RIGHT", -2, 0); r.goB.tip = L["Take Me There"]
        r:SetScript("OnEnter", function(self) if self.d and self.d.rec.i then itemTip(self, self.d.rec.i) end end)
        return r
    end
    local function renderPlain(r, i)
        local d = S.rows[i]
        r.d = d
        r.bg:SetShown(i % 2 == 0)
        local _, ic, q = itemInfo(d.rec.i, CB.Data())
        r.icon:SetItem(d.rec.i and ic or QMARK, q)
        r.name:SetText((S.tab == "learn" and ("|cff9AA0AD" .. (d.rec.req or 1) .. "|r ") or "") .. tostring(d.rec.n) .. (d.learned and "" or " |cff9AA0AD(" .. L["learn"] .. ")|r"))
        local col = d.colour or "unknown"
        r.cols.band:SetText("|c" .. (BAND_HEX[col] or "ff9aa0ad") .. L[CB.BAND[col] or col] .. (d.per and d.per > 1.05 and string.format(" %.1fx", d.per) or "") .. "|r")
        r.cols.cost:SetText(d.cost and short(d.cost) or "-"); r.cols.real:SetText(d.real and profitText(-d.real) or "-")
        r.cols.learn:SetText(d.learn and short(d.learn) or (d.learned and "" or "-")); r.cols.where:SetText(d.where or "")
        r.goB:SetShown(d.locs and #d.locs > 0 or false)
    end
    local plainList = P.NewList(plainBox, "TorporSimLevelPlain", 10, 24, makePlain, renderPlain, 0, -16, 600).fill(22, 0)
    -- right (Road): what you need
    local right = _G.CreateFrame("Frame", nil, f)
    right:SetPoint("TOPLEFT", LW + 10, -100); right:SetPoint("BOTTOMRIGHT", 0, 22)
    Th.Section(right, L["What you need"], 0, -2)
    local gb = {}
    local GN = { "All", "Apprentice", "Journeyman", "Expert", "Artisan" }
    local gx = 0
    for i, nme in ipairs(GN) do
        gb[i] = Th.Button(right, L[nme], i == 1 and 30 or 62, function() S.g = i > 1 and (i - 1) or nil; refresh() end, false, 18)
        gb[i]:SetPoint("TOPLEFT", gx, -20); gx = gx + (i == 1 and 30 or 62) + 2
    end
    local toList = Th.Button(right, L["All to shopping list"], 120, function()
        local Sh = ns.Shop
        if not (Sh and S.mats) then return end
        local items = {}
        for _, m in ipairs(S.mats) do if not m.make then items[#items + 1] = { id = m.id, qty = m.need - (m.made or 0) } end end
        Sh.SetSource(Sh.Lines(), "level", items, string.format("%s %s-%s", L[S.prof or "?"], tostring(S.from or "?"), tostring(S.to or "?")))
        print(string.format(L["TorporSim: %d materials on the shopping list (levelling)"], #items)); Sh.Changed()
    end, false, 18)
    toList:SetPoint("TOPLEFT", 0, -42)
    toList.tip = L["Puts the materials shown (this range) on the shopping list; replaces the earlier levelling plan there"]
    local missBtn = Th.Button(right, L["Add what's missing to shopping list"], 210, function()
        local Sh = ns.Shop
        if not (Sh and S.mats) then return end
        local lines, n = Sh.Lines(), 0
        for _, m in ipairs(S.mats) do if m.toget > 0 and Sh.Add(lines, m.id, m.toget, "level", string.format("%s %s-%s", L[S.prof or "?"], tostring(S.from or "?"), tostring(S.to or "?"))) then n = n + m.toget end end
        print(string.format(L["TorporSim: %d items added to the shopping list (what was missing)"], n)); Sh.Changed()
        refresh()
    end, false, 18)
    missBtn:SetPoint("LEFT", toList, "RIGHT", 4, 0)
    missBtn.tip = L["Only what is truly missing for this target: bags, bank, mail, alts (All characters) and the shopping list are taken off; items the road makes are not bought"]
    local preview = Th.Text(right, "", Th.C.muted); preview:SetPoint("TOPLEFT", 0, -64); preview:SetPoint("RIGHT", right, "RIGHT", -4, 0); preview:SetWordWrap(false)
    -- Material | Need | Have | To get | Each | Total: fixed number columns on the right, the name (with its note) takes the rest
    local MC = { { "Need", 32 }, { "Have", 32 }, { "To get", 38 }, { "Each", 42 }, { "Total", 46 } }
    local function cols(p, y, font)
        local out, x2 = {}, y and -22 or -2
        for i = #MC, 1, -1 do
            local t = p:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall"); t:SetJustifyH("RIGHT"); t:SetWidth(MC[i][2]); t:SetWordWrap(false)
            if y then t:SetPoint("TOPRIGHT", x2, y) else t:SetPoint("RIGHT", x2, 0) end
            out[i] = t; x2 = x2 - MC[i][2] - 2
        end
        return out
    end
    local mh = Th.Text(right, L["Material"], Th.C.gold); mh:SetPoint("TOPLEFT", 26, -84)
    for i, t in ipairs(cols(right, -84)) do t:SetText(L[MC[i][1]]); Th.SetColor(t, Th.C.gold) end
    local function mRow(p)
        local r = Th.Row(p, 28)
        r.val:Hide()
        r.cols = cols(r)
        r.name:ClearAllPoints(); r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 6, 4); r.name:SetPoint("RIGHT", r.cols[1], "LEFT", -4, 0)
        r.sub:ClearAllPoints(); r.sub:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -1); r.sub:SetPoint("RIGHT", r.cols[1], "LEFT", -4, 0)
        r:SetScript("OnEnter", function(self) if self.id then itemTip(self, self.id) end end)
        return r
    end
    local function mRender(r, i)
        local m = S.mats[i]
        local n, ic, q = itemInfo(m.id, CB.Data())
        r.id = m.id
        r.icon:SetItem(ic or QMARK, q)
        r.name:SetText(n or ("#" .. m.id))
        r.sub:SetText(m.noteText or "")
        r.cols[1]:SetText(tostring(m.need)); r.cols[2]:SetText(tostring(m.have + (m.altN or 0)))
        r.cols[3]:SetText((m.toget > 0 and "|cffFF9F1C" or "|cff4CC26A") .. m.toget .. "|r")
        r.cols[4]:SetText(m.each and short(m.each) or "|cffD92B2B?|r")
        r.cols[5]:SetText(m.total and short(m.total) or (m.toget == 0 and "-" or "|cffD92B2B?|r"))
    end
    local mlist = P.NewList(right, "TorporSimProfMats", 8, 28, mRow, mRender, 0, -100, 260).fill(22, 18)
    local mfoot = Th.Text(right, "", Th.C.text); mfoot:SetPoint("BOTTOMRIGHT", -24, 2); mfoot:SetJustifyH("RIGHT")
    f.lists = { step = stepList, plain = plainList, mats = mlist }

    local function stockOf(id) local Sh = ns.Shop; return Sh and Sh.Have and Sh.Have(id) or itemCount(id, true) end
    local function altsOf(id)
        if not S.allChars then return {} end
        local Ch = ns.Chars
        return CB.AltStock(type(adb().chars) == "table" and adb().chars or {}, id, Ch and Ch.Key and Ch.Key() or meKey())
    end
    function f.Refresh()
        pcall(function()
            CB.Mirror()
            local data = CB.Data()
            for _, b in ipairs(tabs) do if b.SetBackdropBorderColor then local c = b.key == S.tab and Th.C.gold or Th.C.border; b:SetBackdropBorderColor(c[1], c[2], c[3], 1) end end
            for _, w in ipairs(roadCtl) do w:SetShown(S.tab == "road") end
            for _, w in ipairs(nextCtl) do w:SetShown(S.tab == "next") end
            left:SetShown(S.tab == "road"); right:SetShown(S.tab == "road"); segBox:SetShown(S.tab == "road"); stepTxt:SetShown(S.tab == "road")
            plainBox:SetShown(S.tab ~= "road")
            if not data then readout:SetText(ns.GD and ns.GD.INSTALL or ""); S.rows, S.mats, S.steps = {}, {}, {}; stepList.update(0); plainList.update(0); mlist.update(0); return end
            local known, skills, read = CB.Known()
            S.skills = skills
            S.prof = CB.DefaultProf(sortedProfs(data), skills, S.prof)
            for _, b in ipairs(icons) do
                b.icon.tex:SetDesaturated(not skills[b.p])
                b.icon:SetItem(profIcon(data.profs[b.p]), b.p == S.prof and 5 or (skills[b.p] and 2 or nil))
            end
            local pd = data.profs[S.prof]
            local sk = skills[S.prof]
            local skill = CB.FromSkill(nil, sk)
            readout:SetText(string.format("%s  |cffffffff%d / %d|r", tostring(L[S.prof]):upper(), sk and sk.skill or 0, sk and sk.max or 0))
            for i, v in ipairs(TARGETS) do tb[i]:SetEnabled(v ~= S.to) end
            for _, p in ipairs(CB.PICKS) do if p[1] == S.pick then pickBtn:SetText(L["Pick by"] .. ": " .. L[p[2]] .. " v") end end
            local ranks = CB.MyRanks()
            local env = CB.Env(data, ranks)
            local seen = adb().vendorSeen
            local recs = {}
            for _, rec in ipairs(pd.recipes) do recs[#recs + 1] = { rec = rec, learned = whoKnows(known[S.prof], rec) == "" } end
            local bcache = {}
            local function bd(rec) bcache[rec] = bcache[rec] or CB.Breakdown(rec, S.prof, env, ranks); return bcache[rec] end
            local function cost(rec) local b = bd(rec); return not b.partial and b.cost or nil end
            -- one craft's worth back: the AH after its cut, else what a vendor pays
            local function back(rec)
                local b = bd(rec)
                local v = rec.i and sellPrice(rec.i)
                local ah = b.gross and (b.gross - b.cut) or nil
                return max(ah or 0, (v or 0) * (b.made or 1))
            end
            local function learnCost(rec) return CB.LearnCost(rec, ranks, seen, sellPrice) end
            local pos = playerPos()
            local function where(rec)
                local lr = CB.Learn(rec, pd)
                local locs = CB.Nearest(locsWithMaps(lr.locs), pos)
                return lr, locs
            end
            local function whereText(lr, locs) return L[WHERE_SHORT[lr.kind] or lr.kind] .. (locs[1] and locs[1].zone and (", " .. L[locs[1].zone]) or "") end
            if S.tab == "next" or S.tab == "learn" then
                local rows, n
                if S.tab == "next" then
                    rows, n = CB.NextPoint(recs, skill, { talents = ranks, cost = cost, back = back, learnCost = learnCost, money = num(pc(_G.GetMoney)),
                        canCraft = function(rec) return bd(rec).canCraft end, showGrey = S.showGrey, craftable = S.craftable, subOnly = S.subOnly,
                        learnNext = S.learnNext, canAfford = S.canAfford })
                    foot:SetText(string.format(L["%d guaranteed, %d likely, %d small chance, %d to learn"], n.optimal, n.medium, n.easy, n.learn))
                else
                    rows = CB.LearnNext(recs, skill, { learnCost = learnCost })
                    foot:SetText(string.format(L["%d recipes still to learn that give points above %d"], #rows, skill))
                end
                for _, r in ipairs(rows) do
                    local lr, locs = where(r.rec)
                    r.where, r.locs = whereText(lr, locs), locs
                end
                S.rows = rows
                plainList.update(#rows)
                return
            end
            -- Road to 300: planned from where this road started (kept per profession), progress from the skill now
            local road = SV.road[S.prof]
            if type(road) ~= "table" or (num(road.from) or 0) > skill or road.to ~= S.to then road = { from = skill, to = S.to }; SV.road[S.prof] = road end
            local from = road.from
            S.from = from
            local skips = SV.skip[S.prof] or {}
            unskip:SetShown(next(skips) ~= nil)
            local makers = CB.Makers(data)
            local D = ns.Disenchant
            local deMats = D and D.MATS or nil
            local function foreign(rec) return #CB.Foreign(rec, S.prof, makers, deMats, stockOf) > 0 end
            local cap = sk and sk.max and from <= sk.max and sk.max or nil
            local route = CB.Route(recs, { from = from, to = S.to, cap = cap, ranks = pd.ranks, talents = ranks, cost = cost, learnCost = learnCost,
                vendorRecipes = S.vendorRecipes, knownOnly = S.knownOnly, pick = S.pick, back = back, foreign = foreign, ownOnly = S.ownOnly,
                specOK = function(rec) return not rec.spec or (S.specs or {})[rec.spec] end, skip = function(rec) return skips[favKey(rec)] end })
            local steps, cur, total = CB.Progress(route.steps, skill, sk and sk.max)
            S.route = route
            -- steps as rows
            local rows, nameOf = {}, function(id) return (itemInfo(id, data)) or (data.names and data.names[id]) or ("#" .. id) end
            local ncraft, left = 0, 0
            for i, st in ipairs(steps) do
                local row = { kind = st.kind, done = st.done, st = st, rec = st.rec, left = st.left, crafts = st.crafts, learned = st.learned }
                if st.kind == "train" then
                    local r = st.rank
                    local locs, o2 = {}, { prof = S.prof, coin = coin }
                    local bit = 2 ^ ((function() for k, x in ipairs(pd.ranks) do if x == r then return k end end return 1 end)() - 1)
                    for _, t in ipairs(pd.trainers or {}) do if floor((t.mask or 15) / bit) % 2 == 1 then locs[#locs + 1] = { zone = t.zone, x = t.x, y = t.y, name = t.name } end end
                    for _, nn in ipairs(type(r.npcs) == "table" and r.npcs or {}) do if type(nn) == "table" and nn.x then locs[#locs + 1] = { zone = nn.zone, x = nn.x, y = nn.y, name = nn.name } end end
                    locs = CB.Nearest(locsWithMaps(locs), pos)
                    local npc = type(r.npcs) == "table" and type(r.npcs[1]) == "table" and r.npcs[1] or nil
                    o2.trainer = locs[1] and locs[1].zone; o2.questName = r.qn; o2.bookName = r.item and nameOf(r.item); o2.npc = npc and npc.name; o2.npcZone = npc and npc.zone
                    row.name, row.sub, row.l3 = CB.StepLines(st, o2)
                    row.icon, row.val, row.locs, row.label = profIcon(pd), short(r.fee or 0), locs, L[r.name]
                elseif st.kind == "gap" then
                    row.name = "|cffD92B2B" .. (CB.StepLines(st, {})) .. "|r"
                    if st.why == "none" and S.knownOnly and not read[S.prof] then row.sub = string.format(L["Open your %s window once so TorporSim can read your recipes"], L[S.prof]) end
                    row.icon = QMARK
                else
                    local rec = st.rec
                    local _, ic, q = itemInfo(rec.i, data)
                    local lr, locs = where(rec)
                    local w = (not st.learned) and { kind = lr.kind, zone = locs[1] and locs[1].zone, fee = st.learn } or nil
                    local l1, l2, l3 = CB.StepLines(st, { prof = S.prof, coin = coin, nameOf = nameOf, have = stockOf, alts = altsOf, where = w,
                        back = st.done and 0 or back(rec), why = CB.WhyText(st, S.pick, coin) })
                    local col = CB.Colour(st.from, rec)
                    row.name = string.format("|c%s%d to %d|r · %s", CB.HEX[col], st.from, st.to, l1)
                    row.sub, row.l3 = l2, l3
                    if st.foreign then row.l3 = (row.l3 and (row.l3 .. " · ") or "") .. "|cffFF9F1C" .. L["needs another profession's goods"] .. "|r" end
                    row.icon, row.q, row.val = rec.i and ic or QMARK, q, st.leftCost and short(st.leftCost) or (st.done and "|cff4CC26A" .. L["done"] .. "|r" or "|cffD92B2B" .. L["no price"] .. "|r")
                    row.locs, row.label = (not st.learned) and locs or nil, rec.n
                    if not st.done then ncraft = ncraft + (st.left or 0); left = left + (st.leftCost or 0) end
                end
                rows[i] = row
            end
            S.steps = rows
            stepList.update(#rows)
            stepTxt:SetText(string.format(L["Step %d of %d"], min(cur, total), total))
            -- the segmented bar: one segment a step, done ones green, the current gold
            local sw = math.max(2, math.floor(((tonumber(segBox:GetWidth()) or 290) - total * 2) / math.max(1, total)))
            for i = 1, math.max(total, #segs) do
                local sg = segs[i]
                if i <= total then
                    if not sg then sg = Th.Fill(segBox, Th.C.panel2, "ARTWORK"); sg:SetHeight(6); segs[i] = sg end
                    sg:ClearAllPoints(); sg:SetPoint("LEFT", (i - 1) * (sw + 2), 0); sg:SetWidth(sw); sg:Show()
                    local c = steps[i].done and Th.C.green or i == cur and Th.C.gold or Th.C.panel2
                    sg:SetVertexColor(c[1], c[2], c[3], 1)
                elseif sg then sg:Hide() end
            end
            -- what you need: the steps still to do (rank group g when picked)
            for i, b in ipairs(gb) do b:SetEnabled((S.g or 0) ~= (i - 1)) end
            local todo = {}
            for _, st in ipairs(steps) do if st.kind == "craft" and (not S.g or CB.GroupOf(pd.ranks, st.from) == S.g) then todo[#todo + 1] = st end end
            local Sh = ns.Shop
            local lines = Sh and Sh.Lines and Sh.Lines() or {}
            local mats, tot = CB.ToGet(todo, { have = stockOf, alts = S.allChars and altsOf or nil, listed = function(id) return CB.ListedQty(lines, id) end,
                price = function(id) return (CB.MatPrice(id, env)) end,
                makerOf = function(id) return makers[id] and makers[id][S.prof] end, makeCost = function(id) return env.crafted(id) end })
            local stepNo = {}
            for i, st in ipairs(todo) do stepNo[i] = st end
            local own = 0
            for _, m in ipairs(mats) do
                local notes = {}
                if m.made and m.made > 0 then
                    local idx = 0
                    for k, st in ipairs(steps) do if st == todo[m.step] then idx = k end end
                    notes[#notes + 1] = string.format(L["made in step %d"], idx)
                end
                m.altN = 0
                for _, a in ipairs(m.alts) do notes[#notes + 1] = string.format(L["%d on %s"], a.n, a.name); m.altN = m.altN + a.n end
                if m.listed > 0 then notes[#notes + 1] = string.format(L["%d on the list"], m.listed) end
                if m.note == "make" then notes[#notes + 1] = L["make it: cheaper than buying"] elseif m.note == "buy" then notes[#notes + 1] = L["buy: cheaper than making"] end
                local fp = CB.Foreign({ r = { m.id, 1 } }, S.prof, makers, deMats)[1]
                if fp then notes[#notes + 1] = "|T" .. tostring(profIcon(data.profs[fp.prof])) .. ":12|t |cffFF9F1C" .. string.format(L["from %s"], L[fp.prof]) .. "|r" end
                m.noteText = table.concat(notes, " · ")
                own = own + (m.each or 0) * (m.have + m.altN)
            end
            S.mats, S.tot = mats, tot
            preview:SetText(CB.PreviewText(tot, coin))
            mfoot:SetText(string.format(L["To get: %d items, %s"], tot.items, coin(tot.cost)))
            missBtn:SetEnabled(tot.items > 0)
            mlist.update(#mats)
            local train = 0
            for _, st in ipairs(steps) do if not st.done and (st.kind == "train" and (st.rank.fee or 0) or st.kind == "craft" and (st.learn or 0)) then train = train + (st.kind == "train" and (st.rank.fee or 0) or (st.learn or 0)) end end
            foot:SetText(string.format(L["To %d: %d crafts, about %s"], S.to, ncraft, coin(left + train)) .. (own > 0 and (" · " .. string.format(L["what you own already takes off %s"], coin(own))) or "")
                .. (route.unpriced and ("  |cffFF9F1C" .. L["Some steps have no price yet: scan the auction house."] .. "|r") or ""))
        end)
    end
    -- follow the window: the road takes ~55%, "What you need" the rest; the plain lists the whole width
    onResize(f, function(w)
        local lw = CB.Layout(w, 400).lw
        left:SetWidth(lw); stepTxt:SetWidth(110); segBox:SetWidth(lw - 130); foot:SetWidth(w - 8)
        right:ClearAllPoints(); right:SetPoint("TOPLEFT", lw + 10, -100); right:SetPoint("BOTTOMRIGHT", 0, 22)
    end)
    CB.levelPage = f
    return f
end

---------------------------------------------------------------- wiring: Market tab sub-pages, events
if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_LOGOUT", "MERCHANT_SHOW", "TRAIT_CONFIG_UPDATED", "TRADE_SKILL_SHOW", "GET_ITEM_INFO_RECEIVED" }) do pcall(fr.RegisterEvent, fr, e) end
    local due = false
    fr:SetScript("OnEvent", function(_, e)
        pcall(function()
            if e == "GET_ITEM_INFO_RECEIVED" then -- names and vendor prices arriving: one redraw of the open page a second at most
                local T = _G.C_Timer
                if due or not (T and T.After) then return end
                due = true
                pcall(T.After, 1, function()
                    due = false
                    for _, pg in ipairs({ CB.page, CB.levelPage }) do if pg and pg:IsVisible() then pcall(pg.Refresh, pg) end end
                end)
            elseif e == "MERCHANT_SHOW" then CB.ReadMerchant()
            elseif e == "PLAYER_LOGIN" or e == "TRAIT_CONFIG_UPDATED" then
                local T = _G.C_Timer
                if T and T.After then pcall(T.After, 5, function() pcall(CB.Detect) end) else CB.Detect() end
                CB.Mirror()
            else CB.Mirror() end
        end)
    end)
end
local U = ns.UI
if U and U.AddTab then
    local cp, lp
    U.AddTab("crafts", L["Crafts"], function(pane) cp = CB.BuildCrafts(pane); if cp then cp:Refresh() end end, function() if cp then cp:Refresh() end end)
    U.AddTab("proflevel", L["Prof. levelling"], function(pane) lp = CB.BuildLevel(pane); if lp then lp:Refresh() end end, function() if lp then lp:Refresh() end end)
end
