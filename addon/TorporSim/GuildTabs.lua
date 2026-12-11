-- TorporSim: the six guild pages of the main window (Dungeons, Talents, Levelling, Challenges, Achievements, Calendar). All drawing; the
-- numbers come from GuildData.lua (GD.Model). One shared page shape: head line, up to two buttons, a scroll list of T.Row rows. Without
-- TorporSim_Guild a page shows GD.INSTALL and nothing else. Pages are built on first show; refresh is event-driven (no OnUpdate).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local GT = {}
ns.GuildTabs = GT
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })

local PAGES = {
    { "gdungeons", "Dungeons", "dungeons" }, { "gtalents", "Talents (guild)", "talents" }, { "glevel", "Levelling route", "level" },
    { "gchallenges", "Challenges", "challenges" }, { "gachievements", "Achievements", "achievements" }, { "gcalendar", "Calendar", "calendar" },
}
GT.PAGES = PAGES
local ROWH = 24
local views = {}

local function itemInfo(id) -- name, quality, icon (cached by the client; nil until then)
    local f = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    local name, q, icon
    if type(f) == "function" then
        local ok, n, _, quality, _, _, _, _, _, _, tex = pcall(f, id)
        if ok then name, q, icon = n, quality, tex end
    end
    if not icon then
        local g = (_G.C_Item and _G.C_Item.GetItemIconByID) or _G.GetItemIcon
        if type(g) == "function" then local ok, tex = pcall(g, id); if ok then icon = tex end end
    end
    return name, q, icon
end

local function bind(row, d, i)
    local T = ns.Theme
    row.spec = d
    row.bg:SetShown(i % 2 == 0)
    if row.selbg then row.selbg:SetShown(d.selected and true or false) end
    local ind = (d.ind or 0) * 14
    row.icon:ClearAllPoints(); row.icon:SetPoint("LEFT", 8 + ind, 0)
    row.name:SetWidth(210 - ind)
    -- hover shows the full text of a row the columns cut short (a row's own tip wins)
    row.tip = d.tip or (((d.sub and d.sub ~= "") or #tostring(d.name) > 28) and { d.name, d.sub } or nil)
    if ns.RunCard and ns.RunCard.HideShelf then ns.RunCard.HideShelf(row) end
    if d.k == "shelf" and ns.RunCard and ns.RunCard.BindShelf and ns.RunCard.BindShelf(row, d) then -- trophy icons on a shelf (RunCard.lua); the plain row if that fails
        row.icon:Hide(); row.name:SetText(""); row.sub:SetText(""); row.val:SetText(""); row.tip = nil; return
    end
    if d.k == "sec" then -- a heading has no other columns: it takes the whole row
        row.icon:Hide(); row.sub:SetText(""); row.val:SetText("")
        row.name:SetWidth(math.max(210 - ind, (tonumber(row:GetWidth()) or 0) - 24 - ind))
        if not d.tip and #tostring(d.name) > 60 then row.tip = { d.name } end
        row.name:SetText(d.name); T.SetColor(row.name, T.C.gold); return
    end
    local c = T.C.text
    if d.k == "loot" and d.itemId then
        local name, q, tex = itemInfo(d.itemId)
        row.icon:Show(); row.icon:SetItem(tex, q)
        c = T.QualityColor(q or 1)
        row.name:SetText((d.star and "* " or "") .. (name or d.name))
        row.tip = nil -- hover shows the item itself (see makeRow)
        if _G.C_Item and _G.C_Item.RequestLoadItemDataByID and not name then pcall(_G.C_Item.RequestLoadItemDataByID, d.itemId) end
    else
        row.icon:Hide()
        if d.selected then c = T.C.gold elseif d.k == "inst" then c = d.hot and T.C.gold or T.C.text elseif d.band == "low" then c = T.C.red or T.C.gold elseif d.me then c = T.C.gold elseif d.done then c = T.C.green end
        local chip = "" -- calendar day rows: a small square in the event type's colour
        if d.kind then local k = GT.KindColor(d.kind); chip = string.format("|T%s:8:8:0:0:8:8:0:8:0:8:%d:%d:%d|t ", T.WHITE8, k[1] * 255, k[2] * 255, k[3] * 255) end
        row.name:SetText(chip .. (d.done and "+ " or "") .. d.name)
        if d.ind and d.ind > 0 and d.k ~= "loot" then row.name:ClearAllPoints(); row.name:SetPoint("LEFT", row, "LEFT", 8 + ind, 0) end
    end
    if d.k == "loot" then row.name:ClearAllPoints(); row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0) end
    T.SetColor(row.name, c)
    row.sub:SetText(d.sub or "")
    row.val:SetText(d.val or "")
end

---------------------------------------------------------------- achievements: card rows (title, subtitle, bordered list, footer)
-- the site's achievement icons are emoji the game cannot draw: one game icon per category instead
local ACH_ICON = { ["Levelling"] = "INV_Misc_Book_09", ["Road to 100%"] = "INV_Misc_Map_01", ["Statistics"] = "INV_Misc_Note_01",
    ["Dungeons"] = "INV_Misc_Key_03", ["Dungeons & Raids"] = "INV_Misc_Head_Dragon_01", ["Raids"] = "INV_Misc_Head_Dragon_01",
    ["PvP"] = "INV_BannerPVP_02", ["Meta"] = "INV_Crown_01", ["Reputation"] = "Spell_Holy_HolyBolt", ["Guild life"] = "INV_Misc_Rune_01",
    ["Account"] = "INV_Misc_GroupNeedMore" }
-- tier -> item quality of the icon edge (first-steps common ... legend legendary)
local ACH_Q = { ["first-steps"] = 1, quick = 2, normal = 3, sweat = 4, legend = 5 }
function GT.AchIcon(cat) return "Interface\\Icons\\" .. (ACH_ICON[cat] or "INV_Misc_QuestionMark") end
function GT.AchQuality(tier) return ACH_Q[tier] or 1 end
local function cardBase(p) -- bordered card: 56 px icon, state-coloured name, tag, 2-line description, tooltip
    local T = ns.Theme
    local c = T.Panel(p, { T.C.panel2[1], T.C.panel2[2], T.C.panel2[3], 0.85 }, T.C.border, "Button")
    local hl = T.Fill(c, { 1, 1, 1, 0.05 }, "HIGHLIGHT"); hl:SetAllPoints()
    c.icon = T.Icon(c, 56); c.icon:SetPoint("LEFT", 4, 0)
    c.tag = c:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); c.tag:SetPoint("TOPRIGHT", -8, -6); c.tag:SetJustifyH("RIGHT")
    c.name = c:CreateFontString(nil, "OVERLAY", "GameFontNormal"); c.name:SetJustifyH("LEFT"); c.name:SetWordWrap(false)
    c.name:SetPoint("TOPLEFT", c.icon, "TOPRIGHT", 10, -2); c.name:SetPoint("RIGHT", c.tag, "LEFT", -8, 0)
    c.desc = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); c.desc:SetJustifyH("LEFT"); c.desc:SetJustifyV("TOP"); c.desc:SetWordWrap(true)
    c.desc:SetPoint("TOPLEFT", c.name, "BOTTOMLEFT", 0, -4); c.desc:SetPoint("RIGHT", c, "RIGHT", -8, 0); c.desc:SetHeight(26)
    c.desc:SetTextColor(0.8, 0.8, 0.8)
    if c.desc.SetMaxLines then c.desc:SetMaxLines(2) end
    c:SetScript("OnEnter", function(self)
        local d = self.spec
        if not (d and d.tip and _G.GameTooltip) then return end
        _G.GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        for i, l in ipairs(d.tip) do if l and l ~= "" then if i == 1 then _G.GameTooltip:AddLine(l, 1, 1, 1, true) else _G.GameTooltip:AddLine(l, 0.6, 0.63, 0.68, true) end end end
        _G.GameTooltip:Show()
    end)
    c:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    return c
