//! Low-level IOKit connection to HORIGIPWheel's user client, plus the kext
//! install inspection / installer helpers.  Same selectors and layouts as
//! app/DriverClient.swift.

use std::ffi::{c_void, CString};
use std::path::PathBuf;
use std::process::Stdio;

use crate::ffi::*;
use crate::models::{compare_versions_simple, HoriConfig, HoriInfo, HoriState};
use crate::store;
use crate::store::{apple_script_literal, shell_quote};

pub struct DriverClient {
    connection: io_connect_t,
    pub entry_id: u64,
    pub last_error: String,
}

impl DriverClient {
    const SERVICE_CLASS: &'static str = "HORIGIPWheel";
    const USER_CLIENT_TYPE: u32 = 0x4849_5249; // 'HIRI'

    const SELECTOR_GET_INFO: u32 = 0;
    const SELECTOR_GET_CONFIG: u32 = 1;
    const SELECTOR_APPLY_CONFIG: u32 = 2;
    const SELECTOR_SET_CONFIG: u32 = 3;
    const SELECTOR_GET_STATE: u32 = 4;
    const SELECTOR_GET_LOG: u32 = 5;
    const SELECTOR_CLEAR_LOG: u32 = 6;

    pub fn new() -> DriverClient {
        DriverClient {
            connection: 0,
            entry_id: 0,
            last_error: String::new(),
        }
    }

    pub fn is_open(&self) -> bool {
        self.connection != 0
    }

    pub fn close(&mut self) {
        if self.connection != 0 {
            unsafe {
                IOServiceClose(self.connection);
            }
            self.connection = 0;
        }
        self.entry_id = 0;
    }

    fn hex(v: i32) -> String {
        format!("{:x}", v as u32)
    }

    /// Find a HORIGIPWheel instance and open our user client on it.
    pub fn open(&mut self) -> bool {
        self.close();
        self.last_error.clear();
        let name = match CString::new(Self::SERVICE_CLASS) {
            Ok(n) => n,
            Err(_) => {
                self.last_error = "bad service name".into();
                return false;
            }
        };
        unsafe {
            let matching = IOServiceMatching(name.as_ptr());
            if matching.is_null() {
                self.last_error = "IOServiceMatching failed".into();
                return false;
            }
            let mut iterator: io_iterator_t = 0;
            let kr = IOServiceGetMatchingServices(K_IO_MAIN_PORT_DEFAULT, matching, &mut iterator);
            if kr != KERN_SUCCESS {
                self.last_error = format!("IOServiceGetMatchingServices 0x{}", Self::hex(kr));
                return false;
            }
            let mut service = IOIteratorNext(iterator);
            while service != 0 {
                let mut id: u64 = 0;
                IORegistryEntryGetRegistryEntryID(service, &mut id);
                let mut conn: io_connect_t = 0;
                let r = IOServiceOpen(service, mach_task_self_, Self::USER_CLIENT_TYPE, &mut conn);
                IOObjectRelease(service);
                if r == KERN_SUCCESS {
                    self.connection = conn;
                    self.entry_id = id;
                    IOObjectRelease(iterator);
                    return true;
                }
                self.last_error = format!("IOServiceOpen failed 0x{}", Self::hex(r));
                service = IOIteratorNext(iterator);
            }
            IOObjectRelease(iterator);
        }
        if self.last_error.is_empty() {
            self.last_error = "no driver service found".into();
        }
        false
    }

    fn structure_call(&mut self, selector: u32, input: Option<&[u8]>, output_capacity: usize) -> Option<Vec<u8>> {
        if self.connection == 0 {
            self.last_error = "not connected".into();
            return None;
        }
        let mut out = vec![0u8; output_capacity.max(1)];
        let mut out_size = output_capacity;
        let kr = unsafe {
            match input {
                Some(input) => IOConnectCallStructMethod(
                    self.connection,
                    selector,
                    input.as_ptr() as *const c_void,
                    input.len(),
                    out.as_mut_ptr() as *mut c_void,
                    &mut out_size,
                ),
                None => IOConnectCallStructMethod(
                    self.connection,
                    selector,
                    std::ptr::null(),
                    0,
                    out.as_mut_ptr() as *mut c_void,
                    &mut out_size,
                ),
            }
        };
        if kr != KERN_SUCCESS {
            self.last_error = format!("selector {} failed 0x{:x}", selector, kr);
            return None;
        }
        out.truncate(out_size);
        Some(out)
    }

