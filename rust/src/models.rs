//! Data models shared with the HORIGIPWheel driver.  The byte layouts and
//! JSON shapes match the Swift app, so both editions use the same config file
//! and the same driver ABI.

use serde::{Deserialize, Serialize};

pub const HORI_CONTROL_NONE: u8 = 255;

// MARK: - Logical controls (must match HORIProtocol.h order)

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
#[repr(usize)]
pub enum Control {
    A = 0,
    B,
    X,
    Y,
    LB,
    RB,
    Start,
    Back,
    LS,
    RS,
    DUp,
    DDown,
    DLeft,
    DRight,
    Guide,
    Brake,
    Gas,
}

impl Control {
    pub const ALL: [Control; 17] = [
        Control::A,
        Control::B,
        Control::X,
        Control::Y,
        Control::LB,
        Control::RB,
        Control::Start,
        Control::Back,
        Control::LS,
        Control::RS,
        Control::DUp,
        Control::DDown,
        Control::DLeft,
        Control::DRight,
        Control::Guide,
        Control::Brake,
        Control::Gas,
    ];

    pub fn from_index(i: usize) -> Option<Control> {
        Self::ALL.get(i).copied()
    }

    pub fn index(self) -> usize {
        self as usize
    }

    pub fn title(self) -> &'static str {
        match self {
            Control::A => "A",
            Control::B => "B",
            Control::X => "X",
            Control::Y => "Y",
            Control::LB => "LB (left bumper)",
            Control::RB => "RB (right bumper)",
            Control::Start => "Menu (Start)",
            Control::Back => "View (Back)",
            Control::LS => "Left stick click",
            Control::RS => "Right stick click",
            Control::DUp => "D-pad Up",
            Control::DDown => "D-pad Down",
            Control::DLeft => "D-pad Left",
            Control::DRight => "D-pad Right",
            Control::Guide => "Guide (Xbox button)",
            Control::Brake => "Brake pedal (LT)",
            Control::Gas => "Gas pedal (RT)",
        }
    }

    pub fn short_title(self) -> &'static str {
        match self {
            Control::A => "A",
            Control::B => "B",
            Control::X => "X",
            Control::Y => "Y",
            Control::LB => "LB",
            Control::RB => "RB",
            Control::Start => "MENU",
            Control::Back => "VIEW",
            Control::LS => "LS",
            Control::RS => "RS",
            Control::DUp => "UP",
            Control::DDown => "DOWN",
            Control::DLeft => "LEFT",
            Control::DRight => "RIGHT",
            Control::Guide => "GUIDE",
            Control::Brake => "BRAKE",
            Control::Gas => "GAS",
        }
    }

    pub fn is_pedal(self) -> bool {
        matches!(self, Control::Brake | Control::Gas)
    }

    /// Raw GIP button bit (see kext gipToControl()).
    pub fn gip_bit(self) -> u16 {
        match self {
            Control::Start => 0x0004,
            Control::Back => 0x0008,
            Control::A => 0x0010,
            Control::B => 0x0020,
            Control::X => 0x0040,
            Control::Y => 0x0080,
            Control::DUp => 0x0100,
            Control::DDown => 0x0200,
            Control::DLeft => 0x0400,
            Control::DRight => 0x0800,
            Control::LB => 0x1000,
            Control::RB => 0x2000,
            Control::LS => 0x4000,
            Control::RS => 0x8000,
            _ => 0,
        }
    }

    /// Xbox 360 HID button bit (see Xbox360HIDDescriptor.h).  Zero for pedals.
    pub fn xbox_bit(self) -> u16 {
        match self {
            Control::A => 0x1000,
            Control::B => 0x2000,
            Control::X => 0x4000,
            Control::Y => 0x8000,
            Control::LB => 0x0100,
            Control::RB => 0x0200,
            Control::Start => 0x0010,
            Control::Back => 0x0020,
            Control::LS => 0x0040,
            Control::RS => 0x0080,
            Control::DUp => 0x0001,
            Control::DDown => 0x0002,
            Control::DLeft => 0x0004,
            Control::DRight => 0x0008,
            Control::Guide => 0x0400,
            Control::Brake | Control::Gas => 0,
        }
    }
}

// MARK: - Byte helpers

