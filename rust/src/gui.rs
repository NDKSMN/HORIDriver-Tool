//! The window app: a Rust engine (same logic as the SwiftUI app) plus a
//! WKWebView that draws the same interface.  State is pushed to the page
//! every 50 ms; clicks and edits come back through the IPC bridge.

use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use serde_json::{json, Value};
use tao::dpi::LogicalSize;
use tao::event::{Event, StartCause, WindowEvent};
use tao::event_loop::{ControlFlow, EventLoopBuilder};
use tao::platform::macos::WindowBuilderExtMacOS;
use tao::window::WindowBuilder;
use wry::http::Request;
use wry::WebViewBuilder;

use crate::agent;
use crate::demo;
use crate::driver::{self, DriverClient};
use crate::models::{HoriConfig, HoriInfo, HoriState};
use crate::store;

#[derive(Clone, Debug, PartialEq)]
pub enum SetupState {
    Checking,
    NotInstalled,
    UpdateRequired { installed: String },
    Installing,
    RestartRequired { installed: String, loaded: Option<String> },
    DriverInstalledNoWheel { installed: String },
    WheelDetected(HoriInfo),
    Ready,
}

#[derive(Clone, Copy)]
pub enum UserEvent {
    Drag,
    Quit,
}

pub struct Model {
    setup: SetupState,
    info: Option<HoriInfo>,
    tab: &'static str,
    config: HoriConfig,
    saved_config: HoriConfig,
    live: HoriState,
    log_text: String,
    log_epoch: u64,
    sent_log_epoch: u64,
    epoch: u64,
    saved_flash_until: Option<Instant>,
    copy_flash_until: Option<Instant>,
    alert_message: Option<String>,
    busy_installing: bool,
    client: DriverClient,
    did_continue: bool,
    started: bool,
    demo: bool,
    skip_setup: bool,
    tick_count: u64,
    last_install_check: Option<Instant>,
    cached_install: (Option<String>, Option<String>),
    install_check_in_flight: bool,
    install_check_generation: u64,
    recheck_pending: bool,
    did_auto_install: bool,
    version: String,
}

fn normalize_tab(t: &str) -> Option<&'static str> {
    match t {
        "remap" => Some("remap"),
        "sensitivity" => Some("sensitivity"),
        "test" => Some("test"),
        "logs" => Some("logs"),
        _ => None,
    }
}

impl Model {
    pub fn new(demo: bool, start_tab: &'static str, skip_setup: bool) -> Model {
        Model {
            setup: SetupState::Checking,
            info: None,
            tab: start_tab,
            config: HoriConfig::default(),
            saved_config: HoriConfig::default(),
            live: HoriState::zero(),
            log_text: String::new(),
            log_epoch: 0,
            sent_log_epoch: u64::MAX,
            epoch: 0,
            saved_flash_until: None,
            copy_flash_until: None,
            alert_message: None,
            busy_installing: false,
            client: DriverClient::new(),
            did_continue: false,
            started: false,
            demo,
            skip_setup,
            tick_count: 0,
            last_install_check: None,
            cached_install: (None, None),
            install_check_in_flight: false,
            install_check_generation: 0,
            recheck_pending: false,
            did_auto_install: false,
            version: store::bundle_version(),
        }
    }

    fn is_ready(&self) -> bool {
        matches!(self.setup, SetupState::Ready)
    }

    fn has_unsaved_changes(&self) -> bool {
        self.is_ready() && !self.config.same_settings(&self.saved_config)
    }

    // MARK: Lifecycle

    fn start(&mut self, arc: &Arc<Mutex<Model>>) {
        if self.started {
            return;
        }
        self.started = true;
        if self.demo {
            store::LOG_QUIET.store(true, std::sync::atomic::Ordering::Relaxed);
            self.refresh_setup(arc);
        } else {
            store::setup_log();
            store::app_log("HORIDriver Tool launched");
            // launchctl calls and bootstrap retries can take a second or two;
            // keep them off the main thread so the first frame stays smooth.
            std::thread::spawn(|| agent::ensure_installed());
            self.refresh_setup(arc);
        }
    }

    /// Live edits are applied to the driver as a preview.  If the app quits
    /// without Save, put the saved settings back so the driver matches
    /// config.json again (and the background agent has nothing to undo).
    fn revert_unsaved_preview_on_quit(&mut self) {
        if !self.is_ready() || self.demo || !self.has_unsaved_changes() || !self.client.is_open() {
            return;
        }
        if self.client.apply_config(&self.saved_config) {
            store::app_log("Reverted unsaved preview on quit");
        }
        self.config = self.saved_config.clone();
        self.client.close();
    }

    fn tick(&mut self, arc: &Arc<Mutex<Model>>) {
        self.tick_count += 1;
        if self.is_ready() {
            self.poll_state(arc);
            if self.tab == "logs" && self.tick_count % 30 == 0 {
                self.refresh_logs();
            }
        } else if self.tick_count % 10 == 0 {
            // Re-check every 0.5 s while waiting for the wheel or driver.
            let should = matches!(
                self.setup,
                SetupState::NotInstalled
                    | SetupState::UpdateRequired { .. }
                    | SetupState::DriverInstalledNoWheel { .. }
                    | SetupState::RestartRequired { .. }
                    | SetupState::Checking
                    | SetupState::WheelDetected(_)
            );
            if should {
                self.refresh_setup(arc);
            }
        }
    }

    // MARK: Connection / setup

