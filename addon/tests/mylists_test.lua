-- MyLists.lua: the guild site's Shopping and Plan-to-sell lists both ways. Last write wins per item by `updated` (a tie: the delete),
-- deletes travel as tombstones, a site item lands in Shop.lua's "Added by hand" lines and as a Transfer job of kind "sell", and what
-- changes in game goes into the export's personal block.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local NOW = 1800000000
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function load(t)
    Mock.reset()
    _G.CreateFrame = nil
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.UnitName = function() return "Bo" end
    _G.GetRealmName = function() return "Forever" end
    _G.time = function() return t or NOW end
    _G.print = function() end
    local ns = Mock.load("Json", "Import", "AH", "Market", "Shop", "Sell", "Transfer", "MyLists")
    return ns, ns.MyLists
end
local function manual(ns, id) for _, l in ipairs(ns.Shop.Lines()) do if l.id == id and l.src == "manual" then return l end end end
local function sellJob(ns, id) for _, j in ipairs(ns.Transfer.DB()) do if j.kind == "sell" and j.item == id then return j end end end
local function exported(ML, kind, id) for _, x in ipairs(ML.Export()[kind]) do if x.id == id then return x end end end
local snap = 0 -- every fetch a newer snapshot
local function site(shop, sell) snap = snap + 1; _G.TorporSimSync = { syncer = true, lists = _G.TorporSim.Json.encode({ now = NOW + snap, shop = shop or {}, sell = sell or {} }) } end

function T.test_merge_last_write_wins_tie_goes_to_delete_and_caps()
    local _, ML = load()
    local m = {}
    ML.Merge(m, "shop", { { id = 1, qty = 5, updated = NOW - 10 }, { id = 2, qty = 0, updated = NOW }, { id = 3, qty = 1, note = "a|cff", updated = NOW } })
    eq(m[1].q, 5); eq(m[2], nil, "qty 0 refused"); eq(m[3], nil, "a WoW escape in the note refused")
    ML.Merge(m, "shop", { { id = 1, qty = 9, updated = NOW - 20 } }); eq(m[1].q, 5, "older loses")
    ML.Merge(m, "shop", { { id = 1, qty = 9, updated = NOW - 5 } }); eq(m[1].q, 9, "newer wins")
    ML.Merge(m, "shop", { { id = 1, qty = 1, updated = NOW - 5, del = false } }); eq(m[1].q, 9, "a tie between two live ones: what is there stays")
    ML.Merge(m, "shop", { { id = 1, del = true, updated = NOW - 5 } }); eq(m[1].d, true, "a tie: the delete wins")
    ML.Merge(m, "shop", { { id = 1, qty = 3, updated = NOW - 5 } }); eq(m[1].d, true, "never a live one over a delete on a tie")
    local many = {}
    for i = 1, ML.MAX_LIVE + 3 do many[i] = { id = 100 + i, qty = 1, updated = NOW } end
    ML.Merge(m, "shop", many)
    local n = 0; for _, e in pairs(m) do if not e.d then n = n + 1 end end
    eq(n, ML.MAX_LIVE, "no more than MAX_LIVE live items")
end

function T.test_site_items_land_in_shop_and_sell_and_site_deletes_delete()
    local ns, ML = load()
    site({ { id = 2589, qty = 20, maxEach = 150, note = "bandages", source = "site", updated = NOW - 60 } }, { { id = 4306, qty = 7, updated = NOW - 60 } })
    assert(ML.Ingest())
    local l = manual(ns, 2589)
    assert(l, "a manual line"); eq(l.need, 20); eq(l.max, 150); eq(l.note, "bandages")
    local j = sellJob(ns, 4306)
    assert(j, "a sell job"); eq(j.qty, 7); eq(j.from, "Bo-Forever", "planned on this character"); eq(j.state, "open")
    eq(ML.Ingest(), false, "once a session")
    -- the site deletes both (newer tombstones): gone in game too
    ML.ingested = nil
    site({ { id = 2589, del = true, updated = NOW - 30 } }, { { id = 4306, del = true, updated = NOW - 30 } })
    ML.Ingest()
    eq(manual(ns, 2589), nil, "the shopping line went"); eq(sellJob(ns, 4306), nil, "the sell job went")
    -- and an old copy of the item from before the delete does not bring it back
    ML.ingested = nil
    site({ { id = 2589, qty = 20, updated = NOW - 60 } })
    ML.Ingest()
    eq(manual(ns, 2589), nil)
end