fn u16_at(d: &[u8], o: usize) -> u16 {
    u16::from_le_bytes([d[o], d[o + 1]])
}
fn i16_at(d: &[u8], o: usize) -> i16 {
    i16::from_le_bytes([d[o], d[o + 1]])
}
fn u32_at(d: &[u8], o: usize) -> u32 {
    u32::from_le_bytes([d[o], d[o + 1], d[o + 2], d[o + 3]])
}
fn i32_at(d: &[u8], o: usize) -> i32 {
    i32::from_le_bytes([d[o], d[o + 1], d[o + 2], d[o + 3]])
}
fn c_string(d: &[u8], offset: usize, length: usize) -> String {
    let slice = &d[offset..offset + length];
    let end = slice.iter().position(|&b| b == 0).unwrap_or(slice.len());
    String::from_utf8_lossy(&slice[..end]).into_owned()
}

// MARK: - Configuration

/// Field order matches the Swift JSON output (pretty printed, sorted keys).
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct HoriConfig {
    pub deadzone_pct10: u16,
    pub generation: u32,
    pub range_deg: u16,
    pub remap: Vec<u8>,
    pub sensitivity: u16,
    pub steer_center: i16,
    pub steer_left: i16,
    pub steer_right: i16,
}

impl Default for HoriConfig {
    fn default() -> Self {
        HoriConfig {
            deadzone_pct10: 0,
            generation: 0,
            range_deg: 900,
            remap: (0..17u8).collect(),
            sensitivity: 100,
            steer_center: 0,
            steer_left: -32768,
            steer_right: 32767,
        }
    }
}

/// JSON decode matches the Swift app (HORIConfig.init(from:)): missing or
/// null fields use the default, whole-number floats are accepted, and a
/// remap list with the wrong length falls back to the identity map.  The
/// result is sanitized like the Swift decoder does.
impl<'de> Deserialize<'de> for HoriConfig {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        use serde::de::Error as DeError;
        let value = serde_json::Value::deserialize(deserializer)?;
        let obj = value
            .as_object()
            .ok_or_else(|| D::Error::custom("config must be a JSON object"))?;
        let d = HoriConfig::default();

        // Integer value from a JSON number: null is handled by the caller;
        // integral floats like 540.0 count, strings/bools/fractions do not.
        fn number_to_i128(v: &serde_json::Value, key: &str) -> Result<Option<i128>, String> {
            match v {
                serde_json::Value::Null => Ok(None),
                serde_json::Value::Number(n) => {
                    if let Some(i) = n.as_i64() {
                        Ok(Some(i as i128))
                    } else if let Some(u) = n.as_u64() {
                        Ok(Some(u as i128))
                    } else if let Some(f) = n.as_f64() {
                        if f.is_finite() && f.fract() == 0.0 && (-1.0e18..=1.0e18).contains(&f) {
                            Ok(Some(f as i128))
                        } else {
                            Err(format!("invalid value for {}", key))
                        }
                    } else {
                        Err(format!("invalid value for {}", key))
                    }
                }
                _ => Err(format!("invalid value for {}", key)),
            }
        }

        fn int_field<T: TryFrom<i128>>(
            obj: &serde_json::Map<String, serde_json::Value>,
            key: &str,
            default: T,
        ) -> Result<T, String> {
            match obj.get(key) {
                None => Ok(default),
                Some(v) => match number_to_i128(v, key)? {
                    None => Ok(default),
                    Some(i) => T::try_from(i).map_err(|_| format!("{} out of range", key)),
                },
            }
        }

        let remap: Vec<u8> = match obj.get("remap") {
            None => d.remap.clone(),
            Some(serde_json::Value::Null) => d.remap.clone(),
            Some(serde_json::Value::Array(items)) => {
                let mut out = Vec::with_capacity(items.len());
                for item in items {
                    let n = number_to_i128(item, "remap")
                        .map_err(D::Error::custom)?
                        .ok_or_else(|| D::Error::custom("invalid value for remap"))?;
                    if !(0..=255).contains(&n) {
                        return Err(D::Error::custom("remap value out of range"));
                    }
                    out.push(n as u8);
                }
                if out.len() == 17 {
                    out
                } else {
                    d.remap.clone()
                }
            }
            Some(_) => return Err(D::Error::custom("invalid value for remap")),
        };

