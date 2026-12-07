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
    e.level = tonumber((pc(_G.UnitLevel, "player"))) or e.level
    e.spec = ns.Level and ns.Level.SpecName and ns.Level.SpecName() or e.spec
    e.ilvl = C.ItemLevel() or e.ilvl
    e.seen = pc(_G.time) or e.seen
    d[k] = e
    return e
end

-- at logout: what /tsim all on another character exports for this one (TorporSimCharDB is only loaded for its own character):
-- the TSIM-CHAR1 JSON and the dungeon tracker's run cards and last run (kills, loot feed)
function C.Cache()
    local e = C.Save()
    local ok, json = pcall(function() return ns.BuildExport and ns.BuildExport({}) end)
    if ok and type(json) == "string" then e.charJson = json end
    local c = _G.TorporSimCharDB
    if type(c) == "table" then e.runs, e.run = c.runs, c.run end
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

---------------------------------------------------------------- tab
local TH = ns.Theme
local T = { rows = {} }
-- columns from the right edge of a row: { key, header, width }; Character takes what is left
local COLS = { { "forget", "", 52 }, { "export", "Last export", 150 }, { "ilvl", "Item level", 58 }, { "level", "Level", 38 },
    { "spec", "Spec", 96 } }
local function columns(row, make)
    local x = -4
    local out = {}
    for _, c in ipairs(COLS) do
        if c[1] ~= "forget" then
            local fs = make(c)
            fs:SetPoint("RIGHT", row, "RIGHT", x, 0); fs:SetWidth(c[3] - 6); fs:SetJustifyH("LEFT"); fs:SetWordWrap(false)
            out[c[1]] = fs
        end
        x = x - c[3]
    end
    local name = make({ "name", "Character" })
    name:SetPoint("LEFT", row, "LEFT", 6, 0); name:SetPoint("RIGHT", row, "RIGHT", x - 4, 0); name:SetJustifyH("LEFT")
    name:SetWordWrap(false)
    out.name = name
    return out
end

local function render(b, i)
    local r = T.rows[i]
    local e = r.e
    local nowT = pc(_G.time)
    local mine = r.key == key()
    local full, name, realm = C.DisplayName(e, r.key)
    local cc = TH.ClassColor(e.class)
    b.c.name:SetText("|cff" .. cc.hex .. name .. "|r" .. (realm ~= "" and TH.Hex("muted", "-" .. realm) or "")
        .. (mine and TH.Hex("muted", " " .. L["(this one)"]) or ""))
    b.c.spec:SetText(C.SpecLabel(e.spec))
    b.c.level:SetText(TH.Hex("gold", tonumber(e.level) and tostring(e.level) or "-"))
    b.c.ilvl:SetText(TH.Hex("gold", tonumber(e.ilvl) and string.format("%.1f", e.ilvl) or "-"))
    local cell, why = C.ExportCell(e, nowT, mine)
    b.c.export:SetText(why and TH.Hex("gold", cell) or TH.Hex("muted", cell))
    b.key, b.full = r.key, full
    if mine then b.forget:Hide() else b.forget:Show() end
end

function C.TabRefresh()
    if not T.list then return end
    C.Save()
    T.rows = C.Rows()
    T.list.update(#T.rows)
    if #T.rows == 0 then T.empty:Show() else T.empty:Hide() end
end

local function forget(k)
    C.Forget(k); C.TabRefresh()
    if ns.UI and ns.UI.updateCounts then ns.UI.updateCounts() end
end

local function build(pane)
    local t = TH.Heading(pane, L["Your characters"], 14); t:SetPoint("TOPLEFT", 2, -2)
    local ex = TH.Button(pane, L["Export now"], 110, function()
        local U = ns.UI
        if U and U.Show and U.ExportString then U.Show(U.ExportString(), L["Export to wowsim.torpor.dk"]) end
    end, true)
    ex:SetPoint("TOPRIGHT", 0, 0)
    ex.tip = L["Export this character now and copy the string to wowsim.torpor.dk"]
    local d = TH.Text(pane, L["The last export (gear, spec, level) of every character of yours that ran TorporSim, so the guild site and the addon know your alts. /tsim all exports all of them at once."], TH.C.muted)
    d:SetPoint("TOPLEFT", 2, -26); d:SetPoint("RIGHT", pane, "RIGHT", 0, 0)
    -- column headers
    local head = _G.CreateFrame("Frame", nil, pane)
    head:SetHeight(16); head:SetPoint("TOPLEFT", 0, -56); head:SetPoint("RIGHT", pane, "RIGHT", -22, 0)
    columns(head, function(c) return TH.Text(head, L[c[2]], TH.C.muted) end)
    local rule = TH.Fill(pane, TH.C.border); rule:SetHeight(1)
    rule:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, 0); rule:SetPoint("TOPRIGHT", head, "BOTTOMRIGHT", 0, 0)
    T.empty = TH.Text(pane, L["No characters yet: export one with /tsim and it shows up here."], TH.C.muted, true)
    T.empty:SetPoint("TOPLEFT", 6, -80); T.empty:Hide()
    T.list = ns.Panels.NewList(pane, "TorporSimCharsScroll", 12, 20, function(p)
        local b = _G.CreateFrame("Button", nil, p)
        b:SetHeight(20); b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        local hl = TH.Fill(b, { 1, 1, 1, 0.06 }, "HIGHLIGHT"); hl:SetAllPoints()
        b.c = columns(b, function() return TH.Text(b, "") end)
        b.forget = TH.Button(b, L["Forget"], 48, function(self) forget(self:GetParent().key) end, false, 16)
        b.forget:SetPoint("RIGHT", -2, 0)
        b.forget.tip = L["Forget this character (it comes back when it runs TorporSim again)"]
        b:SetScript("OnClick", function(self, btn) if btn == "RightButton" then forget(self.key) end end)
        b:SetScript("OnEnter", function(self)
            local G = _G.GameTooltip
            if not (G and self.full) then return end
            G:SetOwner(self, "ANCHOR_RIGHT"); G:AddLine(self.full, 1, 1, 1)
            G:AddLine(L["Right-click or Forget: remove from the list"], 0.6, 0.63, 0.68); G:Show()
        end)
        b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
        return b
    end, render, 0, -76, 524).fill(22, 0)
end

---------------------------------------------------------------- events
if _G.CreateFrame then
    local f, due = _G.CreateFrame("Frame"), false
    for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_LEVEL_UP", "PLAYER_EQUIPMENT_CHANGED", "CHARACTER_POINTS_CHANGED", "PLAYER_LOGOUT",
        "PLAYER_REGEN_ENABLED" }) do f:RegisterEvent(e) end
    f:SetScript("OnEvent", Guard("Chars.OnEvent", function(_, e)
        if e == "PLAYER_LOGOUT" then return C.Cache() end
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
