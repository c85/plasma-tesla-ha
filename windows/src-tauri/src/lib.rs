mod commands;
mod creds;
mod error;
mod geocode;
mod history;
mod net;
mod settings;
mod tray;
mod trayicon;

use std::{
    path::PathBuf,
    sync::{atomic::AtomicU64, Arc, Mutex},
};

use tauri::Manager;
use tauri_plugin_autostart::MacosLauncher;

pub struct Shared {
    pub settings: Mutex<settings::Settings>,
    pub config_dir: PathBuf,
    pub net: net::Net,
    pub geo: geocode::Geocoder,
    pub last_blur_ms: AtomicU64,
}

pub fn run() {
    tauri::Builder::default()
        // A second launch just opens the panel of the running instance.
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| tray::show_panel(app, None)))
        .plugin(tauri_plugin_notification::init())
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_autostart::init(MacosLauncher::LaunchAgent, None))
        .setup(|app| {
            let dir = app.path().app_config_dir()?;
            std::fs::create_dir_all(&dir)?;
            let shared = Arc::new(Shared {
                settings: Mutex::new(settings::load(&dir)),
                config_dir: dir,
                net: net::Net::new(),
                geo: geocode::Geocoder::new(),
                last_blur_ms: AtomicU64::new(0),
            });
            app.manage(shared.clone());
            tray::build(app.handle())?;
            tray::attach_panel_behavior(app.handle(), shared);
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            commands::get_settings,
            commands::save_settings,
            commands::has_token,
            commands::save_token,
            commands::clear_token,
            commands::api,
            commands::ha_connect,
            commands::ha_send,
            commands::ha_close,
            commands::geocode,
            commands::notify,
            commands::open_url,
            commands::history_load,
            commands::history_append,
            commands::set_tray,
        ])
        .run(tauri::generate_context!())
        .expect("error while running Tesla Status");
}