    fn refresh_setup(&mut self, arc: &Arc<Mutex<Model>>) {
        if self.demo {
            let demo_info = HoriInfo {
                flags: 1,
                vendor_id: 0x0F0D,
                product_id: 0x0152,
                model: "HORI Racing Wheel Overdrive for Xbox Series X".into(),
                version: store::bundle_version(),
                config_generation: 1,
                input_packets: 0,
                log_length: 0,
            };
            self.info = Some(demo_info.clone());
            if self.did_continue || self.skip_setup {
                self.did_continue = true;
                if !self.is_ready() {
                    self.config = HoriConfig::default();
                    self.saved_config = HoriConfig::default();
                    let t = demo::demo_time();
                    self.live = demo::demo_live(&self.config, t);
                    self.setup = SetupState::Ready;
                    self.refresh_logs();
                }
            } else {
                self.setup = SetupState::WheelDetected(demo_info);
            }
            return;
        }
        if let Some(info) = self.client.open_and_get_info() {
            self.info = Some(info.clone());
            if self.did_continue || self.skip_setup {
                self.did_continue = true;
                if !self.is_ready() {
                    self.restore_config_for_connection();
                    store::app_log(&format!("Wheel connected: {} (driver {})", info.model, info.version));
                    self.setup = SetupState::Ready;
                    self.refresh_logs();
                }
            } else {
                // Only log and replace the setup screen when the wheel identity
                // changes; inputPackets/logLength change constantly.
                let mut same_wheel = false;
                if let SetupState::WheelDetected(shown) = &self.setup {
                    same_wheel = shown.model == info.model
                        && shown.version == info.version
                        && shown.vendor_id == info.vendor_id
                        && shown.product_id == info.product_id;
                }
                if !same_wheel {
                    store::app_log(&format!(
                        "Wheel detected: {}, driver {}, USB {}",
                        info.model,
                        info.version,
                        info.usb_id()
                    ));
                    self.setup = SetupState::WheelDetected(info);
                }
            }
            return;
        }

        if self.is_ready() && self.did_continue {
            store::app_log(&format!("Driver connection lost: {}", self.client.last_error));
            self.live = HoriState::zero();
            self.setup = SetupState::Checking;
        }

        self.refresh_install_state(false, arc);
    }

    /// Check the installed/loaded kext off the main thread.  `kmutil showloaded`
    /// takes about a second, so running it synchronously froze the UI every
    /// few seconds on the setup screens.
    fn refresh_install_state(&mut self, force: bool, arc: &Arc<Mutex<Model>>) {
        if !force {
            if let Some(t) = self.last_install_check {
                if t.elapsed() < Duration::from_secs(15) {
                    if self.busy_installing {
                        // An install is running: keep the Installing screen even
                        // when the cached inspection says "not installed".
                        return;
                    }
                    let (installed, loaded) = self.cached_install.clone();
                    self.apply_inspection(installed, loaded, arc);
                    return;
                }
            }
        }
        if self.install_check_in_flight {
            return;
        }
        self.install_check_in_flight = true;
        self.install_check_generation += 1;
        let generation = self.install_check_generation;
        let arc2 = arc.clone();
        std::thread::spawn(move || {
            let installed = driver::installed_kext_version();
            let loaded = if installed.is_some() { driver::loaded_kext_version() } else { None };
            let mut m = arc2.lock().unwrap_or_else(|e| e.into_inner());
            if !m.install_check_in_flight || m.install_check_generation != generation {
                return;
            }
            m.install_check_in_flight = false;
            m.last_install_check = Some(Instant::now());
            m.cached_install = (installed.clone(), loaded.clone());
            // The wheel may have come back, or an install may have started,
            // while kmutil was running; never overwrite those states.
            if !m.demo && !m.client.is_open() && !m.busy_installing {
                m.apply_inspection(installed, loaded, &arc2);
            }
            // A Check Again click arrived while kmutil was running: run one
            // forced re-check now instead of stacking workers.
            if m.recheck_pending {
                m.recheck_pending = false;
                if !m.busy_installing && !m.client.is_open() {
                    m.refresh_install_state(true, &arc2);
                }
            }
        });
    }

    fn apply_inspection(&mut self, installed: Option<String>, loaded: Option<String>, arc: &Arc<Mutex<Model>>) {
        let next = match (&installed, &loaded) {
            (Some(inst), _) => {
                if !driver::meets_minimum(inst) {
                    // An old kext file must be replaced, even when it is not
                    // loaded yet (otherwise the app would ask for a restart
                    // forever).
                    SetupState::UpdateRequired { installed: inst.clone() }
                } else if let Some(ld) = loaded.as_ref() {
                    if ld != inst {
                        SetupState::RestartRequired { installed: inst.clone(), loaded: Some(ld.clone()) }
                    } else {
                        SetupState::DriverInstalledNoWheel { installed: inst.clone() }
                    }
                } else {
                    SetupState::RestartRequired { installed: inst.clone(), loaded: None }
                }
            }
            (None, Some(ld)) if !driver::meets_minimum(ld) => SetupState::UpdateRequired { installed: ld.clone() },
            _ => SetupState::NotInstalled,
        };
        let is_not_installed = matches!(next, SetupState::NotInstalled);
        if self.setup != next {
            self.setup = next;
        }
        // First open from the DMG: install the kext bundled in the app right
        // away (one admin prompt).  If the user cancels, the setup card with
        // the Install Now? button stays so they can retry.
        if is_not_installed && !self.did_auto_install && !self.is_ready() && !self.busy_installing && driver::install_source().is_some() {
            self.did_auto_install = true;
            self.install_driver(arc);
        }
    }

    fn check_again(&mut self, arc: &Arc<Mutex<Model>>) {
        self.last_install_check = None;
        if !self.is_ready() && !self.busy_installing {
            self.setup = SetupState::Checking;
        }
        if self.install_check_in_flight {
            // A kmutil check is already running: remember the click and run one
            // forced re-check when it finishes (no worker pile-up).
            self.recheck_pending = true;
            return;
        }
        self.refresh_setup(arc);
    }

    fn continue_to_app(&mut self, arc: &Arc<Mutex<Model>>) {
        if !self.demo && self.client.open_and_get_info().is_none() {
            self.refresh_setup(arc);
            return;
        }
        self.did_continue = true;
        self.restore_config_for_connection();
        self.setup = SetupState::Ready;
        self.refresh_logs();
    }

