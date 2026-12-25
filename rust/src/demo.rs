//! Demo data for `--demo` (UI checks without the driver).  Mirrors the
//! demoLive()/demo logs of the Swift app.

use crate::models::{Control, HoriConfig, HoriState};
use std::time::{SystemTime, UNIX_EPOCH};

/// Seconds since 2001-01-01, the Swift reference date used by the demo mode
/// (Date().timeIntervalSinceReferenceDate).
pub fn demo_time() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64() - 978_307_200.0)
        .unwrap_or(0.0)
}

pub fn demo_live(config: &HoriConfig, t: f64) -> HoriState {
    // Truncate like the Swift demo (Int16(...) / UInt16(clamping: Int(...))).
    let raw_steer_i = (26000.0 * (t * 0.8).sin()) as i64;
    let raw_steer = raw_steer_i.clamp(-32767, 32767) as i16;
    let raw_gas_i = ((((t * 0.55).sin() + 1.0) / 2.0) * 1023.0) as i64;
    let raw_gas = raw_gas_i.clamp(0, 1023) as u16;
    let raw_brake_i = ((((t * 0.45).cos() + 1.0) / 2.0) * 350.0) as i64;
    let raw_brake = raw_brake_i.clamp(0, 1023) as u16;

    let mut gip: u16 = 0;
    if (t * 1.4) as i64 % 4 == 0 {
        gip |= 0x0010; // A
    }
    if (t * 0.9) as i64 % 5 == 0 {
        gip |= 0x0004; // Menu
    }
    if (t * 0.7) as i64 % 6 == 2 {
        gip |= 0x1000; // LB
    }

    let mut src_bits = [false; 17];
    for c in Control::ALL {
        if c.gip_bit() != 0 {
            src_bits[c.index()] = (gip & c.gip_bit()) != 0;
        }
    }
    let mut hid_buttons: u16 = 0;
    for c in Control::ALL {
        if c.is_pedal() {
            continue;
        }
        let idx = c.index();
        if !src_bits[idx] {
            continue;
        }
        let dst = config.remap.get(idx).copied().unwrap_or(idx as u8);
        if let Some(dc) = Control::from_index(dst as usize) {
            if dc.xbox_bit() != 0 {
                hid_buttons |= dc.xbox_bit();
            }
        }
    }

    let mut hid_lt: u8 = 0;
    let mut hid_rt: u8 = 0;
    let btn_l = (raw_brake >> 2) as u8;
    let btn_r = (raw_gas >> 2) as u8;
    let apply_pedal = |src: usize, value: u8, buttons: &mut u16, out_l: &mut u8, out_r: &mut u8| {
        let dst = config.remap.get(src).copied().unwrap_or(src as u8);
        if let Some(dc) = Control::from_index(dst as usize) {
            if dc.xbox_bit() != 0 {
                if value >= 128 {
                    *buttons |= dc.xbox_bit();
                }
            } else if dc == Control::Brake {
                *out_l = (*out_l).max(value);
            } else if dc == Control::Gas {
                *out_r = (*out_r).max(value);
            }
        }
    };
    apply_pedal(Control::Brake.index(), btn_l, &mut hid_buttons, &mut hid_lt, &mut hid_rt);
    apply_pedal(Control::Gas.index(), btn_r, &mut hid_buttons, &mut hid_lt, &mut hid_rt);

    let dz = config.deadzone_pct10 as f64 / 1000.0;
    let mut norm = raw_steer as f64 / 32767.0;
    if norm.abs() <= dz {
        norm = 0.0;
    } else if dz > 0.0 {
        norm = (norm - if norm < 0.0 { -dz } else { dz }) / (1.0 - dz);
    }
    let scale = (900.0 / config.range_deg.max(1) as f64) * (config.sensitivity as f64 / 100.0);
    let out_lx_i = (norm * scale * 32767.0) as i64;
    let out_lx = out_lx_i.clamp(-32767, 32767) as i16;

    HoriState {
        active: true,
        input_age_ms: 14,
        input_packets: (((t * 50.0) as u64) % 100000) as u32,
        gip_buttons: gip,
        raw_steer,
        raw_ly: 0,
        raw_rx: 0,
        raw_ry: 0,
        raw_brake,
        raw_gas,
        guide_pressed: false,
        hid_buttons,
        hid_lt,
        hid_rt,
        out_lx,
        out_ly: 0,
        out_rx: 0,
        out_ry: 0,
        config_generation: config.generation,
        remap_active: !config.is_default(),
    }
}

/// Demo driver log text.  The version is passed in so `--demo` always shows
/// the running build version, like the real driver does.
pub fn demo_driver_log(version: &str) -> String {
    format!(
        "[   31.204] started ({version})\n\
[   31.318] device: HORI Racing Wheel Overdrive for Xbox Series X (USB 0f0d:0152)\n\
[   31.320] interface opened, in=0x4a02(ep 82) out=0x4a01(ep 02) same=0 timer=1\n\
[   31.451] announce received (initSent=0)\n\
[   31.660] sending GIP startup: power on, LED on, security passed\n\
[   31.842] emit 20 bytes -> rc=0x0 buf=1\n\
[   64.905] config saved (gen 1): range=540 deg, sensitivity=100%, deadzone=0.0%, center=0, left=-32768, right=32767, remaps=1"
    )
}

/// Demo app log text (same format as the real app log).
pub fn demo_app_log(version: &str) -> String {
    format!(
        "[2026-12-23 11:53:17.428] [app] HORIDriver Tool launched\n\
[2026-12-23 11:53:18.922] [agent] Background agent started\n\
[2026-12-23 11:53:21.015] [app] Wheel detected: HORI Racing Wheel Overdrive for Xbox Series X, driver {version}, USB 0F0D:0152\n\
[2026-12-23 11:53:24.380] [app] Saved settings to driver: range=540deg sens=100% deadzone=0.0% center=0 left=-32768 right=32767 remaps=1"
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn demo_logs_use_the_given_version() {
        let d = demo_driver_log("9.9.9");
        assert!(d.contains("started (9.9.9)"));
        assert!(!d.contains("1.0.1"));
        let a = demo_app_log("9.9.9");
        assert!(a.contains("driver 9.9.9, USB 0F0D:0152"));
        assert!(!a.contains("1.0.1"));
    }
}
