//! Update checker / installer for the Rust edition.  Same release feed and
//! staging rules as app/UpdateChecker.swift, but this edition downloads the
//! `_Rust` zip asset of every release.

use serde::{Deserialize, Serialize};
use std::fs;
use std::path::PathBuf;
use std::process::Stdio;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use crate::driver;
use crate::models::{compare_versions, is_newer, normalize_version};
use crate::store;
use crate::store::{apple_script_literal, shell_quote};

/// This build is the Rust edition and updates from the `_Rust` package.
pub const EDITION: &str = "rust";

pub struct UpdateConfig;

impl UpdateConfig {
    pub const OWNER: &'static str = "NDKSMN";
    pub const REPO: &'static str = "HORIGIPWeelMacDriver";
    pub const CHECK_INTERVAL: f64 = 4.0 * 60.0 * 60.0;

    pub fn releases_url() -> String {
        if let Some(u) = store::env_override("HORIDRIVER_UPDATE_FEED") {
            return u;
        }
        format!("https://api.github.com/repos/{}/{}/releases/latest", Self::OWNER, Self::REPO)
    }

    pub fn is_configured() -> bool {
        Self::OWNER != "REPLACE_OWNER" && !Self::OWNER.is_empty() || store::env_override("HORIDRIVER_UPDATE_FEED").is_some()
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct ReleaseInfo {
    pub version: String,
    pub tag: String,
    pub name: String,
    pub notes: String,
    pub asset_url: Option<String>,
    pub asset_name: Option<String>,
    pub html_url: Option<String>,
}

/// Field order matches the Swift JSON output (pretty printed, sorted keys).
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct UpdateState {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last_attempt_at: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last_attempt_version: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last_check: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub installed_version: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub staged_version: Option<String>,
}

pub const APP_NAME: &str = "HORIDriver Tool.app";
pub const INSTALLED_APP_PATH: &str = "/Applications/HORIDriver Tool.app";
pub const SUCCESS_MESSAGE: &str = "New updates are installed successfully! Please restart for changes to take effect.";

pub fn staged_app_url() -> PathBuf {
    store::staging_dir().join(APP_NAME)
}
pub fn staged_version_url() -> PathBuf {
    store::staging_dir().join("staged_version.txt")
}
pub fn staged_digest_url() -> PathBuf {
    store::staging_dir().join("staged_digest.txt")
}
pub fn staged_zip_url() -> PathBuf {
    store::staging_dir().join("update.zip")
}

pub fn current_version() -> String {
    normalize_version(&store::bundle_version())
}

// MARK: - State file

pub fn load_state() -> UpdateState {
    match fs::read(store::update_state_file()) {
        Ok(data) => serde_json::from_slice(&data).unwrap_or_default(),
        Err(_) => UpdateState::default(),
    }
}

pub fn save_state(state: &UpdateState) {
    let result = (|| -> std::io::Result<()> {
        fs::create_dir_all(store::support_dir())?;
        let json = serde_json::to_string_pretty(state).unwrap_or_default();
        store::write_atomic(&store::update_state_file(), json.as_bytes())?;
        Ok(())
    })();
    if let Err(e) = result {
        store::agent_log(&format!("Could not save update state: {}", e));
    }
}

fn last_check_time(state: &UpdateState) -> Option<f64> {
    state.last_check.as_deref().and_then(store::parse_iso8601)
}

// MARK: - GitHub release feed

fn is_rust_asset(lower_name: &str) -> bool {
    lower_name.contains("rust")
}

/// Pick the asset for this edition.  The Rust edition uses the `_Rust` zip;
/// the plain SwiftUI zip belongs to the other edition.
pub fn parse_release(data: &[u8]) -> Option<ReleaseInfo> {
    // A saved feed may start with a UTF-8 byte order mark; serde rejects it.
    let data = data.strip_prefix(&[0xEF, 0xBB, 0xBF]).unwrap_or(data);
    let json: serde_json::Value = serde_json::from_slice(data).ok()?;
    let tag = json.get("tag_name")?.as_str()?.to_string();
    let version = normalize_version(&tag);
    if version.is_empty() {
        return None;
    }
    let empty: Vec<serde_json::Value> = Vec::new();
    let assets = json.get("assets").and_then(|a| a.as_array()).unwrap_or(&empty);
    let name_of = |asset: &serde_json::Value| -> String {
        asset.get("name").and_then(|n| n.as_str()).unwrap_or("").to_lowercase()
    };
    let mut chosen: Option<&serde_json::Value> = None;
    if EDITION == "rust" {
        // Prefer the exact asset name before the looser name heuristics, so
        // a decoy that only shares a prefix cannot win.
        chosen = assets.iter().find(|a| name_of(a) == "horidrivertool_rust.zip");
        if chosen.is_none() {
            for asset in assets {
                let name = name_of(asset);
                if name.ends_with(".zip") && (name.contains("horidriver") || name.contains("tool")) && !name.contains("kext") && is_rust_asset(&name) {
                    chosen = Some(asset);
                    break;
                }
            }
        }
        if chosen.is_none() {
            chosen = assets.iter().find(|a| {
                let name = name_of(a);
                name.ends_with(".zip") && !name.contains("kext") && is_rust_asset(&name)
            });
        }
    } else {
        for asset in assets {
            let name = name_of(asset);
            if name.ends_with(".zip") && (name.contains("horidriver") || name.contains("tool")) && !name.contains("kext") && !is_rust_asset(&name) {
                chosen = Some(asset);
                break;
            }
        }
    }
    let asset_url = chosen.and_then(|a| a.get("browser_download_url")).and_then(|u| u.as_str()).map(|s| s.to_string());
    let asset_name = chosen.and_then(|a| a.get("name")).and_then(|u| u.as_str()).map(|s| s.to_string());
    let html_url = json.get("html_url").and_then(|u| u.as_str()).map(|s| s.to_string());
    Some(ReleaseInfo {
        version,
        tag,
        name: json.get("name").and_then(|n| n.as_str()).unwrap_or("").to_string(),
        notes: json.get("body").and_then(|n| n.as_str()).unwrap_or("").to_string(),
        asset_url,
        asset_name,
        html_url,
    })
}

/// Turn a `file://` URL into a local path, percent-decoding `%XX` escapes
/// (Swift's `URL` does the same).  Returns None for non-file URLs.
fn file_url_path(url: &str) -> Option<PathBuf> {
    // Schemes are case-insensitive; byte compare so non-ASCII input is safe.
    let prefix = url.as_bytes().get(..7)?;
    if !prefix.eq_ignore_ascii_case(b"file://") {
        return None;
    }
    let mut rest = &url[7..];
    // Drop `?query` and `#fragment` like `URL` does.
    if let Some(cut) = rest.find(|c| c == '?' || c == '#') {
        rest = &rest[..cut];
    }
    // `file://localhost/tmp/x` means `/tmp/x`.
    {
        let rb = rest.as_bytes();
        if rb.len() > 9 && rb[..9].eq_ignore_ascii_case(b"localhost") && rb[9] == b'/' {
            rest = &rest[9..];
        }
    }
    let bytes = rest.as_bytes();
    let hex = |b: u8| -> Option<u8> {
        match b {
            b'0'..=b'9' => Some(b - b'0'),
            b'a'..=b'f' => Some(b - b'a' + 10),
            b'A'..=b'F' => Some(b - b'A' + 10),
            _ => None,
        }
    };
    let mut out: Vec<u8> = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let (Some(h), Some(l)) = (hex(bytes[i + 1]), hex(bytes[i + 2])) {
                out.push((h << 4) | l);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    use std::os::unix::ffi::OsStringExt;
    Some(PathBuf::from(std::ffi::OsString::from_vec(out)))
}

/// Network URLs must be HTTPS; only the test feed override may use file://.
fn network_url_ok(url: &str) -> bool {
    url.starts_with("https://")
}

pub fn fetch_latest_release() -> Option<ReleaseInfo> {
    let url = UpdateConfig::releases_url();
    if let Some(path) = file_url_path(&url) {
        let data = fs::read(path).ok()?;
        return parse_release(&data);
    }
    if !network_url_ok(&url) {
        return None;
    }
    let out = std::process::Command::new("/usr/bin/curl")
        .args([
            "-q",
            "-fsSL",
            "--proto",
            "=https",
            "--proto-redir",
            "=https",
            "--max-time",
            "25",
            "-H",
            "Accept: application/vnd.github+json",
            "-A",
            &format!("HORIDriverTool/{}", current_version()),
            "--",
            &url,
        ])
        .output()
        .ok()?;
    if !out.status.success() {
        return None;
    }
    parse_release(&out.stdout)
}

// MARK: - Download + staging

pub fn clear_staging() {
    // A stale plain file (or symlink) at the staging path is removed too, so
    // the next download can create the folder (same as Swift's removeItem).
    let dir = store::staging_dir();
    let is_dir = fs::symlink_metadata(&dir).map(|m| m.is_dir()).unwrap_or(false);
    if is_dir {
        let _ = fs::remove_dir_all(&dir);
    } else {
        let _ = fs::remove_file(&dir);
    }
}

/// Download the release zip and unpack the app into the staging folder.
/// Returns Ok(()) on success, or an error text.
pub fn download_and_stage(release: &ReleaseInfo, allow_same_as_current: bool) -> Result<(), String> {
    // A release without a usable asset must not leave an older staged update behind.
    clear_staging();
    let asset_url = release.asset_url.clone().ok_or_else(|| "the release has no .zip asset".to_string())?;
    let asset_label = release.asset_name.clone().unwrap_or_else(|| "asset".to_string());
    store::agent_log(&format!("Downloading update {} from {}", release.version, asset_label));
    fs::create_dir_all(store::staging_dir()).map_err(|e| format!("cannot create staging folder: {}", e))?;

    let result = stage_inner(release, &asset_url, allow_same_as_current);
    if result.is_err() {
        clear_staging();
    }
    result
}

/// True when `path` or any entry below it is a symbolic link.
fn tree_has_link(path: &std::path::Path) -> bool {
    let meta = match fs::symlink_metadata(path) {
        Ok(m) => m,
        Err(_) => return false,
    };
    if meta.file_type().is_symlink() {
        return true;
    }
    if meta.file_type().is_dir() {
        if let Ok(entries) = fs::read_dir(path) {
            for entry in entries.flatten() {
                if tree_has_link(&entry.path()) {
                    return true;
                }
            }
        }
    }
    false
}

/// A staged app version is accepted when it is newer than the running app, or
/// equal to it for a kext-only update (allow_same).  Older releases are
/// rejected: an update must never downgrade the app.
fn version_allowed(staged: &str, current: &str, allow_same: bool) -> bool {
    is_newer(staged, current) || (allow_same && compare_versions(staged, current) == 0)
}

fn stage_inner(release: &ReleaseInfo, asset_url: &str, allow_same_as_current: bool) -> Result<(), String> {
    for name in [APP_NAME, "update.zip", "staged_version.txt", "staged_digest.txt"] {
        let _ = fs::remove_file(store::staging_dir().join(name));
    }
    let zip_url = staged_zip_url();
    if let Some(path) = file_url_path(asset_url) {
        fs::copy(&path, &zip_url).map_err(|e| format!("cannot copy update zip: {}", e))?;
    } else {
        // Only HTTPS: the asset URL comes from the release feed.
        if !network_url_ok(asset_url) {
            return Err("download failed: the update URL is not HTTPS".to_string());
        }
        let status = std::process::Command::new("/usr/bin/curl")
            .args(["-q", "-fsSL", "--proto", "=https", "--proto-redir", "=https", "--max-time", "600", "-o"])
            .arg(&zip_url)
            .arg("--")
            .arg(asset_url)
            .status()
            .map_err(|e| format!("download failed: {}", e))?;
        if !status.success() {
            return Err(format!("download failed: curl exited with {}", status.code().unwrap_or(-1)));
        }
    }

    let unzip = std::process::Command::new("/usr/bin/ditto")
        .arg("-x")
        .arg("-k")
        .arg(&zip_url)
        .arg(store::staging_dir())
        .output()
        .map_err(|e| format!("could not run ditto: {}", e))?;
    if !unzip.status.success() {
        let msg = String::from_utf8_lossy(&unzip.stderr).trim().to_string();
        return Err(format!("could not unpack update: {}", if msg.is_empty() { "ditto failed".to_string() } else { msg }));
    }

    // `ditto` keeps symlinks from the zip.  The install script runs as root,
    // so refuse a staged bundle that has a link anywhere inside it: the link
    // target would be copied into /Applications or the app would not launch.
    let app_dir = staged_app_url();
    let kext_dir = app_dir.join("Contents/Resources/HORIGIPWheel.kext");
    if tree_has_link(&app_dir) {
        return Err("the downloaded update contains links where the app bundle is expected".to_string());
    }

    // `ditto` also writes entries that sit next to the app bundle (stray
    // files, and traversal names it flattens into the staging folder): the
    // update must contain only the app bundle (and our own zip copy).
    if let Ok(entries) = fs::read_dir(store::staging_dir()) {
        for entry in entries.flatten() {
            let name = entry.file_name();
            let name = name.to_string_lossy();
            if name != APP_NAME && name != "update.zip" {
                return Err("the downloaded update contains unexpected files".to_string());
            }
        }
    }

    let plist_path = staged_app_url().join("Contents/Info.plist");
    let staged_version = store::plist_string(&plist_path, "CFBundleShortVersionString")
        .ok_or_else(|| format!("the downloaded update does not contain {} (expected HORIDriver Tool.app at the top of the zip)", APP_NAME))?;
    if compare_versions(&staged_version, &release.version) != 0 {
        return Err(format!("the downloaded app version {} does not match release {}", staged_version, release.version));
    }
    if !version_allowed(&staged_version, &current_version(), allow_same_as_current) {
        return Err(format!("the downloaded app version {} is not newer than {}", staged_version, current_version()));
    }
    // Refuse a package built for the other edition (older zips have no marker).
    if let Some(edition) = store::plist_string(&plist_path, "HORIEdition") {
        if edition != EDITION {
            return Err(format!("the downloaded update is the {} edition, not the Rust edition", edition));
        }
    }
    if !kext_dir.join("Contents").is_dir() {
        return Err("the downloaded app does not include HORIGIPWheel.kext".to_string());
    }
    let kext_info = kext_dir.join("Contents/Info.plist");
    let kext_version = store::plist_string(&kext_info, "CFBundleShortVersionString").ok_or_else(|| "the downloaded app does not include HORIGIPWheel.kext".to_string())?;
    if compare_versions(&kext_version, &release.version) != 0 {
        return Err(format!("the bundled kext version {} does not match release {}", kext_version, release.version));
    }
    // Remember the digest of the validated bundle now.  The install script
    // embeds this stored value (never a fresh hash), so a bundle swapped in
    // the user-writable staging folder after this point fails the root check.
    let digest = store::tree_digest(&app_dir).ok_or_else(|| "could not hash the staged update".to_string())?;
    store::write_atomic(&staged_digest_url(), digest.as_bytes()).map_err(|e| format!("could not record the staged update digest: {}", e))?;
    store::write_atomic(&staged_version_url(), staged_version.as_bytes()).map_err(|e| format!("could not record the staged update version: {}", e))?;
    let _ = fs::remove_file(&zip_url);
    store::agent_log(&format!(
        "Update {} (kext {}) downloaded and staged",
        staged_version,
        kext_version
    ));
    Ok(())
}

pub fn staged_version() -> Option<String> {
    if !staged_app_url().exists() {
        return None;
    }
    // A staging folder without its recorded digest is not a valid staged
    // update: do not try to install it, download it again instead.
    staged_digest()?;
    let raw = fs::read_to_string(staged_version_url()).ok()?;
    let version = raw.trim().to_string();
    if version.is_empty() {
        None
    } else {
        Some(version)
    }
}

/// Digest recorded when the update was staged (see stage_inner).  Only this
/// stored value is put into the install script; the staged files are never
/// hashed again at install time, or a swap after validation would pass.
pub fn staged_digest() -> Option<String> {
    let raw = fs::read_to_string(staged_digest_url()).ok()?;
    let text = raw.trim().to_string();
    if text.len() == 64 && text.chars().all(|c| c.is_ascii_hexdigit()) {
        Some(text)
    } else {
        None
    }
}

// MARK: - Privileged install + restart

/// Script that replaces the installed app + kext from the staging folder.
/// It does NOT restart the Mac: the agent shows the restart message after
/// this succeeds and restarts only if the user clicks "Restart Now".
/// Run as root through osascript.
pub fn make_install_script() -> String {
    make_install_script_for(&staged_app_url(), staged_digest().as_deref().unwrap_or(""))
}

/// Same script for a given staged app path and recorded digest.  The digest
/// saved at staging time is re-checked as root before anything is stopped or
/// copied: the staging folder is user-writable and could be swapped while
/// the prompt is open or between staging and install.
fn make_install_script_for(staged_app: &std::path::Path, digest: &str) -> String {
    let new_app = staged_app.to_string_lossy().into_owned();
    format!(
        r#"#!/bin/bash
set -u
NEWAPP={new_app}
APP={app}
{DIGEST_FN}
if [ ! -d "$NEWAPP" ]; then echo "staged app missing"; exit 20; fi
# Refuse links and special files (a FIFO would block the copy) before copying.
if [ -n "$(/usr/bin/find "$NEWAPP" ! -type f ! -type d -print -quit 2>/dev/null)" ]; then
    echo "The staged update contains links or special files. Nothing was installed." >&2
    exit 30
fi
# Copy the staged bundle into a root-owned private folder first.  The staging
# folder is user-writable and hashing it directly leaves a window between the
# check and the copy below.
TMP="$(/usr/bin/mktemp -d /private/tmp/horidriver-update.XXXXXX)" || exit 19
trap '/bin/rm -rf "$TMP"' EXIT
SNAP="$TMP/app"
KEXT="$SNAP/Contents/Resources/HORIGIPWheel.kext"
/usr/bin/ditto "$NEWAPP" "$SNAP" || exit 19
if [ -n "$(/usr/bin/find "$SNAP" ! -type f ! -type d -print -quit 2>/dev/null)" ]; then
    echo "The staged update contains links or special files. Nothing was installed." >&2
    exit 30
fi
GOT="$(digest_tree "$SNAP")"
if [ -z "{digest}" ] || [ "$GOT" != "{digest}" ]; then
    echo "The staged update changed after it was checked. Nothing was installed." >&2
    exit 29
fi
# Stop the window app so the bundle can be replaced.  Keep the
# background agent (--background-agent) alive: it shows the message.
for pid in $(/usr/bin/pgrep -x HORIDriverTool 2>/dev/null); do
    ARGS=$(/bin/ps -p "$pid" -o args= 2>/dev/null || true)
    case "$ARGS" in
        *--background-agent*) ;;
        *) /bin/kill "$pid" 2>/dev/null || true ;;
    esac
done
/bin/sleep 1
/bin/rm -rf "$APP" || exit 21
/usr/bin/ditto "$SNAP" "$APP" || exit 22
/usr/sbin/chown -R root:wheel "$APP" || exit 23
/bin/chmod -R 755 "$APP" || exit 24
if [ -d "$KEXT" ]; then
    /bin/rm -rf /Library/Extensions/HORIGIPWheel.kext || exit 25
    /bin/cp -R "$KEXT" /Library/Extensions/HORIGIPWheel.kext || exit 26
    /usr/sbin/chown -R root:wheel /Library/Extensions/HORIGIPWheel.kext || exit 27
    /bin/chmod -R 755 /Library/Extensions/HORIGIPWheel.kext || exit 28
    /usr/bin/kmutil load -z -p /Library/Extensions/HORIGIPWheel.kext 2>&1 || true
fi
/bin/rm -rf {staging} 2>/dev/null || true
echo "install-ok"
exit 0
"#,
        new_app = shell_quote(&new_app),
        app = shell_quote(INSTALLED_APP_PATH),
        staging = shell_quote(&store::staging_dir().to_string_lossy()),
        digest = digest,
        DIGEST_FN = store::tree_digest_function()
    )
}

/// Run osascript with a timeout so an ignored password prompt can never
/// block the worker forever.  Returns (status, output); status -1 means
/// launch failure or timeout.
pub(crate) fn run_osascript_timeout(script: &str, timeout_secs: u64) -> (i32, String) {
    let mut child = match std::process::Command::new("/usr/bin/osascript")
        .arg("-e")
        .arg(script)
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
    {
        Ok(c) => c,
        Err(e) => return (-1, format!("could not run osascript: {}", e)),
    };
    let start = Instant::now();
    loop {
        match child.try_wait() {
            Ok(Some(_)) => break,
            Ok(None) => {
                if start.elapsed() >= Duration::from_secs(timeout_secs) {
                    let _ = child.kill();
                    let _ = child.wait();
                    return (-1, format!("timed out after {} seconds", timeout_secs));
                }
                std::thread::sleep(Duration::from_millis(50));
            }
            Err(e) => return (-1, e.to_string()),
        }
    }
    match child.wait_with_output() {
        Ok(out) => {
            let mut text = String::from_utf8_lossy(&out.stdout).into_owned();
            text.push_str(&String::from_utf8_lossy(&out.stderr));
            (out.status.code().unwrap_or(-1), text)
        }
        Err(e) => (-1, e.to_string()),
    }
}

/// Install the staged app + kext through one admin prompt.  Returns true
/// only when the script finished and printed "install-ok".
pub fn install_staged() -> bool {
    // The digest recorded when the update was staged is required; without it
    // the root script would abort, so fail before any prompt.
    if staged_digest().is_none() {
        store::agent_log("Staged update digest is missing; download the update again");
        return false;
    }
    // Unpredictable name and O_EXCL creation: never follow a pre-made link.
    let script = make_install_script();
    let mut chosen: Option<PathBuf> = None;
    for attempt in 0..3u32 {
        let nanos = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0);
        let candidate = store::temp_dir().join(format!(
            "horidriver_update_{}_{}_{}.sh",
            std::process::id(),
            nanos,
            attempt
        ));
        match store::write_private_script(&script, &candidate) {
            Ok(()) => {
                chosen = Some(candidate);
                break;
            }
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(e) => {
                store::agent_log(&format!("Could not write update script: {}", e));
                return false;
            }
        }
    }
    let script_path = match chosen {
        Some(p) => p,
        None => {
            store::agent_log("Could not write update script: temporary file name collision");
            return false;
        }
    };
    let shell_command = format!("/bin/bash {} 2>&1", shell_quote(&script_path.to_string_lossy()));
    let apple_script = format!("do shell script {} with administrator privileges", apple_script_literal(&shell_command));
    let result = run_osascript_timeout(&apple_script, 300);
    let _ = fs::remove_file(&script_path);
    let out = result.1.trim().to_string();
    store::agent_log(&format!(
        "Update install output (status {}): {}",
        result.0,
        if out.is_empty() { "(none)".to_string() } else { out.clone() }
    ));
    result.0 == 0 && out.contains("install-ok")
}

