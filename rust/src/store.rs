//! Paths, app log file, saved config file and small text helpers used by the
//! Rust edition.  Formats match the Swift app so both editions can share the
//! same files.

use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;
use std::time::{SystemTime, UNIX_EPOCH};

use crate::models::HoriConfig;

pub static LOG_QUIET: AtomicBool = AtomicBool::new(false);
static LOG_LOCK: Mutex<()> = Mutex::new(());

pub fn home_dir() -> PathBuf {
    PathBuf::from(std::env::var("HOME").unwrap_or_else(|_| "/".into()))
}

pub fn env_override(name: &str) -> Option<String> {
    std::env::var(name).ok().filter(|v| !v.is_empty())
}

/// HORIDRIVER_SUPPORT_DIR lets tests use an isolated state folder.
pub fn support_dir() -> PathBuf {
    match env_override("HORIDRIVER_SUPPORT_DIR") {
        Some(o) => PathBuf::from(o),
        None => home_dir().join("Library/Application Support/HORIDriverTool"),
    }
}

pub fn logs_dir() -> PathBuf {
    home_dir().join("Library/Logs")
}

pub fn log_file() -> PathBuf {
    logs_dir().join("HORIDriverTool.log")
}

pub fn config_file() -> PathBuf {
    support_dir().join("config.json")
}

pub fn update_state_file() -> PathBuf {
    support_dir().join("update_state.json")
}

pub fn staging_dir() -> PathBuf {
    support_dir().join("Update")
}

pub fn now_unix() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0)
}

fn timestamp() -> String {
    unsafe {
        let now = libc::time(std::ptr::null_mut());
        let mut tm: libc::tm = std::mem::zeroed();
        libc::localtime_r(&now, &mut tm);
        let ms = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.subsec_millis())
            .unwrap_or(0);
        format!(
            "{:04}-{:02}-{:02} {:02}:{:02}:{:02}.{:03}",
            tm.tm_year + 1900,
            tm.tm_mon + 1,
            tm.tm_mday,
            tm.tm_hour,
            tm.tm_min,
            tm.tm_sec,
            ms
        )
    }
}

/// ISO-8601 UTC timestamp, the date format of update_state.json.
pub fn iso8601_utc(unix: f64) -> String {
    unsafe {
        let secs = unix as libc::time_t;
        let mut tm: libc::tm = std::mem::zeroed();
        libc::gmtime_r(&secs, &mut tm);
        format!(
            "{:04}-{:02}-{:02}T{:02}:{:02}:{:02}Z",
            tm.tm_year + 1900,
            tm.tm_mon + 1,
            tm.tm_mday,
            tm.tm_hour,
            tm.tm_min,
            tm.tm_sec
        )
    }
}

pub fn parse_iso8601(s: &str) -> Option<f64> {
    let s = s.trim();
    if s.len() < 20 || !s.ends_with('Z') {
        return None;
    }
    let year: i32 = s[0..4].parse().ok()?;
    let month: i32 = s[5..7].parse().ok()?;
    let day: i32 = s[8..10].parse().ok()?;
    let hour: i32 = s[11..13].parse().ok()?;
    let minute: i32 = s[14..16].parse().ok()?;
    let second: i32 = s[17..19].parse().ok()?;
    unsafe {
        let mut tm: libc::tm = std::mem::zeroed();
        tm.tm_year = year - 1900;
        tm.tm_mon = month - 1;
        tm.tm_mday = day;
        tm.tm_hour = hour;
        tm.tm_min = minute;
        tm.tm_sec = second;
        let t = libc::timegm(&mut tm);
        if t < 0 {
            None
        } else {
            Some(t as f64)
        }
    }
}

// MARK: - App log

pub fn setup_log() {
    let _ = fs::create_dir_all(logs_dir());
    let file = log_file();
    if let Ok(meta) = fs::metadata(&file) {
        if meta.len() > 1_500_000 {
            let tail = read_log_tail(400_000);
            let _ = fs::write(&file, tail);
        }
    }
}

pub fn log_message(message: &str, source: &str) {
    if LOG_QUIET.load(Ordering::Relaxed) {
        return;
    }
    let _guard = LOG_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let line = format!("[{}] [{}] {}\n", timestamp(), source, message);
    if !logs_dir().exists() {
        let _ = fs::create_dir_all(logs_dir());
    }
    // O_APPEND makes every write atomic at end-of-file, so the app and the
    // background agent (separate processes) cannot overwrite each other.
    match OpenOptions::new()
        .create(true)
        .append(true)
        .mode(0o644)
        .open(log_file())
    {
        Ok(mut f) => {
            let _ = f.write_all(line.as_bytes());
        }
        Err(_) => {}
    }
}

pub fn app_log(message: &str) {
    log_message(message, "app");
}

pub fn agent_log(message: &str) {
    log_message(message, "agent");
}

pub fn read_log_tail(max_bytes: usize) -> String {
    match fs::read(log_file()) {
        Ok(data) => {
            if data.len() <= max_bytes {
                String::from_utf8_lossy(&data).into_owned()
            } else {
                String::from_utf8_lossy(&data[data.len() - max_bytes..]).into_owned()
            }
        }
        Err(_) => String::new(),
    }
}

