import Foundation

// Entry point.  The same binary runs the GUI, the background config/update
// agent and small CLI helpers, depending on the arguments.

let arguments = CommandLine.arguments

if arguments.contains("--background-agent") {
    BackgroundAgent.run()
} else if arguments.contains("--check-updates") {
    let release = UpdateChecker.fetchLatestRelease()
    let newer = release.map { UpdateChecker.isNewer($0.version, than: UpdateChecker.currentVersion) } ?? false
    let kext = DriverInstall.installedVersion()
    let kextNewer = release.map { r in kext.map { UpdateChecker.isNewer(r.version, than: $0) } ?? false } ?? false
    print("current=\(UpdateChecker.currentVersion) latest=\(release?.version ?? "none") newer=\(newer) asset=\(release?.assetName ?? "none") kext=\(kext ?? "none") kextNewer=\(kextNewer)")
    exit(0)
} else if arguments.contains("--stage-update") {
    guard let release = UpdateChecker.fetchLatestRelease() else {
        print("could not read release feed")
        exit(1)
    }
    if let error = UpdateChecker.downloadAndStage(release) {
        print("stage failed: \(error)")
        exit(1)
    }
    print("staged \(UpdateChecker.stagedVersion() ?? "?") at \(UpdateChecker.stagedAppURL.path)")
    exit(0)
} else if arguments.contains("--apply-config") {
    AppLog.setup()
    let client = DriverClient()
    if client.openAndGetInfo() != nil, let saved = SavedConfigStore.load() {
        if client.setConfig(saved) {
            AppLog.log("Applied saved settings (one-shot): \(saved.summary)", source: "agent")
        } else {
            AppLog.log("One-shot apply failed: \(client.lastError)", source: "agent")
        }
    }
    client.close()
    exit(0)
} else {
    HORIDriverToolApp.main()
}
