# TorporSim strings: TSIM-CHAR1, TSIM-RAID1, TSIM-ALL1, TSIM-PLAN1

Status: 2026-12-05. Every string between the addon (`addon/TorporSim`) and wowsim.torpor.dk has the same shape:

```
<PREFIX> ":" base64(UTF-8 JSON) "." crc32hex
```

Decoder rules (the addon's `ns.UnpackString` and the site's `decodeAddon` in `site/plan-export.js` agree):

- base64: standard alphabet only (`A-Z a-z 0-9 + /`), `=` padding. No `-`/`_` (URL-safe base64 is rejected), no whitespace
  inside the string; whitespace before and after the whole string is trimmed.
- crc32hex: exactly 8 hex digits, CRC-32 (poly 0xEDB88320, as zlib).
  - `TSIM-CHAR1` / `TSIM-RAID1` (written by the addon): CRC **of the JSON text** (its UTF-8 bytes).
  - `TSIM-PLAN1` (written by the site): CRC of the base64 text.
  - Both decoders accept either CRC, so older strings keep working.
- JSON keys are written sorted. An empty list is `[]`. Absent values are left out (no `null`).
- On a checksum mismatch the addon says "Checksum mismatch: the string is damaged, copy it again".

| Prefix | Direction | Made by | Read by |
|---|---|---|---|
| `TSIM-CHAR1` | game -> site | `/tsim` (Import/Export tab, "Export") | site importer: Import -> Addon |
| `TSIM-RAID1` | game -> site | `/tsim raid` | site Guild tab (later) |
| `TSIM-ALL1` | game -> aggro.torpor.dk | `/tsim all` (alias `/tsim officer`) | aggro-guild `POST /api/import` |
| `TSIM-PLAN1` | site -> game | site planner (`site/plan-export.js`) | `/tsim import` |

The old plan prefix `TSIM1:` is the same as `TSIM-PLAN1:` and is still accepted by the addon.

Lua: `ns.PackString(prefix, json)`, `ns.UnpackString(s, {prefixes}) -> json | nil, err` (Import.lua).

## TSIM-CHAR1: one character

The JSON is the addon export (`ns.BuildExport`, Export.lua), unchanged except that `bags` is now always present.

```js
{
  exporter: "TorporSim", interface: 16001, locale: "enUS",
  name, realm, race,            // race token, "Scourge" written as "Undead"
  class: "shaman",              // lower-case class token
  level: 24,
  talents: "0530031-0530-05",   // all classes: one digit per talent, rows then columns, trees joined by "-", trailing zeros trimmed
  gear: { items: [{ id, enchant?, random_suffix? }] },   // paper-doll order, empty slots skipped
  bags: [{ id, enchant?, random_suffix?, count, loc }],  // always present
  sheet: { str, agi, int, spi, ap, sp, meleeHit, spellHit, meleeCrit, spellCrit, mana, mh: { min, max, speed },
           rap?, ranged?: { min, max, speed }, rangedCrit?, healing?,
           spellDamage?: { holy, fire, nature, frost, shadow, arcane }, mp5? },
  activeAuras: [spellId], weaponEnchant?: { hasMainHandEnchant, mainHandEnchantID? },
  torpor: { manaLog: [...], furyvein?: {...} }
}
```

`sheet` (what the character sheet shows, buffs and talents included):
- `sp`: the larger of fire and nature spell damage (kept for older site code); `spellDamage`: every school
  (`GetSpellBonusDamage(2..7)`), for warlocks, priests and mages of one school.
- `rap`: ranged attack power (`UnitRangedAttackPower` base + buffs); `ranged`: ranged weapon damage and speed
  (`UnitRangedDamage`); `rangedCrit`: `GetRangedCritChance`.
- `healing`: bonus healing (`GetSpellBonusHealing`).
- `mp5`: mana per 5 s from the worn gear (`GetItemStats`), else the client's in-combat regen x 5 (`GetManaRegen`).
- A field is left out when the client lacks its API.