    fn restore_config_for_connection(&mut self) {
        if self.demo {
            self.config = HoriConfig::default();
            self.saved_config = self.config.clone();
            let t = demo::demo_time();
            self.live = demo::demo_live(&self.config, t);
            self.epoch += 1;
            return;
        }
        let current = self.client.get_config().unwrap_or_default();
        if let Some(saved) = store::load_config() {
            let applied = current.same_settings(&saved) || self.client.apply_config(&saved);
            if applied {
                let mut c = saved.clone();
                if let Some(fresh) = self.client.get_config() {
                    c.generation = fresh.generation;
                }
                self.config = c;
                self.saved_config = saved.clone();
                store::app_log(&format!("Loaded saved settings: {}", saved.summary()));
            } else {
                // Do not claim the saved settings are active when the driver
                // rejected them: show and log the real driver state.
                let err = self.client.last_error.clone();
                store::app_log(&format!("Could not apply saved settings: {}; using driver settings", err));
                self.config = current.clone();
                self.saved_config = current;
            }
        } else {
            if store::config_file_stamp().is_some() {
                store::app_log("Saved config file exists but could not be read; using driver settings");
            }
            self.config = current.clone();
            self.saved_config = current;
        }
        self.live = self.client.get_state().unwrap_or_else(HoriState::zero);
        self.epoch += 1;
    }

    fn poll_state(&mut self, arc: &Arc<Mutex<Model>>) {
        if self.demo {
            let t = demo::demo_time();
            self.live = demo::demo_live(&self.config, t);
            return;
        }
        match self.client.get_state() {
            Some(state) => self.live = state,
            None => {
                let err = self.client.last_error.clone();
                store::app_log(&format!("Lost connection to driver: {}", err));
                self.client.close();
                self.live = HoriState::zero();
                self.last_install_check = None;
                self.install_check_in_flight = false;
                self.install_check_generation += 1;
                self.recheck_pending = false;
                // Stop the fast poll at once; the setup screen appears as soon as
                // the background kext inspection finishes.
                self.setup = SetupState::Checking;
                self.refresh_setup(arc);
            }
        }
    }

    // MARK: Config editing

    fn update_config(&mut self, mutate: impl FnOnce(&mut HoriConfig), bump_epoch: bool) {
        let mut c = self.config.clone();
        mutate(&mut c);
        c.generation = self.config.generation;
        // Every edit (including raw IPC patches) must stay inside the ranges
        // the driver accepts, with only valid remap destinations.
        c = c.sanitized();
        if c == self.config {
            return;
        }
        self.config = c;
        if bump_epoch {
            self.epoch += 1;
        }
        if self.is_ready() && !self.demo {
            if !self.client.apply_config(&self.config) {
                store::app_log(&format!("Live preview apply failed: {}", self.client.last_error));
            }
        }
    }

    fn set_remap(&mut self, source: usize, destination: i64) {
        if source >= 17 {
            return;
        }
        self.update_config(
            |c| {
                if c.remap.len() == 17 {
                    c.remap[source] = destination.clamp(0, 255) as u8;
                }
            },
            false,
        );
    }

    fn reset_all(&mut self) {
        self.update_config(
            |c| {
                let generation = c.generation;
                *c = HoriConfig::default();
                c.generation = generation;
            },
            true,
        );
    }

    fn reset_steering(&mut self) {
        self.update_config(
            |c| {
                c.range_deg = 900;
                c.sensitivity = 100;
                c.deadzone_pct10 = 0;
            },
            true,
        );
    }

    fn reset_calibration(&mut self) {
        self.update_config(
            |c| {
                c.steer_center = 0;
                c.steer_left = -32768;
                c.steer_right = 32767;
            },
            true,
        );
    }

    // Calibration math uses i32 so values near full lock can never overflow
    // i16 (raw is ±32767).  Center is clamped to ±30000 like the kext.

    fn zero_center(&mut self) {
        if !self.live.has_ever_had_input() {
            return;
        }
        let raw = self.live.raw_steer as i32;
        self.update_config(
            |c| {
                let center = raw.clamp(-30000, 30000);
                c.steer_center = center as i16;
                if c.steer_left as i32 > center - 1000 {
                    c.steer_left = (center - 1000).max(-32768) as i16;
                }
                if (c.steer_right as i32) < center + 1000 {
                    c.steer_right = (center + 1000).min(32767) as i16;
                }
            },
            true,
        );
    }

    fn set_left_lock(&mut self) {
        if !self.live.has_ever_had_input() {
            return;
        }
        let raw = self.live.raw_steer as i32;
        self.update_config(
            |c| {
                let center = c.steer_center as i32;
                let candidate = raw.min(center - 1000);
                c.steer_left = candidate.max(-32768) as i16;
            },
            true,
        );
    }

    fn set_right_lock(&mut self) {
        if !self.live.has_ever_had_input() {
            return;
        }
        let raw = self.live.raw_steer as i32;
        self.update_config(
            |c| {
                let center = c.steer_center as i32;
                let candidate = raw.max(center + 1000);
                c.steer_right = candidate.min(32767) as i16;
            },
            true,
        );
    }

    fn save(&mut self) {
        if !self.is_ready() {
            return;
        }
        let flash = Instant::now() + Duration::from_millis(1800);
        if self.demo {
            self.saved_config = self.config.clone();
            self.saved_flash_until = Some(flash);
            return;
        }
        if !self.client.set_config(&self.config) {
            let msg = format!("Could not save to the driver: {}", self.client.last_error);
            store::app_log(&msg);
            self.alert_message = Some(msg);
            return;
        }
        // Re-read the config from the driver: the kext may clamp values (for
        // example the calibration center), and that sanitized copy is what
        // must be saved to disk and shown in the UI.
        let fresh = self.client.get_config().unwrap_or_else(|| self.config.clone());
        self.config = fresh.clone();
        self.saved_config = fresh.clone();
        self.epoch += 1;
        if !store::save_config(&fresh) {
            let msg = "Saved to the driver, but the settings file could not be written. The settings will reset after a restart or re-plug.".to_string();
            store::app_log(&format!("Saved settings to driver: {} (config file write failed)", fresh.summary()));
            self.alert_message = Some(msg);
            return;
        }
        store::app_log(&format!("Saved settings to driver: {}", fresh.summary()));
        self.saved_flash_until = Some(flash);
    }

