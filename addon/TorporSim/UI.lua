-- TorporSim UI: main window (tabs the player can hide and reorder per character, scale, size, Esc), /tsim slash, minimap
-- button, options. UX inspired by OneForAll by Smoergi (per-character tab visibility/order, lazy tabs, deferred in combat).
-- UI.lua may be loaded standalone (track_test), so it uses the global TorporSim and creates ns.L itself.
TorporSim = TorporSim or {}
local ns = TorporSim
local UI = {}
ns.UI = UI
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L

local DEFAULTS = { tab = "gear", onlyUpgrades = true, hideOwned = false, paperdoll = true, bags = false,
  tip = "on", minimap = true, dirty = false, questReward = true, nudge = true }
-- fills missing ui keys (ns.Migrate does the same on ADDON_LOADED; this covers tests and late callers)
local function ui()
  TorporSimDB = TorporSimDB or {}
  local u = TorporSimDB.ui
  if type(u) ~= "table" then u = {}; TorporSimDB.ui = u end
  for k, v in pairs(DEFAULTS) do if u[k] == nil then u[k] = v end end
  if u.expanded == nil then u.expanded = {} end
  return u
end
UI.Opt = ui -- Plugin.lua's OneForAll settings page reads and writes the same TorporSimDB.ui
local function plan() return TorporSimDB and TorporSimDB.plan end
-- per character (SavedVariablesPerCharacter): tabs = {key = false} hidden tabs, tabOrder = {keys}, lastTab
local function char()
  if type(TorporSimCharDB) ~= "table" then TorporSimCharDB = {} end
  return TorporSimCharDB
end
local function inCombat() return InCombatLockdown and InCombatLockdown() end
local function fire(e) if ns.Fire then ns.Fire(e) end end

-- default tab order; "liste": the drop-list tab key, kept for saved ui.tab. "io" (Import/Export + options) is always shown, last.
local ORDER = { where = 0, level = 1, gsets = 1.5, bis = 2, gear = 3, ["liste"] = 4, chars = 5, sets = 5.2, rep = 5.4, squests = 5.6, talents = 6, attune = 7, orders = 8, market = 60, stats = 60.5, ledger = 60.6, crafts = 61, proflevel = 62, shopping = 63, browse = 64, favor = 65, sell = 66, books = 0.5, io = 99 }
local tabs = {}       -- key -> {label, build, refresh, pane, built}
local tabBtns = {}    -- index -> sidebar page button
local current         -- selected tab key
local needsRefresh = false
local mode = "export"
local pawnText = ""

