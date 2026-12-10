//! Battery history for Tessie and Teslemetry, which (unlike Home Assistant) keep none we can read.
//! One JSON record per line, `{"t": unix_seconds, "b": percent, "c": charging_state}`, in
//! `history-<source>.jsonl` next to the settings. A year of records is kept.

use std::{
    io::Write,
    path::{Path, PathBuf},
};

use crate::error::AppError;

const KEEP_SECS: u64 = 365 * 86_400;
const MAX_LINES: usize = 50_000;

fn path(dir: &Path, source: &str) -> Result<PathBuf, AppError> {
    if !["tessie", "teslemetry"].contains(&source) {
        return Err(AppError::new("bad_source", "No local history for this data source."));
    }
    Ok(dir.join(format!("history-{source}.jsonl")))
}

/// Records at or after `cutoff`, at most `max` of the newest. Lines that aren't records are dropped.
fn prune(text: &str, cutoff: u64, max: usize) -> Vec<&str> {
    let kept: Vec<&str> = text
        .lines()
        .filter(|l| {
            serde_json::from_str::<serde_json::Value>(l).ok().and_then(|v| v["t"].as_f64()).is_some_and(|t| t >= cutoff as f64)
        })
        .collect();
    kept[kept.len().saturating_sub(max)..].to_vec()
}

/// The kept records, one per line; rewrites the file when anything was pruned.
pub fn load(dir: &Path, source: &str, now: u64) -> Result<String, AppError> {
    let p = path(dir, source)?;
    let Ok(text) = std::fs::read_to_string(&p) else { return Ok(String::new()) };
    let kept = prune(&text, now.saturating_sub(KEEP_SECS), MAX_LINES);
    let out = kept.join("\n");
    if kept.len() != text.lines().count() {
        std::fs::write(&p, if out.is_empty() { String::new() } else { format!("{out}\n") }).map_err(|e| AppError::new("io", e.to_string()))?;
    }
    Ok(out)
}

pub fn append(dir: &Path, source: &str, record: &serde_json::Value) -> Result<(), AppError> {
    if record.get("t").and_then(|t| t.as_f64()).is_none() {
        return Err(AppError::new("bad_record", "History record needs a time."));
    }
    let io = |e: std::io::Error| AppError::new("io", e.to_string());
    let mut f = std::fs::OpenOptions::new().create(true).append(true).open(path(dir, source)?).map_err(io)?;
    writeln!(f, "{record}").map_err(io)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn prune_drops_old_and_junk_and_caps() {
        let text = "{\"t\":5,\"b\":50}\nnot json\n{\"t\":10,\"b\":60}\n{\"t\":20,\"b\":70}\n";
        assert_eq!(prune(text, 10, 100), vec!["{\"t\":10,\"b\":60}", "{\"t\":20,\"b\":70}"]);
        assert_eq!(prune(text, 0, 1), vec!["{\"t\":20,\"b\":70}"]);
    }

    #[test]
    fn only_cloud_sources_have_a_file() {
        assert!(path(Path::new("."), "ha").is_err());
        assert!(path(Path::new("."), "../x").is_err());
        assert!(path(Path::new("."), "tessie").is_ok());
    }
}
