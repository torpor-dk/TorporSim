//! Up-sync: TorporSim.lua SavedVariables -> TSIM-CHAR1 strings -> POST /api/import; relay blobs -> POST /api/sync/relay.
use crate::{api::{self, Api}, config::Dirs, lua};
use anyhow::Result;
use base64::{Engine, engine::general_purpose::STANDARD};
use std::{collections::HashMap, hash::{DefaultHasher, Hash, Hasher}, path::{Path, PathBuf}, time::{Duration, Instant}};

pub const RELAY_BATCH: usize = 8;
pub const FILE: &str = "TorporSim.lua"; // the only file name TorporSync ever reads from SavedVariables

pub fn crc32(d: &[u8]) -> u32 {
    let mut c = !0u32;
    for b in d {
        c ^= *b as u32;
        for _ in 0..8 {
            c = (c >> 1) ^ (0xEDB8_8320 & (!(c & 1)).wrapping_add(1));
        }
    }
    !c
}

/// The string shape the addon writes (Import.lua PackString): PREFIX ":" base64(json) "." crc32hex(json)
pub fn pack(prefix: &str, json: &str) -> String {
    format!("{prefix}:{}.{:08x}", STANDARD.encode(json), crc32(json.as_bytes()))
}

pub fn hash(s: &str) -> u64 {
    let mut h = DefaultHasher::new();
    s.hash(&mut h);
    h.finish()
}

/// SavedVariables files of TorporSim only: WTF/Account/*/SavedVariables/TorporSim.lua and WTF/Account/*/*/*/SavedVariables/TorporSim.lua
pub fn saved_variable_files(wow: &Path) -> Vec<PathBuf> {
    let ls = |d: &Path| -> Vec<PathBuf> { std::fs::read_dir(d).map(|r| r.filter_map(|e| e.ok()).map(|e| e.path()).filter(|p| p.is_dir()).collect()).unwrap_or_default() };
    let mut out = vec![];
    for acc in ls(&wow.join("WTF/Account")) {
        out.push(acc.join("SavedVariables").join(FILE));
        for realm in ls(&acc) {
            for ch in ls(&realm) {
                out.push(ch.join("SavedVariables").join(FILE));
            }
        }
    }
    out.retain(|p| p.is_file());
    out
}

pub fn is_ours(p: &Path) -> bool {
    p.file_name().map(|n| n == FILE).unwrap_or(false) && p.parent().and_then(|d| d.file_name()).map(|n| n == "SavedVariables").unwrap_or(false)
}

#[derive(Default, Debug)]
pub struct Found {
    pub chars: Vec<String>,                          // TSIM-CHAR1 JSON texts
    pub relay: Vec<(String, String, String)>,        // kid, bid, sealed blob held for guildmates
}

pub fn extract(text: &str) -> Result<Found> {
    let mut f = Found::default();
    for (_, v) in lua::parse_file(text)? {
        let mut js = vec![];
        v.find_all("charJson", &mut js);
        f.chars.extend(js.into_iter().filter(|j| j.starts_with('{')).map(String::from));
        if let Some(lua::Lv::Table(inbox)) = v.get("relay").and_then(|r| r.get("inbox")) {
            for (k, e) in inbox {
                if let (lua::Lv::Str(bid), Some(kid), Some(b)) = (k, e.get("kid").and_then(|x| x.str()), e.get("b").and_then(|x| x.str())) {
                    f.relay.push((kid.into(), bid.clone(), b.into()));
                }
            }
        }
    }
    Ok(f)
}