-- all tab keys in the player's order (saved order first, then the default order; io last)
local function allKeys()
  local pos = {}
  for i, k in ipairs(type(char().tabOrder) == "table" and char().tabOrder or {}) do pos[k] = i end
  local ks = {}
  for k in pairs(tabs) do ks[#ks + 1] = k end
  table.sort(ks, function(a, b)
    if (a == "io") ~= (b == "io") then return b == "io" end
    local pa, pb = pos[a], pos[b]
    if pa and pb then return pa < pb end
    if pa or pb then return pa ~= nil end
    if (ORDER[a] or 50) ~= (ORDER[b] or 50) then return (ORDER[a] or 50) < (ORDER[b] or 50) end
    return a < b
  end)
  return ks
end
function UI.IsTabVisible(key)
  if key == "io" then return true end
  local h = char().tabs
  return not (type(h) == "table" and h[key] == false)
end
-- visible tab keys in order (the tab bar)
local function sortedKeys()
  local ks = {}
  for _, k in ipairs(allKeys()) do if UI.IsTabVisible(k) then ks[#ks + 1] = k end end
  return ks
end
UI.TabKeys, UI.AllTabKeys = sortedKeys, allKeys

-- top tabs: pages grouped by what the player is doing (layout pattern after OneForAll / Keep or Toss; no code or art taken).
-- A page in no group, and Import/Export, sit under Settings. Hiding/reordering pages (the Pages box) still works inside a group.
UI.GROUPS = {
  { id = "gear", label = "Gear", icon = "gear", keys = { "level", "gsets", "bis", "gear", "liste", "talents", "chars", "sets", "rep", "squests" } },
  { id = "level", label = "Levelling", icon = "levelling", keys = { "where", "glevel", "gtalents", "books" } },
  { id = "dungeons", label = "Dungeons & Raids", icon = "dungeons", keys = { "gdungeons", "attune" } },
  { id = "guild", label = "Guild", icon = "guild", keys = { "gchat", "orders", "gcalendar", "gchallenges", "gachievements" } },
  { id = "market", label = "Market", icon = "market", keys = { "john", "market", "stats", "ledger", "browse", "cheap", "shopping", "favor", "sell", "farms", "crafts", "proflevel" } },
  { id = "more", label = "Settings", icon = "settings", keys = { "io" } },
}
local GROUP_OF = {}
for _, g in ipairs(UI.GROUPS) do for _, k in ipairs(g.keys) do GROUP_OF[k] = g.id end end
function UI.GroupOf(key) return GROUP_OF[key] or "more" end
-- visible page keys of one top tab, in the player's order
function UI.GroupKeys(gid)
  local out = {}
  for _, k in ipairs(sortedKeys()) do if UI.GroupOf(k) == gid then out[#out + 1] = k end end
  return out
end

local function shown() return UI.frame and UI.frame:IsShown() end

-- "Plan: Maltahl · Enhancement · imported 2026-12-05" (no "?" for missing parts; no date when the plan has none)
function UI.PlanLine(meta)
  if type(meta) ~= "table" then return L["No plan imported - open Import/Export"] end
  local parts = {}
  for _, v in ipairs({ meta.char, meta.spec }) do if type(v) == "string" and v ~= "" and v ~= "?" then parts[#parts + 1] = v end end
  local s = L["Plan"] .. ": " .. (#parts > 0 and table.concat(parts, " · ") or L["unnamed"])
  if type(meta.at) == "string" and meta.at ~= "" and meta.at ~= "?" then s = s .. " · " .. string.format(L["imported %s"], meta.at) end
  return s
end

local function refreshChrome()
  if UI.updateCounts then UI.updateCounts() end
  if not UI.header then return end
  local p = plan()
  if not p or not p.meta then
    UI.header:SetText(L["No plan imported - open Import/Export"]); UI.warn:SetText("")
    UI.footer:SetText(""); return
  end
  UI.header:SetText(UI.PlanLine(p.meta))
  local me = UnitName and UnitName("player")
  local want = (p.meta.char or ""):match("^[^-]+")
  if me and want and want ~= "?" and me ~= want then UI.warn:SetText(string.format(L["This plan was made for %s"], p.meta.char)) else UI.warn:SetText("") end
  if ui().dirty then
    UI.footer:SetText(L["Your gear has changed - export again"]); UI.footer:SetTextColor(1, 0.82, 0)
  else
    local at = p.meta.at
    UI.footer:SetText((type(at) == "string" and at ~= "" and at ~= "?") and string.format(L["Data from %s"], at) or "")
    UI.footer:SetTextColor(0.6, 0.63, 0.68)
  end
end

local function refresh()
  refreshChrome()
  local t = current and tabs[current]
  if t and t.built and t.refresh then t.refresh() end
  needsRefresh = false
end
function UI.Refresh() if shown() then refresh() else needsRefresh = true end end

-- export / import tab -------------------------------------------------------
local function setStatus(text, r, g, b)
  if UI.status then UI.status:SetText(text); UI.status:SetTextColor(r, g, b) end
end

local function setMode(m)
  mode = m
  if not UI.hint then return end
  if m == "import" then
    UI.hint:SetText(L["Paste the plan string (TSIM-PLAN1) from wowsim.torpor.dk (Ctrl-V)"]); UI.importBtn:Show()
    if UI.title then UI.title:SetText(L["TorporSim: Import plan from wowsim.torpor.dk"]) end
  elseif m == "order" then
    UI.hint:SetText(L["Paste order strings (TSIM-ORDER1) from aggro.torpor.dk > Orders (Ctrl-V)"]); UI.importBtn:Show()
    if UI.title then UI.title:SetText(L["TorporSim: Load orders from aggro.torpor.dk"]) end
  else
    UI.hint:SetText(L["Copy this string (Ctrl-C) and paste it on wowsim.torpor.dk > Import > Addon"]); UI.importBtn:Hide()
    if UI.title then UI.title:SetText(L["Export to wowsim.torpor.dk"]) end
  end
end

-- the TSIM-CHAR1 string (docs/addon-strings.md); bags (and the cached bank) are always included
local function buildExport(o)
  ui().dirty = false
  refreshChrome()
  if not ns.BuildExport then return L["Export is not loaded"] end
  local json = ns.BuildExport(o or {})
  if ns.Chars and ns.Chars.MarkExport then ns.Chars.MarkExport(json) end
  return ns.PackString and ns.PackString("TSIM-CHAR1", json) or json
end
UI.ExportString = buildExport

local function exportNow()
  setMode("export"); setStatus("", 1, 1, 1)
  UI.edit:SetText(buildExport()); UI.edit:SetFocus(); UI.edit:HighlightText()
end

local function checkbox(parent, label, x, y, get, set)
  local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  cb:SetSize(22, 22); cb:SetPoint("TOPLEFT", x, y)
  local fs = ns.Theme.Text(parent, label)
  fs:SetPoint("LEFT", cb, "RIGHT", 2, 0); fs:SetPoint("RIGHT", parent, "RIGHT", 0, 0); fs:SetWordWrap(false)
  cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
  return cb, get
end

local function toggleMinimap(v)
  local u = ui()
  if v == nil then v = not (u.minimap ~= false) end
  u.minimap = v
  if UI.button then if v then UI.button:Show() else UI.button:Hide() end
  elseif v and UI.MinimapButton and Minimap then UI.MinimapButton() end
  return v
end
UI.SetMinimap = toggleMinimap

-- layout: "Export / import" on top (buttons + hint, the copy box stretching with the window, status + Import); below it a fixed
-- 176 px options area in two columns (fits the 546 x 354 px minimum pane): sheet/bags and reminders left, tooltip, Pawn string
-- and diagnostics right
local OPT_H = 176
local function buildIO(pane)
  local T = ns.Theme
  T.Section(pane, L["Export / import"], 0, 0)
  local mx = T.Button(pane, L["Export"], 90, exportNow, true); mx:SetPoint("TOPLEFT", 0, -18)
  mx.tip = L["Build the export string for wowsim.torpor.dk"]
  local mi = T.Button(pane, L["Import"], 90, function() UI.ShowImport() end); mi:SetPoint("LEFT", mx, "RIGHT", 6, 0)
  mi.tip = L["Paste a plan string (TSIM-PLAN1) from wowsim.torpor.dk"]

  UI.hint = T.Text(pane, "", T.C.muted)
  UI.hint:SetPoint("LEFT", mi, "RIGHT", 10, 0); UI.hint:SetPoint("RIGHT", pane, "RIGHT", 0, 0)

  local box = T.Panel(pane, T.C.bg, T.C.border)
  box:SetPoint("TOPLEFT", 0, -46); box:SetPoint("BOTTOMRIGHT", 0, OPT_H + 28)
  local sf = CreateFrame("ScrollFrame", "TorporSimScroll", box, "UIPanelScrollFrameTemplate")
  sf:SetPoint("TOPLEFT", 6, -6); sf:SetPoint("BOTTOMRIGHT", -26, 6)
  local eb = CreateFrame("EditBox", nil, sf)
  eb:SetMultiLine(true); eb:SetFontObject("ChatFontNormal"); eb:SetWidth(500); eb:SetAutoFocus(false)
  eb:SetScript("OnEscapePressed", function() if UI.frame then UI.frame:Hide() end end)
  sf:SetScrollChild(eb)
  local function fitBox(_, w) if tonumber(w) and w > 50 then eb:SetWidth(w) end end -- the text wraps at the box's width
  if sf.HookScript then sf:HookScript("OnSizeChanged", fitBox) else sf:SetScript("OnSizeChanged", fitBox) end
  UI.edit = eb

  local ib = T.Button(pane, L["Import"], 90, nil, true); ib:SetPoint("BOTTOMRIGHT", 0, OPT_H + 2)
  UI.status = T.Text(pane, "", T.C.text, true)
  UI.status:SetPoint("BOTTOMLEFT", 0, OPT_H + 8); UI.status:SetPoint("RIGHT", ib, "LEFT", -8, 0); UI.status:SetWordWrap(false)
  ib:SetScript("OnClick", function()
    local text = UI.edit:GetText() or ""
    if mode == "order" or text:find("TSIM-ORDER1:", 1, true) then -- order strings from aggro.torpor.dk (Orders.lua)
      if not ns.Orders then return setStatus(L["Not loaded"], 1, 0.2, 0.2) end
      local ok, msg = ns.Orders.Import(text)
      if not ok then return setStatus(msg, 1, 0.2, 0.2) end
      setStatus(msg, 0.2, 1, 0.2); UI.edit:SetText("")
      if tabs.orders then UI.Open("orders") end
      return
    end
    if not ns.ImportPlan then return setStatus(L["Import is not loaded"], 1, 0.2, 0.2) end
    local ok, msg = ns.ImportPlan(UI.edit:GetText())
    if ok then
      setStatus(msg, 0.2, 1, 0.2); UI.edit:SetText("")
      refresh(); if tabs.gear then UI.Open("gear") end
    else setStatus(msg, 1, 0.2, 0.2) end -- pasted text stays so it can be fixed
  end)
  UI.importBtn = ib

  -- options area: two columns
  local left = CreateFrame("Frame", nil, pane)
  left:SetPoint("BOTTOMLEFT", 0, 0); left:SetPoint("TOPRIGHT", pane, "BOTTOM", -8, OPT_H - 6)
  local right = CreateFrame("Frame", nil, pane)
  right:SetPoint("BOTTOMRIGHT", 0, 0); right:SetPoint("TOPLEFT", pane, "BOTTOM", 8, OPT_H - 6)

  -- options: only write TorporSimDB.ui and fire OPTIONS
  local function opt(parent, key, label, y, onSet)
    return (checkbox(parent, label, 0, y, nil, function(v) ui()[key] = v; if onSet then onSet(v) end; fire("OPTIONS") end))
  end
  T.Section(left, L["Character sheet and bags"], 0, 0)
  UI.optPaper = opt(left, "paperdoll", L["Show on character sheet"], -16)
  UI.optBags = opt(left, "bags", L["Mark in bags"], -38)
  UI.optQuest = opt(left, "questReward", L["Mark best quest reward"], -60)
  T.Section(left, L["Reminders and minimap"], 0, -90)
  UI.optNudge = opt(left, "nudge", L["Old export reminder"], -106)
  UI.optMap = opt(left, "minimap", L["Show minimap button"], -128, toggleMinimap)

  -- tooltip: a segmented choice, the active one crimson
  T.Section(right, L["Tooltip"], 0, 0)
  local tipBtns, prev = {}, nil
  local function paintTips(active)
    for _, t in ipairs(tipBtns) do
      local on = t[1] == active
      T.Backdrop(t[2], on and T.C.red or T.C.panel2, on and T.C.gold or T.C.border)
      local fs = t[2].GetFontString and t[2]:GetFontString()
      if fs and fs.SetTextColor then T.SetColor(fs, on and T.C.white or T.C.text) end
    end
  end
  for i, o in ipairs({ { "on", L["On"] }, { "upgrades", L["Only upgrades"] }, { "off", L["Off"] } }) do
    local b = T.Button(right, o[2], i == 2 and 104 or 56, function()
      ui().tip = o[1]
      paintTips(o[1])
      fire("OPTIONS")
    end, false, 20)
    if prev then b:SetPoint("LEFT", prev, "RIGHT", 2, 0) else b:SetPoint("TOPLEFT", 0, -18) end
    tipBtns[#tipBtns + 1] = { o[1], b }; prev = b
  end
  tipBtns[1][2].tip = L["Item tooltips show the plan's rank and EP gain"]
  tipBtns[2][2].tip = L["Only items that would be an upgrade get a tooltip line"]
  tipBtns[3][2].tip = L["No TorporSim lines in item tooltips"]
  UI.tipBtns = tipBtns

  T.Section(right, L["Pawn string"], 0, -48)
  local pb = CreateFrame("EditBox", nil, right, "InputBoxTemplate")
  pb:SetHeight(20); pb:SetPoint("TOPLEFT", 6, -64); pb:SetPoint("RIGHT", right, "RIGHT", 0, 0); pb:SetAutoFocus(false)
  pb:SetScript("OnTextChanged", function(self, user) if user then self:SetText(pawnText) end end) -- read-only
  pb:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
  pb.tip = L["Pawn string (Ctrl-C)"]
  UI.pawn = pb

  T.Section(right, L["Diagnostics"], 0, -94)
  local pr = T.Button(right, L["Probe"], 64, function() UI.Show(UI.Probe()) end, false, 20); pr:SetPoint("TOPRIGHT", 0, -110)
  pr.tip = L["Which game APIs this client has (for bug reports)"]
  UI.mana = T.Text(right, "", T.C.muted)
  UI.mana:SetPoint("LEFT", right, "TOPLEFT", 0, -120); UI.mana:SetPoint("RIGHT", pr, "LEFT", -6, 0); UI.mana:SetWordWrap(false)

  UI.ioRefresh = function()
    local uu = ui()
    UI.optPaper:SetChecked(uu.paperdoll); UI.optBags:SetChecked(uu.bags); UI.optMap:SetChecked(uu.minimap ~= false)
    UI.optQuest:SetChecked(uu.questReward ~= false); UI.optNudge:SetChecked(uu.nudge ~= false)
    paintTips(uu.tip)
    pawnText = (plan() and plan().pawn) or ""; pb:SetText(pawnText)
    local log = ns.Track and ns.Track.Log and ns.Track.Log() or {}
    local oom = 0
    for _, e in ipairs(log) do if e.oomAt then oom = oom + 1 end end
    UI.mana:SetText(string.format(L["Recent fights: %d, OOM in %d"], #log, oom))
  end
  setMode(mode)
end

-- window ----------------------------------------------------------------------
-- layout (px): title bar, left page list (sidebar), content. Panes fill the content area and reflow when the window is resized.
local BANNER_H, TABROW_H, GROUP_H = 58, 30, 38 -- banner header, top tab row, the sub-menu's group heading
local TITLE_H, SIDE_W, HEAD_H, FOOT_H, PAGE_H = BANNER_H + TABROW_H, 160, 40, 24, 26
local groupBtns = {} -- top tab buttons, in UI.GROUPS order
UI.SIDE_W = SIDE_W
local function th() return ns.Theme end
local select
local function setActive()
  for _, b in ipairs(tabBtns) do
    local on = b.key == current
    local T = th()
    if T then
      local c = on and T.C.panel2 or T.C.panel
      b.bg:SetVertexColor(c[1], c[2], c[3], on and 0.85 or 0.2)
      T.SetColor(b.label, on and T.C.gold or T.C.text)
    end
    if on then b.mark:Show() else b.mark:Hide() end
  end
  local g = current and UI.GroupOf(current)
  for _, b in ipairs(groupBtns) do
    local on, T = b.gid == g, th()
    if T then
      T.Backdrop(b, on and T.C.panel2 or { T.C.panel[1], T.C.panel[2], T.C.panel[3], 0.8 }, on and T.C.gold or T.C.border)
      T.SetColor(b.label, on and T.C.gold or T.C.text)
    end
    if on then b.under:Show() else b.under:Hide() end
  end
end

select = function(key, noExport)
  if not tabs[key] then key = "io" end
  if not tabs[key].built and inCombat() then -- building frames waits for the end of combat
    UI.pendingTab = key
    if UI.header then UI.header:SetText(L["TorporSim: this tab opens after combat"]) end
    return
  end
  if UI.title then UI.title:SetText(L["TorporSim"]) end
  local u = ui()
  for k, t in pairs(tabs) do if t.pane then t.pane:Hide() end end
  local t = tabs[key]
  if not t.pane then
    t.pane = CreateFrame("Frame", nil, UI.frame)
    t.pane:SetPoint("TOPLEFT", SIDE_W + 12, -(TITLE_H + HEAD_H + 4)); t.pane:SetPoint("BOTTOMRIGHT", -12, FOOT_H + 4)
  end
  if not t.built then -- stays unbuilt (retried on next open) if build errors
    local ok, err = pcall(t.build, t.pane)
    t.built = ok
    if not ok and _G.geterrorhandler then _G.geterrorhandler()(err) end
  end
  t.pane:Show()
  local regroup = not current or UI.GroupOf(current) ~= UI.GroupOf(key)
  current = key; u.tab = key; char().lastTab = key
  if type(char().groupTab) ~= "table" then char().groupTab = {} end
  char().groupTab[UI.GroupOf(key)] = key
  if regroup and UI.layoutTabs then UI.layoutTabs() end
  setActive()
  if key == "io" then
    UI.ioRefresh()
    if not noExport and mode == "export" then exportNow() end
  end
  refresh()
end

-- live count after a page name ("9/16", "3"): the tab's count function, never an error
local function countOf(k)
  local f = tabs[k] and tabs[k].count
  if not f then return "" end
  local ok, v = pcall(f)
  return ok and v ~= nil and tostring(v) or ""
end
UI.CountOf = countOf

-- the count column takes room from the label only while it has text (a page without a count gets the whole row)
local function setCount(b, txt)
  b.count:SetText(txt)
  b.label:ClearAllPoints(); b.label:SetPoint("LEFT", b.hasIcon and 30 or 12, 0); b.label:SetPoint("RIGHT", txt ~= "" and -44 or -8, 0)
end
UI.NAV_CHARS = { counted = 12, plain = 17 } -- label length that fits the 150 px list at 12 px type (tests check every page)

function UI.updateCounts()
  for _, b in ipairs(tabBtns) do if b:IsShown() and b.key then setCount(b, countOf(b.key)) end end
end

local function pageButton(parent, i)
  local T = th()
  local b = CreateFrame("Button", "TorporSimFrameTab" .. i, parent)
  b:SetHeight(PAGE_H)
  b:SetPoint("TOPLEFT", 4, -GROUP_H - 6 - (i - 1) * (PAGE_H + 2)); b:SetPoint("TOPRIGHT", -4, -GROUP_H - 6 - (i - 1) * (PAGE_H + 2))
  b.bg = T.Fill(b, T.C.panel, "BACKGROUND"); b.bg:SetAllPoints()
  local hl = T.Fill(b, { 1, 1, 1, 0.06 }, "HIGHLIGHT"); hl:SetAllPoints()
  b.mark = T.Accent(b, "LEFT", 3); b.mark:Hide()
  b.icon = b:CreateTexture(nil, "ARTWORK"); b.icon:SetSize(18, 18); b.icon:SetPoint("LEFT", 8, 0); b.icon:Hide()
  b.label = T.Text(b, "", T.C.text, true); b.label:SetPoint("LEFT", 12, 0); b.label:SetPoint("RIGHT", -44, 0)
  b.label:SetWordWrap(false)
  b.count = T.Text(b, "", T.C.gold); b.count:SetPoint("RIGHT", -8, 0); b.count:SetJustifyH("RIGHT"); b.count:SetWidth(40)
  b:SetScript("OnEnter", function(self) -- the full page name, for any label the list cuts short
    local g = _G.GameTooltip
    if g and self.key and tabs[self.key] and #tostring(tabs[self.key].label) > 11 then g:SetOwner(self, "ANCHOR_RIGHT"); g:AddLine(tabs[self.key].label, 1, 1, 1); g:Show() end
  end)
  b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
  return b
end

-- a top tab: icon + label, gold edge and a crimson underline when active; opens the page last used in that group
local function groupButton(parent, g)
  local T = th()
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetHeight(TABROW_H - 4)
  b.icon = b:CreateTexture(nil, "ARTWORK"); b.icon:SetSize(16, 16); b.icon:SetPoint("LEFT", 8, 0); b.icon:SetTexture(T.MEDIA .. "page_" .. g.icon .. ".tga")
  b.label = T.Text(b, L[g.label], T.C.text, true); b.label:SetPoint("LEFT", b.icon, "RIGHT", 6, 0)
  b.under = T.Fill(b, T.C.red, "OVERLAY"); b.under:SetHeight(2); b.under:SetPoint("BOTTOMLEFT", 6, 1); b.under:SetPoint("BOTTOMRIGHT", -6, 1); b.under:Hide()
  local hl = T.Fill(b, { 1, 1, 1, 0.06 }, "HIGHLIGHT"); hl:SetAllPoints()
  local tw = tonumber(b.label.GetStringWidth and b.label:GetStringWidth())
  b:SetWidth(math.floor((tw or (#L[g.label] * 7)) + 40))
  b.gid = g.id
  b:SetScript("OnClick", function()
    local keys = UI.GroupKeys(g.id)
    local last = type(char().groupTab) == "table" and char().groupTab[g.id]
    local pick = keys[1]
    for _, k in ipairs(keys) do if k == last then pick = k end end
    if pick then select(pick) end
  end)
  return b
end

local function layoutTabs()
  local f = UI.frame
  if not f then return end
  -- top tabs: only groups with a visible page
  local prev
  for i, g in ipairs(UI.GROUPS) do
    local b = groupBtns[i] or groupButton(UI.tabrow, g)
    groupBtns[i] = b
    b:ClearAllPoints()
    if #UI.GroupKeys(g.id) > 0 then
      if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("LEFT", UI.tabrow, "LEFT", 0, 0) end
      b:Show(); prev = b
    else b:Hide() end
  end
  -- sub-menu: the current group's heading and pages
  local gid = UI.GroupOf(current or ui().tab)
  if #UI.GroupKeys(gid) == 0 then gid = UI.GroupOf(sortedKeys()[1] or "io") end
  for _, g in ipairs(UI.GROUPS) do
    if g.id == gid and UI.groupHead then
      UI.groupHead.icon:SetTexture(th().MEDIA .. "page_" .. g.icon .. ".tga"); UI.groupHead.label:SetText(L[g.label])
    end
  end
  local keys = UI.GroupKeys(gid)
  for i = #keys + 1, #tabBtns do tabBtns[i]:Hide(); tabBtns[i].key = nil end
  for i, k in ipairs(keys) do
    local b = tabBtns[i] or pageButton(UI.side, i)
    tabBtns[i] = b
    b.key = k
    local ic = th().PageIcon(k)
    b.hasIcon = ic ~= nil
    if ic then b.icon:SetTexture(ic); b.icon:Show() else b.icon:Hide() end
    b.label:SetText(tabs[k].label); setCount(b, countOf(k)); b:Show()
    b:SetScript("OnClick", function() select(k) end)
  end
  setActive()
end
UI.layoutTabs = layoutTabs

-- count: optional function -> short text shown after the page name (live count), e.g. "9/16"
function UI.AddTab(key, label, build, refreshFn, count)
  tabs[key] = { label = label, build = build, refresh = refreshFn, count = count }
  if UI.frame then layoutTabs() end
end

function UI.SetTabVisible(key, on)
  if key == "io" or not tabs[key] then return end
  local c = char()
  if type(c.tabs) ~= "table" then c.tabs = {} end
  if on then c.tabs[key] = nil else c.tabs[key] = false end
  layoutTabs()
  if not on and current == key and UI.frame then select(sortedKeys()[1] or "io", true) end
  if UI.tabsRefresh then UI.tabsRefresh() end
end

-- move a tab one place up (dir -1) or down (+1) among the movable tabs; the order is saved per character
function UI.MoveTab(key, dir)
  local list = {}
  for _, k in ipairs(allKeys()) do if k ~= "io" then list[#list + 1] = k end end
  local i
  for j, k in ipairs(list) do if k == key then i = j end end
  local j = i and i + dir
  if not i or j < 1 or j > #list then return end
  list[i], list[j] = list[j], list[i]
  char().tabOrder = list
  layoutTabs()
  if UI.tabsRefresh then UI.tabsRefresh() end
end

function UI.ResetTabs()
  local c = char()
  c.tabs, c.tabOrder = nil, nil
  layoutTabs()
  if UI.tabsRefresh then UI.tabsRefresh() end
end

-- the "Pages" box: show/hide and move every page (built the first time it opens)
local function tabsBox()
  if UI.tabsFrame then return UI.tabsFrame end
  local T = th()
  local f = T.Panel(UI.frame, T.C.bg)
  f:SetSize(240, 300); f:SetPoint("TOPLEFT", UI.frame, "TOPRIGHT", 4, 0); f:EnableMouse(true)
  T.Accent(f, "TOP", 2)
  local t = T.Heading(f, L["Pages"], 13); t:SetPoint("TOPLEFT", 10, -10)
  local hint = T.Text(f, L["Tick the pages to show; arrows move them."], T.C.muted); hint:SetPoint("TOPLEFT", 10, -30); hint:SetWidth(220)
  local rows = {}
  local function makeRow(i) -- one row per page, made when the list needs it (the list grows with the pages installed)
    local y = -50 - (i - 1) * 22
    local cb = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
    cb:SetSize(22, 22); cb:SetPoint("TOPLEFT", 8, y)
    cb.label = T.Text(f, ""); cb.label:SetPoint("LEFT", cb, "RIGHT", 2, 0); cb.label:SetWidth(130); cb.label:SetWordWrap(false)
    cb:SetScript("OnClick", function(self) UI.SetTabVisible(self.key, self:GetChecked() and true or false) end)
    local up = T.Button(f, "^", 22, function() UI.MoveTab(cb.key, -1) end, false, 18); up:SetPoint("TOPRIGHT", -34, y - 2)
    up.tip = L["Move up"]
    local dn = T.Button(f, "v", 22, function() UI.MoveTab(cb.key, 1) end, false, 18); dn:SetPoint("LEFT", up, "RIGHT", 2, 0)
    dn.tip = L["Move down"]
    rows[i] = { cb = cb, up = up, dn = dn }
  end
  local reset = T.Button(f, L["Reset"], 90, UI.ResetTabs); reset:SetPoint("BOTTOM", 0, 10)
  UI.tabsRefresh = function()
    local list = {}
    for _, k in ipairs(allKeys()) do if k ~= "io" then list[#list + 1] = k end end
    for i = #rows + 1, #list do makeRow(i) end
    f:SetHeight(50 + #list * 22 + 44) -- hint + every row + the Reset button: never cut off
    for i, r in ipairs(rows) do
      local k = list[i]
      for _, w in ipairs({ r.cb, r.up, r.dn }) do if k then w:Show() else w:Hide() end end
      if k then r.cb.key = k; r.cb.label:SetText(tabs[k].label); r.cb:SetChecked(UI.IsTabVisible(k)) else r.cb.label:SetText("") end
    end
  end
  UI.tabsFrame = f
  f:Hide()
  return f
end
function UI.ToggleTabsBox()
  if not UI.frame or inCombat() then return end
  local f = tabsBox()
  if f:IsShown() then f:Hide() else UI.tabsRefresh(); f:Show() end
end

-- window scale 0.5..1.5 (owner 2026-12-11: 50 % to 150 %, also in Settings), saved account-wide
UI.SCALE_MIN, UI.SCALE_MAX = 0.5, 1.5
function UI.SetScale(v)
  v = tonumber(v)
  if not v or v ~= v then return end
  v = math.floor(math.max(UI.SCALE_MIN, math.min(UI.SCALE_MAX, v)) * 100 + 0.5) / 100
  ui().scale = v
  if UI.frame then UI.frame:SetScale(v) end
  return v
end

-- network dot in the title bar (Comm.Health: green ok, yellow partial, grey off); refreshed on show and every 30 s while shown
local DOT = { ok = { 0.25, 0.8, 0.35 }, partial = { 0.95, 0.75, 0.2 }, off = { 0.5, 0.5, 0.5 } }
function UI.NetTipLines()
  local H = ns.Comm and ns.Comm.Health and ns.Comm.Health()
  if not H then return { L["Guild network: not loaded"] } end
  if H.state == "off" then return { L["Off: you haven't allowed talking to guildmates (/tsim comms net on)"] } end
  local who
  if H.me then who = L["runs here"] elseif #H.syncers > 0 then who = L["via "] .. H.syncers[1] else who = L["nobody online - John's answers and site news need someone running TorporSync"] end
  local lines = { string.format(L["Guild network: %d guildmates with TorporSim online. TorporSync: %s"], H.peers, who) }
  local feed = ns.Activity and ns.Activity.List and ns.Activity.List(8) or {}
  if #feed > 0 then
    lines[#lines + 1] = L["Recent guild activity (last 30 min)"]
    for _, e in ipairs(feed) do lines[#lines + 1] = e.line end
  end
  return lines
end
function UI.NetDot(bar, title)
  local d = CreateFrame("Frame", nil, bar)
  d:SetSize(14, 14); d:SetPoint("LEFT", title, "RIGHT", 8, 0); d:EnableMouse(true)
  local tex = d:CreateTexture(nil, "OVERLAY"); tex:SetAllPoints(); tex:SetTexture("Interface\\Buttons\\WHITE8X8")
  local function paint()
    local H = ns.Comm and ns.Comm.Health and ns.Comm.Health()
    local c = DOT[H and H.state or "off"]
    tex:SetVertexColor(c[1], c[2], c[3], 1)
  end
  d:SetScript("OnEnter", function(self)
    if not _G.GameTooltip then return end
    _G.GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    for i, l in ipairs(UI.NetTipLines()) do _G.GameTooltip:AddLine(l, i == 1 and 1 or 0.7, i == 1 and 1 or 0.73, i == 1 and 1 or 0.78, true) end
    _G.GameTooltip:Show()
  end)
  d:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
  local function loop()
    if not (UI.frame and UI.frame:IsShown()) then UI.dotLoop = false; return end
    pcall(paint)
    if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(30, loop) else UI.dotLoop = false end
  end
  UI.RefreshDot = function() pcall(paint); if not UI.dotLoop and _G.C_Timer and _G.C_Timer.After then UI.dotLoop = true; _G.C_Timer.After(30, loop) end end
  UI.dot = d
  pcall(paint)
end

local MIN_W, MIN_H, DEF_W, DEF_H = 760, 520, 840, 580
-- main_bg.tga (512 px wide): the divider's centre is at x 150, its diamond ends by x 162. The left slice (0..166) is drawn so that
-- x 150 falls on the sidebar edge -> width of the left slice, its right texture coordinate
local ART_PX, ART_DIV, ART_CUT = 512, 150, 166
function UI.ArtSplit(sideW) return math.floor(sideW * ART_CUT / ART_DIV + 0.5), ART_CUT / ART_PX end
UI.MIN_W, UI.MIN_H = MIN_W, MIN_H
local function window()
  if UI.frame then return UI.frame end
  local T = th()
  local f = CreateFrame("Frame", "TorporSimFrame", UIParent, "BackdropTemplate")
  T.Backdrop(f, { 0, 0, 0, 0 }, { 0, 0, 0, 0 }) -- the owner's main_bg.tga is the panel (rounded, gold frame)
  -- main_bg.tga in two slices so its gold divider (with the diamond) sits on the sidebar's right edge at any window width;
  -- stretched whole, it landed ~80 px inside the content pane
  local artW, artU = UI.ArtSplit(SIDE_W)
  f.art = f:CreateTexture(nil, "BACKGROUND"); f.art:SetPoint("TOPLEFT"); f.art:SetPoint("BOTTOMLEFT"); f.art:SetWidth(artW)
  f.art:SetTexture(T.MEDIA .. "main_bg.tga"); f.art:SetTexCoord(0, artU, 0, 1)
  f.art2 = f:CreateTexture(nil, "BACKGROUND"); f.art2:SetPoint("TOPLEFT", artW, 0); f.art2:SetPoint("BOTTOMRIGHT")
  f.art2:SetTexture(T.MEDIA .. "main_bg.tga"); f.art2:SetTexCoord(artU, 1, 0, 1)
  f:SetFrameStrata("HIGH"); f:SetToplevel(true)
  local size = ui().size
  local w, h = DEF_W, DEF_H
  if type(size) == "table" and tonumber(size[1]) and tonumber(size[2]) then w, h = math.max(MIN_W, size[1]), math.max(MIN_H, size[2]) end
  f:SetSize(w, h); f:SetMovable(true); f:EnableMouse(true); f:SetClampedToScreen(true)
  if tonumber(ui().scale) then f:SetScale(ui().scale) end
  -- resize from the bottom-right corner (the game moves the edge; no OnUpdate of ours); panes are anchored to both edges
  if f.SetResizable then
    f:SetResizable(true)
    if f.SetResizeBounds then f:SetResizeBounds(MIN_W, MIN_H, 1400, 1000) elseif f.SetMinResize then f:SetMinResize(MIN_W, MIN_H) end
    local grip = CreateFrame("Button", nil, f)
    grip:SetSize(16, 16); grip:SetPoint("BOTTOMRIGHT", -2, 2)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetScript("OnMouseDown", function() f:StartSizing("BOTTOMRIGHT") end)
    grip:SetScript("OnMouseUp", function()
      f:StopMovingOrSizing()
      local fw, fh = tonumber(f:GetWidth()), tonumber(f:GetHeight())
      if fw and fh then ui().size = { math.floor(fw + 0.5), math.floor(fh + 0.5) } end
    end)
  end
  -- Ctrl + mouse wheel scales the window
  f:EnableMouseWheel(true)
  f:SetScript("OnMouseWheel", function(_, delta)
    if IsControlKeyDown and IsControlKeyDown() then UI.SetScale((tonumber(ui().scale) or 1) + (delta > 0 and 0.05 or -0.05)) end
  end)
  -- title bar: card colour, crimson rule under it, Cinzel title, Pages + close buttons
  -- banner header: the owner's book art as a strip, darkened on the left for the emblem and title
  local bar = T.Panel(f, { T.C.panel[1], T.C.panel[2], T.C.panel[3], 0.9 }, T.C.border)
  bar:SetPoint("TOPLEFT", 4, -4); bar:SetPoint("TOPRIGHT", -4, -4); bar:SetHeight(BANNER_H - 4)
  local strip = bar:CreateTexture(nil, "BORDER"); strip:SetPoint("TOPLEFT", 1, -1); strip:SetPoint("BOTTOMRIGHT", -1, 1)
  strip:SetTexture(T.MEDIA .. "whatsnew_banner.tga"); strip:SetTexCoord(0, 1, 0.40, 0.56); strip:SetAlpha(0.85)
  local shade = T.Fill(bar, { 0, 0, 0, 0.45 }, "ARTWORK"); shade:SetPoint("TOPLEFT"); shade:SetPoint("BOTTOMLEFT"); shade:SetWidth(300)
  local rule = T.Fill(bar, T.C.gold, "OVERLAY"); rule:SetHeight(1); rule:SetPoint("BOTTOMLEFT"); rule:SetPoint("BOTTOMRIGHT")
  local emblem = bar:CreateTexture(nil, "OVERLAY"); emblem:SetSize(42, 42); emblem:SetPoint("LEFT", 8, 0); emblem:SetTexture(T.MEDIA .. "torporsim_icon.tga")
  local title = T.Heading(bar, L["TorporSim"], 20); title:SetPoint("TOPLEFT", emblem, "TOPRIGHT", 8, -4)
  local sub = T.Text(bar, L["GUILD COMPANION"], T.C.gold); sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 1, -3)
  -- top tab row under the banner
  local tabrow = CreateFrame("Frame", nil, f); tabrow:SetPoint("TOPLEFT", 8, -BANNER_H - 2); tabrow:SetPoint("TOPRIGHT", -8, -BANNER_H - 2); tabrow:SetHeight(TABROW_H - 2)
  UI.tabrow = tabrow
  UI.title = title
  UI.NetDot(bar, title)
  local close = T.Button(bar, "X", 22, function() f:Hide() end, false, 20); close:SetPoint("RIGHT", -5, 1)
  close.tip = L["Close (Esc)"]
  local tb = T.Button(bar, L["Pages"], 64, UI.ToggleTabsBox, false, 20); tb:SetPoint("RIGHT", close, "LEFT", -4, 0)
  tb.tip = L["Show, hide or reorder the pages in the list on the left"]
  local fbb = T.Button(bar, L["Feedback"], 70, function() if ns.Feedback then ns.Feedback.Prompt() end end, false, 20); fbb:SetPoint("RIGHT", tb, "LEFT", -4, 0)
  fbb.tip = L["Tell us what to improve (John, the addon, the site)"]
  local jb = T.Button(bar, "John", 50, function() if ns.John then ns.John.Open() end end, false, 20); jb:SetPoint("RIGHT", fbb, "LEFT", -4, 0)
  jb.tip = L["Ask John (/john <question>)"]
  local pos = ui().pos
  if type(pos) == "table" and type(pos[1]) == "string" then f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else f:SetPoint("CENTER") end
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing(); self:SetUserPlaced(false)
    local p, _, rp, x, y = self:GetPoint()
    ui().pos = { p, rp, x, y }
  end)
  if UISpecialFrames then table.insert(UISpecialFrames, "TorporSimFrame") end
  -- sidebar: the pages with live counts; the active one has a crimson edge and gold text
  local side = T.Panel(f, { T.C.panel[1], T.C.panel[2], T.C.panel[3], 0.35 }, T.C.border)
  side:SetPoint("TOPLEFT", 0, -TITLE_H); side:SetPoint("BOTTOMLEFT", 0, 0); side:SetWidth(SIDE_W)
  UI.side = side
  -- the sub-menu's heading: the current top tab's icon and name
  local gh = CreateFrame("Frame", nil, side); gh:SetPoint("TOPLEFT", 6, -4); gh:SetPoint("TOPRIGHT", -6, -4); gh:SetHeight(GROUP_H - 6)
  gh.icon = gh:CreateTexture(nil, "ARTWORK"); gh.icon:SetSize(26, 26); gh.icon:SetPoint("LEFT", 2, 0)
  gh.label = T.Heading(gh, "", 14); gh.label:SetPoint("LEFT", gh.icon, "RIGHT", 8, 0); gh.label:SetPoint("RIGHT", 0, 0); gh.label:SetJustifyH("LEFT")
  local ghr = T.Fill(gh, T.C.border); ghr:SetHeight(1); ghr:SetPoint("BOTTOMLEFT", 0, -2); ghr:SetPoint("BOTTOMRIGHT", 0, -2)
  UI.groupHead = gh
  UI.header = T.Text(f, "", T.C.text, true); UI.header:SetPoint("TOPLEFT", SIDE_W + 12, -(TITLE_H + 8)); UI.header:SetPoint("RIGHT", -12, 0)
  UI.header:SetWordWrap(false)
  UI.warn = T.Text(f, "", T.C.gold); UI.warn:SetPoint("TOPLEFT", SIDE_W + 12, -(TITLE_H + 26)); UI.warn:SetPoint("RIGHT", -12, 0)
  UI.warn:SetWordWrap(false)
  local hr = T.Fill(f, T.C.border); hr:SetHeight(1)
  hr:SetPoint("TOPLEFT", SIDE_W + 8, -(TITLE_H + HEAD_H)); hr:SetPoint("TOPRIGHT", -8, -(TITLE_H + HEAD_H))
  UI.footer = T.Text(f, "", T.C.muted); UI.footer:SetPoint("BOTTOMLEFT", SIDE_W + 12, 8); UI.footer:SetPoint("RIGHT", -24, 0)
  UI.footer:SetWordWrap(false)
  UI.frame = f
  f:SetScript("OnShow", function() if UI.RefreshDot then UI.RefreshDot() end; if needsRefresh then refresh() end end)
  layoutTabs()
  return f
end

-- Open window on a tab (default: last used; no plan -> Import/Export).
-- in combat the window (and any tab not built yet) waits for PLAYER_REGEN_ENABLED
local function deferred(fn)
  if UI.frame or not inCombat() then return false end
  UI.afterCombat = fn
  print(L["TorporSim opens after combat"])
  return true
end

function UI.Open(key)
  if deferred(function() UI.Open(key) end) then return end
  local f = window()
  local u = ui()
  if not key then
    key = char().lastTab or u.tab
    if not tabs[key] or not UI.IsTabVisible(key) then key = sortedKeys()[1] or "io" end
  end
  f:Show(); select(key)
end

function UI.Toggle()
  if UI.frame and UI.frame:IsShown() then UI.frame:Hide() else UI.Open() end
end

-- text in the copy box; title: window title (default "TorporSim")
function UI.Show(text, title)
  if deferred(function() UI.Show(text, title) end) then return end
  local f = window()
  f:Show(); select("io", true); setMode("export")
  if UI.title then UI.title:SetText(title or L["TorporSim"]) end
  UI.edit:SetText(text); UI.edit:SetFocus(); UI.edit:HighlightText()
end

-- paste box: "Import" button runs ImportPlan on the text (kind "order": Orders.Import, /tsim order)
function UI.ShowImport(kind)
  if deferred(function() UI.ShowImport(kind) end) then return end
  local f = window()
  f:Show(); select("io", true); setMode(kind == "order" and "order" or "import"); setStatus("", 1, 1, 1)
  UI.edit:SetText(""); UI.edit:SetFocus()
end

local APIS = {"UnitPower", "UnitPowerMax", "GetTalentInfo", "GetInventoryItemLink", "GetItemInfo",
  "GetSpellBonusDamage", "GetCombatRating", "GetCritChance", "GetSpellCritChance", "C_Item", "FuryveinJackpotDB",
  "TooltipDataProcessor", "Item", "LootFrame_Update", "ContainerFrame_Update", "GroupLootFrame1", "CharacterFrame", "Minimap",
  "C_AuctionHouse", "QueryAuctionItems", "GetTradeSkillRecipeLink", "GetTradeSkillItemLink", "GetCraftItemLink", "GetCraftRecipeLink",
  "C_QuestLog", "IsQuestFlaggedCompleted", "GetItemCount", "UnitFactionGroup"}
local TEMPLATES = { {"Frame", "BackdropTemplate"}, {"EditBox", "SearchBoxTemplate"}, {"CheckButton", "UICheckButtonTemplate"},
  {"ScrollFrame", "FauxScrollFrameTemplate"} }
local tplState = {}  -- template -> "ok"/"missing"; probed once, so /tsim probe never leaks frames
function UI.Probe()
  local t = {}
  for _, n in ipairs(APIS) do t[#t + 1] = n .. ": " .. type(_G[n]) end
  for name, err in pairs(ns.errors or {}) do t[#t + 1] = "handler disabled after error: " .. name .. ": " .. err end
  t[#t + 1] = "issecretvalue: " .. type(_G.issecretvalue)
  -- what the name/realm/region APIs return here (Forever: first name + surname, realm types)
  local function rets(label, f, ...)
    if type(f) ~= "function" then return label .. ": missing" end
    local r = (function(...) return { n = _G.select("#", ...), ... } end)(pcall(f, ...)) -- UI.lua has its own local select
    if not r[1] then return label .. ": error " .. tostring(r[2]) end
    local out = {}
    for i = 2, r.n do local v = r[i]; out[#out + 1] = (ns.IsSecret and ns.IsSecret(v)) and "<secret>" or tostring(v) end
    return label .. ": " .. table.concat(out, ", ")
  end
  t[#t + 1] = rets("UnitName(player)", UnitName, "player")
  t[#t + 1] = rets("GetUnitName(player, true)", GetUnitName, "player", true)
  t[#t + 1] = rets("UnitFullName(player)", UnitFullName, "player")
  t[#t + 1] = rets("GetRealmName()", GetRealmName)
  t[#t + 1] = rets("GetNormalizedRealmName()", GetNormalizedRealmName)
  t[#t + 1] = rets("GetCurrentRegion()", GetCurrentRegion)
  t[#t + 1] = rets("GetCurrentRegionName()", GetCurrentRegionName)
  t[#t + 1] = rets("GetGuildRosterInfo(1)", GetGuildRosterInfo, 1)
  if ns.Identity and ns.Json then
    local ok, j = pcall(function() return ns.Json.encode(ns.Identity("player")) end)
    t[#t + 1] = "export identity: " .. (ok and j or tostring(j))
  end
  t[#t + 1] = "C_QuestLog.IsQuestFlaggedCompleted: " .. type(C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted)
  if ns.Attune and ns.Json then
    local ok, j = pcall(function() return ns.Json.encode(ns.Attune.Export() or {}) end)
    t[#t + 1] = "attune: " .. (ok and j or tostring(j))
    local ok2, u = pcall(ns.Attune.Untitled)
    if ns.Way then t[#t + 1] = ns.Way.Probe() end
    t[#t + 1] = "attune quest ids without a title here: " .. (not ok2 and tostring(u) or u and (#u == 0 and "none" or table.concat(u, ",")) or "no title API")
  end
  for _, x in ipairs(TEMPLATES) do t[#t + 1] = x[2] .. ": " .. (function()
    tplState[x[2]] = tplState[x[2]] or (pcall(CreateFrame, x[1], nil, UIParent, x[2]) and "ok" or "missing")
    return tplState[x[2]]
  end)() end
  return table.concat(t, "\n")
end

local function openOr(key, fallback)
  if tabs[key] then return UI.Open(key) end
  return UI.Show(fallback())
end

-- ONE table drives both /tsim help and the dispatcher, so help can never miss a command. Each entry: group, names (first = shown, the
-- rest aliases), usage, one help line, run(rest). rest is what follows the command word; `digits` entries accept "" or a number only.
local GROUPS = { "Export & import", "Craft queue", "Session & timer", "Tips", "Calendar", "Settings", "Windows & guides" }
local function loaded(mod, fn) return function(r) if ns[mod] then return fn(ns[mod], r) end; return print(L["Not loaded"]) end end
local function opens(key) return function() return openOr(key, function() return L["Not loaded"] end) end end
local function exportNow2(o)
  if not ns.BuildExport then return UI.Show(L["Export is not loaded"]) end
  UI.Show(buildExport(o), L["Export to wowsim.torpor.dk"])
end
local CMDS = {
  { "Export & import", { "export" }, "/tsim export", "export your character (TSIM-CHAR1 string) for wowsim.torpor.dk and the guild site", function() exportNow2({}) end },
  { "Export & import", { "raid" }, "/tsim raid", "inspect raid/party members in range and export them all (TSIM-RAID1)", loaded("Raid", function(m) return m.Start() end) },
  { "Export & import", { "ah" }, "/tsim ah [2]", "auction house scan (AH open; one every 15 min), else the last scan", loaded("AH", function(m, r) return m.Command(r) end), true },
  { "Export & import", { "price", "market" }, "/tsim price <item link>", "price chart and trend", loaded("Market", function(m, r) return m.Command(r) end) },
  { "Export & import", { "guild" }, "/tsim guild [2|data]", "guild roster incl. offline members for aggro.torpor.dk; 'data' opens the TorporSim_Guild pages", function(r)
    local w = r:match("^(%a+)")
    if w == "data" or w == "open" or w == "status" or w == "info" or w == "font" then return loaded("GD", function(m, x) return m.Command(x) end)(r) end
    if r ~= "" and not r:match("^%d+$") then return print(L["Unknown command, type /tsim help"]) end
    return loaded("Guild", function(m, x) return m.Command(x) end)(r)
  end },
  { "Export & import", { "war" }, "/tsim war [2]", "Warlords Forever PvP lists for aggro.torpor.dk", loaded("War", function(m, r) return m.Command(r) end), true },
  { "Export & import", { "all", "officer" }, "/tsim all [2]", "everything in one string for aggro.torpor.dk (TSIM-ALL1)", loaded("All", function(m, r) return m.Command(r) end), true },
  { "Export & import", { "import" }, "/tsim import", "paste a plan string (TSIM-PLAN1) or a craft queue", function() return UI.ShowImport() end },
  { "Export & import", { "order", "orders" }, "/tsim order", "paste guild order strings; COD mails within an order's cap get a Pay COD button", function() return UI.ShowImport("order") end },
  { "Craft queue", { "queue" }, "/tsim queue", "paste a craft queue from aggro.torpor.dk; a panel then shows beside the trade skill window", function() return UI.ShowImport() end },
  { "Session & timer", { "session" }, "/tsim session [minutes|timer|off]", "session panel and play timer (timer = your default from options)", loaded("Session", function(m, r) return m.Command(r) end) },
  { "Tips", { "tips" }, "/tsim tips [on|off]", "one-line hints for new players", loaded("Tips", function(m, r) return m.Command(r) end) },
  { "Calendar", { "calendar" }, "/tsim calendar [on|off]", "send the game's calendar (holidays, resets) with the export", loaded("Calendar", function(m, r) return m.Command(r) end) },
  { "Settings", { "options", "settings" }, "/tsim options", "settings panel: panels, tips, reminders, timer default", loaded("Settings", function(m) return m.Open() end) },
  { "Settings", { "scale" }, "/tsim scale 0.9", "window size 0.5 to 1.5 (Ctrl+wheel, Settings)", function(r)
    local v = UI.SetScale(r ~= "" and r or 1)
    if not v then return print(L["TorporSim: scale must be a number from 0.5 to 1.5, e.g. /tsim scale 0.9"]) end
    return print(string.format(L["TorporSim: window scale %.2f"], v))
  end },
  { "Settings", { "comms", "net" }, "/tsim comms [net|relay|activity on|off]", "guildmate comms: what is on, and the switches (everything is off until you say yes)", loaded("Consent", function(m, r) return m.Command(r) end) },
  { "Settings", { "lfg" }, "/tsim lfg [text]", "tell guildmates what you are looking for for 15 minutes (needs activity notes on); no text clears it", loaded("Activity", function(m, r) return m.Lfg(r) end) },
  { "Windows & guides", { "feed" }, "/tsim feed", "recent guild activity (last 30 min)", loaded("Activity", function(m) return m.Command() end) },
  { "Settings", { "trail" }, "/tsim trail [on|off]", "movement trail (recorded in game; uploaded only with 'Upload my trail')", loaded("Trail", function(m, r) return m.Command(r) end) },
  { "Settings", { "fight" }, "/tsim fight [on|off|probe]", "boss fight replays (probe: what the game gives here)", loaded("FightReplay", function(m, r) return m.Command(r) end) },
  { "Settings", { "flight" }, "/tsim flight [on|off]", "flight timer bar on flight paths", loaded("FlightTimer", function(m, r) return m.Command(r) end) },
  { "Settings", { "guildmap" }, "/tsim guildmap", "guildmates on the world and dungeon maps", loaded("Positions", function(m) return m.ToggleMap() end) },
  { "Settings", { "journey" }, "/tsim journey", "counts of your recorded journey (zones, levels, deaths, bosses...)", loaded("Journey", function(m) return m.Command() end) },
  { "Settings", { "relay" }, "/tsim relay [now]", "relay my progress through a guildmate running TorporSync", loaded("Relay", function(m, r) return m.Command(r) end) },
  { "Settings", { "feedback" }, "/tsim feedback <text>", "feedback about John, the addon or the site (goes with your export, or relayed)", function(r)
    if not ns.Feedback then return print(L["Not loaded"]) end
    if r == "" then return ns.Feedback.Prompt() end
    return ns.Feedback.Command(r)
  end },
  { "Settings", { "bug" }, "/tsim bug [clear]", "copyable report of TorporSim errors for bug reports", function(r)
    if not ns.Diagnostics then return print(L["Not loaded"]) end
    return ns.Diagnostics.Command(r)
  end },
  { "Settings", { "tabs" }, "/tsim tabs", "reset hidden/moved tabs", function() return UI.ResetTabs() end },
  { "Settings", { "minimap" }, "/tsim minimap", "show/hide the minimap button", function() toggleMinimap(); if UI.optMap then UI.optMap:SetChecked(ui().minimap) end end },
  { "Settings", { "probe" }, "/tsim probe", "check client APIs", function() return UI.Show(UI.Probe()) end },
  { "Settings", { "whatsnew" }, "/tsim whatsnew", "what is new in this version", loaded("Settings", function(m) return m.ShowNews(true) end) },
  { "Settings", { "help" }, "/tsim help", "this list", function() return UI.Help() end },
  { "Windows & guides", { "show" }, "/tsim show", "show/hide the window", function() return UI.Toggle() end },
  { "Windows & guides", { "list" }, "/tsim list", "drop list", function() return openOr("liste", function() return ns.ListText and ns.ListText() or L["Not loaded"] end) end },
  { "Windows & guides", { "gear" }, "/tsim gear", "Sim plan tab", function() return openOr("gear", function() return L["The Gear tab is not loaded"] end) end },
  { "Windows & guides", { "upgrades" }, "/tsim upgrades", "Gear Planner", function() return openOr("level", function() return L["The Upgrades tab is not loaded"] end) end },
  { "Windows & guides", { "bis" }, "/tsim bis", "BiS lists", opens("bis") },
  { "Windows & guides", { "chars" }, "/tsim chars", "your characters", opens("chars") },
  { "Windows & guides", { "talents" }, "/tsim talents", "talents", opens("talents") },
  { "Windows & guides", { "attune" }, "/tsim attune", "attunements and keys", opens("attune") },
  { "Windows & guides", { "way" }, "/tsim way [ony]", "next attunement steps; a waypoint to a step", loaded("Way", function(m, r) return m.Command(r) end) },
  { "Windows & guides", { "john" }, "/tsim john [question]", "ask John (also /john <question>): the answer opens in the John window", loaded("John", function(m, r) return m.Slash(r) end) },
  { "Windows & guides", { "guide" }, "/tsim guide [next|back|clear|history]", "the guide John sent: step list, map pin, auto-advance (paste a TSIM-GUIDE1 string to start one)", loaded("Guide", function(m, r) return m.Command(r) end) },
  { "Windows & guides", { "tracker" }, "/tsim tracker", "dungeon tracker", loaded("Tracker", function(m) return m.Toggle() end) },
  { "Windows & guides", { "run" }, "/tsim run [2]", "end-of-run card (the one before with 2; last 10 kept)", function(r)
    if not ns.Tracker then return print(L["Not loaded"]) end
    if not ns.Tracker.ShowCard(tonumber(r) or 1) then print(L["TorporSim: no run card yet"]) end
  end, true },
  { "Windows & guides", { "trophies" }, "/tsim trophies", "your trophies, in the Dungeons page", loaded("RunCard", function(m) return m.Open("trophies") end) },
  { "Windows & guides", { "runs" }, "/tsim runs", "your past dungeon runs with awards, in the Dungeons page", loaded("RunCard", function(m) return m.Open("runs") end) },
  { "Windows & guides", { "awards" }, "/tsim awards [send|import]", "send the last run's awards to the party; import Podium data", loaded("RunCard", function(m, r) return m.Command(r) end) },
  { "Windows & guides", { "ofa" }, "/tsim ofa", "TorporSim's page in the OneForAll window", function()
    if ns.OFA and ns.OFA.Open() then return end
    return print(L["TorporSim: OneForAll is not loaded (or too old for its plugin API)"])
  end },
}
UI.Commands = CMDS
local BYNAME = {}
for _, c in ipairs(CMDS) do for _, n in ipairs(c[2]) do BYNAME[n] = c end end

function UI.Help()
  print(L["TorporSim - type /tsim <command>:"])
  for _, g in ipairs(GROUPS) do
    print("|cffF0B938" .. L[g] .. "|r")
    for _, c in ipairs(CMDS) do if c[1] == g then print("  " .. c[3] .. " - " .. L[c[4]]) end end
  end
  print(L["/tsim <itemlink> exports with that item; /tsim bags lists bags in the export."])
end

-- old (Danish) command names keep working, unlisted
local ALIAS = { liste = "list", vis = "show", ["hj\195\166lp"] = "help", upgrade = "upgrades", level = "upgrades" }

function UI.Slash(msg)
  msg = (msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if msg == "" then exportNow2({}); return print(L["TorporSim: /tsim help lists every command"]) end -- plain /tsim opens the export, as the site tells people
  if msg:find("|Hitem:", 1, true) then return exportNow2({ items = { msg } }) end
  local word, rest = msg:match("^(%S+)%s*(.-)$")
  word = word:lower()
  word = ALIAS[word] or word
  if word == "bags" then return exportNow2({ bags = true }) end
  local c = BYNAME[word]
  if not c or (c[6] and rest ~= "" and not rest:match("^%d+$")) then return print(L["Unknown command, type /tsim help"]) end
  return c[5](rest)
end
SLASH_TORPORSIM1 = "/tsim"
if not SlashCmdList then SlashCmdList = {} end
SlashCmdList["TORPORSIM"] = UI.Slash

-- Import/Export tab (always present)
UI.AddTab("io", L["Import/Export"], buildIO, function() if UI.ioRefresh then UI.ioRefresh() end end)

-- minimap button: plain Button, draggable around the rim, angle saved
function UI.MinimapButton()
  if UI.button then return end
  local b = CreateFrame("Button", "TorporSimMinimapButton", Minimap)
  b:SetSize(28, 28); b:SetFrameStrata("MEDIUM"); b:RegisterForDrag("LeftButton")
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:SetNormalTexture("Interface\\AddOns\\TorporSim\\Media\\minimap_button")
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  local border = b:CreateTexture(nil, "OVERLAY")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder"); border:SetSize(52, 52); border:SetPoint("TOPLEFT")
  local function place()
    local a = math.rad((TorporSimDB and TorporSimDB.minimapAngle) or 220)
    b:ClearAllPoints(); b:SetPoint("CENTER", Minimap, "CENTER", 80 * math.cos(a), 80 * math.sin(a))
  end
  b:SetScript("OnDragStart", function(self)
    self:SetScript("OnUpdate", ns.Guard("UI.MinimapDrag", function()
      local mx, my = Minimap:GetCenter()
      local cx, cy = GetCursorPosition()
      local s = UIParent:GetEffectiveScale()
      TorporSimDB = TorporSimDB or {}
      TorporSimDB.minimapAngle = math.deg(math.atan2(cy / s - my, cx / s - mx))
      place()
    end, function() self:SetScript("OnUpdate", nil) end))
  end)
  b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  b:SetScript("OnClick", function(_, btn) if btn == "RightButton" then UI.Open("io") else UI.Toggle() end end)
  b:SetScript("OnEnter", function(self)
    if not GameTooltip then return end
    GameTooltip:SetOwner(self, "ANCHOR_LEFT"); GameTooltip:AddLine(L["TorporSim"])
    GameTooltip:AddLine(L["Left-click: open"], 1, 1, 1); GameTooltip:AddLine(L["Right-click: import"], 1, 1, 1)
    GameTooltip:AddLine(L["Drag: move"], 1, 1, 1); GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  place()
  if ui().minimap == false then b:Hide() end
  UI.button = b
end

if CreateFrame then
  local ev = CreateFrame("Frame")
  ev:RegisterEvent("PLAYER_LOGIN")
  ev:RegisterEvent("PLAYER_REGEN_ENABLED")
  ev:SetScript("OnEvent", ns.Guard("UI.OnEvent", function(_, e)
    if e == "PLAYER_REGEN_ENABLED" then
      local fn, key = UI.afterCombat, UI.pendingTab
      UI.afterCombat, UI.pendingTab = nil, nil
      if fn then fn() end
      if key and UI.frame and UI.frame:IsShown() then select(key) end
      return
    end
    TorporSimDB = TorporSimDB or {}
    if Minimap then UI.MinimapButton() end
  end))
end
if ns.On then
  ns.On("PLAN", function() UI.Refresh() end)
  ns.On("OWNED", function() UI.Refresh() end)
  ns.On("GEAR", function() UI.Refresh() end)
end