`bags`:
- `loc`: `"bag"` (backpack and bags 1-4, read at export time), `"bank"` (the bank cache, see below) or `"link"` (an item link given to `/tsim <itemlink>`).
- Only equippable items (`IsEquippableItem`). Items the item table knows and the class can never wear (wrong armor or weapon type, class-locked) are left out; unknown items are kept.
- Deduplicated per `id + enchant + random_suffix + loc`; `count` is how many of them there are.
- `random_suffix` is the 7th field of the item link (negative for most suffix items), the same field as in `gear.items`.

**Bank cache.** While the bank is open the addon scans bank slot -1 and bank bags 5-10 and saves them in SavedVariables:
`TorporSimDB.bank["Name-Realm"] = { at = time(), items = [{ id, enchant?, random_suffix?, count, loc = "bank" }] }`.
`at` is Unix seconds of the last scan. The export always adds the cached bank items of the logged-in character.

## TSIM-RAID1: a raid or party

```js
{
  v: 1,
  at: 1764950000,               // Unix seconds of the export
  by: "Name-Realm",             // who exported
  members: [{
    name, realm,                // realm: the member's realm, or yours when the client gives none (same realm)
    class: "mage", level: 27,
    race: "Dwarf",              // race token, "Undead" for Scourge
    talents: "...",             // same format as TSIM-CHAR1; "" when the client gave no inspect talents
    items: [{ id, enchant?, suffix?, slot }],   // slot = WoW inventory slot id (1 head ... 18 ranged)
    bags?: [{ id, enchant?, suffix?, count, loc }]  // only on your own entry (members[0])
  }]
}
```

- `members[0]` is always the exporting player (read directly, no inspect).
- `suffix` here is the same number as `random_suffix` in TSIM-CHAR1.
- How it is made: `/tsim raid` lists `raid1..N` (or `party1..N`). Offline members and members out of inspect range
  (`CheckInteractDistance(unit, 1)`, about 28 yards, plus `CanInspect`) are skipped and named in chat. The others are
  inspected one at a time: `NotifyInspect`, wait for `INSPECT_READY` with that member's GUID (4 s timeout, then skipped),
  read gear and talents (`GetTalentInfo(tab, i, true)`), `ClearInspectPlayer`, wait 1.5 s, next. Chat shows
  "TorporSim raid: 3/12 Name" per member and a summary at the end; the string opens in the copy box.

## TSIM-ALL1: everything at once (aggro.torpor.dk)

`/tsim all` (alias `/tsim officer`, addon `All.lua`) reads the guild roster fresh (as `/tsim guild`), then packs everything the addon knows:

```js
{ v: 1, exportedAt, part, parts, sections: [{ kind, data }] }  // sections in this order:
// "char"      TSIM-CHAR1 JSON: this character (fresh, counts as an export), then every other character from its last logout or export
// "chars"     { v: 1, chars: [{ key, name, realm, class, level, spec, ilvl, seen, export }] }   the Characters tab
// "raid"      TSIM-RAID1 JSON of the last /tsim raid this session
// "guild"     TSIM-GUILD1 JSON, one section per roster part
// "war"       TSIM-WAR1 JSON of the whole Warlords Forever guild book (raid warnings and every other collection too), per part
// "ah"        TSIM-AH1 JSON of every saved auction house (all realms, factions and neutral), per part, each followed by
// "ahHistory" { faction, realmName, region, hist: { "<item id>": [[at, min, median]] } }   its 14-day history, in chunks
// "tracker"   { v: 1, chars: [{ char, runs (end-of-run cards), run (last run: zone, t0, kills: [{ npc, at }], loot feed) }] }
```

Other characters' `TorporSimCharDB` is not loaded in game, so each character's export, run cards and last run are copied to
`TorporSimDB.chars[key]` (`charJson`, `runs`, `run`) at logout and at each export: an alt is included from its next logout. The copy box
says how many characters are missing. A section never spans parts; parts fill up to 190 000 JSON bytes (under the server's 256 KB):
`/tsim all 2` shows part 2. The server imports `char`, `raid`, `guild`, `war` and `ah` with each string's own role checks (guild and war:
officers only) and reports the rest as skipped.

## TSIM-PLAN1: plan from the site

