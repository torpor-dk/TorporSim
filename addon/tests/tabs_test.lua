-- Orders tab (header, intro, open-order count) and the Import/Export pane (sections, fields other code uses, tooltip choice).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local texts, backdrops
local function newFrame()
    local f = { text = "", shown = false, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "SetChecked" then return function(s, v) s.checked = v end end
        if k == "SetBackdropColor" then return function(s, r, g, b) s.bg = { r, g, b }; backdrops[#backdrops + 1] = s end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() local x = newFrame(); texts[#texts + 1] = x; return x end end
        if k == "GetChecked" then return function() return false end end
        return function(s) return s end
    end })
end
local function setup(files)
    Mock.reset()
    texts, backdrops = {}, {}
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent, _G.Minimap, _G.UISpecialFrames, _G.SlashCmdList, _G.TorporSimCharDB, _G.GameTooltip = newFrame(), nil, {}, {}, nil, nil
    _G.GetItemInfo = function(id) return "Item" .. id end
    return Mock.load("Json", "Export", "Track", "Import", "Wanted", "UI", "Panels", unpack(files or {}))
end
local function all() local t = {} for _, f in ipairs(texts) do t[#t + 1] = tostring(f.text) end return table.concat(t, "\n") end
local function done() _G.CreateFrame, _G.UIParent, _G.GetItemInfo = nil, nil, nil end

function T.test_orders_tab_header_and_open_count()
    local ns = setup({ "Orders" })
    local f = assert(io.open(Mock.addon_dir .. "/../tests/fixtures/order1.txt", "rb")); local s = f:read("*a"):gsub("%s+$", ""); f:close()
    eq(ns.UI.CountOf("orders"), "0")
    assert(ns.Orders.Import(s))
    eq(ns.UI.CountOf("orders"), "1", "one open order")
    ns.UI.Open("orders")
    local txt = all()
    assert(txt:find("Guild orders", 1, true) and txt:find("Pay COD button", 1, true), txt)
    -- fully paid: not open
    for _, l in ipairs(_G.TorporSimCharDB.orders["42"].lines) do l.paidQty = l.qty end
    eq(ns.UI.CountOf("orders"), "0", "paid")
    ns.Orders.Forget("42")
    eq(ns.UI.CountOf("orders"), "0")
    done()
end

function T.test_import_export_sections_fields_and_tooltip_choice()
    local ns = setup()
    ns.UI.Open("io")
    local U = ns.UI
    for _, k in ipairs({ "edit", "status", "hint", "importBtn", "pawn", "mana", "optPaper", "optBags", "optMap", "optQuest", "optNudge",
        "tipBtns", "ioRefresh" }) do assert(U[k], k) end
    local txt = all()
    for _, h in ipairs({ "Export / import", "Character sheet and bags", "Tooltip", "Reminders and minimap", "Pawn string", "Diagnostics",
        "Show on character sheet", "Mark in bags", "Mark best quest reward", "Old export reminder", "Show minimap button", "Recent fights" }) do
        assert(txt:find(h, 1, true), h)
    end
    eq(#U.tipBtns, 3)
    eq(U.optPaper.checked, true); eq(U.optNudge.checked, true)
    -- tooltip choice: the active one is crimson, the others card2
    local red = ns.Theme.C.red
    local function bgOf(i) return U.tipBtns[i][2].bg end
    eq(bgOf(1)[1], red[1], "On active by default"); assert(bgOf(2)[1] ~= red[1])
    U.tipBtns[2][2].scripts.OnClick()
    eq(TorporSimDB.ui.tip, "upgrades"); eq(bgOf(2)[1], red[1]); assert(bgOf(1)[1] ~= red[1])
    -- an option writes TorporSimDB.ui
    U.optBags.scripts.OnClick({ GetChecked = function() return true end })
    eq(TorporSimDB.ui.bags, true)
    done()
end

return T