        let cfg = HoriConfig {
            deadzone_pct10: int_field(&obj, "deadzonePct10", d.deadzone_pct10).map_err(D::Error::custom)?,
            generation: int_field(&obj, "generation", 0u32).map_err(D::Error::custom)?,
            range_deg: int_field(&obj, "rangeDeg", d.range_deg).map_err(D::Error::custom)?,
            remap,
            sensitivity: int_field(&obj, "sensitivity", d.sensitivity).map_err(D::Error::custom)?,
            steer_center: int_field(&obj, "steerCenter", d.steer_center).map_err(D::Error::custom)?,
            steer_left: int_field(&obj, "steerLeft", d.steer_left).map_err(D::Error::custom)?,
            steer_right: int_field(&obj, "steerRight", d.steer_right).map_err(D::Error::custom)?,
        };
        Ok(cfg.sanitized())
    }
}

impl HoriConfig {
    pub const CONFIG_SIZE: usize = 44;
    pub const CONFIG_VERSION: u32 = 1;

    /// Clamp every field to what the driver accepts (see sanitizeConfig in
    /// HORIGIPWheel.cpp).  Invalid remap entries fall back to identity.
    pub fn sanitized(&self) -> HoriConfig {
        let mut c = self.clone();
        let mut r = vec![0u8; 17];
        for i in 0..17 {
            let v: u8 = if i < c.remap.len() { c.remap[i] } else { i as u8 };
            r[i] = if v < 17 || v == HORI_CONTROL_NONE { v } else { i as u8 };
        }
        c.remap = r;

        let center = (c.steer_center as i32).clamp(-30000, 30000);
        c.steer_center = center as i16;
        let mut left = c.steer_left as i32;
        let mut right = c.steer_right as i32;
        if left > center - 1000 {
            left = center - 1000;
        }
        if left < -32768 {
            left = -32768;
        }
        if right < center + 1000 {
            right = center + 1000;
        }
        if right > 32767 {
            right = 32767;
        }
        c.steer_left = left as i16;
        c.steer_right = right as i16;
        c.deadzone_pct10 = c.deadzone_pct10.min(500);
        c.range_deg = c.range_deg.clamp(90, 1080);
        c.sensitivity = c.sensitivity.clamp(50, 200);
        c
    }

    pub fn same_settings(&self, other: &HoriConfig) -> bool {
        self.remap == other.remap
            && self.steer_center == other.steer_center
            && self.steer_left == other.steer_left
            && self.steer_right == other.steer_right
            && self.deadzone_pct10 == other.deadzone_pct10
            && self.range_deg == other.range_deg
            && self.sensitivity == other.sensitivity
    }

    pub fn is_default(&self) -> bool {
        self.same_settings(&HoriConfig::default())
    }

    /// Controls that are not mapped to themselves ("Nothing" counts as changed).
    pub fn changed_remap_count(&self) -> usize {
        (0..17)
            .filter(|&i| {
                let dst = if i < self.remap.len() { self.remap[i] } else { i as u8 };
                dst != i as u8
            })
            .count()
    }

    pub fn deadzone_percent(&self) -> f64 {
        self.deadzone_pct10 as f64 / 10.0
    }

    pub fn half_range_degrees(&self) -> i32 {
        self.range_deg as i32 / 2
    }

    pub fn destination(&self, source: Control) -> usize {
        let i = source.index();
        if i < self.remap.len() {
            self.remap[i] as usize
        } else {
            i
        }
    }

    pub fn destination_name(&self, source: Control) -> String {
        let d = self.destination(source);
        if d == HORI_CONTROL_NONE as usize {
            return "Nothing (disabled)".to_string();
        }
        Control::from_index(d)
            .map(|c| c.title().to_string())
            .unwrap_or_else(|| "Nothing (disabled)".to_string())
    }

