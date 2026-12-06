# TorporSim

WoW Forever addon (GPL-3.0-or-later) for wowsim.torpor.dk and the guild site aggro.torpor.dk. `/tsim help` lists every command.

## Exports
Characters are sent as `name` (first name), `surname`, `realm` (realm type: `pve`, `pvp`, `rp-pve`, `rp-pvp`, `hardcore`),
`realmName` (the client's realm name) and `region`. `/tsim probe` shows what the client's name and realm APIs return.

Every string is `<PREFIX>:` + base64(JSON) + `.` + crc32 of the JSON (hex).

| Command | String | Paste on |
|---|---|---|
| `/tsim` | `TSIM-CHAR1` (character, gear, bags, talents, `professions`, `attune`) | wowsim.torpor.dk Import, aggro.torpor.dk Import |
| `/tsim raid` | `TSIM-RAID1` (raid/party members in range) | aggro.torpor.dk Import (officers) |
| `/tsim ah` | `TSIM-AH1` (auction house prices) | aggro.torpor.dk AH scan |
| `/tsim guild` | `TSIM-GUILD1` (guild roster, offline members included) | aggro.torpor.dk Import (officers) |
| `/tsim war` | `TSIM-WAR1` (Warlords Forever PvP lists) | aggro.torpor.dk PvP tab, Import (officers) |
| `/tsim all` (`/tsim officer`) | `TSIM-ALL1` (everything above for aggro.torpor.dk: all characters, guild, war, AH, runs) | aggro.torpor.dk Import (guild/war parts: officers) |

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

### Attunements
`/tsim attune` (tab "Attunements") lists Onyxia, Molten Core, UBRS, Blackwing Lair, Scholomance, Stratholme, Dire Maul and
Naxxramas with your step and the next quest. TSIM-CHAR1 holds `attune: { "<chain>": { "done", "step", "of", "next"? } }`; chain ids
`onyxia`, `mc`, `ubrs`, `bwl`, `scholo`, `strat`, `dm`, `naxx`. `step` = steps done of `of` (your faction's chain; a key-only chain
has 1); `next` = the quest id of the first step not done. Done = the last quest done or the key item carried (bank and keyring
included). No `attune` when the client cannot tell completed quests. Zul'Gurub and Ahn'Qiraj have no attunement quests.

### Guild roster
`/tsim guild` reads the guild roster (offline members included; the "show offline" setting is put back) and shows a `TSIM-GUILD1`
string. JSON: `{ "v": 1, "guild": { "name", "region", "realm", "realmName", "faction" }, "exportedAt", "part", "parts",
"ranks": [{ "index", "name" }], "members": [{ "name", "surname", "rank", "class", "level", "online" | "lastOnline" }] }`; rank index 0 is the
guild master. More than 1000 members come in parts: `/tsim guild 2` shows part 2.

### Warlords Forever PvP lists
With the Warlords Forever addon loaded, `/tsim war` shows a `TSIM-WAR1` string of your guild's book: bounties and claims, Kill On Sight,
blacklist, members' kill counts, the title ladder and the war effort. JSON: `{ "v": 1, "guild": { ... as above }, "exportedAt", "part",
"parts", "entries": [{ "c", "k", "e" }] }`, `c` a book collection (or `seen` for a Kill On Sight sighting), `k` its id, `e` the entry's
plain fields. Warlords Forever's data is only read. A big book comes in parts: `/tsim war 2` shows part 2.

### Guild orders: Pay COD
On aggro.torpor.dk → Orders the order's owner copies a `TSIM-ORDER1` string (`{ "v": 1, "orderId", "recipient", "lines":
[{ "itemId", "qty", "maxCopperEach" }], "claims": [{ "from", "itemId", "qty", "copperEach" }] }`). `/tsim order` pastes one or more
(kept per character; the Orders tab shows lines, what is left, paid and who claimed what; right-click an order to forget it).
At the mailbox a small list beside the mail window shows every COD mail: when the sender has a claim on each attached item, the
items are on the order and not more than is left, and the COD is at most count × `maxCopperEach`, it gets a "Pay COD" button,
else the reason ("over cap", "not in order", "more than ordered", "order is for"). The button opens the mail and the game's own
COD popup: you confirm there. Nothing is paid without that popup, nothing in combat. The payment counts on the order line once
the mail has no COD left.

## In game
- **Quest rewards:** the best choice gets a green border and a tooltip line: "best for you (+x%)" for an upgrade by your plan
  and class, else "best vendor value". You still pick the reward yourself. Turn it off with "Mark best quest reward".
- **Re-export nudge:** one grey chat line per session, never in combat, when your last `/tsim` export is over 7 days old or
  you dinged or changed gear since. Turn it off with "Old export reminder".
- **End-of-run card:** after the last boss or when you leave the instance alive, the dungeon tracker shows clear time,
  bosses, upgrade drops (and who got them) and what you still miss there. "Recap to chat" fills the chat box; press Enter to
  send it. `/tsim run` shows the last card, `/tsim run 2` the one before (10 kept per character).
