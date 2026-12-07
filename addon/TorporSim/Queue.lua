-- TorporSim: the crafting queue from aggro.torpor.dk (TSIM-QUEUE1, docs/addon-strings.md), kept in TorporSimCharDB.queue.
-- /tsim queue opens the paste box. With the trade skill window open a small panel beside it lists the queue lines, with the
-- reagents you have / need, and a "Craft next" button (a real click = hardware event) that calls DoTradeSkill. A line counts
-- down on UNIT_SPELLCAST_SUCCEEDED (the game's "You create" loot line is the fallback for the same craft, never counted twice).
-- Every client call under pcall; nothing happens in combat.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local Q = {}
ns.Queue = Q

local MAX_ITEMS, MAX_QTY, ROWS = 50, 200, 8 -- ponytail: first 8 lines of the queue shown, scroll if queues grow
local QMARK = "Interface\\Icons\\INV_Misc_QuestionMark"
local PROF_ICON = { Alchemy = "Trade_Alchemy", Blacksmithing = "Trade_BlackSmithing", Cooking = "INV_Misc_Food_15",
    Enchanting = "Trade_Engraving", Engineering = "Trade_Engineering", Leatherworking = "Trade_LeatherWorking",
    Tailoring = "Trade_Tailoring", ["First Aid"] = "Spell_Holy_SealOfSacrifice", Jewelcrafting = "INV_Misc_Gem_01",
    Smelting = "Spell_Fire_FlameBlades", Mining = "Spell_Fire_FlameBlades" }

local NS = ns.NoSecret or function(v) return v end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d = pcall(f, ...); if ok then return NS(a), NS(b), NS(c), NS(d) end end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function low(s) return type(s) == "string" and s:lower() or "" end
local function uint(v) return type(v) == "number" and v >= 0 and v == math.floor(v) and v < math.huge and v or nil end
local function pint(v) return uint(v) and v > 0 and v or nil end
local function txt(v, max) return type(v) == "string" and v ~= "" and (v:sub(1, max):gsub("|", "||")) or nil end
local function itemOf(s) return type(s) == "string" and tonumber(s:match("|Hitem:(%d+)")) or nil end
local function spellOf(s) return type(s) == "string" and (tonumber(s:match("|Henchant:(%d+)")) or tonumber(s:match("|Hspell:(%d+)"))) or nil end

local function db()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    return _G.TorporSimCharDB
end
function Q.Items() local q = db().queue; return type(q) == "table" and type(q.items) == "table" and q.items or {} end

---------------------------------------------------------------- import
local function mine(c)
    local me = low(pc(_G.UnitName, "player"))
    local n = low(c.name)
    return me ~= "" and (me == n or (c.surname and me == n .. " " .. low(c.surname)) or me:match("^(%S+)") == n and not c.surname)
end

-- -> queue | nil, message
function Q.Decode(s)
    if not ns.UnpackString or not ns.JsonDecode then return nil, L["Import is not loaded"] end
    local json, err = ns.UnpackString(s, { "TSIM-QUEUE1" }, 65536)
    if not json then return nil, err end
    local ok, p = pcall(ns.JsonDecode, json)
    local bad = L["Invalid queue string: copy it again from aggro.torpor.dk"]
    if not ok or type(p) ~= "table" or p.v ~= 1 or type(p.items) ~= "table" or type(p.char) ~= "table" or not txt(p.char.name, 64) then return nil, bad end
    if not mine(p.char) then return nil, string.format(L["This queue is for %s"], p.char.name) end
    local q = { at = txt(p.at, 32), items = {} }
    for i = 1, math.min(#p.items, MAX_ITEMS) do
        local e = p.items[i]
        if type(e) == "table" and pint(e.spellId) and pint(e.qty) and e.qty <= MAX_QTY and txt(e.name, 64) then
            q.items[#q.items + 1] = { spellId = e.spellId, itemId = pint(e.itemId), name = txt(e.name, 64), qty = e.qty,
                orderId = (pint(e.orderId) or txt(type(e.orderId) == "string" and e.orderId or nil, 40)) }
        end
    end
    if #q.items == 0 then return nil, bad end
    return q
end

function Q.Import(text)
    local q, err = Q.Decode(text)
    if not q then return false, err end
    db().queue = q
    Q.Refresh()
    return true, string.format(L["Queue loaded: %d recipes to craft"], #q.items)
end

---------------------------------------------------------------- the open trade skill window
-- -> { prof, rows = { [i] = {name, spellId, itemId} } } or nil
function Q.Scan()
    if not pc(_G.GetTradeSkillLine) then return nil end
    local prof = pc(_G.GetTradeSkillLine)
    local n = pc(_G.GetNumTradeSkills)
    if type(n) ~= "number" then return nil end
    local rows = {}
    for i = 1, math.min(n, 2000) do
        local name, kind = pc(_G.GetTradeSkillInfo, i)
        if type(name) == "string" and kind ~= "header" then
            rows[i] = { name = name, itemId = itemOf(pc(_G.GetTradeSkillItemLink, i)), spellId = spellOf(pc(_G.GetTradeSkillRecipeLink, i)) }
        end
    end
    return { prof = prof, rows = rows }
end

local function find(scan, l)
    for i, r in pairs(scan.rows) do
        if (r.spellId and r.spellId == l.spellId) or (r.itemId and r.itemId == l.itemId) or r.name == l.name then return i end
    end
end

local function otherProfession(l, prof)
    for name, p in pairs(db().professions or {}) do
        if name ~= prof and type(p) == "table" then
            for _, r in ipairs(p.recipes or {}) do if r.spellId == l.spellId or (l.itemId and r.itemId == l.itemId) then return true end end
        end
    end
end

-- reagents you have / need for one craft of row i: -> craftable count, have-text
local function reagents(i)
    local nr = pc(_G.GetTradeSkillNumReagents, i)
    if type(nr) ~= "number" or nr < 1 then return nil end
    local best, miss = math.huge, {}
    for r = 1, nr do
        local name, _, need, have = pc(_G.GetTradeSkillReagentInfo, i, r)
        if type(need) == "number" and need > 0 and type(have) == "number" then
            best = math.min(best, math.floor(have / need))
            miss[#miss + 1] = have .. "/" .. need
        end
    end
    return best == math.huge and nil or best, table.concat(miss, " ")
end

-- the panel's lines for the open window: { {line, index, known, canCraft, reagents, icon} }
function Q.View()
    local scan, out = Q.Scan(), {}
    if not scan then return out end
    for _, l in ipairs(Q.Items()) do
        local i = find(scan, l)
        if i or not otherProfession(l, scan.prof) then
            local v = { line = l, index = i, known = i and true or false }
            if i then v.canCraft, v.reagents = reagents(i) end
            v.icon = (l.itemId and pc(_G.GetItemIcon, l.itemId)) or (i and pc(_G.GetTradeSkillIcon, i)) or QMARK
            out[#out + 1] = v
        end
    end
    return out
end

-- Craft next: the first known line with reagents for at least one -> true when DoTradeSkill was called
function Q.CraftNext()
    if inCombat() then return false end
    for _, v in ipairs(Q.View()) do
        local n = math.min(v.line.qty, v.canCraft or v.line.qty)
        if v.known and n >= 1 then
            pc(_G.SelectTradeSkill, v.index)
            if type(_G.DoTradeSkill) ~= "function" then return false end
            return (pcall(_G.DoTradeSkill, v.index, n))
        end
    end
    return false
end

---------------------------------------------------------------- counting down
local function done(l)
    local items = Q.Items()
    for i, x in ipairs(items) do if x == l then table.remove(items, i); break end end
    if l.orderId then print(string.format(L["Order #%s done \226\128\148 mail it"], tostring(l.orderId))) end
end

-- one crafted: by spell id (the cast), else by item id (the "You create" loot line)
local function crafted(l, byLoot)
    if byLoot and (l.skipLoot or 0) > 0 then l.skipLoot = l.skipLoot - 1; return end -- the cast already counted this one
    if not byLoot then l.skipLoot = (l.skipLoot or 0) + 1 end
    l.qty = l.qty - 1
    if l.qty <= 0 then done(l) end
    Q.Refresh()
end

function Q.OnCast(spellId)
    if inCombat() then return end
    for _, l in ipairs(Q.Items()) do if l.spellId == spellId then return crafted(l, false) end end
end

function Q.OnLoot(msg)
    if inCombat() or type(msg) ~= "string" or NS(msg) == nil or not msg:find("^You create") then return end
    local id = itemOf(msg)
    if not id then return end
    for _, l in ipairs(Q.Items()) do if l.itemId == id then return crafted(l, true) end end
end

---------------------------------------------------------------- panel
local TH = ns.Theme
local P
-- beside the Blizzard window; when another addon replaced it (no TradeSkillFrame) a fixed spot on screen, never off-screen
function Q.Anchor()
    if not P then return end
    local f = _G.TradeSkillFrame
    P:ClearAllPoints()
    if type(f) == "table" and f.GetRight and pcall(f.GetRight, f) then P:SetPoint("TOPLEFT", f, "TOPRIGHT", 4, 0)
    else P:SetPoint("TOPLEFT", _G.UIParent, "TOPLEFT", 40, -200) end
end
local function build()
    if P or not _G.CreateFrame or not TH then return P end
    P = TH.Panel(_G.UIParent, TH.C.panel, TH.C.border)
    P:SetSize(250, 40 + ROWS * 22 + 30)
    Q.Anchor()
    P.icon = P:CreateTexture(nil, "ARTWORK"); P.icon:SetSize(18, 18); P.icon:SetPoint("TOPLEFT", 8, -8)
    P.title = TH.Heading(P, L["Craft queue"], 12); P.title:SetPoint("LEFT", P.icon, "RIGHT", 6, 0)
    P.rows = {}
    for i = 1, ROWS do
        local r = {}
        r.icon = P:CreateTexture(nil, "ARTWORK"); r.icon:SetSize(18, 18); r.icon:SetPoint("TOPLEFT", 8, -34 - (i - 1) * 22)
        r.text = TH.Text(P, ""); r.text:SetPoint("LEFT", r.icon, "RIGHT", 6, 0); r.text:SetWidth(210); r.text:SetWordWrap(false)
        P.rows[i] = r
    end
    P.btn = TH.Button(P, L["Craft next"], 120, function() Q.CraftNext() end, true)
    P.btn:SetPoint("BOTTOM", 0, 8)
    return P
end

function Q.Refresh()
    if not P or not P:IsShown() then return end
    local scan = Q.Scan()
    local prof = scan and scan.prof
    P.icon:SetTexture("Interface\\Icons\\" .. (PROF_ICON[prof or ""] or "INV_Misc_QuestionMark"))
    P.title:SetText(string.format(L["Craft queue: %s"], tostring(prof or "?")))
    local view, any = Q.View(), false
    for i, r in ipairs(P.rows) do
        local v = view[i]
        r.shown = v and true or false
        if v then
            local l = v.line
            r.icon:SetTexture(v.icon); r.icon:Show()
            local s = string.format("%s x%d", l.name, l.qty)
            if not v.known then s = s .. " (" .. L["not known"] .. ")"
            elseif v.reagents then s = s .. "  " .. v.reagents end
            if v.known and (v.canCraft or 1) >= 1 then any = true end
            r.line = s; r.text:SetText(s); r.text:Show()
            local c = v.known and TH.C.text or TH.C.muted
            r.text:SetTextColor(c[1], c[2], c[3])
        else r.line = nil; r.icon:Hide(); r.text:Hide() end
    end
    if P.btn.SetEnabled then P.btn:SetEnabled(any) end
end
Q.Panel = function() return P end

function Q.Open(show)
    if not show then if P then P:Hide() end return end
    if #Q.Items() == 0 or not build() then return end
    Q.Anchor(); P:Show(); Q.Refresh()
end

-- the craft events are only registered while a trade skill window is open (nothing to count otherwise)
local function craftEvents(f, on)
    local unreg = f.UnregisterEvent
    if on then
        if f.RegisterUnitEvent then pcall(f.RegisterUnitEvent, f, "UNIT_SPELLCAST_SUCCEEDED", "player") else pcall(f.RegisterEvent, f, "UNIT_SPELLCAST_SUCCEEDED") end
        pcall(f.RegisterEvent, f, "CHAT_MSG_LOOT")
    elseif unreg then
        pcall(unreg, f, "UNIT_SPELLCAST_SUCCEEDED"); pcall(unreg, f, "CHAT_MSG_LOOT")
    end
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_UPDATE", "TRADE_SKILL_CLOSE" }) do pcall(f.RegisterEvent, f, e) end
    local G = ns.Guard or function(_, fn) return fn end
    local pending
    f:SetScript("OnEvent", G("Queue.OnEvent", function(_, e, a, _, c)
        if e == "TRADE_SKILL_CLOSE" then craftEvents(f, false); return Q.Open(false) end
        if e == "TRADE_SKILL_SHOW" or e == "TRADE_SKILL_UPDATE" then
            if e == "TRADE_SKILL_SHOW" then craftEvents(f, true) end
            if inCombat() then return end
            if P and P:IsShown() then
                -- UPDATE fires per craft and per filter click: one refresh per burst
                local T = _G.C_Timer
                if e == "TRADE_SKILL_UPDATE" and type(T) == "table" and T.After then
                    if pending then return end
                    pending = true
                    return T.After(0.3, function() pending = false; pcall(Q.Refresh) end)
                end
                return Q.Refresh()
            end
            if ns.Settings and not ns.Settings.Get("queueAutoShow") then return end
            return Q.Open(true)
        end
        if e == "UNIT_SPELLCAST_SUCCEEDED" then if a == "player" then Q.OnCast(c) end return end
        Q.OnLoot(a)
    end))
end

-- /tsim queue: the paste box (the Import button routes TSIM-QUEUE1 here through ns.ImportPlan)
local U = ns.UI
if U and U.Slash then
    local old = U.Slash
    U.Slash = function(msg)
        if type(msg) == "string" and msg:gsub("^%s+", ""):gsub("%s+$", "") == "queue" then return U.ShowImport() end
        return old(msg)
    end
    if _G.SlashCmdList then _G.SlashCmdList["TORPORSIM"] = U.Slash end
end
