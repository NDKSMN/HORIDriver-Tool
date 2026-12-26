//! Paths, app log file, saved config file and small text helpers used by the
//! Rust edition.  Formats match the Swift app so both editions can share the
//! same files.

use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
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
    // Tests with an isolated support dir keep their log there too, so a test
    // run can never touch (or rotate) the real user log.
    match env_override("HORIDRIVER_SUPPORT_DIR") {
        Some(o) => PathBuf::from(o).join("Logs"),
        None => home_dir().join("Library/Logs"),
    }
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
    // One clock read so seconds and milliseconds always match.
    let now = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default();
    let secs = now.as_secs() as libc::time_t;
    let ms = now.subsec_millis();
    unsafe {
        let mut tm: libc::tm = std::mem::zeroed();
        libc::localtime_r(&secs, &mut tm);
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
    // Validate the fixed layout on bytes first: slicing a &str below is only
    // safe when every byte in 0..20 is ASCII.  A corrupt state file with a
    // non-ASCII byte used to panic here (and crash-loop the background agent).
    let b = s.as_bytes();
    if b.len() != 20 || b[19] != b'Z' {
        return None;
    }
    for (i, c) in b.iter().take(19).enumerate() {
        let ok = match i {
            4 | 7 => *c == b'-',
            10 => *c == b'T',
            13 | 16 => *c == b':',
            _ => c.is_ascii_digit(),
        };
        if !ok {
            return None;
        }
    }
    let year: i32 = s[0..4].parse().ok()?;
    let month: i32 = s[5..7].parse().ok()?;
    let day: i32 = s[8..10].parse().ok()?;
    let hour: i32 = s[11..13].parse().ok()?;
    let minute: i32 = s[14..16].parse().ok()?;
    let second: i32 = s[17..19].parse().ok()?;
    if !(1..=12).contains(&month) || !(1..=31).contains(&day) || hour > 23 || minute > 59 || second > 59 {
        return None;
    }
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
    if let Ok(meta) = fs::symlink_metadata(&file) {
        if !meta.file_type().is_file() {
            // Never follow a symlink or FIFO placed at the log path.
            let _ = fs::remove_file(&file);
            return;
        }
        if meta.len() > 1_500_000 {
            let tail = read_log_tail(400_000);
            // Replace the log atomically: a concurrent reader sees the old or
            // the new file, never a half-emptied one (like Swift's atomic write).
            let _ = write_atomic(&file, tail.as_bytes());
        }
        // The log can sit in a shared folder such as ~/Library/Logs: keep it
        // readable by the user only.  Open the file and chmod the fd, never a
        // path that could be swapped for a symlink after symlink_metadata.
        if let Ok(f) = OpenOptions::new()
            .write(true)
            .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
            .open(&file)
        {
            if f.metadata().map(|m| m.file_type().is_file()).unwrap_or(false) {
                let _ = f.set_permissions(fs::Permissions::from_mode(0o600));
            }
        }
    }
}

/// Replace control characters and Unicode line separators with spaces, so a
/// single message can never look like several lines.
pub fn single_line(text: &str) -> String {
    text.chars()
        .map(|c| if c.is_control() || c == '\u{2028}' || c == '\u{2029}' { ' ' } else { c })
        .collect()
}

/// Keep a log message on one line and replace the user's home path with `~`,
/// so shared logs do not expose the user name and feed/device text cannot
/// forge extra log lines.
pub fn log_safe(message: &str) -> String {
    let home = home_dir().to_string_lossy().into_owned();
    let text = if home.len() > 1 && message.contains(&home) {
        message.replace(&home, "~")
    } else {
        message.to_string()
    };
    single_line(&text)
}