    // MARK: Logs

    fn refresh_logs(&mut self) {
        let mut driver_log = String::new();
        if self.demo {
            driver_log = demo::demo_driver_log(&self.version);
        } else if self.client.is_open() {
            driver_log = self.client.get_log();
        }
        let app_log = if self.demo { demo::demo_app_log(&self.version) } else { store::read_log_tail(40000) };
        let d = driver_log.trim_matches('\n').to_string();
        let a = app_log.trim_matches('\n').to_string();
        let text = format!(
            "===== DRIVER LOG (HORIGIPWheel kext) =====\n{}\n\n===== APP LOG =====\n{}\n",
            if d.is_empty() { "(no driver log)" } else { &d },
            if a.is_empty() { "(no app log)" } else { &a }
        );
        // Only bump the epoch when the text changed, so an idle Logs tab
        // does not push the whole log every 1.5 s.
        if text != self.log_text {
            self.log_text = text;
            self.log_epoch += 1;
        }
    }

    fn copy_logs(&mut self) {
        self.refresh_logs();
        // Demo mode is a preview only: it must not change the real clipboard.
        if self.demo {
            return;
        }
        use std::io::Write;
        let copied = (|| -> bool {
            let mut child = match std::process::Command::new("/usr/bin/pbcopy")
                .stdin(std::process::Stdio::piped())
                .spawn()
            {
                Ok(c) => c,
                Err(_) => return false,
            };
            let wrote = match child.stdin.take() {
                Some(mut stdin) => stdin.write_all(self.log_text.as_bytes()).is_ok(),
                None => true,
            };
            if !wrote {
                let _ = child.kill();
                let _ = child.wait();
                return false;
            }
            child.wait().map(|s| s.success()).unwrap_or(false)
        })();
        if copied {
            store::app_log(&format!("Logs copied to clipboard ({} characters)", self.log_text.chars().count()));
            self.copy_flash_until = Some(Instant::now() + Duration::from_millis(1500));
        } else {
            store::app_log("Could not copy logs to the clipboard");
        }
    }

    fn clear_driver_log(&mut self) {
        if self.demo {
            return;
        }
        if self.client.clear_log() {
            store::app_log("Driver log cleared");
        } else {
            store::app_log(&format!("Could not clear the driver log: {}", self.client.last_error));
        }
        self.refresh_logs();
    }

    // MARK: Install / restart

    fn install_driver(&mut self, arc: &Arc<Mutex<Model>>) {
        // Demo mode is a preview only: it must never start a real install.
        if self.busy_installing || self.demo {
            return;
        }
        let source = driver::install_source();
        store::app_log("Installing bundled driver");
        let source = match source {
            Some(s) => s,
            None => {
                self.alert_message = Some("HORIGIPWheel.kext was not found inside the app.".into());
                return;
            }
        };
        self.busy_installing = true;
        self.setup = SetupState::Installing;
        let arc2 = arc.clone();
        std::thread::spawn(move || {
            let error = driver::install_kext(&source);
            let mut m = arc2.lock().unwrap_or_else(|e| e.into_inner());
            m.busy_installing = false;
            m.last_install_check = None;
            m.install_check_in_flight = false;
            m.install_check_generation += 1;
            m.recheck_pending = false;
            match error {
                Err(e) => {
                    store::app_log(&format!("Install failed: {}", e));
                    m.alert_message = Some(format!("Install failed: {}", e));
                }
                Ok(()) => store::app_log("Driver installed"),
            }
            m.setup = SetupState::Checking;
            m.refresh_setup(&arc2);
        });
    }

    fn restart_mac(&mut self) {
        // Demo mode is a preview only: it must never ask to restart the Mac.
        if self.demo {
            return;
        }
        store::app_log("Restart requested from app");
        std::thread::spawn(|| {
            let script = "do shell script \"(sleep 1; /sbin/shutdown -r now) >/dev/null 2>&1 &\" with administrator privileges";
            let (status, output) = crate::update::run_osascript_timeout(script, 120);
            let out = output.trim().to_string();
            store::app_log(&format!(
                "Restart request finished (status {}{})",
                status,
                if out.is_empty() { String::new() } else { format!(": {}", out) }
            ));
        });
    }

    // MARK: State push (Rust -> JS)

    fn push_payload(&mut self) -> String {
        let now = Instant::now();
        let saved_flash = self.saved_flash_until.map(|t| t > now).unwrap_or(false);
        let copy_flash = self.copy_flash_until.map(|t| t > now).unwrap_or(false);
        let setup = match &self.setup {
            SetupState::Checking => json!({ "kind": "checking" }),
            SetupState::NotInstalled => json!({ "kind": "notInstalled" }),
            SetupState::UpdateRequired { installed } => json!({ "kind": "updateRequired", "installed": installed }),
            SetupState::Installing => json!({ "kind": "installing" }),
            SetupState::RestartRequired { installed, loaded } => {
                json!({ "kind": "restartRequired", "installed": installed, "loaded": loaded })
            }
            SetupState::DriverInstalledNoWheel { installed } => json!({ "kind": "noWheel", "installed": installed }),
            SetupState::WheelDetected(info) => json!({ "kind": "wheelDetected", "info": info_json(info) }),
            SetupState::Ready => json!({ "kind": "ready" }),
        };
        let info = self.info.as_ref().map(info_json);
        let logs = if self.log_epoch != self.sent_log_epoch {
            self.sent_log_epoch = self.log_epoch;
            Value::String(self.log_text.clone())
        } else {
            Value::Null
        };
        let l = &self.live;
        let payload = json!({
            "setup": setup,
            "info": info,
            "tab": self.tab,
            "epoch": self.epoch,
            "config": &self.config,
            "live": {
                "active": l.active,
                "hasInput": l.has_ever_had_input(),
                "recent": l.has_recent_input(),
                "age": l.input_age_ms,
                "packets": l.input_packets,
                "gip": l.gip_buttons,
                "rawSteer": l.raw_steer,
                "rawBrake": l.raw_brake,
                "rawGas": l.raw_gas,
                "guide": l.guide_pressed,
                "hid": l.hid_buttons,
                "lt": l.hid_lt,
                "rt": l.hid_rt,
                "outLX": l.out_lx,
                "remapActive": l.remap_active
            },
            "hasUnsaved": self.has_unsaved_changes(),
            "savedFlash": saved_flash,
            "copyFlash": copy_flash,
            "logEpoch": self.log_epoch,
            "logs": logs,
            "alert": self.alert_message,
            "version": &self.version
        });
        payload.to_string()
    }
}

