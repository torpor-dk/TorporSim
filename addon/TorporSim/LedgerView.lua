-- TorporSim: Market tab > "Ledger" (owner 2026-12-09) and the "Mail Collected" popup, over ns.Ledger's records.
-- Tabs: Recent sales / Recent, all / Still listed / By item / Bought / Profit by method / Mailbox visits / Gold in and out; one range
-- row (Session .. Pick dates) and a Character menu (All characters / each) for all of them; a right panel per tab and a footer.
-- The popup: after taking auction money at the mailbox (when it closes, or when the last AH sale mail is taken); the total counts up
-- over 1.5 s (ease-out), then one built-in coin sound (SOUNDKIT, pcall). Never in combat (it waits), Esc closes it, and the page has
-- switches for the popup and the sound. Patterns after another addon's screenshots; no code, text or sound files taken.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local V = {}
ns.LedgerView = V

local floor, max, min = math.floor, math.max, math.min
local DAY = 86400
local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function now() return num(pc(_G.time)) or os.time() end
local function date(fmt, t) return (_G.date or os.date)(fmt, t) end
local function coin(c) local M = ns.Market; return M and M.Coin and M.Coin(c) or tostring(floor(num(c) or 0)) .. "c" end
local function signed(c) local M = ns.Market; return M and M.Signed and M.Signed(c) or coin(c) end
local GREEN, RED, GOLD, MUTED = { 0.30, 0.86, 0.42 }, { 0.86, 0.10, 0.22 }, { 0.94, 0.73, 0.22 }, { 0.6, 0.63, 0.68 }
local function nameOf(id, fallback)
    local M = ns.Market
    return (id and M and M.RawName and M.RawName(id)) or fallback or (id and ("#" .. id)) or "?"
end
function V.Ago(sec)
    sec = max(0, floor(sec))
    if sec < 3600 then return string.format(L["%dm ago"], max(1, floor(sec / 60))) end
    if sec < DAY then return string.format(L["%dh ago"], floor(sec / 3600)) end
    return string.format(L["%dd ago"], floor(sec / DAY))
end
local function who(c) return tostring(c or "?"):match("^[^-]+") or "?" end

V.TABS = { { "recent", "Recent sales" }, { "all", "Recent, all" }, { "listed", "Still listed" }, { "byitem", "By item" }, { "bought", "Bought" },
    { "method", "Profit by method" }, { "visits", "Mailbox visits" }, { "gold", "Gold in and out" } }

