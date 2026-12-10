//! API tokens in Windows Credential Manager, one per data source. Never written to the settings file
//! and never handed to the panel: `net.rs` adds them to requests.

use crate::error::AppError;

const SERVICE: &str = "tesla-status";

/// Data sources that use a token ("demo" needs none).
pub const SOURCES: &[&str] = &["ha", "tessie", "teslemetry"];

fn entry(source: &str) -> Result<keyring::Entry, AppError> {
    if !SOURCES.contains(&source) {
        return Err(AppError::new("bad_source", "Unknown data source."));
    }
    keyring::Entry::new(SERVICE, source).map_err(|e| AppError::new("credstore", e.to_string()))
}

pub fn load(source: &str) -> Option<String> {
    entry(source).ok()?.get_password().ok().filter(|t| !t.is_empty())
}

pub fn save(source: &str, token: &str) -> Result<(), AppError> {
    entry(source)?.set_password(token).map_err(|e| AppError::new("credstore", e.to_string()))
}

pub fn clear(source: &str) -> Result<(), AppError> {
    match entry(source)?.delete_credential() {
        Ok(()) | Err(keyring::Error::NoEntry) => Ok(()),
        Err(e) => Err(AppError::new("credstore", e.to_string())),
    }
}
