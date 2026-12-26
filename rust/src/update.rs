//! Update checker / installer for the Rust edition.  Same release feed and
//! staging rules as app/UpdateChecker.swift, but this edition downloads the
//! `_Rust` zip asset of every release.

use serde::{Deserialize, Serialize};
use std::fs;
use std::os::unix::process::CommandExt;
use std::path::PathBuf;
use std::process::Stdio;
use std::time::{Duration, Instant};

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

/// Digest and version validated in memory while staging.  The install script
/// must use these values, never the user-writable staging files.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StagedUpdate {
    pub version: String,
    pub digest: String,
}

pub const APP_NAME: &str = "HORIDriver Tool.app";
pub const INSTALLED_APP_PATH: &str = "/Applications/HORIDriver Tool.app";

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

/// Returns false when the state could not be saved.  The worker must then
/// stop before network or install work, or it would repeat every 2 seconds.
pub fn save_state(state: &UpdateState) -> bool {
    static LAST_ERROR_LOG: std::sync::Mutex<Option<Instant>> = std::sync::Mutex::new(None);
    let result = (|| -> std::io::Result<()> {
        fs::create_dir_all(store::support_dir())?;
        let json = serde_json::to_string_pretty(state).unwrap_or_default();
        store::write_atomic(&store::update_state_file(), json.as_bytes())?;
        Ok(())
    })();
    match result {
        Ok(()) => {
            if let Ok(mut last) = LAST_ERROR_LOG.lock() {
                *last = None;
            }
            true
        }
        Err(e) => {
            let should_log = match LAST_ERROR_LOG.lock() {
                Ok(mut last) => match *last {
                    Some(at) if at.elapsed() < Duration::from_secs(60) => false,
                    _ => {
                        *last = Some(Instant::now());
                        true
                    }
                },
                Err(_) => true,
            };
            if should_log {
                store::agent_log(&format!("Could not save update state: {}", e));
            }
            false
        }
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
    // `file://localhost/tmp/x` means `/tmp/x`.  Any other host (for example
    // `file://evil/tmp/x`) is not a local file.
    {
        let rb = rest.as_bytes();
        if rb.len() > 9 && rb[..9].eq_ignore_ascii_case(b"localhost") && rb[9] == b'/' {
            rest = &rest[9..];
        }
    }
    if !rest.starts_with('/') {
        return None;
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
/// Schemes are case-insensitive.
fn network_url_ok(url: &str) -> bool {
    url.as_bytes()
        .get(..8)
        .map(|p| p.eq_ignore_ascii_case(b"https://"))
        .unwrap_or(false)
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
pub fn download_and_stage(release: &ReleaseInfo, allow_same_as_current: bool) -> Result<StagedUpdate, String> {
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

fn stage_inner(release: &ReleaseInfo, asset_url: &str, allow_same_as_current: bool) -> Result<StagedUpdate, String> {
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
    let raw_version = store::plist_string(&plist_path, "CFBundleShortVersionString")
        .ok_or_else(|| format!("the downloaded update does not contain {} (expected HORIDriver Tool.app at the top of the zip)", APP_NAME))?;
    // Normalize before comparing, saving and logging: control characters in a
    // version string must never reach logs or notifications.
    let staged_version = normalize_version(&raw_version);
    if staged_version.is_empty() {
        return Err("the downloaded update has an invalid version".to_string());
    }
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
    Ok(StagedUpdate { version: staged_version, digest })
}

pub fn staged_version() -> Option<String> {
    if !staged_app_url().exists() {
        return None;
    }
    // A staging folder without its recorded digest is not a valid staged
    // update: do not try to install it, download it again instead.
    staged_digest()?;
    let raw = fs::read_to_string(staged_version_url()).ok()?;
    let version = normalize_version(&raw);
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
/// It does NOT restart the Mac: the agent posts a notification after this
/// succeeds and restarts only if the user clicks "Reboot Now" in it.
/// Run as root through osascript.
/// Build the root install script with the digest validated in memory.  The
/// user-writable staging digest file is never read for install authorization.
fn make_install_script_with_digest(digest: &str, version: &str) -> String {
    build_install_script(&staged_app_url(), digest, version)
}

/// Test helper: same script without the release-version checks.
#[cfg(test)]
fn make_install_script_for(staged_app: &std::path::Path, digest: &str) -> String {
    build_install_script(staged_app, digest, "")
}

/// Same script for a given staged app path and recorded digest.  The digest
/// validated at staging time is re-checked as root before anything is stopped
/// or copied: the staging folder is user-writable and could be swapped while
/// the prompt is open or between staging and install.
fn build_install_script(staged_app: &std::path::Path, digest: &str, expected_version: &str) -> String {
    let new_app = staged_app.to_string_lossy().into_owned();
    format!(
        r#"#!/bin/bash
set -u
NEWAPP={new_app}
APP={app}
EXPECTED_VERSION={expected_version}
EXPECTED_EDITION={expected_edition}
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
/bin/cp -R "$NEWAPP" "$SNAP" || exit 19
if [ -n "$(/usr/bin/find "$SNAP" ! -type f ! -type d -print -quit 2>/dev/null)" ]; then
    echo "The staged update contains links or special files. Nothing was installed." >&2
    exit 30
fi
GOT="$(digest_tree "$SNAP")"
if [ -z "{digest}" ] || [ "$GOT" != "{digest}" ]; then
    echo "The staged update changed after it was checked. Nothing was installed." >&2
    exit 29
fi
# Re-check the release identity in the root-owned snapshot as well.
PB=/usr/libexec/PlistBuddy
if [ -n "$EXPECTED_VERSION" ]; then
    GOT_VER="$("$PB" -c "Print :CFBundleShortVersionString" "$SNAP/Contents/Info.plist" 2>/dev/null || true)"
    GOT_VER="$(printf '%s' "$GOT_VER" | /usr/bin/perl -CSD -pe 's/[\p{{Cc}}\x{{2028}}\x{{2029}}]+//g; s/^\p{{White_Space}}+//; s/\p{{White_Space}}+$//; s/^[vV]//; s/^\p{{White_Space}}+//; s/\p{{White_Space}}+$//')"
    GOT_VER="${{GOT_VER#v}}"; GOT_VER="${{GOT_VER#V}}"
    if [ "$GOT_VER" != "$EXPECTED_VERSION" ]; then
        echo "The staged update version does not match the release. Nothing was installed." >&2
        exit 32
    fi
    GOT_EDITION="$("$PB" -c "Print :HORIEdition" "$SNAP/Contents/Info.plist" 2>/dev/null || true)"
    if [ -n "$GOT_EDITION" ] && [ "$GOT_EDITION" != "$EXPECTED_EDITION" ]; then
        echo "The staged update is not the Rust edition. Nothing was installed." >&2
        exit 32
    fi
    KEXT_VERSION="$("$PB" -c "Print :CFBundleShortVersionString" "$SNAP/Contents/Resources/HORIGIPWheel.kext/Contents/Info.plist" 2>/dev/null || true)"
    KEXT_VERSION="$(printf '%s' "$KEXT_VERSION" | /usr/bin/perl -CSD -pe 's/[\p{{Cc}}\x{{2028}}\x{{2029}}]+//g; s/^\p{{White_Space}}+//; s/\p{{White_Space}}+$//; s/^[vV]//; s/^\p{{White_Space}}+//; s/\p{{White_Space}}+$//')"
    KEXT_VERSION="${{KEXT_VERSION#v}}"; KEXT_VERSION="${{KEXT_VERSION#V}}"
    if [ "$KEXT_VERSION" != "$EXPECTED_VERSION" ]; then
        echo "The staged update kext version does not match the release. Nothing was installed." >&2
        exit 32
    fi
fi
# Strip ACLs and extended attributes from downloaded files before they
# reach /Applications or /Library/Extensions.
/bin/chmod -R -N "$SNAP" || exit 31
/usr/bin/xattr -cr "$SNAP" || exit 31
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
# Prepare the new app in the root-only temp folder, then replace the
# destination with rename(2), which replaces a symlink instead of following it.
NEWAPP2="$TMP/newapp"
/usr/bin/ditto "$SNAP" "$NEWAPP2" || exit 22
/usr/sbin/chown -R root:wheel "$NEWAPP2" || exit 23
/bin/chmod -R 755 "$NEWAPP2" || exit 24
/bin/chmod -R -N "$NEWAPP2" || exit 31
/usr/bin/xattr -cr "$NEWAPP2" || exit 31
/bin/rm -rf "$APP" || exit 21
/usr/bin/perl -e 'rename($ARGV[0], $ARGV[1]) or die "$!\n"' "$NEWAPP2" "$APP" || exit 22
if [ -d "$KEXT" ]; then
    /bin/rm -rf /Library/Extensions/HORIGIPWheel.kext || exit 25
    /bin/cp -R "$KEXT" /Library/Extensions/HORIGIPWheel.kext || exit 26
    /usr/sbin/chown -R root:wheel /Library/Extensions/HORIGIPWheel.kext || exit 27
    /bin/chmod -R 755 /Library/Extensions/HORIGIPWheel.kext || exit 28
    /bin/chmod -R -N /Library/Extensions/HORIGIPWheel.kext || exit 31
    /usr/bin/xattr -cr /Library/Extensions/HORIGIPWheel.kext || exit 31
    /usr/bin/kmutil load -z -p /Library/Extensions/HORIGIPWheel.kext 2>&1 || true
fi
echo "install-ok"
exit 0
"#,
        new_app = shell_quote(&new_app),
        app = shell_quote(INSTALLED_APP_PATH),
        expected_version = shell_quote(expected_version),
        expected_edition = shell_quote(EDITION),
        digest = digest,
        DIGEST_FN = store::tree_digest_function()
    )
}

fn base64_encode(bytes: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity((bytes.len() + 2) / 3 * 4);
    for chunk in bytes.chunks(3) {
        let b0 = chunk[0] as u32;
        let b1 = *chunk.get(1).unwrap_or(&0) as u32;
        let b2 = *chunk.get(2).unwrap_or(&0) as u32;
        let n = (b0 << 16) | (b1 << 8) | b2;
        out.push(TABLE[((n >> 18) & 63) as usize] as char);
        out.push(TABLE[((n >> 12) & 63) as usize] as char);
        out.push(if chunk.len() > 1 { TABLE[((n >> 6) & 63) as usize] as char } else { '=' });
        out.push(if chunk.len() > 2 { TABLE[(n & 63) as usize] as char } else { '=' });
    }
    out
}

/// Run a shell script as root through osascript.  The script is encoded in the
/// command and piped to bash from stdin, so no script file sits in a
/// user-writable temp folder that another process could swap while the prompt
/// is open.
pub(crate) fn run_script_as_admin(script: &str, timeout_secs: u64) -> (i32, String) {
    let command = format!(
        "set -o pipefail; printf %s {} | /usr/bin/base64 -D | /bin/bash 2>&1",
        base64_encode(script.as_bytes())
    );
    let apple_script = format!(
        "do shell script {} with administrator privileges",
        apple_script_literal(&command)
    );
    run_osascript_timeout(&apple_script, timeout_secs)
}

/// Run osascript with a timeout so an ignored password prompt can never
/// block the worker forever.  Returns (status, output); status -1 means
/// launch failure or timeout.  Pipes are drained on reader threads while the
/// child runs, so more than 64 KB of output cannot deadlock it.
pub(crate) fn run_osascript_timeout(script: &str, timeout_secs: u64) -> (i32, String) {
    use std::io::Read;
    let mut command = std::process::Command::new("/usr/bin/osascript");
    command
        .arg("-e")
        .arg(script)
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        // Own process group so a timeout can stop osascript and its children.
        .process_group(0);
    let mut child = match command.spawn() {
        Ok(c) => c,
        Err(e) => return (-1, format!("could not run osascript: {}", e)),
    };
    let stdout = child.stdout.take();
    let stderr = child.stderr.take();
    let (tx, rx) = std::sync::mpsc::channel::<(bool, Vec<u8>)>();
    let tx_out = tx.clone();
    // Keep the handles detached: a descendant can hold a pipe open after
    // osascript exits, so normal exit uses a bounded receive, not join().
    let _out_reader = std::thread::spawn(move || {
        let mut buf = Vec::new();
        if let Some(mut pipe) = stdout {
            let _ = pipe.read_to_end(&mut buf);
        }
        let _ = tx_out.send((true, buf));
    });
    let tx_err = tx.clone();
    let _err_reader = std::thread::spawn(move || {
        let mut buf = Vec::new();
        if let Some(mut pipe) = stderr {
            let _ = pipe.read_to_end(&mut buf);
        }
        let _ = tx_err.send((false, buf));
    });
    drop(tx);
    let start = Instant::now();
    loop {
        match child.try_wait() {
            Ok(Some(status)) => {
                // Normal exit: collect both streams, but never wait forever
                // if a descendant keeps a pipe open.
                let deadline = Instant::now() + Duration::from_secs(2);
                let mut out = Vec::new();
                let mut err = Vec::new();
                let mut got = 0;
                while got < 2 {
                    let Some(left) = deadline.checked_duration_since(Instant::now()) else {
                        break;
                    };
                    match rx.recv_timeout(left) {
                        Ok((true, buf)) => {
                            out = buf;
                            got += 1;
                        }
                        Ok((false, buf)) => {
                            err = buf;
                            got += 1;
                        }
                        Err(_) => break,
                    }
                }
                let mut text = String::from_utf8_lossy(&out).into_owned();
                text.push_str(&String::from_utf8_lossy(&err));
                return (status.code().unwrap_or(-1), text);
            }
            Ok(None) => {
                if start.elapsed() >= Duration::from_secs(timeout_secs) {
                    let pid = child.id() as i32;
                    // Stop the whole group.  A descendant that survives must
                    // not block this timeout on a pipe read: do not join the
                    // reader threads on this path.
                    unsafe {
                        libc::kill(-pid, libc::SIGKILL);
                    }
                    let _ = child.kill();
                    let _ = child.wait();
                    return (-1, format!("timed out after {} seconds", timeout_secs));
                }
                std::thread::sleep(Duration::from_millis(50));
            }
            Err(e) => {
                let pid = child.id() as i32;
                unsafe {
                    libc::kill(-pid, libc::SIGKILL);
                }
                let _ = child.kill();
                let _ = child.wait();
                return (-1, e.to_string());
            }
        }
    }
}

/// Install the staged app + kext through one admin prompt.  Returns true
/// only when the script finished and printed "install-ok".  `digest` must come
/// from the validated download, not from the staging folder.
pub fn install_staged_with_digest(digest: &str, version: &str) -> bool {
    if !(digest.len() == 64 && digest.chars().all(|c| c.is_ascii_hexdigit())) {
        store::agent_log("Staged update digest is missing; download the update again");
        return false;
    }
    let script = make_install_script_with_digest(digest, version);
    let (status, output) = run_script_as_admin(&script, 300);
    let out = output.trim().to_string();
    store::agent_log(&format!(
        "Update install output (status {}): {}",
        status,
        if out.is_empty() { "(none)".to_string() } else { out.clone() }
    ));
    status == 0 && out.contains("install-ok")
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

/// Called often (every ~2 s) by the background agent.  It only does work
/// when a 4-hour check is due or a downloaded update is waiting to install.
pub fn tick_if_due() {
    if !UpdateConfig::is_configured() {
        return;
    }
    let mut state = load_state();
    let now = store::now_unix();

    let staging_exists = fs::symlink_metadata(store::staging_dir()).is_ok();
    // Drop a staged update only when it is obsolete: older than the running
    // app, already installed (pending restart), or already active for both
    // app and kext.  Incomplete staging is cleared too.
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
    } else if staging_exists {
        clear_staging();
        state.staged_version = None;
        save_state(&state);
    }

    // 4-hour release check.  A staged copy is never trusted on its own: if one
    // exists, check the release feed now and download it again so it is
    // validated fresh before any admin prompt.  A lastCheck in the future
    // (clock change) must not pause checks.
    let had_staged = staged_version().is_some();
    if let Some(last) = last_check_time(&state) {
        if last <= now && now - last < UpdateConfig::CHECK_INTERVAL && !had_staged {
            return;
        }
    }
    state.last_check = Some(store::iso8601_utc(now));
    if !save_state(&state) {
        return;
    }

    let release = match fetch_latest_release() {
        Some(r) => r,
        None => {
            store::agent_log("Update check: could not read the release feed; retrying in 15 minutes");
            // Try again sooner than 4 hours when the network or GitHub is down.
            clear_staging();
            state.staged_version = None;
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
        if fs::symlink_metadata(store::staging_dir()).is_ok() {
            clear_staging();
            state.staged_version = None;
            save_state(&state);
        }
        return;
    }
    if state.installed_version.as_deref() == Some(release.version.as_str()) && !kext_needs {
        store::agent_log(&format!("Update {} is installed and waits for a restart", release.version));
        clear_staging();
        state.staged_version = None;
        save_state(&state);
        return;
    }

    store::agent_log(&format!(
        "Update {} found (app: {}, kext: {}); downloading",
        release.version, app_needs, kext_needs
    ));
    clear_staging();
    state.staged_version = None;
    save_state(&state);
    let staged = match download_and_stage(&release, compare_versions(&release.version, &current_version()) == 0) {
        Ok(staged) => staged,
        Err(error) => {
            store::agent_log(&format!("Update {} download failed: {}", release.version, error));
            state.last_check = Some(store::iso8601_utc(now + 15.0 * 60.0 - UpdateConfig::CHECK_INTERVAL));
            save_state(&state);
            return;
        }
    };
    state.staged_version = Some(staged.version.clone());
    save_state(&state);
    install(&staged.version, &staged.digest, &mut state);
}

/// Install the staged update, save the pending-restart state and post the
/// restart notification.  Returns true when the install succeeded.
fn install(version: &str, digest: &str, state: &mut UpdateState) -> bool {
    if install_staged_with_digest(digest, version) {
        // The install script also removes staging; do it here too so a
        // failed cleanup can never leave a staged copy behind.
        clear_staging();
        state.installed_version = Some(version.to_string());
        state.staged_version = None;
        state.last_attempt_version = None;
        state.last_attempt_at = None;
        save_state(state);
        store::agent_log(&format!("Update {} installed; restart pending", version));
        crate::notify::notify_update_installed(version);
        return true;
    }
    clear_staging();
    state.staged_version = None;
    state.last_attempt_version = Some(version.to_string());
    state.last_attempt_at = Some(store::iso8601_utc(store::now_unix()));
    save_state(state);
    store::agent_log(&format!("Update {} was not installed (cancelled or failed); retrying on the next check", version));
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
        assert!(script.contains("perl -CSD -pe 's/[\\p{Cc}\\x{2028}\\x{2029}]+//g;"));
        assert!(script.contains("mktemp -d") && script.contains("! -type f ! -type d"));
        let snapshot = script.find("cp -R \"$NEWAPP\" \"$SNAP\"").unwrap();
        let check = script.find("digest_tree \"$SNAP\"").unwrap();
        let stop = script.find("pgrep -x HORIDriverTool").unwrap();
        let copy = script.find("ditto \"$SNAP\" \"$NEWAPP2\"").unwrap();
        let rename = script.find("rename($ARGV[0], $ARGV[1])").unwrap();
        assert!(snapshot < check && check < stop && check < copy && copy < rename, "snapshot, digest check on the snapshot, then stop, prepare and rename");
        assert!(!script.contains("ditto \"$NEWAPP\" \"$APP\""), "the user-writable folder is never copied to the app");
        assert!(!script.contains("ditto \"$SNAP\" \"$APP\""), "the snapshot is not copied over a possibly raced destination");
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
        assert!(network_url_ok("HTTPS://github.com/a/b.zip"));
        assert!(!network_url_ok("http://github.com/a/b.zip"));
        assert!(!network_url_ok("ftp://example.com/a.zip"));
        assert!(!network_url_ok("file:///tmp/a.zip"));
        assert!(!network_url_ok(""));
    }

    #[test]
    fn install_script_uses_explicit_digest_not_staged_file() {
        let base = std::env::temp_dir().join(format!("hori-explicit-digest-{}", std::process::id()));
        let _ = fs::remove_dir_all(&base);
        fs::create_dir_all(base.join("Contents/MacOS")).unwrap();
        fs::write(base.join("Contents/MacOS/Tool"), b"validated").unwrap();
        let good = store::tree_digest(&base).unwrap();
        let script = make_install_script_for(&base, &good);
        assert!(script.contains(&good));
        // Overwriting the staged tree and the on-disk digest marker must not
        // change the script built from the in-memory validated digest.
        fs::write(base.join("Contents/MacOS/Tool"), b"swapped").unwrap();
        let script2 = make_install_script_with_digest(&good, "1.0.2");
        let bad = store::tree_digest(&base).unwrap();
        assert_ne!(bad, good);
        assert!(script2.contains(&good) && !script2.contains(&bad));
        let _ = fs::remove_dir_all(&base);
    }

    #[test]
    fn admin_scripts_are_base64_encoded_in_the_command() {
        assert_eq!(base64_encode(b""), "");
        assert_eq!(base64_encode(b"f"), "Zg==");
        assert_eq!(base64_encode(b"fo"), "Zm8=");
        assert_eq!(base64_encode(b"foo"), "Zm9v");
        assert_eq!(base64_encode(b"hello"), "aGVsbG8=");
        let script = base64_encode(b"#! /bin/bash\necho 'ok'\n");
        assert!(script.chars().all(|c| c.is_ascii_alphanumeric() || c == '+' || c == '/' || c == '='));
    }

    #[test]
    fn file_urls_reject_remote_hosts() {
        assert_eq!(file_url_path("file://evil/tmp/a.zip"), None);
        assert_eq!(file_url_path("file://example.com/tmp/a.zip"), None);
        assert_eq!(file_url_path("file://localhost.evil/tmp/a.zip"), None);
        assert_eq!(file_url_path("file:///tmp/a.zip"), Some(PathBuf::from("/tmp/a.zip")));
    }

    #[test]
    fn staged_version_never_downgrades() {
        assert!(version_allowed("1.0.2", "1.0.1", false));
        assert!(!version_allowed("1.0.1", "1.0.1", false));
        assert!(version_allowed("1.0.1", "1.0.1", true), "kext-only update may reuse the same app");
        assert!(!version_allowed("1.0.0", "1.0.1", true), "an older app is rejected even for kext-only");
        assert!(!version_allowed("1.0.0", "1.0.1", false));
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