// MARK: - Saved settings (config.json)

pub fn save_config(config: &HoriConfig) -> bool {
    let result = (|| -> std::io::Result<()> {
        let dir = support_dir();
        fs::create_dir_all(&dir)?;
        let json = serde_json::to_string_pretty(config).unwrap_or_default();
        let tmp = dir.join("config.json.tmp");
        fs::write(&tmp, json.as_bytes())?;
        fs::rename(&tmp, config_file())?;
        Ok(())
    })();
    match result {
        Ok(()) => true,
        Err(e) => {
            log_message(&format!("Could not save config file: {}", e), "app");
            false
        }
    }
}

pub fn load_config() -> Option<HoriConfig> {
    let data = fs::read(config_file()).ok()?;
    let cfg: HoriConfig = serde_json::from_slice(&data).ok()?;
    Some(cfg.sanitized())
}

/// Content signature so the agent notices saves without re-applying on
/// every poll (re-applying would overwrite an unsaved preview in the app).
pub fn load_config_with_signature() -> Option<(HoriConfig, String)> {
    let data = fs::read(config_file()).ok()?;
    let cfg: HoriConfig = serde_json::from_slice(&data).ok()?;
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for b in &data {
        hash ^= *b as u64;
        hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
    Some((cfg.sanitized(), format!("{:x}", hash)))
}

/// Cheap stamp (modification time + size) for a config file that exists but
/// could not be decoded.
pub fn config_file_stamp() -> Option<String> {
    let meta = fs::metadata(config_file()).ok()?;
    let mod_s = meta
        .modified()
        .ok()?
        .duration_since(UNIX_EPOCH)
        .ok()?
        .as_secs();
    Some(format!("{}-{}", mod_s, meta.len()))
}

// MARK: - Plists and shell text helpers

/// Read one `<string>` value from an XML property list.
pub fn plist_string(path: &Path, key: &str) -> Option<String> {
    let text = fs::read_to_string(path).ok()?;
    plist_string_from_text(&text, key)
}

pub fn plist_string_from_text(text: &str, key: &str) -> Option<String> {
    let k = format!("<key>{}</key>", key);
    let i = text.find(&k)? + k.len();
    let rest = &text[i..];
    let s = rest.find("<string>")? + "<string>".len();
    let e = rest[s..].find("</string>")? + s;
    Some(rest[s..e].trim().to_string())
}

/// The version written in the app bundle's Info.plist (Bundle.main equivalent).
pub fn bundle_version() -> String {
    bundle_info("CFBundleShortVersionString").unwrap_or_else(|| env!("CARGO_PKG_VERSION").to_string())
}

/// Path of `Contents/Info.plist` for the running executable, when inside a bundle.
pub fn bundle_info_plist() -> Option<PathBuf> {
    let exe = std::env::current_exe().ok()?;
    let p = exe.parent()?.parent()?.join("Info.plist");
    if p.exists() {
        Some(p)
    } else {
        None
    }
}

pub fn bundle_info(key: &str) -> Option<String> {
    let p = bundle_info_plist()?;
    plist_string(&p, key)
}

/// Directory with the app's `Contents/Resources`.
pub fn bundle_resources_dir() -> Option<PathBuf> {
    let exe = std::env::current_exe().ok()?;
    let p = exe.parent()?.parent()?.join("Resources");
    if p.exists() {
        Some(p)
    } else {
        None
    }
}

pub fn bundle_path() -> String {
    std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().and_then(|c| c.parent()).map(|b| b.to_path_buf()))
        .map(|p| p.to_string_lossy().into_owned())
        .unwrap_or_default()
}

pub fn shell_quote(s: &str) -> String {
    format!("'{}'", s.replace('\'', "'\\''"))
}

/// Escape text for use inside an AppleScript double-quoted string literal.
pub fn apple_script_literal(text: &str) -> String {
    format!("\"{}\"", text.replace('\\', "\\\\").replace('"', "\\\""))
}

/// Write a temporary root shell script with owner-only permissions.
pub fn write_private_script(script: &str, path: &Path) -> std::io::Result<()> {
    use std::os::unix::fs::PermissionsExt;
    fs::write(path, script.as_bytes())?;
    fs::set_permissions(path, fs::Permissions::from_mode(0o700))?;
    Ok(())
}

/// Run an AppleScript through osascript.  Returns (status, output); status -1
/// means the process could not start.
pub fn run_osascript(script: &str) -> (i32, String) {
    match std::process::Command::new("/usr/bin/osascript")
        .arg("-e")
        .arg(script)
        .output()
    {
        Ok(out) => {
            let mut text = String::from_utf8_lossy(&out.stdout).into_owned();
            let err = String::from_utf8_lossy(&out.stderr).into_owned();
            if !err.trim().is_empty() {
                text.push_str(&err);
            }
            (out.status.code().unwrap_or(-1), text)
        }
        Err(e) => (-1, format!("could not run osascript: {}", e)),
    }
}

pub fn temp_dir() -> PathBuf {
    std::env::temp_dir()
}