/// Restart the Mac after an update (asks for the admin password once more).
pub fn restart_now() {
    let script = "do shell script \"(sleep 1; /sbin/shutdown -r now) >/dev/null 2>&1 &\" with administrator privileges";
    let result = run_osascript_timeout(script, 120);
    let out = result.1.trim().to_string();
    store::agent_log(&format!(
        "Restart after update requested (status {}{})",
        result.0,
        if out.is_empty() { String::new() } else { format!(": {}", out) }
    ));
}

// MARK: - Background update worker

pub fn run_apple_script_dialog(message: &str, buttons: &[&str], default_button: usize) -> Option<String> {
    if buttons.is_empty() {
        return None;
    }
    let escaped = message.replace('\\', "\\\\").replace('"', "\\\"");
    let button_list: Vec<String> = buttons.iter().map(|b| format!("\"{}\"", b)).collect();
    let def = default_button.clamp(1, buttons.len());
    let script = format!(
        "display dialog \"{}\" buttons {{{}}} default button {} with title \"HORIDriver Tool\" with icon note giving up after 120",
        escaped,
        button_list.join(", "),
        def
    );
    let out = std::process::Command::new("/usr/bin/osascript")
        .arg("-e")
        .arg(&script)
        .stderr(Stdio::null())
        .output()
        .ok()?;
    dialog_answer(&String::from_utf8_lossy(&out.stdout))
}

