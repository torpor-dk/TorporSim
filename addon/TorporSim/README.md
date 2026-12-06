# TorporSim

WoW Forever addon (GPL-3.0-or-later) for wowsim.torpor.dk and the guild site aggro.torpor.dk. `/tsim help` lists every command.

## Exports
Characters are sent as `name` (first name), `surname`, `realm` (realm type: `pve`, `pvp`, `rp-pve`, `rp-pvp`, `hardcore`),
`realmName` (the client's realm name) and `region`. `/tsim probe` shows what the client's name and realm APIs return.

Every string is `<PREFIX>:` + base64(JSON) + `.` + crc32 of the JSON (hex).

| Command | String | Paste on |
|---|---|---|
| `/tsim` | `TSIM-CHAR1` (character, gear, bags, talents, `professions`) | wowsim.torpor.dk Import, aggro.torpor.dk Import |
| `/tsim raid` | `TSIM-RAID1` (raid/party members in range) | aggro.torpor.dk Import (officers) |
| `/tsim ah` | `TSIM-AH1` (auction house prices) | aggro.torpor.dk AH scan |
| `/tsim guild` | `TSIM-GUILD1` (guild roster, offline members included) | aggro.torpor.dk Import (officers) |

### Auction house scan
Open the auction house and type `/tsim ah` (or click "TorporSim scan"). The client allows one full scan every 15 minutes;
the scan is read a little each frame and pauses in combat. Without an open auction house, `/tsim ah` shows the last scan.
A big scan is split into parts of under 256 KB; `/tsim ah 2` shows part 2. Booty Bay, Gadgetzan, Everlook and Steamwheedle Port
are the neutral auction house (`"faction": "neutral"`), kept apart from your faction's; `/tsim ah` shows the most recent scan.

`TSIM-AH1` JSON: `{ "v": 1, "at": <unix s>, "realm", "realmName", "region", "faction" (alliance|horde|neutral), "items": [{ "id", "min", "median", "qty" }] }`, copper per
unit; median weighted by quantity; items listed only for bids are left out.

### Professions
Open each profession window once (and again after learning recipes). TSIM-CHAR1 then holds
`professions: [{ "name", "skill", "recipes": [{ "spellId", "itemId" }] }]`.

### Guild roster
`/tsim guild` reads the guild roster (offline members included; the "show offline" setting is put back) and shows a `TSIM-GUILD1`
string. JSON: `{ "v": 1, "guild": { "name", "region", "realm", "realmName", "faction" }, "exportedAt", "part", "parts",
"ranks": [{ "index", "name" }], "members": [{ "name", "surname", "rank", "class", "level", "online" | "lastOnline" }] }`; rank index 0 is the
guild master. More than 1000 members come in parts: `/tsim guild 2` shows part 2.
