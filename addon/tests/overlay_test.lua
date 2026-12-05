local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function frame(rec)
    local f
    f = setmetatable({}, { __index = function(_, k)
        return function(s, ...) if rec then rec[#rec + 1] = k end return s end
    end })
    return f
end
local function load(over)
    Mock.reset(over)
    _G.TorporSimDB = { ui = { bags = over and over.bags } }
    _G.CreateFrame = function() return frame() end
    local ns = { On = function() end }
    ns.OwnedItems = function() return (over and over.owned) or {} end
    ns.Wanted = function(id) return id == 777 and { slot = "1", rank = 2 } or nil end
    ns.Delta = function() return 5 end
    assert(loadfile(Mock.addon_dir .. "/Overlay.lua"))("TorporSim", ns)
    return ns
end

function T.test_badge_for()
    local O = load().Overlay
    assert(O.BadgeFor({ top = { { rank = 1, owned = "equipped" } } }) == "green")
    assert(O.BadgeFor({ top = { { rank = 1 }, { rank = 3, owned = "equipped" } } }) == "yellow")
    assert(O.BadgeFor({ top = { { rank = 1 } } }) == "red")
    assert(O.BadgeFor({ top = {} }) == nil and O.BadgeFor(nil) == nil)
    assert(O.BadgeFor({ badge = "red", top = {} }) == "red")
end

function T.test_load_without_blizzard_frames()
    for _, k in ipairs({ "CharacterFrame", "LootFrame", "ContainerFrame_Update", "hooksecurefunc" }) do _G[k] = nil end
    local ns = load()
    ns.Overlay.OnEvent("PLAYER_LOGIN")
    ns.Overlay.RefreshBadges(); ns.Overlay.RefreshLoot()
end

function T.test_bag_hook_only_when_option_on()
    local calls = {}
    _G.hooksecurefunc = function(n) calls[#calls + 1] = n end
    _G.ContainerFrame_Update = function() end
    load({ bags = false }).Overlay.Install()
    assert(#calls == 0, "installed with option off")
    load({ bags = true }).Overlay.Install()
    assert(#calls == 1 and calls[1] == "ContainerFrame_Update")
    _G.hooksecurefunc, _G.ContainerFrame_Update = nil, nil
end

function T.test_upgrade_notice_once()
    local owned = {}
    local ns = load({ owned = owned })
    local out = {}
    local oldprint = _G.print
    _G.print = function(s) out[#out + 1] = s end
    ns.Overlay.Scan(true)
    owned[777] = true
    ns.Overlay.Scan(); ns.Overlay.Scan()
    owned[777] = nil; ns.Overlay.Scan(); owned[777] = true; ns.Overlay.Scan()
    _G.print = oldprint
    assert(#out == 1, #out)
    assert(out[1]:find("#2"), out[1])
end

function T.test_login_does_not_snapshot_empty_bags()
    local owned = {}
    local ns = load({ owned = owned })
    local out, oldprint = {}, _G.print
    _G.print = function(s) out[#out + 1] = s end
    ns.Overlay.Install() -- PLAYER_LOGIN: bags still empty
    owned[777] = true -- bags fill in; first scan is the baseline, not a "tag den på" notice
    ns.Overlay.Scan()
    _G.print = oldprint
    assert(#out == 0, #out)
end

function T.test_no_setscript_on_blizzard_frames()
    local rec = {}
    _G.CharacterFrame = frame(rec)
    _G.GroupLootFrame1 = frame(rec)
    _G.hooksecurefunc = function() end
    local ns = load()
    ns.Overlay.Install()
    for _, k in ipairs(rec) do assert(k ~= "SetScript", "SetScript on Blizzard frame") end
    local hooks = 0
    for _, k in ipairs(rec) do if k == "HookScript" then hooks = hooks + 1 end end
    assert(hooks >= 2, hooks)
    _G.CharacterFrame, _G.GroupLootFrame1, _G.hooksecurefunc = nil, nil, nil
end

return T