    pub fn encode(&self) -> [u8; HoriConfig::CONFIG_SIZE] {
        let mut d = [0u8; HoriConfig::CONFIG_SIZE];
        d[0..4].copy_from_slice(&(HoriConfig::CONFIG_SIZE as u32).to_le_bytes());
        d[4..8].copy_from_slice(&HoriConfig::CONFIG_VERSION.to_le_bytes());
        for i in 0..17 {
            d[8 + i] = if i < self.remap.len() { self.remap[i] } else { i as u8 };
        }
        d[28..30].copy_from_slice(&self.steer_center.to_le_bytes());
        d[30..32].copy_from_slice(&self.steer_left.to_le_bytes());
        d[32..34].copy_from_slice(&self.steer_right.to_le_bytes());
        d[34..36].copy_from_slice(&self.deadzone_pct10.to_le_bytes());
        d[36..38].copy_from_slice(&self.range_deg.to_le_bytes());
        d[38..40].copy_from_slice(&self.sensitivity.to_le_bytes());
        d[40..44].copy_from_slice(&self.generation.to_le_bytes());
        d
    }

    pub fn decode(data: &[u8]) -> Option<HoriConfig> {
        if data.len() < HoriConfig::CONFIG_SIZE {
            return None;
        }
        if u32_at(data, 0) != HoriConfig::CONFIG_SIZE as u32 || u32_at(data, 4) != HoriConfig::CONFIG_VERSION {
            return None;
        }
        let mut r = vec![0u8; 17];
        r.copy_from_slice(&data[8..25]);
        Some(
            HoriConfig {
                remap: r,
                steer_center: i16_at(data, 28),
                steer_left: i16_at(data, 30),
                steer_right: i16_at(data, 32),
                deadzone_pct10: u16_at(data, 34),
                range_deg: u16_at(data, 36),
                sensitivity: u16_at(data, 38),
                generation: u32_at(data, 40),
            }
            .sanitized(),
        )
    }

    pub fn summary(&self) -> String {
        format!(
            "range={}deg sens={}% deadzone={:.1}% center={} left={} right={} remaps={}",
            self.range_deg,
            self.sensitivity,
            self.deadzone_percent(),
            self.steer_center,
            self.steer_left,
            self.steer_right,
            self.changed_remap_count()
        )
    }
}

// MARK: - Driver info

#[derive(Clone, Debug, PartialEq)]
pub struct HoriInfo {
    pub flags: u32,
    pub vendor_id: u32,
    pub product_id: u32,
    pub model: String,
    pub version: String,
    pub config_generation: u32,
    pub input_packets: u32,
    pub log_length: u32,
}

impl HoriInfo {
    /// Must match HORI_ABI_VERSION in driver/HORIGIPWheel/HORIProtocol.h.
    pub const ABI_VERSION: u32 = 3;

    pub fn is_active(&self) -> bool {
        self.flags & 1 != 0
    }

    pub fn usb_id(&self) -> String {
        format!("{:04X}:{:04X}", self.vendor_id, self.product_id)
    }

    pub fn decode(data: &[u8]) -> Option<HoriInfo> {
        if data.len() < 124 || u32_at(data, 0) != 0x4844_5249 || u32_at(data, 4) != HoriInfo::ABI_VERSION || u32_at(data, 8) != 124 {
            return None;
        }
        Some(HoriInfo {
            flags: u32_at(data, 12),
            vendor_id: u32_at(data, 16),
            product_id: u32_at(data, 20),
            model: c_string(data, 24, 64),
            version: c_string(data, 88, 24),
            config_generation: u32_at(data, 112),
            input_packets: u32_at(data, 116),
            log_length: u32_at(data, 120),
        })
    }
}

// MARK: - Live state

#[derive(Clone, Debug, PartialEq)]
pub struct HoriState {
    pub active: bool,
    pub input_age_ms: u32,
    pub input_packets: u32,
    pub gip_buttons: u16,
    pub raw_steer: i16,
    pub raw_ly: i16,
    pub raw_rx: i16,
    pub raw_ry: i16,
    pub raw_brake: u16,
    pub raw_gas: u16,
    pub guide_pressed: bool,
    pub hid_buttons: u16,
    pub hid_lt: u8,
    pub hid_rt: u8,
    pub out_lx: i16,
    pub out_ly: i16,
    pub out_rx: i16,
    pub out_ry: i16,
    pub config_generation: u32,
    pub remap_active: bool,
}