fn info_json(i: &HoriInfo) -> Value {
    json!({ "model": i.model, "version": i.version, "usb": i.usb_id(), "active": i.is_active() })
}

// MARK: - IPC (JS -> Rust)

fn handle_ipc(body: &str, model: &Arc<Mutex<Model>>, proxy: &tao::event_loop::EventLoopProxy<UserEvent>) {
    let v: Value = match serde_json::from_str(body) {
        Ok(v) => v,
        Err(_) => return,
    };
    let cmd = v.get("cmd").and_then(|c| c.as_str()).unwrap_or("");
    if cmd == "uiReady" {
        // The page is loaded now: force the next push to send the full log
        // snapshot, because an earlier push may have run before the script.
        let mut m = model.lock().unwrap_or_else(|e| e.into_inner());
        m.sent_log_epoch = u64::MAX;
        return;
    }
    if cmd == "drag" {
        let _ = proxy.send_event(UserEvent::Drag);
        return;
    }
    if cmd == "quit" {
        let _ = proxy.send_event(UserEvent::Quit);
        return;
    }
    let mut m = model.lock().unwrap_or_else(|e| e.into_inner());
    match cmd {
        "tab" => {
            if let Some(t) = v.get("tab").and_then(|t| t.as_str()).and_then(normalize_tab) {
                m.tab = t;
                if t == "logs" && m.is_ready() {
                    m.refresh_logs();
                }
            }
        }
        "config" => {
            if let Some(patch) = v.get("patch") {
                let rd = patch.get("rangeDeg").and_then(|x| x.as_u64());
                let sen = patch.get("sensitivity").and_then(|x| x.as_u64());
                let dz = patch.get("deadzonePct10").and_then(|x| x.as_u64());
                m.update_config(
                    |c| {
                        if let Some(x) = rd {
                            c.range_deg = x.min(65535) as u16;
                        }
                        if let Some(x) = sen {
                            c.sensitivity = x.min(65535) as u16;
                        }
                        if let Some(x) = dz {
                            c.deadzone_pct10 = x.min(65535) as u16;
                        }
                    },
                    false,
                );
            }
        }
        "remap" => {
            let src = v.get("src").and_then(|x| x.as_u64()).unwrap_or(999) as usize;
            let dst = v.get("dst").and_then(|x| x.as_i64()).unwrap_or(-1);
            m.set_remap(src, dst);
        }
        "resetAll" => m.reset_all(),
        "resetSteering" => m.reset_steering(),
        "resetCalibration" => m.reset_calibration(),
        "zeroCenter" => m.zero_center(),
        "setLeftLock" => m.set_left_lock(),
        "setRightLock" => m.set_right_lock(),
        "save" => m.save(),
        "copyLogs" => m.copy_logs(),
        "refreshLogs" => {
            m.refresh_logs();
            // Explicit refresh must resend the logs even when the text is unchanged.
            m.sent_log_epoch = u64::MAX;
        }
        "clearDriverLog" => m.clear_driver_log(),
        "continue" => m.continue_to_app(model),
        "checkAgain" => m.check_again(model),
        "installDriver" => m.install_driver(model),
        "restartMac" => m.restart_mac(),
        "dismissAlert" => m.alert_message = None,
        _ => {}
    }
}

// MARK: - Window

fn build_html() -> String {
    let html = include_str!("../web/index.html");
    let css = include_str!("../web/styles.css");
    let js = include_str!("../web/app.js");
    html.replace("/*__STYLES__*/", css).replace("/*__SCRIPT__*/", js)
}

/// Id of the File > Save to Driver menu item (handled in the 50 ms tick).
#[cfg(target_os = "macos")]
const SAVE_MENU_ID: &str = "save-driver";

/// Standard macOS menu bar: app menu (About, Hide, Quit), File (Save to
/// Driver, Cmd+S), Edit (copy/paste for the log text) and Window (Minimize,
/// Zoom, Close).  All items are native, so Cmd+S, Cmd+Q, Cmd+W, Cmd+M, Cmd+H
/// and Cmd+C reach AppKit directly.
#[cfg(target_os = "macos")]
fn install_menu_bar() {
    use muda::accelerator::{Accelerator, Code, Modifiers};
    use muda::{AboutMetadata, Menu, MenuItem, PredefinedMenuItem, Submenu};
    let menu = Menu::new();

    let app_menu = Submenu::new("HORIDriver Tool", true);
    app_menu.append_items(&[
        &PredefinedMenuItem::about(
            None,
            Some(AboutMetadata {
                name: Some("HORIDriver Tool".to_string()),
                version: Some(store::bundle_version()),
                ..Default::default()
            }),
        ),
        &PredefinedMenuItem::separator(),
        &PredefinedMenuItem::services(None),
        &PredefinedMenuItem::separator(),
        &PredefinedMenuItem::hide(None),
        &PredefinedMenuItem::hide_others(None),
        &PredefinedMenuItem::show_all(None),
        &PredefinedMenuItem::separator(),
        &PredefinedMenuItem::quit(None),
    ])
    .expect("app menu items");

    let edit_menu = Submenu::new("Edit", true);
    edit_menu.append_items(&[
        &PredefinedMenuItem::undo(None),
        &PredefinedMenuItem::redo(None),
        &PredefinedMenuItem::separator(),
        &PredefinedMenuItem::cut(None),
        &PredefinedMenuItem::copy(None),
        &PredefinedMenuItem::paste(None),
        &PredefinedMenuItem::select_all(None),
    ])
    .expect("edit menu items");

    let window_menu = Submenu::new("Window", true);
    window_menu.append_items(&[
        &PredefinedMenuItem::minimize(None),
        &PredefinedMenuItem::maximize(None),
        &PredefinedMenuItem::separator(),
        &PredefinedMenuItem::close_window(None),
        &PredefinedMenuItem::separator(),
        &PredefinedMenuItem::bring_all_to_front(None),
    ])
    .expect("window menu items");

    let file_menu = Submenu::new("File", true);
    let save_item = MenuItem::with_id(
        SAVE_MENU_ID,
        "Save to Driver",
        true,
        Some(Accelerator::new(Modifiers::META, Code::KeyS)),
    );
    file_menu.append(&save_item).expect("file menu item");

    menu.append_items(&[&app_menu, &file_menu, &edit_menu, &window_menu])
        .expect("menu bar items");
    menu.init_for_nsapp();
    window_menu.set_as_windows_menu_for_nsapp();
    // Keep the root menu alive for the life of the app: muda's Drop removes
    // the native main menu from NSApp when the last handle goes away.
    std::mem::forget(menu);
}

