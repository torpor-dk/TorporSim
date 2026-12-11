-- Tooltip.lua: the one TorporSim item block (instance sources index, guild/TSM/scan/vendor lines, no duplicate on re-hover).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function data()
    return {
        meta = { build = "x" },
        inst = {
            { n = "Scarlet Monastery - Armory", lv = "32-42", b = { { n = "Herod", l = { { id = 7717, n = "Ravager", p = 14.2 } } } } },
            { n = "Fake Keep", lv = "40-45", b = { { n = "Boss A", l = { { id = 7717, n = "Ravager" }, { id = 5, n = "Other" } } } } },
        },
        drops = { [117] = { { s = "Fake Boar", p = 12.4, w = 40 } } },
        tsm = { at = 1, realm = "EU PvP", p = { [7717] = { m = 123456, h = 100000 } } },
    }
end
local function setup(d)
    Mock.reset()
    _G.InCombatLockdown = function() return false end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.TorporSimGuildData, _G.C_AddOns, _G.GetAddOnInfo = nil, nil, nil
    if d then _G.C_AddOns = { DoesAddOnExist = function() return true end, LoadAddOn = function() _G.TorporSimGuildData = d; return true end } end
    _G.GetItemInfo = function(id) if id == 7717 then return "Ravager", nil, nil, nil, nil, nil, nil, nil, nil, nil, 2500 end end
    _G.GetItemCount = nil
    _G.IsShiftKeyDown = function() return false end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    return Mock.load("Json", "Settings", "AH", "Market", "Tooltip", "GuildData")
end
local function has(lines, pat) for _, l in ipairs(lines) do if l:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):find(pat) then return true end end end

function T.test_source_index_item_in_two_instances_built_once()
    local d = data()
    local ns = setup(d)
    local s = ns.Tooltip.Sources(7717)
    assert(#s == 2 and s[1].inst == "Scarlet Monastery - Armory" and s[1].boss == "Herod" and s[2].inst == "Fake Keep")
    d.inst[1].b[1].l[1].id = 1 -- cached: same data table is not rescanned
    assert(#ns.Tooltip.Sources(7717) == 2)
    assert(ns.Tooltip.Sources(999) == nil)
end

function T.test_block_with_guild_data_and_tsm()
    local ns = setup(data())
    local b = ns.Tooltip.Block(7717, false)
    assert(b[1]:find("TorporSim") and b[2]:find("Dungeon: Scarlet Monastery %- Armory %(32%-42%)"), table.concat(b, "\n"))
    assert(b[3]:find("Boss: Herod  14%%") and b[4]:find("Also: Fake Keep %- Boss A"), table.concat(b, "\n"))
    assert(has(b, "TSM market 12") and has(b, "historical 10") and has(b, "Vendor: 25"), table.concat(b, "\n"))
    assert(#b <= 7)
    assert(ns.Tooltip.Block(117, false)[2]:find("Drop: 12%% from Fake Boar"), "observed drops when not in a loot table")
    ns.Settings.Set("guildDrops", false)
    assert(not has(ns.Tooltip.Block(7717, false), "Dungeon:"), "setting off: no source lines")
end

function T.test_block_without_guild_data_or_tsm()
    local ns = setup(nil)
    local b = ns.Tooltip.Block(7717, false)
    assert(#b == 2 and has({ b[2] }, "Vendor: 25") and not has(b, "TSM") and not has(b, "Dungeon"), table.concat(b, "\n"))
    assert(#ns.Tooltip.Block(42, false) == 0, "nothing known: no header either")
    local d = data(); d.tsm = nil
    ns = setup(d)
    b = ns.Tooltip.Block(7717, false)
    assert(has(b, "Dungeon:") and not has(b, "TSM"))
end

function T.test_one_block_per_hover_no_duplicates()
    local ns = setup(data())
    local lines = {}
    local tip = { AddLine = function(_, l) lines[#lines + 1] = l end, Show = function() end }
    ns.Market.AddTip(tip, 7717)
    local n = #lines
    ns.Market.AddTip(tip, 7717)
    local heads = 0
    for _, l in ipairs(lines) do if l:find("TorporSim|r$") then heads = heads + 1 end end
    assert(n > 2 and #lines == n and heads == 1, "same item twice: one block")
    assert(ns.GD.AddItemLine == nil, "GuildData adds no separate drop line")
end

return T