impl HoriState {
    pub fn zero() -> HoriState {
        HoriState {
            active: false,
            input_age_ms: 0xFFFF_FFFF,
            input_packets: 0,
            gip_buttons: 0,
            raw_steer: 0,
            raw_ly: 0,
            raw_rx: 0,
            raw_ry: 0,
            raw_brake: 0,
            raw_gas: 0,
            guide_pressed: false,
            hid_buttons: 0,
            hid_lt: 0,
            hid_rt: 0,
            out_lx: 0,
            out_ly: 0,
            out_rx: 0,
            out_ry: 0,
            config_generation: 0,
            remap_active: false,
        }
    }

    pub fn has_recent_input(&self) -> bool {
        self.input_age_ms != 0xFFFF_FFFF && self.input_age_ms < 3000
    }

    pub fn has_ever_had_input(&self) -> bool {
        self.input_age_ms != 0xFFFF_FFFF
    }

    pub fn decode(data: &[u8]) -> Option<HoriState> {
        if data.len() < 104 || u32_at(data, 0) != 0x4844_5354 || u32_at(data, 4) != 104 {
            return None;
        }
        Some(HoriState {
            active: u32_at(data, 8) != 0,
            input_age_ms: u32_at(data, 12),
            input_packets: u32_at(data, 16),
            gip_buttons: u32_at(data, 20) as u16,
            raw_steer: i32_at(data, 24) as i16,
            raw_ly: i32_at(data, 28) as i16,
            raw_rx: i32_at(data, 32) as i16,
            raw_ry: i32_at(data, 36) as i16,
            raw_brake: u32_at(data, 40) as u16,
            raw_gas: u32_at(data, 44) as u16,
            guide_pressed: u32_at(data, 48) != 0,
            hid_buttons: u32_at(data, 52) as u16,
            hid_lt: u32_at(data, 56) as u8,
            hid_rt: u32_at(data, 60) as u8,
            out_lx: i32_at(data, 64) as i16,
            out_ly: i32_at(data, 68) as i16,
            out_rx: i32_at(data, 72) as i16,
            out_ry: i32_at(data, 76) as i16,
            config_generation: u32_at(data, 80),
            remap_active: u32_at(data, 84) != 0,
        })
    }

    /// Raw physical state of a control (before remapping).
    pub fn raw_pressed(&self, c: Control) -> bool {
        match c {
            Control::Guide => self.guide_pressed,
            Control::Brake => self.raw_brake >= 512,
            Control::Gas => self.raw_gas >= 512,
            _ => c.gip_bit() != 0 && (self.gip_buttons & c.gip_bit()) != 0,
        }
    }

    pub fn raw_level(&self, c: Control) -> f64 {
        match c {
            Control::Brake => (self.raw_brake as f64 / 1023.0).clamp(0.0, 1.0),
            Control::Gas => (self.raw_gas as f64 / 1023.0).clamp(0.0, 1.0),
            _ => {
                if self.raw_pressed(c) {
                    1.0
                } else {
                    0.0
                }
            }
        }
    }

    /// Final state sent to macOS (after remapping).
    pub fn output_pressed(&self, c: Control) -> bool {
        match c {
            Control::Brake => self.hid_lt >= 8,
            Control::Gas => self.hid_rt >= 8,
            _ => c.xbox_bit() != 0 && (self.hid_buttons & c.xbox_bit()) != 0,
        }
    }

    pub fn output_level(&self, c: Control) -> f64 {
        match c {
            Control::Brake => (self.hid_lt as f64 / 255.0).clamp(0.0, 1.0),
            Control::Gas => (self.hid_rt as f64 / 255.0).clamp(0.0, 1.0),
            _ => {
                if self.output_pressed(c) {
                    1.0
                } else {
                    0.0
                }
            }
        }
    }
}

// MARK: - Versions

pub fn normalize_version(version: &str) -> String {
    let mut v = version.trim().to_string();
    if v.starts_with('v') || v.starts_with('V') {
        v = v[1..].to_string();
    }
    v.trim().to_string()
}

