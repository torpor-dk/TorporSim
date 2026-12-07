//! Client for the aggro.torpor.dk sync API (docs/plans/2026-12-07-sync-protocol.md, section "TorporSync").
use anyhow::{Result, anyhow, bail};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{io::Read, time::Duration};

pub struct Api {
    pub base: String,
    pub token: Option<String>,
    http: reqwest::blocking::Client,
}

#[derive(Deserialize, Debug)]
pub struct LinkStart {
    pub code: String,
    pub poll: String,
    #[serde(rename = "expiresIn", default = "ten_min")]
    pub expires_in: u64,
}
fn ten_min() -> u64 {
    600
}

/// One map point of an answer (zone name as the game shows it, x and y 0-100).
#[derive(Deserialize, Serialize, Debug, Clone, PartialEq, Default)]
pub struct Pin {
    pub zone: String,
    pub x: f64,
    pub y: f64,
    #[serde(default)]
    pub label: String,
}

#[derive(Deserialize, Serialize, Debug, Clone, PartialEq, Default)]
pub struct Answer {
    pub id: String,
    pub ts: u64,
    pub text: String,
    #[serde(default)]
    pub guide: Option<String>,
    /// the /way line for the copy box
    #[serde(default)]
    pub copy: Option<String>,
    #[serde(default)]
    pub pins: Vec<Pin>,
}

#[derive(Deserialize, Debug)]
pub struct Answers {
    #[serde(default)]
    pub answers: Vec<Answer>,
    #[serde(default)]
    pub cursor: String,
}

/// Network trouble and 5xx/429 are worth retrying; other 4xx are not.
#[derive(Debug)]
pub struct Retryable(pub String);
impl std::fmt::Display for Retryable {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}", self.0)
    }
}
impl std::error::Error for Retryable {}

/// Run `f`, retrying Retryable errors after each delay in `delays` (so delays.len()+1 tries).
pub fn retry<T>(delays: &[Duration], mut f: impl FnMut() -> Result<T>) -> Result<T> {
    let mut i = 0;
    loop {
        match f() {
            Err(e) if e.downcast_ref::<Retryable>().is_some() && i < delays.len() => {
                std::thread::sleep(delays[i]);
                i += 1;
            }
            r => return r,
        }
    }
}

pub fn backoff() -> Vec<Duration> {
    [2, 5, 15, 60, 300].iter().map(|s| Duration::from_secs(*s)).collect()
}

impl Api {
    pub fn new(base: &str, token: Option<String>) -> Api {
        let http = reqwest::blocking::Client::builder().timeout(Duration::from_secs(60)).redirect(reqwest::redirect::Policy::none()).user_agent(concat!("torporsync/", env!("CARGO_PKG_VERSION"))).build().expect("http client");
        Api { base: base.trim_end_matches('/').into(), token, http }
    }
    fn req(&self, m: reqwest::Method, path: &str) -> reqwest::blocking::RequestBuilder {
        let r = self.http.request(m, format!("{}{}", self.base, path));
        match &self.token {
            Some(t) => r.bearer_auth(t),
            None => r,
        }
    }
    fn send(&self, r: reqwest::blocking::RequestBuilder) -> Result<reqwest::blocking::Response> {
        let resp = r.send().map_err(|e| anyhow::Error::new(Retryable(format!("network: {}", e.without_url()))))?;
        let s = resp.status();
        if s.is_success() {
            return Ok(resp);
        }
        let body = resp.text().unwrap_or_default();
        let msg = format!("HTTP {}: {}", s.as_u16(), body.chars().take(200).collect::<String>());
        if s.is_server_error() || s.as_u16() == 429 { Err(Retryable(msg).into()) } else { Err(anyhow!(msg)) }
    }

    pub fn link_start(&self, device: &str) -> Result<LinkStart> {
        Ok(self.send(self.req(reqwest::Method::POST, "/api/sync/link/start").json(&json!({ "device": device })))?.json()?)
    }
    /// None while the member has not confirmed on the site yet.
    pub fn link_poll(&self, poll: &str) -> Result<Option<String>> {
        let r = self.send(self.req(reqwest::Method::POST, "/api/sync/link/poll").json(&json!({ "poll": poll })))?;
        let accepted = r.status().as_u16() == 202;
        let v: Value = r.json().unwrap_or(Value::Null);
        if accepted {
            return Ok(None);
        }
        Ok(v["token"].as_str().map(String::from))
    }
    pub fn unlink(&self) -> Result<()> {
        self.send(self.req(reqwest::Method::DELETE, "/api/sync/link"))?;
        Ok(())
    }
    /// A TSIM-* string to the same import the site's paste box uses.
    pub fn import(&self, string: &str) -> Result<Value> {
        Ok(self.send(self.req(reqwest::Method::POST, "/api/import").json(&json!({ "string": string })))?.json()?)
    }
    /// Sealed relay blobs [(kid, bid, sealed)] -> "<kid>.<bid>" ids to list as acked: stored, duplicate or rejected for good (the addon may drop all of them).
    /// The server answers per blob: `acked: ["kid.bid"]`, `rejected: [{id: "kid.bid", reason}]`; a 5xx is retried by the caller (api::retry), nothing dropped.
    pub fn relay(&self, blobs: &[(String, String, String)]) -> Result<Vec<String>> {
        let b: Vec<Value> = blobs.iter().map(|(k, i, b)| json!({ "kid": k, "bid": i, "sealed": b })).collect();
        let v: Value = self.send(self.req(reqwest::Method::POST, "/api/sync/relay").json(&json!({ "blobs": b })))?.json()?;
        let ids = |k: &str| v[k].as_array().map(|a| a.iter().filter_map(|x| x.as_str().or(x["id"].as_str()).map(String::from)).collect::<Vec<_>>()).unwrap_or_default();
        Ok([ids("acked"), ids("rejected")].concat())
    }
    pub fn guild_version(&self) -> Result<String> {
        let v: Value = self.send(self.req(reqwest::Method::GET, "/api/addon/guild/version"))?.json()?;
        match (v["build"].as_str(), v["version"].as_str()) {
            (Some(b), Some(ver)) => Ok(format!("{b}/{ver}")),
            (Some(b), None) => Ok(b.into()),
            _ => bail!("version reply has no build"),
        }
    }
    pub fn guild_zip(&self) -> Result<Vec<u8>> {
        let mut out = vec![];
        self.send(self.req(reqwest::Method::GET, "/api/addon/guild.zip"))?.take(64 << 20).read_to_end(&mut out)?;
        Ok(out)
    }
    /// One John question: `snapshot` = the reassembled TSJ1 payload (base64url of the snapshot JSON)
    pub fn ask_relay(&self, session: &str, id: &str, snapshot: &str) -> Result<()> {
        self.send(self.req(reqwest::Method::POST, "/api/ai/ask/relay").json(&json!({ "session": session, "id": id, "snapshot": snapshot })))?;
        Ok(())
    }
    /// Long-poll: returns as soon as there are answers after `after`, or empty after about `wait` seconds.
    pub fn answers(&self, after: &str, wait: u64) -> Result<Answers> {
        let r = self.req(reqwest::Method::GET, "/api/ai/ask/answers").query(&[("after", after), ("wait", &wait.to_string())]).timeout(Duration::from_secs(wait + 15));
        Ok(self.send(r)?.json()?)
    }
}
