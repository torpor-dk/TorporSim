-- TorporSim: ids only (no art) for the journal cards and boss portraits. The game draws its own files at runtime.
-- LOADSCREEN: instance / battleground name key (lower case, no leading "the ") -> the client's loading screen file id, from the game's own
-- Map.LoadingScreenID -> LoadingScreens table (wago.tools DB2 CSV, product wowf, build 1.60.1.71309; Blizzard game data). A table
-- value { id, 1 } marks a wide (16:9) screen, a plain id a 4:3 one (the card crops the middle band).
-- RAID_SIZE: Map.MaxPlayers of the raids (same source). BOSS_DISPLAY: boss name (lower case) -> creature display id for the portrait,
-- from CMaNGOS classic-db creature_template.ModelId1 (GPL-3.0; classic values, Forever's own bosses are not in it).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.JournalArt = {
  LOADSCREEN = {
    ["ahn'qiraj temple"] = 131819,
    ["alcaz prison"] = { 7963734, 1 },
    ["alterac valley"] = 131861,
    ["arathi basin"] = 131820,
    ["battle for gilneas"] = 427941,
    ["blackfathom deeps"] = 131823,
    ["blackmaw hold"] = { 7963784, 1 },
    ["blackrock depths"] = 131824,
    ["blackrock spire"] = 131825,
    ["blackwing lair"] = 131827,
    ["city of dalaran"] = { 7963775, 1 },
    ["darkspear islands"] = { 8423398, 1 },
    ["deadmines"] = 131833,
    ["demon fall canyon"] = 6213069,
    ["dire maul"] = 131835,
    ["excavation site: wetlands"] = { 7963777, 1 },
    ["gnomeregan"] = 131841,
    ["karazhan crypts"] = 6514589,
    ["krol'dok stronghold"] = { 7963780, 1 },
    ["maraudon"] = 131850,
    ["molten core"] = 131851,
    ["naxxramas"] = 131854,
    ["nightmare grove"] = 6730949,
    ["onyxia's lair"] = 131863,
    ["ragefire chasm"] = 131862,
    ["razorfen downs"] = 131864,
    ["razorfen kraul"] = 131865,
    ["ruins of ahn'qiraj"] = 131818,
    ["ruins of lordaeron"] = { 7963782, 1 },
    ["scarlet enclave"] = 6422642,
    ["scarlet monastery"] = 131852,
    ["scholomance"] = 131868,
    ["shadowfang keep"] = 131869,
    ["storm cliffs"] = 6213070,
    ["stormwind stockade"] = 131870,
    ["stratholme"] = 131871,
    ["sunken temple"] = 131872,
    ["crystal vale"] = 6650900,
    ["drowned city"] = { 7963741, 1 },
    ["hall of thanes"] = { 7963781, 1 },
    ["shaper's terrace"] = { 7963783, 1 },
    ["tainted scar"] = 6213071,
    ["uldaman"] = 131876,
    ["wailing caverns"] = 131882,
    ["warsong gulch"] = 131883,
    ["zul'farrak"] = 131885,
    ["zul'gurub"] = 131886,
    -- our data's names for the same places
    ["stockade"] = 131870, ["ahn'qiraj"] = 131819, ["upper blackrock spire"] = 131825, ["lower blackrock spire"] = 131825,
    ["temple of atal'hakkar"] = 131872,
    -- continents (zone cards without map art; the Honor card)
    ["eastern kingdoms"] = { 7963776, 1 }, ["kalimdor"] = { 7963779, 1 }, ["honor"] = 131831,
  },
  -- pictures another installed addon ships, used by path only when that addon is loaded (Journal.J.Art); never copied here
  OTHER_ADDON = {
    ["barrow deeps"] = { addon = "ForeverDungeonJournal", file = "Media\\BarrowDeepsHome" },
    ["hyjal summit"] = { addon = "ForeverDungeonJournal", file = "Media\\HyjalSummitHome" },
  },
  RAID_SIZE = { ["onyxia's lair"] = 40, ["zul'gurub"] = 20, ["molten core"] = 40, ["blackwing lair"] = 40, ["ruins of ahn'qiraj"] = 20,
    ["ahn'qiraj temple"] = 40, ["ahn'qiraj"] = 40, ["naxxramas"] = 40, ["tainted scar"] = 40, ["storm cliffs"] = 40 },
  BOSS_DISPLAY = { ["agathelos the raging"] = 2450, ["aggem thorncurse"] = 6097, ["aku'mai"] = 2837, ["alzzin the wildshaper"] = 14416, ["ambassador flamelash"] = 8329, ["amnennar the coldbringer"] = 7971, ["ancient stone keeper"] = 10798, ["anger'rel"] = 8686, ["antu'sul"] = 7353, ["anub'rekhan"] = 15931, ["anub'shiah"] = 3004, ["arcanist doan"] = 5266, ["archaedas"] = 5988, ["archivist galford"] = 10544, ["archmage arugal"] = 2353, ["arugal's voidwalker"] = 1131, ["atal'alarion"] = 7873, ["avatar of hakkar"] = 8053, ["azshir the sleepless"] = 5534, ["bael'gar"] = 12162, ["baelog"] = 5710, ["balnazzar"] = 10691, ["bannok grimaxe"] = 9668, ["baron rivendare"] = 10729, ["baron silverlaine"] = 3222, ["baroness anastari"] = 10698, ["battleguard sartura"] = 15583, ["bazil thredd"] = 1621, ["bazzalan"] = 2007, ["black guard swordsmith"] = 775, ["blind hunter"] = 4735, ["bloodmage thalnos"] = 11396, ["bruegal ironknuckle"] = 2142, ["burning felguard"] = 5047, ["c'thun"] = 15787, ["cannon master willey"] = 10674, ["captain greenskin"] = 7113, ["captain kromcrush"] = 11564, ["celebras the cursed"] = 12350, ["charlga razorflank"] = 4642, ["chief ukorz sandscalp"] = 6439, ["cho'rush the observer"] = 11537, ["commander springvale"] = 3223, ["cookie"] = 1305, ["crimson hammersmith"] = 10637, ["crowd pummeler 9-60"] = 6774, ["crystal fang"] = 9755, ["dark iron ambassador"] = 6669, ["darkmaster gandling"] = 11070, ["death knight darkreaver"] = 14591, ["death speaker jargba"] = 4644, ["deathsworn captain"] = 3224, ["deviate faerie dragon"] = 1267, ["dextren ward"] = 2149, ["doctor theolen krastinov"] = 10901, ["doom'rel"] = 8687, ["dreamscythe"] = 7553, ["earthcaller halmgar"] = 6102, ["ebonroc"] = 6377, ["edwin vancleef"] = 2029, ["electrocutioner 6000"] = 6915, ["emperor dagran thaurissan"] = 8807, ["eviscerator"] = 523, ["fallen champion"] = 5230, ["fankriss the unyielding"] = 15743, ["fenrus the devourer"] = 2352, ["fineous darkvire"] = 8704, ["firemaw"] = 6377, ["flamegor"] = 6377, ["gahz'rilla"] = 7271, ["galgann firehammer"] = 6059, ["gasher"] = 6698, ["gehennas"] = 13030, ["gelihast"] = 1773, ["general angerforge"] = 8756, ["general drakkisath"] = 10115, ["ghamoo-ra"] = 5027, ["ghok bashguud"] = 11809, ["gilnid"] = 7124, ["gizrul the slavener"] = 9564, ["glutton"] = 7864, ["golem lord argelmach"] = 8759, ["goraluk anvilcrack"] = 10222, ["gorosh the dervish"] = 8760, ["gothik the harvester"] = 16279, ["grand widow faerlina"] = 15940, ["grimlok"] = 11165, ["grizzle"] = 7873, ["grobbulus"] = 16035, ["grubbis"] = 6533, ["guard fengus"] = 11561, ["guard mol'dar"] = 11561, ["guard slip'kik"] = 11561, ["gyth"] = 9806, ["halycon"] = 9567, ["hamhock"] = 3250, ["hazzas"] = 9584, ["hearthsinger forresten"] = 10482, ["hedrum the creeper"] = 8271, ["heigan the unclean"] = 16309, ["herod"] = 2041, ["high inquisitor fairbanks"] = 2605, ["high inquisitor whitemane"] = 2043, ["high interrogator gerstahn"] = 8761, ["highlord omokk"] = 11565, ["houndmaster grebmar"] = 9212, ["houndmaster loksey"] = 2040, ["hukku"] = 6702, ["hurley blackbreath"] = 8658, ["hydromancer velratha"] = 6685, ["hydrospawn"] = 5489, ["illyanna ravenoak"] = 11270, ["immol'thar"] = 14173, ["instructor malicia"] = 11069, ["interrogator vishas"] = 2044, ["ironaya"] = 6089, ["ironspine"] = 5231, ["isalien"] = 16000, ["jammal'an the prophet"] = 6708, ["jandice barov"] = 11073, ["jed runewatcher"] = 9686, ["jergosh the invoker"] = 11429, ["kam deepfury"] = 825, ["kel'thuzad"] = 15945, ["king gordok"] = 11583, ["kirtonos the herald"] = 7534, ["kormok"] = 16020, ["kresh"] = 5126, ["lady anacondra"] = 4313, ["lady illucia barov"] = 11835, ["lady sarevess"] = 4979, ["landslide"] = 12293, ["lethtendris"] = 14378, ["loatheb"] = 16110, ["lord alexei barov"] = 11072, ["lord cobrahn"] = 4213, ["lord hel'nurath"] = 14556, ["lord incendius"] = 1204, ["lord pythas"] = 4214, ["lord roccor"] = 5781, ["lord serpentis"] = 4215, ["lord valthalak"] = 14308, ["lord vyletongue"] = 12334, ["lorekeeper polkelt"] = 11492, ["lorgus jett"] = 12822, ["loro"] = 6700, ["lucifron"] = 13031, ["maexxna"] = 15928, ["magister kalendris"] = 14384, ["magistrate barthilas"] = 10433, ["magmadar"] = 10193, ["magmus"] = 12162, ["maleki the pallid"] = 10546, ["malor the zealous"] = 10458, ["marduk blackpool"] = 10248, ["mekgineer thermaplugg"] = 6980, ["meshlok the harvester"] = 9014, ["mijan"] = 6707, ["miner johnson"] = 556, ["mor grayhoof"] = 15997, ["mordresh fire eye"] = 8055, ["morphaz"] = 7975, ["mother smolderweb"] = 9929, ["mr. smite"] = 2026, ["mutanus the devourer"] = 4088, ["nefarian"] = 11380, ["nekrum gutchewer"] = 6690, ["nerub'enkan"] = 9793, ["noth the plaguebringer"] = 16590, ["noxxion"] = 11172, ["obsidian sentinel"] = 5285, ["odo the blindwatcher"] = 522, ["oggleflint"] = 11611, ["ogom the wretched"] = 6709, ["ok'thor the breaker"] = 11538, ["olaf"] = 5709, ["old serra'kis"] = 1816, ["onyxia"] = 8570, ["ouro"] = 15509, ["overlord ramtusk"] = 4652, ["overlord wyrmthalak"] = 8711, ["panzor the invincible"] = 8270, ["phalanx"] = 8177, ["plaguemaw the rotting"] = 6124, ["plugger spazzring"] = 8652, ["postmaster malown"] = 10669, ["prince tortheldrin"] = 11256, ["princess huhuran"] = 15739, ["princess moira bronzebeard"] = 8705, ["princess theradras"] = 12292, ["pusillin"] = 7552, ["pyroguard emberseer"] = 2172, ["pyromancer loregrain"] = 8762, ["quartermaster zigris"] = 9738, ["ragglesnout"] = 11382, ["ragnaros"] = 11121, ["ramstein the gorger"] = 12818, ["ras frostwhisper"] = 7919, ["rattlegore"] = 12073, ["razorclaw the butcher"] = 524, ["razorlash"] = 12389, ["rethilgore"] = 524, ["revelosh"] = 5945, ["rhahk'zor"] = 14403, ["ribbly screwspigot"] = 8667, ["roogug"] = 6110, ["rotgrip"] = 13589, ["ruuzlu"] = 6687, ["sandarr dunereaver"] = 9291, ["sapphiron"] = 16033, ["scarlet commander mograine"] = 2042, ["sergeant bly"] = 6433, ["shade of eranikus"] = 7806, ["shadow hunter vosh'gajin"] = 9732, ["shadowpriest sezz'ziz"] = 6441, ["shazzrah"] = 13032, ["skul"] = 2606, ["skum"] = 4203, ["sneed"] = 7125, ["sneed's shredder"] = 1269, ["solakar flamewreath"] = 9581, ["spawn of hakkar"] = 4065, ["spirestone battle lord"] = 11576, ["spirestone butcher"] = 11574, ["spirestone lord magus"] = 11578, ["stomper kreeg"] = 11545, ["stone keeper"] = 10805, ["stonespine"] = 7856, ["sulfuron harbinger"] = 13030, ["taragaman the hungerer"] = 7970, ["targorr the dread"] = 517, ["tendris warpwood"] = 14383, ["the beast"] = 10193, ["the prophet skeram"] = 15345, ["the ravenian"] = 10433, ["the unforgiven"] = 10771, ["theka the martyr"] = 6696, ["theldren"] = 15981, ["timmy the cruel"] = 571, ["tinkerer gizlock"] = 7125, ["tsu'zee"] = 11250, ["tuten'kash"] = 7845, ["twilight lord kelris"] = 4939, ["urok doomhowl"] = 11583, ["vectus"] = 2606, ["verdan the everliving"] = 4256, ["verek"] = 9019, ["viscidus"] = 15686, ["viscous fallout"] = 5497, ["war master voone"] = 9733, ["warchief rend blackhand"] = 9778, ["warder stilgiss"] = 9089, ["weaver"] = 6375, ["witch doctor zum'rah"] = 6434, ["wolf master nandos"] = 11179, ["zerillis"] = 9293, ["zevrim thornhoof"] = 11335, ["zolo"] = 6699, ["zul'lor"] = 6701 },
}
return ns.JournalArt