/// Upload what is new in one SavedVariables file. Returns (characters sent, relay blob ids the site stored: the addon may drop them, see inbox::write_sync).
pub fn upload_file(api: &Api, dirs: &Dirs, path: &Path, delays: &[Duration]) -> Result<(usize, Vec<String>)> {
    let found = extract(&std::fs::read_to_string(path)?)?;
    let known = dirs.load_state().uploaded;
    let mut new = vec![];
    for j in &found.chars {
        let h = hash(j);
        if known.contains(&h) {
            continue;
        }
        let s = pack("TSIM-CHAR1", j);
        match api::retry(delays, || api.import(&s)) {
            Ok(_) => new.push(h),
            Err(e) => dirs.log(&format!("upload failed for {}: {e}", path.file_name().unwrap().to_string_lossy())),
        }
    }
    let sent = new.len();
    dirs.update_state(|st| {
        st.uploaded.extend(new);
        st.uploaded.drain(..st.uploaded.len().saturating_sub(500));
    })?;
    let mut acked = vec![];
    // RELAY_BATCH blobs a request: the server takes 20 but its body cap (1.5 MB) is below 20 full 64 KB blobs, and one oversized batch would never go through
    for batch in found.relay.chunks(RELAY_BATCH) {
        match api::retry(delays, || api.relay(batch)) {
            Ok(a) => acked.extend(a),
            Err(e) => dirs.log(&format!("relay upload failed: {e}")),
        }
    }
    Ok((sent, acked))
}

/// Collects file-change events; a path is due once it has been quiet for `quiet` (the game writes the file in bursts).
pub struct Debounce {
    quiet: Duration,
    seen: HashMap<PathBuf, Instant>,
}

impl Debounce {
    pub fn new(quiet: Duration) -> Debounce {
        Debounce { quiet, seen: HashMap::new() }
    }
    pub fn note(&mut self, p: PathBuf, now: Instant) {
        self.seen.insert(p, now);
    }
    pub fn due(&mut self, now: Instant) -> Vec<PathBuf> {
        let ready: Vec<PathBuf> = self.seen.iter().filter(|(_, t)| now.duration_since(**t) >= self.quiet).map(|(p, _)| p.clone()).collect();
        for p in &ready {
            self.seen.remove(p);
        }
        ready
    }
    pub fn pending(&self) -> bool {
        !self.seen.is_empty()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn crc_and_pack_match_the_addon() {
        assert_eq!(crc32(b"123456789"), 0xCBF4_3926);
        assert_eq!(pack("TSIM-CHAR1", "{}"), "TSIM-CHAR1:e30=.".to_string() + &format!("{:08x}", crc32(b"{}")));
    }

    #[test]
    fn debounce_collapses_bursts() {
        let t0 = Instant::now();
        let mut d = Debounce::new(Duration::from_secs(3));
        let p = PathBuf::from("a/SavedVariables/TorporSim.lua");
        d.note(p.clone(), t0);
        d.note(p.clone(), t0 + Duration::from_secs(2)); // second write restarts the window
        assert!(d.due(t0 + Duration::from_secs(4)).is_empty());
        assert_eq!(d.due(t0 + Duration::from_secs(5)), vec![p.clone()]);
        assert!(d.due(t0 + Duration::from_secs(60)).is_empty() && !d.pending());
    }

    #[test]
    fn only_our_files() {
        let t = tempfile::tempdir().unwrap();
        let sv = t.path().join("WTF/Account/ACC/SavedVariables");
        let csv = t.path().join("WTF/Account/ACC/Realm/Char/SavedVariables");
        std::fs::create_dir_all(&sv).unwrap();
        std::fs::create_dir_all(&csv).unwrap();
        for f in [&sv, &csv] {
            std::fs::write(f.join("TorporSim.lua"), "x = 1").unwrap();
            std::fs::write(f.join("Details.lua"), "x = 1").unwrap();
        }
        let got = saved_variable_files(t.path());
        assert_eq!(got.len(), 2);
        assert!(got.iter().all(|p| is_ours(p)));
        assert!(!is_ours(&sv.join("Details.lua")) && !is_ours(&t.path().join("TorporSim.lua")));
    }

    #[test]
    fn extracts_chars_and_relay() {
        let t = r#"TorporSimDB = { ["chars"] = { ["A-R"] = { ["charJson"] = "{\"name\":\"A\"}", }, ["B-R"] = { ["charJson"] = "nope" } },
          ["relay"] = { ["inbox"] = { ["abcd1234"] = { ["t"] = 5, ["from"] = "X", ["kid"] = "kid1", ["b"] = "AAAA", }, }, }, }"#;
        let f = extract(t).unwrap();
        assert_eq!(f.chars, vec![r#"{"name":"A"}"#]);
        assert_eq!(f.relay, vec![("kid1".into(), "abcd1234".into(), "AAAA".into())]);
    }
}
