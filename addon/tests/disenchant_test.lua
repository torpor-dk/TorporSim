-- Disenchant.lua: what an item breaks into (OneForAll's table), its value, the AH deals and their filters, My Bags, Find a Material,
-- the Disenchant button only for a character that knows it; the Crafts page's Disenchant tab builds.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function load() Mock.reset(); return Mock.load("Crafts", "Disenchant").Disenchant end

function T.test_breaks_into_by_quality_level_and_slot()
    local D = load()
    local a = D.Breaks(12, 2, 4)
    eq(a[1][1], 10940, "green armor 5-15: Strange Dust"); eq(a[1][2], 0.8); eq(#a, 2, "no shard up to 15")
    local w = D.Breaks(12, 2, 2)
    eq(w[2][1], 10938); eq(w[2][2], 0.8, "weapons mostly essence")
    eq(#D.Breaks(18, 2, 4), 3, "a 5% shard from 16"); eq(D.Breaks(18, 2, 4)[1][2], 0.75); eq(D.Breaks(30, 3, 4)[1][1], 11084, "blue 26-30: Large Glimmering Shard")
    eq(D.Breaks(62, 4, 2)[1][1], 20725, "purple 61+: Nexus Crystal")
    eq(D.Breaks(4, 2, 4), nil, "under item level 5"); eq(D.Breaks(30, 1, 4), nil, "white"); eq(D.Breaks(30, 2, 0), nil, "not armor or weapon")
    assert(D.MATS[11083] and D.MATS[20725] and not D.MATS[2589])
end

function T.test_value_and_deal_filtering()
    local D = load()
    local price = function(id) return ({ [10940] = 100, [10938] = 1000 })[id] end
    local parts = D.Breaks(12, 2, 4) -- 80% 1-2 dust (1.5 x 100), 20% 1-2 essence (1.5 x 1000)
    eq(D.Value(parts, price), math.floor(0.8 * 1.5 * 100 + 0.2 * 1.5 * 1000 + 0.5))
    eq(D.Value(parts, function() end), nil, "no prices")
    local v, partly = D.Value(parts, function(id) return id == 10940 and 100 or nil end); eq(v, 120); eq(partly, true)
    assert(math.abs(D.Expect(parts, 10938) - 0.3) < 1e-9)
    local items = { { id = 1, buy = 100, info = { ilvl = 12, quality = 2, class = 4 }, age = 600 }, -- de 420: +320
        { id = 2, buy = 400, info = { ilvl = 12, quality = 2, class = 4 } },                     -- +20, 5%
        { id = 3, buy = 900, info = { ilvl = 12, quality = 2, class = 4 } },                     -- dearer than its dust
        { id = 4, buy = 10, info = { ilvl = 12, quality = 1, class = 4 } } }                     -- white
    local rows, tot = D.Deals(items, { price = price })
    eq(#rows, 2); eq(rows[1].id, 1, "most profit first"); eq(rows[1].profit, 320); eq(rows[1].age, 600)
    eq(tot.n, 2); eq(tot.profit, 340, "footer: about X if you buy them all")
    eq(#D.Deals(items, { price = price, mins = true, minProfit = 100, minMargin = 0.1 }), 1, "over my minimums")
    eq(#D.Deals(items, { price = price, can = true, knows = false }), 0, "only ones I can disenchant: none without the spell")
    eq(#D.Deals(items, { price = price, can = true, knows = true }), 2)
    -- My Bags: difference against selling
    local bags = D.Bags({ { id = 1, n = 2, info = { ilvl = 12, quality = 2, class = 4 } }, { id = 2, n = 1, info = { ilvl = 12, quality = 2, class = 2 } } },
        { price = price, sellOf = function(id) return id == 1 and 1000 or 50 end })
    eq(#bags, 2); eq(bags[1].id, 2, "the weapon pays more disenchanted"); eq(bags[2].diff, 420 - 1000)
    eq(#D.Bags({ { id = 1, n = 2, info = { ilvl = 12, quality = 2, class = 4 } } }, { price = price, sellOf = function() return 1000 end, pays = true }), 0)
    -- Find a Material: cheapest per expected essence
    local f = D.Find(10938, { { id = 5, buy = 300, info = { ilvl = 12, quality = 2, class = 2 } }, { id = 6, buy = 300, info = { ilvl = 12, quality = 2, class = 4 } } })
    eq(f[1].id, 5, "a weapon gives 1.2 essence, armor 0.3"); eq(f[1].per, 250)
end

function T.test_item_value_from_the_client_and_crafts_column()
    local D = load()
    _G.GetItemInfo = function(id) if id == 7 then return "Green Belt", nil, 2, 12, 1, "Armor", "Leather", 1, "INVTYPE_WAIST", nil, 50, 4 end end
    eq(D.ItemValue(7, function(id) return id == 10940 and 100 or 1000 end), 420)
    eq(D.ItemValue(8, function() return 1 end), nil, "not cached")
    _G.GetItemInfo = nil
end

local function newFrame()
    local f = { text = "", shown = true, scripts = {}, attrs = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "SetAttribute" then return function(s, a, v) s.attrs[a] = v end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "SetShown" then return function(s, v) s.shown = v and true or false end end
        if k == "IsVisible" or k == "IsShown" then return function(s) return s.shown end end
        if k == "GetHeight" or k == "GetWidth" or k == "GetStringHeight" or k == "GetStringWidth" or k == "GetLeft" or k == "GetBottom" then return function() return 100 end end
        if k == "GetEffectiveScale" then return function() return 1 end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        return function(s) return s end
    end })
end
function T.test_disenchant_button_only_when_known()
    Mock.reset()
    local made = {}
    _G.CreateFrame = function(_, name) local fr = newFrame(); if name then made[name] = fr end; return fr end
    _G.UIParent = newFrame()
    _G.GetItemInfo = function(id) return "Belt" .. id, nil, 2, 12, 1, "Armor", "Leather", 1, "", nil, 50, 4 end
    _G.GetContainerNumSlots = function(b) return b == 0 and 1 or 0 end
    _G.GetContainerItemLink = function() return "|Hitem:7::|h[Belt]|h" end
    _G.GetContainerItemInfo = function() return nil, 1 end
    local known = false
    _G.IsPlayerSpell = function(id) return id == 13262 and known end
    local ns = Mock.load("Json", "UI", "Panels", "AH", "Market", "Crafts", "Disenchant")
    ns.Market.View, ns.Market.Detail = nil, nil -- Market's own views are tested in market_ui_test
    local D = ns.Disenchant
    local pg = assert(D.Build(newFrame()))
    pg.S.tab = "bags"; pg.S.pays = false; pg:Refresh()
    eq(#pg.S.rows, 1, "the belt in the bags"); eq(pg.S.sel.bag, 0)
    local btn = made.TorporSimDisenchantButton
    assert(btn and not btn.shown, "no Disenchant: no button")
    known = true; pg:Refresh()
    assert(btn.shown, "knows Disenchant: the button"); -- by spell ID with the bag slot as its target: no spell name, so any client language (and no GetSpellInfo) works
    eq(btn.attrs.type, "spell"); eq(btn.attrs.spell, 13262); eq(btn.attrs["target-bag"], 0); eq(btn.attrs["target-slot"], 1)
    eq(btn.attrs.macrotext, nil, "no /cast macro")
    pg.S.tab = "ah"; pg:Refresh(); pg.S.tab = "find"; pg:Refresh()
    -- the Crafts page shows it as its Disenchant tab
    _G.TorporSimGuildData = nil
    local cp = assert(ns.Crafts.BuildCrafts(newFrame()))
    cp.S.tab = "de"; cp:Refresh()
    _G.CreateFrame, _G.UIParent, _G.GetItemInfo, _G.IsPlayerSpell, _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetContainerItemInfo = nil, nil, nil, nil, nil, nil, nil
end

-- the secure Disenchant button lives on UIParent (a protected child would make the whole TorporSim window protected: no close, tab
-- switch or page hide in combat), is moved/shown/hidden only out of combat, hides on entering combat and when its page hides
local function secFrame(parent, log)
    local f = { text = "", shown = true, scripts = {}, attrs = {}, kids = {}, parent = parent or false }
    if parent and rawget(parent, "kids") then parent.kids[#parent.kids + 1] = f end
    local function vis(s) if not s.shown then return false end; return not s.parent or not rawget(s.parent, "kids") or vis(s.parent) end
    local function fire(s, n) if s.scripts[n] then s.scripts[n](s) end; for _, k in ipairs(s.kids) do if k.shown then fire(k, n) end end end
    local function logged(name, fn) return function(s, ...) if log and s == log.btn and _G.InCombatLockdown() then log[#log + 1] = name end; return fn(s, ...) end end
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "GetScript" then return function(s, n) return s.scripts[n] end end
        if k == "GetParent" then return function(s) return s.parent or nil end end
        if k == "SetAttribute" then return logged(k, function(s, a, v) s.attrs[a] = v end) end
        if k == "Show" then return logged(k, function(s) local was = vis(s); s.shown = true; if not was and vis(s) then fire(s, "OnShow") end end) end
        if k == "Hide" then return logged(k, function(s) local was = vis(s); s.shown = false; if was then fire(s, "OnHide") end end) end
        if k == "SetShown" then return logged(k, function(s, v) if v then s:Show() else s:Hide() end end) end
        if k == "SetPoint" or k == "ClearAllPoints" or k == "SetSize" or k == "SetWidth" or k == "SetHeight" or k == "SetFrameStrata" or k == "SetFrameLevel" then
            return logged(k, function(s) return s end) end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "IsVisible" then return function(s) return vis(s) end end
        if k == "GetLeft" or k == "GetBottom" then return function() return 100 end end
        if k == "GetEffectiveScale" then return function() return 1 end end
        if k == "GetHeight" or k == "GetWidth" or k == "GetStringHeight" or k == "GetStringWidth" then return function() return 100 end end
        if k == "CreateFontString" or k == "CreateTexture" then return function(s) return secFrame(s) end end
        return function(s) return s end
    end })
end
function T.test_disenchant_button_on_uiparent_and_never_touched_in_combat()
    Mock.reset()
    local log, made, events = {}, {}, {}
    _G.UIParent = secFrame(nil, log)
    _G.CreateFrame = function(_, name, parent) local fr = secFrame(parent, log); if name then made[name] = fr end
        fr.RegisterEvent = function(s, e) events[e] = s end; return fr end
    local combat = false
    _G.InCombatLockdown = function() return combat end
    _G.GetItemInfo = function(id) return "Belt" .. id, nil, 2, 12, 1, "Armor", "Leather", 1, "", nil, 50, 4 end
    _G.GetContainerNumSlots = function(b) return b == 0 and 1 or 0 end
    _G.GetContainerItemLink = function() return "|Hitem:7::|h[Belt]|h" end
    _G.GetContainerItemInfo = function() return nil, 1 end
    _G.IsPlayerSpell = function(id) return id == 13262 end
    local ns = Mock.load("Json", "UI", "Panels", "AH", "Market", "Crafts", "Disenchant")
    ns.Market.View, ns.Market.Detail = nil, nil
    local window = secFrame(_G.UIParent, log) -- TorporSimFrame
    local pg = assert(ns.Disenchant.Build(window))
    pg.S.tab = "bags"; pg.S.pays = false; pg:Refresh()
    local btn = assert(made.TorporSimDisenchantButton); log.btn = btn
    eq(btn:GetParent(), _G.UIParent, "the secure button's parent is UIParent, not a TorporSim frame")
    assert(btn.shown, "out of combat: the button shows over the page")
    -- entering combat: hidden while it still may be (PLAYER_REGEN_DISABLED runs before the lockdown)
    local ev = assert(events.PLAYER_REGEN_DISABLED, "listens for combat"); local on = ev:GetScript("OnEvent")
    on(ev, "PLAYER_REGEN_DISABLED"); assert(not btn.shown, "hidden on entering combat")
    combat = true
    pg:Refresh(); pg.S.sel = nil; pg.Detail(); window:Hide(); window:Show(); pg:Hide(); pg:Show()
    if pg.scripts.OnUpdate then pg.scripts.OnUpdate(pg, 0.1) end
    eq(#log, 0, "in combat nothing touches the secure button: " .. table.concat(log, ","))
    combat = false; on(ev, "PLAYER_REGEN_ENABLED")
    pg:Refresh(); assert(btn.shown, "back after combat")
    -- its page hides (the window closes, another tab): the button hides; in combat that waits for the combat's end
    window:Hide(); assert(not btn.shown, "hides with the window")
    window:Show(); assert(btn.shown, "and comes back with it")
    combat = true; pg:Hide(); eq(#log, 0); combat = false; on(ev, "PLAYER_REGEN_ENABLED"); assert(not btn.shown, "hidden after combat: its page is gone")
    _G.CreateFrame, _G.UIParent, _G.GetItemInfo, _G.IsPlayerSpell, _G.GetContainerNumSlots, _G.GetContainerItemLink, _G.GetContainerItemInfo, _G.InCombatLockdown = nil, nil, nil, nil, nil, nil, nil, nil
end

return T
