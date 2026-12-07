//! Client flows against a mock aggro.torpor.dk (tiny_http). The real server does not have these routes yet:
//! docs/plans/2026-12-07-sync-protocol.md, section "TorporSync", is the contract both sides build to.
use std::{fs, sync::{Arc, Mutex}, time::Duration};
use torporsync::{api::{self, Answer, Api}, config::Dirs, down, inbox, run, up};

type Rec = (String, String, Option<String>, String); // method, url, authorization, body
type Handler = dyn Fn(&Rec) -> (u16, Vec<u8>) + Send + Sync;

struct Mock {
    base: String,
    log: Arc<Mutex<Vec<Rec>>>,
}

fn mock(h: impl Fn(&Rec) -> (u16, Vec<u8>) + Send + Sync + 'static) -> Mock {
    let srv = tiny_http::Server::http("127.0.0.1:0").unwrap();
    let base = format!("http://{}", srv.server_addr().to_ip().unwrap());
    let log = Arc::new(Mutex::new(vec![]));
    let (l2, h): (_, Arc<Handler>) = (log.clone(), Arc::new(h));
    std::thread::spawn(move || {
        for mut r in srv.incoming_requests() {
            let mut body = String::new();
            let _ = std::io::Read::read_to_string(r.as_reader(), &mut body);
            let auth = r.headers().iter().find(|x| x.field.equiv("Authorization")).map(|x| x.value.to_string());
            let rec = (r.method().to_string(), r.url().to_string(), auth, body);
            let (code, out) = h(&rec);
            l2.lock().unwrap().push(rec);
            let _ = r.respond(tiny_http::Response::from_data(out).with_status_code(code));
        }
    });
    Mock { base, log }
}

fn make_zip(files: &[(&str, &str)]) -> Vec<u8> {
    use std::io::Write;
    let mut w = zip::ZipWriter::new(std::io::Cursor::new(vec![]));
    for (n, c) in files {
        w.start_file(*n, zip::write::SimpleFileOptions::default()).unwrap();
        w.write_all(c.as_bytes()).unwrap();
    }
    w.finish().unwrap().into_inner()
}

fn json(s: &str) -> Vec<u8> {
    s.as_bytes().to_vec()
}
const FAST: [Duration; 3] = [Duration::from_millis(1), Duration::from_millis(1), Duration::from_millis(1)];