/// Simple numeric compare used by the kext installer (1.2.3 vs 1.2.10).
pub fn compare_versions_simple(a: &str, b: &str) -> i32 {
    // Swift's split(separator: ".") drops empty parts (".5" -> [5]); match it.
    let pa: Vec<i64> = a.split('.').filter(|s| !s.is_empty()).map(|s| s.parse::<i64>().unwrap_or(0)).collect();
    let pb: Vec<i64> = b.split('.').filter(|s| !s.is_empty()).map(|s| s.parse::<i64>().unwrap_or(0)).collect();
    let n = pa.len().max(pb.len());
    for i in 0..n {
        let x = *pa.get(i).unwrap_or(&0);
        let y = *pb.get(i).unwrap_or(&0);
        if x != y {
            return if x < y { -1 } else { 1 };
        }
    }
    0
}

struct VersionParts {
    numbers: Vec<i64>,
    prerelease: bool,
}

/// Parse "1.2.3", "v1.2", "1.2.3-rc1", "1.2.3rc1" or "1.2.3+build".
fn parse_version_parts(version: &str) -> VersionParts {
    let mut v = normalize_version(version);
    if let Some(plus) = v.find('+') {
        v = v[..plus].to_string();
    }
    if v.is_empty() {
        return VersionParts { numbers: vec![], prerelease: false };
    }
    let mut numbers = Vec::new();
    let mut prerelease = false;
    for part in v.split('.') {
        let digits: String = part.chars().take_while(|c| c.is_ascii_digit()).collect();
        if digits.len() < part.chars().count() {
            prerelease = true;
        }
        let significant = digits.trim_start_matches('0');
        if significant.is_empty() {
            numbers.push(0);
        } else if significant.len() > 18 {
            numbers.push(i64::MAX);
        } else {
            numbers.push(significant.parse::<i64>().unwrap_or(i64::MAX));
        }
    }
    VersionParts { numbers, prerelease }
}

/// Release version compare (same rules as the Swift UpdateChecker).
pub fn compare_versions(a: &str, b: &str) -> i32 {
    let pa = parse_version_parts(a);
    let pb = parse_version_parts(b);
    let n = pa.numbers.len().max(pb.numbers.len());
    for i in 0..n {
        let x = *pa.numbers.get(i).unwrap_or(&0);
        let y = *pb.numbers.get(i).unwrap_or(&0);
        if x != y {
            return if x < y { -1 } else { 1 };
        }
    }
    if pa.prerelease != pb.prerelease {
        return if pa.prerelease { -1 } else { 1 };
    }
    0
}

