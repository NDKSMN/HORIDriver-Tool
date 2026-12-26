<div align="center">
  <img src="https://cdn.jsdelivr.net/gh/NDKSMN/HORIGIPWeelMacDriver@main/docs/banner.png" width="100%" alt="HORIDriver Tool — macOS driver for the HORI Racing Wheel Overdrive">

  # HORIDriver Tool

  **Make the HORI Racing Wheel Overdrive work on macOS — lights on, real Xbox 360 controller, full control.**

  **Tested on the HORI Racing Wheel Overdrive only so far** — it might work on more wheels, maybe all of them, but this needs testing. **Testers and team members wanted!**

  [![Platform](https://img.shields.io/badge/platform-macOS%2026%20x86__64-000000?style=flat-square&logo=apple&logoColor=white)](#requirements)
  [![Wheel support](https://img.shields.io/badge/wheel%20support-testing%20needed-E5322D?style=flat-square)](#wheel-compatibility-and-testing)
  [![App](https://img.shields.io/github/v/release/NDKSMN/HORIGIPWeelMacDriver?label=app&style=flat-square&color=E5322D)](https://github.com/NDKSMN/HORIGIPWeelMacDriver/releases/latest)
  [![Driver](https://img.shields.io/github/v/release/NDKSMN/HORIGIPWeelMacDriver?label=driver&style=flat-square&color=1f6feb)](#how-it-works)
  [![License](https://img.shields.io/badge/license-GPL--2.0-2da44e?style=flat-square)](LICENSE)
  [![Security policy](https://img.shields.io/badge/security-policy-2da44e?style=flat-square&logo=github&logoColor=white)](SECURITY.md)
  [![Release](https://img.shields.io/github/v/release/NDKSMN/HORIGIPWeelMacDriver?style=flat-square&color=2da44e)](https://github.com/NDKSMN/HORIGIPWeelMacDriver/releases/latest)
  [![Discord](https://img.shields.io/badge/Discord-join%20the%20server-5865F2?style=flat-square&logo=discord&logoColor=white)](https://discord.gg/EqMHG4t8X2)
  [![Pull Requests](https://img.shields.io/badge/PRs-welcome-8a63d2?style=flat-square)](#contributing)

  <p>
    <a href="#features"><kbd>Features</kbd></a> ·
    <a href="#wheel-compatibility-and-testing"><kbd>Wheel Support</kbd></a> ·
    <a href="#installation"><kbd>Installation</kbd></a> ·
    <a href="#using-horidriver-tool"><kbd>Using the App</kbd></a> ·
    <a href="#automatic-updates"><kbd>Auto Updates</kbd></a> ·
    <a href="#how-it-works"><kbd>How It Works</kbd></a> ·
    <a href="#building-from-source"><kbd>Build</kbd></a> ·
    <a href="#troubleshooting"><kbd>Troubleshooting</kbd></a> ·
    <a href="#contributing"><kbd>Contributing</kbd></a> ·
    <a href="#security"><kbd>Security</kbd></a> ·
    <a href="#community"><kbd>Community</kbd></a>
  </p>
</div>

---

## Overview

**HORIDriver Tool** is a macOS driver + control app for the **HORI Racing Wheel Overdrive for Xbox Series X / Xbox One** (`0F0D:0152` and `0F0D:0151`) — the only wheel tested so far. The wheel speaks Xbox GIP over USB, not standard HID, so macOS does not know what to do with it. HORIDriver Tool fixes that. The driver is **not limited to HORI wheels**: it might work on more wheels, and maybe all of them, but this **needs testing** — the project is looking for [testers and a team](#wheel-compatibility-and-testing).

- The **HORIGIPWheel.kext** talks GIP to the wheel, turns the lights on, and publishes a virtual **Xbox 360 Wired Controller** (`045E:028E`). macOS, GameController, browsers, Roblox and Forza see a normal gamepad — no busy work.
- The **HORIDriver Tool.app** connects to the driver and lets you **remap controls**, **tune steering sensitivity**, **calibrate drift**, **test every input**, and **read logs** — and save it all back into the driver.
- The app comes in **two editions** with the same name, icon, layout and features: the **SwiftUI edition** (`HORIDriverTool-<version>.dmg`) and the **Rust edition** (`HORIDriverTool_Rust.dmg`; Rust package names never include the version). `<version>` is the release number on the [releases page](https://github.com/NDKSMN/HORIGIPWeelMacDriver/releases/latest). Both editions are in release 1.0.2 and later releases. Pick either one. The updater only installs the zip for the same edition.
- The app is a **drag-to-Applications DMG**. The kext ships **inside the app**, so the first open installs it straight away — nothing is downloaded during setup.
- A tiny **background worker** starts at login with no window. It keeps your saved settings applied and checks GitHub every 4 hours for a new app + kext, installs both automatically, and posts a macOS notification when you need to restart.

> **Does the app need to download the driver?** No. `HORIGIPWheel.kext` is bundled inside the app (`Contents/Resources/HORIGIPWheel.kext`). The setup screen detects whether the driver is installed, installs the bundled copy, and asks for a restart when needed. The installed copy lives at `/Library/Extensions/HORIGIPWheel.kext`.

---

## Community

Questions, test results, bug reports and team applications have a home on the **Wheel Driver MacOS Discord server**:

**[Join the Discord server →](https://discord.gg/EqMHG4t8X2)**

- **Testers wanted!** Tried the driver with another wheel? Post your results in the feedback forum.
- **Need help?** Ask in general.
- **Want to join the team?** Open a **Team Application** ticket in the tickets channel (code, docs, testing or design).
- **Found a bug?** Report it in the feedback forum or open a [GitHub issue](https://github.com/NDKSMN/HORIGIPWeelMacDriver/issues). For a security problem, do not post details in public — use [GitHub private vulnerability reporting](https://github.com/NDKSMN/HORIGIPWeelMacDriver/security/advisories/new); see [`SECURITY.md`](SECURITY.md).

---

## Features

| | Feature | What it does |
|:-:|---------|--------------|
| 🎨 | **Normal wheel icon** | Transparent background with only a black steering wheel: a full circle rim, one straight line across left to right and one line going down from the center. No top spoke, no tile, no hub box, no buttons. |
| 📦 | **DMG installer** | `HORIDriverTool-<version>.dmg` (SwiftUI) or `HORIDriverTool_Rust.dmg` (Rust) opens a window with **HORIDriver Tool.app** and an **Applications** shortcut. Drag, eject, open. |
| 🔧 | **Bundled kext, auto-install** | First open installs the bundled `HORIGIPWheel.kext` with one macOS password prompt. No separate driver download. |
| 🎮 | **Xbox 360 controller mode** | Publishes the wheel as a standard Xbox 360 pad so games and browsers work out of the box. |
| 💡 | **Wheel lights on** | Runs the GIP power, LED and authentication handshake. |
| 🔁 | **Remap every control** | Send any button or pedal as any other button or pedal. Map a pedal to `A`, map `B` to nothing, swap `A` and `B` — your call. |
| 📐 | **Steering range & sensitivity** | Lock-to-lock range from **90° to 1080°** plus a **50–200%** multiplier. Lower range = faster steering. |
| 🎯 | **Deadzone & drift fix** | Deadzone up to 20%, **Zero Center** button to remove stick drift, and left/right lock calibration. |
| 🧪 | **Live tester** | Buttons light up, pedal bars fill, steering gauge moves, raw GIP values are visible, and a drift banner tells you if the wheel rests at center. |
| 📜 | **Driver + app logs** | Driver log ring buffer plus app log, with **Copy Logs** in one click. |
| 💾 | **Save to driver** | The **Save** button (⌘S) applies the config to the driver and writes it to disk; the worker re-applies it after every boot and re-plug. |
| 🔄 | **Automatic updates (app + kext)** | Worker checks GitHub Releases every 4 hours, downloads a newer app + kext in the background, installs both with one admin prompt, then posts a macOS notification: **Update installed** with one visible **Reboot Now** button (like the **Details** button on System Settings notifications). Close the notification to reboot later. No popup. |
| 🌙 | **Silent background worker** | A LaunchAgent starts `HORIDriverTool --background-agent` at login. It has no window and no Dock icon. |
| 🔌 | **Wake / re-plug recovery** | USB re-enumeration starts a fresh handshake automatically, and a watchdog resets the wheel if it goes silent. |

---

## Screenshots

<table>
  <tr>
    <td align="center" width="50%">
      <a href="https://cdn.jsdelivr.net/gh/NDKSMN/HORIGIPWeelMacDriver@main/docs/screenshots/remap.png"><img src="https://cdn.jsdelivr.net/gh/NDKSMN/HORIGIPWeelMacDriver@main/docs/screenshots/remap.png" alt="Remap tab" width="100%"></a>
      <br><sub><b>Remap</b> — pick what each wheel control sends to macOS</sub>
    </td>
    <td align="center" width="50%">
      <a href="https://cdn.jsdelivr.net/gh/NDKSMN/HORIGIPWeelMacDriver@main/docs/screenshots/sensitivity.png"><img src="https://cdn.jsdelivr.net/gh/NDKSMN/HORIGIPWeelMacDriver@main/docs/screenshots/sensitivity.png" alt="Sensitivity tab" width="100%"></a>
      <br><sub><b>Sensitivity</b> — steering range, multiplier and deadzone</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <a href="https://cdn.jsdelivr.net/gh/NDKSMN/HORIGIPWeelMacDriver@main/docs/screenshots/test.png"><img src="https://cdn.jsdelivr.net/gh/NDKSMN/HORIGIPWeelMacDriver@main/docs/screenshots/test.png" alt="Test tab" width="100%"></a>
      <br><sub><b>Test</b> — live buttons, pedals, drift check and calibration</sub>
    </td>
    <td align="center" width="50%">
      <a href="https://cdn.jsdelivr.net/gh/NDKSMN/HORIGIPWeelMacDriver@main/docs/screenshots/logs.png"><img src="https://cdn.jsdelivr.net/gh/NDKSMN/HORIGIPWeelMacDriver@main/docs/screenshots/logs.png" alt="Logs tab" width="100%"></a>
      <br><sub><b>Logs</b> — driver + app logs with Copy Logs</sub>
    </td>
  </tr>
</table>

<p align="center">
  <a href="https://cdn.jsdelivr.net/gh/NDKSMN/HORIGIPWeelMacDriver@main/docs/screenshots/detected.png"><img src="https://cdn.jsdelivr.net/gh/NDKSMN/HORIGIPWeelMacDriver@main/docs/screenshots/detected.png" alt="Wheel detected screen" width="60%"></a>
  <br><sub><b>Setup</b> — the app detects the driver, then the wheel and its model</sub>
</p>

---

## Wheel compatibility and testing

> [!IMPORTANT]
> Only the **HORI Racing Wheel Overdrive** has been tested so far. The driver is **not limited to HORI wheels** — it might work on more wheels, and maybe all of them — but that **needs testing**. The project is looking for **testers and a team** to find out which wheels work.

- **Tested:** HORI Racing Wheel Overdrive for Xbox Series X / Xbox One (`0F0D:0152` / `0F0D:0151`) on macOS 26.6.2.
- **Might work:** more wheels — maybe all of them. Not tested yet.
- **Needs:** testers with other wheels, and people who want to help test, build and maintain the project.

**Want to help test?** Post your results in the [Discord server](https://discord.gg/EqMHG4t8X2) (feedback forum), or open an [issue](https://github.com/NDKSMN/HORIGIPWeelMacDriver/issues). Tell us:

1. The wheel name and model.
2. Its USB ID (vendor ID and product ID, for example `0F0D:0152`).
3. Your macOS version and Mac model.
4. What happens when you plug in the wheel, and the **Copy Logs** output if the app opens.

**Want to join the team?** Join the [Discord server](https://discord.gg/EqMHG4t8X2) and open a **Team Application** ticket in the tickets channel. Tell us what you can do — testing, coding, docs or design.

---

## Requirements

| Item | Requirement |
|------|-------------|
| macOS | macOS 26 (x86_64) — tested on macOS 26.6.2. The kext links against macOS 26 kernel libraries, so older macOS versions are not supported. |
| Hardware | **Tested:** HORI Racing Wheel Overdrive for Xbox Series X (`0F0D:0152`) or Xbox One (`0F0D:0151`). **Might work on more wheels, maybe all of them — needs testing** ([help test](#wheel-compatibility-and-testing)). |
| Permissions | Administrator password for driver install / updates (macOS asks through the normal dialog). Notification permission for the update restart notice (macOS asks once). |
| Build tools | Xcode Command Line Tools (`swiftc`, `clang`, `codesign`, `iconutil`) — no full Xcode needed |
| Rust edition build (optional) | Rust toolchain (`cargo`, `rustc`) — needed only for the Rust edition build step in [Building from source](#building-from-source); the SwiftUI edition needs only the row above |
| Not included | Force feedback (FFB) is not supported yet |

---

## Installation

### Option A — Download the DMG (recommended)

1. Open the **[latest release](https://github.com/NDKSMN/HORIGIPWeelMacDriver/releases/latest)** and download **`HORIDriverTool-<version>.dmg`** (SwiftUI edition) or **`HORIDriverTool_Rust.dmg`** (Rust edition; no version in the name). `<version>` is the release number shown on that page.
2. Open the DMG. A window shows **HORIDriver Tool.app** next to the **Applications** folder shortcut.
3. Drag **HORIDriver Tool.app** onto **Applications**, then eject the DMG.
4. Open **HORIDriver Tool** from Applications with the wheel plugged in.
5. The app installs the bundled **HORIGIPWheel.kext** automatically. Enter your Mac password when macOS asks.
   - If you cancel the password prompt, the setup card shows **Install Now?** so you can retry.
6. Click **Restart Mac** when the app asks (or restart later). After the restart the wheel lights up and macOS sees an **Xbox 360 Wired Controller**.
7. Open HORIDriver Tool, check the detected model, press **Continue**, and tune anything you like. Press **Save** (⌘S) to keep it.

A zip of the app is attached to every release for the auto-updater and for manual installs: `HORIDriverTool-<version>.zip` (SwiftUI) and `HORIDriverTool_Rust.zip` (Rust; no version in the name).

> **First launch note:** macOS may warn that the app was downloaded from the internet. Since this project is ad-hoc signed, use **System Settings → Privacy & Security → Open Anyway** if needed. The driver kext is installed to `/Library/Extensions/HORIGIPWheel.kext` and loaded with `kmutil`.

### Option B — Build from source

See [Building from source](#building-from-source). The built app is at `app/build/HORIDriver Tool.app`; `bash app/make_dmg.sh` makes the DMG and the updater zip in `dist/`.

### Manual kext install (optional)

```bash
cp -R driver/build/HORIGIPWheel.kext /Library/Extensions/HORIGIPWheel.kext
chown -R root:wheel /Library/Extensions/HORIGIPWheel.kext
chmod -R 755 /Library/Extensions/HORIGIPWheel.kext
kmutil load -z -p /Library/Extensions/HORIGIPWheel.kext
```

Run those as root, then restart.

### Boot helper (recommended)

The app installs only the kext. If the wheel is not detected after a restart or a re-plug, install the boot helper (`sudo bash driver/setup_helper.sh`). It keeps the wheel in USB configuration 1 (macOS needs that to publish the interface the driver matches) and reloads the driver if it is not loaded. Build the helper binary first (`driver/helper/wheel_config`, needs `libusb`; see [`driver/helper/README.md`](driver/helper/README.md)): `setup_helper.sh` stops with an error if the binary is missing or is not a Mach-O binary. Before it changes anything, the script snapshots the helper files and plist into a root-only temporary folder, verifies their SHA-256 digests, rejects links and special files, validates the staged copy, and strips ACLs and extended attributes. It copies any non-system library that `wheel_config` links (for example Homebrew `libusb`) into the same root-owned folder and verifies the copy, so the helper never loads a user-writable library as root. The helper files go to `/Library/Application Support/HORIGIPWheel/` (owned by root) and the LaunchDaemon plist goes to `/Library/LaunchDaemons/com.local.horigipwheel.plist`. The script stops the old service only after validation passes, and exits with an error if `launchctl bootstrap` fails or the service is not running. If you installed an older copy of the helper (from `/usr/local/libexec`), build `wheel_config` and run `sudo bash driver/setup_helper.sh` again: it stops the old service, removes the old files and installs the fixed copy.

---

## Using HORIDriver Tool

### First open and setup flow

1. **Driver check** — the app tries to talk to the driver through its user client.
   - Nothing installed → the app **starts installing the bundled kext right away** (one admin prompt). If the prompt is cancelled, **“Install Now?”** stays on screen.
   - Installed but waiting for a restart → **“Restart your Mac”** with a **Restart Mac** button.
   - Driver ready but no wheel → **“Driver <version> is ready”** with “Connect your HORI wheel…” and it continues by itself when the wheel appears.
2. **Wheel detected** — shows the model (read from the wheel's USB product string), USB ID, driver version, output mode and FFB status. Press **Continue**.
3. You are in the app. The sidebar shows the live connection state and the model at all times, with the version at the bottom.

### 1 · Remap

Every physical control has a menu: **“acts as”** any of the 17 logical controls, or **Nothing (disabled)**.

- **Buttons** (15): `A`, `B`, `X`, `Y`, `LB`, `RB`, `Menu (Start)`, `View (Back)`, left/right stick click, D-pad Up/Down/Left/Right, `Guide`.
- **Pedals** (2): `Brake (LT)` and `Gas (RT)` — analog inputs.
- A badge lights up red when the physical control is pressed, so you can see the input while you map it.
- Pedal → button mapping presses the button when the pedal passes 50%. Button → pedal mapping sends 100% on press.
- **Reset all to default** restores identity mapping.

### 2 · Sensitivity

- **Steering range** — 90° to 1080° lock-to-lock (presets: 180°, 270°, 360°, 540°, 720°, 900°, 1080°). A lower range reaches full lock with less wheel turn, so the car steers faster. Default: 900°.
- **Steering sensitivity** — extra 50–200% multiplier on top of the range. Default: 100%.
- **Steering deadzone** — 0–20% ignored around center. Default: 0%.
- **Live steering card** — gauge, output angle, output %, raw wheel value and current lock-to-lock. Changes preview live in the driver; press **Save** to keep them.
- Fast steering in a game? Try **360°** or **540°**, press Save, and compare. This tells you whether the game or the wheel setting is responsible.

### 3 · Test

- **Steering test** — gauge, output angle, raw value, and a **drift banner**:
  - green “No drift” when the wheel rests near center and macOS gets zero or almost zero,
  - amber “Drift detected” when the wheel rests near center but the output is off by more than 400 raw units (about 1.2%).
- **Calibration & drift fix**
  1. Let the wheel rest straight → **Zero Center** (fixes drift at rest).
  2. Turn fully left → **Set Left Lock**.
  3. Turn fully right → **Set Right Lock**.
  - **Reset range** returns calibration to the full raw range (`-32768…32767`).
  - Calibration is clamped safely: center stays within ±30000 and spans stay valid.
- **Buttons** — chips light up from the *output* state, so you see exactly what macOS receives after remapping.
- **Pedals** — live brake/gas bars with percentages.
- **Raw wheel data** — GIP buttons, raw gas/brake, raw steering, HID buttons, LT/RT and packet count.

### 4 · Logs

- Shows the **driver log** (in-kernel ring buffer: start, handshake, config save, errors, recovery) and the **app log**.
- **Copy Logs** in the top-right corner copies everything to the clipboard for bug reports. In `--demo` mode it does not change the clipboard.
- The same app log is saved at `~/Library/Logs/HORIDriverTool.log`.
- **Refresh** reloads; **Clear driver log** resets the driver ring buffer.
- New log lines auto-scroll only while you are at the bottom. If you scroll up to read, the view stays put and a **Jump to latest** button appears.

### Saving

The red **Save** button (top right, ⌘S), or **File → Save to Driver**, does three things:

1. Sends the config to the driver with the `SetConfig` call and re-reads the sanitized values back.
2. Writes the config to `~/Library/Application Support/HORIDriverTool/config.json` (and shows an alert if the file cannot be written).
3. The background worker re-applies that file to the driver after every boot or re-plug, even when the app is closed.

While you edit, changes are sent as a **live preview**. If you quit the app without saving, the preview is reverted to the saved config.

---

## Automatic updates

The **background worker** (`HORIDriverTool --background-agent`, started by the LaunchAgent `com.local.horidrivertool.agent` at login with **no window**) keeps the app and the kext up to date:

1. Every **4 hours** it asks the [latest GitHub release](https://github.com/NDKSMN/HORIGIPWeelMacDriver/releases/latest) for its version.
2. It compares that version with the **app version** (`CFBundleShortVersionString`) and with the **installed kext version** (`/Library/Extensions/HORIGIPWheel.kext`). Numeric compare: `1.10.0 > 1.9.0`.
3. If either one is newer, the worker **downloads the release zip in the background** to `~/Library/Application Support/HORIDriverTool/Update/`, unpacks it and verifies that:
   - it contains `HORIDriver Tool.app` with a version equal to the release tag,
   - the bundled `HORIGIPWheel.kext` has the same version as the release, and
   - the zip is built for the same edition (`HORIEdition` in its `Info.plist`); a zip for the other edition is rejected.
   It holds the validated SHA-256 digest and version in memory and builds the root install command with that digest and version embedded. The root script first copies the staged bundle into a root-owned temporary folder and verifies its digest, app version, edition and kext version there; it refuses links and special files and strips ACLs and extended attributes. Only then does it stop the app, replace it using an atomic rename, and install the kext. If the staged files changed after the check, it prints "The staged update changed after it was checked. Nothing was installed." and exits without installing. The user-writable staging digest file is never used to authorize an install.
4. The worker then **installs the new app to `/Applications` and the new kext to `/Library/Extensions`** through one macOS administrator password prompt.
5. On success it posts a normal macOS notification (no popup or dialog): title **Update installed**, body “HORIDriver Tool `<version>` is installed. Reboot now, or close this notice to do it later.”, with one visible **Reboot Now** button on the notification. macOS shows a single action button directly on the banner (the same layout as the **Details** button on System Settings notifications); it does not hide it under **Options**.
   - **Reboot Now** reboots the Mac after one more password prompt.
   - Closing the notification (or doing nothing) keeps the update installed; it becomes active after your next restart.
   - The first time the worker posts a restart notice, macOS asks for permission to send notifications. Allow it so restart notices can appear. If notifications are off, the update stays installed and becomes active after your next restart.
6. If a download or staging step fails, or GitHub cannot be reached, the temporary update files are removed and the worker retries after 15 minutes. If you cancel the admin prompt, the temporary update files are removed and the next 4-hour check tries again.

No "Update now?" question is asked first — the worker downloads and installs by itself, pauses only for the macOS administrator password, and then posts the restart notification. Update state lives in `~/Library/Application Support/HORIDriverTool/update_state.json`. The check can be tested from the terminal:

```bash
"/Applications/HORIDriver Tool.app/Contents/MacOS/HORIDriverTool" --check-updates
# current=<version> latest=<version> newer=false asset=HORIDriverTool-<version>.zip kext=<version> kextNewer=false
```

(The asset name is the zip for your edition: `HORIDriverTool_Rust.zip` for the Rust edition and `HORIDriverTool-<version>.zip` for the SwiftUI edition. It prints `asset=none` when the latest release has no zip for your edition or the release feed cannot be read.)

Updates are downloaded over HTTPS only. Releases are not signed; the download trusts GitHub's TLS connection (or the test feed URL set with `HORIDRIVER_UPDATE_FEED`). The updater never sends your data or credentials.

---

## How it works

```mermaid
flowchart LR
    W["HORI Racing Wheel Overdrive<br/>USB 0F0D:0152 / 0F0D:0151"] -->|"GIP on interrupt ep 0x02 / 0x82"| K["HORIGIPWheel.kext<br/>IOHIDDevice subclass"]
    K -->|"GIP startup: power, LED, auth"| W
    K -->|"20-byte Xbox 360 HID report"| H["macOS HID / GameController"]
    H --> G["Games, browsers, Roblox, Forza"]
    A["HORIDriver Tool.app"] <-->|"IOKit user client (struct methods)"| K
    AG["Background worker<br/>no window, starts at login"] -->|"SetConfig every boot / re-plug"| K
    AG -->|"HTTPS every 4 h"| R["GitHub Releases"]
    R -->|"download + install app & kext"| A
```

### Driver (`HORIGIPWheel.kext`)

- Matches `IOUSBHostInterface` for vendor `0F0D`, products `0152`/`0151`, interface 0, configuration 1.
- Speaks **Xbox GIP**: identify → metadata chunks (ACKed) → startup (power, LED, security passed, rumble settings) → input packets (`0x20`) and guide packets (`0x07`).
- Publishes an `IOHIDDevice` with the standard **Xbox 360 Wired Controller** report descriptor plus a 6-byte constant padding so reports are 20 bytes (GameController's Xbox 360 plugin ignores shorter reports).
- Input report layout (20 bytes):

| Byte | Field | Notes |
|-----:|-------|-------|
| 0 | `0x00` | Input report command |
| 1 | `0x14` | Report size (20) |
| 2–3 | Buttons | Little-endian bit field (`A 0x1000`, `B 0x2000`, `X 0x4000`, `Y 0x8000`, `LB 0x0100`, `RB 0x0200`, `Start 0x0010`, `Back 0x0020`, `LS 0x0040`, `RS 0x0080`, D-pad `0x0001–0x0008`, `Guide 0x0400`) |
| 4 | Left trigger (brake) | `0–255` |
| 5 | Right trigger (gas) | `0–255` |
| 6–7 | Left stick X (steering) | `int16` little-endian |
| 8–9 | Left stick Y | `int16` little-endian |
| 10–11 | Right stick X | `int16` little-endian |
| 12–13 | Right stick Y | `int16` little-endian |
| 14–19 | Reserved | Zero padding |

- **Remap engine**: the GIP buttons/pedals are converted to 17 logical controls, then each source is sent to `remap[source]` (a destination control or `255` = disabled). Pedal → button triggers at 50%.
- **Steering transform** (integer math, no floating point):
  1. Default steering settings pass the raw value through bit-exact.
  2. Normalize raw steering around `steerCenter` using separate `steerLeft` / `steerRight` spans.
  3. Zero anything inside `deadzonePct10` around center and rescale the rest.
  4. Multiply by `(900 / rangeDeg) × (sensitivity / 100)` and clamp to ±32767.
- **Safe GIP parsing**: chunked metadata is capped at 64 KiB with overflow-safe bounds checks, chunk progress is only ACKed for valid offsets, and allocations are freed on every path.
- **User client** (`HORIUserClient`, type `'HIRI'`): structure methods `GetInfo`, `GetConfig`, `ApplyConfig` (preview), `SetConfig` (save + log), `GetState`, `GetLog` (4000-byte chunks), `ClearLog`. Shared blob layouts are in [`HORIProtocol.h`](driver/HORIGIPWheel/HORIProtocol.h).
- **Logs**: `horilog()` writes to `IOLog` and to a 32 KB in-kernel ring buffer (`[seconds.millis] message`) readable by the app.
- **Recovery**: a 2 s watchdog resets the USB device after 45 s of silence; normal unplug/re-plug creates a fresh driver instance and reruns the handshake.
- **The release version** is written in `Info.plist`, `kmod_info.c`, `HORIGIPWheel.h`, the bundled kext, the installed kext and the build output. The app and the kext always carry the same version: the updater only accepts a staged app + kext that match the release.

### App (`HORIDriver Tool.app`)

- Native SwiftUI app built with `swiftc` only (no Xcode project). The Rust edition (`rust/`) shows the same UI written in HTML, CSS and JavaScript inside a WKWebView window.
- Talks to the driver with `IOServiceOpen` + `IOConnectCallStructMethod`; blobs are encoded/decoded byte-by-byte so C padding cannot break it.
- Hidden `--demo` flag runs the UI with simulated input for screenshots and UI tests; `--skip-setup` skips the setup screens (with or without `--demo`); `--tab remap|sensitivity|test|logs` opens on a tab; `--check-updates` and `--stage-update` test the update feed; `--apply-config` applies the saved settings once and exits (`0` on success, `1` when the driver is unavailable, no saved settings exist, or the apply fails); `--background-agent` runs the silent login worker; `--help` and `--version` print usage or the version. `--demo` cannot be combined with a CLI mode, and only one CLI mode can be used at a time; either conflict exits `2`. Two test hooks move the state and the update feed: `HORIDRIVER_SUPPORT_DIR` puts config, logs, update state and staging in that folder, and `HORIDRIVER_UPDATE_FEED` sets the release feed URL (HTTPS or a local `file://` URL; remote hosts are rejected). Both work in the release build. `HORIDRIVER_SUPPORT_DIR` moves only files, not the live driver: `--apply-config` and `--background-agent` still talk to the installed driver.
- Config, info and state blobs are validated in both directions: invalid remaps, ranges, sensitivity, deadzone and calibration values are clamped or reset to safe defaults.
- Heavy work (kext inspection with `kmutil`, installs, downloads) runs off the main thread. Log writes are atomic appends, so the app and the worker never overwrite each other.

### Files the app uses

| Path | Purpose |
|------|---------|
| `/Library/Extensions/HORIGIPWheel.kext` | Installed driver (same version as the app) |
| `~/Library/Application Support/HORIDriverTool/config.json` | Saved remap / steering config |
| `~/Library/Application Support/HORIDriverTool/update_state.json` | Last update check, installed-pending-restart state |
| `~/Library/Application Support/HORIDriverTool/Update/` | Temporary update staging; removed after install, cancellation or failure. A staged copy is never installed without a fresh release check |
| `~/Library/Logs/HORIDriverTool.log` | App + worker log |
| `~/Library/LaunchAgents/com.local.horidrivertool.agent.plist` | Runs the background worker at login |
| `/Library/Application Support/HORIGIPWheel/` | Optional boot helper and any non-system libraries it needs |
| `/Library/LaunchDaemons/com.local.horigipwheel.plist` | Runs the boot helper at boot (optional) |

---

## Building from source

**Requirements:** macOS 26 (x86_64) and Xcode Command Line Tools (`xcode-select --install`). No Xcode needed.

```bash
git clone https://github.com/NDKSMN/HORIGIPWeelMacDriver.git
cd HORIGIPWeelMacDriver

# 1. Build the driver
bash driver/build.sh          # -> driver/build/HORIGIPWheel.kext

# 2. Build the SwiftUI app (bundles the kext from step 1)
bash app/build.sh             # -> app/build/HORIDriver Tool.app

# 3. Build the SwiftUI DMG and the updater zip (optional)
bash app/make_dmg.sh          # -> dist/HORIDriverTool-<version>.dmg and dist/HORIDriverTool-<version>.zip (<version> from Info.plist)

# 4. Build the Rust edition + its DMG and zip (optional, needs Rust; x86_64 Mac)
(cd rust && bash build.sh && bash make_dmg.sh)   # -> rust/build/HORIDriver Tool.app, dist/HORIDriverTool_Rust.dmg, dist/HORIDriverTool_Rust.zip
```

Useful commands:

```bash
# Check docs, links, security files and shared version parity (also runs in CI)
python3 .github/scripts/check_repo.py

# Run the SwiftUI edition logic self-tests (no GUI, driver or network needed)
bash app/tests/run_tests.sh

# Run the Rust edition tests (models, config, updater and driver rules)
(cd rust && cargo test)

# Regenerate the transparent black-wheel icon (PNG + ICNS + docs/icon-1024.png)
bash app/make_icons.sh

# Verify the kext is loaded (after installing + restarting)
kmutil showloaded | grep HORIGIPWheel
```

---

## Project structure

```text
HORIGIPWeelMacDriver/
├── .github/
│   ├── ISSUE_TEMPLATE/
│   │   ├── bug_report.yml           # Bug report form (no security reports)
│   │   └── config.yml               # Private security report + Discord links
│   ├── scripts/
│   │   └── check_repo.py            # Docs, links and edition version parity checks
│   ├── workflows/
│   │   └── ci.yml                   # Swift + Rust checks on every PR
│   ├── PULL_REQUEST_TEMPLATE.md     # PR checks for both editions and docs
│   └── dependabot.yml               # Weekly Cargo dependency PRs (Rust edition)
├── app/
│   ├── App.swift               # Window, sidebar, setup flow
│   ├── AppModel.swift          # State machine, polling, save/install logic
│   ├── Components.swift        # Cards, steering gauge, minimal wheel glyph
│   ├── DriverClient.swift      # IOKit user client + bundled kext installer
│   ├── AppLog.swift            # Atomic app log + saved config store
│   ├── BackgroundAgent.swift   # Silent login worker + LaunchAgent installer
│   ├── UpdateChecker.swift     # GitHub releases: auto download, install & restart state
│   ├── UpdateNotifier.swift    # macOS notification with one visible Reboot Now button
│   ├── Models.swift            # Control list, HORIConfig, HORIState codecs
│   ├── Views/                  # Remap, Sensitivity, Test, Logs tabs
│   ├── main.swift              # GUI / worker / CLI entry point
│   ├── make_icon.swift         # Draws the transparent black wheel icon
│   ├── make_icons.sh           # PNG + ICNS generator
│   ├── make_dmg.sh             # Drag-to-Applications DMG builder
│   ├── build.sh                # swiftc build script
│   ├── tests/                  # Logic self-tests (bash app/tests/run_tests.sh)
│   └── Resources/              # Info.plist, AppIcon.icns, icon PNG
├── driver/
│   ├── HORIGIPWheel/
│   │   ├── HORIGIPWheel.cpp/.h # GIP protocol, HID output, transform, user client API
│   │   ├── HORIUserClient.cpp/.h
│   │   ├── HORIProtocol.h      # Shared app <-> driver structs and selectors
│   │   ├── Xbox360HIDDescriptor.h
│   │   ├── Info.plist          # USB matching + version
│   │   ├── kmod_info.c
│   │   └── shims/IOKit/hid/IOHIDPrivateKeys.h
│   ├── build.sh                # clang + ld kext build script
│   ├── install.sh              # Manual kext installer (root)
│   ├── daemon/                 # Boot helper LaunchDaemon (recommended)
│   ├── helper/                 # wheel_config.c (libusb) + README
│   └── setup_helper.sh         # Installs the boot helper
├── rust/
│   ├── src/                    # Rust edition: main, gui (window + state), models, store, driver, update, notify, agent, demo, ffi
│   ├── web/                    # Rust edition UI: index.html, styles.css, app.js
│   ├── Cargo.toml
│   ├── build.sh                # cargo release build + app bundle assembly
│   └── make_dmg.sh             # Rust DMG + updater zip builder
├── dist/                       # Built DMG and zip files (not in git)
├── docs/                       # Icon, banner and screenshots
├── CONTRIBUTING.md             # PR rules and edition / docs parity checks
├── SECURITY.md                 # Security policy, scope and private reporting
├── LICENSE                     # GNU General Public License v2.0
├── README.md
└── .gitignore
```

---

## Troubleshooting

| Problem | Fix |
|---------|-----|
| App shows **“Install Now?”** after first open | The automatic install prompt was cancelled or failed. Click **Install Now?** and approve the password dialog. **Check Again** only re-checks the driver; it does not start the install. |
| App shows **“Restart your Mac”** | Click **Restart Mac** — a new kext only loads after a restart. |
| Wheel lights do not turn on | Unplug and re-plug the wheel's USB cable, wait 3 seconds, check the **Logs** tab for `started` / `sending GIP startup`. |
| Wheel not found after login | Make sure the wheel is plugged in; the app retries automatically while the wheel is disconnected. If it still does not appear after a restart or re-plug, install the [boot helper](#boot-helper-recommended); it sets USB configuration 1 and reloads the driver. |
| Controls work in one game but not another | Check the **Test** tab and press **Copy Logs**. Verify the game uses standard gamepad mapping (Xbox 360 mode). |
| Steering feels too fast in a game | **Sensitivity → Steering range** → try 360° or 540° → **Save**. |
| Wheel pulls to one side / drifts at rest | **Test → Calibration**: rest straight → **Zero Center**; then **Set Left Lock** / **Set Right Lock**. |
| An update was installed, but nothing changed yet | Restart the Mac — new app and kext versions only become active after a restart. The notification says: **Update installed** — “HORIDriver Tool `<version>` is installed. Reboot now, or close this notice to do it later.” Click **Reboot Now** in the notification, or close it and restart later. |
| No restart notification after an update | Allow notifications for HORIDriver Tool in **System Settings → Notifications**. Then check the **Logs** tab (or `~/Library/Logs/HORIDriverTool.log`) for `Update check` and `Update notification` lines. If the admin prompt was cancelled, the worker retries on the next 4-hour check. |
| Game says Force Feedback unavailable | Expected — FFB is not implemented yet. |

<details>
<summary><b>Is it safe to remove the driver?</b></summary>

Yes. First stop the background worker with `launchctl bootout gui/$(id -u)/com.local.horidrivertool.agent 2>/dev/null || true`. Then delete `/Library/Extensions/HORIGIPWheel.kext`, delete `~/Library/Application Support/HORIDriverTool/`, and remove `~/Library/LaunchAgents/com.local.horidrivertool.agent.plist`. If you installed the optional boot helper, run `sudo launchctl bootout system/com.local.horigipwheel 2>/dev/null || true`, then delete `/Library/LaunchDaemons/com.local.horigipwheel.plist`, `/Library/Application Support/HORIGIPWheel/` and any old `/usr/local/libexec/horigipwheel-helper.sh` and `/usr/local/libexec/wheel_config` files. Then restart your Mac. Uninstalling the app does not delete the kext by itself.
</details>

<details>
<summary><b>Why is a background worker installed?</b></summary>

macOS kexts do not keep global settings by themselves, and apps cannot check for updates while closed. The tiny worker (`--background-agent`, started at login with no window, ~2 s loop, idle CPU near zero) applies your saved `config.json` to the driver after boot and after every wheel re-plug, and checks GitHub Releases every 4 hours.
</details>

<details>
<summary><b>Will an update install without asking?</b></summary>

The worker downloads and installs new app + kext versions by itself, but macOS always asks for an administrator password before files in `/Applications` and `/Library/Extensions` are replaced. After a successful install, the worker posts a notification with one visible **Reboot Now** button. Nothing restarts until you click **Reboot Now** in that notification; close the notification to restart later.
</details>

<details>
<summary><b>Does it work on Apple Silicon?</b></summary>

The driver is a classic x86_64 kext and is tested on an Intel hackintosh (macOS 26.6.2). The app is built for x86_64; on Apple Silicon you would need to build the kext for arm64 and may hit additional kext restrictions.
</details>

<details>
<summary><b>Does it work with other wheels?</b></summary>

Only the HORI Racing Wheel Overdrive has been tested so far. It might work on other wheels, and maybe all of them, but this needs testing. Post your wheel in the [Discord server](https://discord.gg/EqMHG4t8X2) or see [Wheel compatibility and testing](#wheel-compatibility-and-testing) if you want to help.
</details>

---

## Contributing

Pull requests are welcome — clean code, small focused changes, no unrelated rewrites. See [`CONTRIBUTING.md`](CONTRIBUTING.md) for the full rules.

1. Fork the repo and create a branch (`git checkout -b feat/my-change`). `main` is protected: **every fix goes through a pull request**, and direct pushes are blocked.
2. Make the fix in both editions when they share the behavior, UI text, protocol, config or data (`app/` for SwiftUI and `rust/` for Rust), and update `README.md`, `SECURITY.md` and other repo data to match. If only one edition changed, say why in the PR.
3. Run `python3 .github/scripts/check_repo.py`, the SwiftUI tests (`bash app/tests/run_tests.sh`) and the Rust tests (`(cd rust && cargo test)`). CI runs the same checks on every pull request, and `main` requires the **Swift + Rust checks** result before merge. Build both editions (see [Building from source](#building-from-source)), then test with the wheel or `--demo` mode. Include logs/screenshots in the PR if useful.
4. Open a pull request describing **why** the change exists and what you tested; the PR template lists the checks.

Found a bug? Report it in the feedback forum on the [Discord server](https://discord.gg/EqMHG4t8X2) or open an [issue](https://github.com/NDKSMN/HORIGIPWeelMacDriver/issues) with the output of **Copy Logs** from the app. Do not report security bugs in public — follow [`SECURITY.md`](SECURITY.md).

**Testers and team members wanted:** if you own another wheel and want to help test, post the wheel model, USB ID and your results in the [Discord server](https://discord.gg/EqMHG4t8X2) (feedback forum) or open an [issue](https://github.com/NDKSMN/HORIGIPWeelMacDriver/issues). See [Wheel compatibility and testing](#wheel-compatibility-and-testing).

---

## Security

Found a security problem? **Do not open a public issue or post it on Discord.** Use [GitHub private vulnerability reporting](https://github.com/NDKSMN/HORIGIPWeelMacDriver/security/advisories/new).

The full [security policy](SECURITY.md) lists supported versions, the parts in scope (kext, boot helper, SwiftUI and Rust apps, updater), what to include in a report, response times, safe harbor, and the known security model of the ad-hoc-signed apps and updater.

---

## Contributors

<table>
  <tr>
    <td align="center" width="150">
      <a href="https://github.com/NDKSMN"><img src="https://github.com/NDKSMN.png" width="76" alt="NDKSMN"><br><sub><b>NDKSMN</b></sub></a><br>
      <sub>Idea, testing & wheel</sub>
    </td>
    <td align="center" width="150">
      <a href="https://freebuff.com"><img src="https://img.shields.io/badge/Freebuff-AI%20coding%20agent-E5322D?style=for-the-badge" alt="Freebuff"><br><sub><b>Freebuff</b></sub></a><br>
      <sub>Driver, app, updater & docs</sub>
    </td>
  </tr>
</table>

Commit trailers use the standard co-author format:

```text
Co-Authored-By: Freebuff <noreply@freebuff.com>
```

GitHub's contributor list only counts accounts with a linked email; `noreply@freebuff.com` is not linked to a GitHub account, so Freebuff is credited here and in the commit trailer instead.

---

## License

This project is free and open-source software under the **GNU General Public License v2.0**. See [`LICENSE`](LICENSE) for the full text.

You may use, study, share and change the code. If you share a changed version, you must share it under the same license and include the source code.

### Credits

- HID report descriptor based on the Xbox 360 controller descriptor from the [360Controller](https://github.com/360Controller/360Controller) project (GPL-2.0-or-later, © 2006–2013 Colin Munro).
- GIP protocol details from Microsoft's `[MS-GIPUSB]` documentation.
- Built with SwiftUI, AppKit, IOKit and a lot of `IOLog`.

---

<div align="center">
  <sub>Not affiliated with HORI, Microsoft or Xbox. Use at your own risk.</sub>
</div>
