//! `torporsync run`: up-sync, down-sync, screenshot question bridge and answer inbox (+ voice), one thread each.
use crate::{api::{self, Api}, config::Dirs, down, inbox, strip, up, voice};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use anyhow::Result;
use notify::{RecursiveMode, Watcher};
use std::{path::{Path, PathBuf}, sync::{Arc, mpsc}, thread, time::{Duration, Instant}};

/// What the no-argument (double-click) start does, in order.
#[derive(Debug, PartialEq, Clone, Copy)]
pub enum Step {
    AskWow,
    Install,
    Link,
    Run,
}

/// AskWow only when the game was not found; Link only when this computer is not linked yet. Without the game folder nothing else can happen.
pub fn plan(wow_found: bool, linked: bool) -> Vec<Step> {
    if !wow_found {
        return vec![Step::AskWow];
    }
    let mut v = vec![Step::Install];
    if !linked {
        v.push(Step::Link);
    }
    v.push(Step::Run);
    v
}

pub fn addons(wow: &Path) -> PathBuf {
    wow.join("Interface").join("AddOns")
}

pub fn run(dirs: Dirs, wow: PathBuf) -> Result<()> {
    let token = dirs.token_get().ok_or_else(|| anyhow::anyhow!("not linked: run `torporsync link` first"))?;
    let api = Arc::new(Api::new(&dirs.api(), Some(token)));
    let dirs = Arc::new(dirs);
    inbox::install(&addons(&wow))?;
    inbox::write_sync(&addons(&wow), &[])?;
    dirs.log(&format!("running against {}", wow.display()));
    let mut hs = vec![];
    {
        let (api, dirs, wow) = (api.clone(), dirs.clone(), wow.clone());
        hs.push(thread::spawn(move || up_loop(&api, &dirs, &wow)));
    }
    {
        let (api, dirs, wow) = (api.clone(), dirs.clone(), wow.clone());
        hs.push(thread::spawn(move || loop {
            if let Err(e) = down::sync_guild(&api, &dirs, &addons(&wow), &api::backoff()[..3]) {
                dirs.log(&format!("guild sync: {e}"));
            }
            thread::sleep(Duration::from_secs(15 * 60));
        }));
    }
    {
        let (api, dirs, wow) = (api.clone(), dirs.clone(), wow.clone());
        hs.push(thread::spawn(move || shot_loop(&api, &dirs, &wow)));
    }
    {
        let (api, dirs, wow) = (api.clone(), dirs.clone(), wow.clone());
        hs.push(thread::spawn(move || answer_loop(&api, &dirs, &wow, 25)));
    }
    for h in hs {
        let _ = h.join();
    }
    Ok(())
}

fn up_loop(api: &Api, dirs: &Dirs, wow: &Path) {
    let go = |p: &Path| match up::upload_file(api, dirs, p, &api::backoff()[..4]) {
        Ok((n, acked)) => {
            if n > 0 {
                dirs.log(&format!("uploaded {n} character export(s)"));
            }
            let _ = inbox::write_sync(&addons(wow), &acked);
        }
        Err(e) => dirs.log(&format!("up-sync {}: {e}", p.display())),
    };
    for p in up::saved_variable_files(wow) {
        go(&p);
    }
    let (tx, rx) = mpsc::channel();
    let w = notify::recommended_watcher(move |e: notify::Result<notify::Event>| {
        if let Ok(e) = e && wakes(&e.kind) {
            for p in e.paths {
                if up::is_ours(&p) {
                    let _ = tx.send(p);
                }
            }
        }
    });
    let mut w = match w {
        Ok(w) => w,
        Err(e) => return dirs.log(&format!("cannot watch files: {e}")),
    };
    if let Err(e) = w.watch(&wow.join("WTF/Account"), RecursiveMode::Recursive) {
        return dirs.log(&format!("cannot watch WTF/Account: {e}"));
    }
    let mut deb = up::Debounce::new(Duration::from_secs(3));
    loop {
        if let Ok(p) = rx.recv_timeout(Duration::from_millis(500)) {
            deb.note(p, Instant::now());
        }
        for p in deb.due(Instant::now()) {
            go(&p);
        }
    }
}

