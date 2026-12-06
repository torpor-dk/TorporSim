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

-- why the last export is stale: "old" (over 7 days), "level" (dinged since), "gear" (other gear worn) | nil (fresh or never)
function C.Stale(e, nowT)
    if type(e) ~= "table" or not tonumber(e.export) then return nil end
    if (nowT or 0) - e.export > 7 * 86400 then return "old" end
    if tonumber(e.exportLevel) and tonumber(e.level) and e.level > e.exportLevel then return "level" end
    local g = e.exportGear and gearSig()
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
    print("|cff999999" .. L["Your TorporSim export is old — /tsim to refresh the guild site"] .. "|r")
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

---------------------------------------------------------------- tab
local T = { rows = {} }
local function render(b, i)
    local r = T.rows[i]
    local e = r.e
    local cls = (e.class or ""):gsub("^%l", string.upper)
    b.text:SetText(string.format("%s  |cffaaaaaa%s %d %s|r", r.key, e.spec or "", e.level or 0, cls))
    b.right:SetText(string.format(L["ilvl %s · exported %s"], e.ilvl and string.format("%.1f", e.ilvl) or "?", C.Ago(e.export)))
    b.key = r.key
end

function C.TabRefresh()
    if not T.list then return end
    C.Save()
    T.rows = C.Rows()
    T.list.update(#T.rows)
end

local function build(pane)
    local h = pane:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    h:SetPoint("TOPLEFT", 4, -4); h:SetText(L["Every character that ran TorporSim. Right-click a row to forget it."])
    T.list = ns.Panels.NewList(pane, "TorporSimCharsScroll", 14, 20, function(p)
        local b = _G.CreateFrame("Button", nil, p)
        b:SetHeight(20); b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
        b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); b.text:SetPoint("LEFT", 4, 0); b.text:SetJustifyH("LEFT")
        b.right = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); b.right:SetPoint("RIGHT", -4, 0); b.right:SetJustifyH("RIGHT")
        b:SetScript("OnClick", function(self, btn) if btn == "RightButton" then C.Forget(self.key); C.TabRefresh() end end)
        return b
    end, render, 0, -24, 552)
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
if U and U.AddTab and ns.Panels and ns.Panels.NewList then U.AddTab("chars", L["Characters"], build, C.TabRefresh) end
