-- TorporSim: the Gear tab's armory pages (Item sets, Reputation, Special quests, Gear sets): page models on the guild data's armory pack
-- (TorporSim_Guild Armory.lua, tools/build-armory-pack.mjs) and the client's own state; ArmoryView.lua draws them. Layout pattern after
-- OneForAll's armory; no OneForAll code, art or text. Nothing is guessed: a piece without a known source says so.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local A = {}
ns.Armory = A

local function okv(ok, ...) if ok then return ... end end
local function call(f, ...) if type(f) ~= "function" then return nil end return okv(pcall(f, ...)) end
local function TH() return ns.Theme end
local function AV() return ns.ArmoryView end

function A.Data()
    local GD = ns.GD
    local d = GD and GD.Data and GD.Data()
    return type(d) == "table" and type(d.armory) == "table" and d.armory or nil
end
local function install() return { msg = (ns.GD and ns.GD.INSTALL) or "Install TorporSim_Guild from aggro.torpor.dk (guild members)" } end

---------------------------------------------------------------- slots (ItemSparse.InventoryType -> paper-doll inventory slots)
A.INV = { [1] = { 1 }, [2] = { 2 }, [3] = { 3 }, [4] = { 4 }, [5] = { 5 }, [20] = { 5 }, [6] = { 6 }, [7] = { 7 }, [8] = { 8 }, [9] = { 9 }, [10] = { 10 },
    [11] = { 11, 12 }, [12] = { 13, 14 }, [13] = { 16, 17 }, [14] = { 17 }, [15] = { 18 }, [16] = { 15 }, [17] = { 16 }, [19] = { 19 }, [21] = { 16 },
    [22] = { 17 }, [23] = { 17 }, [25] = { 18 }, [26] = { 18 }, [28] = { 18 } }
A.SLOT = { [1] = "Head", [2] = "Neck", [3] = "Shoulder", [4] = "Shirt", [5] = "Chest", [6] = "Waist", [7] = "Legs", [8] = "Feet", [9] = "Wrist",
    [10] = "Hands", [11] = "Finger", [12] = "Finger", [13] = "Trinket", [14] = "Trinket", [15] = "Back", [16] = "Main Hand", [17] = "Off Hand",
    [18] = "Ranged", [19] = "Tabard" }
function A.SlotName(it) local s = A.INV[tonumber(it) or 0]; return s and L[A.SLOT[s[1]]] or "" end

-- worn item ids (set) of the player
function A.Worn()
    local w = {}
    for s = 1, 19 do
        local link = call(_G.GetInventoryItemLink, "player", s)
        local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
        if id then w[id] = true end
    end
    return w
end
local function owned() return ns.OwnedItems and ns.OwnedItems() or {} end

---------------------------------------------------------------- item sets
A.KINDS = { { "raid", "Raid" }, { "dungeon", "Dungeon" }, { "pvp", "PvP" }, { "crafted", "Crafted" }, { "world", "World" } }
local TIER_ORDER = { "Forever T1", "Tier 1", "Tier 2", "Tier 3", "Dungeon 1", "Dungeon 2", "Rare", "Epic", "Rank 14", "Reputation" }
local TIER_POS = {}
for i, t in ipairs(TIER_ORDER) do TIER_POS[t] = i end
A.CLASSES = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }

-- the tier tabs a kind has in the data, in tier order ("Other" last)
function A.Tiers(sets, kind)
    local seen, out = {}, {}
    for _, s in ipairs(sets or {}) do if s.k == kind and not seen[s.t] then seen[s.t] = true; out[#out + 1] = s.t end end
    table.sort(out, function(a, b)
        local pa, pb = TIER_POS[a] or (a == "Other" and 99 or 50), TIER_POS[b] or (b == "Other" and 99 or 50)
        if pa ~= pb then return pa < pb end
        return a < b
    end)
    return out
end
-- a set any class in `cls` (token, nil = all) can wear
function A.ForClass(s, cls)
    if not cls or not s.cls then return true end
    for _, c in ipairs(s.cls) do if c == cls then return true end end
    return false
end
-- sets of one kind and tier for a class
function A.FilterSets(sets, kind, tier, cls)
    local out = {}
    for _, s in ipairs(sets or {}) do if s.k == kind and (not tier or s.t == tier) and A.ForClass(s, cls) then out[#out + 1] = s end end
    return out
end
-- owned pieces (equipped, bags, bank cache), worn pieces
function A.Owned(s, own)
    local n = 0
    for _, p in ipairs(s.i or {}) do if own[p.id] then n = n + 1 end end
    return n, #(s.i or {})
end
-- bonuses with on = true for the ones the worn pieces light up
function A.Bonuses(s, worn)
    local w = 0
    for _, p in ipairs(s.i or {}) do if worn[p.id] then w = w + 1 end end
    local out = {}
    for _, b in ipairs(s.b or {}) do out[#out + 1] = { p = b[1], text = b[2], on = w >= (tonumber(b[1]) or 99) } end
    return out, w
end
-- "Obtainable in WoW Forever" when any piece has a source we know; else "Source not known yet"
function A.Obtainable(s)
    for _, p in ipairs(s.i or {}) do if p.src then return true end end
    return false
end
local function classIcon(cls, size)
    local c = (_G.CLASS_ICON_TCOORDS or {})[cls] or ({ WARRIOR = { 0, .25, 0, .25 }, MAGE = { .25, .5, 0, .25 }, ROGUE = { .5, .75, 0, .25 }, DRUID = { .75, 1, 0, .25 },
        HUNTER = { 0, .25, .25, .5 }, SHAMAN = { .25, .5, .25, .5 }, PRIEST = { .5, .75, .25, .5 }, WARLOCK = { .75, 1, .25, .5 }, PALADIN = { 0, .25, .5, .75 } })[cls]
    if not c then return cls end
    size = size or 14
    return string.format("|TInterface\\WorldStateFrame\\Icons-Classes:%d:%d:0:0:256:256:%d:%d:%d:%d|t", size, size, c[1] * 256, c[2] * 256, c[3] * 256, c[4] * 256)
end
A.ClassIcon = classIcon
local function className(cls) return (tostring(cls):lower():gsub("^%l", string.upper)) end
local function playerClass() local _, c = call(_G.UnitClass, "player"); return type(c) == "string" and c:upper() or nil end

-- the Show button of a piece: our journal at its instance, the crafting page for its profession, the arrow to a quest giver
-- "Molten Core · Lucifron · 10.6 %" (an instance drop), else the source text, else "Source not known yet"
function A.SourceText(p)
    if not p.src then return L["Source not known yet"] end
    local inst, rest = p.src:match("^(.-) %- (.+)$")
    local t = inst and (inst .. " · " .. rest) or p.src
    return t .. (p.drop and string.format(" · %.1f%%", p.drop) or "")
end
-- the instance every sourced piece of a set drops in ("Molten Core"), or nil
function A.SetSource(s)
    local inst
    for _, p in ipairs(s.i or {}) do
        if p.inst then
            if inst and inst ~= p.inst then return nil end
            inst = p.inst
        end
    end
    return inst
end
-- the set on your character: the game's dressing room (DressUpItemLink per piece)
function A.TryOn(s)
    local f = _G.DressUpItemLink
    if type(f) ~= "function" then return 0 end
    local n = 0
    for _, p in ipairs(s and s.i or {}) do if pcall(f, "item:" .. p.id) then n = n + 1 end end
    return n
end
function A.ShowFn(p)
    if p.inst then return function() if ns.JournalView and ns.JournalView.Open then ns.JournalView.Open(p.inst) end end end
    if p.prof then return function() if ns.UI and ns.UI.Open then ns.UI.Open("crafts") end end end
    if p.pt then return function() A.Point(p.pt.zone, p.pt.x, p.pt.y, p.pt.who or p.n) end end
end
-- our arrow and map pin at a zone + position (Way.lua through the journal's Show on Map)
function A.Point(zone, x, y, text)
    local pt = { zone = zone, x = x, y = y, text = text or zone, map = ns.Way and ns.Way.MapByName and ns.Way.MapByName(zone) or nil }
    if ns.JournalView and ns.JournalView.ShowOnMap then return ns.JournalView.ShowOnMap(pt) end
    if ns.Way and ns.Way.Set then return ns.Way.Set({ pt }) end
end

function A.SetsModel(st)
    local d = A.Data()
    if not d then return install() end
    st.kind = st.kind or "raid"
    if st.cls == nil then st.cls = playerClass() or false end
    local tiers = A.Tiers(d.sets, st.kind)
    local okT = st.tier == false -- false = every tier (the default: the list shows all of the class's sets, a heading per tier)
    for _, t in ipairs(tiers) do if t == st.tier then okT = true end end
    if not okT then st.tier = false end
    local m = { chips = {}, chips2 = {}, left = {}, right = {} }
    for _, k in ipairs(A.KINDS) do m.chips[#m.chips + 1] = { L[k[2]], st.kind == k[1], function() st.kind, st.tier, st.sel = k[1], nil, nil end } end
    m.chips[#m.chips + 1] = { L["All"], not st.cls, function() st.cls = false; st.sel = nil end, L["All classes"] }
    for _, c in ipairs(A.CLASSES) do
        local tex, tc
        if ns.ArmoryView then tex, tc = ns.ArmoryView.ClassIconTex(c) end
        m.chips[#m.chips + 1] = { classIcon(c), st.cls == c, function() st.cls = c; st.sel = nil end, L[className(c)], icon = tex, tc = tc, color = TH().ClassColor(c) }
    end
    m.chips2[1] = { L["All tiers"], st.tier == false, function() st.tier, st.sel = false, nil end }
    for _, t in ipairs(tiers) do m.chips2[#m.chips2 + 1] = { L[t], st.tier == t, function() st.tier, st.sel = t, nil end } end
    local own, worn = owned(), A.Worn()
    local list = A.FilterSets(d.sets, st.kind, st.tier or nil, st.cls or nil)
    if not st.tier then -- every tier: in the tier order, a heading per tier
        local order = {}
        for i, t in ipairs(tiers) do order[t] = i end
        table.sort(list, function(a, b) if a.t ~= b.t then return (order[a.t] or 99) < (order[b.t] or 99) end return a.n < b.n end)
    end
    local sel, head
    for _, s in ipairs(list) do
        if not st.sel then st.sel = s.id end
        if st.sel == s.id then sel = s end
    end
    if not sel and list[1] then sel = list[1]; st.sel = sel.id end
    for _, s in ipairs(list) do
        local have, n = A.Owned(s, own)
        if not st.tier and s.t ~= head then head = s.t; m.left[#m.left + 1] = { k = "sec", name = L[s.t] } end
        local q, first = 1, s.i[1]
        for _, p in ipairs(s.i) do q = math.max(q, p.q or 1) end
        m.left[#m.left + 1] = { name = s.n, itemId = first and first.id, icon = first and first.ic, q = q, color = TH().QualityColor(q),
            sub = (s.arm or "") .. ((s.lv or 0) > 0 and (" " .. s.lv) or ""), val = (have == n and n > 0) and TH().Hex("green", have .. "/" .. n) or (have .. "/" .. n),
            selected = sel == s, fn = function() st.sel = s.id end, nameW = 110, tip = { s.n, string.format(L["%d / %d owned"], have, n) } }
    end
    if not sel then m.empty = L["No sets for this class here"]; return m end
    local have, n = A.Owned(sel, own)
    local bon, w = A.Bonuses(sel, worn)
    local cls = {}
    for _, c in ipairs(sel.cls or {}) do cls[#cls + 1] = L[className(c)] end
    m.title = sel.n
    m.lines = {
        L[sel.t] .. (sel.arm and (" · " .. L[sel.arm]) or "") .. ((sel.lv or 0) > 0 and (" · " .. string.format(L["requires level %d"], sel.lv)) or "")
            .. " · " .. (#cls > 0 and table.concat(cls, ", ") or L["all classes"]),
        A.SetSource(sel) and (L["Source"] .. ": " .. A.SetSource(sel) .. " · " .. TH().Hex("green", L["Obtainable in WoW Forever"]))
            or A.Obtainable(sel) and TH().Hex("green", L["Obtainable in WoW Forever"]) or TH().Hex("muted", L["Source not known yet"]),
        string.format(L["%d / %d owned · %d worn"], have, n, w),
    }
    m.bar = { have, n }
    m.right[#m.right + 1] = { k = "sec", name = L["Pieces"], val = have .. "/" .. n }
    local J = ns.Journal
    for _, p in ipairs(sel.i) do
        m.right[#m.right + 1] = { itemId = p.id, alt = p.n, icon = p.ic, q = p.q, nameW = 150, sub = A.SlotName(p.it) .. " · " .. A.SourceText(p),
            val = worn[p.id] and TH().Hex("green", L["worn"]) or own[p.id] and TH().Hex("green", L["owned"]) or "", show = A.ShowFn(p),
            star = J and J.IsFav and J.IsFav(p.id) or false, starFn = function() if J and J.ToggleFav then J.ToggleFav(p.id) end end }
    end
    if #bon > 0 then m.right[#m.right + 1] = { k = "sec", name = L["Set bonuses"] } end
    for _, b in ipairs(bon) do -- wrapped: one row per line, never cut off
        for i, line in ipairs(TH().Wrap("(" .. b.p .. ") " .. b.text, 70)) do
            m.right[#m.right + 1] = { name = line, wide = true, ind = i > 1 and 1 or nil, color = b.on and TH().C.green or TH().C.muted, tip = { "(" .. b.p .. ") " .. b.text } }
        end
    end
    m.btns = { { L["Try on"], function() A.TryOn(sel) end, L["The set on your character in the dressing room"] } }
    return m
end

---------------------------------------------------------------- reputation
A.REP_KINDS = { { nil, "All" }, { "gear", "Gear" }, { "recipe", "Recipes" }, { "mount", "Mounts" }, { "other", "Other" } }
-- a racial mount: free to buy for the city's race, Exalted for everyone else; the level from the item (Forever: 40 and 60, no riding skill)
-- -> text, ok. rep: your Rep row for the faction (game standing 8 = Exalted); race: UnitRace's file name; money in copper
function A.MountStatus(it, f, rep, race, level, money)
    if f.race and race ~= f.race and not (rep and (rep.st or 0) >= 8) then return L["Can buy: Exalted needed"], false end
    if (it.lv or 0) > (level or 0) then return string.format(L["Can buy at level %d"], it.lv), false end
    if (it.price or 0) > (money or 0) then return L["Can buy: not enough gold"], false end
    return L["Can buy now"], true
end
-- the game standing (pack st) a reward needs for you: a racial mount needs Exalted (7) unless it is your race's
function A.NeedSt(it, f, race) if it.kind == "mount" and f.race and race ~= f.race then return 7 end return it.st end
local function itemCount(id) local CP = ns.Compat; return tonumber(CP and CP.ItemCount and CP.ItemCount(id, true)) or 0 end

-- the list: tokens, then your factions under the game's headers, then factions with rewards you have not met.
-- facs: Rep.All() rows; pack: the armory pack's rep list. -> { { k = "sec"|"token"|"fac", name, f = pack entry?, r = Rep row? } }
function A.RepList(facs, pack)
    local byId, byName, used, out = {}, {}, {}, {}
    for _, p in ipairs(pack or {}) do if p.id and p.id > 0 then byId[p.id] = p end; byName[tostring(p.n):lower()] = p end
    local toks = {}
    for _, p in ipairs(pack or {}) do if p.token then toks[#toks + 1] = p end end
    if #toks > 0 then out[#out + 1] = { k = "sec", name = L["Tokens"] } end
    for _, p in ipairs(toks) do out[#out + 1] = { k = "token", name = p.n, f = p } end
    local head
    for _, r in ipairs(facs or {}) do
        local p = (r.id and byId[r.id]) or byName[tostring(r.name):lower()]
        if p then used[p] = true end
        if r.head ~= head then head = r.head; out[#out + 1] = { k = "sec", name = head or L["Other"] } end
        out[#out + 1] = { k = "fac", name = r.name, f = p, r = r }
    end
    local rest = {}
    for _, p in ipairs(pack or {}) do if not p.token and not used[p] then rest[#rest + 1] = p end end
    if #rest > 0 then out[#out + 1] = { k = "sec", name = L["Not met yet"] } end
    for _, p in ipairs(rest) do out[#out + 1] = { k = "fac", name = p.n, f = p } end
    return out
end
-- reward items of one kind (nil = all)
function A.RepItems(f, kind)
    local out = {}
    for _, it in ipairs(f and f.i or {}) do if not kind or it.kind == kind then out[#out + 1] = it end end
    return out
end

-- token vendors (Pix Xizzix, Tarnished Undermine Reals): the price learned at the vendor wins over AtlasLoot's.
-- TorporSimDB.tokenCost[item] = { n = tokens, g = copper, t = token id }
local function costDB() local db = type(_G.TorporSimDB) == "table" and _G.TorporSimDB; if not db then return {} end; db.tokenCost = db.tokenCost or {}; return db.tokenCost end
function A.TokenCost(it, token)
    local c = costDB()[it.id]
    if c and (not c.t or c.t == token) then return c.n, c.g or 0, true end
    return it.c, 0, false
end
-- MERCHANT_SHOW: store what a token vendor asks (a cost item that is one of the pack's tokens) -> items stored
function A.ReadTokenVendor(api)
    api = api or _G
    local d, toks = A.Data(), {}
    for _, f in ipairs(d and d.rep or {}) do if f.token then toks[f.token] = true end end
    if not next(toks) then return 0 end
    local n, seen = tonumber((call(api.GetMerchantNumItems))) or 0, 0
    for i = 1, math.min(n, 300) do
        local link = call(api.GetMerchantItemLink, i)
        local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
        local _, _, price = call(api.GetMerchantItemInfo, i)
        for k = 1, math.min(tonumber((call(api.GetMerchantItemCostInfo, i))) or 0, 3) do
            local _, val, clink = call(api.GetMerchantItemCostItem, i, k)
            local tok = type(clink) == "string" and tonumber(clink:match("item:(%d+)"))
            if id and tok and toks[tok] and tonumber(val) then costDB()[id] = { n = tonumber(val), g = tonumber(price) or 0, t = tok }; seen = seen + 1 end
        end
    end
    return seen
end
-- the token page rows: cost, EP for your spec, what you can afford; sorted by EP per token (then cost).
-- -> rows { it, cost, gold, learned, ep, slot, per }, tokens needed for your wishlisted rewards
function A.TokenRows(f, have, delta, isFav)
    local rows, wish = {}, 0
    for _, it in ipairs(f.i or {}) do
        local cost, gold, learned = A.TokenCost(it, f.token)
        local ep, slot = nil, nil
        if delta then ep, slot = delta(it.id) end
        rows[#rows + 1] = { it = it, cost = cost, gold = gold, learned = learned, ep = ep, slot = slot, per = (ep and ep > 0 and cost and cost > 0) and ep / cost or 0 }
        if cost and isFav and isFav(it.id) then wish = wish + cost end
    end
    table.sort(rows, function(a, b)
        if a.per ~= b.per then return a.per > b.per end
        if (a.cost or 1e9) ~= (b.cost or 1e9) then return (a.cost or 1e9) < (b.cost or 1e9) end
        return a.it.id < b.it.id
    end)
    return rows, wish
end

function A.RepModel(st)
    local d = A.Data()
    if not d then return install() end
    local R, Th = ns.Rep, TH()
    local list = A.RepList(R.All(), d.rep)
    local m = { chips = {}, left = {}, right = {} }
    for _, k in ipairs(A.REP_KINDS) do m.chips[#m.chips + 1] = { L[k[2]], st.kind == k[1], function() st.kind = k[1] end } end
    local sel
    for _, e in ipairs(list) do
        if e.k == "sec" then m.left[#m.left + 1] = { k = "sec", name = e.name }
        else
            if not st.sel then st.sel = e.name end
            local n = e.f and #e.f.i or 0
            local sub = e.k == "token" and string.format(L["you have %d"], itemCount(e.f.token)) or (e.r and Th.Hex(R.Color(e.r.st), e.r.label)) or Th.Hex("muted", L["not met"])
            m.left[#m.left + 1] = { name = e.name, nameW = 140, tip = { e.name, e.r and (e.r.label .. " " .. e.r.cur .. " / " .. e.r.max) or nil }, sub = sub, val = n > 0 and string.format(L["%d rewards"], n) or "", selected = st.sel == e.name,
                fn = function() st.sel = e.name end, bar = e.r and e.r.max > 0 and { e.r.cur, e.r.max } or nil, ind = 1 }
            if st.sel == e.name then sel = e end
        end
    end
    if not sel then m.empty = L["No reputations yet"]; return m end
    m.title = sel.name
    local r = sel.r
    if sel.k == "token" then
        local J = ns.Journal
        local _, wish = A.TokenRows(sel.f, 0, nil, J and J.IsFav)
        m.lines = { string.format(L["You have %d"], itemCount(sel.f.token)) .. " · " .. string.format(L["%d rewards"], #sel.f.i),
            wish > 0 and string.format(L["Wishlist: %d tokens needed"], wish) or L["Star rewards to add up what your wishlist costs"] }
    elseif r then
        m.lines = { Th.Hex(R.Color(r.st), r.label) .. " · " .. r.cur .. " / " .. r.max, sel.f and string.format(L["%d rewards"], #sel.f.i) or L["No rewards known"] }
        m.bar = r.max > 0 and { r.cur, r.max } or nil
    else
        m.lines = { Th.Hex("muted", L["Not met yet"]), sel.f and string.format(L["%d rewards"], #sel.f.i) or "" }
    end
    if not sel.f then
        m.right[#m.right + 1] = { k = "sec", name = L["Rewards"] }
        m.right[#m.right + 1] = { name = L["No rewards known for this faction yet: none in the game data, AtlasLoot or our vendor cache"], wide = true, color = Th.C.muted }
        return m
    end
    if sel.f.v then m.right[#m.right + 1] = { k = "sec", name = L["Vendors"] } end
    for _, v in ipairs(sel.f.v or {}) do
        local where = (v.zone or L["zone unknown"]) .. (v.x and string.format(" %.1f, %.1f", v.x, v.y) or "")
        m.right[#m.right + 1] = { name = v.n, sub = where, nameW = 150, show = v.zone and v.x and function() A.Point(v.zone, v.x, v.y, v.n) end or nil }
    end
    local own, J = owned(), ns.Journal
    local race = select(2, call(_G.UnitRace, "player"))
    local level, money = tonumber((call(_G.UnitLevel, "player"))) or 0, tonumber((call(_G.GetMoney))) or 0
    local items = {}
    for _, it in ipairs(A.RepItems(sel.f, st.kind)) do
        local need = A.NeedSt(it, sel.f, race)
        if need ~= it.st then local c = {}; for k2, v2 in pairs(it) do c[k2] = v2 end; c.st = need; c.orig = it; it = c end
        items[#items + 1] = it
    end
    if sel.k == "token" then
        local have, Mo = itemCount(sel.f.token), ns.Panels and ns.Panels.Money
        local tex = AV() and select(3, AV().ItemInfo(sel.f.token))
        local tok = tex and ("|T" .. tex .. ":14:14|t") or ""
        local kindOk = {}
        for _, it in ipairs(items) do kindOk[it.id] = true end
        m.right[#m.right + 1] = { k = "sec", name = L["Any standing"] .. " · " .. L["by EP per token"], val = Th.Hex("green", L["reached"]) }
        for _, x in ipairs((A.TokenRows(sel.f, have, ns.Delta, J and J.IsFav))) do
            local it = x.it
            if kindOk[it.id] then
                local cost = x.cost and (x.cost .. " × " .. tok .. (x.gold > 0 and Mo and (" + " .. Mo(x.gold)) or "")) or Th.Hex("muted", L["cost learned at the vendor"])
                local slot = x.slot and ns.SlotName and ns.SlotName(x.slot) or ""
                local ep = x.ep and (x.ep > 0 and Th.Hex("green", string.format("%+.1f EP", x.ep)) or Th.Hex("muted", string.format("%+.1f EP", x.ep))) or ""
                local afford = not x.cost and "" or have >= x.cost and Th.Hex("green", string.format(L["You can afford %d"], math.floor(have / x.cost)))
                    or Th.Hex("muted", string.format(L["need %d more"], x.cost - have))
                m.right[#m.right + 1] = { itemId = it.id, alt = it.n, nameW = 170, sub = cost .. (slot ~= "" and (" · " .. slot) or "") .. (ep ~= "" and (" · " .. ep) or ""),
                    val = own[it.id] and Th.Hex("green", L["owned"]) or afford,
                    star = J and J.IsFav and J.IsFav(it.id) or false, starFn = function() if J and J.ToggleFav then J.ToggleFav(it.id) end end }
            end
        end
        return m
    end
    for _, g in ipairs(R.Group(items, sel.k == "fac" and r or nil)) do
        m.right[#m.right + 1] = { k = "sec", name = L[g.label], val = g.met and Th.Hex("green", L["reached"]) or Th.Hex("muted", L["Not reached yet"]) }
        for _, it in ipairs(g.items) do
            local row = { itemId = it.id, alt = it.n, nameW = 190, val = own[it.id] and Th.Hex("green", L["owned"]) or "",
                star = J and J.IsFav and J.IsFav(it.id) or false, starFn = function() if J and J.ToggleFav then J.ToggleFav(it.id) end end }
            if it.kind == "mount" then
                local txt, ok = A.MountStatus(it, sel.f, r, race, level, money)
                local Mo = ns.Panels and ns.Panels.Money
                row.sub = (Mo and Mo(it.price or 0) or tostring(it.price)) .. " · " .. Th.Hex(ok and "green" or "muted", txt)
                row.val = own[it.id] and Th.Hex("green", L["owned"]) or ""
                row.show = function() A.TryOn({ i = { { id = it.id } } }) end
                row.tip = nil
            end
            m.right[#m.right + 1] = row
        end
    end
    if #m.right == 0 then m.empty = L["Nothing of this kind"] end
    return m
end

---------------------------------------------------------------- special quests
function A.QuestDone(q)
    local Q = _G.C_QuestLog
    local f = (Q and Q.IsQuestFlaggedCompleted) or _G.IsQuestFlaggedCompleted
    if type(f) ~= "function" then return false end
    local ok, v = pcall(f, q)
    return ok and v and true or false
end
-- a chain's title: its first reward's name (the client's, else "Quest chain for item N")
local function chainName(c)
    if type(c.n) == "string" then return L[c.n] end -- a class quest milestone ("Summon Felsteed")
    local id = c.r and c.r[1]
    local n = id and ns.Compat and ns.Compat.ItemInfo(id)
    return n or (id and string.format(L["Quest chain for item %d"], id)) or L["Quest chain"]
end
-- only chains with real data (steps from the quest pack); the list ends with "More to come"
-- your chains: the special ones, then your class's milestones; steps for another race (rm = Alliance race mask) are left out
function A.Chains(quests, cls, raceId)
    local bit = raceId and 2 ^ (raceId - 1) or nil
    local out = {}
    for _, c in ipairs(quests or {}) do
        local mine = not c.cls
        for _, k in ipairs(c.cls or {}) do if k == cls then mine = true end end
        if mine then
            local s = {}
            for _, x in ipairs(c.s or {}) do if not (x.rm and bit) or math.floor(x.rm / bit) % 2 == 1 then s[#s + 1] = x end end
            if #s > 0 then local cc = {}; for k, v in pairs(c) do cc[k] = v end; cc.s = s; out[#out + 1] = cc end
        end
    end
    return out
end

-- which steps of a chain are done: a done later step means every earlier one is done (you skip breadcrumbs, or the log
-- forgets), and an owned reward (the totem in your bags or bank) means the whole chain is done
function A.ChainDone(c, own)
    local n, done = #(c.s or {}), {}
    for _, r in ipairs(c.r or {}) do if own and own[r] then for i = 1, n do done[i] = true end; return done, n end end
    local last = 0
    for i, s in ipairs(c.s or {}) do if A.QuestDone(s.q) then last = i end end
    for i = 1, last do done[i] = true end
    return done, last
end

function A.QuestsModel(st)
    local d = A.Data()
    if not d then return install() end
    local Th, own = TH(), owned()
    local m = { left = {}, right = {} }
    local sel
    local chains = A.Chains(d.quests, playerClass(), select(3, call(_G.UnitRace, "player")))
    for i, c in ipairs(chains) do
        local _, done = A.ChainDone(c, own)
        local have = #(c.s or {}) > 0 and done == #c.s
        st.sel = st.sel or i
        if st.sel == i then sel = c end
        m.left[#m.left + 1] = { name = chainName(c), itemId = c.r and c.r[1], icon = c.icon and ("Interface\\Icons\\" .. c.icon) or nil, nameW = 150, sub = string.format(L["level %s · %d steps"], c.lv or "?", #(c.s or {})),
            val = have and Th.Hex("green", L["Done"]) or string.format("%d / %d", done, #(c.s or {})), check = have or nil, selected = st.sel == i, fn = function() st.sel = i end }
    end
    m.left[#m.left + 1] = { k = "sec", name = L["More to come"] }
    if not sel then m.empty = L["No special quest chains with steps yet: more to come"]; return m end
    m.title = chainName(sel)
    local doneAt, done = A.ChainDone(sel, own)
    m.lines = { string.format(L["Starts around level %s"], sel.lv or "?"), string.format(L["%d / %d steps done"], done, #sel.s) }
    m.bar = { done, #sel.s }
    if sel.r and #sel.r > 0 then m.right[#m.right + 1] = { k = "sec", name = L["Rewards"] } end
    for _, r in ipairs(sel.r or {}) do m.right[#m.right + 1] = { itemId = r, nameW = 220, val = own[r] and Th.Hex("green", L["owned"]) or Th.Hex("muted", L["not owned"]) } end
    m.right[#m.right + 1] = { k = "sec", name = L["Steps"] }
    for i, s in ipairs(sel.s) do
        local where = (s.who and (s.who .. " · ") or "") .. (s.zone or s.z or L["zone unknown"]) .. (s.x and string.format(" %.1f, %.1f", s.x, s.y) or "")
        m.right[#m.right + 1] = { name = i .. ". " .. (s.n or string.format(L["quest %d"], s.q)), sub = where, nameW = 200,
            val = doneAt[i] and Th.Hex("green", L["Done"]) or "", check = doneAt[i] or nil,
            show = s.zone and s.x and function() A.Point(s.zone, s.x, s.y, s.who or s.n) end or nil }
    end
    return m
end

---------------------------------------------------------------- pages
local views = {}
local function page(key, label, model, o)
    local U = ns.UI
    if not (U and U.AddTab) then return end
    U.AddTab(key, L[label], function(pane)
        views[key] = ns.ArmoryView.Split(pane, model, o)
        views[key]:Refresh()
    end, function() if views[key] then views[key]:Refresh() end end)
end
A.Page = page
function A.Refresh(key) if views[key] then views[key]:Refresh() end end
page("sets", "Item sets", A.SetsModel, { name = "TorporSimSets", chips = 2, leftW = 230 })
A.repState = {}
page("rep", "Reputation", A.RepModel, { name = "TorporSimRep", chips = 1, leftW = 290, state = A.repState })
-- open Reputation on the faction that sells a mount (John's riding goals link here) -> the faction's name or nil
function A.OpenMount(id)
    local d = A.Data()
    for _, f in ipairs(d and d.rep or {}) do
        for _, it in ipairs(f.i or {}) do
            if it.id == id or (not id and it.kind == "mount" and f.race) then
                A.repState.sel, A.repState.kind = f.n, "mount"
                if ns.UI and ns.UI.Open then ns.UI.Open("rep") end
                return f.n
            end
        end
    end
end
-- the mount faction you buy from without Exalted (your race's city), or nil
function A.MyMountFaction(race)
    local d = A.Data()
    for _, f in ipairs(d and d.rep or {}) do if f.race and f.race == race then return f end end
end
page("squests", "Special Quests", A.QuestsModel, { name = "TorporSimSQuests", leftW = 250 })
if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    pcall(fr.RegisterEvent, fr, "MERCHANT_SHOW")
    fr:SetScript("OnEvent", function() if A.ReadTokenVendor() > 0 then A.Refresh("rep") end end)
end
if ns.On then ns.On("OWNED", function() A.Refresh("sets"); A.Refresh("rep"); A.Refresh("squests") end) end

return A