pub fn run_gui() -> wry::Result<()> {
    let args: Vec<String> = std::env::args_os().map(|a| a.to_string_lossy().into_owned()).collect();
    let demo = args.iter().any(|a| a == "--demo");
    // Register the notification delegate and actions at launch so a click
    // that macOS delivers to the open app window still reaches the handler.
    // Demo mode is a preview only: it must not register for notifications or
    // handle a Restart Now action.
    if !demo && objc2_foundation::NSBundle::mainBundle().bundleIdentifier().is_some() {
        crate::notify::setup();
    }
    let skip_setup = args.iter().any(|a| a == "--skip-setup");
    let start_tab: &'static str = args
        .iter()
        .position(|a| a == "--tab")
        .and_then(|i| args.get(i + 1))
        .and_then(|t| normalize_tab(t))
        .unwrap_or("remap");

    let model = Arc::new(Mutex::new(Model::new(demo, start_tab, skip_setup)));

    let event_loop = EventLoopBuilder::<UserEvent>::with_user_event().build();
    let window = WindowBuilder::new()
        .with_title("HORIDriver Tool")
        .with_inner_size(LogicalSize::new(980.0, 660.0))
        .with_min_inner_size(LogicalSize::new(980.0, 660.0))
        .with_titlebar_transparent(true)
        .with_fullsize_content_view(true)
        .with_title_hidden(true)
        .build(&event_loop)
        .expect("could not create the window");

    let proxy = event_loop.create_proxy();
    let proxy_ipc = proxy.clone();
    let model_ipc = model.clone();
    let handler = move |req: Request<String>| {
        handle_ipc(req.body(), &model_ipc, &proxy_ipc);
    };

    let html = build_html();
    let webview = WebViewBuilder::new()
        .with_html(html)
        .with_ipc_handler(handler)
        // The page has no links, and its IPC bridge can trigger admin prompts:
        // never let the webview navigate to anything but the bundled content.
        .with_navigation_handler(|url| url == "about:blank")
        .with_accept_first_mouse(true)
        .build(&window)?;

    {
        let mut m = model.lock().unwrap_or_else(|e| e.into_inner());
        m.start(&model);
    }

    let mut webview = Some(webview);
    let mut next_tick = Instant::now();
    let mut menu_installed = false;
    event_loop.run(move |event, _, control_flow| {
        *control_flow = ControlFlow::WaitUntil(Instant::now() + Duration::from_millis(50));
        match event {
            Event::NewEvents(StartCause::ResumeTimeReached { .. }) | Event::MainEventsCleared => {
                if Instant::now() >= next_tick {
                    next_tick = Instant::now() + Duration::from_millis(50);
                    // Install the menu bar after startup: Tao sets up its own
                    // minimal app menu while the app finishes launching.
                    #[cfg(target_os = "macos")]
                    if !menu_installed {
                        install_menu_bar();
                        menu_installed = true;
                    }
                    // File > Save to Driver (Cmd+S) arrives on the native menu
                    // channel; run it before this tick's push.
                    let mut menu_save = false;
                    #[cfg(target_os = "macos")]
                    if menu_installed {
                        while let Ok(ev) = muda::MenuEvent::receiver().try_recv() {
                            if ev.id() == SAVE_MENU_ID {
                                menu_save = true;
                            }
                        }
                    }
                    let payload = {
                        let mut m = model.lock().unwrap_or_else(|e| e.into_inner());
                        if menu_save {
                            m.save();
                        }
                        m.tick(&model);
                        m.push_payload()
                    };
                    if let Some(wv) = &webview {
                        let js = format!("window.__hPush && window.__hPush({});", payload);
                        let _ = wv.evaluate_script(&js);
                    }
                }
            }
            Event::UserEvent(UserEvent::Drag) => {
                let _ = window.drag_window();
            }
            Event::UserEvent(UserEvent::Quit) => {
                {
                    let mut m = model.lock().unwrap_or_else(|e| e.into_inner());
                    m.revert_unsaved_preview_on_quit();
                }
                webview.take();
                *control_flow = ControlFlow::Exit;
            }
            Event::WindowEvent { event: WindowEvent::CloseRequested, .. } => {
                {
                    let mut m = model.lock().unwrap_or_else(|e| e.into_inner());
                    m.revert_unsaved_preview_on_quit();
                }
                webview.take();
                *control_flow = ControlFlow::Exit;
            }
            // Quit from the Dock or the system menu does not send
            // CloseRequested: put the saved settings back here too.
            Event::LoopDestroyed => {
                let mut m = model.lock().unwrap_or_else(|e| e.into_inner());
                m.revert_unsaved_preview_on_quit();
            }
            _ => {}
        }
    });
}

