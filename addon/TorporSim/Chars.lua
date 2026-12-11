-- TorporSim: characters overview (all characters of the account that ran the addon): level, class, spec, average item level and
-- the last export, kept in TorporSimDB.chars["Name-Realm"]. One debounced save (3 s) after the events; nothing on a timer.
-- After the save: one quiet re-export nudge per session when the export is old or you dinged / changed gear since.
-- UX inspired by OneForAll by Smoergi.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local C = {}
ns.Chars = C

local SLOTS = { 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14, 16, 17, 18 }
local Guard = ns.Guard or function(_, f) return f end
local NS = ns.NoSecret or function(v) return v end -- secret values read as absent
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d, e = pcall(f, ...); if ok then return NS(a), NS(b), NS(c), NS(d), NS(e) end end
local function key() return (pc(_G.UnitName, "player") or "?") .. "-" .. (pc(_G.GetRealmName) or "?") end
local function db()
    _G.TorporSimDB = _G.TorporSimDB or {}
    local d = _G.TorporSimDB
    if type(d.chars) ~= "table" then d.chars = {} end
    return d.chars
end

-- average item level of what is worn (the client's own number when it has one)
function C.ItemLevel()
    local avg, eq = pc(_G.GetAverageItemLevel)
    if tonumber(eq) and eq > 0 then return math.floor(eq * 10 + 0.5) / 10 end
    if tonumber(avg) and avg > 0 then return math.floor(avg * 10 + 0.5) / 10 end
    local info = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    local sum, n = 0, 0
    for _, s in ipairs(SLOTS) do
        local link = pc(_G.GetInventoryItemLink, "player", s)
        local il = link and select(4, pc(info, link))
        if tonumber(il) then sum, n = sum + il, n + 1 end
    end
    return n > 0 and math.floor(sum / n * 10 + 0.5) / 10 or nil
end

function C.Save()
    local d = db()
    local k = key()
    local e = type(d[k]) == "table" and d[k] or {}
    local _, cls = pc(_G.UnitClass, "player")
    e.name, e.realm = pc(_G.UnitName, "player") or "?", pc(_G.GetRealmName) or "?"
    e.class = (cls or ""):lower()
    e.race = pc(_G.UnitRace, "player") or e.race
    e.level = tonumber((pc(_G.UnitLevel, "player"))) or e.level
    e.spec = ns.Level and ns.Level.SpecName and ns.Level.SpecName() or e.spec
    e.ilvl = C.ItemLevel() or e.ilvl
    e.seen = pc(_G.time) or e.seen
    C.Snap(e)
    d[k] = e
    return e
end

-- what the Characters page shows of an alt (read while that character is logged in): gold, xp, rested, location, professions,
-- worn gear, reputation and bags. The bank is read while it is open (C.SnapBank). Every read under pcall; a missing API keeps the old value.
local PROFS = { Alchemy = 1, Blacksmithing = 1, Enchanting = 1, Engineering = 1, Herbalism = 1, Leatherworking = 1, Mining = 1, Skinning = 1,
    Tailoring = 1, Jewelcrafting = 1, Cooking = 2, ["First Aid"] = 2, Fishing = 2 }
C.PROFS = PROFS
local function bagItems(bags)
    local CP, out, at = ns.Compat, {}, {}
    if not CP then return out end
    for _, b in ipairs(bags) do
        for slot = 1, tonumber(CP.BagSlots(b)) or 0 do
            local link = CP.BagLink(b, slot)
            local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
            if id then
                local n = tonumber(CP.BagCount(b, slot)) or 1
                if at[id] then at[id][2] = at[id][2] + n else at[id] = { id, n }; out[#out + 1] = at[id] end
            end
        end
    end
    return out
end
function C.Snap(e)
    e.money = tonumber((pc(_G.GetMoney))) or e.money
    e.xp, e.xpMax = tonumber((pc(_G.UnitXP, "player"))) or e.xp, tonumber((pc(_G.UnitXPMax, "player"))) or e.xpMax
    e.rested = tonumber((pc(_G.GetXPExhaustion))) or 0
    e.zone = pc(_G.GetRealZoneText) or pc(_G.GetZoneText) or e.zone
    local CP = ns.Compat
    if CP and CP.Professions then
        local list = {}
        for _, p in ipairs(CP.Professions() or {}) do if PROFS[p.name] then list[#list + 1] = { p.name, p.rank, p.max } end end
        if #list > 0 then table.sort(list, function(a, b) return (PROFS[a[1]] .. a[1]) < (PROFS[b[1]] .. b[1]) end); e.profs = list end
    end
    local gear, any = {}, false
    for _, s in ipairs(SLOTS) do
        local link = pc(_G.GetInventoryItemLink, "player", s)
        local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
        if id then gear[s] = id; any = true end
    end
    if any then e.gear = gear end
    if ns.Rep then
        local rep = {}
        for _, f in ipairs(ns.Rep.All()) do rep[#rep + 1] = { f.name, f.st, f.cur, f.max, f.head } end
        if #rep > 0 then e.rep = rep end
    end
    local items = bagItems(ns.BagIDs())
    if #items > 0 or e.bags then e.bags = items end
    return e
end
-- while the bank is open: its slots (-1) and bank bags
function C.SnapBank()
    local e = C.Save()
    e.bank, e.bankAt = bagItems(ns.BankBagIDs()), pc(_G.time) or 0
    return e
end

-- at logout: what /tsim all on another character exports for this one (TorporSimCharDB is only loaded for its own character):
-- the TSIM-CHAR1 JSON and the dungeon tracker's run cards and last run (kills, loot feed)
function C.Cache()
    local e = C.Save()
    local ok, json = pcall(function() return ns.BuildExport and ns.BuildExport({}) end)
    if ok and type(json) == "string" then e.charJson = json end
    local c = _G.TorporSimCharDB
    if type(c) == "table" then e.cards, e.run = c.runs, c.run end -- e.runs is RunCard's history (site shape); the old cards live in e.cards
    return e
end
function C.Key() return key() end

-- worn item ids "id,id,..." (what a nudge compares with the last export); nil when no slot reads
local function gearSig()
    local t, any = {}, false
    for i, s in ipairs(SLOTS) do
        local link = pc(_G.GetInventoryItemLink, "player", s)
        local id = type(link) == "string" and link:match("item:(%d+)") or nil
        t[i] = id or "0"; any = any or id ~= nil
    end
    return any and table.concat(t, ",") or nil
end

-- e.export is the last TSIM-CHAR1 export time; level and gear then are kept for the re-export nudge; json (that export) is kept
-- account-wide as e.charJson, so /tsim all on another character includes this one
function C.MarkExport(json)
    local e = C.Save()
    if type(json) == "string" then e.charJson = json end
    e.export = pc(_G.time) or 0
    e.exportLevel, e.exportGear = e.level, gearSig()
end

-- why the last export is stale: "old" (over 7 days), "level" (dinged since), "gear" (other gear worn) | nil (fresh or never).
-- noGear: skip the gear check (another character's row: the worn gear read here is this character's)
function C.Stale(e, nowT, noGear)
    if type(e) ~= "table" or not tonumber(e.export) then return nil end
    if (nowT or 0) - e.export > 7 * 86400 then return "old" end
    if tonumber(e.exportLevel) and tonumber(e.level) and e.level > e.exportLevel then return "level" end
    local g = not noGear and e.exportGear and gearSig()
    if g and g ~= e.exportGear then return "gear" end
end

-- one quiet chat line per session, never in combat (retried when combat ends); option ui.nudge = false turns it off
local nudged, nudgeDue
function C.Nudge()
    local u = _G.TorporSimDB and _G.TorporSimDB.ui
    if nudged or (type(u) == "table" and u.nudge == false) then return end
    if _G.InCombatLockdown and _G.InCombatLockdown() then nudgeDue = true; return end
    nudgeDue = false
    if not C.Stale(db()[key()], pc(_G.time)) then return end
    nudged = true
    print("|cff999999" .. L["Your TorporSim export is old - /tsim to refresh the guild site"] .. "|r")
    return true
end

-- "3 d ago" / "5 h ago" / "12 min ago" / "never"
function C.Ago(t, nowT)
    if not tonumber(t) then return L["never"] end
    local s = math.max(0, (nowT or pc(_G.time) or 0) - t)
    if s >= 86400 then return string.format(L["%d d ago"], math.floor(s / 86400)) end
    if s >= 3600 then return string.format(L["%d h ago"], math.floor(s / 3600)) end
    return string.format(L["%d min ago"], math.floor(s / 60))
end

-- rows, highest level first, then name
function C.Rows()
    local rows = {}
    for k, e in pairs(db()) do if type(e) == "table" then rows[#rows + 1] = { key = k, e = e } end end
    table.sort(rows, function(a, b)
        if (a.e.level or 0) ~= (b.e.level or 0) then return (a.e.level or 0) > (b.e.level or 0) end
        return a.key < b.key
    end)
    return rows
end

function C.Forget(k) if k ~= key() then db()[k] = nil end end

-- "Name-Realm" for display: no trailing "-" or "?" when the realm came back empty or odd (Forever realms can); key: the db key,
-- used when the entry has no name
local function clean(v) v = type(v) == "string" and v:gsub("^%s+", ""):gsub("%s+$", "") or ""; return (v == "?" and "" or v) end
function C.DisplayName(e, k)
    e = type(e) == "table" and e or {}
    local name, realm = clean(e.name), clean(e.realm)
    if name == "" then
        local kn, kr = tostring(k or ""):match("^(.-)%-([^%-]*)$")
        name, realm = clean(kn or k), realm ~= "" and realm or clean(kr)
    end
    if name == "" then name = L["unknown"] end
    return realm ~= "" and (name .. "-" .. realm) or name, name, realm
end

-- "shaman-enhancement" / "Enhancement" / "?" -> "Enhancement" / ""
function C.SpecLabel(spec)
    spec = clean(spec):gsub("^%a+%-", "")
    return (spec:gsub("^%l", string.upper))
end

local STALE = { old = "over a week old", level = "level up since", gear = "new gear since" }
-- the "Last export" cell: "3 d ago" | "never" | "9 d ago - over a week old" (stale; gold)
function C.ExportCell(e, nowT, mine)
    if type(e) ~= "table" or not tonumber(e.export) then return L["never"], nil end
    local why = C.Stale(e, nowT, not mine)
    return C.Ago(e.export, nowT) .. (why and (" - " .. L[STALE[why]]) or ""), why
end

---------------------------------------------------------------- page model (drawn by ArmoryView.lua: list left, detail right)
local TH = ns.Theme
local function money(c) return ns.Panels and ns.Panels.Money and ns.Panels.Money(c) or tostring(c) end
-- rested xp as a share of this level's xp bar (0..150 %), nil when unknown or at the level cap
function C.RestedPct(e)
    local r, m = tonumber(e.rested), tonumber(e.xpMax)
    if not r or not m or m <= 0 then return nil end
    return math.floor(r / m * 100 + 0.5)
end
local function seenText(e, mine, nowT) return mine and L["online"] or C.Ago(e.seen, nowT) end

-- profession icons (game textures)
C.PROF_ICON = { Alchemy = "Trade_Alchemy", Blacksmithing = "Trade_BlackSmithing", Enchanting = "Trade_Engraving", Engineering = "Trade_Engineering",
    Herbalism = "Trade_Herbalism", Leatherworking = "Trade_LeatherWorking", Mining = "Trade_Mining", Skinning = "INV_Misc_Pelt_Wolf_01",
    Tailoring = "Trade_Tailoring", Jewelcrafting = "INV_Misc_Gem_01", Cooking = "INV_Misc_Food_15", ["First Aid"] = "Spell_Holy_SealOfSacrifice",
    Fishing = "Trade_Fishing" }
-- mini paper doll (the character frame's layout): left column, right column, weapons below
C.DOLL_L, C.DOLL_R, C.DOLL_B = { 1, 2, 3, 15, 5, 4, 19, 9 }, { 10, 6, 7, 8, 11, 12, 13, 14 }, { 16, 17, 18 }
C.DOLL_SLOT, C.DOLL_W = 36, 320
C.DOLL_H = 9 * (C.DOLL_SLOT + 4)
-- an empty slot shows the game's slot background (shirt, tabard, ...)
C.EMPTY_SLOT = { [1] = "Head", [2] = "Neck", [3] = "Shoulder", [4] = "Shirt", [5] = "Chest", [6] = "Waist", [7] = "Legs", [8] = "Feet", [9] = "Wrists",
    [10] = "Hands", [11] = "Finger", [12] = "Finger", [13] = "Trinket", [14] = "Trinket", [15] = "Chest", [16] = "MainHand", [17] = "SecondaryHand",
    [18] = "Ranged", [19] = "Tabard" }

-- one card per character: { key, name, cls, level, money, rested, xp, xpMax, seen, mine, selected }
function C.Cards(st, nowT)
    local me, out = key(), {}
    for _, r in ipairs(C.Rows()) do
        local e = r.e
        local _, name = C.DisplayName(e, r.key)
        out[#out + 1] = { key = r.key, name = name, cls = e.class, level = e.level, money = e.money, rested = C.RestedPct(e), xp = e.xp, xpMax = e.xpMax,
            seen = r.key == me and L["Online now"] or (L["Last seen"] .. " " .. C.Ago(e.seen, nowT)), mine = r.key == me, selected = r.key == st.sel }
    end
    return out
end

-- reputation grouped under the game's headers: { { head, open, rows = { {name, st, cur, max} } } }; st.closed[head] folds one
function C.RepGroups(e, closed)
    local out, by = {}, {}
    for _, f in ipairs(e.rep or {}) do
        local h = f[5] or L["Other"]
        if not by[h] then by[h] = { head = h, open = not (closed and closed[h]), rows = {} }; out[#out + 1] = by[h] end
        table.insert(by[h].rows, { name = f[1], st = f[2], cur = f[3] or 0, max = f[4] or 0 })
    end
    return out
end

-- the detail of one character
function C.Detail(e, k, mine, nowT, closed)
    local cls = (e.class or ""):gsub("^%l", string.upper)
    local spec = C.SpecLabel(e.spec)
    local profs = {}
    for _, p in ipairs(e.profs or {}) do profs[#profs + 1] = { name = p[1], rank = p[2] or 0, max = p[3] or 0, icon = "Interface\\Icons\\" .. (C.PROF_ICON[p[1]] or "INV_Misc_QuestionMark") } end
    local cell, why = C.ExportCell(e, nowT, mine)
    return {
        name = select(2, C.DisplayName(e, k)), cls = e.class, mine = mine,
        line = string.format(L["Level %s %s"], tostring(e.level or "?"), ((e.race and (e.race .. " ")) or "") .. cls) .. (spec ~= "" and (" · " .. spec) or ""),
        ilvl = tonumber(e.ilvl), money = e.money, zone = e.zone, rested = C.RestedPct(e), xp = e.xp, xpMax = e.xpMax,
        seen = mine and L["Online now"] or (L["Last seen"] .. " " .. C.Ago(e.seen, nowT)), export = cell, stale = why,
        profs = profs, gear = e.gear or {}, rep = C.RepGroups(e, closed), bags = e.bags, bank = e.bank,
        bankAt = e.bankAt and C.Ago(e.bankAt, nowT) or nil,
    }
end

function C.Model(st)
    C.Save()
    local nowT = pc(_G.time)
    if not st.sel or not db()[st.sel] then st.sel = key() end
    local m = { cards = C.Cards(st, nowT) }
    local e = db()[st.sel]
    if e then m.detail = C.Detail(e, st.sel, st.sel == key(), nowT, st.closed) end
    return m
end

---------------------------------------------------------------- page: character cards left, the detail as sections right (scrolls)
local V = { st = { closed = {} } }
local CARD_H, PAD = 62, 10
local function itemTip(self)
    local G = _G.GameTooltip
    if not (G and self.id) then return end
    G:SetOwner(self, "ANCHOR_RIGHT"); pcall(G.SetHyperlink, G, "item:" .. self.id); G:Show()
end
local function hideTip() if _G.GameTooltip then _G.GameTooltip:Hide() end end
local function itemInfo(id) return ns.ArmoryView.ItemInfo(id) end

local function makeCard(parent)
    local T = ns.Theme
    local c = T.Panel(parent, T.C.panel, T.C.border, "Button")
    c:SetHeight(CARD_H - 4)
    local hl = T.Fill(c, { 1, 1, 1, 0.05 }, "HIGHLIGHT"); hl:SetAllPoints()
    c.port = c:CreateTexture(nil, "ARTWORK"); c.port:SetSize(34, 34); c.port:SetPoint("TOPLEFT", 8, -8)
    c.name = T.Heading(c, "", 12); c.name:SetPoint("TOPLEFT", 48, -8); c.name:SetWordWrap(false)
    c.gold = T.Text(c, "", T.C.gold); c.gold:SetPoint("TOPRIGHT", -8, -9); c.gold:SetJustifyH("RIGHT")
    c.chip = T.Panel(c, T.C.panel2, T.C.border); c.chip:SetSize(70, 14); c.chip:SetPoint("TOPRIGHT", -8, -24)
    c.sub = T.Text(c, "", T.C.muted); c.sub:SetPoint("TOPLEFT", 48, -25); c.sub:SetPoint("RIGHT", c.chip, "LEFT", -4, 0); c.sub:SetWordWrap(false) -- never under the chip
    c.chipT = T.Text(c.chip, "", T.C.blue or T.C.text); c.chipT:SetPoint("CENTER")
    c.bar = T.Bar(c, 100, 4); c.bar:SetPoint("BOTTOMLEFT", 48, 8); c.bar:SetPoint("RIGHT", c, "RIGHT", -8, 0)
    c:SetScript("OnClick", function(self) if self.key then V.st.sel = self.key; C.TabRefresh() end end)
    return c
end
local function bindCard(c, d)
    local T = ns.Theme
    c.key = d.key
    ns.ArmoryView.SetClassPortrait(c.port, d.cls)
    c.name:SetText(d.name); T.SetColor(c.name, T.ClassColor(d.cls))
    c.gold:SetText(d.money and money(d.money) or "")
    c.sub:SetText(T.Hex("gold", tostring(d.level or "-")) .. " " .. tostring(d.cls or ""):gsub("^%l", string.upper) .. " · " .. d.seen)
    c.chip:SetShown((d.rested or 0) > 0); c.chipT:SetText(string.format(L["%d%% rested"], d.rested or 0))
    c.chip:SetWidth(math.max(70, (tonumber(c.chipT:GetStringWidth()) or 0) + 12)) -- the chip holds its text: never spills over "Online now"
    c.bar:Set(d.xp or 0, d.xpMax or 0)
    T.Backdrop(c, d.selected and T.C.panel2 or T.C.panel, d.selected and T.C.gold or T.C.border)
end

-- right side: pooled widgets inside a scroll child, laid out top to bottom on every refresh
local function pool(list, i, make) local w = list[i]; if not w then w = make(); list[i] = w end; w:Show(); return w end
local function hideFrom(list, n) for i = n + 1, #list do list[i]:Hide() end end

local function drawDetail(D)
    local T, R = ns.Theme, ns.Rep
    local body, W = V.body, V.W
    local w = math.max(300, (tonumber(V.scroll:GetWidth()) or 600) - 24)
    body:SetWidth(w)
    for _, x in ipairs(W.secs) do x:Hide(); x.line:Hide() end
    local y, ns_ = -4, 0
    local function section(text)
        ns_ = ns_ + 1
        local h = W.secs[ns_]
        if not h then h = T.Section(body, "", 0, 0); W.secs[ns_] = h end
        h:ClearAllPoints(); h:SetPoint("TOPLEFT", 0, y); h:SetText(text); h:Show(); h.line:Show()
        y = y - 22
    end
    -- header: model (you) or class portrait (alts), name, level race class spec, item level, gold, where, xp bar with numbers
    local hd = W.head
    hd:SetPoint("TOPLEFT", 0, y); hd:SetWidth(w)
    -- header: a small portrait (yours from the game, an alt's class portrait); the model stands in the paper doll
    if not (D.mine and pcall(_G.SetPortraitTexture, hd.port, "player")) then ns.ArmoryView.SetClassPortrait(hd.port, D.cls) end
    if V.model then V.model:SetShown(D.mine and true or false) end
    W.doll.port:SetShown(not (D.mine and V.model)); ns.ArmoryView.SetClassPortrait(W.doll.port, D.cls)
    hd.name:SetText(D.name); T.SetColor(hd.name, T.ClassColor(D.cls))
    hd.line:SetText(D.line .. (D.ilvl and ("  ·  " .. string.format(L["item level %.1f"], D.ilvl)) or ""))
    hd.gold:SetText(D.money and money(D.money) or "-")
    hd.where:SetText(D.seen .. (D.zone and (" · " .. D.zone) or "") .. (D.rested and D.rested > 0 and (" · " .. string.format(L["%d%% rested"], D.rested)) or ""))
    local hasXp = (tonumber(D.xpMax) or 0) > 0
    hd.xp:SetShown(hasXp); hd.xpT:SetShown(hasXp)
    if hasXp then hd.xp:Set(D.xp or 0, D.xpMax); hd.xpT:SetText(string.format(L["XP %d / %d"], D.xp or 0, D.xpMax)) end
    hd.export:SetText(D.mine and L["Export now"] or L["Forget"])
    hd.last:SetText(L["Last export"] .. ": " .. (D.stale and T.Hex("gold", D.export) or D.export))
    y = y - 128
    -- professions: square tiles
    section(L["Professions"])
    local n = 0
    for i, p in ipairs(D.profs) do
        n = i
        local t = pool(W.profs, i, function()
            local f = T.Panel(body, T.C.panel, T.C.border); f:SetSize(150, 58)
            f.icon = T.Icon(f, 32); f.icon:SetPoint("TOPLEFT", 6, -6)
            f.name = T.Text(f, "", T.C.text, true); f.name:SetPoint("TOPLEFT", 44, -8); f.name:SetWidth(100); f.name:SetWordWrap(false)
            f.bar = T.Bar(f, 138, 6); f.bar:SetPoint("BOTTOMLEFT", 6, 8)
            f.num = T.Text(f, "", T.C.muted); f.num:SetPoint("TOPLEFT", 44, -26)
            return f
        end)
        local col, row = (i - 1) % 4, math.floor((i - 1) / 4)
        t:ClearAllPoints(); t:SetPoint("TOPLEFT", col * 156, y - row * 64)
        t.icon:SetItem(p.icon); t.name:SetText(L[p.name]); t.num:SetText(p.rank .. " / " .. p.max); t.bar:Set(p.rank, p.max)
    end
    hideFrom(W.profs, n)
    W.none1:SetShown(n == 0); W.none1:SetPoint("TOPLEFT", 0, y)
    y = y - (n == 0 and 20 or math.ceil(n / 4) * 64)
    -- gear: mini paper doll with quality borders and item level corners
    section(L["Gear"])
    local g = W.doll
    g:SetPoint("TOPLEFT", 0, y)
    for inv, b in pairs(g.slots) do
        local id = D.gear[inv]
        b.id = id
        if id then
            local _, q, tex, il = itemInfo(id)
            b:SetItem(tex, q); b.il:SetText(il and tostring(il) or "")
        else b:SetItem("Interface\\PaperDoll\\UI-PaperDoll-Slot-" .. (C.EMPTY_SLOT[inv] or "Chest")); b.il:SetText("") end
    end
    y = y - C.DOLL_H - 8
    -- reputation: collapsible headers, standing-coloured bars with the standing inside
    section(L["Reputation"])
    local hi, ri = 0, 0
    for _, grp in ipairs(D.rep) do
        hi = hi + 1
        local h = pool(W.rhead, hi, function()
            local b = _G.CreateFrame("Button", nil, body); b:SetHeight(18)
            b.t = T.Text(b, "", T.C.gold, true); b.t:SetPoint("LEFT", 2, 0)
            b:SetScript("OnClick", function(self) V.st.closed[self.head] = not V.st.closed[self.head] or nil; C.TabRefresh() end)
            return b
        end)
        h.head = grp.head
        h:ClearAllPoints(); h:SetPoint("TOPLEFT", 0, y); h:SetWidth(w)
        h.t:SetText((grp.open and "- " or "+ ") .. grp.head .. T.Hex("muted", "  " .. #grp.rows))
        y = y - 20
        if grp.open then
            for _, f in ipairs(grp.rows) do
                ri = ri + 1
                local r = pool(W.rrows, ri, function()
                    local x = _G.CreateFrame("Frame", nil, body); x:SetHeight(18)
                    x.name = T.Text(x, "", T.C.text); x.name:SetPoint("LEFT", 14, 0); x.name:SetWidth(170); x.name:SetWordWrap(false)
                    x.track = T.Fill(x, T.C.panel2, "BACKGROUND"); x.track:SetPoint("LEFT", 190, 0); x.track:SetPoint("RIGHT", 0, 0); x.track:SetHeight(14)
                    x.fill = T.Fill(x, T.C.green, "BORDER"); x.fill:SetPoint("LEFT", x.track, "LEFT"); x.fill:SetHeight(14)
                    x.label = T.Text(x, "", T.C.white); x.label:SetPoint("CENTER", x.track, "CENTER")
                    return x
                end)
                r:ClearAllPoints(); r:SetPoint("TOPLEFT", 0, y); r:SetWidth(w)
                r.name:SetText(f.name)
                local c = R.Color(f.st)
                local frac = f.max > 0 and math.max(0, math.min(1, f.cur / f.max)) or 1
                r.fill:SetVertexColor(c[1], c[2], c[3], 0.85); r.fill:SetWidth(math.max(1, (w - 190) * frac))
                r.label:SetText(R.Label(f.st) .. (f.max > 0 and ("  " .. f.cur .. " / " .. f.max) or ""))
                y = y - 20
            end
        end
    end
    hideFrom(W.rhead, hi); hideFrom(W.rrows, ri)
    W.none2:SetShown(hi == 0); W.none2:SetPoint("TOPLEFT", 0, y)
    if hi == 0 then y = y - 20 end
    -- bags and bank: icon grids with counts
    local gi = 0
    local function grid(list)
        local per = math.max(1, math.floor(w / 34))
        for i, it in ipairs(list) do
            gi = gi + 1
            local c = pool(W.cells, gi, function()
                local f = T.Icon(body, 30)
                f.n = f:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall"); f.n:SetPoint("BOTTOMRIGHT", -1, 1)
                if f.EnableMouse then f:EnableMouse(true) end
                f:SetScript("OnEnter", itemTip); f:SetScript("OnLeave", hideTip)
                return f
            end)
            local _, q, tex = itemInfo(it[1])
            c.id = it[1]; c:SetItem(tex, q); c.n:SetText((it[2] or 1) > 1 and tostring(it[2]) or "")
            c:ClearAllPoints(); c:SetPoint("TOPLEFT", ((i - 1) % per) * 34, y - math.floor((i - 1) / per) * 34)
        end
        y = y - math.ceil(#list / per) * 34 - 4
    end
    section(L["Bags"] .. (D.bags and T.Hex("muted", "  " .. string.format(L["%d kinds"], #D.bags)) or ""))
    W.none3:SetShown(not D.bags); W.none3:SetPoint("TOPLEFT", 0, y)
    if D.bags then grid(D.bags) else y = y - 20 end
    section(L["Bank"] .. (D.bankAt and T.Hex("muted", "  " .. string.format(L["as of the last visit, %s"], D.bankAt)) or ""))
    W.none4:SetShown(not D.bank); W.none4:SetPoint("TOPLEFT", 0, y)
    if D.bank then grid(D.bank) else y = y - 20 end
    hideFrom(W.cells, gi)
    body:SetHeight(-y + PAD)
end

function C.TabRefresh()
    if not V.list then return end
    local m = C.Model(V.st)
    V.cards = m.cards
    V.list.update(#V.cards)
    V.empty:SetShown(not m.detail)
    V.scroll:SetShown(m.detail and true or false)
    V.detail = m.detail
    if m.detail then drawDetail(m.detail) end
end

local function build(pane)
    local T, P = ns.Theme, ns.Panels
    local left = _G.CreateFrame("Frame", nil, pane)
    left:SetPoint("TOPLEFT", 0, 0); left:SetPoint("BOTTOMLEFT", 0, 0); left:SetWidth(266)
    V.list = P.NewList(left, "TorporSimCharCards", 8, CARD_H, function(parent) return makeCard(parent) end,
        function(c, i) bindCard(c, V.cards[i]) end, 0, 0, 240).fill(22, 0)
    local ok, sf = pcall(_G.CreateFrame, "ScrollFrame", "TorporSimCharDetail", pane, "UIPanelScrollFrameTemplate")
    if not ok or not sf then sf = _G.CreateFrame("ScrollFrame", "TorporSimCharDetail", pane) end
    sf:SetPoint("TOPLEFT", 276, 0); sf:SetPoint("BOTTOMRIGHT", -24, 0)
    local body = _G.CreateFrame("Frame", nil, sf); body:SetSize(500, 800); sf:SetScrollChild(body)
    V.scroll, V.body = sf, body
    V.empty = T.Text(pane, L["No characters yet: export one with /tsim and it shows up here."], T.C.muted, true); V.empty:SetPoint("TOPLEFT", 280, -8)
    local W = { secs = {}, profs = {}, rhead = {}, rrows = {}, cells = {} }
    V.W = W
    -- header card
    local hd = T.Panel(body, T.C.panel, T.C.border); hd:SetHeight(118)
    hd.port = hd:CreateTexture(nil, "ARTWORK"); hd.port:SetSize(52, 52); hd.port:SetPoint("TOPLEFT", 10, -10)
    hd.name = T.Heading(hd, "", 16); hd.name:SetPoint("TOPLEFT", 72, -10)
    hd.gold = T.Text(hd, "", T.C.gold, true); hd.gold:SetPoint("TOPRIGHT", -10, -12); hd.gold:SetJustifyH("RIGHT")
    hd.line = T.Text(hd, "", T.C.text, true); hd.line:SetPoint("TOPLEFT", 72, -32)
    -- one line, ends before the frame edge (owner 2026-12-11: "Online now · zone · 87% rested" wrapped onto the XP bar)
    hd.where = T.Text(hd, "", T.C.muted); hd.where:SetPoint("TOPLEFT", 72, -50); hd.where:SetPoint("RIGHT", hd, "RIGHT", -10, 0); hd.where:SetWordWrap(false); hd.where:SetJustifyH("LEFT")
    hd.xp = T.Bar(hd, 200, 12); hd.xp:SetPoint("TOPLEFT", 72, -70); hd.xp:SetPoint("RIGHT", hd, "RIGHT", -10, 0)
    hd.xpT = T.Text(hd.xp, "", T.C.white); hd.xpT:SetPoint("CENTER")
    hd.last = T.Text(hd, "", T.C.muted); hd.last:SetPoint("BOTTOMLEFT", 72, 10)
    hd.export = T.Button(hd, "", 84, function()
        local D = V.detail
        if not D then return end
        if D.mine then
            local U = ns.UI
            if U and U.Show and U.ExportString then U.Show(U.ExportString(), L["Export to wowsim.torpor.dk"]) end
        else
            C.Forget(V.st.sel); V.st.sel = nil
            if ns.UI and ns.UI.updateCounts then ns.UI.updateCounts() end
            C.TabRefresh()
        end
    end, false, 18)
    hd.export:SetPoint("BOTTOMRIGHT", -10, 8)
    hd.export.tip = L["Export this character and copy the string to wowsim.torpor.dk (or forget an alt)"]
    W.head = hd
    -- gear doll
    -- gear doll: slot columns left and right, your 3D model between them (drag turns it, the wheel zooms), weapons centred below;
    -- an alt gets its class portrait there
    local S, STEP, DW = C.DOLL_SLOT, C.DOLL_SLOT + 4, C.DOLL_W
    local g = _G.CreateFrame("Frame", nil, body); g:SetSize(DW, C.DOLL_H)
    g.slots = {}
    local function slot(inv, x, yy)
        local b = T.Icon(g, S); b:SetPoint("TOPLEFT", x, yy)
        b.il = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall"); b.il:SetPoint("BOTTOMRIGHT", -1, 1)
        if b.EnableMouse then b:EnableMouse(true) end
        b.inv = inv
        b:SetScript("OnEnter", function(self)
            if self.id then return itemTip(self) end
            local G = _G.GameTooltip
            if G then G:SetOwner(self, "ANCHOR_RIGHT"); G:AddLine(L[C.EMPTY_SLOT[self.inv] or ""] .. " " .. L["(empty)"], 1, 1, 1); G:Show() end
        end)
        b:SetScript("OnLeave", hideTip)
        g.slots[inv] = b
    end
    for i, inv in ipairs(C.DOLL_L) do slot(inv, 0, -(i - 1) * STEP) end
    for i, inv in ipairs(C.DOLL_R) do slot(inv, DW - S, -(i - 1) * STEP) end
    local bw = #C.DOLL_B * STEP - 4
    for i, inv in ipairs(C.DOLL_B) do slot(inv, math.floor((DW - bw) / 2) + (i - 1) * STEP, -8 * STEP) end
    local gapW, gapH = DW - 2 * (S + 6), 8 * STEP - 4
    V.model = ns.ArmoryView.Model(g, gapW, gapH)
    if V.model then V.model:SetPoint("TOPLEFT", S + 6, 0); ns.ArmoryView.ModelControls(V.model) end
    g.port = g:CreateTexture(nil, "ARTWORK"); g.port:SetSize(math.min(gapW, 150), math.min(gapW, 150)); g.port:SetPoint("TOP", 0, -math.floor((gapH - math.min(gapW, 150)) / 2))
    W.doll = g
    local function none(t) local f = T.Text(body, t, T.C.muted); f:Hide(); return f end
    W.none1, W.none2 = none(L["Not seen yet: log in on this character once"]), none(L["Not seen yet: log in on this character once"])
    W.none3, W.none4 = none(L["Not seen yet: log in on this character once"]), none(L["Open the bank once on this character"])
    C.TabRefresh()
end

---------------------------------------------------------------- events
if _G.CreateFrame then
    local f, due, bank = _G.CreateFrame("Frame"), false, false
    for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_LEVEL_UP", "PLAYER_EQUIPMENT_CHANGED", "CHARACTER_POINTS_CHANGED", "PLAYER_LOGOUT",
        "PLAYER_REGEN_ENABLED", "PLAYER_MONEY", "BAG_UPDATE_DELAYED", "ZONE_CHANGED_NEW_AREA", "UPDATE_FACTION", "BANKFRAME_OPENED",
        "BANKFRAME_CLOSED" }) do pcall(f.RegisterEvent, f, e) end
    f:SetScript("OnEvent", Guard("Chars.OnEvent", function(_, e)
        if e == "PLAYER_LOGOUT" then return C.Cache() end
        if e == "BANKFRAME_OPENED" then bank = true; C.SnapBank(); return end
        if e == "BANKFRAME_CLOSED" then bank = false; return end
        if e == "BAG_UPDATE_DELAYED" and bank then C.SnapBank() end -- items moved in or out of the bank
        if e == "PLAYER_REGEN_ENABLED" then if nudgeDue then C.Nudge() end; return end
        local T2 = _G.C_Timer
        if not (T2 and T2.After) then C.Save(); return C.Nudge() end
        if due then return end
        due = true
        T2.After(3, Guard("Chars.Save", function() due = false; C.Save(); C.Nudge() end))
    end))
end
local U = ns.UI
if U and U.AddTab and ns.Panels and ns.Panels.NewList then
    U.AddTab("chars", L["Characters"], build, C.TabRefresh, function() return #C.Rows() end)
end
