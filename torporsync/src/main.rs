use anyhow::{Result, bail};
use clap::{Parser, Subcommand};
use std::{io::Write, path::PathBuf, time::Duration};
use torporsync::{api::Api, config::Dirs, discover, inbox, run::{self, Step}};

#[derive(Parser)]
#[command(version, about = "TorporSync: keeps TorporSim and aggro.torpor.dk in sync (reads TorporSim's own files and the question screenshots only)")]
struct Cli {
    /// WoW folder (the install root or the _forever_ folder); remembered
    #[arg(long, global = true)]
    wow: Option<PathBuf>,
    /// No command = do everything: find WoW, set up, link when needed, then run
    #[command(subcommand)]
    cmd: Option<Cmd>,
}

#[derive(Subcommand)]
enum Cmd {
    /// Link this computer to your aggro.torpor.dk account
    Link,
    /// Sync up/down and bridge John until stopped
    Run,
    /// Lay down the inbox addons (TorporSim_Inbox01..60)
    Install,
    /// Show what is set up
    Status,
    /// Forget the token (and revoke it on the site)
    Unlink,
}

fn wow(dirs: &Dirs, arg: &Option<PathBuf>) -> Result<PathBuf> {
    let mut cfg = dirs.load();
    let found = match arg {
        Some(p) => Some(discover::resolve(p).ok_or_else(|| anyhow::anyhow!("{} has no _forever_/Interface/AddOns", p.display()))?),
        None => cfg.wow.as_deref().and_then(discover::resolve).or_else(|| discover::find(discover::this_os(), &discover::Env::system())),
    };
    let Some(f) = found else { bail!("WoW: Forever not found; pass --wow <folder>") };
    if cfg.wow.as_ref() != Some(&f) {
        cfg.wow = Some(f.clone());
        dirs.save(&cfg)?;
    }
    Ok(f)
}

fn read_line() -> String {
    let mut s = String::new();
    let _ = std::io::stdin().read_line(&mut s);
    s.trim().trim_matches('"').trim().to_string()
}

fn pause(msg: &str) {
    println!("{msg}");
    let _ = std::io::stdout().flush();
    read_line();
}

/// Double-click flow: WoW folder (asked for in plain words only when not found), addons, link when needed, run.
fn guided(dirs: &Dirs, arg: &Option<PathBuf>) -> Result<()> {
    let mut found = wow(dirs, arg).ok();
    for _ in 0..3 {
        if found.is_some() {
            break;
        }
        println!("I could not find World of Warcraft: Forever on this computer.");
        println!("Please type or paste the folder it is installed in (for example C:\\Games\\World of Warcraft) and press Enter:");
        let typed = read_line();
        if typed.is_empty() {
            break;
        }
        found = wow(dirs, &Some(PathBuf::from(typed))).ok();
        if found.is_none() {
            println!("That folder does not look right (I need the one that has the _forever_ folder inside).");
        }
    }
    let plan = run::plan(found.is_some(), dirs.token_get().is_some());
    let Some(w) = found else { bail!("WoW: Forever was not found. Start TorporSync again and type the folder where the game is installed.") };
    for step in plan {
        match step {
            Step::Install => {
                inbox::install(&run::addons(&w))?;
                println!("Found the game in {}. The John addons are ready.", w.display());
            }
            Step::Link => {
                println!("Your web browser opens now. Log in to aggro.torpor.dk if it asks, and press Confirm. This window waits for you.");
                run::link(dirs, &Api::new(&dirs.api(), None), run::open_browser, Duration::from_secs(2))?;
                println!("Linked!");
            }
            Step::Run => {
                println!("TorporSync is running. Leave this window open while you play. Close it when you're done.");
                run::run(dirs.clone(), w.clone())?;
            }
            Step::AskWow => {}
        }
    }
    Ok(())
}

fn main() -> Result<()> {
    let cli = Cli::parse();
    let dirs = Dirs::system()?;
    let Some(cmd) = cli.cmd else {
        if let Err(e) = guided(&dirs, &cli.wow) {
            println!("\nSomething did not work: {e}");
            println!("What to do: check your internet connection and that the game is installed, then start TorporSync again. The log is {}", dirs.data.join("torporsync.log").display());
        }
        pause("\nPress Enter to close this window.");
        return Ok(());
    };
    match cmd {
        Cmd::Link => run::link(&dirs, &Api::new(&dirs.api(), None), run::open_browser, Duration::from_secs(2)),
        Cmd::Run => run::run(dirs.clone(), wow(&dirs, &cli.wow)?),
        Cmd::Install => {
            let w = wow(&dirs, &cli.wow)?;
            inbox::install(&run::addons(&w))?;
            println!("Installed {} inbox addons in {}", inbox::SLOTS, run::addons(&w).display());
            Ok(())
        }
        Cmd::Status => {
            let cfg = dirs.load();
            let st = dirs.load_state();
            println!("WoW folder : {}", wow(&dirs, &cli.wow).map(|p| p.display().to_string()).unwrap_or("not found (use --wow)".into()));
            println!("Site       : {}", dirs.api());
            println!("Linked     : {}", if dirs.token_get().is_some() { "yes" } else { "no (torporsync link)" });
            println!("Guild build: {}", cfg.guild_build.as_deref().unwrap_or("none yet"));
            println!("Session    : {} ({}/{} inboxes used)", st.session.as_deref().unwrap_or("none"), st.used_slots.len(), inbox::SLOTS);
            println!("Voice      : {}", if torporsync::voice::configured(&cfg) { "on (piper + ffmpeg)" } else { "off (see README: piper_model)" });
            println!("Log        : {}", dirs.data.join("torporsync.log").display());
            Ok(())
        }
        Cmd::Unlink => {
            if dirs.token_get().is_some() && let Err(e) = Api::new(&dirs.api(), dirs.token_get()).unlink() {
                println!("Could not revoke on the site ({e}); revoke it under #/me.");
            }
            dirs.token_clear();
            println!("Unlinked.");
            Ok(())
        }
    }
}