    pub fn get_info(&mut self) -> Option<HoriInfo> {
        let data = self.structure_call(Self::SELECTOR_GET_INFO, None, 124)?;
        HoriInfo::decode(&data)
    }

    /// Open (if needed) and fetch driver info.
    pub fn open_and_get_info(&mut self) -> Option<HoriInfo> {
        if !self.is_open() && !self.open() {
            return None;
        }
        match self.get_info() {
            Some(info) => Some(info),
            None => {
                self.close();
                None
            }
        }
    }

    pub fn get_config(&mut self) -> Option<HoriConfig> {
        let data = self.structure_call(Self::SELECTOR_GET_CONFIG, None, HoriConfig::CONFIG_SIZE)?;
        HoriConfig::decode(&data)
    }

    pub fn apply_config(&mut self, config: &HoriConfig) -> bool {
        if self.connection == 0 {
            self.last_error = "not connected".into();
            return false;
        }
        let input = config.encode();
        let kr = unsafe {
            IOConnectCallStructMethod(self.connection, Self::SELECTOR_APPLY_CONFIG, input.as_ptr() as *const c_void, input.len(), std::ptr::null_mut(), std::ptr::null_mut())
        };
        if kr != KERN_SUCCESS {
            self.last_error = format!("applyConfig failed 0x{:x}", kr);
            return false;
        }
        true
    }

    pub fn set_config(&mut self, config: &HoriConfig) -> bool {
        if self.connection == 0 {
            self.last_error = "not connected".into();
            return false;
        }
        let input = config.encode();
        let kr = unsafe {
            IOConnectCallStructMethod(self.connection, Self::SELECTOR_SET_CONFIG, input.as_ptr() as *const c_void, input.len(), std::ptr::null_mut(), std::ptr::null_mut())
        };
        if kr != KERN_SUCCESS {
            self.last_error = format!("setConfig failed 0x{:x}", kr);
            return false;
        }
        true
    }

    pub fn get_state(&mut self) -> Option<HoriState> {
        let data = self.structure_call(Self::SELECTOR_GET_STATE, None, 104)?;
        HoriState::decode(&data)
    }

    pub fn get_log(&mut self) -> String {
        if self.connection == 0 {
            return String::new();
        }
        let chunk = 4000usize;
        let mut result: Vec<u8> = Vec::new();
        let mut offset: u64 = 0;
        for _ in 0..16 {
            let mut out = vec![0u8; chunk];
            let mut out_size = chunk;
            let kr = unsafe {
                IOConnectCallMethod(
                    self.connection,
                    Self::SELECTOR_GET_LOG,
                    &offset as *const u64,
                    1,
                    std::ptr::null(),
                    0,
                    std::ptr::null_mut(),
                    std::ptr::null_mut(),
                    out.as_mut_ptr() as *mut c_void,
                    &mut out_size,
                )
            };
            if kr != KERN_SUCCESS || out_size == 0 {
                break;
            }
            // Never trust a driver-reported size beyond our own buffer.
            let n = out_size.min(out.len());
            if n == 0 {
                break;
            }
            result.extend_from_slice(&out[..n]);
            offset += n as u64;
            if n < chunk {
                break;
            }
        }
        String::from_utf8_lossy(&result).into_owned()
    }

    pub fn clear_log(&mut self) -> bool {
        if self.connection == 0 {
            return false;
        }
        let kr = unsafe { IOConnectCallScalarMethod(self.connection, Self::SELECTOR_CLEAR_LOG, std::ptr::null(), 0, std::ptr::null_mut(), std::ptr::null_mut()) };
        kr == KERN_SUCCESS
    }
}

impl Drop for DriverClient {
    fn drop(&mut self) {
        self.close();
    }
}

// MARK: - Kext install inspection / installer

pub const KEXT_NAME: &str = "HORIGIPWheel.kext";
pub const INSTALLED_KEXT_PATH: &str = "/Library/Extensions/HORIGIPWheel.kext";
pub const MINIMUM_KEXT_VERSION: &str = "1.0.0";

pub fn meets_minimum(version: &str) -> bool {
    compare_versions_simple(version, MINIMUM_KEXT_VERSION) >= 0
}

/// Version of the kext file in /Library/Extensions, nil if not there.
pub fn installed_kext_version() -> Option<String> {
    let plist = PathBuf::from(INSTALLED_KEXT_PATH).join("Contents/Info.plist");
    store::plist_string(&plist, "CFBundleShortVersionString")
        .or_else(|| store::plist_string(&plist, "CFBundleVersion"))
}

