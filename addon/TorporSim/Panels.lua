-- TorporSim: "Gear" and "Drop list" tabs for the main window (spec 2.1, 2.2). Registered through UI.AddTab.
-- No OnUpdate, no protected calls, no Blizzard-frame SetScript. Lists are FauxScrollFrame row pools.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local P = {}
ns.Panels = P

local ROWH = 36
local QMARK = "Interface\\Icons\\INV_Misc_QuestionMark"
local GREEN, GOLD, GREY, WHITE = { 0.2, 1, 0.2 }, { 1, 0.82, 0 }, { 0.6, 0.6, 0.6 }, { 1, 1, 1 }
local BADGE = { green = { 0, 1, 0 }, yellow = { 1, 0.82, 0 }, red = { 1, 0.1, 0.1 } }

-- Wowhead zone id -> instance map id (GetInstanceInfo 8th return). Plan zone ids never equal map ids.
local MAP = { [2437] = 389, [718] = 43, [1581] = 36, [209] = 33, [719] = 48, [717] = 34, [721] = 90, [491] = 47,
    [796] = 189, [722] = 129, [1337] = 70, [1176] = 209, [2100] = 349, [1417] = 109, [1584] = 230, [1583] = 229,
    [2057] = 289, [2017] = 329, [2557] = 429, [2677] = 469, [2717] = 409, [2159] = 249, [1977] = 309,
    [3429] = 509, [3428] = 531, [3456] = 533 }
P.MapIds = MAP

local function plan() return _G.TorporSimDB and _G.TorporSimDB.plan end
local function ui() local d = _G.TorporSimDB; return d and type(d.ui) == "table" and d.ui or {} end
local function uiw()
    _G.TorporSimDB = _G.TorporSimDB or {}
    local d = _G.TorporSimDB
    if type(d.ui) ~= "table" then d.ui = {} end
    if type(d.ui.expanded) ~= "table" then d.ui.expanded = {} end
    return d.ui
end
local function nm(kind, id)
    local p = plan()
    return (ns.Names and ns.Names[kind] and ns.Names[kind][id]) or (p and p.names and p.names[kind] and p.names[kind][id]) or (kind .. " " .. id)
end
local function num(x) return string.format("%.1f", x) end
local function snum(x) return string.format("%+.1f", x) end
local function UIobj() return ns.UI or (_G.TorporSim and _G.TorporSim.UI) end