end
---------------------------------------------------------------- challenges + achievements: one card in a 2-3 column grid per section, with a progress bar
local CHQ = { Quick = 2, Steady = 3, Sweat = 4, Guild = 5 } -- tier -> icon edge quality
local CHCARDH, CHGAP, CHSECH = 84, 6, 34
-- tag text, tag colour, name colour (Theme colour keys) for one card. As the game's achievement UI: done = bright gold title,
-- not done = muted title (the icon greyed in bindCard)
function GT.ChalStatus(d)
    if d.state == "failed" then return "FAILED", "red", "red" end
    if d.state == "done" then return "Done", "green", "gold" end
    if d.state == "site" then return "SITE", "muted", "muted" end
    if d.state == "active" then return "ACTIVE", "gold", "muted" end
    return "", "muted", "muted"
end
function GT.ChalCols(w) return (tonumber(w) or 0) >= 760 and 3 or 2 end

local function cardFrame(p)
    local T = ns.Theme
    local c = cardBase(p)
    c:SetHeight(CHCARDH)
    c.icon:ClearAllPoints(); c.icon:SetPoint("TOPLEFT", 4, -4)
    c.desc:SetHeight(24)
    c.bar = T.Bar(c, 100, 6); c.bar:SetPoint("BOTTOMLEFT", c.icon, "BOTTOMRIGHT", 10, -14); c.bar:SetPoint("RIGHT", c, "RIGHT", -52, 0)
    c.prog = T.Text(c, ""); c.prog:SetPoint("LEFT", c.bar, "RIGHT", 6, 0); c.prog:SetJustifyH("LEFT")
    c.note = T.Text(c, "", T.C.muted); c.note:SetPoint("BOTTOMLEFT", c.icon, "BOTTOMRIGHT", 10, -16); c.note:SetPoint("RIGHT", c, "RIGHT", -8, 0)
    c.note:SetWordWrap(false); c.note:SetJustifyH("LEFT")
    c.check = c.icon:CreateTexture(nil, "OVERLAY"); c.check:SetSize(24, 24); c.check:SetPoint("BOTTOMRIGHT", 4, -4)
    c.check:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
    return c
