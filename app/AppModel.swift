import Foundation
import AppKit
import Observation

enum Tab: String, CaseIterable, Identifiable {
    case remap, sensitivity, test, logs
    var id: String { rawValue }
    var title: String {
        switch self {
        case .remap: return "Remap"
        case .sensitivity: return "Sensitivity"
        case .test: return "Test"
        case .logs: return "Logs"
        }
    }
    var subtitle: String {
        switch self {
        case .remap: return "Choose what each wheel button and pedal does"
        case .sensitivity: return "Tune steering range, sensitivity and deadzone"
        case .test: return "Test every button and check for stick drift"
        case .logs: return "Driver and app logs, ready to copy"
        }
    }
    var icon: String {
        switch self {
        case .remap: return "arrow.triangle.2.circlepath"
        case .sensitivity: return "steeringwheel"
        case .test: return "gauge"
        case .logs: return "doc.plaintext"
        }
    }
}

enum SetupState: Equatable {
    case checking
    case notInstalled
    case updateRequired(installed: String)
    case installing
    case restartRequired(installed: String, loadedVersion: String?)
    case driverInstalledNoWheel(installed: String)
    case wheelDetected(HORIInfo)
    case ready
}

/// Live driver state. Each field is tracked separately (Observation), so a
/// steering change only redraws the views that show steering: button chips
/// stay still until a button changes, and the sidebar/static cards never
/// redraw at the 12 Hz wheel poll rate.
@Observable final class LiveStore {
    var active = false
    var inputAgeMs: UInt32 = 0xFFFFFFFF
    var hasRecentInput = false
    var hasEverHadInput = false
    var inputPackets: UInt32 = 0
    var gipButtons: UInt16 = 0
    var rawSteer: Int16 = 0
    var rawLY: Int16 = 0
    var rawRX: Int16 = 0
    var rawRY: Int16 = 0
    var rawBrake: UInt16 = 0
    var rawGas: UInt16 = 0
    var guidePressed = false
    var hidButtons: UInt16 = 0
    var hidLT: UInt8 = 0
    var hidRT: UInt8 = 0
    var outLX: Int16 = 0
    var outLY: Int16 = 0
    var outRX: Int16 = 0
    var outRY: Int16 = 0
    var configGeneration: UInt32 = 0
    var remapActive = false

    var state: HORIState {
        get {
            HORIState(active: active, inputAgeMs: inputAgeMs, inputPackets: inputPackets,
                      gipButtons: gipButtons, rawSteer: rawSteer, rawLY: rawLY, rawRX: rawRX,
                      rawRY: rawRY, rawBrake: rawBrake, rawGas: rawGas, guidePressed: guidePressed,
                      hidButtons: hidButtons, hidLT: hidLT, hidRT: hidRT, outLX: outLX,
                      outLY: outLY, outRX: outRX, outRY: outRY, configGeneration: configGeneration,
                      remapActive: remapActive)
        }
        set { apply(newValue) }
    }

    /// Copy only the fields that changed: assigning an equal value would still
    /// notify Observation and redraw every view that reads that field.
    func apply(_ s: HORIState) {
        if active != s.active { active = s.active }
        if inputAgeMs != s.inputAgeMs { inputAgeMs = s.inputAgeMs }
        if hasRecentInput != s.hasRecentInput { hasRecentInput = s.hasRecentInput }
        if hasEverHadInput != s.hasEverHadInput { hasEverHadInput = s.hasEverHadInput }
        if inputPackets != s.inputPackets { inputPackets = s.inputPackets }
        if gipButtons != s.gipButtons { gipButtons = s.gipButtons }
        if rawSteer != s.rawSteer { rawSteer = s.rawSteer }
        if rawLY != s.rawLY { rawLY = s.rawLY }
        if rawRX != s.rawRX { rawRX = s.rawRX }
        if rawRY != s.rawRY { rawRY = s.rawRY }
        if rawBrake != s.rawBrake { rawBrake = s.rawBrake }
        if rawGas != s.rawGas { rawGas = s.rawGas }
        if guidePressed != s.guidePressed { guidePressed = s.guidePressed }
        if hidButtons != s.hidButtons { hidButtons = s.hidButtons }
        if hidLT != s.hidLT { hidLT = s.hidLT }
        if hidRT != s.hidRT { hidRT = s.hidRT }
        if outLX != s.outLX { outLX = s.outLX }
        if outLY != s.outLY { outLY = s.outLY }
        if outRX != s.outRX { outRX = s.outRX }
        if outRY != s.outRY { outRY = s.outRY }
        if configGeneration != s.configGeneration { configGeneration = s.configGeneration }
        if remapActive != s.remapActive { remapActive = s.remapActive }
    }

