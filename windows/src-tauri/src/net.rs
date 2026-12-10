//! Requests to the data source, on behalf of the panel. The panel names a path; this adds the base URL
//! and the token, so tokens never reach the webview. Home Assistant's websocket is proxied the same way:
//! this side answers `auth_required` itself and forwards every other message.

use std::{
    sync::{
        atomic::{AtomicU64, Ordering},
        Arc, Mutex,
    },
    time::Duration,
};

use futures_util::{SinkExt, StreamExt};
use serde::Serialize;
use serde_json::{json, Value};
use tauri::{AppHandle, Emitter};
use tokio::sync::mpsc::{unbounded_channel, UnboundedSender};
use tokio_tungstenite::tungstenite::Message;

use crate::{creds, error::AppError, settings::Settings};

#[derive(Serialize)]
pub struct Reply {
    /// HTTP status; 0 when the server couldn't be reached.
    pub status: u16,
    /// Parsed JSON body, or null.
    pub data: Value,
    /// The Retry-After header as sent (seconds or an HTTP date), for the panel's back-off.
    #[serde(rename = "retryAfter")]
    pub retry_after: Option<String>,
}

pub struct Net {
    http: reqwest::Client,
    ws_out: Mutex<Option<UnboundedSender<String>>>,
    /// Bumped on every connect/close so a replaced socket's messages are dropped.
    ws_gen: Arc<AtomicU64>,
}

fn base(s: &Settings) -> Result<String, AppError> {
    match s.backend.as_str() {
        "ha" if !s.ha_url.is_empty() => Ok(s.ha_url.clone()),
        "ha" => Err(AppError::new("setup", "Set your Home Assistant URL in Settings.")),
        "tessie" => Ok("https://api.tessie.com".into()),
        "teslemetry" => Ok("https://api.teslemetry.com".into()),
        _ => Err(AppError::new("bad_source", "This data source makes no requests.")),
    }
}

fn token(s: &Settings) -> Result<String, AppError> {
    creds::load(&s.backend).ok_or_else(|| AppError::new("notoken", "No token saved for this data source."))
}

/// `base` + `path`. The path must start with "/" so it can't change the host the token goes to
/// (e.g. "@evil.example/" would turn the base into userinfo).
fn url(base: &str, path: &str) -> Result<String, AppError> {
    if !path.starts_with('/') {
        return Err(AppError::new("bad_path", "Request path must start with /"));
    }
    Ok(format!("{base}{path}"))
}

impl Net {
    pub fn new() -> Self {
        let http = reqwest::Client::builder()
            .use_rustls_tls()
            // Tessie's wait_for_completion commands can take most of a minute.
            .timeout(Duration::from_secs(100))
            // No redirects: reqwest keeps the token on a same-host https -> http hop. These APIs don't redirect.
            .redirect(reqwest::redirect::Policy::none())
            .user_agent("tesla-status/2.2 (Windows tray app)")
            .build()
            .expect("failed to build HTTP client");
        Self { http, ws_out: Mutex::new(None), ws_gen: Arc::new(AtomicU64::new(0)) }
    }

    pub async fn request(&self, s: &Settings, method: &str, path: &str, body: Option<Value>) -> Result<Reply, AppError> {
        let target = url(&base(s)?, path)?;
        let method = match method {
            "GET" => reqwest::Method::GET,
            "POST" => reqwest::Method::POST,
            "DELETE" => reqwest::Method::DELETE,
            _ => return Err(AppError::new("bad_method", "Unsupported HTTP method.")),
        };
        let mut rq = self.http.request(method, target).bearer_auth(token(s)?).header("Accept", "application/json");
        if let Some(b) = body {
            rq = rq.json(&b);
        }
        Ok(match rq.send().await {
            Err(_) => Reply { status: 0, data: Value::Null, retry_after: None },
            Ok(r) => {
                let status = r.status().as_u16();
                let retry_after = r
                    .headers()
                    .get(reqwest::header::RETRY_AFTER)
                    .and_then(|v| v.to_str().ok())
                    .map(|v| v.trim().to_string());
                Reply { status, data: r.json().await.unwrap_or(Value::Null), retry_after }
            }
        })
    }

