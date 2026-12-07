//! The 60 LoadOnDemand "inbox" addons (TorporSim_Inbox01..60) answers are written into, and TorporSim_Guild/Sync.lua (the syncer flag).
//! Each inbox can be loaded once per game session. The addon reads on a fixed schedule from the strip's `ts` (READS, sync-protocol
//! section 6), starting at the strip's `ib`; an answer goes into the slot of the first read that is still to come. All slots start over
//! when the addon's session id (`sid` of the strip) changes.
use crate::{api::Answer, config::{Ask, State}, fsx};
use anyhow::Result;
use std::{fs, path::{Path, PathBuf}};

pub const SLOTS: u8 = 60;
/// Seconds after the strip's `ts` at which the addon reads slot ib, ib+1, ib+2, ib+3 (addon/TorporSim/John.lua J.SCHEDULE).
pub const READS: [u64; 4] = [3, 12, 30, 75];
/// An answer must be on disk this long before the read that is to find it.
const SAFETY: f64 = 1.5;
const INTERFACE: &str = "16001";

pub fn slot_name(n: u8) -> String {
    format!("TorporSim_Inbox{n:02}")
}
fn slot_file(addons: &Path, n: u8) -> PathBuf {
    addons.join(slot_name(n)).join("Inbox.lua")
}
fn empty(n: u8) -> String {
    format!("-- TorporSync inbox {n:02}: empty\n")
}

pub fn lua_str(s: &str) -> String {
    let mut o = String::from("\"");
    for c in s.chars() {
        match c {
            '\\' => o.push_str("\\\\"),
            '"' => o.push_str("\\\""),
            '\n' => o.push_str("\\n"),
            '\r' => o.push_str("\\r"),
            c if (c as u32) < 32 => o.push_str(&format!("\\{:03}", c as u32)),
            c => o.push(c),
        }
    }
    o.push('"');
    o
}

/// toc + empty Inbox.lua for every slot. Existing slot files are left alone.
pub fn install(addons: &Path) -> Result<()> {
    for n in 1..=SLOTS {
        let d = addons.join(slot_name(n));
        fs::create_dir_all(&d)?;
        fsx::write_atomic(&d.join(format!("{}.toc", slot_name(n))), format!("## Interface: {INTERFACE}\n## Title: TorporSim Inbox {n:02}\n## Notes: Written by TorporSync; carries one John answer into the game.\n## LoadOnDemand: 1\n## X-License: GPL-3.0-or-later\n\nInbox.lua\n").as_bytes())?;
        if !d.join("Inbox.lua").exists() {
            fsx::write_atomic(&d.join("Inbox.lua"), empty(n).as_bytes())?;
        }
    }
    Ok(())
}

/// TorporSim_Guild/Sync.lua (sync-protocol section 1): `TorporSimSync = { syncer = true, ts = <now>, acked = { "<kid>.<bid>", ... } }`.
/// Skipped when TorporSim_Guild is not installed yet (down-sync writes it after laying the folder down).
pub fn write_sync(addons: &Path, new_acked: &[String]) -> Result<()> {
    let d = addons.join(crate::down::ADDON);
    if !d.is_dir() {
        return Ok(());
    }
    let mut acked: Vec<String> = vec![];
    if let Ok(t) = fs::read_to_string(d.join("Sync.lua"))
        && let Ok(v) = crate::lua::parse_file(&t)
        && let Some(crate::lua::Lv::Table(a)) = v.first().and_then(|(_, v)| v.get("acked"))
    {
        acked = a.iter().filter_map(|(_, x)| x.str().map(String::from)).collect();
    }
    for a in new_acked.iter().filter(|a| a.chars().all(|c| c.is_ascii_alphanumeric() || c == '.')) {
        if !acked.contains(a) {
            acked.push(a.clone());
        }
    }
    acked.drain(..acked.len().saturating_sub(100));
    let list: Vec<String> = acked.iter().map(|a| lua_str(a)).collect();
    let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
    fsx::write_atomic(&d.join("Sync.lua"), format!("TorporSimSync = {{ syncer = true, ts = {now}, acked = {{ {} }} }}\n", list.join(", ")).as_bytes())
}

/// A new game session: forget used inbox slots and blank their files, so a stale answer can never be loaded.
pub fn observe_session(addons: &Path, st: &mut State, sid: &str) -> Result<bool> {
    if st.session.as_deref() == Some(sid) {
        return Ok(false);
    }
    st.asks.clear();
    for n in std::mem::take(&mut st.used_slots) {
        if addons.join(slot_name(n)).is_dir() {
            fsx::write_atomic(&slot_file(addons, n), empty(n).as_bytes())?;
        }
    }
    // voice_used is kept: the client caches a sound after its first play, so a /reload (new session) must not reuse a slot
    st.session = Some(sid.into());
    Ok(true)
}