/// Answer button from `display dialog` output.  A dialog that timed out is no
/// answer even when the text also names the default button (`gave up:true`):
/// that must never trigger a restart.
fn dialog_answer(text: &str) -> Option<String> {
    if text.contains("gave up:true") {
        return None;
    }
    let marker = "button returned:";
    let start = text.find(marker)? + marker.len();
    let tail = &text[start..];
    let value = tail.split(',').next().unwrap_or(tail).trim().to_string();
    if value.is_empty() {
        None
    } else {
        Some(value)
    }
}

/// Called often (every ~2 s) by the background agent.  It only does work
/// when a 4-hour check is due or a downloaded update is waiting to install.
pub fn tick_if_due() {
    if !UpdateConfig::is_configured() {
        return;
    }
    let mut state = load_state();
    let now = store::now_unix();

    // Drop a staged update only when it is obsolete: older than the running
    // app, already installed (pending restart), or already active for both
    // app and kext.  A staged kext-only update (same app version) is kept.
    if let Some(staged) = staged_version() {
        let installed_kext = driver::installed_kext_version();
        let app_at_or_above = compare_versions(&current_version(), &staged) >= 0;
        let kext_at_or_above = installed_kext.as_deref().map(|k| compare_versions(k, &staged) >= 0).unwrap_or(false);
        let obsolete = compare_versions(&staged, &current_version()) < 0
            || state.installed_version.as_deref() == Some(staged.as_str())
            || (app_at_or_above && kext_at_or_above);
        if obsolete {
            clear_staging();
            state.staged_version = None;
            save_state(&state);
        }
    }

    // An update that is already downloaded (for example the agent quit
    // before the admin prompt finished): install it without downloading again.
    if let Some(staged) = staged_version() {
        if state.installed_version.as_deref() != Some(staged.as_str()) {
            let wait_over = state.last_attempt_version.as_deref() != Some(staged.as_str())
                || state
                    .last_attempt_at
                    .as_deref()
                    .and_then(store::parse_iso8601)
                    .map(|t| now - t > 30.0 * 60.0)
                    .unwrap_or(true);
            if wait_over && install(&staged, &mut state) {
                return;
            }
        }
    }

    // 4-hour release check.
    if let Some(last) = last_check_time(&state) {
        if now - last < UpdateConfig::CHECK_INTERVAL {
            return;
        }
    }
    state.last_check = Some(store::iso8601_utc(now));
    save_state(&state);

    let release = match fetch_latest_release() {
        Some(r) => r,
        None => {
            store::agent_log("Update check: could not read the release feed; retrying in 15 minutes");
            // Try again sooner than 4 hours when the network or GitHub is down.
            state.last_check = Some(store::iso8601_utc(now + 15.0 * 60.0 - UpdateConfig::CHECK_INTERVAL));
            save_state(&state);
            return;
        }
    };

    let installed_kext = driver::installed_kext_version();
    let app_needs = is_newer(&release.version, &current_version());
    let kext_needs = installed_kext.as_deref().map(|k| is_newer(&release.version, k)).unwrap_or(false);
    store::agent_log(&format!(
        "Update check: app {}, kext {}, latest {}",
        current_version(),
        installed_kext.as_deref().unwrap_or("not installed"),
        release.version
    ));

    if !(app_needs || kext_needs) {
        return;
    }
    if state.installed_version.as_deref() == Some(release.version.as_str()) && !kext_needs {
        store::agent_log(&format!("Update {} is installed and waits for a restart", release.version));
        return;
    }

    store::agent_log(&format!(
        "Update {} found (app: {}, kext: {}); downloading",
        release.version, app_needs, kext_needs
    ));
    let mut staged = staged_version();
    if staged.as_deref().map(|s| compare_versions(s, &release.version) != 0).unwrap_or(true) {
        clear_staging();
        state.staged_version = None;
        save_state(&state);
        if let Err(error) = download_and_stage(&release, compare_versions(&release.version, &current_version()) == 0) {
            store::agent_log(&format!("Update {} download failed: {}", release.version, error));
            return;
        }
        staged = staged_version();
        state.staged_version = staged.clone();
        save_state(&state);
    }
    if let Some(ready) = staged {
        install(&ready, &mut state);
    }
}

