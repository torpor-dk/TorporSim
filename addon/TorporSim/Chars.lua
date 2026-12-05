-- TorporSim: characters overview (all characters of the account that ran the addon): level, class, spec, average item level and
-- the last export, kept in TorporSimDB.chars["Name-Realm"]. One debounced save (3 s) after the events; nothing on a timer.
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

function C.MarkExport()
    local e = C.Save()
    e.export = pc(_G.time) or 0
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
    for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_LEVEL_UP", "PLAYER_EQUIPMENT_CHANGED", "CHARACTER_POINTS_CHANGED", "PLAYER_LOGOUT" }) do f:RegisterEvent(e) end
    f:SetScript("OnEvent", Guard("Chars.OnEvent", function(_, e)
        if e == "PLAYER_LOGOUT" then return C.Save() end
        local T2 = _G.C_Timer
        if not (T2 and T2.After) then return C.Save() end
        if due then return end
        due = true
        T2.After(3, function() due = false; C.Save() end)
    end))
end
local U = ns.UI
if U and U.AddTab and ns.Panels and ns.Panels.NewList then U.AddTab("chars", L["Characters"], build, C.TabRefresh) end