function T.test_game_edits_and_deletes_go_up_with_the_newest_time()
    local ns, ML = load()
    site({ { id = 2589, qty = 20, updated = NOW - 60 } }, { { id = 4306, qty = 7, updated = NOW - 60 } })
    ML.Ingest()
    -- in game: a new line by hand, the site's line edited, the plan dropped
    ns.Shop.AddItem(2592, 4, "manual")
    manual(ns, 2589).need = 30
    ns.Transfer.DropSell(ns.Transfer.DB(), "Bo-Forever", 4306)
    local a, b, c = exported(ML, "shop", 2592), exported(ML, "shop", 2589), exported(ML, "sell", 4306)
    eq(a.qty, 4); eq(a.updated, NOW, "added here: now")
    eq(b.qty, 30); eq(b.updated, NOW)
    eq(c.del, true, "removed here: a tombstone"); eq(c.updated, NOW)
    -- crafting-plan lines are not the site's list
    ns.Shop.AddItem(2589, 2, "craft")
    eq(#ML.Export().shop, 2)
    -- nothing changed: the times stay
    _G.time = function() return NOW + 100 end
    eq(exported(ML, "shop", 2592).updated, NOW, "unchanged: same time")
end

function T.test_newer_site_edit_wins_over_the_stale_game_copy()
    local ns, ML = load()
    site({ { id = 5, qty = 2, updated = NOW - 60 } })
    ML.Ingest()
    eq(manual(ns, 5).need, 2)
    ML.ingested = nil
    site({ { id = 5, qty = 9, maxEach = 77, updated = NOW - 10 } })
    ML.Ingest()
    eq(manual(ns, 5).need, 9); eq(manual(ns, 5).max, 77)
    eq(exported(ML, "shop", 5).updated, NOW - 10, "taken from the site: its own time")
end

function T.test_an_alt_takes_the_site_list_and_its_removal_is_a_delete()
    local ns, ML = load()
    site({ { id = 5, qty = 2, updated = NOW - 60 } })
    ML.Ingest()
    -- another character of the account (its own TorporSimCharDB): the item lands there too, and removing it there deletes it
    _G.TorporSimCharDB = {}
    _G.UnitName = function() return "Alt" end
    eq(manual(ns, 5), nil)
    ML.Sync()
    eq(manual(ns, 5).need, 2)
    ns.Shop.SyncApply("del", 5)
    eq(exported(ML, "shop", 5).del, true)
end

function T.test_full_list_is_not_read_as_a_delete()
    local ns, ML = load()
    for i = 1, ns.Shop.MAX_LINES do ns.Shop.Add(ns.Shop.Lines(), 1000 + i, 1, "craft") end
    site({ { id = 5, qty = 2, updated = NOW - 60 } })
    ML.Ingest()
    eq(manual(ns, 5), nil, "no room")
    eq(exported(ML, "shop", 5).qty, 2, "still on the list, not deleted")
    eq(exported(ML, "shop", 5).updated, NOW - 60)
end

function T.test_site_char_name_finds_the_alt_and_a_pruned_delete_stays_deleted()
    local ns, ML = load()
    _G.TorporSimDB.chars = { ["Brann-Forever"] = { name = "Brann" }, ["Bo-Forever"] = { name = "Bo" } }
    site({}, { { id = 7, qty = 3, char = "Brann Ironfist", updated = NOW - 60 } })
    ML.Ingest()
    eq(sellJob(ns, 7).from, "Brann-Forever", "planned on the named alt")
    eq(exported(ML, "sell", 7).updated, NOW - 60, "the key is not an edit")
    -- an alt that took the item, then the tombstone is pruned away: the alt deletes its copy, it does not come back
    site({ { id = 5, qty = 2, updated = NOW - 60 } })
    ML.ingested = nil; ML.Ingest()
    _G.TorporSimCharDB = {}
    _G.UnitName = function() return "Alt" end
    ML.Sync()
    eq(manual(ns, 5).need, 2)
    ML.DB().shop[5] = nil -- deleted elsewhere long ago, its tombstone pruned
    ML.Sync()
    eq(manual(ns, 5), nil, "gone on the alt too")
    eq(exported(ML, "shop", 5), nil, "and not sent up as new")
end

function T.test_view_clamps_to_the_sites_caps()
    local ns, ML = load()
    local l = ns.Shop.Add(ns.Shop.Lines(), 9, 50000, "manual")
    l.max, l.note = 2e11, string.rep("a", 79) .. "\240\159\152\128" -- 79 + an emoji (2 UTF-16 units): over 80
    local x = exported(ML, "shop", 9)
    eq(x.qty, 10000); eq(x.maxEach, 1e10); eq(#x.note, 79, "whole characters only")
    -- a note the server took (50 x ae: 100 bytes, 50 UTF-16 units) comes back unchanged, not as an edit
    site({ { id = 11, qty = 1, note = string.rep("\195\166", 50), updated = NOW - 60 } })
    ML.ingested = nil; ML.Ingest()
    eq(exported(ML, "shop", 11).updated, NOW - 60); eq(#exported(ML, "shop", 11).note, 100)
end

function T.test_lost_account_file_deletes_nothing()
    local ns, ML = load()
    site({ { id = 5, qty = 2, updated = NOW - 60 } })
    ML.Ingest()
    _G.TorporSimDB = {} -- the account's SavedVariables gone, the character's kept
    ML.Sync()
    eq(manual(ns, 5).need, 2, "the line stays")
    eq(exported(ML, "shop", 5).qty, 2, "and goes up again")
end

function T.test_two_alts_planning_one_item_keep_the_sites_qty()
    local ns, ML = load()
    local X = ns.Transfer
    X.PlanSell(X.DB(), { item = 7, qty = 2, from = "Bo-Forever" }); X.PlanSell(X.DB(), { item = 7, qty = 5, from = "Al-Forever" })
    ML.Sync()
    site({}, { { id = 7, qty = 10, updated = NOW + 10 } })
    ML.Ingest(); ML.Sync()
    eq(exported(ML, "sell", 7).qty, 10, "the site's qty stays")
end

function T.test_char_on_this_realm_first()
    local ns, ML = load()
    _G.TorporSimDB.chars = { ["John-Other"] = { name = "John" }, ["John-Forever"] = { name = "John" } }
    site({}, { { id = 7, qty = 1, char = "John Smith", updated = NOW - 60 } })
    ML.Ingest()
    eq(sellJob(ns, 7).from, "John-Forever")
end

function T.test_clear_all_in_game_sends_every_delete()
    local ns, ML = load()
    local items = {}
    for i = 1, 150 do items[i] = { id = 1000 + i, qty = 1, updated = NOW - 60 } end
    site(items)
    ML.Ingest()
    ns.Shop.ClearAll()
    local n = 0
    for _, x in ipairs(ML.Export().shop) do if x.del then n = n + 1 end end
    eq(n, 150, "every delete goes up")
end

function T.test_readd_after_a_pruned_delete_goes_up()
    local ns, ML = load()
    site({ { id = 5, qty = 2, updated = NOW - 60 } })
    ML.Ingest()
    ns.Shop.SyncApply("del", 5); ML.Sync() -- removed here: a tombstone
    ML.DB().shop[5] = nil -- pruned
    ns.Shop.AddItem(5, 3, "manual")
    eq(exported(ML, "shop", 5).qty, 3, "a re-add is new, not deleted again")
end

function T.test_stale_snapshot_not_taken_again_and_clock_skew()
    local ns, ML = load()
    _G.TorporSimSync = { ts = NOW - 60, lists = _G.TorporSim.Json.encode({ now = NOW, pc = NOW - 3600, shop = { { id = 5, qty = 2, updated = NOW - 60 } }, sell = {} }) }
    ML.Ingest()
    eq(ML.DB().skew, 3600, "the PC is an hour behind the server")
    ns.Shop.SyncApply("del", 5)
    eq(exported(ML, "shop", 5).updated, NOW + 3600, "stamped in server time")
    -- the same old snapshot again (TorporSync stopped): not merged, the delete stays
    ML.ingested = nil; ML.Ingest()
    eq(manual(ns, 5), nil)
end

function T.test_lost_character_file_deletes_nothing()
    local ns, ML = load()
    site({ { id = 5, qty = 2, updated = NOW - 60 } })
    ML.Ingest()
    _G.TorporSimCharDB = {} -- the character file gone, the account file kept
    ML.Sync()
    eq(manual(ns, 5).need, 2, "the site's item comes back")
    eq(exported(ML, "shop", 5).del, nil, "not read as removed")
end

function T.test_delete_tie_with_the_taken_item_is_applied()
    local ns, ML = load()
    site({ { id = 5, qty = 2, updated = NOW - 60 } })
    ML.Ingest()
    site({ { id = 5, del = true, updated = NOW - 60 } })
    ML.ingested = nil; ML.Ingest()
    eq(manual(ns, 5), nil, "the tie delete reaches the line")
    eq(exported(ML, "shop", 5).del, true)
end

function T.test_tombstones_pruned()
    local _, ML = load()
    local m = { [1] = { d = true, u = NOW - 61 * 86400 }, [2] = { d = true, u = NOW - 86400 }, [3] = { q = 1, u = NOW - 90 * 86400 } }
    ML.Prune(m, NOW)
    eq(m[1], nil); assert(m[2] and m[3], "recent tombstone and live items stay")
end

function T.test_personal_export_carries_the_lists()
    Mock.reset()
    _G.CreateFrame = nil
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.UnitName = function() return "Bo" end
    _G.GetRealmName = function() return "Forever" end
    _G.time = function() return NOW end
    _G.print = function() end
    local ns = Mock.load("Json", "Import", "AH", "Market", "Shop", "Sell", "Transfer", "MyLists", "Chars", "Personal")
    ns.Shop.AddItem(2592, 4, "manual")
    local p = ns.Personal.Export()
    eq(p.lists.shop[1].id, 2592); eq(p.lists.shop[1].qty, 4)
    assert(ns.Json.encode(p):find('"lists":{"sell":[],"shop":[{', 1, true), ns.Json.encode(p.lists))
end

return T