/// Version reported by kmutil showloaded, nil if the kext is not loaded.
pub fn loaded_kext_version() -> Option<String> {
    let out = std::process::Command::new("/usr/bin/kmutil")
        .arg("showloaded")
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .output()
        .ok()?;
    let text = String::from_utf8_lossy(&out.stdout);
    let marker = "com.local.HORIGIPWheel (";
    let start = text.find(marker)? + marker.len();
    let rest = &text[start..];
    let end = rest.find(')')?;
    Some(rest[..end].to_string())
}

/// The kext bundled in the app.  Never install a kext from a user-writable
/// folder such as the Desktop.
pub fn install_source() -> Option<String> {
    if let Some(res) = store::bundle_resources_dir() {
        let bundled = res.join(KEXT_NAME);
        if bundled.join("Contents/Info.plist").exists() {
            return Some(bundled.to_string_lossy().into_owned());
        }
    }
    None
}

/// Run the privileged install.  Returns Ok(()) on success, or the error text.
pub fn install_kext(source: &str) -> Result<(), String> {
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.subsec_nanos())
        .unwrap_or(0);
    let script_path = store::temp_dir().join(format!("horidriver_install_{}_{}.sh", std::process::id(), nanos));
    // The kext source can sit in a user-writable place: hash it now and make
    // the root script check again before it copies anything.
    let digest = store::tree_digest(std::path::Path::new(source))
        .ok_or_else(|| "could not read the kext files".to_string())?;
    let script = format!(
        r#"#!/bin/bash
set -u
SRC={src}
DST={dst}
{DIGEST_FN}
if [ ! -d "$SRC" ]; then echo "kext source missing"; exit 16; fi
# Refuse links and special files (a FIFO would block the copy) before copying.
if [ -n "$(/usr/bin/find "$SRC" ! -type f ! -type d -print -quit 2>/dev/null)" ]; then
    echo "The kext files contain links or special files. Nothing was installed." >&2
    exit 17
fi
# Copy into a root-owned private folder first: hashing the user-writable
# source directly leaves a window between the check and the copy below.
TMP="$(/usr/bin/mktemp -d /private/tmp/horidriver-kext.XXXXXX)" || exit 16
trap '/bin/rm -rf "$TMP"' EXIT
SNAP="$TMP/kext"
/bin/cp -R "$SRC" "$SNAP" || exit 16
if [ -n "$(/usr/bin/find "$SNAP" ! -type f ! -type d -print -quit 2>/dev/null)" ]; then
    echo "The kext files contain links or special files. Nothing was installed." >&2
    exit 17
fi
GOT="$(digest_tree "$SNAP")"
if [ -z "{digest}" ] || [ "$GOT" != "{digest}" ]; then
    echo "The kext files changed after they were checked. Nothing was installed." >&2
    exit 15
fi
/bin/rm -rf "$DST" || exit 10
/bin/cp -R "$SNAP" "$DST" || exit 11
/usr/sbin/chown -R root:wheel "$DST" || exit 12
/bin/chmod -R 755 "$DST" || exit 13
OUT=$(/usr/bin/kmutil load -z -p "$DST" 2>&1)
RC=$?
if [ -n "$OUT" ]; then echo "$OUT"; fi
if [ $RC -ne 0 ] && ! printf '%s' "$OUT" | /usr/bin/grep -q "requires a reboot"; then
    exit 14
fi
exit 0
"#,
        src = shell_quote(source),
        dst = shell_quote(INSTALLED_KEXT_PATH),
        digest = digest,
        DIGEST_FN = store::tree_digest_function()
    );
    if let Err(e) = store::write_private_script(&script, &script_path) {
        return Err(format!("could not write installer script: {}", e));
    }

    let shell_command = format!("/bin/bash {} 2>&1", shell_quote(&script_path.to_string_lossy()));
    let apple_script = format!("do shell script {} with administrator privileges", apple_script_literal(&shell_command));
    // Timeout so an ignored password prompt can never block the worker forever.
    let result = crate::update::run_osascript_timeout(&apple_script, 300);
    let _ = std::fs::remove_file(&script_path);
    let out = result.1.trim().to_string();
    if result.0 == 0 {
        store::app_log(&format!(
            "Installer output: {}",
            if out.is_empty() { "(none)".to_string() } else { out.replace('\n', " | ") }
        ));
        Ok(())
    } else if out.is_empty() {
        Err(format!("installer exited with code {}", result.0))
    } else {
        Err(out)
    }
}