end
local function bindCard(c, d)
    local T = ns.Theme
    c.spec = d
    local tag, tc, nc = GT.ChalStatus(d)
    if d.k == "ach" then c.icon:SetItem(GT.AchIcon(d.cat), GT.AchQuality(d.tier))
    else c.icon:SetItem("Interface\\Icons\\" .. (d.icon or "INV_Misc_QuestionMark"), CHQ[d.tier] or 1) end
    c.icon.tex:SetDesaturated(not d.done) -- greyed until done, full colour once done
    c.check:SetShown(d.done and true or false)
    local edge = d.done and T.C.gold or T.C.border
    if c.SetBackdropBorderColor then c:SetBackdropBorderColor(edge[1], edge[2], edge[3], 1) end
    c.name:SetText(d.name); T.SetColor(c.name, nc)
    c.tag:SetText(tag .. (d.p and ("  " .. d.p .. " pts") or "")); T.SetColor(c.tag, tc)
    c.desc:SetText(d.sub or "")
    if d.done then c.desc:SetTextColor(0.85, 0.85, 0.85) else c.desc:SetTextColor(0.55, 0.57, 0.6) end
    local counted = d.have ~= nil
    c.bar:SetShown(counted); c.prog:SetShown(counted)
    if counted then c.bar:Set(d.have, d.need); c.prog:SetText(string.format("%d/%d", d.have, d.need)); T.SetColor(c.prog, d.done and T.C.green or T.C.text) end
    local note = ""
    if d.guild then note = counted and "Your part - the guild total is on aggro.torpor.dk" or "Guild total on aggro.torpor.dk" end
    if not counted then note = (note ~= "" and note or "Updates from the site") .. (d.sync and (", last sync " .. d.sync) or "") end
    c.note:SetText(note); c.note:SetShown(note ~= "")
    if counted and note ~= "" then c.note:ClearAllPoints(); c.note:SetPoint("BOTTOMLEFT", c.bar, "TOPLEFT", 0, 3); c.note:SetPoint("RIGHT", c, "RIGHT", -8, 0)
    else c.note:ClearAllPoints(); c.note:SetPoint("BOTTOMLEFT", c.icon, "BOTTOMRIGHT", 10, -16); c.note:SetPoint("RIGHT", c, "RIGHT", -8, 0) end
end

-- headings and cards laid out from the model rows: a new section starts a new grid row
local function layoutCards(v)
    local T = ns.Theme
    local rows = v.m and v.m.rows or {}
    local W = (tonumber(v.sf:GetWidth()) or 0)
    if W < 200 then W = 520 end
    local cols = GT.ChalCols(W)
    local cw = math.floor((W - (cols - 1) * CHGAP) / cols)
    local y, col, nc, ns2 = 0, 0, 0, 0
    for _, r in ipairs(rows) do
        if r.k == "sec" then
            if col > 0 then y = y + CHCARDH + CHGAP; col = 0 end
            ns2 = ns2 + 1
            local h = v.secs[ns2]
            if not h then
                h = { title = T.Heading(v.child, "", 13), hint = T.Text(v.child, "", T.C.muted) }
                h.hint:SetPoint("LEFT", h.title, "RIGHT", 10, 0)
                v.secs[ns2] = h
            end
            h.title:ClearAllPoints(); h.title:SetPoint("TOPLEFT", 2, -y - 8)
            h.title:SetText(r.name); h.hint:SetText(r.sub or ""); h.title:Show(); h.hint:Show()
            y = y + CHSECH
        else
            nc = nc + 1
            local c = v.cards[nc]
            if not c then c = cardFrame(v.child); v.cards[nc] = c end
            c:ClearAllPoints(); c:SetPoint("TOPLEFT", col * (cw + CHGAP), -y); c:SetWidth(cw)
            bindCard(c, r); c:Show()
            col = col + 1
            if col >= cols then col = 0; y = y + CHCARDH + CHGAP end
        end
    end
    if col > 0 then y = y + CHCARDH + CHGAP end
    for i = nc + 1, #v.cards do v.cards[i]:Hide() end
    for i = ns2 + 1, #v.secs do v.secs[i].title:Hide(); v.secs[i].hint:Hide() end
    v.child:SetSize(W, math.max(1, y))
    v.sum:SetText(v.m and v.m.sum or "")
    if v.model ~= "challenges" then return end
    local month = v.m and v.m.period == "month"
    T.SetColor(v.b1:GetFontString(), month and T.C.text or T.C.gold); T.SetColor(v.b2:GetFontString(), month and T.C.gold or T.C.text)
end

local function addCards(v, pane)
    local T = ns.Theme
    v.b2:SetText("Month"); v.b1:SetText("Week")
    v.sum = T.Text(pane, "", T.C.gold); v.sum:SetPoint("TOPLEFT", 0, -22)
    local ok, sf = pcall(_G.CreateFrame, "ScrollFrame", "TorporSimGuildCards" .. v.model, pane, "UIPanelScrollFrameTemplate")
    if not ok then sf = _G.CreateFrame("ScrollFrame", nil, pane) end
    sf:SetPoint("TOPLEFT", 0, -40); sf:SetPoint("BOTTOMRIGHT", -26, 0)
    v.sf, v.cards, v.secs = sf, {}, {}
    v.child = _G.CreateFrame("Frame", nil, sf); v.child:SetSize(520, 10); sf:SetScrollChild(v.child)
    v.list = { show = function(on) sf:SetShown(on and true or false); v.sum:SetShown(on and true or false) end, update = function() layoutCards(v) end,
        scrollTo = function() if sf.SetVerticalScroll then sf:SetVerticalScroll(0) end end }
    if pane.HookScript then pane:HookScript("OnSizeChanged", function() layoutCards(v) end) end
end

