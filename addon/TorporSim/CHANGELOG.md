# TorporSim changelog

## 4.3.0 (2026-12-06)
- `/tsim guild`: the guild roster for aggro.torpor.dk as `TSIM-GUILD1` (same base64 + CRC envelope). Asks the server for a fresh
  roster, shows offline members for the read and puts the "show offline" setting back. Per member: first name, surname, rank index,
  class, level, `online` or an approximate `lastOnline`; plus the guild (name, region, realm type, realm name, faction) and the rank
  names. More than 1000 members are split into parts: `/tsim guild 2` shows part 2. Officers paste it in aggro.torpor.dk Import.
- Neutral auction house: a scan in Booty Bay, Gadgetzan, Everlook or Steamwheedle Port is kept as the `Neutral` AH, apart from your
  faction's (last scan and 14-day history per realm and faction). TSIM-AH1 `faction` is now `alliance`, `horde` or `neutral`.
  `/tsim ah` shows the most recent scan; the 15-minute full-scan cooldown counts across auction houses.

## 4.2.0 (2026-12-06)
- `/tsim ah`: full auction house scan (one getAll request: `C_AuctionHouse.ReplicateItems`, else `QueryAuctionItems` with
  getAll; one every 15 minutes). Read 500 rows per frame, never in combat. Per item: min and median unit buyout (median weighted
  by quantity) and total quantity, saved per realm and faction with a 14-day min/median history (one point per day).
  Also a "TorporSim scan" button on the auction house window.
- TSIM-AH1 export for aggro.torpor.dk (`POST /api/ah/scan`). Large scans are split into parts under the server's 256 KB cap:
  `/tsim ah 2` shows part 2.
- Professions: name, skill and known recipes (spell id, item id) are read when the trade skill or craft window opens and
  exported in TSIM-CHAR1 as `professions`.
- Forever names and realms: TSIM-CHAR1, TSIM-RAID1 and TSIM-AH1 send `name` (first name), `surname` (the part after the first
  space of the character name), `realm` as the realm type (`pve`, `pvp`, `rp-pve`, `rp-pvp`, `hardcore`, read from the realm name;
  the realm name itself when it names no type), `realmName` (raw) and `region` (`eu`, `us`, ...).
- `/tsim probe` also lists the auction house and trade skill APIs and what the name, realm, region and guild roster APIs return.

## 4.1.1
- No errors from secret combat values (UnitPower and others are secret in combat on Forever).

## 4.1.0
- Exact required levels for quest-reward items and encounter order for instances.

## 4.0.0
- Hide/reorder tabs per character, Gear Planner, BiS progress, dungeon tracker, characters tab.