/// A question strip in a new screenshot: session bookkeeping, then the question goes to the site. The file is deleted by `strip::scan`.
fn ask(api: &Api, dirs: &Dirs, wow: &Path, payload: &[u8]) {
    let Some((sid, qid, json)) = strip::parse_question(payload) else { return dirs.log("strip: payload is not a question") };
    let sched = strip::parse_schedule(&json);
    if sched.is_none() {
        dirs.log(&format!("question {qid}: no ib/ts in the strip, its answer cannot be placed"));
    }
    let _ = dirs.update_state(|st| {
        let _ = inbox::observe_session(&addons(wow), st, &sid);
        if let Some((ib, ts, reads)) = sched {
            inbox::note_ask(st, &qid, ib, ts, reads);
        }
    });
    match api::retry(&api::backoff()[..3], || api.ask_relay(&sid, &qid, &URL_SAFE_NO_PAD.encode(json.as_bytes()))) {
        Ok(()) => dirs.log(&format!("question {qid} sent to John")),
        Err(e) => dirs.log(&format!("ask relay: {e}")),
    }
}

/// Only a file being created, written, renamed or removed wakes a loop. Access events (open/read/close without writing) must not:
/// the loop's own scan opens the folder and its files, so waking on them made shot_loop spin at 100 % CPU (owner's PC, 2026-12-07).
fn wakes(k: &notify::EventKind) -> bool {
    match k {
        notify::EventKind::Access(a) => matches!(a, notify::event::AccessKind::Close(notify::event::AccessMode::Write)),
        _ => true,
    }
}

/// Watch <wow>/Screenshots (notify wakes the loop; a 1 s rescan covers a folder that appears later or missed events).
/// Screenshots that were there at start are never looked at.
fn shot_loop(api: &Api, dirs: &Dirs, wow: &Path) {
    let dir = wow.join("Screenshots");
    let mut seen = strip::list(&dir);
    let (tx, rx) = mpsc::channel();
    let mut w = notify::recommended_watcher(move |e: notify::Result<notify::Event>| {
        if e.is_ok_and(|e| wakes(&e.kind)) {
            let _ = tx.send(());
        }
    })
    .map_err(|e| dirs.log(&format!("cannot watch screenshots: {e}")))
    .ok();
    let mut watching = false;
    loop {
        if !watching && dir.is_dir() && let Some(w) = w.as_mut() {
            watching = w.watch(&dir, RecursiveMode::NonRecursive).is_ok();
        }
        let _ = rx.recv_timeout(Duration::from_secs(1));
        strip::scan(&dir, &mut seen, |p| ask(api, dirs, wow, &p));
    }
}

/// Optional voice: the answer spoken into the next never-played slot (None: not set up, no slot left, or it failed: text only).
fn speak(dirs: &Dirs, wow: &Path, text: &str) -> Option<u8> {
    let cfg = dirs.load();
    if cfg.piper_model.is_none() || !voice::configured(&cfg) {
        return None;
    }
    let n = dirs.update_state(voice::reserve).ok()??;
    match voice::write_slot(&addons(wow), n, text, &|t, out| voice::piper_ogg(&cfg, &dirs.data, t, out)) {
        Ok(()) => Some(n),
        Err(e) => {
            dirs.log(&format!("voice: {e}"));
            let _ = dirs.update_state(|st| voice::release(st, n));
            None
        }
    }
}

