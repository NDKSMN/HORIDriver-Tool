//! HORIDriver Tool — Rust edition.
//!
//! The same binary runs the GUI, the background config/update agent and small
//! CLI helpers, depending on the arguments (same flags as the SwiftUI app).

mod agent;
mod demo;
mod driver;
mod ffi;
mod gui;
mod models;
mod notify;
mod store;
mod update;

use std::process::exit;

fn main() {
    let args: Vec<String> = std::env::args_os().map(|a| a.to_string_lossy().into_owned()).collect();

    if args.iter().any(|a| a == "--help" || a == "-h") {
        print_usage();
        exit(0);
    } else if args.iter().any(|a| a == "--version") {
        println!("HORIDriver Tool {} (Rust edition)", update::current_version());
        exit(0);
    }
    // Refuse unknown --options before a GUI start (the GUI can install the
    // kext with an admin prompt).  Single-dash args are left to the system.
    const KNOWN: &[&str] = &[
        "--background-agent", "--check-updates", "--stage-update", "--apply-config",
        "--demo", "--skip-setup", "--tab",
    ];
    if let Some(bad) = args.iter().skip(1).find(|a| a.starts_with("--") && a.as_str() != "--" && !KNOWN.contains(&a.as_str())) {
        eprintln!("unknown option: {}\nRun with --help for usage.", bad);
        exit(2);
    }

    const CLI_MODES: &[&str] = &["--background-agent", "--check-updates", "--stage-update", "--apply-config"];
    let active_modes: Vec<&str> = CLI_MODES
        .iter()
        .filter(|m| args.iter().any(|a| a == **m))
        .copied()
        .collect();
    if args.iter().any(|a| a == "--demo") {
        if let Some(mode) = active_modes.first() {
            eprintln!("--demo cannot be combined with {}", mode);
            exit(2);
        }
    }
    if active_modes.len() > 1 {
        eprintln!("choose only one of: {}", active_modes.join(", "));
        exit(2);
    }

    if args.iter().any(|a| a == "--background-agent") {
        agent::run_background_agent();
    } else if args.iter().any(|a| a == "--check-updates") {
        let release = update::fetch_latest_release();
        let newer = release
            .as_ref()
            .map(|r| models::is_newer(&r.version, &update::current_version()))
            .unwrap_or(false);
        let kext = driver::installed_kext_version();
        let kext_newer = release
            .as_ref()
            .map(|r| kext.as_ref().map(|k| models::is_newer(&r.version, k)).unwrap_or(false))
            .unwrap_or(false);
        println!(
            "current={} latest={} newer={} asset={} kext={} kextNewer={}",
            update::current_version(),
            release.as_ref().map(|r| r.version.clone()).unwrap_or_else(|| "none".into()),
            newer,
            release.as_ref().and_then(|r| r.asset_name.clone()).map(|s| store::log_safe(&s)).unwrap_or_else(|| "none".into()),
            kext.as_deref().map(store::log_safe).unwrap_or_else(|| "none".into()),
            kext_newer
        );
        exit(if release.is_some() { 0 } else { 1 });
    } else if args.iter().any(|a| a == "--stage-update") {
        // Tighten an old log file and write clean log lines while staging.
        store::setup_log();
        let release = match update::fetch_latest_release() {
            Some(r) => r,
            None => {
                println!("could not read release feed");
                exit(1);
            }
        };
        // A kext-only update reuses an app whose version equals the running one.
        let same_app = models::compare_versions(&release.version, &update::current_version()) == 0;
        if let Err(e) = update::download_and_stage(&release, same_app) {
            println!("stage failed: {}", store::log_safe(&e));
            exit(1);
        }
        println!("staged {}", store::log_safe(&update::staged_version().unwrap_or_else(|| "?".into())));
        exit(0);
    } else if args.iter().any(|a| a == "--apply-config") {
        store::setup_log();
        let mut client = driver::DriverClient::new();
        let mut applied = false;
        if client.open_and_get_info().is_some() {
            if let Some(saved) = store::load_config() {
                if client.set_config(&saved) {
                    store::agent_log(&format!("Applied saved settings (one-shot): {}", saved.summary()));
                    applied = true;
                } else {
                    store::agent_log(&format!("One-shot apply failed: {}", client.last_error));
                }
            } else {
                store::agent_log("One-shot apply skipped: no saved settings file");
            }
        } else {
            store::agent_log(&format!("One-shot apply skipped: driver not available ({})", client.last_error));
        }
        client.close();
        exit(if applied { 0 } else { 1 });
    } else if let Err(e) = gui::run_gui() {
        eprintln!("could not start the window: {}", e);
        exit(1);
    }
}

fn print_usage() {
    println!(
        "HORIDriver Tool {} (Rust edition)\n\n\
         Usage: HORIDriverTool [options]\n  \
         --demo            Start with simulated wheel data (no driver needed)\n  \
         --skip-setup      Skip the setup screen\n  \
         --tab <name>      Open on a tab: remap, sensitivity, test, logs\n  \
         --check-updates   Print the latest release info and exit\n  \
         --stage-update    Download and stage the latest release and exit\n  \
         --apply-config    Apply the saved settings once and exit\n  \
         --background-agent  Run the silent background worker (started at login)\n  \
         --help            Show this help\n  \
         --version         Show the version",
        update::current_version()
    );
}
