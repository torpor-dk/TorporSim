-- TorporSim: Levelling > "Library Books" (owner 2026-12-09). The 40 books "a fine addition to any library's collection": where each
-- one is, and whether you turned it in, carry it (bags / bank), have its quest in your log, or ticked it by hand. Grouped by the
-- turn-in set (quest level 20 / 35 / 45 / 60). Data: the guild pack G.favor.books (tools/build-favor-pack.mjs, QuestieDB spawns).
-- A book without a known spawn says "location not known yet": coordinates are never made up.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local Bk = {}
ns.Books = Bk

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end

---------------------------------------------------------------- status (pure)
-- in priority order; colour and legend text
Bk.STATUS = {
    { "turned", "Turned in", "4CC26A", "its quest is done" },
    { "bag", "Bag", "F0B938", "in your bags: turn it in" },
    { "bank", "Bank", "66B3FF", "in your bank" },
    { "quest", "Quest flagged", "C080FF", "its quest is in your log" },
    { "manual", "Manual", "9AA0AD", "ticked by hand" },
    { "missing", "Missing", "D92B2B", "go and get it" },
}
local STATUS_OF = {}
for i, s in ipairs(Bk.STATUS) do STATUS_OF[s[1]] = s; s.rank = i end
-- e = {done(q), inLog(q), bags(id), total(id) (bags + bank), manual = {[id] = true}} -> status key
function Bk.Status(book, e)
    local q, id = book.q, book.id
    if q and e.done and e.done(q) then return "turned" end
    local b, t = num(e.bags and e.bags(id)) or 0, num(e.total and e.total(id)) or 0
    if b > 0 then return "bag" end
    if t > b then return "bank" end
    if q and e.inLog and e.inLog(q) then return "quest" end
    if e.manual and e.manual[id] then return "manual" end
    return "missing"
