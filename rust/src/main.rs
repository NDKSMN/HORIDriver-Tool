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
mod store;
mod update;

use std::process::exit;

fn main() {
    let args: Vec<String> = std::env::args().collect();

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
            release.as_ref().and_then(|r| r.asset_name.clone()).unwrap_or_else(|| "none".into()),
            kext.unwrap_or_else(|| "none".into()),
            kext_newer
        );
        exit(0);
    } else if args.iter().any(|a| a == "--stage-update") {
        let release = match update::fetch_latest_release() {
            Some(r) => r,
            None => {
                println!("could not read release feed");
                exit(1);
            }
        };
        if let Err(e) = update::download_and_stage(&release, false) {
            println!("stage failed: {}", e);
            exit(1);
        }
        println!(
            "staged {} at {}",
            update::staged_version().unwrap_or_else(|| "?".into()),
            update::staged_app_url().display()
        );
        exit(0);
    } else if args.iter().any(|a| a == "--apply-config") {
        store::setup_log();
        let mut client = driver::DriverClient::new();
        if client.open_and_get_info().is_some() {
            if let Some(saved) = store::load_config() {
                if client.set_config(&saved) {
                    store::agent_log(&format!("Applied saved settings (one-shot): {}", saved.summary()));
                } else {
                    store::agent_log(&format!("One-shot apply failed: {}", client.last_error));
                }
            }
        }
        client.close();
        exit(0);
    } else if let Err(e) = gui::run_gui() {
        eprintln!("could not start the window: {}", e);
        exit(1);
    }
}