    /// Open (or reopen) the Home Assistant websocket. Messages arrive on the `ha` event as JSON text;
    /// `{"type":"_closed","error":…}` marks the end of a connection that wasn't closed on purpose.
    pub fn ha_connect(&self, app: AppHandle, s: &Settings) -> Result<(), AppError> {
        if s.backend != "ha" {
            return Err(AppError::new("bad_source", "Not using Home Assistant."));
        }
        let ws_url = format!("ws{}/api/websocket", base(s)?.trim_start_matches("http"));
        let token = token(s)?;
        let gen_now = self.ws_gen.fetch_add(1, Ordering::SeqCst) + 1;
        let gen = self.ws_gen.clone();
        let (tx, mut rx) = unbounded_channel::<String>();
        // Replacing the sender ends the previous connection's loop.
        *self.ws_out.lock().unwrap() = Some(tx);

        tauri::async_runtime::spawn(async move {
            let emit = |text: String| {
                if gen.load(Ordering::SeqCst) == gen_now {
                    let _ = app.emit("ha", text);
                }
            };
            let closed = |why: String| json!({ "type": "_closed", "error": why }).to_string();
            let ws = match tokio::time::timeout(Duration::from_secs(20), tokio_tungstenite::connect_async(ws_url.as_str())).await {
                Ok(Ok((ws, _))) => ws,
                Ok(Err(e)) => return emit(closed(format!("Can't reach Home Assistant: {e}"))),
                Err(_) => return emit(closed("Can't reach Home Assistant: timed out".into())),
            };
            let (mut w, mut r) = ws.split();
            let why = loop {
                tokio::select! {
                    out = rx.recv() => match out {
                        Some(text) => if w.send(Message::text(text)).await.is_err() { break "Connection lost".to_string() },
                        None => { let _ = w.close().await; return; } // closed or replaced on purpose
                    },
                    msg = r.next() => match msg {
                        Some(Ok(Message::Text(t))) => {
                            if serde_json::from_str::<Value>(&t).ok().and_then(|v| v["type"].as_str().map(|s| s == "auth_required")) == Some(true) {
                                let auth = json!({ "type": "auth", "access_token": token }).to_string();
                                if w.send(Message::text(auth)).await.is_err() { break "Connection lost".to_string() }
                            }
                            emit(t.to_string());
                        }
                        Some(Ok(Message::Close(_))) | None => break "Home Assistant closed the connection".to_string(),
                        Some(Err(e)) => break format!("Connection lost: {e}"),
                        Some(Ok(_)) => {} // ping/pong frames are answered by tungstenite
                    },
                }
            };
            emit(closed(why));
        });
        Ok(())
    }

    pub fn ha_send(&self, text: String) -> Result<(), AppError> {
        match self.ws_out.lock().unwrap().as_ref() {
            Some(tx) if tx.send(text).is_ok() => Ok(()),
            _ => Err(AppError::new("not_connected", "Not connected to Home Assistant.")),
        }
    }

    pub fn ha_close(&self) {
        self.ws_gen.fetch_add(1, Ordering::SeqCst);
        *self.ws_out.lock().unwrap() = None;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn path_cannot_change_host() {
        assert_eq!(url("https://api.tessie.com", "/vehicles").unwrap(), "https://api.tessie.com/vehicles");
        assert!(url("https://api.tessie.com", "@evil.example/x").is_err());
        assert!(url("https://api.tessie.com", ".evil.example/x").is_err());
    }

    #[test]
    fn base_follows_backend() {
        let ha = Settings { backend: "ha".into(), ha_url: "http://ha:8123".into(), ..Default::default() };
        assert_eq!(base(&ha).unwrap(), "http://ha:8123");
        assert!(base(&Settings { backend: "ha".into(), ..Default::default() }).is_err());
        assert!(base(&Settings { backend: "demo".into(), ..Default::default() }).is_err());
    }
}
