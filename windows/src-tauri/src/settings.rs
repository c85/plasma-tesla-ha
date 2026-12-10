//! Settings file (`settings.json` in the app config folder). Field names are camelCase on disk and in the
//! panel, matching the Plasma widget's config keys.

use serde::{Deserialize, Serialize};
use std::path::Path;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(default, rename_all = "camelCase")]
pub struct Settings {
    /// "ha" | "tessie" | "teslemetry" | "demo" (made-up car, no account)
    pub backend: String,
    pub ha_url: String,
    /// HA entity prefix (`my_car` for `sensor.my_car_battery_level`); empty = find the car automatically.
    pub vehicle_prefix: String,
    /// Tessie / Teslemetry VIN; empty = first car on the account.
    pub vehicle_id: String,
    /// Tessie / Teslemetry home location as decimal strings; empty = not set. HA uses its home zone.
    pub home_lat: String,
    pub home_lon: String,
    pub paint_color: String,
    pub use_render: bool,
    pub car_model: String,
    pub paint_code: String,
    pub trim_code: String,
    pub wheel_code: String,
    pub interior_code: String,
    pub panel_show_range: bool,
    pub show_map: bool,
    /// Home electricity price per kWh.
    pub electricity_rate: f64,
    pub currency: String,
    /// Metres from home within which the garage (HomeLink) button shows.
    pub homelink_radius: u32,
    pub confirm_unlock: bool,
    pub notify_charge_done: bool,
    pub notify_left_open: bool,
    pub notify_hot_cabin: bool,
    pub notify_driving: bool,
    /// °F, whatever the car's units.
    pub hot_cabin_threshold: i32,
    pub autostart: bool,
    /// "system" (follow Windows) | "light" | "dark": the panel's sun/moon button and Settings.
    pub appearance: String,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            backend: "ha".into(),
            ha_url: String::new(),
            vehicle_prefix: String::new(),
            vehicle_id: String::new(),
            home_lat: String::new(),
            home_lon: String::new(),
            paint_color: "#5f6266".into(),
            use_render: true,
            car_model: "my".into(),
            paint_code: String::new(),
            trim_code: String::new(),
            wheel_code: String::new(),
            interior_code: String::new(),
            panel_show_range: false,
            show_map: true,
            electricity_rate: 0.15,
            currency: "$".into(),
            homelink_radius: 300,
            confirm_unlock: true,
            notify_charge_done: true,
            notify_left_open: true,
            notify_hot_cabin: true,
            notify_driving: true,
            hot_cabin_threshold: 105,
            autostart: false,
            appearance: "system".into(),
        }
    }
}

const BACKENDS: &[&str] = &["ha", "tessie", "teslemetry", "demo"];
const MODELS: &[&str] = &["my", "m3", "ms", "mx"];

impl Settings {
    /// Repair anything a hand-edited file could break. The HA URL decides where the token is sent,
    /// so it must be plain http(s); option codes go into an image URL, so they are letters and digits only.
    pub fn sanitized(mut self) -> Self {
        let d = Settings::default();
        if !BACKENDS.contains(&self.backend.as_str()) {
            self.backend = d.backend;
        }
        self.ha_url = self.ha_url.trim().trim_end_matches('/').to_string();
        if !(self.ha_url.starts_with("http://") || self.ha_url.starts_with("https://")) {
            self.ha_url.clear();
        }
        self.vehicle_prefix = self.vehicle_prefix.trim().to_string();
        self.vehicle_id = self.vehicle_id.trim().to_string();
        let coord = |s: &str| s.trim().parse::<f64>().ok().filter(|v| v.is_finite());
        match (coord(&self.home_lat), coord(&self.home_lon)) {
            (Some(la), Some(lo)) if la.abs() <= 90.0 && lo.abs() <= 180.0 => {
                self.home_lat = la.to_string();
                self.home_lon = lo.to_string();
            }
            _ => {
                self.home_lat.clear();
                self.home_lon.clear();
            }
        }
        let hex = self.paint_color.len() == 7 && self.paint_color.starts_with('#') && self.paint_color[1..].chars().all(|c| c.is_ascii_hexdigit());
        if !hex {
            self.paint_color = d.paint_color;
        }
        if !MODELS.contains(&self.car_model.as_str()) {
            self.car_model = d.car_model;
        }
        for code in [&mut self.paint_code, &mut self.trim_code, &mut self.wheel_code, &mut self.interior_code] {
            *code = code.chars().filter(char::is_ascii_alphanumeric).take(12).collect::<String>().to_ascii_uppercase();
        }
        if !self.electricity_rate.is_finite() {
            self.electricity_rate = d.electricity_rate;
        }
        self.electricity_rate = self.electricity_rate.clamp(0.0, 2.0);
        self.currency = self.currency.trim().chars().take(4).collect();
        self.homelink_radius = self.homelink_radius.clamp(50, 2000);
        self.hot_cabin_threshold = self.hot_cabin_threshold.clamp(80, 140);
        if !["system", "light", "dark"].contains(&self.appearance.as_str()) {
            self.appearance = d.appearance;
        }
        self
    }
}

pub fn load(dir: &Path) -> Settings {
    std::fs::read_to_string(dir.join("settings.json"))
        .ok()
        .and_then(|s| serde_json::from_str::<Settings>(&s).ok())
        .unwrap_or_default()
        .sanitized()
}

pub fn save(dir: &Path, s: &Settings) -> std::io::Result<()> {
    std::fs::create_dir_all(dir)?;
    let json = serde_json::to_string_pretty(s).map_err(std::io::Error::other)?;
    std::fs::write(dir.join("settings.json"), json)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sanitize_repairs_bad_values() {
        let s = Settings {
            backend: "nope".into(),
            ha_url: " http://ha.local:8123/ ".into(),
            home_lat: "abc".into(),
            home_lon: "4.5".into(),
            paint_color: "red".into(),
            car_model: "cybertruck".into(),
            paint_code: "pn01&x=1".into(),
            electricity_rate: f64::NAN,
            homelink_radius: 5,
            hot_cabin_threshold: 500,
            appearance: "purple".into(),
            ..Default::default()
        }
        .sanitized();
        assert_eq!(s.backend, "ha");
        assert_eq!(s.ha_url, "http://ha.local:8123");
        assert_eq!((s.home_lat.as_str(), s.home_lon.as_str()), ("", ""));
        assert_eq!(s.paint_color, "#5f6266");
        assert_eq!(s.car_model, "my");
        assert_eq!(s.paint_code, "PN01X1");
        assert_eq!(s.electricity_rate, 0.15);
        assert_eq!(s.homelink_radius, 50);
        assert_eq!(s.hot_cabin_threshold, 140);
        assert_eq!(s.appearance, "system");
    }

    #[test]
    fn ha_url_must_be_http() {
        let s = Settings { ha_url: "file:///c:/x".into(), ..Default::default() }.sanitized();
        assert_eq!(s.ha_url, "");
    }

    #[test]
    fn partial_json_fills_defaults() {
        let s: Settings = serde_json::from_str(r#"{"backend": "tessie", "homeLat": "37.4"}"#).unwrap();
        assert_eq!(s.backend, "tessie");
        assert_eq!(s.home_lat, "37.4");
        assert!(s.notify_hot_cabin);
    }
}
