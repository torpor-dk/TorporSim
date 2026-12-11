-- TorporSim: wanted-item index from the imported plan, owned cache, EP delta, slot rows, tooltip lines, /tsim list text.
local _, ns = ...
ns = ns or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L

-- slot codes are WoW inventory slot ids
local SLOTS = { ["1"] = "Head", ["2"] = "Neck", ["3"] = "Shoulder", ["5"] = "Chest", ["6"] = "Waist", ["7"] = "Legs",
    ["8"] = "Feet", ["9"] = "Wrist", ["10"] = "Hands", ["11"] = "Ring 1", ["12"] = "Ring 2", ["13"] = "Trinket 1",
    ["14"] = "Trinket 2", ["15"] = "Back", ["16"] = "Main Hand", ["17"] = "Off Hand", ["18"] = "Ranged" }
local PAPERDOLL = { 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14, 16, 17, 18 }
local PAIR = { [11] = 12, [12] = 11, [13] = 14, [14] = 13 }
local function plan() return _G.TorporSimDB and _G.TorporSimDB.plan end
-- id->name from the plan (ns.Names set by ImportPlan; the saved plan.names survives /reload); falls back to ids.
local function nm(kind, id)
    local p = plan()
    return (ns.Names and ns.Names[kind] and ns.Names[kind][id]) or (p and p.names and p.names[kind] and p.names[kind][id]) or L["Unknown"]
end
local function zname(id) return nm("zone", id) end
local function nname(id) return nm("npc", id) end
local function tname(id) return nm("token", id) end
local Guard = ns.Guard or function(_, f) return f end
local function idOf(link) link = ns.NoSecret and ns.NoSecret(link) or link; return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil end
local function slotName(s) return L[SLOTS[tostring(s)] or tostring(s)] end
ns.SlotName = slotName

-- pub/sub: "PLAN", "OWNED", "GEAR", "OPTIONS"
local subs = {}
function ns.On(ev, fn) subs[ev] = subs[ev] or {}; table.insert(subs[ev], fn) end
function ns.Fire(ev)
    for _, fn in ipairs(subs[ev] or {}) do pcall(fn, ev) end
end

-- ---- owned / equipped cache (only when an event frame exists to invalidate it) ----
local cache
local function scan()
    local own, eq, eqSet = {}, {}, {}
    for slot = 1, 19 do
        local ok, l = pcall(_G.GetInventoryItemLink or function() end, "player", slot)
        local id = ok and idOf(l)
        if id then own[id] = true; eq[slot] = id; eqSet[id] = true end
    end
    local C = _G.C_Container
    local nslots = (C and C.GetContainerNumSlots) or _G.GetContainerNumSlots
    local getlink = (C and C.GetContainerItemLink) or _G.GetContainerItemLink
    if nslots and getlink then
        for _, bag in ipairs(ns.BagIDs()) do
            local ok, n = pcall(nslots, bag)
            for i = 1, ok and tonumber(n) or 0 do
                local ok2, l = pcall(getlink, bag, i)
                local id = ok2 and idOf(l)
                if id then own[id] = true end
            end
        end
    end
    local db = _G.TorporSimDB
    local okN, me = pcall(function() return (_G.UnitName("player") or "?") .. "-" .. (_G.GetRealmName() or "?") end)
    local bank = okN and type(db) == "table" and type(db.bank) == "table" and db.bank[me]
    for _, it in ipairs(type(bank) == "table" and type(bank.items) == "table" and bank.items or {}) do
        if type(it) == "table" and tonumber(it.id) then own[it.id] = true end -- bank cache (Level.lua) counts as owned
    end
    return { own = own, eq = eq, eqSet = eqSet }
end
local function state()
    if cache and ns.frame then return cache end
    cache = scan()
    return cache
end
-- Level.lua's caches go with it: it subscribes to OWNED after UI/Overlay, so it would refresh them stale otherwise
local function invalidate()
    cache = nil
    if ns.Level and ns.Level.Invalidate then ns.Level.Invalidate() end
end

-- ids equipped, in bags or in the bank cache. Every API call under pcall.
function ns.OwnedItems() return state().own end