pub fn is_newer(candidate: &str, than_current: &str) -> bool {
    compare_versions(candidate, than_current) > 0
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn config_round_trip() {
        let c = HoriConfig::default();
        let enc = c.encode();
        assert_eq!(enc.len(), 44);
        let dec = HoriConfig::decode(&enc).unwrap();
        assert_eq!(dec, c);
        assert!(dec.is_default());
        assert_eq!(dec.changed_remap_count(), 0);
    }

    #[test]
    fn config_sanitizes() {
        let bad = HoriConfig {
            remap: vec![255, 99, 2],
            steer_center: 31000,
            steer_left: -100,
            steer_right: 100,
            deadzone_pct10: 900,
            range_deg: 2000,
            sensitivity: 10,
            generation: 7,
        }
        .sanitized();
        assert_eq!(bad.remap.len(), 17);
        assert_eq!(bad.remap[0], 255);
        assert_eq!(bad.remap[1], 1);
        assert_eq!(bad.steer_center, 30000);
        assert_eq!(bad.steer_left, -100);
        assert_eq!(bad.steer_right, 31000);
        assert_eq!(bad.deadzone_pct10, 500);
        assert_eq!(bad.range_deg, 1080);
        assert_eq!(bad.sensitivity, 50);
    }

    #[test]
    fn config_json_shape() {
        let c = HoriConfig::default();
        let json = serde_json::to_string_pretty(&c).unwrap();
        let v: serde_json::Value = serde_json::from_str(&json).unwrap();
        assert_eq!(v["rangeDeg"], 900);
        assert_eq!(v["sensitivity"], 100);
        assert_eq!(v["steerCenter"], 0);
        assert_eq!(v["steerLeft"], -32768);
        assert_eq!(v["steerRight"], 32767);
        assert_eq!(v["deadzonePct10"], 0);
        assert_eq!(v["remap"].as_array().unwrap().len(), 17);
        let back: HoriConfig = serde_json::from_str("{\"rangeDeg\": 540}").unwrap();
        assert_eq!(back.range_deg, 540);
        assert_eq!(back.sensitivity, 100);
        assert_eq!(back.remap.len(), 17);
    }

    #[test]
    fn versions() {
        assert!(is_newer("1.0.1", "1.0.0"));
        assert!(!is_newer("1.0.0", "1.0.1"));
        assert!(is_newer("1.0.1", "1.0.1-rc1"));
        assert_eq!(compare_versions("v1.2", "1.2.0"), 0);
        assert_eq!(compare_versions_simple("1.0.1", "1.0.0"), 1);
        assert_eq!(normalize_version(" v1.0.0 "), "1.0.0");
        // Empty dot parts are skipped, like Swift's split(separator: ".").
        assert_eq!(compare_versions_simple(".5", "1.0.0"), 1);
        assert_eq!(compare_versions_simple(".1", "1.0.0"), 0);
        assert_eq!(compare_versions_simple("1..2", "1.0.2"), 1);
        assert_eq!(compare_versions_simple("1.0", "1.0.0"), 0);
    }

    #[test]
    fn config_json_like_swift() {
        // null and missing fields fall back to the defaults.
        let c: HoriConfig = serde_json::from_str(
            "{\"rangeDeg\": null, \"sensitivity\": 120.0, \"deadzonePct10\": null, \"steerCenter\": null}",
        )
        .unwrap();
        assert_eq!(c.range_deg, 900);
        assert_eq!(c.sensitivity, 120);
        assert_eq!(c.deadzone_pct10, 0);
        assert_eq!(c.steer_center, 0);

        // Whole-number floats (540.0) and explicit integers are accepted.
        let c: HoriConfig = serde_json::from_str("{\"rangeDeg\": 540.0, \"generation\": 5.0, \"steerLeft\": -30000.0}").unwrap();
        assert_eq!(c.range_deg, 540);
        assert_eq!(c.generation, 5);
        assert_eq!(c.steer_left, -30000);

        // Remap list: exactly 17 entries is kept, any other length is identity.
        let good = "[2,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,255]";
        let c: HoriConfig = serde_json::from_str(&format!("{{\"remap\": {}}}", good)).unwrap();
        assert_eq!(c.remap[0], 2);
        assert_eq!(c.remap[16], 255);
        let c: HoriConfig = serde_json::from_str("{\"remap\": [255, 99, 2]}").unwrap();
        assert_eq!(c.remap, HoriConfig::default().remap);
        let c: HoriConfig = serde_json::from_str(
            "{\"remap\": [2,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,0]}",
        )
        .unwrap();
        assert_eq!(c.remap, HoriConfig::default().remap);
        let c: HoriConfig = serde_json::from_str("{\"remap\": null}").unwrap();
        assert_eq!(c.remap, HoriConfig::default().remap);

        // The decoded config is sanitized (clamps range, center, locks).
        let c: HoriConfig =
            serde_json::from_str("{\"rangeDeg\": 2000, \"steerCenter\": 31000, \"sensitivity\": 10}").unwrap();
        assert_eq!(c.range_deg, 1080);
        assert_eq!(c.steer_center, 30000);
        assert_eq!(c.sensitivity, 50);
        let c: HoriConfig = serde_json::from_str("{}").unwrap();
        assert_eq!(c, HoriConfig::default());

        // Wrong types, fractions and out-of-range values are errors.
        for bad in [
            "{\"rangeDeg\": 540.5}",
            "{\"rangeDeg\": \"540\"}",
            "{\"rangeDeg\": true}",
            "{\"rangeDeg\": -1}",
            "{\"rangeDeg\": 70000}",
            "{\"steerLeft\": -32769}",
            "{\"steerCenter\": 32768}",
            "{\"generation\": -1}",
            "{\"generation\": 4294967296}",
            "{\"remap\": [256]}",
            "{\"remap\": [-1]}",
            "{\"remap\": [\"x\"]}",
            "{\"remap\": [null]}",
            "{\"remap\": 5}",
            "[1, 2]",
            "null",
        ] {
            assert!(serde_json::from_str::<HoriConfig>(bad).is_err(), "should reject {}", bad);
        }
    }
}
