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
local ORDER = { level = 1, bis = 2, gear = 3, ["liste"] = 4, chars = 5, talents = 6, attune = 7, orders = 8, io = 99 }
local tabs = {}       -- key -> {label, build, refresh, pane, built}
local tabBtns = {}    -- index -> button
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

local function shown() return UI.frame and UI.frame:IsShown() end

local function refreshChrome()
  if not UI.header then return end
  local p = plan()
  if not p or not p.meta then
    UI.header:SetText(L["No plan imported – open Import/Export"]); UI.warn:SetText("")
    UI.footer:SetText(""); return
  end
  UI.header:SetText(string.format(L["Plan: %s · %s · imported %s"], p.meta.char or "?", p.meta.spec or "?", p.meta.at or "?"))
  local me = UnitName and UnitName("player")
  local want = (p.meta.char or ""):match("^[^-]+")
  if me and want and me ~= want then UI.warn:SetText(string.format(L["This plan was made for %s"], p.meta.char)) else UI.warn:SetText("") end
  if ui().dirty then
    UI.footer:SetText(L["Your gear has changed – export again"]); UI.footer:SetTextColor(1, 0.82, 0)
  else
    UI.footer:SetText(string.format(L["Data from %s"], p.meta.at or "?")); UI.footer:SetTextColor(0.7, 0.7, 0.7)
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
    UI.hint:SetText(L["Paste order strings (TSIM-ORDER1) from aggro.torpor.dk → Orders (Ctrl-V)"]); UI.importBtn:Show()
    if UI.title then UI.title:SetText(L["TorporSim: Load orders from aggro.torpor.dk"]) end
  else
    UI.hint:SetText(L["Copy this string (Ctrl-C) and paste it on wowsim.torpor.dk → Import → Addon"]); UI.importBtn:Hide()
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
  cb:SetSize(24, 24); cb:SetPoint("BOTTOMLEFT", x, y)
  local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  fs:SetPoint("LEFT", cb, "RIGHT", 2, 0); fs:SetText(label)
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