/// `wait`: long-poll seconds; the loop never ends
pub fn answer_loop(api: &Api, dirs: &Dirs, wow: &Path, wait: u64) {
    let mut cursor = String::new();
    let mut fails = 0u32;
    loop {
        match api.answers(&cursor, wait) {
            Ok(r) => {
                fails = 0;
                for a in r.answers {
                    let v = speak(dirs, wow, &a.text);
                    let at = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0.0, |d| d.as_secs_f64());
                    match dirs.update_state(|st| inbox::deliver_with(&addons(wow), st, &a, v, at)) {
                        Ok(Ok(Some(n))) => dirs.log(&format!("answer {} -> inbox {n:02}{}", a.id, v.map(|v| format!(", voice slot {v:02}")).unwrap_or_default())),
                        Ok(Ok(None)) => {
                            dirs.log(&format!("answer {} dropped: unknown question or every inbox read has passed", a.id));
                            if let Some(v) = v {
                                let _ = dirs.update_state(|st| voice::release(st, v));
                            }
                        }
                        Ok(Err(e)) | Err(e) => dirs.log(&format!("inbox write: {e}")),
                    }
                }
                if !r.cursor.is_empty() {
                    cursor = r.cursor;
                }
            }
            Err(e) => {
                fails += 1;
                dirs.log(&format!("answers: {e}"));
                thread::sleep(Duration::from_secs(2u64.pow(fails.min(5))));
            }
        }
    }
}

/// Device-code link: show the code, open the site, poll until a token arrives. `open` shows the URL (the browser in the CLI).
pub fn link(dirs: &Dirs, api: &Api, open: impl Fn(&str), interval: Duration) -> Result<()> {
    let host = std::env::var("HOSTNAME").or_else(|_| std::env::var("COMPUTERNAME")).unwrap_or_else(|_| "this computer".into());
    let s = api.link_start(&host)?;
    let url = format!("{}/#/me?link={}", api.base, s.code);
    println!("Link code: {}\nOpen {url} and confirm (logged in).", s.code);
    open(&url);
    let end = Instant::now() + Duration::from_secs(s.expires_in);
    while Instant::now() < end {
        if let Some(t) = api::retry(&api::backoff()[..2], || api.link_poll(&s.poll))? {
            dirs.token_set(&t)?;
            dirs.log("linked");
            println!("Linked.");
            return Ok(());
        }
        thread::sleep(interval);
    }
    anyhow::bail!("the code expired; run `torporsync link` again")
}

pub fn open_browser(url: &str) {
    let r = if cfg!(windows) {
        std::process::Command::new("cmd").args(["/c", "start", "", url]).spawn()
    } else if cfg!(target_os = "macos") {
        std::process::Command::new("open").arg(url).spawn()
    } else {
        std::process::Command::new("xdg-open").arg(url).spawn()
    };
    if r.is_err() {
        println!("(could not open a browser; open the link yourself)");
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn no_argument_flow_decisions() {
        assert_eq!(plan(true, true), vec![Step::Install, Step::Run]);
        assert_eq!(plan(true, false), vec![Step::Install, Step::Link, Step::Run], "link before run");
        assert_eq!(plan(false, true), vec![Step::AskWow]);
        assert_eq!(plan(false, false), vec![Step::AskWow], "nothing else without the game folder");
    }
}

#[cfg(test)]
mod wake_tests {
    use super::wakes;
    use notify::event::{AccessKind, AccessMode, CreateKind, EventKind, ModifyKind, RemoveKind};

    #[test]
    fn own_reads_do_not_wake_a_loop_but_new_or_changed_files_do() {
        assert!(!wakes(&EventKind::Access(AccessKind::Open(AccessMode::Any))));
        assert!(!wakes(&EventKind::Access(AccessKind::Close(AccessMode::Read))));
        assert!(!wakes(&EventKind::Access(AccessKind::Read)));
        assert!(wakes(&EventKind::Access(AccessKind::Close(AccessMode::Write))), "a finished write is real");
        assert!(wakes(&EventKind::Create(CreateKind::File)));
        assert!(wakes(&EventKind::Modify(ModifyKind::Any)));
        assert!(wakes(&EventKind::Remove(RemoveKind::File)));
    }
}