---------------------------------------------------------------- calendar: month grid (6x7 day squares) with event chips, list of the picked day below
local KIND_C = { raid = { 0.95, 0.42, 0.16 }, guild = "gold", pvp = { 0.33, 0.58, 1 }, holiday = "green", other = "muted", reset = "muted", renew = { 0.75, 0.62, 0.35 } }
function GT.KindColor(kind) local c = KIND_C[kind] or "muted"; return type(c) == "string" and ns.Theme.C[c] or c end
local RINSET = 24 -- the window's right border art covers this much of the pane
local CHIPH, LANEH, NUMH, CALTOP, LEGH, NEXTH = 12, 12, 13, 54, 16, 92 -- chip, week-bar lane, day-number heights; grid top (nav 22 + strip 16 + weekdays 16); legend row; "Next up" block (2-week view)

local function calCell(v, grid)
    local T = ns.Theme
    local c = T.Panel(grid, T.C.panel, T.C.border, "Button")
    local hl = T.Fill(c, { 1, 1, 1, 0.06 }, "HIGHLIGHT"); hl:SetAllPoints()
    c.sel = T.Fill(c, { T.C.gold[1], T.C.gold[2], T.C.gold[3], 0.10 }, "BACKGROUND"); c.sel:SetAllPoints()
    c.num = T.Text(c, ""); c.num:SetPoint("TOPLEFT", 3, -2)
    c.more = T.Text(c, "", T.C.muted); c.more:SetPoint("BOTTOMRIGHT", -3, 2)
    c.marks = {}
    for i, k in ipairs({ "reset", "renew" }) do -- small square markers right of the day number
        local m = T.Fill(c, GT.KindColor(k), "OVERLAY"); m:SetSize(5, 5)
        m:SetPoint("LEFT", c.num, "RIGHT", 3 + (i - 1) * 7, 0); c.marks[k] = m
    end
    c.chips = {}
    for i = 1, 4 do
        local ch = T.Fill(c, T.C.muted, "ARTWORK"); ch:SetHeight(CHIPH - 1)
        ch.text = T.Text(c, "", T.C.white); ch.text:SetPoint("LEFT", ch, "LEFT", 2, 0); ch.text:SetPoint("RIGHT", ch, "RIGHT", -1, 0)
        ch.text:SetWordWrap(false); ch.text:SetJustifyH("LEFT")
        c.chips[i] = ch
    end
    c:SetScript("OnClick", function(self) if self.cell then GT.CalPick(v, self) end end)
    c:SetScript("OnEnter", function(self)
        local cell, tt = self.cell, _G.GameTooltip
        if not (cell and tt) then return end
        tt:SetOwner(self, "ANCHOR_RIGHT")
        tt:AddLine(string.format("%d %s", cell.d, ns.GD.MonthGrid(cell.y, cell.m).title), T.C.gold[1], T.C.gold[2], T.C.gold[3])
        for _, it in ipairs(cell.all) do
            local k = GT.KindColor(it.ev.kind)
            tt:AddDoubleLine(tostring(it.ev.title), ns.GD.CalTime(it), k[1], k[2], k[3], 0.8, 0.8, 0.8)
        end
        if #cell.all == 0 then tt:AddLine("Nothing planned", 0.6, 0.63, 0.68) end
        tt:AddLine("Click for the day's details", 0.6, 0.63, 0.68)
        tt:Show()
    end)
    c:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    return c
end

-- click a day: its list in a popup over the half of the grid away from the square; the same day again closes it
function GT.CalPick(v, c)
    local GD = ns.GD
    local open = v.pop:IsShown() and v.popAt == c and GD.state.cal.sel == c.cell.key
    GD.state.cal.sel = c.cell.key
    if open then v.pop:Hide(); return end
    v.popAt = c
    v.pop:Show(); v.list.scrollTo(0); GT.Refresh("gcalendar")
end
local POPW = 300
-- popup size from its rows; beside the clicked square (or under the header for "Site"), kept inside the pane
local function placePop(v, n)
    if not v.pop:IsShown() then return end
    local fit = math.max(1, math.min(n, math.floor((v.paneH - CALTOP - 30) / ROWH))) -- every row when they fit: no scroll bar
    local h = 30 + fit * ROWH
    v.pop:SetSize(POPW, h)
    local sf = v.list.sf
    if sf then -- an explicit height, then the list's own fit (rows made on demand) right away
        sf:SetSize(POPW - (fit < n and 32 or 12), fit * ROWH)
        local f = sf.GetScript and sf:GetScript("OnSizeChanged")
        if type(f) == "function" then f(sf) end
        v.list.update(n)
    end
    local x, y = v.gridW - POPW, 0
    local c = v.popAt
    if c ~= "site" and c and c.col then
        local row = math.floor(((c.idx or 1) - 1) / 7)
        x = c.col <= 4 and c.col * v.cw + 2 or (c.col - 1) * v.cw - POPW - 2
        y = -row * v.ch
    end
    x = math.max(0, math.min(x, v.gridW - POPW))
    y = math.max(y, -(v.paneH - CALTOP - h)) -- the bottom stays inside the pane
    v.pop:ClearAllPoints(); v.pop:SetPoint("TOPLEFT", v.grid, "TOPLEFT", x, y)
end

