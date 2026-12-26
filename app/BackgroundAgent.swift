import Foundation
import AppKit

/// Headless helper started at login by a LaunchAgent.  It waits for the driver
/// (wheel plugged in, boot finished) and pushes the saved configuration into
/// the kext, so remaps and sensitivity survive reboots and re-plugs.
enum BackgroundAgent {
    static func run() -> Never {
        AppLog.setup()
        AppLog.log("Background agent started", source: "agent")
        UpdateNotifier.setUp()

        let client = DriverClient()
        var lastEntryID: UInt64 = 0
        var lastSignature = ""
        var badConfigStamp = ""
        var lastApplyFailureKey = ""

        while true {
            if let info = client.openAndGetInfo() {
                let entry = client.entryID
                if let saved = SavedConfigStore.loadWithSignature() {
                    badConfigStamp = ""
                    let newInstance = entry != lastEntryID
                    let newFile = saved.signature != lastSignature
                    if newInstance || newFile {
                        let current = client.getConfig() ?? .default
                        if current.sameSettings(as: saved.config) {
                            if newInstance {
                                AppLog.log("Driver ready (entry \(entry)); saved settings already active", source: "agent")
                            }
                            lastEntryID = entry
                            lastSignature = saved.signature
                            lastApplyFailureKey = ""
                        } else if client.setConfig(saved.config) {
                            AppLog.log("Applied saved settings to driver (entry \(entry), \(saved.config.summary))", source: "agent")
                            lastEntryID = entry
                            lastSignature = saved.signature
                            lastApplyFailureKey = ""
                        } else {
                            // Keep the old entry/signature so the settings are
                            // retried on the next loop.  Still run the update
                            // check below.  Log the failure once per entry/file
                            // so a persistent driver error does not spam.
                            let key = "\(entry):\(saved.signature)"
                            if key != lastApplyFailureKey {
                                lastApplyFailureKey = key
                                AppLog.log("Could not apply saved settings: \(client.lastError)", source: "agent")
                            }
                            client.close()
                        }
                    }
                } else {
                    lastEntryID = entry
                    lastSignature = ""
                    // config.json exists but cannot be decoded: say so once per
                    // file change so a corrupt file is never silent (and the
                    // log is not spammed every 2 seconds).
                    if let stamp = SavedConfigStore.fileStamp(), stamp != badConfigStamp {
                        badConfigStamp = stamp
                        AppLog.log("Saved config file exists but could not be read; using driver settings", source: "agent")
                    }
                }
                _ = info
            } else {
                client.close()
            }
            // Checks GitHub releases every 4 hours, downloads a newer app +
            // kext in the background, installs it and posts a restart notice.
            UpdateAgent.tickIfDue()
            // Run the main run loop instead of sleeping so macOS can deliver
            // notification action clicks (Restart Now / Do it later) to the
            // UNUserNotificationCenter delegate.
            RunLoop.current.run(until: Date().addingTimeInterval(2.0))
        }
    }
}

/// Installs / refreshes the per-user LaunchAgent that runs the background agent.
enum BackgroundAgentInstaller {
    static let label = "com.local.horidrivertool.agent"

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(label).plist")
    }

    @discardableResult
    static func runLaunchctl(_ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus
        } catch {
            return -1
        }
    }

    static func ensureInstalled() {
        if Bundle.main.bundlePath.contains("AppTranslocation") {
            AppLog.log("Background agent not installed: app is running from a translocated copy; move it to /Applications")
            return
        }
        // A mounted disk image lives under /Volumes.  Never point the
        // LaunchAgent at a path that disappears when the user ejects it.
        if Bundle.main.bundlePath.hasPrefix("/Volumes/") {
            AppLog.log("Background agent not installed: app is running from a mounted disk image; move it to /Applications")
            return
        }
        let exe = Bundle.main.executablePath ?? CommandLine.arguments[0]
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [exe, "--background-agent"],
            "RunAtLoad": true,
            "KeepAlive": true,
            "ThrottleInterval": 10,
            "ProcessType": "Background"
        ]
        guard let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) else {
            return
        }
        let url = plistURL
        let oldData = try? Data(contentsOf: url)
        let changed = oldData != data
        if changed {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                AppLog.log("Could not write agent plist: \(error.localizedDescription)")
                return
            }
        }

        let domain = "gui/\(getuid())"
        let service = "\(domain)/\(label)"
        let loaded = runLaunchctl(["print", service]) == 0
        if changed && loaded {
            _ = runLaunchctl(["bootout", service])
            Thread.sleep(forTimeInterval: 0.3)
        }
        if changed || !loaded {
            var r: Int32 = -1
            for attempt in 1...3 {
                r = runLaunchctl(["bootstrap", domain, url.path])
                if r == 0 { break }
                if attempt < 3 { Thread.sleep(forTimeInterval: 0.5) }
            }
            AppLog.log("Background agent \(r == 0 ? "started" : "bootstrap returned \(r)")")
        }
    }
}