    // Thresholds live in `ControlRules` (Models.swift), shared with `HORIState`.
    // The rule inputs are autoclosures, so reading `rawPressed(.a)` subscribes
    // the view to `gipButtons` only, not to steering or pedal fields.
    func rawPressed(_ c: Control) -> Bool {
        ControlRules.rawPressed(c, guide: guidePressed, gipButtons: gipButtons, rawBrake: rawBrake, rawGas: rawGas)
    }

    func rawLevel(_ c: Control) -> Double {
        ControlRules.rawLevel(c, guide: guidePressed, gipButtons: gipButtons, rawBrake: rawBrake, rawGas: rawGas)
    }

    /// Final state sent to macOS (after remapping).
    func outputPressed(_ c: Control) -> Bool {
        ControlRules.outputPressed(c, hidButtons: hidButtons, hidLT: hidLT, hidRT: hidRT)
    }

    func outputLevel(_ c: Control) -> Double {
        ControlRules.outputLevel(c, hidButtons: hidButtons, hidLT: hidLT, hidRT: hidRT)
    }
}

final class AppModel: NSObject, ObservableObject {
    @Published var setupState: SetupState = .checking
    @Published var selectedTab: Tab = .remap {
        didSet {
            if selectedTab == .logs && isReady {
                refreshLogs()
            }
        }
    }
    @Published var config: HORIConfig = .default
    @Published var savedConfig: HORIConfig = .default
    let liveStore = LiveStore()
    /// Live driver state. Kept in `liveStore` so views that do not show live
    /// data are not redrawn on every wheel sample (12 times a second).
    var live: HORIState {
        get { liveStore.state }
        set { liveStore.apply(newValue) }
    }
    @Published var logText: String = ""
    @Published var savedFlash = false
    @Published var copyFlash = false
    @Published var alertMessage: String?
    @Published var busyInstalling = false
    /// Updated only when the connection state changes, so the sidebar does not
    /// redraw at the 12 Hz wheel poll rate.
    @Published private(set) var wheelConnected = false

    private(set) var info: HORIInfo?
    let client = DriverClient()

    private var didContinue = false
    private var started = false
    private var timer: Timer?
    private var tickCount = 0
    private var lastInstallCheck = Date.distantPast
    private var cachedInstall: (installed: String?, loaded: String?) = (nil, nil)
    private var installCheckInFlight = false
    private var recheckPending = false
    private var installCheckGeneration = 0
    private var didAutoInstall = false
    private var terminateObserver: NSObjectProtocol?
    private var savedFlashWork: DispatchWorkItem?
    private var copyFlashWork: DispatchWorkItem?

    var isReady: Bool {
        if case .ready = setupState { return true }
        return false
    }

    var hasUnsavedChanges: Bool {
        isReady && !config.sameSettings(as: savedConfig)
    }

    var connectionIsLive: Bool {
        isReady && (client.isOpen || demoMode)
    }

    /// Hidden preview mode (`--demo`) for UI checks without the driver.
    let demoMode = CommandLine.arguments.contains("--demo")

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        if let i = CommandLine.arguments.firstIndex(of: "--tab"), i + 1 < CommandLine.arguments.count,
           let tab = Tab(rawValue: CommandLine.arguments[i + 1]) {
            selectedTab = tab
        }
        if demoMode {
            AppLog.quiet = true
            refreshSetup()
        } else {
            AppLog.setup()
            AppLog.log("HORIDriver Tool launched")
            // launchctl calls and bootstrap retries can take a second or two;
            // keep them off the main thread so the first frame stays smooth.
            DispatchQueue.global(qos: .utility).async {
                BackgroundAgentInstaller.ensureInstalled()
            }
            observeTermination()
            refreshSetup()
        }
        // 12 Hz: every live SwiftUI update redraws the window backing store.
        // 12 Hz keeps CPU near the Rust edition; the nominal period is 83 ms.
        let t = Timer(timeInterval: 1.0 / 12.0, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func observeTermination() {
        guard terminateObserver == nil else { return }
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.revertUnsavedPreviewOnQuit()
        }
    }

