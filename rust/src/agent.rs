//! Headless background agent (started at login by a LaunchAgent) and the
//! LaunchAgent installer.  Same behaviour as app/BackgroundAgent.swift.

use std::fs;
use std::path::PathBuf;
use std::time::Duration;

use crate::driver::DriverClient;
use crate::notify;
use crate::store;
use crate::update;

pub const AGENT_LABEL: &str = "com.local.horidrivertool.agent";

/// Headless helper started at login by a LaunchAgent.  It waits for the driver
/// (wheel plugged in, boot finished) and pushes the saved configuration into
/// the kext, so remaps and sensitivity survive reboots and re-plugs.
pub fn run_background_agent() -> ! {
    store::setup_log();
    store::agent_log("Background agent started");
    notify::setup();

    let mut client = DriverClient::new();
    let mut last_entry_id: u64 = 0;
    let mut last_signature = String::new();
    let mut bad_config_stamp = String::new();
    let mut last_apply_failure_key = String::new();

    loop {
        if let Some(_info) = client.open_and_get_info() {
            let entry = client.entry_id;
            if let Some((saved, signature)) = store::load_config_with_signature() {
                bad_config_stamp.clear();
                let new_instance = entry != last_entry_id;
                let new_file = signature != last_signature;
                if new_instance || new_file {
                    let current = client.get_config().unwrap_or_default();
                    if current.same_settings(&saved) {
                        if new_instance {
                            store::agent_log(&format!("Driver ready (entry {}); saved settings already active", entry));
                        }
                        last_entry_id = entry;
                        last_signature = signature;
                        last_apply_failure_key.clear();
                    } else if client.set_config(&saved) {
                        store::agent_log(&format!("Applied saved settings to driver (entry {}, {})", entry, saved.summary()));
                        last_entry_id = entry;
                        last_signature = signature;
                        last_apply_failure_key.clear();
                    } else {
                        // Keep the old entry/signature so the settings are
                        // retried on the next loop.  Still run the update
                        // check below.  Log the failure once per entry/file so
                        // a persistent driver error does not spam.
                        let key = format!("{}:{}", entry, signature);
                        if key != last_apply_failure_key {
                            last_apply_failure_key = key;
                            store::agent_log(&format!("Could not apply saved settings: {}", client.last_error));
                        }
                        client.close();
                    }
                }
            } else {
                last_entry_id = entry;
                last_signature.clear();
                // config.json exists but cannot be decoded: say so once per
                // file change so a corrupt file is never silent (and the
                // log is not spammed every 2 seconds).
                if let Some(stamp) = store::config_file_stamp() {
                    if stamp != bad_config_stamp {
                        bad_config_stamp = stamp;
                        store::agent_log("Saved config file exists but could not be read; using driver settings");
                    }
                }
            }
        } else {
            client.close();
        }
        // Checks GitHub releases every 4 hours, downloads a newer app +
        // kext in the background, installs it and posts a restart notice.
        update::tick_if_due();
        // Run the main run loop instead of sleeping so macOS can deliver
        // notification action clicks (Restart Now / Do it later) to the
        // UNUserNotificationCenter delegate.
        notify::pump_run_loop(2.0);
    }
}

/// Installs / refreshes the per-user LaunchAgent that runs the background agent.
pub fn agent_plist_url() -> PathBuf {
    store::home_dir().join("Library/LaunchAgents").join(format!("{}.plist", AGENT_LABEL))
}

pub fn run_launchctl(args: &[&str]) -> i32 {
    match std::process::Command::new("/bin/launchctl")
        .args(args)
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .status()
    {
        Ok(s) => s.code().unwrap_or(-1),
        Err(_) => -1,
    }
}

fn make_plist(exe: &str) -> String {
    format!(
        r#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>KeepAlive</key>
	<true/>
	<key>Label</key>
	<string>{label}</string>
	<key>ProcessType</key>
	<string>Background</string>
	<key>ProgramArguments</key>
	<array>
		<string>{exe}</string>
		<string>--background-agent</string>
	</array>
	<key>RunAtLoad</key>
	<true/>
	<key>ThrottleInterval</key>
	<integer>10</integer>
</dict>
</plist>
"#,
        label = AGENT_LABEL,
        exe = exe
    )
}

fn xml_escape(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
}

pub fn ensure_installed() {
    if store::bundle_path().contains("AppTranslocation") {
        store::app_log("Background agent not installed: app is running from a translocated copy; move it to /Applications");
        return;
    }
    // A mounted disk image lives under /Volumes.  Never point the LaunchAgent
    // at a path that disappears when the user ejects the image.
    if store::bundle_path().starts_with("/Volumes/") {
        store::app_log("Background agent not installed: app is running from a mounted disk image; move it to /Applications");
        return;
    }
    let exe = std::env::current_exe()
        .map(|p| p.to_string_lossy().into_owned())
        .unwrap_or_else(|_| std::env::args_os().next().map(|a| a.to_string_lossy().into_owned()).unwrap_or_default());
    let data = make_plist(&xml_escape(&exe));
    let url = agent_plist_url();
    let old = fs::read(&url).ok();
    let changed = old.as_deref() != Some(data.as_bytes());
    if changed {
        if let Some(parent) = url.parent() {
            let _ = fs::create_dir_all(parent);
        }
        // Write through a unique exclusive temp file and rename it over the
        // plist so a crash mid-write can never leave a truncated LaunchAgent
        // file behind and a pre-made link is never followed.
        if let Err(e) = store::write_atomic(&url, data.as_bytes()) {
            store::app_log(&format!("Could not write agent plist: {}", e));
            return;
        }
    }

    let uid = unsafe { libc::getuid() };
    let domain = format!("gui/{}", uid);
    let service = format!("{}/{}", domain, AGENT_LABEL);
    let loaded = run_launchctl(&["print", &service]) == 0;
    if changed && loaded {
        let _ = run_launchctl(&["bootout", &service]);
        std::thread::sleep(Duration::from_millis(300));
    }
    if changed || !loaded {
        let mut r: i32 = -1;
        for attempt in 1..=3 {
            r = run_launchctl(&["bootstrap", &domain, &url.to_string_lossy()]);
            if r == 0 {
                break;
            }
            if attempt < 3 {
                std::thread::sleep(Duration::from_millis(500));
            }
        }
        store::app_log(&format!(
            "Background agent {}",
            if r == 0 { "started".to_string() } else { format!("bootstrap returned {}", r) }
        ));
    }
}