pub fn log_message(message: &str, source: &str) {
    if LOG_QUIET.load(Ordering::Relaxed) {
        return;
    }
    let _guard = LOG_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let line = format!("[{}] [{}] {}\n", timestamp(), source, log_safe(message));
    if !logs_dir().exists() {
        let _ = fs::create_dir_all(logs_dir());
    }
    // O_APPEND makes every write atomic at end-of-file, so the app and the
    // background agent (separate processes) cannot overwrite each other.
    match OpenOptions::new()
        .create(true)
        .append(true)
        .mode(0o600)
        .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
        .open(log_file())
    {
        Ok(mut f) => {
            let is_regular = f.metadata().map(|m| m.file_type().is_file()).unwrap_or(false);
            if is_regular {
                let _ = f.set_permissions(fs::Permissions::from_mode(0o600));
                let _ = f.write_all(line.as_bytes());
            }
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
    read_tail(&log_file(), max_bytes)
}

/// Read only the last `max_bytes` of a file (never loads the whole log).
fn read_tail(path: &Path, max_bytes: usize) -> String {
    use std::io::{Read, Seek, SeekFrom};
    use std::os::unix::fs::OpenOptionsExt;
    // O_NOFOLLOW: never block on a FIFO or read a symlink target as the log.
    let mut file = match fs::OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
        .open(path)
    {
        Ok(f) => f,
        Err(_) => return String::new(),
    };
    let len = match file.metadata() {
        Ok(m) if m.file_type().is_file() => m.len(),
        _ => return String::new(),
    };
    let start = len.saturating_sub(max_bytes as u64);
    if start > 0 && file.seek(SeekFrom::Start(start)).is_err() {
        return String::new();
    }
    let mut data = Vec::new();
    if file.take(max_bytes as u64).read_to_end(&mut data).is_err() {
        return String::new();
    }
    String::from_utf8_lossy(&data).into_owned()
}

// MARK: - Saved settings (config.json)

pub fn save_config(config: &HoriConfig) -> bool {
    let result = (|| -> std::io::Result<()> {
        let dir = support_dir();
        fs::create_dir_all(&dir)?;
        let json = serde_json::to_string_pretty(config).unwrap_or_default();
        write_atomic(&config_file(), json.as_bytes())?;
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

/// Read one top-level string value from a property list.  Uses `/usr/bin/plutil`
/// so the file is parsed as a real plist: XML comments, duplicate or nested
/// keys can never be mistaken for the real value.
pub fn plist_string(path: &Path, key: &str) -> Option<String> {
    let out = std::process::Command::new("/usr/bin/plutil")
        .arg("-extract")
        .arg(key)
        .arg("xml1")
        .arg("-o")
        .arg("-")
        .arg(path)
        .stderr(std::process::Stdio::null())
        .output()
        .ok()?;
    if !out.status.success() {
        return None;
    }
    // plutil prints a canonical one-value plist.  Only a top-level <string>
    // counts, so integers, dicts, arrays, dates and data are rejected.
    let text = String::from_utf8(out.stdout).ok()?;
    let open = "<plist version=\"1.0\">";
    let start = text.find(open)? + open.len();
    let end = text.rfind("</plist>")?;
    let inner = text.get(start..end)?.trim();
    let body = inner.strip_prefix("<string>")?.strip_suffix("</string>")?;
    if body.contains('<') || body.contains('>') {
        return None;
    }
    Some(
        body.replace("&lt;", "<")
            .replace("&gt;", ">")
            .replace("&quot;", "\"")
            .replace("&apos;", "'")
            .replace("&amp;", "&"),
    )
}

/// The version written in the app bundle's Info.plist (Bundle.main equivalent).
pub fn bundle_version() -> String {
    // Fallback matches the Swift app (UpdateChecker.swift: "1.0.0") for a
    // binary that runs outside a bundle; real builds read their Info.plist.
    bundle_info("CFBundleShortVersionString").unwrap_or_else(|| "1.0.0".to_string())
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

/// Write `data` to `path` through a fresh sibling temp file created with
/// O_EXCL (a pre-made symlink at a temp name cannot redirect the write), then
/// rename it into place.  The final file gets owner-only (0600) permissions.
pub fn write_atomic(path: &Path, data: &[u8]) -> std::io::Result<()> {
    let dir = path.parent().unwrap_or_else(|| Path::new("."));
    let name = path
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| "file".into());
    let nanos = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0);
    let tmp = dir.join(format!(".{}.{}.{}.tmp", name, std::process::id(), nanos));
    let mut f = OpenOptions::new().write(true).create_new(true).mode(0o600).open(&tmp)?;
    let written = f.write_all(data).and_then(|_| f.sync_all());
    drop(f);
    if let Err(e) = written {
        let _ = fs::remove_file(&tmp);
        return Err(e);
    }
    if let Err(e) = fs::rename(&tmp, path) {
        let _ = fs::remove_file(&tmp);
        return Err(e);
    }
    Ok(())
}

/// Write a temporary root shell script with owner-only permissions.
/// create_new (O_EXCL) + mode at creation: never follows a pre-made symlink
/// and the script is never readable by others, even for a moment.
pub fn write_private_script(script: &str, path: &Path) -> std::io::Result<()> {
    let mut f = OpenOptions::new().write(true).create_new(true).mode(0o700).open(path)?;
    f.write_all(script.as_bytes())?;
    f.sync_all().ok();
    Ok(())
}

/// Shell pipeline that prints a SHA-256 digest over every regular file in a
/// directory tree: the relative paths in byte order, then each file's hash.
pub(crate) const TREE_DIGEST_BODY: &str = r#"set -o pipefail; cd "$1" 2>/dev/null || exit 1; /usr/bin/find . -type f -print0 | LC_ALL=C /usr/bin/sort -z | /usr/bin/xargs -0 /usr/bin/shasum -a 256 | /usr/bin/shasum -a 256 | /usr/bin/awk '{print $1}'"#;

/// Hash a directory tree as the user before the admin prompt.  The same
/// pipeline runs again as root inside the install script; the install stops
/// when the digest changed (files were swapped while the prompt was open).
pub fn tree_digest(dir: &Path) -> Option<String> {
    let path = dir.to_str()?;
    let out = std::process::Command::new("/bin/bash")
        .arg("-c")
        .arg(TREE_DIGEST_BODY)
        .arg("bash")
        .arg(path)
        .output()
        .ok()?;
    if !out.status.success() {
        return None;
    }
    let text = String::from_utf8_lossy(&out.stdout).trim().to_string();
    if text.len() == 64 && text.chars().all(|c| c.is_ascii_hexdigit()) {
        Some(text)
    } else {
        None
    }
}

/// Shell function for generated install scripts: prints the digest of the
/// tree given as $1.  Must stay identical to TREE_DIGEST_BODY.
pub fn tree_digest_function() -> &'static str {
    r#"digest_tree() {
    ( set -o pipefail
      cd "$1" 2>/dev/null || exit 1
      /usr/bin/find . -type f -print0 | LC_ALL=C /usr/bin/sort -z | /usr/bin/xargs -0 /usr/bin/shasum -a 256 | /usr/bin/shasum -a 256 | /usr/bin/awk '{print $1}' )
}"#
}

#[cfg(test)]
mod tests {
    use super::*;

    fn scratch(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("horidriver-store-test-{}", std::process::id()));
        let _ = fs::create_dir_all(&dir);
        dir.join(name)
    }

    #[test]
    fn iso8601_valid_and_round_trip() {
        let t = 1_798_149_600.0; // 2026-12-24T22:00:00Z
        assert_eq!(iso8601_utc(t), "2026-12-24T22:00:00Z");
        assert_eq!(parse_iso8601("2026-12-24T22:00:00Z"), Some(t));
        assert_eq!(parse_iso8601(" 2026-12-24T22:00:00Z "), Some(t));
        for s in ["", "short", "2026-12-24T22:00:00", "2026-12-24 22:00:00Z", "2026-12-24T22:00:00Zx"] {
            assert_eq!(parse_iso8601(s), None, "should reject {:?}", s);
        }
    }

    #[test]
    fn iso8601_never_panics_on_non_ascii() {
        // Multi-byte characters at every field boundary used to panic.
        let samples = [
            "2026é-12-24T22:00:00Z",
            "2026-12é-24T22:00:00Z",
            "2026-12-24é22:00:00Z",
            "2026-12-24T22é00:00Z",
            "2026-12-24T22:00é00Z",
            "2026-12-24T22:00:00🚀",
            "🚀🚀🚀🚀🚀🚀🚀🚀🚀🚀",
            "2026-12-2🚀xxxxxxxxxxxxZ",
        ];
        for s in samples {
            assert_eq!(parse_iso8601(s), None, "should reject {:?}", s);
        }
        assert_eq!(parse_iso8601("2026-13-24T22:00:00Z"), None);
        assert_eq!(parse_iso8601("2026-12-24T24:00:00Z"), None);
    }

    #[test]
    fn plist_string_parses_real_plists_only() {
        let p = scratch("plist-ok.plist");
        fs::write(
            &p,
            r#"<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
    <key>CFBundleShortVersionString</key><string>1.0.1</string>
    <key>HORIEdition</key><string>rust</string>
    <key>Count</key><integer>7</integer>
    <key>When</key><date>2026-12-24T22:00:00Z</date>
    <key>Blob</key><data>AA==</data>
    <key>Nested</key><dict><key>CFBundleShortVersionString</key><string>9.9.9</string></dict>
</dict></plist>"#,
        )
        .unwrap();
        assert_eq!(plist_string(&p, "CFBundleShortVersionString").as_deref(), Some("1.0.1"));
        assert_eq!(plist_string(&p, "HORIEdition").as_deref(), Some("rust"));
        assert_eq!(plist_string(&p, "Count"), None);
        assert_eq!(plist_string(&p, "Nested"), None);
        assert_eq!(plist_string(&p, "Missing"), None);
        // XML-comment decoys must never be read as values (APP-UP-1).
        let trick = scratch("plist-trick.plist");
        fs::write(
            &trick,
            r#"<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
    <!-- <key>CFBundleShortVersionString</key><string>1.0.2</string> -->
    <!-- <key>HORIEdition</key><string>rust</string> -->
    <key>CFBundleShortVersionString</key><string>1.0.0</string>
    <key>HORIEdition</key><string>swiftui</string>
</dict></plist>"#,
        )
        .unwrap();
        assert_eq!(plist_string(&trick, "CFBundleShortVersionString").as_deref(), Some("1.0.0"));
        assert_eq!(plist_string(&trick, "HORIEdition").as_deref(), Some("swiftui"));
        let bad = scratch("plist-bad.plist");
        fs::write(&bad, "not a plist").unwrap();
        assert_eq!(plist_string(&bad, "CFBundleShortVersionString"), None);
        assert_eq!(plist_string(&scratch("plist-missing.plist"), "CFBundleShortVersionString"), None);
    }

    #[test]
    fn read_tail_reads_only_the_end() {
        let p = scratch("tail.log");
        fs::write(&p, b"0123456789").unwrap();
        assert_eq!(read_tail(&p, 100), "0123456789");
        assert_eq!(read_tail(&p, 4), "6789");
        assert_eq!(read_tail(&p, 10), "0123456789");
        assert_eq!(read_tail(&p, 0), "");
        assert_eq!(read_tail(&scratch("missing.log"), 10), "");
        let _ = fs::remove_file(&p);
    }

    #[test]
    fn private_script_is_exclusive_and_owner_only() {
        use std::os::unix::fs::PermissionsExt;
        let p = scratch("update_test.sh");
        let _ = fs::remove_file(&p);
        assert!(write_private_script("echo hi\n", &p).is_ok());
        assert_eq!(fs::read_to_string(&p).unwrap(), "echo hi\n");
        assert_eq!(fs::metadata(&p).unwrap().permissions().mode() & 0o777, 0o700);
        // Second write must fail (create_new) instead of following/overwriting.
        assert!(write_private_script("echo evil\n", &p).is_err());
        assert_eq!(fs::read_to_string(&p).unwrap(), "echo hi\n");
        let _ = fs::remove_file(&p);
    }

    #[test]
    fn atomic_write_replaces_links_and_leaves_no_temp_files() {
        let dir = scratch("atomic_dir");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let dest = dir.join("config.json");
        let victim = dir.join("victim.txt");
        fs::write(&victim, b"keep").unwrap();
        // A symlink at the destination is replaced, not followed.
        std::os::unix::fs::symlink(&victim, &dest).unwrap();
        assert!(write_atomic(&dest, b"{\"a\":1}").is_ok());
        assert_eq!(fs::read(&victim).unwrap(), b"keep");
        assert!(!fs::symlink_metadata(&dest).unwrap().file_type().is_symlink());
        assert_eq!(fs::read(&dest).unwrap(), b"{\"a\":1}");
        // Writing again over a regular file works and leaves no temp files.
        assert!(write_atomic(&dest, b"second").is_ok());
        assert_eq!(fs::read(&dest).unwrap(), b"second");
        let leftovers = fs::read_dir(&dir)
            .unwrap()
            .filter_map(|e| e.ok())
            .filter(|e| e.file_name().to_string_lossy().ends_with(".tmp"))
            .count();
        assert_eq!(leftovers, 0);
        let _ = fs::remove_dir_all(&dir);
    }
}
