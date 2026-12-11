-- TorporSim: your talents drawn as the three trees (icons, n/max), compared with the recommended build (the plan's `talents`,
-- or a string you paste): what to take next, what you still need, what you have extra. The raw talent strings sit under a
-- collapsed "Advanced" section. Talent string format: docs/addon-strings.md (one digit per talent, rows then columns, trees
-- joined by "-"). Layout data: TalentData.lua / TalentSpellIDs.lua from OneForAll by Smoergi (GPL-3.0-or-later, see NOTICE).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local TL = {}
ns.Talents = TL

local Guard = ns.Guard or function(_, f) return f end
local NS = ns.NoSecret or function(v) return v end -- secret values read as absent
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d, e, g = pcall(f, ...); if ok then return NS(a), NS(b), NS(c), NS(d), NS(e), NS(g) end end
local function char()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    return _G.TorporSimCharDB
end
local function playerClass() local _, c = pc(_G.UnitClass, "player"); return type(c) == "string" and c or "" end

function TL.Valid(s) return type(s) == "string" and #s <= 80 and s:match("^[0-5]*%-?[0-5]*%-?[0-5]*$") ~= nil end

-- the recommended string and where it comes from ("imported" or "plan"), or nil
function TL.Recommended()
    local own = char().talentRec
    if TL.Valid(own) then return own, "imported" end
    local p = _G.TorporSimDB and _G.TorporSimDB.plan
    if p and TL.Valid(p.talents) then return p.talents, "plan" end
end

function TL.SetRecommended(s)
    s = type(s) == "string" and s:gsub("%s", "") or nil
    if s == "" then char().talentRec = nil; return true end
    if not TL.Valid(s) then return false end
    char().talentRec = s
    return true
end