#[test]
fn link_polls_until_token_and_stores_it() {
    unsafe { std::env::set_var("TORPORSYNC_NO_KEYRING", "1") };
    let n = Arc::new(Mutex::new(0));
    let m = mock(move |r| match r.1.as_str() {
        "/api/sync/link/start" => (200, json(r#"{"code":"ABCD-EFGH","poll":"sekret","expiresIn":30}"#)),
        "/api/sync/link/poll" => {
            let mut n = n.lock().unwrap();
            *n += 1;
            if *n < 3 { (202, json(r#"{"pending":true}"#)) } else { (200, json(r#"{"token":"tok123"}"#)) }
        }
        _ => (404, vec![]),
    });
    let t = tempfile::tempdir().unwrap();
    let d = Dirs::under(t.path());
    let opened = Arc::new(Mutex::new(String::new()));
    let o2 = opened.clone();
    run::link(&d, &Api::new(&m.base, None), move |u| *o2.lock().unwrap() = u.into(), Duration::from_millis(5)).unwrap();
    assert_eq!(d.token_get().as_deref(), Some("tok123"));
    assert_eq!(*opened.lock().unwrap(), format!("{}/#/me?link=ABCD-EFGH", m.base));
    let polls: Vec<_> = m.log.lock().unwrap().iter().filter(|r| r.1.ends_with("/poll")).map(|r| r.3.clone()).collect();
    assert_eq!(polls.len(), 3);
    assert!(polls[0].contains("sekret"));
    // no secret reaches the log
    let log = fs::read_to_string(d.data.join("torporsync.log")).unwrap_or_default();
    assert!(!log.contains("tok123") && !log.contains("sekret"));
}

#[test]
fn upload_sends_new_exports_once_with_token_and_retries_503() {
    let fails = Arc::new(Mutex::new(1));
    let f2 = fails.clone();
    let m = mock(move |r| {
        if r.1 == "/api/import" {
            let mut f = f2.lock().unwrap();
            if *f > 0 {
                *f -= 1;
                return (503, json("busy"));
            }
            return (200, json(r#"{"ok":true}"#));
        }
        if r.1 == "/api/sync/relay" {
            return (200, json(r#"{"acked":["kid1.abcd1234"],"rejected":[]}"#));
        }
        (404, vec![])
    });
    let t = tempfile::tempdir().unwrap();
    let d = Dirs::under(t.path());
    let sv = t.path().join("wow/WTF/Account/A/SavedVariables");
    fs::create_dir_all(&sv).unwrap();
    let f = sv.join("TorporSim.lua");
    fs::write(&f, r#"TorporSimDB = { ["chars"] = { ["A-R"] = { ["charJson"] = "{\"name\":\"A\"}" } }, ["relay"] = { ["inbox"] = { ["abcd1234"] = { ["kid"] = "kid1", ["b"] = "QQ" } } } }"#).unwrap();
    let api = Api::new(&m.base, Some("tok123".into()));
    let (n, acked) = up::upload_file(&api, &d, &f, &FAST).unwrap();
    assert_eq!((n, acked), (1, vec!["kid1.abcd1234".to_string()]));
    let (n, _) = up::upload_file(&api, &d, &f, &FAST).unwrap(); // unchanged: not sent again
    assert_eq!(n, 0);
    let log = m.log.lock().unwrap();
    let imports: Vec<_> = log.iter().filter(|r| r.1 == "/api/import").collect();
    assert_eq!(imports.len(), 2); // 503, then ok
    assert_eq!(imports[1].2.as_deref(), Some("Bearer tok123"));
    assert!(imports[1].3.contains("TSIM-CHAR1:"));
    let l = fs::read_to_string(d.data.join("torporsync.log")).unwrap_or_default();
    assert!(!l.contains("tok123"));
}

#[test]
fn relay_acks_are_kid_dot_bid_rejected_blobs_are_dropped_and_a_5xx_backs_off() {
    let calls = Arc::new(Mutex::new(0));
    let c2 = calls.clone();
    let m = mock(move |r| {
        if r.1 != "/api/sync/relay" {
            return (404, vec![]);
        }
        let mut c = c2.lock().unwrap();
        *c += 1;
        if *c == 1 { (503, json("busy")) } else { (200, json(r#"{"acked":["kid1.abcd1234"],"rejected":[{"id":"kid2.ef56gh78","reason":"bad_seal"}]}"#)) }
    });
    let t = tempfile::tempdir().unwrap();
    let d = Dirs::under(t.path());
    let sv = t.path().join("wow/WTF/Account/A/SavedVariables");
    fs::create_dir_all(&sv).unwrap();
    let f = sv.join("TorporSim.lua");
    fs::write(&f, r#"TorporSimDB = { ["relay"] = { ["inbox"] = { ["abcd1234"] = { ["kid"] = "kid1", ["b"] = "QQ" }, ["ef56gh78"] = { ["kid"] = "kid2", ["b"] = "QQ" } } } }"#).unwrap();
    let api = Api::new(&m.base, Some("t".into()));
    let (_, mut acked) = up::upload_file(&api, &d, &f, &FAST).unwrap();
    assert_eq!(*calls.lock().unwrap(), 2, "the 503 is retried after a delay");
    acked.sort();
    assert_eq!(acked, vec!["kid1.abcd1234".to_string(), "kid2.ef56gh78".to_string()], "the rejected blob is dropped too");
    let addons = t.path().join("AddOns");
    fs::create_dir_all(addons.join("TorporSim_Guild")).unwrap();
    inbox::write_sync(&addons, &acked).unwrap();
    let s = fs::read_to_string(addons.join("TorporSim_Guild/Sync.lua")).unwrap();
    assert!(s.contains(r#""kid1.abcd1234""#) && s.contains(r#""kid2.ef56gh78""#), "{s}");
}

#[test]
fn a_4xx_is_not_retried() {
    let m = mock(|_| (400, json("bad")));
    let api = Api::new(&m.base, Some("t".into()));
    assert!(api::retry(&FAST, || api.import("TSIM-CHAR1:x")).is_err());
    assert_eq!(m.log.lock().unwrap().len(), 1);
}

#[test]
fn guild_zip_installed_only_when_the_build_changes() {
    let zip = make_zip(&[("TorporSim_Guild/TorporSim_Guild.toc", "v1"), ("TorporSim_Guild/Data.lua", "x")]);
    let build = Arc::new(Mutex::new("2026-12-07".to_string()));
    let b2 = build.clone();
    let m = mock(move |r| match r.1.as_str() {
        "/api/addon/guild/version" => (200, json(&format!(r#"{{"build":"{}"}}"#, b2.lock().unwrap()))),
        "/api/addon/guild.zip" => (200, zip.clone()),
        _ => (404, vec![]),
    });
    let t = tempfile::tempdir().unwrap();
    let d = Dirs::under(t.path());
    let ad = t.path().join("AddOns");
    fs::create_dir_all(ad.join("TorporSim_Guild")).unwrap();
    fs::write(ad.join("TorporSim_Guild/old.lua"), "old").unwrap();
    let api = Api::new(&m.base, Some("t".into()));
    assert!(down::sync_guild(&api, &d, &ad, &FAST).unwrap());
    assert!(ad.join("TorporSim_Guild/Data.lua").is_file() && !ad.join("TorporSim_Guild/old.lua").exists());
    assert!(ad.join("TorporSim_Guild.bak/old.lua").is_file());
    assert!(!down::sync_guild(&api, &d, &ad, &FAST).unwrap());
    assert_eq!(m.log.lock().unwrap().iter().filter(|r| r.1.ends_with(".zip")).count(), 1);
    *build.lock().unwrap() = "2026-12-08".into();
    assert!(down::sync_guild(&api, &d, &ad, &FAST).unwrap());
}

#[test]
fn ask_relay_and_answers_land_in_inbox_slots() {
    let m = mock(|r| match r.1.split('?').next().unwrap() {
        "/api/ai/ask/relay" => (202, json("{}")),
        "/api/ai/ask/answers" => (200, json(r#"{"answers":[{"id":"q1","ts":5,"text":"hej"},{"id":"q2","ts":6,"text":"yo","guide":"TSIM-GUIDE1:x.00"}],"cursor":"c2"}"#)),
        _ => (404, vec![]),
    });
    let api = Api::new(&m.base, Some("t".into()));
    api.ask_relay("sess1234", "q0001", "Zm9v").unwrap();
    let b = m.log.lock().unwrap()[0].3.clone();
    assert!(b.contains("\"session\":\"sess1234\"") && b.contains("\"snapshot\":\"Zm9v\""));
    let t = tempfile::tempdir().unwrap();
    let d = Dirs::under(t.path());
    let r = api.answers("c1", 1).unwrap();
    assert_eq!(r.cursor, "c2");
    assert!(m.log.lock().unwrap()[1].1.contains("after=c1&wait=1"));
    let ad = t.path().join("AddOns");
    d.update_state(|st| {
        inbox::note_ask(st, "q1", 1, 1000, vec![]);
        inbox::note_ask(st, "q2", 1, 1000, vec![]);
    })
    .unwrap();
    // q1 answered 1 s after its strip (read at +3 s: slot 1), q2 8 s after (read at +12 s: slot 2)
    for (a, at) in r.answers.into_iter().zip([1001.0, 1008.0]) {
        d.update_state(|st| inbox::deliver_with(&ad, st, &a, None, at)).unwrap().unwrap();
    }
    assert!(fs::read_to_string(ad.join("TorporSim_Inbox01/Inbox.lua")).unwrap().contains("text = \"hej\""));
    assert!(fs::read_to_string(ad.join("TorporSim_Inbox02/Inbox.lua")).unwrap().contains("guide = \"TSIM-GUIDE1:x.00\""));
    assert_eq!(d.load_state().used_slots, vec![1, 2]);
    let _ = Answer { id: String::new(), ts: 0, text: String::new(), guide: None, ..Default::default() };
}

#[test]
fn relay_goes_up_in_batches_of_eight_so_the_server_body_cap_is_never_hit() {
    let sizes = Arc::new(Mutex::new(vec![]));
    let s2 = sizes.clone();
    let m = mock(move |r| {
        let v: serde_json::Value = serde_json::from_str(&r.3).unwrap();
        let ids: Vec<String> = v["blobs"].as_array().unwrap().iter().map(|b| format!("{}.{}", b["kid"].as_str().unwrap(), b["bid"].as_str().unwrap())).collect();
        s2.lock().unwrap().push(ids.len());
        (200, json(&serde_json::json!({ "acked": ids, "rejected": [] }).to_string()))
    });
    let t = tempfile::tempdir().unwrap();
    let d = Dirs::under(t.path());
    let sv = t.path().join("WTF/Account/A/SavedVariables");
    fs::create_dir_all(&sv).unwrap();
    let f = sv.join("TorporSim.lua");
    let blobs: Vec<String> = (0..20).map(|i| format!(r#"["bid{i:05}"] = {{ ["kid"] = "kid1", ["b"] = "QQ" }}"#)).collect();
    fs::write(&f, format!(r#"TorporSimDB = {{ ["relay"] = {{ ["inbox"] = {{ {} }} }} }}"#, blobs.join(", "))).unwrap();
    let (_, acked) = up::upload_file(&Api::new(&m.base, Some("t".into())), &d, &f, &FAST).unwrap();
    assert_eq!(*sizes.lock().unwrap(), vec![8, 8, 4]);
    assert_eq!(acked.len(), 20);
}
