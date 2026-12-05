-- TorporSim: your talent build vs the recommended one (the plan's `talents`, or a string you paste), with the talents that differ,
-- and talent strings to copy out or paste in. Talent string format: docs/addon-strings.md (one digit per talent, rows then
-- columns, trees joined by "-"). UX inspired by OneForAll by Smoergi.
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

-- talent names per tree in string order (tier, then column), from GetTalentInfo; {} when the client has none
local function names(tab)
    local list = {}
    for i = 1, tonumber((pc(_G.GetNumTalents, tab))) or 0 do
        local name, _, tier, column, _, maxRank = pc(_G.GetTalentInfo, tab, i)
        if name and tier and column then list[#list + 1] = { name = name, tier = tier, column = column, max = maxRank } end
    end
    table.sort(list, function(a, b) if a.tier ~= b.tier then return a.tier < b.tier end return a.column < b.column end)
    return list
end

-- talents that differ: {tree, index, name, have, want, max}
function TL.Diff(cur, rec)
    local a, b, out = split(cur), split(rec), {}
    for t = 1, 3 do
        local x, y = a[t] or "", b[t] or ""
        local nm
        for i = 1, math.max(#x, #y) do
            local have, want = tonumber(x:sub(i, i)) or 0, tonumber(y:sub(i, i)) or 0
            if have ~= want then
                nm = nm or names(t)
                local n = nm[i]
                out[#out + 1] = { tree = t, index = i, name = n and n.name or string.format(L["talent %d"], i), have = have, want = want, max = n and n.max }
            end
        end
    end
    return out
end

local function trees() return ns.Level and ns.Level.Trees and ns.Level.Trees[ns.Level.PlayerClass()] or { "1", "2", "3" } end
function TL.PointsText(s)
    local pts = ns.Level and ns.Level.Points(s) or { 0, 0, 0 }
    return string.format("%d/%d/%d", pts[1], pts[2], pts[3])
end

---------------------------------------------------------------- tab
local T = { diff = {} }

local function render(b, i)
    local d = T.diff[i]
    local tr = trees()[d.tree] or tostring(d.tree)
    local c = d.have < d.want and "|cffff6060" or "|cffaaaaaa"
    b.text:SetText(string.format("%s: %s  %s%d|r -> %d%s", tr, d.name, c, d.have, d.want, d.max and ("/" .. d.max) or ""))
end

function TL.TabRefresh()
    if not T.list then return end
    local cur = ns.CollectTalents and ns.CollectTalents() or ""
    local rec, from = TL.Recommended()
    T.cur = cur
    T.mine:SetText(cur)
    T.you:SetText(string.format(L["You: %s  %s"], TL.PointsText(cur), ns.Level and ns.Level.SpecName and ns.Level.SpecName() or ""))
    if rec then
        T.rec:SetText(string.format(L["Recommended (%s): %s"], from == "plan" and L["from the plan"] or L["pasted"], TL.PointsText(rec)))
        T.diff = TL.Diff(cur, rec)
        T.none:SetText(#T.diff == 0 and L["Your talents match the recommended build."] or "")
    else
        T.rec:SetText(L["No recommended talents: import a plan with them, or paste a talent string below."])
        T.diff = {}; T.none:SetText("")
    end
    T.list.update(#T.diff)
end

local function build(pane)
    T.you = pane:CreateFontString(nil, "OVERLAY", "GameFontNormal"); T.you:SetPoint("TOPLEFT", 4, -4)
    T.rec = pane:CreateFontString(nil, "OVERLAY", "GameFontNormal"); T.rec:SetPoint("TOPLEFT", 4, -22)
    T.none = pane:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); T.none:SetPoint("TOPLEFT", 4, -48)
    T.list = ns.Panels.NewList(pane, "TorporSimTalentScroll", 9, 18, function(p)
        local b = _G.CreateFrame("Frame", nil, p)
        b:SetHeight(18)
        b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); b.text:SetPoint("LEFT", 4, 0); b.text:SetJustifyH("LEFT")
        return b
    end, render, 0, -44, 552)
    local ml = pane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); ml:SetPoint("BOTTOMLEFT", 0, 62); ml:SetText(L["Your talents (Ctrl-C)"])
    local mine = _G.CreateFrame("EditBox", nil, pane, "InputBoxTemplate")
    mine:SetSize(380, 20); mine:SetPoint("BOTTOMLEFT", 6, 40); mine:SetAutoFocus(false)
    mine:SetScript("OnTextChanged", function(self, user) if user then self:SetText(T.cur or "") end end) -- read-only
    mine:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    T.mine = mine
    local pl = pane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); pl:SetPoint("BOTTOMLEFT", 0, 22); pl:SetText(L["Paste recommended talents"])
    local paste = _G.CreateFrame("EditBox", nil, pane, "InputBoxTemplate")
    paste:SetSize(380, 20); paste:SetPoint("BOTTOMLEFT", 6, 0); paste:SetAutoFocus(false)
    local use = _G.CreateFrame("Button", nil, pane, "UIPanelButtonTemplate")
    use:SetSize(70, 22); use:SetPoint("LEFT", paste, "RIGHT", 8, 0); use:SetText(L["Use"])
    use:SetScript("OnClick", function()
        if TL.SetRecommended(paste:GetText()) then paste:SetText(""); paste:ClearFocus(); TL.TabRefresh()
        else T.none:SetText("|cffff4040" .. L["Not a talent string (digits 0-5, trees joined by -)"] .. "|r") end
    end)
    local clear = _G.CreateFrame("Button", nil, pane, "UIPanelButtonTemplate")
    clear:SetSize(80, 22); clear:SetPoint("LEFT", use, "RIGHT", 4, 0); clear:SetText(L["Use plan"])
    clear:SetScript("OnClick", function() TL.SetRecommended(""); TL.TabRefresh() end)
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    f:RegisterEvent("CHARACTER_POINTS_CHANGED")
    f:SetScript("OnEvent", Guard("Talents.OnEvent", function() if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end end))
end
local U = ns.UI
if U and U.AddTab and ns.Panels and ns.Panels.NewList then U.AddTab("talents", L["Talents"], build, TL.TabRefresh) end