local function split(s)
    local out = {}
    for part in ((s or "") .. "-"):gmatch("([^-]*)-") do out[#out + 1] = part end
    return out
end
local function digit(part, i) return tonumber((part or ""):sub(i, i)) or 0 end
local function points(s)
    local pts, p = { 0, 0, 0 }, split(s)
    for t = 1, 3 do for d in (p[t] or ""):gmatch("%d") do pts[t] = pts[t] + tonumber(d) end end
    return pts
end

---------------------------------------------------------------- layout (pure)
-- trees of the class ("SHAMAN" or "shaman") from ns.TalentData: { {name, rows, talents = { {row, col, max, name, prereq,
-- spellId} in string order } } x3 }, or nil when there is no data for the class
local layouts = {}
function TL.Layout(cls)
    local tok = type(cls) == "string" and cls:upper() or ""
    if layouts[tok] ~= nil then return layouts[tok] or nil end
    local D = ns.TalentData or {}
    local id, data
    for k, d in pairs(D.TALENT_DATA or {}) do if d.token == tok then id, data = k, d end end
    if not data then layouts[tok] = false; return nil end
    local spell = {}
    for sid, nm in pairs(D.TALENT_SPELL_IDS and D.TALENT_SPELL_IDS[id] or {}) do
        if not spell[nm] or sid < spell[nm] then spell[nm] = sid end
    end
    local trees = {}
    for i, nm in ipairs(data.trees or {}) do trees[i] = { name = nm, rows = 0, talents = {} } end
    for _, e in ipairs(data.talents or {}) do
        local t = trees[e[1]]
        if t then
            t.talents[#t.talents + 1] = { row = e[2], col = e[3], max = e[4], name = e[5], prereq = e[6], spellId = spell[e[5]] }
            t.rows = math.max(t.rows, e[2])
        end
    end
    -- the string's digit order: rows, then columns (as ns.CollectTalents reads the client's trait positions)
    for _, t in ipairs(trees) do
        table.sort(t.talents, function(a, b) if a.row ~= b.row then return a.row < b.row end return a.col < b.col end)
    end
    layouts[tok] = trees
    return trees
end

-- per tree {name, rows, have, want, cells = { talent fields + have, want, state }}; state "need" (want > have), "extra"
-- (have > want), "ok" (learned, as wanted) or "none". want is nil without a recommendation. nil when the class has no layout.
function TL.Grid(cur, rec, cls)
    local lay = TL.Layout(cls)
    if not lay then return nil end
    local a, b = split(cur), rec and split(rec)
    local out = {}
    for t, tree in ipairs(lay) do
        local g = { name = tree.name, rows = tree.rows, have = 0, want = b and 0 or nil, cells = {} }
        for i, tal in ipairs(tree.talents) do
            local have, want = digit(a[t], i), b and digit(b[t], i)
            local state = (want and have < want and "need") or (want and have > want and "extra") or (have > 0 and "ok") or "none"
            g.cells[i] = { row = tal.row, col = tal.col, max = tal.max, name = tal.name, spellId = tal.spellId, have = have, want = want, state = state }
            g.have = g.have + have
            if want then g.want = g.want + want end
        end
        out[t] = g
    end
    return out
end

-- talent names per tree in string order (tier, then column) from the client's GetTalentInfo, with icons; {} when none
local function clientTalents(tab)
    local list = {}
    for i = 1, tonumber((pc(_G.GetNumTalents, tab))) or 0 do
        local name, icon, tier, column, _, maxRank = pc(_G.GetTalentInfo, tab, i)
        if name and tier and column then list[#list + 1] = { name = name, icon = icon, tier = tier, column = column, max = maxRank } end
    end
    table.sort(list, function(a, b) if a.tier ~= b.tier then return a.tier < b.tier end return a.column < b.column end)
    return list
end
local function names(tab)
    local lay = TL.Layout(playerClass())
    if lay and lay[tab] then return lay[tab].talents end
    return clientTalents(tab)
end

-- talents that differ: {tree, index, name, have, want, max}
function TL.Diff(cur, rec)
    local a, b, out = split(cur), split(rec), {}
    for t = 1, 3 do
        local x, y = a[t] or "", b[t] or ""
        local nm
        for i = 1, math.max(#x, #y) do
            local have, want = digit(x, i), digit(y, i)
            if have ~= want then
                nm = nm or names(t)
                local n = nm[i]
                out[#out + 1] = { tree = t, index = i, name = n and n.name or string.format(L["talent %d"], i), have = have, want = want, max = n and n.max }
            end
        end
    end
    return out
end

-- number of points that differ (missing + extra)
function TL.DiffPoints(cur, rec)
    local n = 0
    for _, d in ipairs(TL.Diff(cur, rec)) do n = n + math.abs(d.have - d.want) end
    return n
end

-- the next point to spend: the first missing one (lowest row first) in the tree with most recommended points, then the
-- others -> name, rank to learn, tree; nil when nothing is missing
function TL.NextTalent(cur, rec, cls)
    if not rec then return nil end
    local lists = {}
    local g = TL.Grid(cur, rec, cls or playerClass())
    if g then for t, tr in ipairs(g) do lists[t] = tr.cells end
    else for _, d in ipairs(TL.Diff(cur, rec)) do lists[d.tree] = lists[d.tree] or {}; table.insert(lists[d.tree], d) end end
    local pts, order = points(rec), { 1, 2, 3 }
    table.sort(order, function(x, y) if pts[x] ~= pts[y] then return pts[x] > pts[y] end return x < y end)
    for _, t in ipairs(order) do
        for _, c in ipairs(lists[t] or {}) do
            if (c.want or 0) > c.have then return c.name, c.have + 1, t end
        end
    end
end

local function trees() return ns.Level and ns.Level.Trees and ns.Level.Trees[ns.Level.PlayerClass()] or { "1", "2", "3" } end
function TL.PointsText(s)
    local pts = ns.Level and ns.Level.Points(s) or points(s)
    return string.format("%d/%d/%d", pts[1], pts[2], pts[3])
end

-- grid geometry: GAP between trees, HEAD = tree name line above a grid. Cell size (px) so 3 trees x 4 columns fit w and
-- `rows` rows fit h; 12..44.
TL.GAP, TL.HEAD = 10, 22
function TL.CellSize(w, h, rows)
    local byW = math.floor(((tonumber(w) or 0) - 2 * TL.GAP) / 12)
    local byH = math.floor(((tonumber(h) or 0) - TL.HEAD) / math.max(tonumber(rows) or 7, 1))
    return math.max(12, math.min(44, byW, byH))
end

-- a build drawn on its own (the guild Talents page): the grid of `str` against your talents `cur`, every cell marked `build`
-- (rank text = the build's rank), and `levels` (talent name -> "lvl 10-14") as the cell's level note from a levelling order
function TL.BuildGrid(cur, str, cls, levels)
    local g = TL.Grid(cur, str, cls or playerClass())
    for _, tr in ipairs(g or {}) do
        for _, c in ipairs(tr.cells) do c.build = true; c.note = levels and levels[c.name] end
    end
    return g
end

---------------------------------------------------------------- tab
local Th = ns.Theme
local T = { adv = false }
local TOP, BTN_H, ADV_H = 46, 20, 52 -- grid top offset, Advanced toggle height, opened Advanced height
TL.TOP, TL.BOTTOM, TL.BOTTOM_ADV = TOP, BTN_H + 6, BTN_H + 6 + ADV_H
local QUESTION = "Interface\\Icons\\INV_Misc_QuestionMark"

local function icon(c, t, i)
    local f = _G.C_Spell and _G.C_Spell.GetSpellTexture or _G.GetSpellTexture
    local tex = c.spellId and pc(f, c.spellId)
    if not tex then local ct = clientTalents(t)[i]; tex = ct and ct.icon end
    return tex or QUESTION
end

local function showTip(self)
    local c, GT = self.data, _G.GameTooltip
    if not (c and GT) then return end
    GT:SetOwner(self, "ANCHOR_RIGHT")
    if not (c.spellId and GT.SetSpellByID and pcall(GT.SetSpellByID, GT, c.spellId)) then GT:AddLine(c.name, 1, 1, 1) end
    local C = Th.C
    if c.build then GT:AddLine(string.format(L["This build: %d/%d"], c.want or 0, c.max), C.gold[1], C.gold[2], C.gold[3]) end
    if c.note then GT:AddLine(string.format(L["Levelling order: %s"], c.note), C.green[1], C.green[2], C.green[3]) end
    GT:AddLine(string.format(L["Your rank: %d/%d"], c.have, c.max), C.gold[1], C.gold[2], C.gold[3])
    if c.want and not c.build then GT:AddLine(string.format(L["Recommended: %d/%d"], c.want, c.max), C.text[1], C.text[2], C.text[3]) end
    if c.state == "need" then GT:AddLine(string.format(L["Take %d more"], c.want - c.have), C.red[1], C.red[2], C.red[3])
    elseif c.state == "extra" then GT:AddLine(L["Not in the recommended build"], C.muted[1], C.muted[2], C.muted[3]) end
    GT:Show()
end

local function newCell(parent)
    local b = _G.CreateFrame("Button", nil, parent, "BackdropTemplate")
    b.glow = Th.Fill(b, { Th.C.red[1], Th.C.red[2], Th.C.red[3], 0.45 }, "BACKGROUND")
    b.glow:SetPoint("TOPLEFT", -3, 3); b.glow:SetPoint("BOTTOMRIGHT", 3, -3)
    b.mark = Th.Fill(b, { Th.C.gold[1], Th.C.gold[2], Th.C.gold[3], 0.85 }, "BACKGROUND") -- hover highlight from a levelling step
    b.mark:SetPoint("TOPLEFT", -4, 4); b.mark:SetPoint("BOTTOMRIGHT", 4, -4); b.mark:Hide()
    Th.Backdrop(b, Th.C.panel2, Th.C.border)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", 2, -2); b.icon:SetPoint("BOTTOMRIGHT", -2, 2)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.strike = Th.Fill(b, Th.C.muted, "OVERLAY"); b.strike:SetHeight(2)
    b.strike:SetPoint("LEFT", 2, 0); b.strike:SetPoint("RIGHT", -2, 0)
    b.rankBg = Th.Fill(b, { 0, 0, 0, 0.75 }, "OVERLAY")
    b.rank = Th.Text(b, "")
    b.rank:SetPoint("BOTTOMRIGHT", -1, 1)
    b.rankBg:SetPoint("TOPLEFT", b.rank, "TOPLEFT", -1, 1); b.rankBg:SetPoint("BOTTOMRIGHT", b.rank, "BOTTOMRIGHT", 1, -1)
    b:SetScript("OnEnter", showTip)
    b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    return b
end

-- compare style; a `build` cell shows the build's rank and has no glow (missing points: red edge only)
local function paintCell(b, c)
    local C = Th.C
    b.data = c
    local edge, rc, text = C.border, C.muted, string.format("%d/%d", c.have, c.max)
    local dim = c.have == 0
    if c.build then
        text, dim = string.format("%d/%d", c.want or 0, c.max), (c.want or 0) == 0
        if not dim then rc = C.gold end
    end
    if c.state == "need" then edge, rc = C.red, (c.build and C.gold or C.red); if not c.build then text = string.format("%d/%d", c.have, c.want) end
    elseif c.state == "extra" then edge, rc, dim = C.muted, C.muted, true; if not c.build then text = string.format("%d/%d", c.have, c.want) end
    elseif c.state == "ok" then
        if c.have >= c.max then edge, rc = C.green, C.green else edge, rc = C.gold, C.gold end
    end
    if b.SetBackdropBorderColor then b:SetBackdropBorderColor(edge[1], edge[2], edge[3], 1) end
    b.icon:SetDesaturated(dim)
    b.icon:SetAlpha((c.state == "none" and 0.4) or (dim and 0.75) or 1)
    Th.SetColor(b.rank, rc); b.rank:SetText(text)
    if c.state == "need" and not c.build then b.glow:Show() else b.glow:Hide() end
    if c.state == "extra" then b.strike:Show() else b.strike:Hide() end
end

-- the three trees of your class on `parent` (Gear > Talents and the guild Talents page). Returns a view: v.grid (the frame to
-- anchor), v.Set(grid data from TL.Grid / TL.BuildGrid), v.Highlight(talent name or nil), v.Rows() (most rows of a tree).
-- Every cell exists from the start (no frames created later, e.g. in combat); cells re-lay on resize.
function TL.NewTrees(parent)
    local v = { cells = {}, heads = {} }
    local g = _G.CreateFrame("Frame", nil, parent)
    v.grid = g
    local lay = TL.Layout(playerClass()) or {}
    for t = 1, 3 do
        v.heads[t] = { name = Th.Heading(g, nil, 12), pts = Th.Text(g, "", Th.C.gold) }
        v.cells[t] = {}
        for i = 1, #(lay[t] and lay[t].talents or {}) do v.cells[t][i] = newCell(g) end
    end
    function v.Rows()
        local rows = 1
        for _, tr in ipairs(lay) do rows = math.max(rows, tr.rows) end
        return rows
    end
    function v.Layout()
        if not v.data then return end
        local w, h = tonumber(g:GetWidth()) or 0, tonumber(g:GetHeight()) or 0
        if w <= 0 or h <= 0 then return end
        local rows = 1
        for _, tr in ipairs(v.data) do rows = math.max(rows, tr.rows) end
        local cs = TL.CellSize(w, h, rows)
        local colW = (w - 2 * TL.GAP) / 3
        for t = 1, 3 do
            local cx = (t - 1) * (colW + TL.GAP)
            local x0 = cx + math.floor((colW - 4 * cs) / 2)
            local hd = v.heads[t] -- name left, points right, over the whole column (long names need more than 4 small cells)
            if hd then hd.name:SetPoint("TOPLEFT", g, "TOPLEFT", cx, 0); hd.pts:SetPoint("TOPRIGHT", g, "TOPLEFT", cx + colW, -2) end
            for _, b in ipairs(v.cells[t] or {}) do
                local c = b.data
                if c then
                    b:SetSize(cs - 4, cs - 4)
                    b:SetPoint("TOPLEFT", g, "TOPLEFT", x0 + (c.col - 1) * cs + 2, -(TL.HEAD + (c.row - 1) * cs + 2))
                end
            end
        end
    end
    function v.Set(data)
        v.data = data
        for t, tr in ipairs(data or {}) do
            local hd = v.heads[t]
            if hd then
                hd.name:SetText(tr.name)
                local build = tr.cells[1] and tr.cells[1].build
                if build then hd.pts:SetText(Th.Hex(Th.C.gold, tr.want or 0))
                else hd.pts:SetText(Th.Hex(Th.C.gold, tr.have) .. (tr.want and Th.Hex(Th.C.muted, " / " .. tr.want) or "")) end
            end
            for i, b in ipairs(v.cells[t] or {}) do
                local c = tr.cells[i]
                if c then
                    if not b.iconSet then b.icon:SetTexture(icon(c, t, i)); b.iconSet = true end
                    paintCell(b, c); b:Show()
                else b.data = nil; b:Hide() end
            end
        end
        v.Layout()
    end
    function v.Highlight(name)
        for _, list in ipairs(v.cells) do
            for _, b in ipairs(list) do b.mark:SetShown(name ~= nil and b.data ~= nil and b.data.name == name) end
        end
    end
    g:SetScript("OnSizeChanged", Guard("Talents.OnSizeChanged", v.Layout))
    return v
end

local function placeGrid()
    local bottom = T.adv and TL.BOTTOM_ADV or TL.BOTTOM
    for _, f in ipairs({ T.grid, T.list }) do
        f:ClearAllPoints(); f:SetPoint("TOPLEFT", 0, -TOP); f:SetPoint("BOTTOMRIGHT", 0, bottom)
    end
end

local function head(cur, rec, from, n)
    local C = Th.C
    if not rec then
        T.head:SetText(L["Your talents"])
        T.sub:SetText(L["To see what to take next, import a plan from wowsim.torpor.dk (Import/Export page), or paste a talent string under Advanced below."])
        return
    end
    local name, rank = TL.NextTalent(cur, rec)
    if name then T.head:SetText(string.format(L["Next talent to take: %s (rank %d)"], Th.Hex(C.red, name), rank))
    elseif n == 0 then T.head:SetText(L["Your talents match the recommended build."])
    else T.head:SetText(L["Nothing missing: the faded talents are extra points the build does not use."]) end
    T.sub:SetText(string.format(L["You: %s   Recommended: %s (%s)   %s"], Th.Hex(C.gold, TL.PointsText(cur)), Th.Hex(C.gold, TL.PointsText(rec)),
        from == "plan" and L["from the plan"] or L["pasted"],
        n == 0 and Th.Hex(C.green, L["no points differ"]) or Th.Hex(C.red, string.format(L["%d points differ"], n))))
end

function TL.TabRefresh()
    if not T.grid then return end
    local cur = ns.CollectTalents and ns.CollectTalents() or ""
    local rec, from = TL.Recommended()
    T.cur = cur
    T.mine:SetText(cur)
    local n = rec and TL.DiffPoints(cur, rec) or 0
    head(cur, rec, from, n)
    local data = TL.Grid(cur, rec, playerClass())
    if data then
        T.list:Hide(); T.grid:Show()
        T.view.Set(data)
    else -- no layout data for the class: the plain list of differing talents
        T.grid:Hide(); T.list:Show()
        local lines, tn = {}, trees()
        for i, d in ipairs(rec and TL.Diff(cur, rec) or {}) do
            if i > 16 then lines[#lines + 1] = L["(more)"]; break end
            lines[#lines + 1] = string.format("%s: %s  %s", tn[d.tree] or tostring(d.tree), d.name,
                Th.Hex(d.have < d.want and Th.C.red or Th.C.muted, string.format("%d/%d", d.have, d.want)))
        end
        T.list:SetText(table.concat(lines, "\n"))
    end
end

local function build(pane)
    T.head = Th.Heading(pane, nil, 13); T.head:SetPoint("TOPLEFT", 0, -2); T.head:SetPoint("RIGHT", 0, 0)
    T.sub = Th.Text(pane, "", Th.C.muted); T.sub:SetPoint("TOPLEFT", 0, -22); T.sub:SetPoint("RIGHT", 0, 0)
    if T.sub.SetWordWrap then T.sub:SetWordWrap(true) end
    T.view = TL.NewTrees(pane)
    T.grid = T.view.grid
    T.list = Th.Text(pane, ""); T.list:SetJustifyV("TOP")

    -- Advanced: the raw strings, collapsed by default
    local adv = _G.CreateFrame("Frame", nil, pane)
    adv:SetPoint("BOTTOMLEFT", 0, BTN_H + 6); adv:SetPoint("BOTTOMRIGHT", 0, BTN_H + 6); adv:SetHeight(ADV_H); adv:Hide()
    local ml = Th.Text(adv, L["Your talents (Ctrl-C)"], Th.C.muted); ml:SetPoint("TOPLEFT", 0, -6); ml:SetWidth(150)
    local mine = _G.CreateFrame("EditBox", nil, adv, "InputBoxTemplate")
    mine:SetSize(300, 20); mine:SetPoint("TOPLEFT", 158, -2); mine:SetAutoFocus(false)
    mine:SetScript("OnTextChanged", function(self, user) if user then self:SetText(T.cur or "") end end) -- read-only
    mine:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    T.mine = mine
    local pl = Th.Text(adv, L["Paste recommended talents"], Th.C.muted); pl:SetPoint("TOPLEFT", 0, -32); pl:SetWidth(150)
    local paste = _G.CreateFrame("EditBox", nil, adv, "InputBoxTemplate")
    paste:SetSize(220, 20); paste:SetPoint("TOPLEFT", 158, -28); paste:SetAutoFocus(false)
    local use = Th.Button(adv, L["Use"], 50, function()
        if TL.SetRecommended(paste:GetText()) then paste:SetText(""); paste:ClearFocus(); T.msg:SetText(""); TL.TabRefresh()
        else T.msg:SetText(Th.Hex(Th.C.red, L["Not a talent string (digits 0-5, trees joined by -)"])) end
    end, true, 20)
    use:SetPoint("LEFT", paste, "RIGHT", 8, 0)
    use.tip = L["Compare your talents with this string instead of the plan's"]
    local plan = Th.Button(adv, L["Use plan"], 70, function() TL.SetRecommended(""); T.msg:SetText(""); TL.TabRefresh() end, false, 20)
    plan:SetPoint("LEFT", use, "RIGHT", 4, 0)
    plan.tip = L["Forget the pasted string and compare with the imported plan's talents"]

    local tog = Th.Button(pane, L["Advanced: copy/paste talent string"], 230, function()
        T.adv = not T.adv
        if T.adv then adv:Show() else adv:Hide() end
        placeGrid()
        T.view.Layout()
    end, false, BTN_H)
    tog:SetPoint("BOTTOMLEFT", 0, 0)
    tog.tip = L["Show your talent string to copy, and a box to paste a recommended one"]
    T.msg = Th.Text(pane, ""); T.msg:SetPoint("LEFT", tog, "RIGHT", 8, 0); T.msg:SetPoint("RIGHT", pane, "RIGHT", 0, 0)
    placeGrid()
end

-- live count in the page list: points that differ from the recommended build
local function count()
    local rec = TL.Recommended()
    if not rec then return "" end
    local n = TL.DiffPoints(ns.CollectTalents and ns.CollectTalents() or "", rec)
    return n > 0 and n or ""
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    f:RegisterEvent("CHARACTER_POINTS_CHANGED")
    f:SetScript("OnEvent", Guard("Talents.OnEvent", function() if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end end))
end
local U = ns.UI
if U and U.AddTab and Th then U.AddTab("talents", L["Talents"], build, TL.TabRefresh, count) end