/// Install the staged update, save the pending-restart state and show the
/// restart message.  Returns true when the install succeeded.
fn install(staged: &str, state: &mut UpdateState) -> bool {
    if install_staged() {
        // The install script also removes staging; do it here too so a
        // failed cleanup can never leave a staged copy behind.
        clear_staging();
        state.installed_version = Some(staged.to_string());
        state.staged_version = None;
        state.last_attempt_version = None;
        state.last_attempt_at = None;
        save_state(state);
        store::agent_log(&format!("Update {} installed; restart pending", staged));
        let answer = run_apple_script_dialog(SUCCESS_MESSAGE, &["Later", "Restart Now"], 2);
        if answer.as_deref() == Some("Restart Now") {
            restart_now();
        } else {
            store::agent_log(&format!("Restart postponed by user after installing {}", staged));
        }
        return true;
    }
    clear_staging();
    state.staged_version = None;
    state.last_attempt_version = Some(staged.to_string());
    state.last_attempt_at = Some(store::iso8601_utc(store::now_unix()));
    save_state(state);
    store::agent_log(&format!("Update {} was not installed (cancelled or failed); retrying on the next check", staged));
    false
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn exact_rust_zip_wins_over_decoy() {
        let decoy = format!("HORIDriverTool_Rust{}.zip", "a".repeat(200));
        let data = feed(&[&decoy, "HORIDriverTool_Rust.zip"]);
        let rel = parse_release(&data).expect("release");
        assert_eq!(rel.asset_name.as_deref(), Some("HORIDriverTool_Rust.zip"));
    }

    #[test]
    fn tree_link_guard_walks_the_bundle() {
        use std::os::unix::fs::symlink;
        let base = std::env::temp_dir().join(format!(
            "hori-link-guard-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map(|d| d.as_nanos())
                .unwrap_or(0)
        ));
        let app = base.join("App.app");
        fs::create_dir_all(app.join("Contents/MacOS")).unwrap();
        fs::write(app.join("Contents/MacOS/Tool"), b"x").unwrap();
        assert!(!tree_has_link(&app));
        assert!(!tree_has_link(&base.join("missing")));
        let victim = base.join("victim");
        fs::write(&victim, b"v").unwrap();
        fs::remove_file(app.join("Contents/MacOS/Tool")).unwrap();
        symlink(&victim, app.join("Contents/MacOS/Tool")).unwrap();
        assert!(tree_has_link(&app));
        let _ = fs::remove_dir_all(&base);
    }

    #[test]
    fn tree_digest_tracks_content_paths_and_files() {
        let dir = std::env::temp_dir().join(format!("hori-digest-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("a/b")).unwrap();
        assert_eq!(store::tree_digest(&dir.join("missing")), None);
        fs::write(dir.join("a/one.txt"), b"one").unwrap();
        fs::write(dir.join("a/b/two.txt"), b"two").unwrap();
        let d1 = store::tree_digest(&dir).expect("digest");
        assert_eq!(d1.len(), 64);
        // Same tree gives the same digest; content, files and names change it.
        assert_eq!(store::tree_digest(&dir), Some(d1.clone()));
        fs::write(dir.join("a/one.txt"), b"ONE").unwrap();
        assert_ne!(store::tree_digest(&dir), Some(d1.clone()));
        fs::write(dir.join("a/one.txt"), b"one").unwrap();
        assert_eq!(store::tree_digest(&dir), Some(d1.clone()));
        fs::write(dir.join("a/b/three.txt"), b"x").unwrap();
        assert_ne!(store::tree_digest(&dir), Some(d1.clone()));
        fs::remove_file(dir.join("a/b/three.txt")).unwrap();
        fs::rename(dir.join("a/one.txt"), dir.join("a/renamed.txt")).unwrap();
        assert_ne!(store::tree_digest(&dir), Some(d1));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn install_script_rechecks_staged_digest_before_stopping_the_app() {
        let base = std::env::temp_dir().join(format!(
            "hori-install-digest-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map(|d| d.as_nanos())
                .unwrap_or(0)
        ));
        let app = base.join("HORIDriver Tool.app");
        fs::create_dir_all(app.join("Contents/MacOS")).unwrap();
        fs::write(app.join("Contents/MacOS/Tool"), b"v1").unwrap();
        let digest = store::tree_digest(&app).expect("digest");
        let script = make_install_script_for(&app, &digest);
        assert!(script.contains(&digest));
        assert!(script.contains("GOT=\"$(digest_tree \"$SNAP\")\""));
        assert!(script.contains("exit 29") && script.contains("exit 30"));
        assert!(script.contains("mktemp -d") && script.contains("! -type f ! -type d"));
        let snapshot = script.find("ditto \"$NEWAPP\" \"$SNAP\"").unwrap();
        let check = script.find("digest_tree \"$SNAP\"").unwrap();
        let stop = script.find("pgrep -x HORIDriverTool").unwrap();
        let copy = script.find("ditto \"$SNAP\" \"$APP\"").unwrap();
        assert!(snapshot < check && check < stop && check < copy, "snapshot, digest check on the snapshot, then stop and copy");
        assert!(!script.contains("ditto \"$NEWAPP\" \"$APP\""), "the user-writable folder is never copied to the app");
        let script_path = base.join("install.sh");
        fs::write(&script_path, &script).unwrap();
        let syntax = std::process::Command::new("/bin/bash").arg("-n").arg(&script_path).output().unwrap();
        assert!(syntax.status.success(), "generated install script passes bash -n");
        // The shell function embedded in the script prints the same digest
        // that tree_digest computed before the prompt.
        let fn_out = std::process::Command::new("/bin/bash")
            .arg("-c")
            .arg(format!("{}\ndigest_tree \"$1\"", store::tree_digest_function()))
            .arg("bash")
            .arg(&app)
            .output()
            .unwrap();
        assert!(fn_out.status.success());
        assert_eq!(String::from_utf8_lossy(&fn_out.stdout).trim(), digest);
        // Editing the staged app changes its hash, but the script still
        // carries the digest recorded at staging time: a swapped bundle fails.
        fs::write(app.join("Contents/MacOS/Tool"), b"v2").unwrap();
        let new_digest = store::tree_digest(&app).unwrap();
        assert_ne!(new_digest, digest);
        let script2 = make_install_script_for(&app, &digest);
        assert!(script2.contains(&digest));
        assert!(!script2.contains(&new_digest));
        // Editing the staged app after staging no longer matters: the script
        // hashes its root-owned snapshot, which then differs from the digest.
        assert!(script2.contains("digest_tree \"$SNAP\""));
        // Without a recorded digest the script carries an empty value and its
        // guard aborts (exit 29) before anything is touched.
        assert!(make_install_script_for(&app, "").contains("[ -z \"\" ]"));
        let _ = fs::remove_dir_all(&base);
    }

    #[test]
    fn swift_and_rust_digest_pipelines_match() {
        // The digest pipeline is copied into Swift and into the generated
        // install scripts; all copies must stay byte-identical or one
        // edition's installs would stop matching its own staged digest.
        let swift_path = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../app/UpdateChecker.swift");
        let src = fs::read_to_string(&swift_path).expect("read app/UpdateChecker.swift");
        let unescaped = src.replace("\\\"", "\"");
        let squash = |s: &str| s.split_whitespace().collect::<Vec<_>>().join(" ");
        let swift_flat = squash(&unescaped);
        assert!(
            swift_flat.contains(&squash(store::TREE_DIGEST_BODY)),
            "Swift treeDigest pipeline differs from Rust TREE_DIGEST_BODY"
        );
        assert!(
            swift_flat.contains(&squash(store::tree_digest_function())),
            "Swift treeDigestFunction differs from Rust tree_digest_function"
        );
        // And the Rust function itself prints the Rust helper's digest.
        let dir = std::env::temp_dir().join(format!("hori-parity-digest-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("Contents/MacOS")).unwrap();
        fs::write(dir.join("Contents/MacOS/Tool"), b"parity").unwrap();
        let digest = store::tree_digest(&dir).expect("digest");
        let out = std::process::Command::new("/bin/bash")
            .arg("-c")
            .arg(format!("{}\ndigest_tree \"$1\"", store::tree_digest_function()))
            .arg("bash")
            .arg(&dir)
            .output()
            .unwrap();
        assert_eq!(String::from_utf8_lossy(&out.stdout).trim(), digest);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn network_urls_must_be_https() {
        assert!(network_url_ok("https://github.com/a/b.zip"));
        assert!(!network_url_ok("http://github.com/a/b.zip"));
        assert!(!network_url_ok("ftp://example.com/a.zip"));
        assert!(!network_url_ok("file:///tmp/a.zip"));
        assert!(!network_url_ok(""));
    }

    #[test]
    fn staged_version_never_downgrades() {
        assert!(version_allowed("1.0.2", "1.0.1", false));
        assert!(!version_allowed("1.0.1", "1.0.1", false));
        assert!(version_allowed("1.0.1", "1.0.1", true), "kext-only update may reuse the same app");
        assert!(!version_allowed("1.0.0", "1.0.1", true), "an older app is rejected even for kext-only");
        assert!(!version_allowed("1.0.0", "1.0.1", false));
    }

    #[test]
    fn dialog_timeout_is_no_answer() {
        assert_eq!(dialog_answer("button returned:Later"), Some("Later".to_string()));
        assert_eq!(dialog_answer("button returned:Restart Now, gave up:false"), Some("Restart Now".to_string()));
        assert_eq!(dialog_answer("button returned:Restart Now, gave up:true"), None);
        assert_eq!(dialog_answer("gave up:true"), None);
        assert_eq!(dialog_answer("button returned:"), None);
        assert_eq!(dialog_answer(""), None);
    }

    fn feed(assets: &[&str]) -> Vec<u8> {
        let list: Vec<String> = assets
            .iter()
            .map(|name| format!("{{\"name\":\"{}\",\"browser_download_url\":\"file:///tmp/{}\"}}", name, name))
            .collect();
        format!("{{\"tag_name\":\"v1.0.2\",\"assets\":[{}]}}", list.join(",")).into_bytes()
    }

    #[test]
    fn rust_edition_picks_rust_zip() {
        let data = feed(&[
            "HORIDriverTool-1.0.2.dmg",
            "HORIDriverTool-1.0.2.zip",
            "HORIGIPWheel-1.0.2.kext.zip",
            "HORIDriverTool_Rust.dmg",
            "HORIDriverTool_Rust.zip",
        ]);
        let r = parse_release(&data).unwrap();
        assert_eq!(r.version, "1.0.2");
        assert_eq!(r.asset_name.as_deref(), Some("HORIDriverTool_Rust.zip"));
    }

    #[test]
    fn rust_edition_handles_order_case_and_fallback() {
        let data = feed(&["HORIDriverTool_Rust.ZIP", "HORIDriverTool-1.0.2.zip"]);
        assert_eq!(parse_release(&data).unwrap().asset_name.as_deref(), Some("HORIDriverTool_Rust.ZIP"));
        let data = feed(&["Random.zip", "HORIDriverTool_Rust.zip"]);
        assert_eq!(parse_release(&data).unwrap().asset_name.as_deref(), Some("HORIDriverTool_Rust.zip"));
        let data = feed(&["HORIDriverTool-1.0.2.zip", "HORIGIPWheel-1.0.2.kext.zip"]);
        assert_eq!(parse_release(&data).unwrap().asset_name, None);
    }

    #[test]
    fn parse_release_strips_utf8_bom() {
        let mut data = vec![0xEF, 0xBB, 0xBF];
        data.extend_from_slice(&feed(&["HORIDriverTool_Rust.zip"]));
        let r = parse_release(&data).unwrap();
        assert_eq!(r.version, "1.0.2");
        assert_eq!(r.asset_name.as_deref(), Some("HORIDriverTool_Rust.zip"));
    }

    #[test]
    fn file_urls_are_percent_decoded() {
        assert_eq!(file_url_path("file:///tmp/a%20b.zip"), Some(PathBuf::from("/tmp/a b.zip")));
        assert_eq!(file_url_path("file:///tmp/plain.zip"), Some(PathBuf::from("/tmp/plain.zip")));
        assert_eq!(file_url_path("file:///tmp/caf%C3%A9.zip"), Some(PathBuf::from("/tmp/café.zip")));
        assert_eq!(file_url_path("file:///tmp/bad%2.zip"), Some(PathBuf::from("/tmp/bad%2.zip")));
        assert_eq!(file_url_path("https://example.com/a.zip"), None);
        assert_eq!(file_url_path("file:///tmp/100%25.zip"), Some(PathBuf::from("/tmp/100%.zip")));
        assert_eq!(file_url_path("file://localhost/tmp/a.zip"), Some(PathBuf::from("/tmp/a.zip")));
        assert_eq!(file_url_path("file:///tmp/a.zip?x=1"), Some(PathBuf::from("/tmp/a.zip")));
        assert_eq!(file_url_path("file:///tmp/a.zip#frag"), Some(PathBuf::from("/tmp/a.zip")));
        assert_eq!(file_url_path("file:///tmp/a.zip?token=1#x"), Some(PathBuf::from("/tmp/a.zip")));
        assert_eq!(file_url_path("FILE:///tmp/a.zip"), Some(PathBuf::from("/tmp/a.zip")));
        assert_eq!(file_url_path("éfile://x"), None);
    }
}