    /// Live edits are applied to the driver as a preview.  If the app quits
    /// without Save, put the saved settings back so the driver matches
    /// config.json again (and the background agent has nothing to undo).
    private func revertUnsavedPreviewOnQuit() {
        guard isReady, !demoMode, hasUnsavedChanges, client.isOpen else { return }
        if client.applyConfig(savedConfig) {
            AppLog.log("Reverted unsaved preview on quit")
        }
        config = savedConfig
        client.close()
    }

    @objc private func tick() {
        tickCount += 1
        if isReady {
            if selectedTab == .logs {
                // The Logs tab shows no live values: poll the driver at 2 Hz so
                // a disconnect is still noticed, and refresh the log text.
                if tickCount % 6 == 0 { pollState() }
                if tickCount % 18 == 0 { refreshLogs() }
            } else {
                pollState()
            }
        } else if tickCount % 6 == 0 {
            // Re-check every 0.5 s while waiting for the wheel or driver.
            // The kext inspection itself runs off the main thread.
            switch setupState {
            case .notInstalled, .updateRequired, .driverInstalledNoWheel, .restartRequired, .checking, .wheelDetected:
                refreshSetup()
            default:
                break
            }
        }
    }

    // MARK: Connection / setup

    func refreshSetup() {
        if demoMode {
            let demoInfo = HORIInfo(flags: 1, vendorId: 0x0F0D, productId: 0x0152,
                                    model: "HORI Racing Wheel Overdrive for Xbox Series X",
                                    version: UpdateChecker.currentVersion, configGeneration: 1, inputPackets: 0, logLength: 0)
            info = demoInfo
            if didContinue || CommandLine.arguments.contains("--skip-setup") {
                didContinue = true
                if !isReady {
                    config = .default
                    savedConfig = .default
                    live = demoLive()
                    setupState = .ready
                    refreshLogs()
                }
            } else {
                setupState = .wheelDetected(demoInfo)
            }
            return
        }
        if let info = client.openAndGetInfo() {
            self.info = info
            if didContinue || CommandLine.arguments.contains("--skip-setup") {
                didContinue = true
                if !isReady {
                    restoreConfigForConnection()
                    AppLog.log("Wheel connected: \(info.model) (driver \(info.version))")
                    setupState = .ready
                    refreshLogs()
                }
            } else {
                // Only log and replace the setup screen when the wheel identity
                // changes; inputPackets/logLength change constantly.
                var sameWheel = false
                if case .wheelDetected(let shown) = setupState {
                    sameWheel = shown.model == info.model && shown.version == info.version &&
                        shown.vendorId == info.vendorId && shown.productId == info.productId
                }
                if !sameWheel {
                    AppLog.log("Wheel detected: \(info.model), driver \(info.version), USB \(info.usbID)")
                    setupState = .wheelDetected(info)
                }
            }
            return
        }

        if isReady && didContinue {
            AppLog.log("Driver connection lost: \(client.lastError)")
            live = .zero
            noteConnectionChange()
            // Leave the ready state right away so the 12 Hz poll stops; the
            // inspection below moves to the right setup screen.
            setupState = .checking
        }

        refreshInstallState(force: false)
    }

