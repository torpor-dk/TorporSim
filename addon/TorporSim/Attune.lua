-- TorporSim: attunement and key progress, exported in TSIM-CHAR1 as `attune: { <chain id>: { done, step, of, next? } }` and shown in
-- the "Attunements" tab. step = steps done (of = all steps on your side; a key-only chain has 1); next = quest id of the first step
-- not done. A chain counts as done when its last quest is done or you carry its key item (GetItemCount with bank, keyring included).
-- Quest ids and names: OneForAll by Smoergi (GPL-3.0-or-later) Data/RaidAttunements.lua, Data/DungeonKeys.lua and
-- Data/Dungeons/*.lua, from QuestieDB Forever (GPL-3). Naxxramas 9121/9122/9123 (one per Argent Dawn standing) are the quests
-- OneForAll's Data/QuestPins.lua lists before "Echoes of War". Every client call is under pcall; no quest API = no `attune` field.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local A = {}
ns.Attune = A

local NS = ns.NoSecret or function(v) return v end -- secret values read as absent
local Safe = ns.Safe or tonumber

-- steps: { quest id (or a list: any one of them), name, side ("A"/"H", nil = both) }; how: the key item's source, for key-only chains
A.CHAINS = {
    { id = "onyxia", name = "Onyxia's Lair", item = 16309, steps = { -- Drakefire Amulet
        { 4182, "Dragonkin Menace", "A" }, { 4183, "The True Masters", "A" }, { 4184, "The True Masters", "A" },
        { 4185, "The True Masters", "A" }, { 4186, "The True Masters", "A" }, { 4223, "The True Masters", "A" },
        { 4224, "The True Masters", "A" }, { 4241, "Marshal Windsor", "A" }, { 4242, "Abandoned Hope", "A" },
        { 4264, "A Crumpled Up Note", "A" }, { 4282, "A Shred of Hope", "A" }, { 4322, "Jail Break!", "A" },
        { 6402, "Stormwind Rendezvous", "A" }, { 6403, "The Great Masquerade", "A" }, { 6501, "The Dragon's Eye", "A" },
        { 6502, "Drakefire Amulet", "A" },
        { 4903, "Warlord's Command", "H" }, { 4941, "Eitrigg's Wisdom", "H" }, { 4974, "For The Horde!", "H" },
        { 6566, "What the Wind Carries", "H" }, { 6567, "The Champion of the Horde", "H" }, { 6568, "The Testament of Rexxar", "H" },
        { 6569, "Oculus Illusions", "H" }, { 6570, "Emberstrife", "H" }, { 6582, "The Test of Skulls, Scryer", "H" },
        { 6583, "The Test of Skulls, Somnus", "H" }, { 6584, "The Test of Skulls, Chronalis", "H" },
        { 6585, "The Test of Skulls, Axtroz", "H" }, { 6601, "Ascension...", "H" }, { 6602, "Blood of the Black Dragon Champion", "H" },
    } },
    { id = "mc", name = "Molten Core", steps = { { 7848, "Attunement to the Core" } } },
    { id = "ubrs", name = "Upper Blackrock Spire", item = 12344, steps = { -- Seal of Ascension
        { 4742, "Seal of Ascension" }, { 4743, "Seal of Ascension" } } },
    { id = "bwl", name = "Blackwing Lair", steps = { { 7761, "Blackhand's Command" } } },
    { id = "scholo", name = "Scholomance", item = 13704, steps = { -- Skeleton Key
        { 5066, "A Call to Arms: The Plaguelands!", "A" }, { 5092, "Clear the Way", "A" }, { 5097, "All Along the Watchtowers", "A" },
        { 5533, "Scholomance", "A" }, { 5537, "Skeletal Fragments", "A" }, { 5538, "Mold Rhymes With...", "A" },
        { 5801, "Fire Plume Forged", "A" }, { 5803, "Araj's Scarab", "A" }, { 5505, "The Key to Scholomance", "A" },
        { 5093, "A Call to Arms: The Plaguelands!", "H" }, { 5096, "Scarlet Diversions", "H" }, { 5098, "All Along the Watchtowers", "H" },
        { 838, "Scholomance", "H" }, { 964, "Skeletal Fragments", "H" }, { 5514, "Mold Rhymes With...", "H" },
        { 5802, "Fire Plume Forged", "H" }, { 5804, "Araj's Scarab", "H" }, { 5511, "The Key to Scholomance", "H" },
    } },
    { id = "strat", name = "Stratholme", item = 12382, steps = {}, how = "Key to the City: Magistrate Barthilas drops it" },
    { id = "dm", name = "Dire Maul", item = 18249, steps = {}, how = "Crescent Key: Pusillin drops it in Dire Maul East" },
    { id = "naxx", name = "Naxxramas", steps = { { { 9121, 9122, 9123 }, "The Dread Citadel - Naxxramas" } } },
    -- WoW: Forever's new dungeons. Blizzard ("Explore the New Dungeons of World of Warcraft: Forever") names the City of Dalaran
    -- attunement's first quests; the rest of both chains, the ids and the Krol'dok Compound Key chain are from QuestieDB Forever.
    -- No item for Dalaran: the Dalaran Sewer Key is handed out mid-chain, so only the last quest counts.
    { id = "dalaran", name = "City of Dalaran", steps = {
        { 92432, "An Alarming Request", "A" }, { 92458, "Heart of Disruption", "A" }, { 92459, "Friend of the Kirin Tor", "A" },
        { 544, "Prison Break In", "H" }, { 93680, "Key to the City", "H" }, { 545, "Dalaran Patrols", "H" },
        { 92434, "Blood in the Streets", "H" }, { 96984, "Heart of Disruption", "H" }, { 97287, "Shrewd Negotiations", "H" },
    } },
    { id = "kroldok", name = "Krol'dok Stronghold", item = 267089, steps = { -- Krol'dok Compound Key
        { 94980, "Krol'dok Moulding", "A" }, { 94981, "Key Ingredients", "A" },
        { 94973, "Krol'dok Moulding", "H" }, { 94974, "Key Ingredients", "H" },
    } },
}
-- the chains that exist on WoW: Forever (Blizzard's raid overview, 20 Oct 2026: no Molten Core, Blackwing Lair or Naxxramas).
-- The others keep their data but are not shown, exported or probed.
A.FOREVER = { onyxia = true, ubrs = true, scholo = true, strat = true, dm = true, dalaran = true, kroldok = true }

local function first(q) if type(q) == "table" then return q[1] end return q end

-- chain progress for side "A"/"H"; done(questId) and has(itemId) -> bool. nil when the chain has only steps of a side and the
-- side is unknown. -> { done, step, of, next?, nextText? }
function A.Progress(c, side, done, has)
    local steps, skipped = {}, 0
    for _, s in ipairs(c.steps) do
        if not s[3] or s[3] == side then steps[#steps + 1] = s else skipped = skipped + 1 end
    end
    if #steps == 0 and (skipped > 0 or not c.item) then return nil end
    local function ok(s)
        if type(s[1]) == "table" then for _, q in ipairs(s[1]) do if done(q) then return true end end return false end
        return done(s[1]) and true or false
    end
    local of = math.max(#steps, 1)
    if (c.item and has(c.item)) or (#steps > 0 and ok(steps[#steps])) then return { done = true, step = of, of = of } end
    local n, nxt = 0, nil
    for _, s in ipairs(steps) do if ok(s) then n = n + 1 elseif not nxt then nxt = s end end
    return { done = false, step = n, of = of, next = nxt and first(nxt[1]), nextText = nxt and nxt[2] or c.how }
end

-- the client's quest-completed reader, or nil when it has none
function A.QuestReader()
    local C = _G.C_QuestLog
    local f = (C and type(C.IsQuestFlaggedCompleted) == "function" and C.IsQuestFlaggedCompleted)
        or (type(_G.IsQuestFlaggedCompleted) == "function" and _G.IsQuestFlaggedCompleted) or nil
    if not f then return nil end
    return function(q) local okc, v = pcall(f, q); return okc and NS(v) and true or false end
end

-- key item carried (bags, bank, keyring)
function A.HasItem(id)
    for _, f in ipairs({ _G.GetItemCount, _G.C_Item and _G.C_Item.GetItemCount }) do
        if type(f) == "function" then
            local okc, n = pcall(f, id, true)
            n = okc and Safe(n) or 0
            if n > 0 then return true end
        end
    end
    return false
end

local function side()
    local okc, f = pcall(_G.UnitFactionGroup, "player")
    f = okc and NS(f)
    return f == "Alliance" and "A" or f == "Horde" and "H" or nil
end
A.Side = side

-- -> { [id] = { done, step, of, next?, nextText? } } for every chain, or nil when the client cannot tell completed quests
function A.All()
    local done = A.QuestReader()
    if not done then return nil end
    local sd, out = side(), {}
    for _, c in ipairs(A.CHAINS) do if A.FOREVER[c.id] then out[c.id] = A.Progress(c, sd, done, A.HasItem) end end
    return out
end

-- the TSIM-CHAR1 `attune` field (nextText stays in game)
function A.Export()
    local all = A.All()
    if not all then return nil end
    local out = {}
    for id, p in pairs(all) do out[id] = { done = p.done, step = p.step, of = p.of, next = p.next } end
    return next(out) and out or nil
end

-- /tsim probe: quest ids the client has no title for (not on this server, or not cached yet: probe again); nil without a title API
function A.Untitled()
    local C = _G.C_QuestLog
    local f = C and (C.GetTitleForQuestID or C.GetQuestInfo)
    if type(f) ~= "function" then return nil end
    local out = {}
    for _, c in ipairs(A.CHAINS) do
        for _, s in ipairs(A.FOREVER[c.id] and c.steps or {}) do
            for _, q in ipairs(type(s[1]) == "table" and s[1] or { s[1] }) do
                local okc, t = pcall(f, q)
                t = okc and NS(t)
                if type(t) ~= "string" or t == "" then out[#out + 1] = q end
            end
        end
    end
    return out
end

---------------------------------------------------------------- tab
-- a chain row expands (click) into its next steps (Way.lua); click a step = waypoint, shift-click = select, "Way all" = the
-- selected steps (or every shown step when none is selected)
local T = { rows = {}, open = {}, sel = {} }
A.Tab = T

local TH = ns.Theme
-- step row layout (px): [indent: pick mark] [step text, wraps] gap [zone / coords column]. CHAR_W: a generous average glyph width
-- of the small game font, so the estimated line never runs past its column.
A.ROW_H, A.CHAR_W, A.INDENT, A.GAP, A.WHERE_W, A.MAX_LINES = 32, 6, 22, 10, 132, 2
-- pure: column positions and the step text's lines for a row `w` px wide -> { textX, textW, whereX, whereW, lines, cut }
-- (cut: the text did not fit in MAX_LINES and the last line ends in "..."; the tooltip shows it whole)
function A.StepLayout(w, text)
    local whereW = A.WHERE_W
    local textX = A.INDENT
    local textW = math.max(40, w - textX - A.GAP - whereW - 4)
    local n = math.max(4, math.floor(textW / A.CHAR_W))
    local lines = TH.Wrap(text or "", n)
    local cut = #lines > A.MAX_LINES
    if cut then
        local rest = table.concat(lines, " ", A.MAX_LINES)
        for i = #lines, A.MAX_LINES, -1 do lines[i] = nil end
        lines[A.MAX_LINES] = TH.Fit(rest, n)
        if lines[A.MAX_LINES] == rest then lines[A.MAX_LINES] = TH.Fit(rest .. "...", n) end
    end
    return { textX = textX, textW = textW, whereX = textX + textW + A.GAP, whereW = whereW, lines = lines, cut = cut, chars = n }
end

local function rowWidth(b)
    local w = b.GetWidth and tonumber(b:GetWidth())
    return (w and w > 100) and w or 524
end

local function render(b, i)
    local r = T.rows[i]
    b.row = r
    local step = r.g ~= nil
    for _, k in ipairs({ "mark", "text", "where" }) do if step then b[k]:Show() else b[k]:Hide() end end
    for _, k in ipairs({ "name", "sub", "prog", "bar" }) do if step then b[k]:Hide() else b[k]:Show() end end
    if step then
        local g = r.g
        local lay = A.StepLayout(rowWidth(b), L[g.text])
        b.mark:SetText(T.sel[g.key] and TH.Hex("red", "[x]") or TH.Hex("muted", "[ ]"))
        b.text:SetText(table.concat(lay.lines, "\n"))
        local where = ns.Way and ns.Way.Where(g) or ""
        local zone, coords = where:match("^(.-) (%-?[%d%.]+, .*)$")
        b.where:SetText(TH.Hex("muted", (zone or where) .. (coords and ("\n" .. coords) or "")))
        b.tip = L[g.text] .. "\n" .. where
        return
    end
    local p = r.p
    b.tip = nil
    b.name:SetText((p.done and "" or TH.Hex("muted", T.open[r.c.id] and "- " or "+ ")) .. L[r.c.name])
    b.prog:SetText(p.done and TH.Hex("green", L["Done"]) or TH.Hex("gold", string.format("%d/%d", p.step, p.of)))
    b.bar:Set(p.step, p.of)
    if p.done then b.sub:SetText("")
    else
        b.sub:SetText(TH.Hex("muted", L["Next:"] .. " ") .. L[p.nextText or "?"] .. (p.next and TH.Hex("muted", " (" .. p.next .. ")") or ""))
    end
end

-- the visible step rows' guide entries
function T.Shown()
    local out = {}
    for _, r in ipairs(T.rows) do if r.g then out[#out + 1] = r.g end end
    return out
end

function T.Selected()
    local out = {}
    for _, g in ipairs(T.Shown()) do if T.sel[g.key] then out[#out + 1] = g end end
    return out
end

function T.Click(r, shift)
    if not r then return end
    if r.g then
        if shift then T.sel[r.g.key] = not T.sel[r.g.key] or nil; return A.TabRefresh() end
        if ns.Way then ns.Way.Set({ r.g }) end
        return
    end
    if r.p.done then return end
    T.open[r.c.id] = not T.open[r.c.id] or nil
    A.TabRefresh()
end

function T.WayAll()
    if not ns.Way then return end
    local l = T.Selected()
    ns.Way.Set(#l > 0 and l or T.Shown())
end

function A.TabRefresh()
    local all = A.All()
    T.rows = {}
    local sd = side()
    for _, c in ipairs(A.CHAINS) do
        local p = all and all[c.id]
        if p then
            T.rows[#T.rows + 1] = { c = c, p = p }
            if T.open[c.id] and ns.Way then
                for _, g in ipairs(ns.Way.Guide(c, p, sd)) do T.rows[#T.rows + 1] = { g = g } end
            end
        end
    end
    if not T.list then return end
    T.note:SetText(all and L["Click an attunement for its next steps; click a step to put the game's map pin on it, Shift-click to pick several."]
        or L["This client cannot tell completed quests (/tsim probe)."])
    if T.nextBtn then T.nextBtn:SetEnabled(ns.Way and ns.Way.cur ~= nil or false) end
    T.list.update(#T.rows)
end

-- live count: "done/total" attunements on your side
function A.Count()
    local all = A.All()
    if not all then return "" end
    local d, n = 0, 0
    for _, p in pairs(all) do n = n + 1; if p.done then d = d + 1 end end
    return d .. "/" .. n
end

local function build(pane)
    local h = TH.Heading(pane, L["Attunements"], 14); h:SetPoint("TOPLEFT", 2, -2)
    local way = TH.Button(pane, L["Way all"], 80, function() T.WayAll(); A.TabRefresh() end, true)
    way:SetPoint("TOPRIGHT", 0, 0)
    way.tip = L["Puts the game's own map pin (with the distance arrow) on the first selected step, or the first shown step, and queues the rest. The next one is pinned when you get there, turn its quest in, or click Next waypoint. No addon needed; TomTom only when the pin is not available."]
    local nx = TH.Button(pane, L["Next waypoint"], 104, function() if ns.Way then ns.Way.Next() end; A.TabRefresh() end)
    nx:SetPoint("RIGHT", way, "LEFT", -6, 0)
    nx.tip = L["Move the map pin to the next queued step now"]
    T.nextBtn = nx
    T.note = TH.Text(pane, "", TH.C.muted); T.note:SetPoint("TOPLEFT", 2, -26); T.note:SetPoint("RIGHT", pane, "RIGHT", 0, 0)
    T.list = ns.Panels.NewList(pane, "TorporSimAttuneScroll", 9, A.ROW_H, function(p)
        local b = _G.CreateFrame("Button", nil, p)
        b:SetHeight(A.ROW_H)
        local hl = TH.Fill(b, { 1, 1, 1, 0.06 }, "HIGHLIGHT"); hl:SetAllPoints()
        local rule = TH.Fill(b, TH.C.border); rule:SetHeight(1); rule:SetPoint("BOTTOMLEFT"); rule:SetPoint("BOTTOMRIGHT")
        -- chain row: name / next step on two lines, progress number and bar at the right
        b.name = TH.Text(b, "", TH.C.text, true); b.name:SetPoint("TOPLEFT", 4, -3); b.name:SetPoint("RIGHT", -80, 0)
        b.name:SetWordWrap(false)
        b.sub = TH.Text(b, ""); b.sub:SetPoint("TOPLEFT", 16, -18); b.sub:SetPoint("RIGHT", -80, 0); b.sub:SetWordWrap(false)
        b.prog = TH.Text(b, ""); b.prog:SetPoint("TOPRIGHT", -4, -4); b.prog:SetJustifyH("RIGHT")
        b.bar = TH.Bar(b, 70, 4); b.bar:SetPoint("TOPRIGHT", -4, -20)
        -- step row: pick mark, wrapped text in its column, zone and coordinates in their own right column
        b.mark = TH.Text(b, ""); b.mark:SetPoint("TOPLEFT", 4, -3)
        b.text = TH.Text(b, ""); b.text:SetPoint("TOPLEFT", A.INDENT, -3)
        b.text:SetPoint("RIGHT", b, "RIGHT", -(A.WHERE_W + A.GAP + 4), 0); b.text:SetWordWrap(false)
        b.where = TH.Text(b, ""); b.where:SetPoint("TOPRIGHT", -4, -3); b.where:SetWidth(A.WHERE_W); b.where:SetWordWrap(false)
        b:SetScript("OnClick", function(self) T.Click(self.row, _G.IsShiftKeyDown and _G.IsShiftKeyDown()) end)
        b:SetScript("OnEnter", function(self)
            local G = _G.GameTooltip
            if not (G and self.tip) then return end
            G:SetOwner(self, "ANCHOR_RIGHT"); G:AddLine(self.tip, 1, 1, 1, true)
            G:AddLine(L["Click: map pin here. Shift-click: pick for Way all."], 0.6, 0.63, 0.68, true); G:Show()
        end)
        b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
        return b
    end, render, 0, -52, 524).fill(22, 0)
end

local U = ns.UI
if U and U.AddTab and ns.Panels and ns.Panels.NewList then U.AddTab("attune", L["Attunements"], build, A.TabRefresh, A.Count) end
