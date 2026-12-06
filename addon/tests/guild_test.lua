-- /tsim guild (Guild.lua): roster export shape, Forever identity, offline members shown for the read and the setting put back,
-- chunking under the server cap, and the string decoded by aggro.torpor.dk's own decoder (aggro-guild parseAddon, run with node).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local said, realprint = {}, print
_G.print = function(s, ...) if type(s) == "string" and s:find("^TorporSim") then said[#said + 1] = s else realprint(s, ...) end end
local function heard(sub) for _, s in ipairs(said) do if s:find(sub, 1, true) then return true end end return false end

local GUILD_API = { "IsInGuild", "GetGuildInfo", "GuildControlGetNumRanks", "GuildControlGetRankName", "GetNumGuildMembers",
    "GetGuildRosterInfo", "GetGuildRosterShowOffline", "SetGuildRosterShowOffline", "C_GuildInfo", "GuildRoster",
    "GetGuildRosterLastOnline", "C_Timer", "GetNormalizedRealmName" }
local AT = 1765000000

-- rows: {full name, rankIndex, level, CLASS, online, {y, m, d, h}}; offline rows are only readable while show-offline is on
local function setup(rows, opts)
    opts = opts or {}
    Mock.reset({ globals = { GetRealmName = function() return "EU PvP" end, GetCurrentRegion = function() return 3 end } })
    for k in pairs(said) do said[k] = nil end
    for _, k in ipairs(GUILD_API) do _G[k] = nil end
    local G = { show = opts.show or false, sets = {}, asked = 0, timers = {} }
    _G.time = function() return AT end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetNormalizedRealmName = function() return "EUPvP" end
    _G.IsInGuild = function() return not opts.noGuild end
    _G.GetGuildInfo = function() if not opts.noGuild then return "I Lost Aggro On My Wife", "Officer", 1 end end
    local RANKS = { "Guild Master", "Officer", "Veteran", "Member", "Initiate" }
    _G.GuildControlGetNumRanks = function() return opts.noRankApi and 0 or #RANKS end
    _G.GuildControlGetRankName = function(i) return RANKS[i] end
    _G.GetNumGuildMembers = function() return #rows, 1 end
    _G.GetGuildRosterInfo = function(i)
        local r = rows[i]
        if not r or (not r[5] and not G.show) then return nil end
        return r[1], RANKS[r[2] + 1], r[2], r[3], "Localized", "Zone", "", "", r[5], 0, r[4]
    end
    _G.GetGuildRosterLastOnline = function(i) local l = rows[i] and rows[i][6]; if l then return l[1], l[2], l[3], l[4] end end
    _G.GetGuildRosterShowOffline = function() return G.show end
    _G.SetGuildRosterShowOffline = function(v) G.show = v; G.sets[#G.sets + 1] = v end
    _G.C_GuildInfo = { GuildRoster = function() G.asked = G.asked + 1 end }
    _G.C_Timer = { After = function(_, fn) G.timers[#G.timers + 1] = fn end }
    G.ns = Mock.load("Json", "Export", "Import", "Guild")
    G.shown = nil
    G.ns.UI = { Show = function(s, title) G.shown, G.title = s, title end }
    return G
end
local function decode(G, s)
    local json = assert(G.ns.UnpackString(s or G.shown, { "TSIM-GUILD1" }))
    return G.ns.JsonDecode(json)
end

local ROWS = {
    { "Maltahl Furyvein-EU PvP", 0, 45, "SHAMAN", true },
    { "Bob", 3, 60, "WARRIOR", false, { 0, 1, 2, 3 } },
    { "Éowyn D'Arc-Lu", 1, 12, "PRIEST", false, { 0, 0, 0, 5 } },
    { Mock.SECRET, 2, 1, "MAGE", true }, -- secret name: left out, nothing raised
}

function T.test_export_shape_identity_and_offline_restored()
    local G = setup(ROWS)
    G.ns.Guild.Command("")
    assert(G.ns.Guild.Running() and G.asked == 1 and G.show == true, "roster requested with offline members shown")
    G.ns.Guild.OnEvent("GUILD_ROSTER_UPDATE")
    assert(not G.ns.Guild.Running() and G.show == false and #G.sets == 2, "show-offline put back")
    local d = decode(G)
    assert(d.v == 1 and d.exportedAt == AT and d.part == 1 and d.parts == 1)
    local g = d.guild
    assert(g.name == "I Lost Aggro On My Wife" and g.region == "eu" and g.realm == "pvp" and g.realmName == "EU PvP" and g.faction == "alliance",
        G.ns.Json.encode(g))
    assert(#d.ranks == 5 and d.ranks[1].index == 0 and d.ranks[1].name == "Guild Master" and d.ranks[5].index == 4)
    assert(#d.members == 3, #d.members)
    local m = d.members
    assert(m[1].name == "Maltahl" and m[1].surname == "Furyvein" and m[1].rank == 0 and m[1].class == "shaman" and m[1].level == 45
        and m[1].online == true and m[1].lastOnline == nil, "own-realm suffix stripped")
    assert(m[2].name == "Bob" and m[2].surname == nil and m[2].online == nil and m[2].lastOnline == AT - ((30 + 2) * 24 + 3) * 3600, "offline member")
    assert(m[3].name == "\195\137owyn" and m[3].surname == "D'Arc-Lu" and m[3].lastOnline == AT - 5 * 3600, "hyphenated surname kept")
    assert(G.title:find("part 1 of 1", 1, true))
end

function T.test_offline_already_shown_is_left_alone_and_timeout_reads()
    local G = setup(ROWS, { show = true, noRankApi = true })
    G.ns.Guild.Command("")
    assert(#G.sets == 0 and #G.timers == 1)
    G.timers[1]() -- no GUILD_ROSTER_UPDATE (server throttle): the client's roster is read after the timeout
    assert(#G.sets == 0 and G.show == true and not G.ns.Guild.Running())
    local d = decode(G)
    assert(#d.members == 3)
    -- no GuildControl API: rank names come from the members' own rows
    assert(#d.ranks == 3 and d.ranks[1].name == "Guild Master" and d.ranks[2].index == 1 and d.ranks[3].name == "Member", G.ns.Json.encode(d.ranks))
    G.ns.Guild.OnEvent("GUILD_ROSTER_UPDATE") -- a later event with nothing pending does nothing
    assert(#G.sets == 0)
end

function T.test_not_in_guild()
    local G = setup(ROWS, { noGuild = true })
    G.ns.Guild.Command("")
    assert(heard("not in a guild") and not G.ns.Guild.Running() and G.shown == nil and #G.sets == 0)
end

function T.test_big_roster_is_chunked_under_server_cap()
    local rows = {}
    for i = 1, 2500 do rows[i] = { "Member" .. string.rep(string.char(97 + i % 26), 10) .. " Surname" .. i, i % 5, 60, "ROGUE", false, { 1, 2, 3, 4 } } end
    local G = setup(rows)
    G.ns.Guild.Command("")
    G.ns.Guild.OnEvent("GUILD_ROSTER_UPDATE")
    local list = G.ns.Guild.last
    assert(#list == 3, #list) -- the server takes at most 1000 members per string
    local seen = 0
    for i, s in ipairs(list) do
        assert(#s < 256 * 1024, #s)
        local d = decode(G, s)
        assert(#d.members <= 1000 and d.part == i and d.parts == 3 and d.exportedAt == AT and #d.ranks == 5 and d.guild.realm == "pvp")
        seen = seen + #d.members
    end
    assert(seen == 2500)
    assert(G.ns.Guild.Command("2") == list[2] and G.title:find("part 2 of 3", 1, true), "/tsim guild 2 shows part 2")
end

---------------------------------------------------------------- the server's decoder
local server = os.getenv("AGGRO_GUILD") or (Mock.addon_dir .. "/../../../aggro-guild")
function T.test_server_decoder_reads_guild()
    local dec = server .. "/server/providers/addon.js"
    if not io.open(dec) then print("skip: no aggro-guild decoder at " .. dec) return end
    local G = setup(ROWS)
    G.ns.Guild.Command("")
    G.ns.Guild.OnEvent("GUILD_ROSTER_UPDATE")
    local dir = os.getenv("HOME") .. "/.cache/claude-tmp/addon-guild"
    os.execute('mkdir -p "' .. dir .. '"')
    local f = dir .. "/strings.txt"
    local h = io.open(f, "w"); h:write(G.shown, "\n"); h:close()
    local js = 'const { pathToFileURL } = await import("node:url"); const fs = await import("node:fs");' ..
        'const m = await import(pathToFileURL(process.argv[1]).href);' ..
        'for (const s of fs.readFileSync(process.argv[2], "utf8").split("\\n").filter(Boolean)) console.log("OUT=" + JSON.stringify(m.parseAddon(s)));'
    local p = io.popen("node --input-type=module -e '" .. js .. "' '" .. dec .. "' '" .. f .. "' 2>&1; echo EXIT=$?")
    local out = p:read("*a"); p:close(); os.remove(f)
    assert(out:find("EXIT=0", 1, true), out)
    assert(out:find('"kind":"guild","guild":{"name":"I Lost Aggro On My Wife","region":"eu","realm":"pvp","realmName":"EU PvP","faction":"alliance"},"exportedAt":'
        .. AT .. ',"part":1,"parts":1', 1, true), out)
    assert(out:find('{"index":0,"name":"Guild Master"}', 1, true), out)
    assert(out:find('{"name":"Maltahl","surname":"Furyvein","rank":0,"class":"shaman","level":45,"online":true}', 1, true), out)
    assert(out:find('{"name":"Éowyn","surname":"D\'Arc-Lu","rank":1,"class":"priest","level":12,"lastOnline":' .. (AT - 5 * 3600) .. '}', 1, true), out)
end

-- review r2: when the client cannot say whether offline members are shown (nil), they are turned on anyway: a roster without them
-- would make the server mark every offline member as left
function T.test_unknown_show_offline_is_turned_on()
    local G = setup(ROWS)
    _G.GetGuildRosterShowOffline = function() return nil end
    G.ns.Guild.Command("")
    assert(#G.sets == 1 and G.sets[1] == true and G.show == true)
    G.timers[1]()
    assert(#decode(G).members == 3, "offline members are in the export")
end

-- the mocked guild API and C_Timer go after every test: later test files (Wanted notices) use C_Timer
for k, f in pairs(T) do
    T[k] = function()
        local ok, err = pcall(f)
        for _, g in ipairs(GUILD_API) do _G[g] = nil end
        if not ok then error(err, 0) end
    end
end
return T
