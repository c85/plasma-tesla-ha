//! IPC surface for the panel. The panel runs the app's logic (it's a port of the Plasma widget's QML/JS);
//! this side holds tokens, makes the network calls, and owns files, the tray and notifications.

use std::sync::Arc;

use serde_json::Value;
use tauri::{AppHandle, State};
use tauri_plugin_autostart::ManagerExt as _;
use tauri_plugin_notification::NotificationExt as _;
use tauri_plugin_opener::OpenerExt as _;

use crate::{
    creds,
    error::AppError,
    history,
    net::Reply,
    settings::{self, Settings},
    tray, Shared,
};

type Sh<'a> = State<'a, Arc<Shared>>;

fn now_secs() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
}

#[tauri::command]
pub fn get_settings(s: Sh<'_>) -> Settings {
    s.settings.lock().unwrap().clone()
}

#[tauri::command]
pub fn save_settings(app: AppHandle, s: Sh<'_>, settings: Settings) -> Result<Settings, AppError> {
    let clean = settings.sanitized();
    settings::save(&s.config_dir, &clean).map_err(|e| AppError::new("io", e.to_string()))?;
    let autolaunch = app.autolaunch();
    let _ = if clean.autostart { autolaunch.enable() } else { autolaunch.disable() };
    *s.settings.lock().unwrap() = clean.clone();
    Ok(clean)
}

#[tauri::command]
pub fn has_token(backend: String) -> bool {
    creds::load(&backend).is_some()
}

#[tauri::command]
pub fn save_token(backend: String, token: String) -> Result<(), AppError> {
    let t = token.trim().trim_matches('"').trim();
    if t.len() <= 20 || t.chars().any(char::is_whitespace) {
        return Err(AppError::new("bad_token", "That doesn't look like an API token."));
    }
    creds::save(&backend, t)
}

#[tauri::command]
pub fn clear_token(backend: String) -> Result<(), AppError> {
    creds::clear(&backend)
}

/// A request to the current data source; `path` is relative to its API root.
#[tauri::command]
pub async fn api(s: Sh<'_>, method: String, path: String, body: Option<Value>) -> Result<Reply, AppError> {
    let settings = s.settings.lock().unwrap().clone();
    s.net.request(&settings, &method, &path, body).await
}

#[tauri::command]
pub fn ha_connect(app: AppHandle, s: Sh<'_>) -> Result<(), AppError> {
    let settings = s.settings.lock().unwrap().clone();
    s.net.ha_connect(app, &settings)
}

#[tauri::command]
pub fn ha_send(s: Sh<'_>, text: String) -> Result<(), AppError> {
    s.net.ha_send(text)
}

#[tauri::command]
pub fn ha_close(s: Sh<'_>) {
    s.net.ha_close()
}

/// Street name for a position (OpenStreetMap Nominatim).
#[tauri::command]
pub async fn geocode(s: Sh<'_>, lat: f64, lon: f64, parked: bool) -> Result<Option<String>, ()> {
    Ok(s.geo.lookup(lat, lon, parked).await)
}

#[tauri::command]
pub fn notify(app: AppHandle, title: String, body: String) {
    let _ = app.notification().builder().title(title).body(body).show();
}

#[tauri::command]
pub fn open_url(app: AppHandle, url: String) -> Result<(), AppError> {
    if !(url.starts_with("https://") || url.starts_with("http://")) {
        return Err(AppError::new("bad_url", "Only web links can be opened."));
    }
    app.opener().open_url(url, None::<&str>).map_err(|e| AppError::new("io", e.to_string()))
}

#[tauri::command]
pub fn history_load(s: Sh<'_>, backend: String) -> Result<String, AppError> {
    history::load(&s.config_dir, &backend, now_secs())
}

#[tauri::command]
pub fn history_append(s: Sh<'_>, backend: String, record: Value) -> Result<(), AppError> {
    history::append(&s.config_dir, &backend, &record)
}

#[tauri::command]
pub fn set_tray(app: AppHandle, value: Option<u16>, color: [u8; 3], tooltip: String) {
    tray::set(&app, value, color, &tooltip);
}