    /// Check the installed/loaded kext off the main thread.  `kmutil showloaded`
    /// takes about a second, so running it synchronously froze the UI every
    /// few seconds on the setup screens.
    private func refreshInstallState(force: Bool) {
        if !force && Date().timeIntervalSince(lastInstallCheck) < 15.0 {
            // Never overwrite the Installing screen while the installer runs.
            if !busyInstalling {
                applyInspection(installed: cachedInstall.installed, loaded: cachedInstall.loaded)
            }
            return
        }
        guard !installCheckInFlight else { return }
        installCheckInFlight = true
        installCheckGeneration += 1
        let generation = installCheckGeneration
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let installed = DriverInstall.installedVersion()
            let loaded = installed != nil ? DriverInstall.loadedVersion() : nil
            DispatchQueue.main.async {
                guard let self = self, generation == self.installCheckGeneration else { return }
                self.installCheckInFlight = false
                self.lastInstallCheck = Date()
                self.cachedInstall = (installed, loaded)
                // The wheel may have come back, or an install may have started,
                // while kmutil was running; never overwrite those states.
                if !self.demoMode, !self.client.isOpen, !self.busyInstalling {
                    self.applyInspection(installed: installed, loaded: loaded)
                }
                // A Check Again click came in while kmutil was running: run one
                // fresh check now instead of stacking workers.
                if self.recheckPending {
                    self.recheckPending = false
                    if !self.busyInstalling, !self.client.isOpen {
                        self.refreshInstallState(force: true)
                    }
                }
            }
        }
    }

    private func applyInspection(installed: String?, loaded: String?) {
        let next: SetupState
        if let installed = installed {
            if !DriverInstall.meetsMinimum(installed) {
                // An old kext file must be replaced, even when it is not loaded
                // yet (otherwise the app would ask for a restart forever).
                next = .updateRequired(installed: installed)
            } else if let loaded = loaded {
                if loaded != installed {
                    next = .restartRequired(installed: installed, loadedVersion: loaded)
                } else {
                    next = .driverInstalledNoWheel(installed: installed)
                }
            } else {
                next = .restartRequired(installed: installed, loadedVersion: nil)
            }
        } else if let loaded = loaded, !DriverInstall.meetsMinimum(loaded) {
            next = .updateRequired(installed: loaded)
        } else {
            next = .notInstalled
        }
        if setupState != next {
            setupState = next
        }
        // First open from the DMG: install the kext bundled in the app right
        // away (one admin prompt).  If the user cancels, the setup card with
        // the Install Now? button stays so they can retry.
        if next == .notInstalled, !didAutoInstall, !isReady, !busyInstalling,
           DriverInstall.installSource() != nil {
            didAutoInstall = true
            installDriver()
        }
    }

    func checkAgain() {
        lastInstallCheck = .distantPast
        if !isReady && !busyInstalling { setupState = .checking }
        if installCheckInFlight {
            // One worker is already running kmutil; let it finish and start one
            // fresh check after it instead of stacking a worker per click.
            recheckPending = true
            return
        }
        refreshSetup()
    }

    func continueToApp() {
        if !demoMode && client.openAndGetInfo() == nil {
            refreshSetup()
            return
        }
        didContinue = true
        restoreConfigForConnection()
        setupState = .ready
        refreshLogs()
    }

    private func restoreConfigForConnection() {
        if demoMode {
            config = .default
            savedConfig = .default
            live = demoLive()
            return
        }
        let current = client.getConfig() ?? .default
        if let saved = SavedConfigStore.load() {
            let applied = current.sameSettings(as: saved) || client.applyConfig(saved)
            if applied {
                var c = saved
                if let fresh = client.getConfig() { c.generation = fresh.generation }
                config = c
                savedConfig = saved
                AppLog.log("Loaded saved settings: \(saved.summary)")
            } else {
                // Do not claim the saved settings are active when the driver
                // rejected them: show and log the real driver state.
                AppLog.log("Could not apply saved settings: \(client.lastError); using driver settings")
                config = current
                savedConfig = current
            }
        } else {
            if SavedConfigStore.fileStamp() != nil {
                AppLog.log("Saved config file exists but could not be read; using driver settings")
            }
            config = current
            savedConfig = current
        }
        live = client.getState() ?? .zero
    }

    /// Last connection state seen, for the VoiceOver announcement below.
    private var lastConnected: Bool?

    /// Announce connection changes with the same text as the web UI.
    private func noteConnectionChange() {
        let now = isReady && live.active
        if wheelConnected != now { wheelConnected = now }
        defer { lastConnected = now }
        guard let previous = lastConnected, previous != now else { return }
        announce(now ? "Wheel connected" : "Wheel offline")
    }

    private func pollState() {
        if demoMode {
            let next = demoLive()
            if next != live { live = next }
            noteConnectionChange()
            return
        }
        guard let state = client.getState() else {
            let err = client.lastError
            AppLog.log("Lost connection to driver: \(err)")
            client.close()
            live = .zero
            noteConnectionChange()
            lastInstallCheck = .distantPast
            installCheckInFlight = false
            recheckPending = false
            installCheckGeneration += 1
            // Stop the fast poll at once; the setup screen appears as soon as
            // the background kext inspection finishes.
            setupState = .checking
            refreshSetup()
            return
        }
        // Publish only when something the UI shows changed. `inputAgeMs`
        // counts up on every poll; only the recent-input threshold matters,
        // so an idle wheel does not redraw the window 12 times a second.
        if !sameVisibleState(state, live) { live = state }
        noteConnectionChange()
    }

    private func sameVisibleState(_ a: HORIState, _ b: HORIState) -> Bool {
        if a.hasRecentInput != b.hasRecentInput || a.hasEverHadInput != b.hasEverHadInput { return false }
        var x = a
        var y = b
        x.inputAgeMs = 0
        y.inputAgeMs = 0
        return x == y
    }

    // MARK: Config editing

    func updateConfig(_ mutate: (inout HORIConfig) -> Void) {
        var c = config
        mutate(&c)
        c.generation = config.generation
        // Every edit must stay inside the ranges the driver accepts, with
        // only valid remap destinations.
        c = c.sanitized()
        if c == config { return }
        config = c
        guard isReady, !demoMode else { return }
        if !client.applyConfig(c) {
            AppLog.log("Live preview apply failed: \(client.lastError)")
        }
    }

    func setRemap(source: Control, destination: Int) {
        guard source.rawValue < 17 else { return }
        updateConfig { $0.remap[source.rawValue] = UInt8(clamping: destination) }
    }

    func resetAll() {
        updateConfig { c in
            let generation = c.generation
            c = .default
            c.generation = generation
        }
    }

    func resetSteering() {
        updateConfig { c in
            c.rangeDeg = 900
            c.sensitivity = 100
            c.deadzonePct10 = 0
        }
    }

    func resetCalibration() {
        updateConfig { c in
            c.steerCenter = 0
            c.steerLeft = -32768
            c.steerRight = 32767
        }
    }

    // Calibration math uses Int so values near full lock can never overflow
    // Int16 (raw is ±32767).  Center is clamped to ±30000 like the kext.

    func zeroCenter() {
        guard live.hasEverHadInput else { return }
        let raw = Int(live.rawSteer)
        updateConfig { c in
            let center = min(30000, max(-30000, raw))
            c.steerCenter = Int16(center)
            if Int(c.steerLeft) > center - 1000 {
                c.steerLeft = Int16(clamping: max(-32768, center - 1000))
            }
            if Int(c.steerRight) < center + 1000 {
                c.steerRight = Int16(clamping: min(32767, center + 1000))
            }
        }
    }

    func setLeftLock() {
        guard live.hasEverHadInput else { return }
        let raw = Int(live.rawSteer)
        updateConfig { c in
            let center = Int(c.steerCenter)
            let candidate = min(raw, center - 1000)
            c.steerLeft = Int16(clamping: max(-32768, candidate))
        }
    }

    func setRightLock() {
        guard live.hasEverHadInput else { return }
        let raw = Int(live.rawSteer)
        updateConfig { c in
            let center = Int(c.steerCenter)
            let candidate = max(raw, center + 1000)
            c.steerRight = Int16(clamping: min(32767, candidate))
        }
    }

    func save() {
        guard isReady else { return }
        if demoMode {
            savedConfig = config
            savedFlash = true
            announce("Saved to driver")
            savedFlashWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.savedFlash = false }
            savedFlashWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
            return
        }
        guard client.setConfig(config) else {
            let msg = "Could not save to the driver: \(client.lastError)"
            AppLog.log(msg)
            alertMessage = msg
            return
        }
        // Re-read the config from the driver: the kext may clamp values (for
        // example the calibration center), and that sanitized copy is what
        // must be saved to disk and shown in the UI.
        let fresh = client.getConfig() ?? config
        config = fresh
        savedConfig = fresh
        guard SavedConfigStore.save(fresh) else {
            let msg = "Saved to the driver, but the settings file could not be written. The settings will reset after a restart or re-plug."
            AppLog.log("Saved settings to driver: \(fresh.summary) (config file write failed)")
            alertMessage = msg
            return
        }
        AppLog.log("Saved settings to driver: \(fresh.summary)")
        savedFlash = true
        announce("Saved to driver")
        savedFlashWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.savedFlash = false }
        savedFlashWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
    }

    /// VoiceOver announcement for short status changes (the same text the web
    /// UI puts in its live region).
    private func announce(_ text: String) {
        let target: Any = NSApp.mainWindow ?? NSApplication.shared
        NSAccessibility.post(element: target, notification: .announcementRequested,
                             userInfo: [.announcement: text,
                                        .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    // MARK: Logs

    func refreshLogs() {
        var driverLog = ""
        if demoMode {
            driverLog = demoDriverLog
        } else if client.isOpen {
            driverLog = client.getLog()
        }
        let appLog = demoMode ? demoAppLog : AppLog.readTail(maxBytes: 40000)
        let d = driverLog.trimmingCharacters(in: .newlines)
        let a = appLog.trimmingCharacters(in: .newlines)
        let text = "===== DRIVER LOG (HORIGIPWheel kext) =====\n" +
            (d.isEmpty ? "(no driver log)" : d) +
            "\n\n===== APP LOG =====\n" +
            (a.isEmpty ? "(no app log)" : a) + "\n"
        // Only publish when the text changed: reassigning @Published every
        // 1.5 s on the Logs tab redraws the view for nothing.
        if logText != text {
            logText = text
        }
    }

    func copyLogs() {
        refreshLogs()
        // Demo mode is a preview only: it must not change the real clipboard.
        if demoMode { return }
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(logText, forType: .string) else {
            AppLog.log("Could not copy logs to the clipboard")
            return
        }
        AppLog.log("Logs copied to clipboard (\(logText.count) characters)")
        copyFlash = true
        announce("Logs copied")
        copyFlashWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.copyFlash = false }
        copyFlashWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    func clearDriverLog() {
        if demoMode { return }
        if client.clearLog() {
            AppLog.log("Driver log cleared")
        } else {
            AppLog.log("Could not clear the driver log: \(client.lastError)")
        }
        refreshLogs()
    }

    // MARK: Demo data (only used with --demo)

    private func demoLive() -> HORIState {
        let t = Date().timeIntervalSinceReferenceDate
        let rawSteer = Int16(max(-32767, min(32767, 26000 * sin(t * 0.8))))
        let rawGas = UInt16(max(0, min(1023, ((sin(t * 0.55) + 1) / 2 * 1023))))
        let rawBrake = UInt16(max(0, min(1023, ((cos(t * 0.45) + 1) / 2 * 350))))
        var gip: UInt16 = 0
        if Int(t * 1.4) % 4 == 0 { gip |= 0x0010 }   // A
        if Int(t * 0.9) % 5 == 0 { gip |= 0x0004 }   // Menu
        if Int(t * 0.7) % 6 == 2 { gip |= 0x1000 }   // LB

        var hidButtons: UInt16 = 0
        let srcBits = gipToDemoBits(gip)
        for c in Control.allCases where !c.isPedal {
            let idx = c.rawValue
            guard idx < srcBits.count, srcBits[idx] else { continue }
            let dst = config.remap[idx]
            if let dc = Control(rawValue: Int(dst)) {
                if dc.xboxBit != 0 { hidButtons |= dc.xboxBit }
            }
        }
        var hidLT: UInt8 = 0
        var hidRT: UInt8 = 0
        let btnL = UInt8(rawBrake >> 2)
        let btnR = UInt8(rawGas >> 2)
        func applyPedal(_ src: Int, _ value: UInt8, _ outL: inout UInt8, _ outR: inout UInt8) {
            let dst = config.remap[src]
            if let dc = Control(rawValue: Int(dst)) {
                if dc.xboxBit != 0 {
                    if value >= 128 { hidButtons |= dc.xboxBit }
                } else if dc == .brake {
                    outL = max(outL, value)
                } else if dc == .gas {
                    outR = max(outR, value)
                }
            }
        }
        applyPedal(Control.brake.rawValue, btnL, &hidLT, &hidRT)
        applyPedal(Control.gas.rawValue, btnR, &hidLT, &hidRT)

        let dz: Double = Double(config.deadzonePct10) / 1000.0
        var norm = Double(rawSteer) / 32767.0
        if abs(norm) <= dz { norm = 0 } else if dz > 0 { norm = (norm - (norm < 0 ? -dz : dz)) / (1 - dz) }
        let scale = (900.0 / Double(max(1, config.rangeDeg))) * (Double(config.sensitivity) / 100.0)
        let outLX = Int16(max(-32767, min(32767, norm * scale * 32767.0)))

        return HORIState(
            active: true, inputAgeMs: 14, inputPackets: UInt32(truncatingIfNeeded: UInt64(t * 50)) % 100000, gipButtons: gip,
            rawSteer: rawSteer, rawLY: 0, rawRX: 0, rawRY: 0, rawBrake: rawBrake, rawGas: rawGas,
            guidePressed: false, hidButtons: hidButtons, hidLT: hidLT, hidRT: hidRT,
            outLX: outLX, outLY: 0, outRX: 0, outRY: 0,
            configGeneration: config.generation, remapActive: !config.isDefault
        )
    }

    private func gipToDemoBits(_ g: UInt16) -> [Bool] {
        var bits = [Bool](repeating: false, count: Control.allCases.count)
        for c in Control.allCases where c.gipBit != 0 {
            bits[c.rawValue] = (g & c.gipBit) != 0
        }
        return bits
    }

    // Demo log text uses the running build version, like the real logs.
    private var demoDriverLog: String {
        """
        [   31.204] started (\(UpdateChecker.currentVersion))
        [   31.318] device: HORI Racing Wheel Overdrive for Xbox Series X (USB 0f0d:0152)
        [   31.320] interface opened, ep in=82 out=02 same=0 timer=1
        [   31.451] announce received (initSent=0)
        [   31.660] sending GIP startup: power on, LED on, security passed
        [   31.842] emit 20 bytes -> rc=0x0 buf=1
        [   64.905] config saved (gen 1): range=540 deg, sensitivity=100%, deadzone=0.0%, center=0, left=-32768, right=32767, remaps=1
        """
    }

    private var demoAppLog: String {
        """
        [2026-12-23 11:53:17.428] [app] HORIDriver Tool launched
        [2026-12-23 11:53:18.922] [agent] Background agent started
        [2026-12-23 11:53:21.015] [app] Wheel detected: HORI Racing Wheel Overdrive for Xbox Series X, driver \(UpdateChecker.currentVersion), USB 0F0D:0152
        [2026-12-23 11:53:24.380] [app] Saved settings to driver: range=540deg sens=100% deadzone=0.0% center=0 left=-32768 right=32767 remaps=1
        """
    }

    // MARK: Install / restart

    func installDriver() {
        // Demo mode is a preview only: it must never start a real install.
        guard !busyInstalling, !demoMode else { return }
        let source = DriverInstall.installSource()
        AppLog.log("Installing bundled driver")
        guard let source = source else {
            alertMessage = "HORIGIPWheel.kext was not found inside the app."
            return
        }
        busyInstalling = true
        setupState = .installing
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let error = DriverInstall.install(source: source)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busyInstalling = false
                self.lastInstallCheck = .distantPast
                self.installCheckInFlight = false
                self.recheckPending = false
                self.installCheckGeneration += 1
                if let error = error {
                    AppLog.log("Install failed: \(error)")
                    self.alertMessage = "Install failed: \(error)"
                } else {
                    AppLog.log("Driver installed")
                }
                self.setupState = .checking
                self.refreshSetup()
            }
        }
    }

    func restartMac() {
        // Demo mode is a preview only: it must never ask to restart the Mac.
        guard !demoMode else { return }
        AppLog.log("Restart requested from app")
        let script = "do shell script \"(sleep 1; /sbin/shutdown -r now) >/dev/null 2>&1 &\" with administrator privileges"
        DispatchQueue.global().async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", script]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            do {
                try p.run()
            } catch {
                AppLog.log("Restart failed to start: \(error.localizedDescription)")
                return
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let out = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let status = p.terminationStatus
            if status == 0 {
                AppLog.log("Restart requested (status 0)")
            } else {
                AppLog.log("Restart prompt cancelled or failed (status \(status)): \(out.isEmpty ? "(none)" : out)")
            }
        }
    }
}