local function bindCell(c, cell, g, lanes)
    local T = ns.Theme
    c.cell = cell
    c:SetAlpha(cell.inMonth and 1 or 0.4)
    local edge = cell.today and T.C.gold or T.C.border
    if c.SetBackdropBorderColor then c:SetBackdropBorderColor(edge[1], edge[2], edge[3], 1) end
    c.sel:SetShown(cell.key == g.sel)
    c.num:SetText(tostring(cell.d)); T.SetColor(c.num, cell.today and T.C.gold or T.C.text)
    local marks, chips = {}, {}
    for _, it in ipairs(cell.items) do
        if it.ev.kind == "reset" or it.ev.kind == "renew" then marks[it.ev.kind] = true else chips[#chips + 1] = it end
    end
    for k, m in pairs(c.marks) do m:SetShown(marks[k] or false) end
    local top = NUMH + lanes * LANEH -- chips start under this week's bars
    local room = (c.h or 40) - top - 2
    local shown = math.min(#chips, 4, math.max(0, math.floor(room / CHIPH)))
    if shown < #chips then shown = math.max(0, math.min(shown, math.floor((room - 10) / CHIPH))) end -- cut: keep room for "+N"
    for i, ch in ipairs(c.chips) do
        local it = i <= shown and chips[i]
        if it then
            local k = GT.KindColor(it.ev.kind)
            ch:ClearAllPoints(); ch:SetPoint("TOPLEFT", 2, -top - (i - 1) * CHIPH); ch:SetPoint("RIGHT", c, "RIGHT", -2, 0)
            ch:SetVertexColor(k[1], k[2], k[3], 0.55); ch.text:SetText(ns.GD.ChipText(it)); ch:Show(); ch.text:Show()
        else ch:Hide(); ch.text:Hide() end
    end
    c.more:SetText(#chips > shown and ("+" .. (#chips - shown)) or "")
end

-- multi-day events: bars across each week row under the day numbers (pooled), "+N" at the row end past 3 lanes
local function bindBars(v, g)
    local T = ns.Theme
    for _, b in ipairs(v.bars) do b:Hide(); b.text:Hide() end
    for _, m in ipairs(v.wmore) do m:SetText("") end
    local n = 0
    for w, wk in ipairs(g.weeks) do
        local row = (w - 1) * 7
        for _, sg in ipairs(wk.segs) do
            n = n + 1
            local b = v.bars[n]
            if not b then
                b = T.Fill(v.over, T.C.muted, "ARTWORK"); b:SetHeight(LANEH - 1)
                b.text = T.Text(v.over, "", T.C.white); b.text:SetWordWrap(false); b.text:SetJustifyH("LEFT")
                b.text:SetPoint("LEFT", b, "LEFT", 3, 0); b.text:SetPoint("RIGHT", b, "RIGHT", -2, 0)
                v.bars[n] = b
            end
            local k = GT.KindColor(sg.ev.kind)
            -- anchored to the first and last square of the segment: no pixel width that can go stale
            local y = -NUMH - (sg.lane - 1) * LANEH
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", v.cells[row + sg.c0], "TOPLEFT", sg.head and 2 or 0, y)
            b:SetPoint("TOPRIGHT", v.cells[row + sg.c1], "TOPRIGHT", sg.c1 == 7 and -2 or 2, y)
            b:SetVertexColor(k[1], k[2], k[3], 0.6); b:Show()
            b.text:SetText(ns.GD.ShortTitle(sg.ev.title)); b.text:Show()
        end
        local m = v.wmore[w]
        if not m then m = T.Text(v.over, "", T.C.gold); v.wmore[w] = m end
        m:ClearAllPoints(); m:SetPoint("TOPRIGHT", v.cells[(w - 1) * 7 + 7], "TOPRIGHT", -3, -2)
        m:SetText(wk.more > 0 and ("+" .. wk.more) or "")
    end
end

local function addCalendar(v, pane)
    local T, GD = ns.Theme, ns.GD
    v.b1:Hide(); v.b2:Hide()
    v.head:ClearAllPoints(); v.head:SetPoint("TOPLEFT", 0, -24); v.head:SetPoint("RIGHT", pane, "RIGHT", 0, 0)
    local function nav(n) GD.state.cal = GD.state.cal or {}; GD.CalNav(GD.state.cal, n); v.pop:Hide(); GT.Refresh("gcalendar") end
    v.title = T.Heading(pane, "", 14); v.title:SetWidth(220); v.title:SetJustifyH("CENTER"); v.title:SetPoint("TOP", 0, -2)
    v.prev = T.Button(pane, "<", 24, function() nav(-1) end, false, 20); v.prev:SetPoint("RIGHT", v.title, "LEFT", -6, 0)
    v.next = T.Button(pane, ">", 24, function() nav(1) end, false, 20); v.next:SetPoint("LEFT", v.title, "RIGHT", 6, 0)
    v.today = T.Button(pane, "Today", 60, function() nav(0) end, false, 20); v.today:SetPoint("TOPRIGHT", -RINSET, 0)
    v.site = T.Button(pane, "Site", 44, function()
        if v.pop:IsShown() and v.popAt == "site" then v.pop:Hide(); return end
        v.popAt = "site"; v.pop:Show(); v.list.scrollTo(0); GT.Refresh("gcalendar")
    end, false, 20)
    v.site:SetPoint("RIGHT", v.today, "LEFT", -4, 0); v.site.tip = "The site's news, ladder, orders and your sign-ups"
    -- "2 weeks | Month": the choice is kept in the settings (calendarMonth)
    local function view(x)
        GD.state.cal = GD.state.cal or {}; GD.state.cal.view = x
        if ns.Settings and ns.Settings.Set then ns.Settings.Set("calendarMonth", x == "month") end
        nav(0)
    end
    v.vw = T.Button(pane, "2 weeks", 56, function() view("weeks") end, false, 20); v.vw:SetPoint("TOPLEFT", 0, 0)
    v.vm = T.Button(pane, "Month", 48, function() view("month") end, false, 20); v.vm:SetPoint("LEFT", v.vw, "RIGHT", 2, 0)
    v.grid = _G.CreateFrame("Frame", nil, pane); v.grid:SetPoint("TOPLEFT", 0, -CALTOP)
    v.over = _G.CreateFrame("Frame", nil, v.grid); v.over:SetAllPoints() -- bars draw above the squares
    v.wd, v.cells, v.bars, v.wmore = {}, {}, {}, {}
    for i, n in ipairs({ "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }) do
        v.wd[i] = T.Text(v.grid, n, T.C.muted); v.wd[i]:SetJustifyH("CENTER")
    end
    for i = 1, 42 do v.cells[i] = calCell(v, v.grid) end
    -- the bars' frame sits above the squares (same level = the squares' backgrounds covered them but for the gaps)
    v.over:SetFrameLevel((tonumber(v.cells[1]:GetFrameLevel()) or 0) + 3)
    -- legend under the grid
    v.legend = _G.CreateFrame("Frame", nil, v.grid); v.legend:SetSize(400, 12); v.legend:SetPoint("TOPLEFT", v.grid, "BOTTOMLEFT", 0, -3)
    local lx = 0
    for _, e in ipairs({ { "raid", "Raid" }, { "guild", "Guild" }, { "pvp", "PvP" }, { "holiday", "Holiday" }, { "reset", "Reset" } }) do
        local sq = T.Fill(v.legend, GT.KindColor(e[1]), "ARTWORK"); sq:SetSize(8, 8); sq:SetPoint("LEFT", lx, 0)
        local tx = T.Text(v.legend, e[2], T.C.muted); tx:SetPoint("LEFT", sq, "RIGHT", 4, 0)
        lx = lx + 62
    end
    -- "Next up" under the legend (2-week view): the next 5 events, when, countdown
    v.nx = _G.CreateFrame("Frame", nil, v.grid); v.nx:SetPoint("TOPLEFT", v.legend, "BOTTOMLEFT", 0, -4); v.nx:SetPoint("RIGHT", pane, "RIGHT", -RINSET, 0); v.nx:SetHeight(NEXTH - 8)
    T.Section(v.nx, "Next up", 0, 0)
    v.nl = {}
    for i = 1, 5 do
        local y = -4 - i * 14
        local l = { name = T.Text(v.nx, ""), when = T.Text(v.nx, "", T.C.muted) }
        l.name:SetPoint("TOPLEFT", 0, y); l.name:SetWidth(250); l.name:SetWordWrap(false)
        l.when:SetPoint("TOPLEFT", 258, y) -- "Wed 09 Dec 19:00 - in 41m" right after the name, clear of the window's corner art
        v.nl[i] = l
    end
    function v.layout(nrows, weeks) -- squares from the pane size: the grid takes the pane below the header (2 weeks: minus "Next up")
        local W, H = tonumber(pane:GetWidth()) or 0, tonumber(pane:GetHeight()) or 0
        local F = ns.UI and ns.UI.frame
        if W < 200 and F then W = (tonumber(F:GetWidth()) or 0) - (ns.UI.SIDE_W or 160) - 24 end -- pane not laid out yet: from the window
        if W < 200 then W = 520 end
        if H < 200 then H = 380 end
        W = W - RINSET -- clear of the window's right border art
        v.cw = math.floor(W / 7)
        v.gridW, v.paneH = v.cw * 7, H
        v.ch = math.max(30, math.floor((H - CALTOP - LEGH - (weeks and NEXTH or 0)) / (nrows or 6)))
        v.grid:SetSize(v.cw * 7, v.ch * (nrows or 6))
        for i, w in ipairs(v.wd) do w:ClearAllPoints(); w:SetPoint("BOTTOMLEFT", v.grid, "TOPLEFT", (i - 1) * v.cw, 3); w:SetWidth(v.cw) end
        for i, c in ipairs(v.cells) do
            c:ClearAllPoints(); c:SetSize(v.cw - 2, v.ch - 2); c.h, c.col = v.ch - 2, (i - 1) % 7 + 1
            c:SetPoint("TOPLEFT", v.grid, "TOPLEFT", ((i - 1) % 7) * v.cw, -math.floor((i - 1) / 7) * v.ch)
            c:SetShown(i <= (nrows or 6) * 7); c.idx = i
        end
    end
    v.layout(6)
    if pane.HookScript then
        pane:HookScript("OnSizeChanged", function() GT.Refresh("gcalendar") end)
        pane:HookScript("OnShow", function() GT.Refresh("gcalendar") end)
    end
    if v.over.SetClipsChildren then pcall(v.over.SetClipsChildren, v.over, true) end -- bars never run past the grid
    v.pop:SetWidth(POPW); v.pop:SetFrameLevel((tonumber(v.over:GetFrameLevel()) or 0) + 10); v.pop:Hide()
    local x = T.Button(v.pop, "x", 20, function() v.pop:Hide() end, false, 18); x:SetPoint("TOPRIGHT", -3, -3)
    local sf = v.list.sf
    if sf then sf:ClearAllPoints(); sf:SetPoint("TOPLEFT", v.pop, "TOPLEFT", 6, -24) end -- sized to its rows in placePop
end

local function refreshPage(v)
    local T = ns.Theme
    local GD = ns.GD
    local m = GD.Model(v.model)
    v.m = m
    if m.msg then -- TorporSim_Guild missing: this line and nothing else
        v.msg:SetText(m.msg); v.msg:Show(); v.head:SetText(""); v.list.show(false); v.b1:Hide(); v.b2:Hide(); if v.tools then v.tools:Hide() end
        if v.box then v.box:Hide(); v.title:Hide(); v.foot:SetText("") end
        if v.trees then v.trees.grid:Hide() end
        if v.grid then v.grid:Hide(); v.pop:Hide(); v.title:Hide(); v.prev:Hide(); v.next:Hide(); v.today:Hide(); v.vw:Hide(); v.vm:Hide(); v.site:Hide() end
        return
    end
    v.msg:Hide(); v.list.show(true)
    if v.grid then v.grid:Show(); v.title:Show(); v.prev:Show(); v.next:Show(); v.today:Show(); v.vw:Show(); v.vm:Show(); v.site:Show() end
    v.head:SetText(m.head or "")
    if v.box then v.box:Show(); v.title:Show(); v.foot:SetText(m.foot or "") end
    if v.tools then
        v.tools:SetShown(m.tools and true or false)
        local J = GD.state.jf
        for i, b in ipairs(v.tb) do
            local lab = ({ "Usable: " .. (J.usable and "on" or "off"), "Slot: " .. (J.slot or "all"), J.fav and "Show instances" or "Favourites" })[i]
            b:SetText(lab)
        end
    end
    for i, b in ipairs({ v.b1, v.b2 }) do
        local def = m.btns and m.btns[i]
        if def then b:SetText(def[1]); b.fn = def[2]; b:Show() else b:Hide() end
    end
    if v.cells and v.popAt == "site" then m.rows = m.site end -- the popup shows the site rows instead of the day
    v.list.update(#m.rows)
    if v.cells and m.grid then
        local g = m.grid
        local weeks = g.view ~= "month"
        v.title:SetText(g.title); v.layout(g.rows, weeks)
        T.SetColor(v.vw:GetFontString(), weeks and T.C.gold or T.C.text); T.SetColor(v.vm:GetFontString(), weeks and T.C.text or T.C.gold)
        v.nx:SetShown(weeks)
        for i, l in ipairs(v.nl) do
            local e = weeks and g.next[i]
            l.name:SetText(e and tostring(e.ev.title) or (i == 1 and weeks and "Nothing planned in the next 60 days" or ""))
            if e then T.SetColor(l.name, GT.KindColor(e.ev.kind)) end
            l.when:SetText(e and (e.when .. "  -  " .. e.left) or "")
        end
        for i, c in ipairs(v.cells) do if g.cells[i] then bindCell(c, g.cells[i], g, g.weeks[math.floor((i - 1) / 7) + 1].lanes) end end
        bindBars(v, g)
        placePop(v, #m.rows)
    end
    if v.trees then -- the guild Talents page: the selected build drawn as the three trees
        local TL = ns.Talents
        local b = m.build
        local g = b and TL.BuildGrid(ns.CollectTalents and ns.CollectTalents() or "", b.str, nil, b.levels)
        v.trees.grid:SetShown(g and true or false)
        if g then v.trees.Set(g) end
    end
    if v.model == "dungeons" and ns.JournalView then ns.JournalView.Refresh() end
end

-- the guild Talents page: the trees take the top of the pane (at most half of it), the list the rest
local function addTrees(v, pane)
    local TL = ns.Talents
    if not (TL and TL.NewTrees) then return end
    local tr = TL.NewTrees(pane)
    v.trees = tr
    tr.grid:SetPoint("TOPLEFT", 0, -26); tr.grid:SetPoint("RIGHT", pane, "RIGHT", -22, 0)
    local function size()
        local h = tonumber(pane:GetHeight()) or 0
        local want = TL.HEAD + tr.Rows() * 34
        tr.grid:SetHeight(math.max(TL.HEAD + tr.Rows() * 14, math.min(want, math.floor((h > 0 and h or 400) * 0.5))))
    end
    size()
    if pane.HookScript then pane:HookScript("OnSizeChanged", size) end
    local sf = v.list.sf
    if sf then
        sf:ClearAllPoints(); sf:SetPoint("TOPLEFT", tr.grid, "BOTTOMLEFT", 0, -6); sf:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", -22, 0)
    end
end

local function build(page)
    return function(pane)
        local T, GD = ns.Theme, ns.GD
        local v = { model = page[3], pane = pane }
        views[page[1]] = v
        v.head = T.Text(pane, "", T.C.muted, true); v.head:SetPoint("TOPLEFT", 0, -4); v.head:SetPoint("RIGHT", pane, "RIGHT", -190, 0); v.head:SetWordWrap(false)
        v.msg = T.Text(pane, "", T.C.muted, true); v.msg:SetPoint("TOPLEFT", 0, -8); v.msg:SetPoint("RIGHT", -8, 0); v.msg:SetWordWrap(true)
        local function click(self) if self.fn then self.fn(); refreshPage(v) end end
        v.b2 = T.Button(pane, "", 84, click, false, 20); v.b2:SetPoint("TOPRIGHT", 0, 0)
        v.b1 = T.Button(pane, "", 84, click, false, 20); v.b1:SetPoint("RIGHT", v.b2, "LEFT", -4, 0)
        local P = ns.Panels
        local top = 0
        if page[3] == "dungeons" then -- toolbar: search box (item name across all instances) + usable / slot / favourites
            top = -22
            v.tools = _G.CreateFrame("Frame", nil, pane); v.tools:SetPoint("TOPLEFT", 0, -26); v.tools:SetSize(560, 22)
            local ok, sb = pcall(_G.CreateFrame, "EditBox", nil, v.tools, "SearchBoxTemplate")
            if not ok then sb = _G.CreateFrame("EditBox", nil, v.tools, "InputBoxTemplate") end
            sb:SetSize(150, 20); sb:SetPoint("TOPLEFT", 6, 0); sb:SetAutoFocus(false)
            sb:HookScript("OnTextChanged", function(self) GD.state.jf.q = self:GetText() or ""; v.list.scrollTo(0); refreshPage(v) end)
            sb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
            v.search = sb
            local function tb(i, w, fn)
                local b = T.Button(v.tools, "", w, function() fn(); v.list.scrollTo(0); refreshPage(v) end, false, 20)
                if i == 1 then b:SetPoint("LEFT", sb, "RIGHT", 6, 0) else b:SetPoint("LEFT", v.tb[i - 1], "RIGHT", 4, 0) end
                v.tb[i] = b
            end
            v.tb = {}
            tb(1, 96, function() local j = GD.state.jf; j.usable = not j.usable or nil end)
            tb(2, 110, function() local d = GD.Data(); local j = GD.state.jf; if d then j.slot = ns.Journal.NextSlot(d.inst or {}, j.slot) end end)
            tb(3, 104, function() local j = GD.state.jf; j.fav = not j.fav or nil end)
        end
        if page[3] == "challenges" or page[3] == "achievements" then addCards(v, pane); refreshPage(v); return end
        local lp = pane
        if page[3] == "calendar" then v.pop = ns.Theme.Panel(pane, T.C.bg, T.C.gold); lp = v.pop end -- the day list lives in a click popup
        v.list = P.NewList(lp, "TorporSimGuild" .. page[1], 10, ROWH, function(p)
            local r = T.Row(p, ROWH)
            r.selbg = T.Fill and T.Fill(r, { T.C.gold[1], T.C.gold[2], T.C.gold[3], 0.14 }, "BACKGROUND")
            if r.selbg then r.selbg:SetAllPoints(); r.selbg:Hide() end
            r:SetScript("OnClick", function(self)
                local d = self.spec
                if not d then return end
                local J = ns.Journal
                if d.k == "inst" then GD.state.exp[d.key] = not GD.state.exp[d.key] or nil; refreshPage(v)
                elseif d.k == "loot" and d.itemId and J then
                    local sh, ct = _G.IsShiftKeyDown, _G.IsControlKeyDown
                    J.Click(d.itemId, sh and sh(), ct and ct()); refreshPage(v)
                elseif d.fn then d.fn(); refreshPage(v) end
            end)
            r:HookScript("OnLeave", function() if v.trees then v.trees.Highlight(nil) end end)
            r:HookScript("OnEnter", function(self) -- item rows: the game's own item tooltip (+ the drop line TorporSim adds to every item)
                local d = self.spec
                if d and d.talent and v.trees and v.m and v.m.build and d.of == v.m.build.key then v.trees.Highlight(d.talent) end -- a levelling step lights its talent
                if d and d.k == "loot" and d.itemId and _G.GameTooltip then
                    pcall(function() _G.GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); _G.GameTooltip:SetHyperlink("item:" .. d.itemId); _G.GameTooltip:Show() end)
                end
            end)
            return r
        end, function(row, idx) bind(row, v.m.rows[idx], idx) end, 0, -30 + top, 560).fill(22, 0)
        if page[3] == "talents" then addTrees(v, pane) end
        if page[3] == "calendar" then addCalendar(v, pane) end
        if page[3] == "dungeons" and ns.JournalView then ns.JournalView.Attach(v, pane) end -- the journal grid over this list (JournalView.lua)
        refreshPage(v)
    end
end

function GT.Refresh(key) local v = views[key]; if v then refreshPage(v) end end
local function count(page)
    return function()
        local GD = ns.GD
        if page[3] ~= "dungeons" or not GD then return nil end
        local d = GD.Data()
        return d and tostring(#GD.Instances(d, GD.Faction())) or nil
    end
end

local U = ns.UI
if U and U.AddTab and ns.Panels and ns.Panels.NewList and ns.GD then
    for _, page in ipairs(PAGES) do
        U.AddTab(page[1], L[page[2]], build(page), function() GT.Refresh(page[1]) end, count(page))
    end
end
return GT