#[cfg(test)]
mod model_tests {
    use super::*;

    fn demo_model() -> Arc<Mutex<Model>> {
        let arc = Arc::new(Mutex::new(Model::new(true, "remap", true)));
        {
            let mut m = arc.lock().unwrap();
            m.start(&arc);
        }
        arc
    }

    fn payload(m: &mut Model) -> Value {
        serde_json::from_str(&m.push_payload()).unwrap()
    }

    #[test]
    fn starts_ready_in_demo_and_payload_shape() {
        let arc = demo_model();
        let mut m = arc.lock().unwrap();
        assert!(m.is_ready());
        assert!(!m.has_unsaved_changes());
        assert_eq!(m.config, HoriConfig::default());
        let p = payload(&mut m);
        let mut keys: Vec<String> = p.as_object().unwrap().keys().cloned().collect();
        keys.sort();
        assert_eq!(
            keys,
            vec!["alert","config","copyFlash","epoch","hasUnsaved","info","live","logEpoch","logs","savedFlash","setup","tab","version"]
        );
        assert_eq!(p["setup"]["kind"], "ready");
        assert_eq!(p["tab"], "remap");
        assert_eq!(p["epoch"], 0);
        assert_eq!(p["hasUnsaved"], false);
        assert_eq!(p["savedFlash"], false);
        assert_eq!(p["copyFlash"], false);
        assert!(p["alert"].is_null());
        assert_eq!(p["version"], store::bundle_version());
        assert_eq!(p["info"]["model"], "HORI Racing Wheel Overdrive for Xbox Series X");
        assert_eq!(p["info"]["version"], store::bundle_version());
        assert!(p["logs"].is_string());
        for k in ["active","hasInput","recent","age","packets","gip","rawSteer","rawBrake","rawGas","guide","hid","lt","rt","outLX","remapActive"] {
            assert!(p["live"].get(k).is_some(), "missing live.{}", k);
        }
        // Second push must not resend the log text.
        let p2 = payload(&mut m);
        assert!(p2["logs"].is_null());
        assert_eq!(p2["logEpoch"], p["logEpoch"]);
    }

    #[test]
    fn tabs_normalize() {
        assert_eq!(normalize_tab("remap"), Some("remap"));
        assert_eq!(normalize_tab("sensitivity"), Some("sensitivity"));
        assert_eq!(normalize_tab("test"), Some("test"));
        assert_eq!(normalize_tab("logs"), Some("logs"));
        for bad in ["", "Remap", "LOGS", " settings", "settings ", "x", "log"] {
            assert_eq!(normalize_tab(bad), None, "bad tab {:?}", bad);
        }
    }

    #[test]
    fn steering_updates_and_reset_epochs() {
        let arc = demo_model();
        let mut m = arc.lock().unwrap();
        assert_eq!(m.epoch, 0);
        m.update_config(|c| { c.range_deg = 540; c.sensitivity = 120; c.deadzone_pct10 = 20; }, true);
        assert_eq!(m.epoch, 1);
        assert!(m.has_unsaved_changes());
        // Same value: no change, no epoch bump.
        m.update_config(|c| { c.range_deg = 540; }, true);
        assert_eq!(m.epoch, 1);
        // bump_epoch=false leaves the epoch alone but still changes the config.
        m.update_config(|c| { c.range_deg = 720; }, false);
        assert_eq!(m.epoch, 1);
        assert_eq!(m.config.range_deg, 720);
        m.reset_steering();
        assert_eq!((m.config.range_deg, m.config.sensitivity, m.config.deadzone_pct10), (900, 100, 0));
        assert_eq!(m.epoch, 2);
        assert!(!m.has_unsaved_changes());
        m.update_config(|c| { c.range_deg = 360; }, false);
        m.reset_all();
        assert_eq!(m.config, HoriConfig::default());
        assert_eq!(m.epoch, 3);
        // Generation is preserved by updates and resets.
        m.config.generation = 7;
        m.update_config(|c| { c.range_deg = 540; }, true);
        assert_eq!(m.config.generation, 7);
        m.reset_all();
        assert_eq!(m.config.generation, 7);
    }

    #[test]
    fn remap_clamps_bounds() {
        let arc = demo_model();
        let mut m = arc.lock().unwrap();
        m.set_remap(0, 5);
        assert_eq!(m.config.remap[0], 5);
        assert_eq!(m.epoch, 0, "remap edits do not bump the epoch");
        m.set_remap(0, 999);
        assert_eq!(m.config.remap[0], 255);
        m.set_remap(1, -7);
        assert_eq!(m.config.remap[1], 0);
        let before = m.config.clone();
        m.set_remap(17, 3);
        m.set_remap(usize::MAX, 3);
        assert_eq!(m.config, before);
        assert_eq!(m.config.remap.len(), 17);
        assert!(m.has_unsaved_changes());
    }

    #[test]
    fn calibration_math_and_limits() {
        let arc = demo_model();
        let mut m = arc.lock().unwrap();
        m.live.raw_steer = 32767;
        m.zero_center();
        assert_eq!(m.config.steer_center, 30000);
        // Zero Center only widens the lock span; it never narrows existing locks.
        assert!(m.config.steer_left as i32 <= 29000);
        assert!(m.config.steer_right as i32 >= 31000);
        m.config.steer_left = 32767; // bad left lock: must be pushed to center-1000
        m.config.steer_right = -32768; // bad right lock: must be pushed to center+1000
        m.zero_center();
        assert_eq!(m.config.steer_left, 29000);
        assert_eq!(m.config.steer_right, 31000);
        m.live.raw_steer = -32768;
        m.zero_center();
        assert_eq!(m.config.steer_center, -30000);
        assert_eq!(m.config.steer_left, -31000, "left lock moved to center-1000");
        assert_eq!(m.config.steer_right, 31000, "right lock already above center+1000");
        m.live.raw_steer = 0;
        m.set_left_lock();
        assert_eq!(m.config.steer_left, -31000);
        m.live.raw_steer = -32768;
        m.set_right_lock();
        assert_eq!(m.config.steer_right, -29000);
        m.live.raw_steer = 32767;
        m.set_left_lock();
        assert_eq!(m.config.steer_left, -31000, "left lock stays 1000 below center");
        m.reset_calibration();
        assert_eq!((m.config.steer_center, m.config.steer_left, m.config.steer_right), (0, -32768, 32767));
        assert!(!m.has_unsaved_changes());
    }

