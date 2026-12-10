//! Reverse geocoding via OpenStreetMap Nominatim, cached by rounded coordinates.
//! Sends only coordinates and a generic app User-Agent.

use std::{collections::HashMap, sync::Mutex, time::Duration};

use serde_json::Value;

pub struct Geocoder {
    http: reqwest::Client,
    cache: Mutex<HashMap<(i64, i64, bool), Option<String>>>,
}

impl Geocoder {
    pub fn new() -> Self {
        let http = reqwest::Client::builder()
            .use_rustls_tls()
            .timeout(Duration::from_secs(10))
            .user_agent("tesla-status/2.2 (Windows tray app)")
            .build()
            .expect("failed to build HTTP client");
        Self { http, cache: Mutex::new(HashMap::new()) }
    }

    /// Parked cars get ~10 m resolution and a house number; moving cars ~100 m and street only.
    pub async fn lookup(&self, lat: f64, lon: f64, parked: bool) -> Option<String> {
        let scale = if parked { 1e4 } else { 1e3 };
        let key = ((lat * scale).round() as i64, (lon * scale).round() as i64, parked);
        if let Some(hit) = self.cache.lock().unwrap().get(&key) {
            return hit.clone();
        }
        let result = self.fetch(lat, lon, parked).await;
        let mut cache = self.cache.lock().unwrap();
        if cache.len() > 500 {
            cache.clear();
        }
        // Cache successes only, so a transient failure is retried on the next tick.
        if result.is_some() {
            cache.insert(key, result.clone());
        }
        result
    }

    async fn fetch(&self, lat: f64, lon: f64, parked: bool) -> Option<String> {
        let resp = self
            .http
            .get("https://nominatim.openstreetmap.org/reverse")
            .query(&[
                ("format", "jsonv2"),
                ("addressdetails", "1"),
                ("zoom", if parked { "18" } else { "16" }),
                ("lat", &lat.to_string()),
                ("lon", &lon.to_string()),
            ])
            .send()
            .await
            .ok()?;
        if !resp.status().is_success() {
            return None;
        }
        let v: Value = resp.json().await.ok()?;
        format_address(v.get("address")?, parked)
    }
}

/// Countries that write the house number before the street name.
const NUMBER_FIRST: &[&str] = &["us", "ca", "gb", "au", "nz", "ie", "za", "in", "sg"];

pub fn format_address(a: &Value, parked: bool) -> Option<String> {
    let s = |k: &str| a.get(k).and_then(Value::as_str).filter(|x| !x.is_empty());
    let road = s("road").or_else(|| s("pedestrian")).or_else(|| s("path")).or_else(|| s("footway"));
    let place = s("city").or_else(|| s("town")).or_else(|| s("village")).or_else(|| s("suburb")).or_else(|| s("hamlet"));
    let Some(road) = road else {
        return place.map(str::to_string);
    };
    let street = match (parked, s("house_number")) {
        (true, Some(n)) if NUMBER_FIRST.contains(&s("country_code").unwrap_or("")) => format!("{n} {road}"),
        (true, Some(n)) => format!("{road} {n}"),
        _ => road.to_string(),
    };
    Some(match place {
        Some(p) if !parked => format!("{street}, {p}"),
        _ => street,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn number_first_in_us_last_in_nl() {
        let us = json!({"road": "Main St", "house_number": "12", "country_code": "us", "city": "Springfield"});
        let nl = json!({"road": "Kerkstraat", "house_number": "12", "country_code": "nl", "city": "Utrecht"});
        assert_eq!(format_address(&us, true).as_deref(), Some("12 Main St"));
        assert_eq!(format_address(&nl, true).as_deref(), Some("Kerkstraat 12"));
    }

    #[test]
    fn driving_shows_street_and_place_without_number() {
        let nl = json!({"road": "Kerkstraat", "house_number": "12", "country_code": "nl", "city": "Utrecht"});
        assert_eq!(format_address(&nl, false).as_deref(), Some("Kerkstraat, Utrecht"));
    }

    #[test]
    fn falls_back_to_place_when_no_road() {
        let a = json!({"village": "Smallville"});
        assert_eq!(format_address(&a, true).as_deref(), Some("Smallville"));
    }
}
