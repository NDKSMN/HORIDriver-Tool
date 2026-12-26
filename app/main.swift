import Foundation

// Entry point.  The same binary runs the GUI, the background config/update
// agent and small CLI helpers, depending on the arguments.

let arguments = CommandLine.arguments

if arguments.contains("--help") || arguments.contains("-h") {
    print("""
    HORIDriver Tool \(UpdateChecker.currentVersion) (SwiftUI edition)

    Usage: HORIDriverTool [options]
      --demo            Start with simulated wheel data (no driver needed)
      --skip-setup      Skip the setup screen
      --tab <name>      Open on a tab: remap, sensitivity, test, logs
      --check-updates   Print the latest release info and exit
      --stage-update    Download and stage the latest release and exit
      --apply-config    Apply the saved settings once and exit
      --background-agent  Run the silent background worker (started at login)
      --help            Show this help
      --version         Show the version
    """)
    exit(0)
} else if arguments.contains("--version") {
    print("HORIDriver Tool \(UpdateChecker.currentVersion) (SwiftUI edition)")
    exit(0)
}
// Refuse unknown --options before a GUI start (the GUI can install the kext
// with an admin prompt).  Single-dash args are left to the system.
let knownOptions: Set<String> = [
    "--background-agent", "--check-updates", "--stage-update", "--apply-config",
    "--demo", "--skip-setup", "--tab",
]
if arguments.dropFirst().contains(where: { $0.hasPrefix("--") && $0 != "--" && !knownOptions.contains($0) }) {
    let bad = arguments.dropFirst().first { $0.hasPrefix("--") && $0 != "--" && !knownOptions.contains($0) } ?? ""
    FileHandle.standardError.write(Data("unknown option: \(bad)\nRun with --help for usage.\n".utf8))
    exit(2)
}

let cliModes = ["--background-agent", "--check-updates", "--stage-update", "--apply-config"]
let activeModes = cliModes.filter { arguments.contains($0) }
if arguments.contains("--demo"), let mode = activeModes.first {
    FileHandle.standardError.write(Data("--demo cannot be combined with \(mode)\n".utf8))
    exit(2)
}
if activeModes.count > 1 {
    FileHandle.standardError.write(Data("choose only one of: \(activeModes.joined(separator: ", "))\n".utf8))
    exit(2)
}

if arguments.contains("--background-agent") {
    BackgroundAgent.run()
} else if arguments.contains("--check-updates") {
    let release = UpdateChecker.fetchLatestRelease()
    let newer = release.map { UpdateChecker.isNewer($0.version, than: UpdateChecker.currentVersion) } ?? false
    let kext = DriverInstall.installedVersion()
    let kextNewer = release.map { r in kext.map { UpdateChecker.isNewer(r.version, than: $0) } ?? false } ?? false
    print("current=\(UpdateChecker.currentVersion) latest=\(release?.version ?? "none") newer=\(newer) asset=\(release?.assetName.map { AppLog.logSafe($0) } ?? "none") kext=\(AppLog.logSafe(kext ?? "none")) kextNewer=\(kextNewer)")
    exit(release == nil ? 1 : 0)
} else if arguments.contains("--stage-update") {
    // Tighten an old log file and write clean log lines while staging.
    AppLog.setup()
    guard let release = UpdateChecker.fetchLatestRelease() else {
        print("could not read release feed")
        exit(1)
    }
    // A kext-only update reuses an app whose version equals the running one.
    let sameApp = UpdateChecker.compareVersions(release.version, UpdateChecker.currentVersion) == 0
    if let error = UpdateChecker.downloadAndStage(release, allowSameAsCurrent: sameApp) {
        print("stage failed: \(AppLog.logSafe(error))")

        exit(1)
    }
    print("staged \(AppLog.logSafe(UpdateChecker.stagedVersion() ?? "?"))")
    exit(0)
} else if arguments.contains("--apply-config") {
    AppLog.setup()
    let client = DriverClient()
    var applied = false
    if client.openAndGetInfo() != nil {
        if let saved = SavedConfigStore.load() {
            if client.setConfig(saved) {
                AppLog.log("Applied saved settings (one-shot): \(saved.summary)", source: "agent")
                applied = true
            } else {
                AppLog.log("One-shot apply failed: \(client.lastError)", source: "agent")
            }
        } else {
            AppLog.log("One-shot apply skipped: no saved settings file", source: "agent")
        }
    } else {
        AppLog.log("One-shot apply skipped: driver not available (\(client.lastError))", source: "agent")
    }
    client.close()
    exit(applied ? 0 : 1)
} else {
    HORIDriverToolApp.main()
}