    #[test]
    fn calibration_needs_wheel_input() {
        // No data yet: rawSteer is 0, so a saved center far from zero must not
        // let Zero Center or the lock buttons write a bogus value.
        let arc = demo_model();
        let mut m = arc.lock().unwrap();
        m.live = HoriState::zero();
        m.config.steer_center = 5000;
        m.saved_config = m.config.clone();
        let before = m.config.clone();
        m.zero_center();
        m.set_left_lock();
        m.set_right_lock();
        assert_eq!(m.config, before);
        assert_eq!(m.epoch, 0);
    }

    #[test]
    fn save_sets_flash_and_clears_unsaved() {
        let arc = demo_model();
        let mut m = arc.lock().unwrap();
        m.save();
        assert!(m.saved_flash_until.is_some());
        assert!(m.saved_flash_until.unwrap() > Instant::now());
        m.update_config(|c| { c.range_deg = 540; }, true);
        assert!(m.has_unsaved_changes());
        m.save();
        assert_eq!(m.saved_config.range_deg, 540);
        assert!(!m.has_unsaved_changes());
        let p = payload(&mut m);
        assert_eq!(p["savedFlash"], true);
        assert_eq!(p["hasUnsaved"], false);
        assert_eq!(p["config"]["rangeDeg"], 540);
    }

    #[test]
    fn logs_epoch_only_bumps_on_change() {
        let arc = demo_model();
        let mut m = arc.lock().unwrap();
        let e1 = m.log_epoch;
        assert!(e1 >= 1);
        assert!(m.log_text.contains(&format!("started ({})", store::bundle_version())));
        assert!(m.log_text.contains("===== APP LOG ====="));
        m.refresh_logs();
        assert_eq!(m.log_epoch, e1);
        m.tab = "logs";
        m.refresh_logs();
        assert_eq!(m.log_epoch, e1);
        m.clear_driver_log(); // demo: no-op, must not panic or bump the epoch
        assert_eq!(m.log_epoch, e1);
        let p = payload(&mut m);
        assert!(p["logs"].is_string());
        let p2 = payload(&mut m);
        assert!(p2["logs"].is_null());
    }

    #[test]
    fn setup_flow_demo_detected_then_continue() {
        let arc = Arc::new(Mutex::new(Model::new(true, "test", false)));
        let mut m = arc.lock().unwrap();
        m.start(&arc);
        assert!(matches!(m.setup, SetupState::WheelDetected(_)));
        assert!(!m.is_ready());
        assert!(!m.has_unsaved_changes());
        assert!(m.info.is_some());
        m.continue_to_app(&arc);
        assert!(m.is_ready());
        assert_eq!(m.tab, "test");
        assert!(!m.has_unsaved_changes());
        // Tick must be safe with a ready demo model.
        m.tick(&arc);
        m.tick(&arc);
        let p = payload(&mut m);
        assert_eq!(p["setup"]["kind"], "ready");
        assert_eq!(p["tab"], "test");
        // check_again in demo keeps the ready state once continued.
        m.check_again(&arc);
        assert!(m.is_ready());
    }

    #[test]
    fn version_compare_edges() {
        use crate::models::{compare_versions, compare_versions_simple, is_newer, normalize_version};
        assert_eq!(compare_versions("1.0.10", "1.0.9"), 1);
        assert_eq!(compare_versions("1.0.9", "1.0.10"), -1);
        assert_eq!(compare_versions("v1.0.1", "1.0.1"), 0);
        assert_eq!(compare_versions("1.0.1.1", "1.0.1"), 1);
        assert_eq!(compare_versions("1.0.1", "1.0.1.0"), 0);
        assert_eq!(compare_versions("01.2", "1.2"), 0);
        assert_eq!(compare_versions("2.0", "1.99.99"), 1);
        assert!(is_newer("1.0.1", "1.0.0"));
        assert!(!is_newer("1.0.1", "1.0.1"));
        assert!(!is_newer("1.0.0", "1.0.10"));
        assert!(is_newer("1.0.1", "1.0.1-rc1"));
        assert_eq!(normalize_version(" v1.0.0 "), "1.0.0");
        assert_eq!(compare_versions_simple("1.0.10", "1.0.9"), 1);
    }

    #[test]
    fn update_state_json_round_trip() {
        use crate::update::UpdateState;
        let st = UpdateState {
            last_check: Some("2026-12-24T22:00:00Z".into()),
            staged_version: Some("1.0.2".into()),
            installed_version: None,
            last_attempt_version: Some("1.0.2".into()),
            last_attempt_at: Some("2026-12-24T22:00:00Z".into()),
        };
        let s = serde_json::to_string_pretty(&st).unwrap();
        let v: Value = serde_json::from_str(&s).unwrap();
        assert_eq!(v["lastCheck"], "2026-12-24T22:00:00Z");
        assert_eq!(v["stagedVersion"], "1.0.2");
        assert!(v.get("installedVersion").is_none());
        let back: UpdateState = serde_json::from_str(&s).unwrap();
        assert_eq!(back.last_check, st.last_check);
        assert_eq!(back.staged_version, st.staged_version);
        assert_eq!(back.installed_version, None);
        assert_eq!(back.last_attempt_version, st.last_attempt_version);
        assert_eq!(back.last_attempt_at, st.last_attempt_at);
        // Unknown fields and nulls are tolerated (forward compatible).
        let back: UpdateState = serde_json::from_str(r#"{"lastCheck":null,"future":1}"#).unwrap();
        assert_eq!(back.last_check, None);
        assert_eq!(back.staged_version, None);
        assert_eq!(back.installed_version, None);
    }
}