---------------------------------------------------------------- pure helpers
-- Dungeon order: plan.runs first, then zones that only appear in drops.
function P.ZoneOrder(p)
    local out, seen = {}, {}
    if type(p) ~= "table" then return out end
    for _, r in ipairs(p.runs or {}) do
        if r[1] and not seen[r[1]] then seen[r[1]] = true; out[#out + 1] = r[1] end
    end
    for _, d in ipairs(p.drops or {}) do
        if d[2] and not seen[d[2]] then seen[d[2]] = true; out[#out + 1] = d[2] end
    end
    return out
end

-- rows = ns.SlotRows(); opts = {onlyUpgrades, hideOwned, query, nameOf(id)}. Returns shallow row copies whose
-- `top` is filtered (`allTop` keeps the original). With a query, rows without a match are dropped.
function P.FilterRows(rows, o)
    o = o or {}
    local q = (o.query or ""):lower()
    local out = {}
    for _, r in ipairs(rows or {}) do
        local eqRank
        for _, e in ipairs(r.top or {}) do
            if e.owned == "equipped" and (not eqRank or e.rank > eqRank) then eqRank = e.rank end -- weaker of a pair
        end
        local keep = {}
        for _, e in ipairs(r.top or {}) do
            local ok = true
            if o.onlyUpgrades and eqRank and e.rank >= eqRank then ok = false end
            if ok and o.hideOwned and e.owned then ok = false end
            if ok and q ~= "" then
                local n = (o.nameOf and o.nameOf(e.id)) or ""
                ok = n:lower():find(q, 1, true) or (e.src or ""):lower():find(q, 1, true)
            end
            if ok then keep[#keep + 1] = e end
        end
        if q == "" or #keep > 0 then
            local c = {}
            for k, v in pairs(r) do c[k] = v end
            c.top, c.allTop = keep, r.top or {}
            out[#out + 1] = c
        end
    end
    return out
end

-- one header row per slot, plus one sub-row per entry when expanded (all rows the same height)
function P.Flatten(rows, expanded)
    local out = {}
    for _, r in ipairs(rows or {}) do
        out[#out + 1] = { kind = "slot", row = r }
        if expanded and expanded[tostring(r.slot)] then
            if #r.top == 0 then out[#out + 1] = { kind = "none", row = r } end
            for i, e in ipairs(r.top) do
                if i > 15 then break end
                out[#out + 1] = { kind = "entry", row = r, entry = e }
            end
        end
    end
    return out
end

-- "TorporSim wants: [link] [link]", never longer than 255 chars
function P.WishText(links)
    local s = L["TorporSim wants:"]
    for _, l in ipairs(links or {}) do
        if #s + 1 + #l > 255 then break end
        s = s .. " " .. l
    end
    return s
end

-- plan zone id of the dungeon the player is in, or nil. Match on instance map id, name only for unknown ids.
function P.CurrentZone(p)
    if not _G.GetInstanceInfo or type(p) ~= "table" then return nil end
    local ok, name, itype, _, _, _, _, _, mapId = pcall(_G.GetInstanceInfo)
    if not ok then return nil end
    local order = P.ZoneOrder(p)
    if mapId then for _, z in ipairs(order) do if MAP[z] == mapId then return z end end end
    if name and itype and itype ~= "none" then
        for _, z in ipairs(order) do if not MAP[z] and nm("zone", z) == name then return z end end
    end
end

---------------------------------------------------------------- item info (lazy, event-driven)
local ev, pending, tries = nil, {}, {}
local rendering = false
local renderVisible

local function request(id)
    if pending[id] or (tries[id] or 0) >= 3 then return end -- an id that never loads stops being requested
    tries[id] = (tries[id] or 0) + 1
    pending[id] = true
    local I = _G.Item
    if I and I.CreateFromItemID then
        local ok, it = pcall(I.CreateFromItemID, I, id)
        if ok and it and it.ContinueOnItemLoad
            and pcall(it.ContinueOnItemLoad, it, function() pending[id] = nil; if not rendering then renderVisible() end end) then
            return
        end
    end
    if ev then ev:RegisterEvent("GET_ITEM_INFO_RECEIVED") end
end

-- name, link, icon, quality; name is nil while the item is uncached
local function getItem(id)
    local name, link, q, icon
    local f = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    if f then
        local ok, n, l, qq = pcall(f, id)
        if ok then name, link, q = n, l, qq end
    end
    local fi = (_G.C_Item and _G.C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
    if fi then
        local ok, _, _, _, _, ic = pcall(fi, id)
        if ok then icon = ic end
    end
    if not name then request(id) end
    return name, link, icon, q
end
P.GetItem = getItem

local function qcolor(q)
    if q and _G.GetItemQualityColor then
        local ok, r, g, b = pcall(_G.GetItemQualityColor, q)
        if ok and r then return r, g, b end
    end
    return 1, 1, 1
end

---------------------------------------------------------------- shared row (also used by Overlay's side panel)
local function fs(parent, font) return parent:CreateFontString(nil, "OVERLAY", font) end

local function setItem(icon, name, id, text, star, grey)
    if id then
        local n, _, ic, q = getItem(id)
        icon:SetTexture(ic or QMARK); icon:Show()
        name:SetText((star and "|cffffd100*|r " or "") .. (n or L["Loading…"]))
        local r, g, b = qcolor(q)
        if grey then r, g, b = 0.5, 0.5, 0.5 end
        name:SetTextColor(r, g, b)
    else
        icon:Hide(); name:SetText(text or ""); name:SetTextColor(0.6, 0.6, 0.6)
    end
end

-- d = {tag, tagColor, left = itemId, leftText, leftStar, right = itemId, rightStar, gain, gainColor, sub, grey,
--      status = "equipped"|"bags", header, headerColor, onClick}
local function setRow(b, d)
    b.d = d
    local grey = d.grey
    b.name1:ClearAllPoints()
    if d.header then
        b.tag:SetText(""); b.icon1:Hide(); b.icon2:Hide(); b.arrow:Hide(); b.name2:SetText(""); b.status:Hide()
        b.name1:SetPoint("TOPLEFT", b, "TOPLEFT", 8, -6); b.name1:SetWidth(b.soloW + 100)
        b.name1:SetText(d.header)
        local c = d.headerColor or GOLD
        b.name1:SetTextColor(c[1], c[2], c[3])
        b.sub:SetText(d.sub or ""); b.gain:SetText("")
        return
    end
    local c = d.tagColor or GREY
    b.tag:SetText(d.tag or ""); b.tag:SetTextColor(c[1], c[2], c[3])
    b.name1:SetPoint("LEFT", b.icon1, "RIGHT", 3, 0)
    b.name1:SetWidth(d.right and 165 or b.soloW)
    setItem(b.icon1, b.name1, d.left, d.leftText, d.leftStar, grey)
    if d.right then
        b.arrow:Show(); b.arrow:SetText("->")
        b.icon2:Show()
        setItem(b.icon2, b.name2, d.right, nil, d.rightStar, grey)
    else
        b.arrow:Hide(); b.icon2:Hide(); b.name2:SetText("")
    end
    b.gain:SetWidth(d.right and 130 or 80)
    b.gain:SetText(d.gain or "")
    local gc = d.gainColor or WHITE
    b.gain:SetTextColor(gc[1], gc[2], gc[3])
    b.sub:SetText(d.sub or "")
    if d.status == "equipped" then b.status:SetTexture("Interface\\RAIDFRAME\\ReadyCheck-Ready"); b.status:Show()
    elseif d.status == "bags" then b.status:SetTexture("Interface\\Buttons\\Button-Backpack-Up"); b.status:Show()
    else b.status:Hide() end
end

-- soloW: width of the item name when the row has no suggestion (default fits a 552 px row)
function P.Row(parent, soloW)
    local b = CreateFrame("Button", nil, parent)
    b:SetHeight(ROWH)
    b.soloW = soloW or 250
    b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    b.tag = fs(b, "GameFontNormalSmall"); b.tag:SetPoint("TOPLEFT", 4, -4); b.tag:SetWidth(62); b.tag:SetJustifyH("LEFT")
    b.icon1 = b:CreateTexture(nil, "ARTWORK"); b.icon1:SetSize(16, 16); b.icon1:SetPoint("TOPLEFT", 68, -3)
    b.name1 = fs(b, "GameFontHighlightSmall"); b.name1:SetJustifyH("LEFT"); b.name1:SetWordWrap(false)
    b.arrow = fs(b, "GameFontNormalSmall"); b.arrow:SetPoint("LEFT", b.icon1, "LEFT", 192, 0)
    b.icon2 = b:CreateTexture(nil, "ARTWORK"); b.icon2:SetSize(16, 16); b.icon2:SetPoint("LEFT", b.icon1, "LEFT", 212, 0)
    b.name2 = fs(b, "GameFontHighlightSmall"); b.name2:SetPoint("LEFT", b.icon2, "RIGHT", 3, 0)
    b.name2:SetWidth(120); b.name2:SetJustifyH("LEFT"); b.name2:SetWordWrap(false)
    b.gain = fs(b, "GameFontNormalSmall"); b.gain:SetPoint("TOPRIGHT", -4, -5); b.gain:SetJustifyH("RIGHT")
    b.sub = fs(b, "GameFontDisableSmall"); b.sub:SetPoint("BOTTOMLEFT", 68, 3); b.sub:SetPoint("BOTTOMRIGHT", -24, 3)
    b.sub:SetJustifyH("LEFT"); b.sub:SetWordWrap(false)
    b.status = b:CreateTexture(nil, "ARTWORK"); b.status:SetSize(14, 14); b.status:SetPoint("BOTTOMRIGHT", -4, 3)
    b.Set = setRow
    b:SetScript("OnEnter", function(self)
        local d = self.d
        local id = d and (d.right or d.left)
        if id and _G.GameTooltip then
            _G.GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); _G.GameTooltip:SetHyperlink("item:" .. id); _G.GameTooltip:Show()
        end
    end)
    b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    b:SetScript("OnClick", function(self)
        local d = self.d
        if not d then return end
        local id = d.right or d.left
        if id and _G.HandleModifiedItemClick then
            local _, link = getItem(id)
            if link and _G.HandleModifiedItemClick(link) then return end
        end
        if d.onClick then d.onClick(self) end
    end)
    return b
end

---------------------------------------------------------------- scroll list (FauxScrollFrame + pooled rows)
local function newList(parent, name, nrows, rowH, makeRow, render, x, y, w)
    local sf = CreateFrame("ScrollFrame", name, parent, "FauxScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y); sf:SetSize(w, nrows * rowH)
    local list = { sf = sf, rows = {}, n = 0 }
    for i = 1, nrows do
        local r = makeRow(parent)
        r:SetPoint("TOPLEFT", sf, "TOPLEFT", 0, -(i - 1) * rowH)
        r:SetPoint("TOPRIGHT", sf, "TOPRIGHT", 0, -(i - 1) * rowH)
        list.rows[i] = r
    end
    function list.update(n)
        list.n = n or list.n
        if _G.FauxScrollFrame_Update then _G.FauxScrollFrame_Update(sf, list.n, nrows, rowH) end
        local off = _G.FauxScrollFrame_GetOffset and _G.FauxScrollFrame_GetOffset(sf) or 0
        for i, r in ipairs(list.rows) do
            local idx = off + i
            if idx <= list.n then render(r, idx); r:Show() else r:Hide() end
        end
    end
    function list.scrollTo(off)
        if _G.FauxScrollFrame_SetOffset then _G.FauxScrollFrame_SetOffset(sf, off) end
        local sb = sf.ScrollBar or (name and _G[name .. "ScrollBar"])
        if type(sb) == "table" and sb.SetValue then sb:SetValue(off * rowH) end
        list.update()
    end
    function list.show(on)
        if on then sf:Show() else sf:Hide() end
        for _, r in ipairs(list.rows) do if not on then r:Hide() end end
    end
    sf:SetScript("OnVerticalScroll", function(self, offset)
        if _G.FauxScrollFrame_OnVerticalScroll then _G.FauxScrollFrame_OnVerticalScroll(self, offset, rowH, function() list.update() end) end
    end)
    return list
end
P.NewList = newList

local function checkbox(parent, label, x, y, onClick)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetSize(24, 24); cb:SetPoint("TOPLEFT", x, y)
    local t = fs(parent, "GameFontHighlightSmall")
    t:SetPoint("LEFT", cb, "RIGHT", 2, 0); t:SetText(label)
    cb:SetScript("OnClick", function(self) onClick(self:GetChecked() and true or false) end)
    return cb
end

local function button(parent, label, w, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(w, 22); b:SetText(label)
    b:SetScript("OnClick", onClick)
    return b
end

local function noPlanText(parent)
    local t = fs(parent, "GameFontNormal")
    t:SetPoint("TOPLEFT", 8, -40); t:SetWidth(540); t:SetJustifyH("LEFT")
    t:SetText(L["No plan yet. Export with /tsim, paste the string on wowsim.torpor.dk, then import the plan string (TSIM-PLAN1) under Import/Export. Gear for your level: the Upgrades tab."])
    local b = button(parent, L["Import/Export"], 130, function() local U = UIobj(); if U and U.Open then U.Open("io") end end)
    b:SetPoint("TOPLEFT", 8, -110)
    return t, b
end

---------------------------------------------------------------- Gear tab
local G = { query = "", flat = {} }

local function itemName(id) return (getItem(id)) end

local function slotData(r)
    local top = r.allTop or r.top or {}
    local set = plan() and plan().set or {}
    local sk = tostring(r.slot)
    local d = { tag = r.slotName, tagColor = BADGE[r.badge] or GREY, left = r.equippedId, leftText = "-",
        leftStar = r.equippedId and set[sk] == r.equippedId or nil }
    d.onClick = function()
        local e = uiw().expanded
        e[sk] = (not e[sk]) or nil
        P.GearRefresh()
    end
    if #top == 0 then
        d.sub = L["No suggestions for this slot"]; d.grey = true
    elseif r.bestUnownedId and (r.gain == nil or r.gain > 0) then
        local ent
        for _, e in ipairs(top) do if e.id == r.bestUnownedId then ent = e end end
        d.right, d.rightStar = r.bestUnownedId, set[sk] == r.bestUnownedId or nil
        d.sub = ent and ent.src
        if r.gain then d.gain, d.gainColor = snum(r.gain) .. " EP", GREEN
        elseif ent then d.gain = num(ent.ep) .. " EP " .. L["(not in top list)"] end
    else
        d.gain, d.gainColor = L["Best"], GOLD
    end
    return d
end

local function entryData(r, e)
    local set = plan() and plan().set or {}
    local eqEp
    for _, t in ipairs(r.allTop or r.top) do
        if t.owned == "equipped" and (not eqEp or t.ep < eqEp) then eqEp = t.ep end
    end
    local d = { tag = "#" .. e.rank, tagColor = e.rank == 1 and GOLD or GREY, left = e.id, sub = e.src or "",
        leftStar = set[tostring(r.slot)] == e.id or nil, grey = e.owned ~= nil, status = e.owned }
    if eqEp then
        local g = e.ep - eqEp
        d.gain, d.gainColor = snum(g) .. " EP", g > 0 and GREEN or GREY
    else d.gain = num(e.ep) .. " EP" end
    return d
end

local function renderGearRow(b, i)
    local it = G.flat[i]
    if it.kind == "slot" then b:Set(slotData(it.row))
    elseif it.kind == "entry" then b:Set(entryData(it.row, it.entry))
    else b:Set({ tag = "", left = nil, leftText = L["No suggestions for this slot"], grey = true }) end
end

local function gearRender()
    if not G.body then return end
    local p = plan()
    if not (p and type(p.top) == "table" and next(p.top)) then
        G.body:Hide(); G.empty:Show(); G.emptyBtn:Show(); return
    end
    G.empty:Hide(); G.emptyBtn:Hide(); G.body:Show()
    rendering = true
    G.list.update(#G.flat)
    rendering = false
end

function P.GearRefresh()
    if not G.body then return end
    local u = ui()
    local rows = ns.SlotRows and ns.SlotRows() or {}
    local f = P.FilterRows(rows, { onlyUpgrades = u.onlyUpgrades ~= false, hideOwned = u.hideOwned, query = G.query, nameOf = itemName })
    G.flat = P.Flatten(f, u.expanded)
    G.cbUp:SetChecked(u.onlyUpgrades ~= false); G.cbHide:SetChecked(u.hideOwned and true or false)
    gearRender()
end

local function buildGear(pane)
    G.pane = pane
    G.empty, G.emptyBtn = noPlanText(pane)
    local body = CreateFrame("Frame", nil, pane)
    body:SetPoint("TOPLEFT"); body:SetPoint("BOTTOMRIGHT")
    G.body = body
    G.cbUp = checkbox(body, L["Only upgrades"], 0, -2, function(v) uiw().onlyUpgrades = v; G.list.scrollTo(0); P.GearRefresh() end)
    G.cbHide = checkbox(body, L["Hide owned"], 170, -2, function(v) uiw().hideOwned = v; G.list.scrollTo(0); P.GearRefresh() end)
    local ok, sb = pcall(CreateFrame, "EditBox", nil, body, "SearchBoxTemplate")
    if not ok then sb = CreateFrame("EditBox", nil, body, "InputBoxTemplate") end
    sb:SetSize(170, 20); sb:SetPoint("TOPRIGHT", -26, -4); sb:SetAutoFocus(false)
    sb:HookScript("OnTextChanged", function(self) -- hook: SearchBoxTemplate has its own handler (placeholder, clear button)
        G.query = self:GetText() or ""
        G.list.scrollTo(0); P.GearRefresh()
    end)
    sb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    G.search = sb
    G.list = newList(body, "TorporSimGearScroll", 8, ROWH, function(p) return P.Row(p) end, renderGearRow, 0, -32, 552)
end

-- open a slot expanded and scrolled into view (Overlay side-panel click)
function P.Focus(slot)
    if not slot then return end
    uiw().expanded[tostring(slot)] = true
    if not G.list then return end
    P.GearRefresh()
    for i, it in ipairs(G.flat) do
        if it.kind == "slot" and it.row.slot == slot then G.list.scrollTo(i - 1); return end
    end
end

---------------------------------------------------------------- Drop list tab
local D = { flat = {}, zones = {}, left = {} }

-- zones in display order with progress counts; items keep plan order, owned ones sort last
local function dropModel()
    local p = plan()
    local own = ns.OwnedItems and ns.OwnedItems() or {}
    local zones = {}
    if not p then return zones end
    local ix = ns.Index and ns.Index() or { zones = {} }
    local by = {}
    for _, z in ipairs(ix.zones or {}) do by[z.zone] = z end
    for n, zid in ipairs(P.ZoneOrder(p)) do
        local src = by[zid]
        local zone = { id = zid, n = n, name = src and src.name or nm("zone", zid), bosses = {}, total = 0, have = 0 }
        local zseen = {}
        for _, b in ipairs(src and src.bosses or {}) do
            local boss = { key = zid .. ":" .. b.npc, name = b.name, items = {}, total = 0, have = 0 }
            local bseen, rest = {}, {}
            for _, d in ipairs(b.items) do
                if not bseen[d[1]] then
                    bseen[d[1]] = true
                    local it = { id = d[1], d = d, owned = own[d[1]] and true or false }
                    boss.total = boss.total + 1
                    if it.owned then boss.have = boss.have + 1; rest[#rest + 1] = it else boss.items[#boss.items + 1] = it end
                    if not zseen[d[1]] then
                        zseen[d[1]] = true; zone.total = zone.total + 1
                        if it.owned then zone.have = zone.have + 1 end
                    end
                end
            end
            for _, it in ipairs(rest) do boss.items[#boss.items + 1] = it end
            zone.bosses[#zone.bosses + 1] = boss
        end
        zones[#zones + 1] = zone
    end
    return zones
end

local function dropSub(it)
    local d = it.d
    local slot
    local l = ns.Wanted and ns.Wanted(it.id)
    if l and ns.SlotName then slot = ns.SlotName(l.slot) end
    local s
    if d[5] then s = string.format(L["token %s from %s"], nm("token", d[5]), nm("npc", d[3]))
    elseif d[4] and d[4] >= 0 then s = num(d[4] / 10) .. "%" end
    if slot and s then return slot .. " · " .. s end
    return slot or s or ""
end

local function dropItemData(it)
    local w = ns.Wanted and ns.Wanted(it.id)
    local d = { tag = w and ("#" .. w.rank) or "-", tagColor = (w and w.rank == 1) and GOLD or GREY, left = it.id,
        sub = dropSub(it), grey = it.owned, status = it.owned and "equipped" or nil }
    local g = ns.Delta and ns.Delta(it.id)
    if g then d.gain, d.gainColor = snum(g) .. " EP", g > 0 and GREEN or GREY
    elseif w then d.gain = num(w.ep) .. " EP" end
    return d
end

local function dropRebuild()
    local u = ui()
    D.zones = dropModel()
    local sel
    for _, z in ipairs(D.zones) do if z.id == D.selZone then sel = z end end
    if not sel then D.selZone = nil end
    D.left = { { label = L["All"], zone = nil } }
    local tot, have = 0, 0
    for _, z in ipairs(D.zones) do
        tot, have = tot + z.total, have + z.have
        D.left[#D.left + 1] = { label = string.format("%d. %s  %d/%d", z.n, z.name, z.have, z.total), zone = z.id }
    end
    D.left[1].label = L["All"] .. string.format("  %d/%d", have, tot)
    local flat = {}
    D.firstBoss = nil
    local bossShown = false
    for _, z in ipairs(D.zones) do
        if not D.selZone or D.selZone == z.id then
            if not D.selZone then flat[#flat + 1] = { kind = "zone", zone = z } end
            for _, b in ipairs(z.bosses) do
                local items = {}
                for _, it in ipairs(b.items) do if not (u.hideOwned and it.owned) then items[#items + 1] = it end end
                if #items > 0 then
                    D.firstBoss = D.firstBoss or b
                    if D.selBoss == b.key then bossShown = true end
                    flat[#flat + 1] = { kind = "boss", boss = b }
                    for _, it in ipairs(items) do flat[#flat + 1] = { kind = "item", item = it, boss = b } end
                end
            end
        end
    end
    if not bossShown then D.selBoss = nil end
    D.flat = flat
end

local function renderDropRow(b, i)
    local it = D.flat[i]
    if it.kind == "zone" then
        b:Set({ header = string.format("%d. %s  %d/%d", it.zone.n, it.zone.name, it.zone.have, it.zone.total), headerColor = WHITE })
    elseif it.kind == "boss" then
        local bo = it.boss
        local sel = (D.selBoss or (D.firstBoss and D.firstBoss.key)) == bo.key
        b:Set({ header = string.format("%s – %d/%d", bo.name, bo.have, bo.total), headerColor = sel and GOLD or { 0.6, 0.8, 1 },
            onClick = function() D.selBoss = bo.key; P.DropRender() end })
    else
        b:Set(dropItemData(it.item))
    end
end

local function renderZoneBtn(b, i)
    local e = D.left[i]
    b.text:SetText(e.label)
    local sel = e.zone == D.selZone
    b.text:SetTextColor(sel and 1 or 0.9, sel and 0.82 or 0.9, sel and 0 or 0.9)
    b.zone = e.zone
end

function P.DropRender()
    if not D.body then return end
    local p = plan()
    if not p then D.body:Hide(); D.empty:Show(); D.emptyBtn:Show(); return end
    D.empty:Hide(); D.emptyBtn:Hide(); D.body:Show()
    rendering = true
    D.zoneList.update(#D.left)
    D.list.update(#D.flat)
    rendering = false
    if #D.flat == 0 then D.none:Show() else D.none:Hide() end
    D.cbHide:SetChecked(ui().hideOwned and true or false)
end

function P.DropRefresh()
    if not D.body then return end
    if not D.selZone and D.autoZone then D.selZone = D.autoZone end
    dropRebuild()
    P.DropRender()
end

-- links for the selected boss' unowned items (selected header, else the first boss shown)
local function wishLinks()
    local key = D.selBoss or (D.firstBoss and D.firstBoss.key)
    local out = {}
    for _, z in ipairs(D.zones) do
        for _, b in ipairs(z.bosses) do
            if b.key == key then
                for _, it in ipairs(b.items) do
                    if not it.owned then
                        local n, link = getItem(it.id)
                        out[#out + 1] = link or ("[" .. (n or ("item:" .. it.id)) .. "]")
                    end
                end
            end
        end
    end
    return out
end

local function buildDrop(pane)
    D.pane = pane
    D.empty, D.emptyBtn = noPlanText(pane)
    local body = CreateFrame("Frame", nil, pane)
    body:SetPoint("TOPLEFT"); body:SetPoint("BOTTOMRIGHT")
    D.body = body
    D.zoneList = newList(body, "TorporSimDropZoneScroll", 14, 20, function(p)
        local b = CreateFrame("Button", nil, p)
        b:SetHeight(20)
        b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
        b.text = fs(b, "GameFontNormalSmall"); b.text:SetPoint("LEFT", 4, 0); b.text:SetWidth(150)
        b.text:SetJustifyH("LEFT"); b.text:SetWordWrap(false)
        b:SetScript("OnClick", function(self) D.selZone = self.zone; D.selBoss = nil; D.list.scrollTo(0); P.DropRefresh() end)
        return b
    end, renderZoneBtn, 0, 0, 156)
    D.list = newList(body, "TorporSimDropScroll", 8, ROWH, function(p) return P.Row(p, 140) end, renderDropRow, 190, 0, 362)
    D.none = fs(body, "GameFontNormal"); D.none:SetPoint("TOPLEFT", 200, -20); D.none:SetText(L["No drops in the plan"])
    D.cbHide = checkbox(body, L["Hide owned"], 0, -300, function(v) uiw().hideOwned = v; D.list.scrollTo(0); P.DropRefresh() end)
    local share = button(body, L["Share wishes"], 100, function()
        if _G.ChatFrame_OpenChat then _G.ChatFrame_OpenChat(P.WishText(wishLinks())) end
    end)
    share:SetPoint("TOPLEFT", 190, -300)
    local copy = button(body, L["Copy as text"], 140, function()
        local U = UIobj()
        if U and U.Show and ns.ListText then U.Show(ns.ListText()) end
    end)
    copy:SetPoint("LEFT", share, "RIGHT", 6, 0)
end

---------------------------------------------------------------- refresh plumbing + events
renderVisible = function()
    if G.pane and G.pane:IsShown() then gearRender() end
    if D.pane and D.pane:IsShown() then P.DropRender() end
end
P.RenderVisible = renderVisible

local function onEvent(_, event, arg1)
    if event == "GET_ITEM_INFO_RECEIVED" then
        if arg1 then pending[arg1] = nil end
        if not ((G.pane and G.pane:IsShown()) or (D.pane and D.pane:IsShown())) then
            pending = {} -- window closed: stop listening, a later render requests again
        end
        if next(pending) == nil and ev then ev:UnregisterEvent("GET_ITEM_INFO_RECEIVED") end
        renderVisible()
    else
        local z = P.CurrentZone(plan())
        if z ~= D.autoZone then
            D.autoZone = z
            if z then D.selZone, D.selBoss = z, nil end
            if D.pane and D.pane:IsShown() then P.DropRefresh() end
        end
    end
end

if _G.CreateFrame then
    ev = _G.CreateFrame("Frame")
    ev:RegisterEvent("PLAYER_ENTERING_WORLD"); ev:RegisterEvent("ZONE_CHANGED_NEW_AREA")
    ev:SetScript("OnEvent", (ns.Guard or function(_, f) return f end)("Panels.OnEvent", onEvent))
end

local U = UIobj()
if U and U.AddTab then
    U.AddTab("gear", L["Sim plan"], buildGear, P.GearRefresh)
    U.AddTab("liste", L["Drop list"], buildDrop, P.DropRefresh)
end