Payload of `site/plan-export.js` `encode()` (`v: 1, meta, set, top, drops, runs, pawn, names`). The addon reads
`pawn` (a Pawn v1 string) as its stat weights for the Gear Planner and tooltips when its `Class=` matches the player's class.

Optional fields the addon reads when present (the site may add them; older strings without them still import):

```js
talents?: "0530031-0530303-05",            // the site's "Recommended talents" for this spec (same format as TSIM-CHAR1)
bis?: [{ n: "Phase 1", s: { "1": 12345, ... } },   // named BiS lists beside `set`: phases, "Pre-BiS"; slot keys as `set`
       { n: "Pre-BiS", s: { ... } }]       // at most 8 lists
```

The addon keeps the latest plan of every spec (`TorporSimDB.plans[class .. ":" .. meta.spec]`, class from the Pawn string's `Class=` else the importing character's; at most 12; old spec-only keys are migrated on load) for the BiS tab; `set` shows
there as "Sim BiS".

## Leveling item table (addon/TorporSim/Data.lua)

Generated by `node tools/addon-data.mjs` from `site/data/items.json` + `site/data/sources.json` and OneForAll's
`Data/QuestRewards.lua` + `Data/Dungeons/*.lua` (read from the installed addon, or `$OFA_DIR`). Regenerate after those change.
One string per item (uncommon quality and better, with a slot and at least one stat):

```
id;slot;lvl;kind;classes;stats;source;set
e.g. 3392;head;26;leather;;sta=9,spi=8,armor=77;;   (empty source: the data has none; empty set: no item set)
```

- `slot`: items.json slot (`head`, `finger`, `oneHand`, `twoHand`, `offHand`, `ranged`, ...).
- `lvl`: required level; when the data has 0 or 1 (no requirement: many quest rewards; Forever custom items all say 1) it is the
  min level of the quest that rewards it (OneForAll, lowest of its quests), else `~` + `ilvl - 5`, an estimate (e.g. `~19`;
  the addon shows "level ~19").
- `kind`: armor type (`cloth|leather|mail|plate`) or weapon type (`sword`, `shield`, `offhand`, `bow`, `totem`, ...).
- `classes`: comma list when the item is class-locked, else empty.
- `stats`: `key=value`; hit and crit in % (rating / 10, rating / 14), `sp` spell damage, `healing`, `dps` weapon dps, school damage as `fire`, `frost`, ...
- `source`: display text: `Zone – Boss`, `Quest: name (lvl N)` (N: the quest's level, OneForAll), `Vendor: npc (zone)`, `Crafted: profession`, `Reputation: faction (level)`, `PvP`, with ` (+N more)` when there are more sources.
- `set`: wowsims item set id, a key of `ns.ItemSets` (`[id] = "name;item ids"`); empty when the item is in no set.

`ns.Instances[zoneId] = { name, { { npcId, bossName, { itemIds } }, ... } }` lists the bosses of every dungeon and raid for
the tracker: OneForAll's bosses of that dungeon (its wings in level order) in encounter order, with its names and npc ids and
its loot added to ours, then the npcs of the zone with 2+ kept drops that no other npc drops (or in a raid zone) it lacks,
sorted by the average item level of their drops. Its rare and optional bosses only when our data has them too.

Licence: the addon is GPL-3.0-or-later (`addon/TorporSim/LICENSE`, `NOTICE`). Data.lua holds wowsims-derived (MIT) fields and
data derived from OneForAll by Smoergi (GPL-3.0-or-later; lines OneForAll marks as from "Dungeon Journal" are skipped). `site/data/sources.json` also has AtlasLoot drop chances and AtlasLoot-only Forever boss entries; AtlasLootClassic is
GPL-2.0 without an "or later" grant (not GPL-3 compatible), so the generator leaves them out.

At first use the addon keeps only the items the player's class can wear. Candidates: items with `lvl <= level` (now) and
`lvl <= level + 5` (soon), class rules as `site/planner.js` (mail/plate from level 40), plus the items in your bags and the bank
cache (source "In your bags" / "In your bank"). Score = sum of weight x stat; weights are the plan's Pawn weights, else the
spec's default weights (site `defaultWeights`, plus weapon dps), the spec being the talent tree with most points.