---------------------------------------------------------------- models (pure: tested in tests/ledger_test.lua / ledgerview_test.lua)
-- -> rows {cells = {[col] = text}, sort = {[col] = value}, group?, tip?}, panel lines {{label, value}}, footer
function V.Model(tab, from, to, char, o)
    local G, P = ns.Ledger, ns.PriceHistory
    o = o or {}
    local t = o.now or now()
    local rows, panel, footer = {}, {}, ""
    local function everything()
        local e = G.Everything(from, to, char)
        return {
            { L["Items sold"], tostring(e.sold) }, { L["Expired"], tostring(e.expired) },
            { L["Sell-through"], e.pct and (floor(e.pct * 100 + 0.5) .. "%") or "-" }, { L["Taken in"], coin(e.takenIn) },
            { L["Average per sale"], e.avg and coin(e.avg) or "-" }, { L["Auction cut"], coin(e.cut) }, { L["Profit (est.)"], signed(e.profit) },
            { L["Costed sales"], e.costed .. " / " .. e.sales }, { L["Different items"], tostring(e.items) }, { L["Mailbox read"], tostring(e.read) },
        }
    end
    if tab == "recent" or tab == "all" then
        local list = {}
        for _, s in ipairs(G.Sales(from, to, char)) do
            list[#list + 1] = { t = s.t, id = s.id, what = s.kind == "vendor" and L["Sold to a vendor"] or L["Sold"], q = s.q, amt = s.net, c = s.c, col = GREEN }
        end
        if tab == "all" then
            for _, x in ipairs(P and P.DB().sales or {}) do
                if x.k ~= "sold" and x.at >= from and x.at <= to and (not char or x.c == char) then
                    list[#list + 1] = { t = x.at, id = x.id, name = x.name, what = x.k == "expired" and L["Came back"] or L["Taken down"], q = x.q or 1, c = x.c, col = MUTED }
                end
            end
            for _, b in ipairs(G.DB().bought) do
                if b.t >= from and b.t <= to and (not char or b.c == char) then list[#list + 1] = { t = b.t, id = b.id, name = b.name, what = L["Bought"], q = b.q, amt = -b.paid, c = b.c, col = RED } end
            end
        end
        for _, x in ipairs(list) do
            local hex = string.format("|cff%02x%02x%02x", x.col[1] * 255, x.col[2] * 255, x.col[3] * 255)
            rows[#rows + 1] = { id = x.id, cells = { item = nameOf(x.id, x.name), what = hex .. x.what .. "|r", q = "x" .. x.q, amt = x.amt and (x.amt < 0 and ("-" .. coin(-x.amt)) or coin(x.amt)) or "-",
                char = who(x.c), when = V.Ago(t - x.t) }, sort = { item = nameOf(x.id, x.name), q = x.q, amt = x.amt or 0, when = x.t, char = who(x.c), what = x.what } }
        end
        panel = everything()
        footer = string.format(L["%d entries"], #rows)
    elseif tab == "listed" then
        for aid, x in pairs(P and P.DB().posted or {}) do
            if type(x) == "table" then
                rows[#rows + 1] = { id = x.id, cells = { item = nameOf(x.id, x.name), q = "x" .. (x.q or 1), when = V.Ago(t - (x.at or t)), char = "" },
                    sort = { item = nameOf(x.id, x.name), q = x.q or 1, when = x.at or 0 } }
            end
        end
        panel = everything()
        footer = string.format(L["%d auctions still listed (as last seen at the auction house)"], #rows)
    elseif tab == "byitem" then
        local items = G.ByItem(G.Sales(from, to, char))
        local top = items[1] and items[1]["in"] or 1
        local badge = { "|cffF0B938#1|r", "|cffC7C7CF#2|r", "|cffC8834B#3|r" }
        for _, r in ipairs(items) do
            rows[#rows + 1] = { id = r.id, bar = r["in"] / max(1, top), cells = { rank = badge[r.rank] or ("#" .. r.rank), item = nameOf(r.id, r.name), sold = tostring(r.sold),
                sales = tostring(r.sales), ["in"] = coin(r["in"]), each = coin(r.each), when = V.Ago(t - r.last) },
                sort = { rank = r.rank, item = nameOf(r.id, r.name), sold = r.sold, sales = r.sales, ["in"] = r["in"], each = r.each, when = r.last } }
        end
        panel = everything()
        footer = string.format(L["%d items sold in %s"], #items, o.rangeName or "")
    elseif tab == "bought" then
        local list, s = G.BoughtRows(from, to, char, o.query, function(id) return nameOf(id) end)
        for _, r in ipairs(list) do
            rows[#rows + 1] = { id = r.id, cells = { item = r.name, q = "x" .. r.q, each = coin(r.each), amt = coin(r.paid), char = who(r.c), when = V.Ago(t - r.t) },
                sort = { item = r.name, q = r.q, each = r.each, amt = r.paid, char = who(r.c), when = r.t } }
        end
        panel = { { L["Spent"], coin(s.spent) }, { L["Items bought"], string.format(L["%d in %d buys"], s.items, s.buys) },
            { L["Most bought"], s.most and (nameOf(s.most.id, s.most.name) .. " x" .. s.most.q) or "-" } }
        footer = string.format(L["%d buys"], s.buys)
        rows.cards = panel
    elseif tab == "method" then
        local groups, tot = G.ByMethod(G.Sales(from, to, char))
        for _, g in ipairs(groups) do
            local col = o.collapsed and o.collapsed[g.key]
            rows[#rows + 1] = { group = g.key, cells = { item = (col and "+ " or "- ") .. L[g.label] .. "  |cff9AA0AD" .. string.format(L["%d sold · in %s · cost %s"], g.n, coin(g["in"]), coin(g.cost)) .. "|r",
                amt = signed(g.profit) }, sort = {} }
            if not col then
                for _, it in ipairs(g.items) do
                    rows[#rows + 1] = { id = it.id, cells = { item = "    " .. nameOf(it.id, it.name) .. "  |cff9AA0AD" .. string.format(L["%d sold · in %s · cost %s"], it.n, coin(it["in"]), it.noCost > 0 and "?" or coin(it.cost)) .. "|r",
                        amt = signed(it.profit) }, sort = {} }
                end
            end
        end
        panel = { { L["Crafted"], signed(tot.crafted) }, { L["Flipped"], signed(tot.flipped) }, { L["Vendored"], signed(tot.vendored) }, { L["Farmed"], signed(tot.farmed) },
            { L["Other"], signed(tot.other) }, { L["Profit"], signed(tot.profit) }, { L["Taken in"], coin(tot["in"]) }, { L["Cost"], coin(tot.cost) },
            { L["Sold, no cost known"], tostring(tot.noCost) } }
        footer = string.format(L["%d of %d had no known cost (loot, for example), so everything they brought in counts as profit."], tot.noCost, tot.n)
        rows.fixed = true
    elseif tab == "visits" then
        local list, f = G.Visits(from, to, char)
        for _, v in ipairs(list) do
            local b = G.Best(v)
            local text = string.format(L["Collected %s · %d sales"], coin(v.total), #v.sales) .. (b and (" · " .. L["best"] .. " " .. nameOf(b.id, b.name) .. " " .. coin(b.a)) or "") .. " · " .. who(v.c)
            rows[#rows + 1] = { cells = { item = text, tag = v.isBest and "|cffF0B938" .. L["best haul"] .. "|r" or "", when = V.Ago(t - v.t) }, sort = { when = v.t, amt = v.total }, visit = v }
        end
        panel = everything()
        footer = string.format(L["%d visits · collected %s · best haul %s"], f.n, coin(f.total), f.best and coin(f.best.total) or "-")
    elseif tab == "gold" then
        local tt = G.Totals(from, to, char, o.exact)
        local function side(list, s, sign)
            for _, c in ipairs(list) do
                local v = s[c[1]] or 0
                panel[#panel + 1] = { L[c[2]], v > 0 and ((sign < 0 and "-" or "") .. coin(v)) or "|cff9AA0AD-|r", color = G.COLOR[c[1]] }
            end
        end
        panel[#panel + 1] = { "|cff4CC26A" .. L["Income"] .. "|r", "" }
        side(G.IN, tt["in"], 1)
        panel[#panel + 1] = { "|cffD92B2B" .. L["Spending"] .. "|r", "" }
        side(G.OUT, tt.out, -1)
        panel[#panel + 1] = { L["Net"], signed(tt.net) }
        footer = string.format(L["In %s · out %s · net %s"], coin(tt.inSum), coin(tt.outSum), signed(tt.net))
        rows.totals, rows.line = tt, G.GoldLine(from, to, char)
    end
    return rows, panel, footer
end

-- sorts rows by col (asc / desc); rows without the value last
function V.Sort(rows, col, desc)
    if not col then return rows end
    table.sort(rows, function(a, b)
        local x, y = a.sort and a.sort[col], b.sort and b.sort[col]
        if x == nil or y == nil then return x ~= nil end
        if x == y then return (a.id or 0) < (b.id or 0) end
        if desc then return x > y end
        return x < y
    end)
    return rows
end

V.COLS = {
    recent = { { "item", "Item", 0 }, { "what", "", 90 }, { "q", "Qty", 44 }, { "amt", "Amount", 96 }, { "char", "Character", 80 }, { "when", "When", 62 } },
    listed = { { "item", "Item", 0 }, { "q", "Qty", 50 }, { "when", "Seen", 80 } },
    byitem = { { "rank", "#", 30 }, { "item", "Item", 0 }, { "sold", "Sold", 44 }, { "sales", "Sales", 44 }, { "in", "Taken in", 100 }, { "each", "Each", 80 }, { "when", "Last sold", 70 } },
    bought = { { "item", "Item", 0 }, { "q", "Bought", 50 }, { "each", "Paid each", 86 }, { "amt", "Total", 90 }, { "char", "Character", 80 }, { "when", "When", 62 } },
    method = { { "item", "Item", 0 }, { "amt", "Profit", 90 } },
    visits = { { "item", "Visit", 0 }, { "tag", "", 70 }, { "when", "When", 62 } },
}
V.COLS.all = V.COLS.recent

---------------------------------------------------------------- the page
local function db() local G = ns.Ledger; return G and G.DB() end
function V.Build(parent)
    local Th, Pn, G = ns.Theme, ns.Panels, ns.Ledger
    if not (_G.CreateFrame and Th and Pn and Pn.NewList and G) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetAllPoints()
    local S = { tab = "recent", range = "7d", char = nil, sort = {}, collapsed = {}, query = "" }
    f.S = S
    local RW = 230 -- the right panel
    -- tab row
    local tb, prev = {}, nil
    for i, x in ipairs(V.TABS) do
        local b = Th.Button(f, L[x[2]], 10, function() S.tab = x[1]; f:Refresh() end, false, 20)
        local fs = b:GetFontString(); local w = (fs and tonumber(fs:GetStringWidth()) or 60) + 16
        b:SetWidth(max(60, w))
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 3, 0) else b:SetPoint("TOPLEFT", 4, -4) end
        prev, tb[i] = b, b
    end
    -- range row + character menu
    local rb = {}
    prev = nil
    for i, x in ipairs(G.RANGES) do
        local b = Th.Button(f, L[x[2]], x[1] == "pick" and 76 or 54, function() S.range = x[1]; f:Refresh() end, false, 18)
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 2, 0) else b:SetPoint("TOPLEFT", 4, -28) end
        prev, rb[i] = b, b
    end
    local pickA, pickB
    local function box(anchor, x)
        local ok, eb = pcall(_G.CreateFrame, "EditBox", nil, f, "InputBoxTemplate")
        if not ok then return nil end
        eb:SetSize(78, 18); eb:SetPoint("LEFT", anchor, "RIGHT", x, 0); eb:SetAutoFocus(false)
        eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        eb:SetScript("OnEnterPressed", function(self) self:ClearFocus(); f:Refresh() end)
        return eb
    end
    pickA = box(prev, 10); pickB = pickA and box(pickA, 8)
    if pickA then pickA:SetText(date("%Y-%m-%d", now() - 7 * DAY)); pickB:SetText(date("%Y-%m-%d", now())) end
    local charB = Th.Button(f, "", 150, nil, false, 18); charB:SetPoint("TOPRIGHT", -8, -28)
    local menu = Th.Panel(f); menu:SetFrameStrata("DIALOG"); menu:SetPoint("TOPRIGHT", charB, "BOTTOMRIGHT", 0, -2); menu:SetWidth(150); menu:Hide()
    menu.b = {}
    charB:SetScript("OnClick", function()
        if menu:IsShown() then menu:Hide(); return end
        local list = { false }
        for _, c in ipairs(G.Chars()) do list[#list + 1] = c end
        for i, c in ipairs(list) do
            local b = menu.b[i] or Th.Button(menu, "", 146, nil, false, 18)
            menu.b[i] = b
            b:SetText(c and who(c) or L["All characters"]); b:ClearAllPoints(); b:SetPoint("TOPLEFT", 2, -2 - (i - 1) * 19); b:Show()
            b:SetScript("OnClick", function() S.char = c or nil; menu:Hide(); f:Refresh() end)
        end
        for i = #list + 1, #menu.b do menu.b[i]:Hide() end
        menu:SetHeight(4 + #list * 19); menu:Show()
    end)
    -- search (Bought)
    local ok, search = pcall(_G.CreateFrame, "EditBox", nil, f, "InputBoxTemplate")
    if ok and search then
        search:SetSize(140, 18); search:SetPoint("RIGHT", charB, "LEFT", -10, 0); search:SetAutoFocus(false)
        search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        local n = 0
        search:SetScript("OnTextChanged", function(self) n = n + 1; local me, T = n, _G.C_Timer
            if T and T.After then pcall(T.After, 0.3, function() if me == n then S.query = self:GetText() or ""; f:Paint() end end) end end)
    end
    -- right panel
    local rp = Th.Panel(f); rp:SetPoint("TOPRIGHT", -4, -52); rp:SetPoint("BOTTOMRIGHT", -4, 26); rp:SetWidth(RW)
    local rh = Th.Heading(rp, "", 12); rh:SetPoint("TOPLEFT", 8, -6)
    rp.l, rp.v, rp.sw = {}, {}, {}
    for i = 1, 20 do
        local a = Th.Text(rp, "", Th.C.text); a:SetPoint("TOPLEFT", 18, -8 - 16 * i)
        local b = Th.Text(rp, "", Th.C.text); b:SetPoint("TOPRIGHT", -8, -8 - 16 * i); b:SetJustifyH("RIGHT")
        local sw = Th.Fill(rp, GOLD); sw:SetSize(6, 6); sw:SetPoint("RIGHT", a, "LEFT", -4, 0)
        rp.l[i], rp.v[i], rp.sw[i] = a, b, sw
    end
    -- options (the popup and its sound)
    local optP = Th.Button(rp, "", 104, function() local o = db().opt; o.popup = not o.popup; f:Paint() end, false, 18); optP:SetPoint("BOTTOMLEFT", 6, 6)
    local optS = Th.Button(rp, "", 104, function() local o = db().opt; o.sound = not o.sound; f:Paint() end, false, 18); optS:SetPoint("BOTTOMRIGHT", -6, 6)
    -- footer
    local foot = Th.Text(f, "", Th.C.muted); foot:SetPoint("BOTTOMLEFT", 8, 8); foot:SetPoint("RIGHT", rp, "LEFT", -8, 0); foot:SetWordWrap(false)
    -- the table: header buttons + pooled rows
    local area = _G.CreateFrame("Frame", nil, f)
    area:SetPoint("TOPLEFT", 4, -52); area:SetPoint("BOTTOMRIGHT", rp, "BOTTOMLEFT", -6, 0)
    local hdr = {}
    local rowsData = {}
    local function makeRow(p)
        local r = Th.Row(p, 20)
        r.val:Hide(); r.sub:Hide(); r.icon:Hide(); r.name:Hide()
        r.c = {}
        r.barT = Th.Fill(r, { GOLD[1], GOLD[2], GOLD[3], 0.25 }, "BACKGROUND"); r.barT:Hide()
        r:SetScript("OnClick", function(self)
            local d = self.d
            if d and d.group then S.collapsed[d.group] = not S.collapsed[d.group] or nil; f:Paint() end
        end)
        return r
    end
    local list = Pn.NewList(area, "TorporSimLedgerList", 10, 20, makeRow, function(r, i)
        local d = rowsData[i]
        r.d = d
        local cols = V.COLS[S.tab] or {}
        local W = tonumber(area:GetWidth()) or 500
        local fixed = 0
        for _, c in ipairs(cols) do fixed = fixed + c[3] + 4 end
        local x = 6
        for j, c in ipairs(cols) do
            local t = r.c[j]
            if not t then t = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); t:SetWordWrap(false); r.c[j] = t end
            local w = c[3] > 0 and c[3] or max(80, W - fixed - 30)
            t:ClearAllPoints(); t:SetPoint("LEFT", x, 0); t:SetWidth(w); t:SetJustifyH(c[3] > 0 and j > 1 and "RIGHT" or "LEFT")
            t:SetText(d.cells[c[1]] or ""); t:Show()
            if c[1] == "in" and d.bar then r.barT:ClearAllPoints(); r.barT:SetPoint("LEFT", x, 0); r.barT:SetSize(max(1, w * d.bar), 12); r.barT:Show() elseif c[1] == "in" then r.barT:Hide() end
            x = x + w + 4
        end
        for j = #cols + 1, #r.c do r.c[j]:Hide() end
        if S.tab ~= "byitem" then r.barT:Hide() end
        r.bg:SetShown(d.group and true or false)
        r.tip = d.id and { nameOf(d.id) } or nil
    end, 0, -20, 400).fill(22, 0)
    -- the gold chart (Gold in and out): TOTAL GOLD line on top, stacked day bars below (income up, spending down)
    local chart = _G.CreateFrame("Frame", nil, area)
    chart:SetPoint("TOPLEFT", 0, -4); chart:SetPoint("BOTTOMRIGHT", 0, 0)
    local tex, nt, lines, nl, fss, nf = {}, 0, {}, 0, {}, 0
    local W8 = Th.WHITE8
    local function box(c, a, x, y, w, h)
        nt = nt + 1; local t = tex[nt]
        if not t then t = chart:CreateTexture(nil, "ARTWORK"); tex[nt] = t end
        t:ClearAllPoints(); t:SetTexture(W8); t:SetVertexColor(c[1], c[2], c[3], a); t:SetSize(max(1, w), max(1, h)); t:SetPoint("BOTTOMLEFT", chart, "BOTTOMLEFT", x, y); t:Show()
    end
    local function line(c, x1, y1, x2, y2)
        if type(chart.CreateLine) ~= "function" then return box(c, 1, x2 - 1, y2 - 1, 2, 2) end
        nl = nl + 1; local l = lines[nl]
        if not l then l = chart:CreateLine(nil, "ARTWORK"); lines[nl] = l end
        l:SetThickness(2); l:SetColorTexture(c[1], c[2], c[3], 1); l:SetStartPoint("BOTTOMLEFT", chart, x1, y1); l:SetEndPoint("BOTTOMLEFT", chart, x2, y2); l:Show()
    end
    local function label(text, x, y, anchor)
        nf = nf + 1; local t = fss[nf]
        if not t then t = chart:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); fss[nf] = t end
        t:ClearAllPoints(); t:SetPoint(anchor or "BOTTOMLEFT", chart, "BOTTOMLEFT", x, y); t:SetText(text); t:SetTextColor(MUTED[1], MUTED[2], MUTED[3]); t:Show()
    end
    local function drawChart(rows)
        for i = 1, nt do tex[i]:Hide() end for i = 1, nl do lines[i]:Hide() end for i = 1, nf do fss[i]:Hide() end
        nt, nl, nf = 0, 0, 0
        chart.bars = nil
        local W, Hh = tonumber(chart:GetWidth()) or 500, tonumber(chart:GetHeight()) or 300
        local tt, gl = rows.totals, rows.line or {}
        local topH = floor(Hh * 0.38)
        label(L["TOTAL GOLD"], 4, Hh - 14)
        if #gl > 0 then
            local lo, hi = gl[1].v, gl[1].v
            for _, p in ipairs(gl) do lo, hi = min(lo, p.v), max(hi, p.v) end
            if hi <= lo then hi = lo + 1 end
            local function X(i) return 50 + (i - 1) / max(1, #gl - 1) * (W - 56) end
            local function Y(v) return Hh - topH + 4 + (v - lo) / (hi - lo) * (topH - 24) end
            for i = 2, #gl do line(GOLD, X(i - 1), Y(gl[i - 1].v), X(i), Y(gl[i].v)) end
            if #gl == 1 then box(GOLD, 1, X(1) - 2, Y(gl[1].v) - 2, 4, 4) end
            label(coin(hi), 46, Y(hi) - 6, "BOTTOMRIGHT"); label(coin(lo), 46, Y(lo), "BOTTOMRIGHT")
        end
        label(L["GOLD IN AND OUT"], 4, Hh - topH - 18)
        local days = tt.days
        if #days == 0 then label(L["Nothing recorded in this range yet (from now on)"], W / 2, (Hh - topH) / 2, "CENTER"); return end
        local maxIn, maxOut = 1, 1
        local dayIn, dayOut = {}, {}
        for _, d in ipairs(days) do
            local a, b = 0, 0
            for k, v in pairs(tt.perDay[d]) do if G.ISIN[k] then a = a + v else b = b + v end end
            dayIn[d], dayOut[d] = a, b
            maxIn, maxOut = max(maxIn, a), max(maxOut, b)
        end
        local bh = Hh - topH - 40
        local zero = 16 + bh * maxOut / (maxIn + maxOut)
        local upH, dnH = bh - (zero - 16), zero - 16
        local step = (W - 56) / #days
        box(MUTED, 0.5, 50, zero, W - 56, 1)
        chart.bars = {}
        for i, d in ipairs(days) do
            local x = 50 + (i - 1) * step
            local bw = max(1, min(24, step - 2))
            local up, dn = zero, zero
            for _, c in ipairs(G.IN) do local v = tt.perDay[d][c[1]]; if v then local h = v / (maxIn + maxOut) * bh; box(G.COLOR[c[1]], 0.9, x, up, bw, h); up = up + h end end
            for _, c in ipairs(G.OUT) do local v = tt.perDay[d][c[1]]; if v then local h = v / (maxIn + maxOut) * bh; dn = dn - h; box(G.COLOR[c[1]], 0.9, x, dn, bw, h) end end
            chart.bars[i] = { x = x, w = step, d = d }
            if #days <= 14 or (i - 1) % math.ceil(#days / 10) == 0 then label(date("%d/%m", G.DayStart(d) + 3600), x + bw / 2, 0, "BOTTOM") end
        end
        local _ = upH + dnH
    end
    chart:EnableMouse(true)
    chart:SetScript("OnEnter", function(self) self:SetScript("OnUpdate", function()
        local Gt = _G.GameTooltip
        if not (Gt and self.bars and S.model) then return end
        local cx = _G.GetCursorPosition() / self:GetEffectiveScale() - self:GetLeft()
        for i, b in ipairs(self.bars) do
            if cx >= b.x and cx < b.x + b.w then
                if self.tipI ~= i then
                    self.tipI = i
                    Gt:SetOwner(self, "ANCHOR_CURSOR"); Gt:AddLine(date("%a %d %b", G.DayStart(b.d) + 3600), 1, 1, 1)
                    local pd = S.model.totals.perDay[b.d] or {}
                    for _, c in ipairs(G.IN) do if pd[c[1]] then local k = G.COLOR[c[1]]; Gt:AddDoubleLine(L[c[2]], coin(pd[c[1]]), k[1], k[2], k[3], 1, 1, 1) end end
                    for _, c in ipairs(G.OUT) do if pd[c[1]] then local k = G.COLOR[c[1]]; Gt:AddDoubleLine(L[c[2]], "-" .. coin(pd[c[1]]), k[1], k[2], k[3], 1, 1, 1) end end
                    Gt:Show()
                end
                return
            end
        end
    end) end)
    chart:SetScript("OnLeave", function(self) self:SetScript("OnUpdate", nil); self.tipI = nil; if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    -- the header row (sortable)
    local function header()
        for _, h in ipairs(hdr) do h:Hide() end
        local cols = V.COLS[S.tab]
        if not cols then return end
        local W = tonumber(area:GetWidth()) or 500
        local fixed = 0
        for _, c in ipairs(cols) do fixed = fixed + c[3] + 4 end
        local x = 6
        for j, c in ipairs(cols) do
            local h = hdr[j]
            if not h then
                h = _G.CreateFrame("Button", nil, area)
                h:SetHeight(18)
                h.t = h:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); h.t:SetAllPoints()
                hdr[j] = h
            end
            local w = c[3] > 0 and c[3] or max(80, W - fixed - 30)
            h:ClearAllPoints(); h:SetPoint("TOPLEFT", area, "TOPLEFT", x, 0); h:SetWidth(w)
            local arrow = S.sort[S.tab] and S.sort[S.tab][1] == c[1] and (S.sort[S.tab][2] and " v" or " ^") or ""
            h.t:SetText(L[c[2]] .. arrow); h.t:SetJustifyH(c[3] > 0 and j > 1 and "RIGHT" or "LEFT"); Th.SetColor(h.t, Th.C.gold)
            h:SetScript("OnClick", function()
                if S.tab == "method" then return end
                local cur = S.sort[S.tab]
                S.sort[S.tab] = { c[1], not (cur and cur[1] == c[1] and cur[2]) }
                f:Paint()
            end)
            h:Show()
            x = x + w + 4
        end
    end
    function f:Paint()
        local o = db().opt
        optP:SetText(L["Popup"] .. ": " .. (o.popup and L["on"] or L["off"])); optS:SetText(L["Coin sound"] .. ": " .. (o.sound and L["on"] or L["off"]))
        for i, x in ipairs(V.TABS) do local b = tb[i]; if b.SetBackdropBorderColor then local c = x[1] == S.tab and Th.C.gold or Th.C.border; b:SetBackdropBorderColor(c[1], c[2], c[3], 1) end end
        for i, x in ipairs(G.RANGES) do local b = rb[i]; if b.SetBackdropBorderColor then local c = x[1] == S.range and Th.C.gold or Th.C.border; b:SetBackdropBorderColor(c[1], c[2], c[3], 1) end end
        if pickA then pickA:SetShown(S.range == "pick"); pickB:SetShown(S.range == "pick") end
        if search then search:SetShown(S.tab == "bought") end
        charB:SetText(L["Character"] .. ": " .. (S.char and who(S.char) or L["All characters"]))
        local t = now()
        local pick = pickA and { G.ParseDate(pickA:GetText()), (G.ParseDate(pickB:GetText()) or t) + DAY - 1 }
        local from, to = G.Bounds(S.range, t, G.session, pick)
        local rname
        for _, x in ipairs(G.RANGES) do if x[1] == S.range then rname = L[x[2]] end end
        local rows, panel, footer = V.Model(S.tab, from, to, S.char, { now = t, query = S.query, collapsed = S.collapsed, exact = S.range == "session", rangeName = rname })
        S.model = rows
        local srt = S.sort[S.tab]
        if not rows.fixed then V.Sort(rows, srt and srt[1] or (S.tab == "byitem" and "rank" or "when"), srt == nil and S.tab ~= "byitem" or (srt and srt[2])) end
        local gold = S.tab == "gold"
        chart:SetShown(gold); list.show(not gold)
        if gold then drawChart(rows); for _, h in ipairs(hdr) do h:Hide() end
        else
            header()
            for i = #rowsData, 1, -1 do rowsData[i] = nil end
            for i, r in ipairs(rows) do rowsData[i] = r end
            list.update(#rowsData)
        end
        rh:SetText(gold and L["This range"] or S.tab == "method" and L["Totals"] or S.tab == "bought" and L["Summary"] or L["Everything"])
        for i = 1, 20 do
            local p = panel[i]
            rp.l[i]:SetText(p and p[1] or ""); rp.v[i]:SetText(p and p[2] or "")
            if p and p.color then rp.sw[i]:SetVertexColor(p.color[1], p.color[2], p.color[3], 1); rp.sw[i]:Show() else rp.sw[i]:Hide() end
        end
        foot:SetText(footer)
    end
    function f:Refresh() self:Paint() end
    function f:Tab(k) S.tab = k; self:Paint() end
    V.page = f
    return f
end

---------------------------------------------------------------- the "Mail Collected" popup
local pending
function V.Popup(v)
    if not v then return end
    if pc(_G.InCombatLockdown) then pending = v; return "waiting" end
    local Th, G = ns.Theme, ns.Ledger
    if not (_G.CreateFrame and Th and G) then return nil end
    local f = V.pop
    if not f then
        f = Th.Panel(_G.UIParent, nil, nil, "Frame")
        pcall(f.SetToplevel, f, true)
        f:SetSize(340, 380); f:SetPoint("CENTER", 0, 80); f:SetFrameStrata("DIALOG")
        f:EnableMouse(true); f:SetMovable(true); f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
        _G.TorporSimMailCollected = f
        if _G.UISpecialFrames then table.insert(_G.UISpecialFrames, "TorporSimMailCollected") end -- Esc closes it
        Th.Accent(f, "TOP", 3)
        f.head = Th.Heading(f, "", 13); f.head:SetPoint("TOP", 0, -12)
        f.total = f:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge"); f.total:SetPoint("TOP", 0, -40)
        f.srcH = Th.Section(f, L["Where It Came From"], 12, -84)
        f.bars = {}
        for i = 1, 4 do
            local l = Th.Text(f, "", Th.C.text); l:SetPoint("TOPLEFT", 14, -86 - 18 * i)
            local bar = Th.Fill(f, GOLD); bar:SetHeight(8); bar:SetPoint("LEFT", l, "LEFT", 110, 0)
            local v2 = Th.Text(f, "", Th.C.text); v2:SetPoint("TOPRIGHT", -14, -86 - 18 * i); v2:SetJustifyH("RIGHT")
            f.bars[i] = { l = l, bar = bar, v = v2 }
        end
        f.bestH = Th.Section(f, L["Best Sale"], 12, -176)
        f.best = Th.Text(f, "", Th.C.text, true); f.best:SetPoint("TOPLEFT", 14, -196); f.best:SetPoint("RIGHT", f, "RIGHT", -14, 0); f.best:SetWordWrap(false)
        f.alsoH = Th.Section(f, L["Also Sold"], 12, -220)
        f.also = {}
        for i = 1, 5 do
            local a = Th.Text(f, "", Th.C.text); a:SetPoint("TOPLEFT", 14, -222 - 16 * i); a:SetWidth(200); a:SetWordWrap(false)
            local b = Th.Text(f, "", Th.C.text); b:SetPoint("TOPRIGHT", -14, -222 - 16 * i); b:SetJustifyH("RIGHT")
            f.also[i] = { a = a, b = b }
        end
        f.haul = Th.Text(f, "", Th.C.muted); f.haul:SetPoint("BOTTOMLEFT", 14, 40)
        local see = Th.Button(f, L["See All Visits"], 120, function()
            f:Hide()
            local U = ns.UI
            if U and U.Open then pc(U.Open, "ledger") end
            if V.page then V.page:Tab("visits") end
        end, true, 22)
        see:SetPoint("BOTTOMLEFT", 14, 12)
        local close = Th.Button(f, L["Close"], 80, function() f:Hide() end, false, 22); close:SetPoint("BOTTOMRIGHT", -14, 12)
        f:SetScript("OnHide", function(self) self:SetScript("OnUpdate", nil) end)
        V.pop = f
    end
    f.head:SetText(string.format(L["Mail Collected · %s · %s"], who(v.c), date("%H:%M", v.t)))
    -- sources, biggest first
    local src = {}
    for k, a in pairs(v.src) do src[#src + 1] = { k, a } end
    table.sort(src, function(a, b) return a[2] > b[2] end)
    for i, b in ipairs(f.bars) do
        local s = src[i]
        if s then
            local label
            for _, c in ipairs(G.IN) do if c[1] == s[1] then label = L[c[2]] end end
            b.l:SetText(label or s[1]); b.v:SetText(coin(s[2]))
            local c = G.COLOR[s[1]] or GOLD
            b.bar:SetVertexColor(c[1], c[2], c[3], 1); b.bar:SetWidth(max(1, 110 * s[2] / max(1, v.total))); b.bar:Show()
        else b.l:SetText(""); b.v:SetText(""); b.bar:Hide() end
    end
    local best = G.Best(v)
    f.best:SetText(best and (nameOf(best.id, best.name) .. " x" .. (best.q or 1) .. "   " .. coin(best.a)) or "-")
    local also = {}
    for _, s in ipairs(v.sales) do if s ~= best then also[#also + 1] = s end end
    table.sort(also, function(a, b) return a.a > b.a end)
    for i, r in ipairs(f.also) do local s = also[i]; r.a:SetText(s and (nameOf(s.id, s.name) .. " x" .. (s.q or 1)) or ""); r.b:SetText(s and coin(s.a) or "") end
    local _, foot = G.Visits(0, now())
    f.haul:SetText(L["Best Haul:"] .. " " .. (foot.best and coin(foot.best.total) or coin(v.total)))
    -- count up from 0 over 1.5 s, then the coin sound once
    local counter = G.Counter(v.total, 1.5, G.Ding)
    f.total:SetText(coin(0))
    f:SetScript("OnUpdate", function(self, dt)
        local val = counter.Tick(dt)
        self.total:SetText(coin(val))
        if counter.done then self:SetScript("OnUpdate", nil) end
    end)
    f:Show()
    return f
end

if _G.CreateFrame then
    local ev = _G.CreateFrame("Frame")
    pcall(ev.RegisterEvent, ev, "PLAYER_REGEN_ENABLED")
    ev:SetScript("OnEvent", function() if pending then local v = pending; pending = nil; pcall(V.Popup, v) end end)
end

local U = ns.UI
if U and U.AddTab then
    local pg
    U.AddTab("ledger", L["Ledger"], function(pane) pg = V.Build(pane); if pg then pg:Refresh() end end, function() if pg then pg:Refresh() end end)
end