local function buildIO(pane)
  local u = ui()
  local mx = CreateFrame("Button", nil, pane, "UIPanelButtonTemplate")
  mx:SetSize(100, 22); mx:SetPoint("TOPLEFT", 0, -2); mx:SetText(L["Export"])
  mx:SetScript("OnClick", exportNow)
  local mi = CreateFrame("Button", nil, pane, "UIPanelButtonTemplate")
  mi:SetSize(100, 22); mi:SetPoint("LEFT", mx, "RIGHT", 6, 0); mi:SetText(L["Import"])
  mi:SetScript("OnClick", function() UI.ShowImport() end)

  UI.hint = pane:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  UI.hint:SetPoint("TOPLEFT", 0, -34)

  local sf = CreateFrame("ScrollFrame", "TorporSimScroll", pane, "UIPanelScrollFrameTemplate")
  sf:SetPoint("TOPLEFT", 0, -54); sf:SetPoint("BOTTOMRIGHT", -24, 150)
  local eb = CreateFrame("EditBox", nil, sf)
  eb:SetMultiLine(true); eb:SetFontObject("ChatFontNormal"); eb:SetWidth(520); eb:SetAutoFocus(false)
  eb:SetScript("OnEscapePressed", function() if UI.frame then UI.frame:Hide() end end)
  sf:SetScrollChild(eb)
  UI.edit = eb

  UI.status = pane:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  UI.status:SetPoint("BOTTOMLEFT", 0, 128)
  local ib = CreateFrame("Button", nil, pane, "UIPanelButtonTemplate")
  ib:SetSize(100, 22); ib:SetPoint("BOTTOMRIGHT", 0, 124); ib:SetText(L["Import"])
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

  local pl = pane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  pl:SetPoint("BOTTOMLEFT", 0, 106); pl:SetText(L["Pawn string (Ctrl-C)"])
  local pb = CreateFrame("EditBox", nil, pane, "InputBoxTemplate")
  pb:SetSize(540, 20); pb:SetPoint("BOTTOMLEFT", 6, 82); pb:SetAutoFocus(false)
  pb:SetScript("OnTextChanged", function(self, user) if user then self:SetText(pawnText) end end) -- read-only
  pb:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
  UI.pawn = pb

  UI.mana = pane:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  UI.mana:SetPoint("BOTTOMLEFT", 0, 62)
  local pr = CreateFrame("Button", nil, pane, "UIPanelButtonTemplate")
  pr:SetSize(70, 20); pr:SetPoint("BOTTOMRIGHT", 0, 58); pr:SetText(L["Probe"])
  pr:SetScript("OnClick", function() UI.Show(UI.Probe()) end)

  -- options: only write TorporSimDB.ui and fire OPTIONS
  local function opt(key, label, x, y, onSet)
    local cb = checkbox(pane, label, x, y, nil, function(v) ui()[key] = v; if onSet then onSet(v) end; fire("OPTIONS") end)
    return cb
  end
  UI.optPaper = opt("paperdoll", L["Show on character sheet"], 0, 28)
  UI.optBags = opt("bags", L["Mark in bags"], 190, 28)
  UI.optMap = opt("minimap", L["Show minimap button"], 360, 28, toggleMinimap)
  UI.optQuest = opt("questReward", L["Mark best quest reward"], 180, 56)
  UI.optNudge = opt("nudge", L["Old export reminder"], 340, 56)
  local tl = pane:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  tl:SetPoint("BOTTOMLEFT", 4, 8); tl:SetText(L["Tooltip:"])
  local tipBtns, prev = {}, nil
  for i, o in ipairs({ { "on", L["On"] }, { "upgrades", L["Only upgrades"] }, { "off", L["Off"] } }) do
    local b = CreateFrame("Button", nil, pane, "UIPanelButtonTemplate")
    b:SetSize(i == 2 and 130 or 60, 20); b:SetText(o[2])
    if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("BOTTOMLEFT", 60, 4) end
    b:SetScript("OnClick", function()
      ui().tip = o[1]
      for _, t in ipairs(tipBtns) do t[2]:SetEnabled(t[1] ~= o[1]) end
      fire("OPTIONS")
    end)
    tipBtns[#tipBtns + 1] = { o[1], b }; prev = b
  end
  UI.tipBtns = tipBtns
  UI.ioRefresh = function()
    local uu = ui()
    UI.optPaper:SetChecked(uu.paperdoll); UI.optBags:SetChecked(uu.bags); UI.optMap:SetChecked(uu.minimap ~= false)
    UI.optQuest:SetChecked(uu.questReward ~= false); UI.optNudge:SetChecked(uu.nudge ~= false)
    for _, t in ipairs(tipBtns) do t[2]:SetEnabled(t[1] ~= uu.tip) end
    pawnText = (plan() and plan().pawn) or ""; pb:SetText(pawnText)
    local log = ns.Track and ns.Track.Log and ns.Track.Log() or {}
    local oom = 0
    for _, e in ipairs(log) do if e.oomAt then oom = oom + 1 end end
    UI.mana:SetText(string.format(L["Recent fights: %d, OOM in %d"], #log, oom))
  end
  setMode(mode)
end

-- window ----------------------------------------------------------------------
local select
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
    t.pane:SetPoint("TOPLEFT", 12, -66); t.pane:SetPoint("BOTTOMRIGHT", -12, 44)
  end
  if not t.built then -- stays unbuilt (retried on next open) if build errors
    local ok, err = pcall(t.build, t.pane)
    t.built = ok
    if not ok and _G.geterrorhandler then _G.geterrorhandler()(err) end
  end
  t.pane:Show()
  current = key; u.tab = key; char().lastTab = key
  local keys = sortedKeys()
  for i, k in ipairs(keys) do if k == key and PanelTemplates_SetTab then PanelTemplates_SetTab(UI.frame, i) end end
  if key == "io" then
    UI.ioRefresh()
    if not noExport and mode == "export" then exportNow() end
  end
  refresh()
end

local function layoutTabs()
  local f = UI.frame
  if not f then return end
  local keys = sortedKeys()
  for i = #keys + 1, #tabBtns do tabBtns[i]:Hide() end
  for i, k in ipairs(keys) do
    local b = tabBtns[i]
    if not b then
      for _, tpl in ipairs({ "CharacterFrameTabButtonTemplate", "PanelTabButtonTemplate" }) do -- template may be missing on the client
        local ok, nb = pcall(CreateFrame, "Button", "TorporSimFrameTab" .. i, f, tpl)
        if ok then b = nb; break end
      end
      b = b or CreateFrame("Button", "TorporSimFrameTab" .. i, f, "UIPanelButtonTemplate")
      if i == 1 then b:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 8, 2) else b:SetPoint("LEFT", tabBtns[i - 1], "RIGHT", -16, 0) end
      tabBtns[i] = b
    end
    b:SetText(tabs[k].label); b:Show()
    b:SetScript("OnClick", function() select(k) end)
  end
  if PanelTemplates_SetNumTabs then PanelTemplates_SetNumTabs(f, #keys) end
  if current and PanelTemplates_SetTab then
    for i, k in ipairs(keys) do if k == current then PanelTemplates_SetTab(f, i) end end
  end
end

function UI.AddTab(key, label, build, refreshFn)
  tabs[key] = { label = label, build = build, refresh = refreshFn }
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

-- move a tab one place left (dir -1) or right (+1) among the movable tabs; the order is saved per character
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

-- the "Tabs" box: show/hide and move every tab (built the first time it opens)
local function tabsBox()
  if UI.tabsFrame then return UI.tabsFrame end
  local f = CreateFrame("Frame", nil, UI.frame, "BasicFrameTemplateWithInset")
  f:SetSize(230, 250); f:SetPoint("TOPLEFT", UI.frame, "TOPRIGHT", -4, 0)
  local t = f:CreateFontString(nil, "OVERLAY", "GameFontNormal"); t:SetPoint("TOP", 0, -5); t:SetText(L["Tabs"])
  local rows = {}
  for i = 1, 8 do
    local cb = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
    cb:SetSize(22, 22); cb:SetPoint("TOPLEFT", 10, -26 - (i - 1) * 24)
    cb.label = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); cb.label:SetPoint("LEFT", cb, "RIGHT", 2, 0)
    cb:SetScript("OnClick", function(self) UI.SetTabVisible(self.key, self:GetChecked() and true or false) end)
    local up = CreateFrame("Button", nil, f, "UIPanelButtonTemplate"); up:SetSize(24, 20); up:SetPoint("TOPRIGHT", -40, -27 - (i - 1) * 24); up:SetText("<")
    up:SetScript("OnClick", function() UI.MoveTab(cb.key, -1) end)
    local dn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate"); dn:SetSize(24, 20); dn:SetPoint("LEFT", up, "RIGHT", 2, 0); dn:SetText(">")
    dn:SetScript("OnClick", function() UI.MoveTab(cb.key, 1) end)
    rows[i] = { cb = cb, up = up, dn = dn }
  end
  local reset = CreateFrame("Button", nil, f, "UIPanelButtonTemplate"); reset:SetSize(90, 20); reset:SetPoint("BOTTOM", 0, 10)
  reset:SetText(L["Reset"]); reset:SetScript("OnClick", UI.ResetTabs)
  UI.tabsRefresh = function()
    local list = {}
    for _, k in ipairs(allKeys()) do if k ~= "io" then list[#list + 1] = k end end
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

-- window scale 0.6..1.4, saved account-wide
function UI.SetScale(v)
  v = tonumber(v)
  if not v or v ~= v then return end
  v = math.floor(math.max(0.6, math.min(1.4, v)) * 100 + 0.5) / 100
  ui().scale = v
  if UI.frame then UI.frame:SetScale(v) end
  return v
end

local function window()
  if UI.frame then return UI.frame end
  local f = CreateFrame("Frame", "TorporSimFrame", UIParent, "BasicFrameTemplateWithInset")
  local size = ui().size
  local w, h = 600, 440
  if type(size) == "table" and tonumber(size[1]) and tonumber(size[2]) then w, h = math.max(600, size[1]), math.max(440, size[2]) end
  f:SetSize(w, h); f:SetMovable(true); f:EnableMouse(true); f:SetClampedToScreen(true)
  if tonumber(ui().scale) then f:SetScale(ui().scale) end
  -- resize from the bottom-right corner (the game moves the edge; no OnUpdate of ours). ponytail: lists keep their row count,
  -- a taller window shows more empty space below them
  if f.SetResizable then
    f:SetResizable(true)
    if f.SetResizeBounds then f:SetResizeBounds(600, 440, 1100, 900) elseif f.SetMinResize then f:SetMinResize(600, 440) end
    local grip = CreateFrame("Button", nil, f)
    grip:SetSize(16, 16); grip:SetPoint("BOTTOMRIGHT", -4, 4)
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
  local tb = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  tb:SetSize(60, 18); tb:SetPoint("TOPRIGHT", -28, -2); tb:SetText(L["Tabs"])
  tb:SetScript("OnClick", UI.ToggleTabsBox)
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
  local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOP", 0, -5); title:SetText(L["TorporSim"])
  UI.title = title
  UI.header = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight"); UI.header:SetPoint("TOPLEFT", 14, -30)
  UI.warn = f:CreateFontString(nil, "OVERLAY", "GameFontNormal"); UI.warn:SetPoint("TOPLEFT", 14, -46); UI.warn:SetTextColor(1, 0.82, 0)
  UI.footer = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); UI.footer:SetPoint("BOTTOMLEFT", 16, 20)
  UI.frame = f
  f:SetScript("OnShow", function() if needsRefresh then refresh() end end)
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
local TEMPLATES = { {"Button", "CharacterFrameTabButtonTemplate"}, {"Button", "PanelTabButtonTemplate"},
  {"EditBox", "SearchBoxTemplate"}, {"Frame", "BasicFrameTemplateWithInset"} }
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

local HELP = {
  "TorporSim:",
  "/tsim – export your character (TSIM-CHAR1 string, bags included) for wowsim.torpor.dk",
  "/tsim raid – inspect raid/party members in range and export them all (TSIM-RAID1 string)",
  "/tsim ah – full auction house scan (AH open; one every 15 min), else show the last scan (TSIM-AH1); /tsim ah 2 – part 2",
  "/tsim guild – guild roster with offline members for aggro.torpor.dk (TSIM-GUILD1); /tsim guild 2 – part 2",
  "/tsim war – Warlords Forever PvP lists (bounties, Kill On Sight, kill ladder, war effort) for aggro.torpor.dk (TSIM-WAR1); /tsim war 2 – part 2",
  "/tsim all (or /tsim officer) – everything in one string for aggro.torpor.dk (TSIM-ALL1): characters, guild, Warlords lists, AH scans, runs; /tsim all 2 – part 2",
  "/tsim import – paste a plan string (TSIM-PLAN1); /tsim list – drop list; /tsim gear – Sim plan tab",
  "/tsim upgrades – Gear Planner; /tsim bis – BiS lists; /tsim chars – your characters; /tsim talents – talents",
  "/tsim order – paste guild order strings (TSIM-ORDER1) from aggro.torpor.dk; at the mailbox, COD mails within an order's cap get a Pay COD button",
  "/tsim attune – attunements and keys; /tsim way – their next steps; /tsim way ony – waypoint to Onyxia's next step",
  "/tsim tracker – dungeon tracker; /tsim run – last end-of-run card (/tsim run 2 – the one before; last 10 kept)",
  "/tsim tabs – reset hidden/moved tabs; /tsim scale 0.9 – window size (Ctrl+wheel)",
  "/tsim show – show/hide the window; /tsim ofa – TorporSim's page in the OneForAll window",
  "/tsim minimap – show/hide the minimap button; /tsim probe – check client APIs",
  "/tsim <itemlink> – export with that item; /tsim help – this help",
}
local function help() for _, l in ipairs(HELP) do print(L[l]) end end

-- old (Danish) command names keep working, unlisted
local ALIAS = { liste = "list", vis = "show", ["hj\195\166lp"] = "help", upgrade = "upgrades", level = "upgrades" }

local function openOr(key, fallback)
  if tabs[key] then return UI.Open(key) end
  return UI.Show(fallback())
end

function UI.Slash(msg)
  msg = (msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if msg == "probe" then return UI.Show(UI.Probe()) end
  msg = ALIAS[msg] or msg
  if msg == "list" then return openOr("liste", function() return ns.ListText and ns.ListText() or L["Not loaded"] end) end
  if msg == "gear" then return openOr("gear", function() return L["The Gear tab is not loaded"] end) end
  if msg == "upgrades" then return openOr("level", function() return L["The Upgrades tab is not loaded"] end) end
  local ah = msg == "ah" and "" or msg:match("^ah%s+(%d+)$")
  if ah then if ns.AH then return ns.AH.Command(ah) end; return print(L["Not loaded"]) end
  local gd = msg == "guild" and "" or msg:match("^guild%s+(%d+)$")
  if gd then if ns.Guild then return ns.Guild.Command(gd) end; return print(L["Not loaded"]) end
  local wr = msg == "war" and "" or msg:match("^war%s+(%d+)$")
  if wr then if ns.War then return ns.War.Command(wr) end; return print(L["Not loaded"]) end
  local al = (msg == "all" or msg == "officer") and "" or msg:match("^all%s+(%d+)$") or msg:match("^officer%s+(%d+)$")
  if al then if ns.All then return ns.All.Command(al) end; return print(L["Not loaded"]) end
  if msg == "raid" then if ns.Raid then return ns.Raid.Start() end; return print(L["TorporSim: raid export is not loaded"]) end
  if msg == "import" then return UI.ShowImport() end
  if msg == "order" or msg == "orders" then return UI.ShowImport("order") end
  if msg == "bis" or msg == "chars" or msg == "talents" or msg == "attune" then return openOr(msg, function() return L["Not loaded"] end) end
  if msg == "tracker" then if ns.Tracker then return ns.Tracker.Toggle() end; return print(L["Not loaded"]) end
  local rn = msg == "run" and "1" or msg:match("^run%s+(%d+)$")
  if rn then
    if not ns.Tracker then return print(L["Not loaded"]) end
    if not ns.Tracker.ShowCard(tonumber(rn)) then print(L["TorporSim: no run card yet"]) end
    return
  end
  local wy = msg == "way" and "" or msg:match("^way%s+(.+)$")
  if wy then if ns.Way then return ns.Way.Command(wy) end; return print(L["Not loaded"]) end
  if msg == "tabs" then return UI.ResetTabs() end
  local sc = msg == "scale" and "" or msg:match("^scale%s+(.+)$")
  if sc then
    local v = UI.SetScale(sc ~= "" and sc or 1)
    if not v then return print(L["TorporSim: scale must be a number from 0.6 to 1.4, e.g. /tsim scale 0.9"]) end
    return print(string.format(L["TorporSim: window scale %.2f"], v))
  end
  if msg == "show" then return UI.Toggle() end
  if msg == "ofa" then
    if ns.OFA and ns.OFA.Open() then return end
    return print(L["TorporSim: OneForAll is not loaded (or too old for its plugin API)"])
  end
  if msg == "minimap" then toggleMinimap(); if UI.optMap then UI.optMap:SetChecked(ui().minimap) end; return end
  if msg == "help" then return help() end
  local o = {}
  if msg == "bags" then o.bags = true
  elseif msg:find("|Hitem:", 1, true) then o.items = {msg}
  elseif msg ~= "" then return help() end
  if not ns.BuildExport then return UI.Show(L["Export is not loaded"]) end
  UI.Show(buildExport(o), L["Export to wowsim.torpor.dk"])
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
  b:SetNormalTexture("Interface\\Icons\\Spell_Nature_Lightning")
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