-- ---- where an item comes from when it is not an instance boss drop ----
-- The plan sends quest, vendor, crafted, reputation and world-drop sources as drops with zone 0 (and npc 0). Their text comes
-- from the item table (Data.lua, the Gear Planner's "Quest: Thicker Than Water (lvl 54)"); the kind from its prefix.
local KIND_OF_PREFIX = { Quest = "quest", Vendor = "vendor", Crafted = "crafted", Reputation = "rep", PvP = "pvp" }
ns.SourceKinds = { "quest", "vendor", "crafted", "rep", "pvp", "drop", "world", "unknown" } -- display order
ns.SourceKindLabel = { quest = "Quests", vendor = "Vendors", crafted = "Crafted", rep = "Reputation", pvp = "PvP",
    drop = "Other drops", world = "World drops", unknown = "Source unknown" }
-- kind, text for an item: text = the item table's source text (nil when it has none)
function ns.SourceKind(itemId)
    local LV = ns.Level
    local rec = LV and LV.DB and itemId and LV.DB()[itemId]
    local text = rec and type(rec.src) == "string" and rec.src ~= "" and rec.src or nil
    if not text then return "unknown", nil end
    local pre = text:match("^(%a+)")
    if KIND_OF_PREFIX[pre] then return KIND_OF_PREFIX[pre], text end
    if text:find("^World drop") then return "world", text end
    if text:find(" - ", 1, true) then return "drop", text end
    return "unknown", text
end
-- a plan drop entry that is not a boss in an instance (zone 0)
local function offInstance(d) return (d[2] or 0) == 0 end
ns.OffInstance = offInstance

-- ---- index ----
local idx
local function build()
    local p = plan()
    idx = { plan = p, byItem = {}, dropByItem = {}, zones = {}, twoHand = {} }
    if not p then return idx end
    local slots = {}
    for s in pairs(p.top or {}) do slots[#slots + 1] = s end
    table.sort(slots, function(a, b) return (tonumber(a) or 0) < (tonumber(b) or 0) end)
    for _, s in ipairs(slots) do
        for rank, e in ipairs(p.top[s]) do
            local l = idx.byItem[e[1]] or {}
            idx.byItem[e[1]] = l
            l[#l + 1] = { slot = s, rank = rank, ep = e[2], soon = e[3] }
            if e[4] then idx.twoHand[e[1]] = true end
        end
    end
    local zi, bi, oseen = {}, {}, {}
    idx.other = {} -- off-instance items in plan order: {id, kind, text}
    for _, d in ipairs(p.drops or {}) do
        if not idx.dropByItem[d[1]] or (offInstance(idx.dropByItem[d[1]]) and not offInstance(d)) then idx.dropByItem[d[1]] = d end
    end
    for _, d in ipairs(p.drops or {}) do
        if offInstance(d) then -- listed apart only when the item has no instance source at all
            if not oseen[d[1]] and offInstance(idx.dropByItem[d[1]]) then
                oseen[d[1]] = true
                local k, t = ns.SourceKind(d[1])
                idx.other[#idx.other + 1] = { id = d[1], kind = k, text = t }
            end
        else
            local z = zi[d[2]]
            if not z then z = { zone = d[2], name = zname(d[2]), bosses = {} }; zi[d[2]] = z; idx.zones[#idx.zones + 1] = z end
            local key = d[2] .. ":" .. d[3]
            local b = bi[key]
            if not b then b = { npc = d[3], name = nname(d[3]), items = {} }; bi[key] = b; z.bosses[#z.bosses + 1] = b end
            b.items[#b.items + 1] = d
        end
    end
    return idx
end
function ns.Index() return build() end
local function getIdx()
    if idx and idx.plan == plan() then return idx end
    return build()
end

-- ---- two-handers ----
-- a two-hander replaces main hand and off hand together. The plan flags them (top entry 4th field); old plans without the flag
-- fall back to the client's equip location (GetItemInfoInstant works for uncached items).
local function isTwoHand(id)
    if not id then return false end
    if getIdx().twoHand[id] then return true end
    local f = (_G.C_Item and _G.C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
    if not f then return false end
    local ok, _, _, _, loc = pcall(f, id)
    return ok and loc == "INVTYPE_2HWEAPON"
end
ns.IsTwoHand = isTwoHand

local function epIn(slot, id)
    local p = plan()
    for _, e in ipairs(p and p.top[tostring(slot)] or {}) do if e[1] == id then return e[2] end end
end

-- ---- EP delta ----
-- ep of the equipped item(s) the candidate for `slot` replaces: weaker of the pair for rings/trinkets; main hand + off hand
-- for a two-hander (twoHand). Returns ep, or nil + "unlisted" when an equipped item is not in its slot's top list, or nil + "2h"
-- for an off-hand candidate while a two-hander is worn (it would not replace anything on its own).
local function baseEp(slot, st, twoHand)
    if slot == 17 and isTwoHand(st.eq[16]) then return nil, "2h" end
    if slot == 16 and twoHand then
        local sum = 0
        for _, sl in ipairs({ 16, 17 }) do
            local id = st.eq[sl]
            if id then
                local ep = epIn(sl, id)
                if not ep then return nil, "unlisted" end
                sum = sum + ep
            end
        end
        return sum
    end
    local p = plan()
    local list = p and p.top[tostring(slot)] or {}
    local slots = PAIR[slot] and { slot, PAIR[slot] } or { slot }
    local worst
    for _, sl in ipairs(slots) do
        local id, ep = st.eq[sl], 0
        if id then
            ep = nil
            for _, e in ipairs(list) do if e[1] == id then ep = e[2]; break end end
            if not ep then return nil, "unlisted" end
        end
        if not worst or ep < worst then worst = ep end
    end
    return worst
end

local function wornIn(slot, id, st)
    return st.eq[slot] == id or (PAIR[slot] and st.eq[PAIR[slot]] == id)
end

-- gain vs equipped in the item's best slot; gain|nil, slot (number), "unlisted"|nil
function ns.Delta(itemId)
    local l = getIdx().byItem[itemId]
    if not l then return nil end
    local st = state()
    local bestG, bestS, bestFlag
    for _, e in ipairs(l) do
        local s = tonumber(e.slot)
        local g, flag
        if wornIn(s, itemId, st) then g = 0
        else
            local b, f = baseEp(s, st, isTwoHand(itemId))
            g, flag = b and (e.ep - b) or nil, f
        end
        if not bestS or (g and (not bestG or g > bestG)) then bestG, bestS, bestFlag = g, s, flag end
    end
    return bestG, bestS, bestFlag
end

function ns.Wanted(itemId)
    local p = plan()
    if not p or not itemId then return nil end
    local ix = getIdx()
    if not ix.byItem[itemId] then return nil end
    local _, slot = ns.Delta(itemId)
    for _, e in ipairs(ix.byItem[itemId]) do
        if tonumber(e.slot) == slot then
            local w = { slot = e.slot, rank = e.rank, ep = e.ep, soon = e.soon, twoHand = isTwoHand(itemId) or nil }
            local d = ix.dropByItem[itemId]
            if d and not offInstance(d) then w.zone, w.npc, w.chance, w.token = d[2], d[3], d[4], d[5] end
            return w
        end
    end
end

local function chancePct(c) return string.format("%.1f", c / 10) end

-- "Stratholme - Baron Rivendare (8.0%)" | "token Y from X" | "soon (lvl N)" | nil
function ns.Source(itemId)
    local ix = getIdx()
    local w = ix.byItem[itemId]
    local d = ix.dropByItem[itemId]
    local soon = w and w[1].soon
    local s
    if d and offInstance(d) and not d[5] then
        local k, text = ns.SourceKind(itemId)
        s = text or L[ns.SourceKindLabel[k]]
    elseif d then
        if d[5] then s = string.format(L["token %s from %s"], tname(d[5]), nname(d[3]))
        else
            s = zname(d[2]) .. " - " .. nname(d[3])
            if d[4] and d[4] >= 0 then s = s .. " (" .. chancePct(d[4]) .. "%)" end
        end
    end
    if soon then
        local t = string.format(L["soon (lvl %d)"], soon)
        s = s and (t .. " · " .. s) or t
    end
    return s
end

-- ---- slot rows ----
function ns.SlotRows()
    local p = plan()
    local st = state()
    local rows = {}
    for _, slot in ipairs(PAPERDOLL) do
        local list = p and p.top[tostring(slot)] or {}
        local row = { slot = slot, slotName = slotName(slot), equippedId = st.eq[slot], top = {} }
        for rank, e in ipairs(list) do
            local owned = st.eqSet[e[1]] and "equipped" or (st.own[e[1]] and "bags") or nil
            local th = (slot == 16 or slot == 17) and isTwoHand(e[1]) or nil
            row.top[#row.top + 1] = { id = e[1], rank = rank, ep = e[2], soon = e[3], owned = owned, src = ns.Source(e[1]), twoHand = th }
            if not owned and not row.bestUnownedId then row.bestUnownedId = e[1]; row.bestEp = e[2]; row.twoHand = th end
        end
        if row.bestUnownedId then
            local b, why = baseEp(slot, st, row.twoHand)
            if b then row.gain = row.bestEp - b end
            if why == "2h" then row.behind2H = true end -- off hand while a two-hander is worn: no upgrade claimed
        end
        row.bestEp = nil
        if #row.top > 0 then
            local eqRank
            for _, t in ipairs(row.top) do if t.id == row.equippedId then eqRank = t.rank end end
            if row.top[1].owned == "equipped" then row.badge = "green"
            elseif eqRank then row.badge = "yellow"
            elseif row.bestUnownedId then row.badge = "red" end
        end
        rows[#rows + 1] = row
    end
    return rows
end

-- ---- tooltip ----
local function tipMode()
    local ui = _G.TorporSimDB and _G.TorporSimDB.ui
    return ui and ui.tip or "on"
end

local function head(w)
    local ep = math.floor(w.ep + 0.5)
    if w.soon then return string.format(L["TorporSim: soon (lvl %d) for %s, +%d EP"], w.soon, slotName(w.slot), ep) end
    return string.format(L["TorporSim: #%d for %s, +%d EP"], w.rank, slotName(w.slot), ep)
end

local function sourceLine(itemId, w)
    if ns.OwnedItems()[itemId] then return L["(you have it)"] end
    if w.npc then
        local ch = (w.chance and w.chance >= 0) and string.format(" (%.1f%%)", w.chance / 10) or ""
        if w.token then return string.format(L["- token %s from %s%s"], tname(w.token), nname(w.npc), ch) end
        return string.format(L["- drops from %s%s"], nname(w.npc), ch)
    end
end

-- single combined string (old format, no delta)
function ns.TooltipLine(itemId)
    local w = ns.Wanted(itemId)
    if not w then return nil end
    local src = sourceLine(itemId, w)
    return src and (head(w) .. " " .. src) or head(w)
end

-- line1 (+ delta), line2 (source / owned); nil when the item is not wanted or the tooltip option hides it
local function lines(itemId)
    local mode = tipMode()
    if mode == "off" or not itemId then return nil end
    local w = ns.Wanted(itemId)
    if not w then return nil end
    local gain, _, flag = ns.Delta(itemId)
    if mode ~= "on" and gain and gain <= 0 then return nil end
    local l1 = head(w)
    if gain then
        if gain > 0.5 then l1 = l1 .. string.format(L[" (+%d over yours)"], math.floor(gain + 0.5))
        elseif gain < -0.5 then l1 = l1 .. L[" (yours is better)"] end
    elseif flag == "unlisted" then l1 = l1 .. L[" (not in top list)"] end
    return l1, sourceLine(itemId, w), w
end
function ns.TooltipLines(itemId)
    local l1, l2 = lines(itemId)
    return l1, l2
end

local added = setmetatable({}, { __mode = "k" })
-- guard: HookScript path only (cleared on OnTooltipCleared). The TooltipDataProcessor post-call runs once per
-- fresh tooltip build and has no clear hook, so a guard there would drop the lines on every rebuild.
local function addLines(t, id, noGuard)
    if not id or (not noGuard and added[t] == id) then return end
    local l1, l2, w = lines(id)
    local r, g, b = 0.2, 1, 0.2
    if l1 then
        if w.rank == 1 and not w.soon then r, g, b = 1, 0.82, 0 else r, g, b = 0.4, 0.8, 1 end
    elseif ns.Level and ns.Level.TooltipLines and not ns.Wanted(id) then -- not in the plan: the leveling upgrade line (Level.lua)
        l1, l2 = ns.Level.TooltipLines(id)
    end
    local any = false
    if l1 then t:AddLine(l1, r, g, b); any = true end
    if l1 and l2 then t:AddLine(l2, 0.6, 0.6, 0.6) end
    -- "BiS for <spec>" (BiS.lua) and "Gear value +x% (<spec>)" (Level.lua)
    local bis = ns.BiS and ns.BiS.TooltipLine and ns.BiS.TooltipLine(id)
    if bis then t:AddLine(bis, 1, 0.5, 0); any = true end
    local gs = ns.GearSets and ns.GearSets.TooltipLine and ns.GearSets.TooltipLine(id) -- "Gear set <name>: +x vs <item>" (GearSets.lua)
    if gs then t:AddLine(gs, 0.4, 0.8, 1); any = true end
    local v, pct = nil, nil
    if ns.Level and ns.Level.ValueLine then v, pct = ns.Level.ValueLine(id) end
    if v then
        if pct > 0 then t:AddLine(v, 0.2, 1, 0.2) else t:AddLine(v, 0.6, 0.6, 0.6) end
        any = true
    end
    if not any then return end
    added[t] = id
    if t.Show then t:Show() end
end

local hooked, tdpDone = {}, false
local function hook()
    local TDP, E = _G.TooltipDataProcessor, _G.Enum
    if TDP and TDP.AddTooltipPostCall and E and E.TooltipDataType then
        if tdpDone then return end
        tdpDone = true
        pcall(TDP.AddTooltipPostCall, E.TooltipDataType.Item, function(t, data)
            pcall(function()
                local id = data and tonumber(data.id)
                if not id then local _, link = t:GetItem(); id = idOf(link) end
                addLines(t, id, true)
            end)
        end)
        return
    end
    for _, name in ipairs({ "GameTooltip", "ItemRefTooltip", "ShoppingTooltip1", "ShoppingTooltip2" }) do
        local tip = _G[name]
        if tip and tip.HookScript and not hooked[tip] then
            hooked[tip] = true
            pcall(tip.HookScript, tip, "OnTooltipSetItem", function(t)
                pcall(function()
                    local _, link = t:GetItem()
                    addLines(t, idOf(link))
                end)
            end)
            pcall(tip.HookScript, tip, "OnTooltipCleared", function(t) added[t] = nil end)
        end
    end
end
ns.HookTooltip = hook
hook()

local function itemName(id)
    local ok, n = pcall((_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo or function() end, id)
    return (ok and n) or ("item " .. id)
end

-- drop list grouped by dungeon, "[x]" for owned items
function ns.ListText()
    local p = plan()
    if not p then return L["No plan imported. Use /tsim import"] end
    local own, by, order = ns.OwnedItems(), {}, {}
    for _, d in ipairs(p.drops) do
        if not by[d[2]] then by[d[2]] = {}; order[#order + 1] = d[2] end
        table.insert(by[d[2]], d)
    end
    local out = {}
    for _, z in ipairs(order) do
        out[#out + 1] = zname(z)
        for _, d in ipairs(by[z]) do
            out[#out + 1] = string.format("  [%s] %s (%s)%s", own[d[1]] and "x" or " ", itemName(d[1]), nname(d[3]), d[5] and (", token: " .. tname(d[5])) or "")
        end
    end
    return table.concat(out, "\n")
end

-- ---- saved variables ----
local UI_DEFAULTS = { tab = "gear", onlyUpgrades = true, hideOwned = false, paperdoll = true, bags = false, tip = "on", minimap = true }
function ns.Migrate()
    local db = _G.TorporSimDB
    if db == nil then db = {}; _G.TorporSimDB = db end
    if type(db) ~= "table" then return end
    if type(db.schema) == "number" and db.schema > 2 then return end
    if type(db.ui) ~= "table" then db.ui = {} end
    for k, v in pairs(UI_DEFAULTS) do if db.ui[k] == nil then db.ui[k] = v end end
    if type(db.ui.expanded) ~= "table" then db.ui.expanded = {} end
    if db.ui.dirty == nil then db.ui.dirty = false end
    if ns.MigratePlans then ns.MigratePlans(db) end
    db.schema = 2
end

ns.On("PLAN", invalidate)
ns.On("PLAN", build)
ns.On("GEAR", invalidate)
ns.On("GEAR", function()
    local ui = _G.TorporSimDB and _G.TorporSimDB.ui
    if type(ui) == "table" then ui.dirty = true end
end)

if CreateFrame then
    local f = CreateFrame("Frame")
    local fireDue = false
    ns.frame = f
    f:RegisterEvent("ADDON_LOADED")
    f:RegisterEvent("PLAYER_LOGIN")
    f:RegisterEvent("BAG_UPDATE_DELAYED")
    f:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
    f:SetScript("OnEvent", Guard("Wanted.OnEvent", function(_, ev, arg1)
        arg1 = ns.NoSecret and ns.NoSecret(arg1) or arg1
        if ev == "ADDON_LOADED" then
            if arg1 == "TorporSim" then ns.Migrate() end
        elseif ev == "PLAYER_LOGIN" then
            build()
        elseif ev == "PLAYER_EQUIPMENT_CHANGED" then
            ns.Fire("GEAR"); ns.Fire("OWNED")
        elseif ev == "BAG_UPDATE_DELAYED" then
            invalidate() -- caches drop at once; the (heavy) refresh of every subscriber is coalesced within 0.5 s
            local T = _G.C_Timer
            if not (T and T.After) then ns.Fire("OWNED")
            elseif not fireDue then fireDue = true; T.After(0.5, function() fireDue = false; ns.Fire("OWNED") end) end
        end
    end))
end