end
-- -> {turned, owned (turned in or held or ticked), n, sets = {{set, lvl, n, done}}}
function Bk.Counts(books, status)
    local c, by = { turned = 0, owned = 0, n = 0, sets = {} }, {}
    for _, b in ipairs(books or {}) do
        local s = status[b.id] or "missing"
        c.n = c.n + 1
        if s == "turned" then c.turned = c.turned + 1 end
        local own = s == "turned" or s == "bag" or s == "bank" or s == "manual"
        if own then c.owned = c.owned + 1 end
        local x = by[b.set]
        if not x then x = { set = b.set, lvl = b.lvl, n = 0, done = 0 }; by[b.set] = x; c.sets[#c.sets + 1] = x end
        x.n = x.n + 1
        if own then x.done = x.done + 1 end
    end
    table.sort(c.sets, function(a, b) return (a.set or 0) < (b.set or 0) end)
    return c
end
-- map pins for books: every known spawn, through Way.Set ({map, x, y, text}); -> the number pinned
function Bk.Pins(books)
    local W = ns.Way
    if not (W and W.Set and W.MapByName) then return 0 end
    local out = {}
    for _, b in ipairs(books) do
        for _, sp in ipairs(b.spawns or {}) do
            local map = W.MapByName(sp.zone)
            if map and num(sp.x) and num(sp.y) then out[#out + 1] = { map = map, x = sp.x, y = sp.y, text = b.n } end
        end
    end
    if #out > 0 then W.Set(out) end
    return #out
end

---------------------------------------------------------------- client
local function cdb() if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end local c = _G.TorporSimCharDB; c.books = type(c.books) == "table" and c.books or {}; return c.books end
function Bk.Data() local GD = ns.GD; local d = GD and GD.Data and pc(GD.Data); return type(d) == "table" and type(d.favor) == "table" and d.favor.books or nil end
function Bk.Env()
    local Q, CP = _G.C_QuestLog, ns.Compat
    local count = CP and CP.ItemCount or _G.GetItemCount
    return {
        done = function(q) return (Q and Q.IsQuestFlaggedCompleted and pc(Q.IsQuestFlaggedCompleted, q)) or (pc(_G.IsQuestFlaggedCompleted, q)) end,
        inLog = function(q) local i = Q and Q.GetLogIndexForQuestID and pc(Q.GetLogIndexForQuestID, q); return i and i > 0 end,
        bags = function(id) return pc(count, id, false) end,
        total = function(id) return pc(count, id, true) end,
        manual = cdb(),
    }
end
function Bk.Statuses(books)
    local e, out = Bk.Env(), {}
    for _, b in ipairs(books or {}) do out[b.id] = Bk.Status(b, e) end
    return out
end

---------------------------------------------------------------- the page
function Bk.Build(parent)
    local Th, P = ns.Theme, ns.Panels
    if not (_G.CreateFrame and Th and P and P.NewList) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetAllPoints()
    local S = { rows = {}, set = nil }
    local LW = 250
    local side = Th.Text(f, "", Th.C.text); side:SetPoint("TOPLEFT", 4, -4); side:SetWidth(LW); side:SetJustifyV("TOP"); side:SetSpacing(2)
    local setBtns = {}
    local legend = Th.Text(f, "", Th.C.text); legend:SetWidth(LW); legend:SetJustifyV("TOP"); legend:SetSpacing(2)
    local function makeRow(p)
        local r = Th.Row(p, 24)
        pcall(r.RegisterForClicks, r, "LeftButtonUp", "RightButtonUp")
        r:SetScript("OnClick", function(self, btn)
            local b = self.d and self.d.book
            if not b then return end
            if btn == "RightButton" then cdb()[b.id] = not cdb()[b.id] or nil; f:Refresh() else Bk.Pins({ b }) end
        end)
        r:SetScript("OnEnter", function(self)
            local G = _G.GameTooltip
            if not (G and self.d and self.d.book) then return end
            G:SetOwner(self, "ANCHOR_RIGHT"); pcall(G.SetHyperlink, G, "item:" .. self.d.book.id)
            local sp = self.d.book.spawns and self.d.book.spawns[1]
            if sp and sp.note then G:AddLine(sp.note, 1, 0.82, 0.4, true) end
            G:AddLine(L["Click: map pin and arrow · right-click: tick by hand"], 0.6, 0.63, 0.68, true); G:Show()
        end)
        r:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
        return r
    end
    local function render(r, i)
        local d = S.rows[i]
        r.d = d
        if d.head then
            r.icon:Hide(); r.name:SetText(d.head); Th.SetColor(r.name, Th.C.gold); r.sub:SetText(""); r.val:SetText(d.val or "")
            return
        end
        local st = STATUS_OF[d.status]
        r.icon:Show(); r.icon:SetItem(d.icon or "Interface\\Icons\\INV_Misc_Book_09", 1)
        r.name:SetText(d.book.n); Th.SetColor(r.name, Th.C.text)
        r.sub:SetText(d.where)
        r.val:SetText("|cff" .. st[3] .. L[st[2]] .. "|r")
    end
    local list = P.NewList(f, "TorporSimBooksList", 10, 24, makeRow, render, LW + 16, -4, 520).fill(nil, 30)
    local markB = Th.Button(f, L["Mark all missing in this set"], 200, function()
        local miss = {}
        for _, d in ipairs(S.rows) do if d.book and d.status == "missing" and (not S.set or d.book.set == S.set) then miss[#miss + 1] = d.book end end
        Bk.Pins(miss)
    end, true, 22)
    markB:SetPoint("BOTTOMLEFT", LW + 16, 2)
    local foot = Th.Text(f, "", Th.C.muted); foot:SetPoint("LEFT", markB, "RIGHT", 10, 0); foot:SetPoint("RIGHT", f, "RIGHT", -8, 0); foot:SetWordWrap(false)

    function f.Refresh()
        local ok, err = pcall(function()
            local books = Bk.Data() or {}
            local status = Bk.Statuses(books)
            local c = Bk.Counts(books, status)
            local t = {
                string.format(L["|cffF0B938Turned in|r %d/%d"], c.turned, c.n),
                string.format(L["|cffF0B938Owned or turned in|r %d/%d"], c.owned, c.n), "",
            }
            side:SetText(table.concat(t, "\n"))
            -- set filter buttons under the counts
            for i, x in ipairs(c.sets) do
                local b = setBtns[i]
                if not b then
                    b = Th.Button(f, "", LW, nil, false, 20); setBtns[i] = b
                    b:SetPoint("TOPLEFT", 4, -50 - (i - 1) * 24)
                end
                local set = x.set
                b:SetScript("OnClick", function() S.set = S.set ~= set and set or nil; f:Refresh() end)
                b:SetText(string.format(L["%sSet %d · Level %d   %d/%d|r"], S.set == set and "|cffF0B938" or "|cffFFFFFF", x.set, x.lvl or 0, x.done, x.n))
                b:Show()
            end
            for i = #c.sets + 1, #setBtns do setBtns[i]:Hide() end
            -- legend + help under the sets
            local y = -50 - #c.sets * 24 - 8
            legend:ClearAllPoints(); legend:SetPoint("TOPLEFT", 4, y)
            local lg = {}
            for _, s in ipairs(Bk.STATUS) do lg[#lg + 1] = "|cff" .. s[3] .. L[s[2]] .. "|r  " .. L[s[4]] end
            lg[#lg + 1] = ""; lg[#lg + 1] = "|cffF0B938" .. L["What can I do?"] .. "|r"
            lg[#lg + 1] = L["Click a book for a map pin and the arrow. Pick up the missing ones, then turn each set in at the library quest giver once you reach its level. Right-click marks a book you have dealt with yourself."]
            legend:SetText(table.concat(lg, "\n"))
            -- the list, grouped by set
            local rows = {}
            for _, x in ipairs(c.sets) do
                if not S.set or S.set == x.set then
                    rows[#rows + 1] = { head = string.format(L["Set %d · Level %d"], x.set, x.lvl or 0), val = string.format("%d/%d", x.done, x.n) }
                    for _, b in ipairs(books) do
                        if b.set == x.set then
                            local sp = b.spawns and b.spawns[1]
                            local where = sp and string.format("%s%s %.1f, %.1f%s", L[sp.zone or "?"], sp.sub and (", " .. sp.sub) or "", sp.x, sp.y, #b.spawns > 1 and string.format(L[" (+%d more)"], #b.spawns - 1) or "")
                                or ("|cff9AA0AD" .. L["location not known yet"] .. "|r")
                            local icon = ns.Compat and ns.Compat.ItemInfo and select(10, pc(ns.Compat.ItemInfo, b.id))
                            rows[#rows + 1] = { book = b, status = status[b.id], where = where, icon = icon }
                        end
                    end
                end
            end
            S.rows = rows
            list.update(#rows)
            markB:SetText(S.set and string.format(L["Mark all missing in set %d"], S.set) or L["Mark all missing"])
            foot:SetText(#books == 0 and (ns.GD and ns.GD.INSTALL or L["Install TorporSim_Guild for the book list"]) or L["Book places from OneForAll and QuestieDB"])
        end)
        f.err = not ok and err or nil
    end
    Bk.page = f
    return f
end

---------------------------------------------------------------- wiring
if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    for _, e in ipairs({ "BAG_UPDATE_DELAYED", "QUEST_TURNED_IN", "QUEST_ACCEPTED" }) do pcall(fr.RegisterEvent, fr, e) end
    fr:SetScript("OnEvent", function() if Bk.page and Bk.page:IsVisible() then Bk.page:Refresh() end end)
end
local U = ns.UI
if U and U.AddTab then
    local pg
    U.AddTab("books", L["Library Books"], function(pane) pg = Bk.Build(pane); if pg then pg:Refresh() end end, function() if pg then pg:Refresh() end end)
end