/// Remember a question's read schedule (from its strip) until its answer comes. `ib` outside 1..=SLOTS is ignored.
pub fn note_ask(st: &mut State, id: &str, ib: u8, ts: u64) {
    if (1..=SLOTS).contains(&ib) {
        st.asks.retain(|k| k.id != id);
        st.asks.push(Ask { id: id.into(), ib, ts });
        st.asks.drain(..st.asks.len().saturating_sub(20));
    }
}

/// The slot of the first read at ts + READS[k] that is at least SAFETY seconds after `a` (when the answer is on disk, unix seconds).
pub fn pick(ib: u8, ts: u64, a: f64) -> Option<u8> {
    let k = READS.iter().position(|r| (ts + r) as f64 >= a + SAFETY)?;
    ib.checked_add(k as u8).filter(|n| *n <= SLOTS)
}

/// Write the answer into the inbox the addon will read next after `now` (see `pick`). `voice = "slotNN"` goes in the entry when the
/// answer was spoken into that voice slot. None: unknown question, or every read has passed or is out of slots (the answer is dropped).
pub fn deliver_with(addons: &Path, st: &mut State, a: &Answer, voice: Option<u8>, now: f64) -> Result<Option<u8>> {
    let Some(n) = st.asks.iter().find(|k| k.id == a.id).and_then(|k| pick(k.ib, k.ts, now)) else { return Ok(None) };
    if !addons.join(slot_name(n)).is_dir() {
        install(addons)?;
    }
    let mut t = format!("{} = {{ id = {}, ts = {}, text = {}", slot_name(n).replace("TorporSim_Inbox", "TorporSimInbox"), lua_str(&a.id), a.ts, lua_str(&a.text));
    if let Some(g) = &a.guide {
        t.push_str(&format!(", guide = {}", lua_str(g)));
    }
    if let Some(c) = &a.copy {
        t.push_str(&format!(", copy = {}", lua_str(c)));
    }
    if !a.pins.is_empty() {
        let pins: Vec<String> = a.pins.iter().take(12).map(|p| format!("{{ zone = {}, x = {}, y = {}, label = {} }}", lua_str(&p.zone), p.x, p.y, lua_str(&p.label))).collect();
        t.push_str(&format!(", pins = {{ {} }}", pins.join(", ")));
    }
    if let Some(v) = voice {
        t.push_str(&format!(", voice = \"slot{v:02}\""));
    }
    t.push_str(" }\n");
    fsx::write_atomic(&slot_file(addons, n), t.as_bytes())?;
    if !st.used_slots.contains(&n) {
        st.used_slots.push(n);
    }
    st.asks.retain(|k| k.id != a.id);
    Ok(Some(n))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::Pin;
    fn ans(id: &str) -> Answer {
        Answer { id: id.into(), ts: 1700000000, text: "Go to \"Booty Bay\"\nline2 \\ ü".into(), guide: Some("TSIM-GUIDE1:abc.00".into()), ..Default::default() }
    }
    #[test]
    fn answers_go_to_the_slot_of_the_first_read_still_to_come() {
        let (ib, ts) = (4u8, 1_700_000_000u64);
        let at = |d: f64| pick(ib, ts, ts as f64 + d);
        assert_eq!([at(1.0), at(7.0), at(20.0), at(40.0), at(80.0)], [Some(4), Some(5), Some(6), Some(7), None]);
        // safety: the read at ts+3 needs the answer on disk by ts+1.5; a hair later goes to the next read; a read that has passed never gets one
        assert_eq!(at(1.5), Some(4));
        assert_eq!(at(1.51), Some(5));
        assert_eq!(at(3.0), Some(5));
        assert_eq!(at(10.5), Some(5));
        assert_eq!(at(10.51), Some(6));
        assert_eq!(at(73.5), Some(7));
        assert_eq!(at(73.51), None);
        assert_eq!(pick(59, ts, ts as f64 + 7.0), Some(60));
        assert_eq!(pick(60, ts, ts as f64 + 7.0), None, "slot 61 does not exist");
    }
    #[test]
    fn deliver_uses_the_strips_schedule_and_resets_on_new_session() {
        let t = tempfile::tempdir().unwrap();
        let ad = t.path();
        let mut st = State::default();
        let ts = 1_700_000_000u64;
        assert!(observe_session(ad, &mut st, "s1").unwrap());
        assert!(!observe_session(ad, &mut st, "s1").unwrap());
        note_ask(&mut st, "a", 3, ts);
        note_ask(&mut st, "b", 61, ts); // not a slot: ignored
        assert_eq!(st.asks.len(), 1);
        assert_eq!(deliver_with(ad, &mut st, &ans("b"), None, ts as f64).unwrap(), None, "unknown question");
        assert_eq!(deliver_with(ad, &mut st, &ans("a"), None, ts as f64 + 1.0).unwrap(), Some(3));
        assert!(st.asks.is_empty());
        note_ask(&mut st, "a", 4, ts);
        assert_eq!(deliver_with(ad, &mut st, &ans("a"), None, ts as f64 + 90.0).unwrap(), None, "every read has passed");
        assert_eq!(st.used_slots, vec![3]);
        note_ask(&mut st, "c", 5, ts);
        assert_eq!(deliver_with(ad, &mut st, &ans("c"), None, ts as f64 + 7.0).unwrap(), Some(6));
        let f = fs::read_to_string(ad.join("TorporSim_Inbox06/Inbox.lua")).unwrap();
        assert!(f.starts_with("TorporSimInbox06 = { id = \"c\", ts = 1700000000, text = \"Go to \\\"Booty Bay\\\"\\nline2 \\\\ ü\", guide = \"TSIM-GUIDE1:abc.00\" }"), "{f}");
        // the file parses back with our own reader
        let v = crate::lua::parse_file(&f).unwrap();
        assert_eq!(v[0].1.get("text").unwrap().str(), Some("Go to \"Booty Bay\"\nline2 \\ ü"));
        // /way line and map points pass through to the entry (the addon marks them)
        note_ask(&mut st, "p", 9, ts);
        let rich = Answer { copy: Some("/way Stranglethorn Vale 27.0 77.1".into()), pins: vec![Pin { zone: "Stranglethorn Vale".into(), x: 27.0, y: 77.1, label: "Bloodscalp \"Troll\"".into() }], ..ans("p") };
        assert_eq!(deliver_with(ad, &mut st, &rich, None, ts as f64).unwrap(), Some(9));
        let f = fs::read_to_string(ad.join("TorporSim_Inbox09/Inbox.lua")).unwrap();
        let v = crate::lua::parse_file(&f).unwrap();
        assert_eq!(v[0].1.get("copy").unwrap().str(), Some("/way Stranglethorn Vale 27.0 77.1"));
        assert!(f.contains("pins = { { zone = \"Stranglethorn Vale\", x = 27, y = 77.1, label = \"Bloodscalp \\\"Troll\\\"\" } }"), "{f}");
        note_ask(&mut st, "d", 1, ts);
        assert!(observe_session(ad, &mut st, "s2").unwrap());
        assert_eq!((st.used_slots.clone(), st.asks.len()), (vec![], 0));
        assert!(fs::read_to_string(ad.join("TorporSim_Inbox06/Inbox.lua")).unwrap().contains("empty"));
        // voice slots are NOT given back with a new session (client caches played sounds); an entry names its slot
        st.voice_used = vec![1, 2];
        assert!(observe_session(ad, &mut st, "s3").unwrap());
        assert_eq!(st.voice_used, vec![1, 2]);
        note_ask(&mut st, "e", 1, ts);
        deliver_with(ad, &mut st, &ans("e"), Some(7), ts as f64).unwrap();
        let f = fs::read_to_string(ad.join("TorporSim_Inbox01/Inbox.lua")).unwrap();
        assert!(f.contains("guide = \"TSIM-GUIDE1:abc.00\", voice = \"slot07\" }"), "{f}");
        assert_eq!(crate::lua::parse_file(&f).unwrap()[0].1.get("voice").unwrap().str(), Some("slot07"));
    }
    #[test]
    fn install_lays_down_60_and_sync_flag() {
        let t = tempfile::tempdir().unwrap();
        install(t.path()).unwrap();
        let toc = fs::read_to_string(t.path().join("TorporSim_Inbox60/TorporSim_Inbox60.toc")).unwrap();
        assert!(toc.contains("## LoadOnDemand: 1") && toc.contains("Inbox.lua"));
        assert!(t.path().join("TorporSim_Inbox01/Inbox.lua").is_file());
        write_sync(t.path(), &["abcd1234".into()]).unwrap(); // no guild addon yet: nothing written
        assert!(!t.path().join("TorporSim_Guild").exists());
        fs::create_dir(t.path().join("TorporSim_Guild")).unwrap();
        write_sync(t.path(), &["abcd1234".into()]).unwrap();
        write_sync(t.path(), &["abcd1234".into(), "zz99".into(), "bad id\"".into()]).unwrap();
        let s = fs::read_to_string(t.path().join("TorporSim_Guild/Sync.lua")).unwrap();
        let v = crate::lua::parse_file(&s).unwrap();
        assert_eq!(v[0].0, "TorporSimSync");
        assert_eq!(v[0].1.get("syncer"), Some(&crate::lua::Lv::Bool(true)));
        assert!(v[0].1.get("ts").unwrap().num().unwrap() > 1.7e9);
        assert!(s.contains("acked = { \"abcd1234\", \"zz99\" }"));
    }
}
