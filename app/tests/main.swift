import Foundation
import UserNotifications

// Self-tests for the SwiftUI edition logic.  No GUI, no driver and no network.
// Run with: bash app/tests/run_tests.sh
//
// The runner sets HORIDRIVER_SUPPORT_DIR to a throw-away folder, so every file
// these tests write (config, logs, update state, staging) stays in scratch.

let scratchRoot = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory()
// Never touch the real config, log, update state or staging folder: the
// runner must point HORIDRIVER_SUPPORT_DIR at a throw-away folder.
guard let supportDir = ProcessInfo.processInfo.environment["HORIDRIVER_SUPPORT_DIR"], !supportDir.isEmpty else {
    print("refusing to run: HORIDRIVER_SUPPORT_DIR is not set (use app/tests/run_tests.sh)")
    exit(2)
}

var checksPassed = 0
var checksFailed = 0
var testFailures = 0

func expect(_ condition: Bool, _ what: String, line: Int = #line) {
    if condition {
        checksPassed += 1
    } else {
        checksFailed += 1
        print("  FAIL line \(line): \(what)")
    }
}

func test(_ name: String, _ body: () -> Void) {
    let before = checksFailed
    body()
    if checksFailed != before {
        testFailures += 1
        print("FAIL \(name)")
    } else {
        print("ok   \(name)")
    }
}

func scratchDir(_ name: String) -> URL {
    let dir = URL(fileURLWithPath: scratchRoot, isDirectory: true).appendingPathComponent(name, isDirectory: true)
    try? FileManager.default.removeItem(at: dir)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@discardableResult
func writeFile(_ url: URL, _ text: String) -> Bool {
    do {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return true
    } catch {
        return false
    }
}

func runShell(_ path: String, _ args: [String], cwd: URL? = nil) -> (status: Int32, stdout: String, stderr: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    if let cwd = cwd { p.currentDirectoryURL = cwd }
    let out = Pipe()
    let err = Pipe()
    p.standardOutput = out
    p.standardError = err
    do {
        try p.run()
    } catch {
        return (-1, "", "\(error)")
    }
    let outData = out.fileHandleForReading.readDataToEndOfFile()
    let errData = err.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: outData, as: UTF8.self), String(decoding: errData, as: UTF8.self))
}

func put(_ text: String, into data: inout Data, at offset: Int) {
    for (i, byte) in Array(text.utf8).enumerated() where offset + i < data.count {
        data[offset + i] = byte
    }
}

func plistXML(version: String, edition: String?) -> String {
    let extra = edition.map { "<key>HORIEdition</key><string>\($0)</string>" } ?? ""
    return """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
    <key>CFBundleShortVersionString</key><string>\(version)</string>
    <key>CFBundleVersion</key><string>\(version)</string>
    \(extra)
    </dict>
    </plist>
    """
}

/// Build a minimal app bundle that looks like a release package.
func makeTestApp(in dir: URL, version: String, kextVersion: String? = nil, edition: String? = "swiftui") -> URL {
    let app = dir.appendingPathComponent("HORIDriver Tool.app", isDirectory: true)
    let contents = app.appendingPathComponent("Contents", isDirectory: true)
    let macos = contents.appendingPathComponent("MacOS", isDirectory: true)
    let kextContents = contents.appendingPathComponent("Resources/HORIGIPWheel.kext/Contents", isDirectory: true)
    try? FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(at: kextContents, withIntermediateDirectories: true)
    writeFile(macos.appendingPathComponent("HORIDriverTool"), "test binary")
    writeFile(contents.appendingPathComponent("Info.plist"), plistXML(version: version, edition: edition))
    writeFile(kextContents.appendingPathComponent("Info.plist"), plistXML(version: kextVersion ?? version, edition: nil))
    return app
}

/// Zip a test app given as a fake release asset.
func makeReleaseZip(_ name: String, appVersion: String, kextVersion: String? = nil, edition: String? = "swiftui", extraEntries: [String] = []) -> URL {
    let dir = scratchDir(name)
    _ = makeTestApp(in: dir, version: appVersion, kextVersion: kextVersion, edition: edition)
    for entry in extraEntries {
        writeFile(dir.appendingPathComponent(entry), "stray")
    }
    let zip = dir.appendingPathComponent("release.zip")
    let entries = ["HORIDriver Tool.app"] + extraEntries
    _ = runShell("/usr/bin/zip", ["-r", "-q", "-y", zip.path] + entries, cwd: dir)
    return zip
}

func release(_ version: String, asset: URL?, assetName: String? = "watch") -> ReleaseInfo {
    ReleaseInfo(version: version, tag: "v\(version)", name: version, notes: "", assetURL: asset, assetName: assetName, htmlURL: nil)
}

// MARK: - Models

test("control table matches HORIProtocol order") {
    expect(Control.allCases.count == 17, "17 logical controls")
    expect(Control.a.rawValue == 0 && Control.guide.rawValue == 14 && Control.brake.rawValue == 15 && Control.gas.rawValue == 16, "raw order")
    expect(Control.a.title == "A" && Control.lb.title == "LB (left bumper)" && Control.guide.title == "Guide (Xbox button)", "titles")
    expect(Control.start.shortTitle == "MENU" && Control.dright.shortTitle == "RIGHT", "short titles")
    expect(Control.brake.isPedal && Control.gas.isPedal && !Control.a.isPedal, "pedal flags")
    expect(Control.a.gipBit == 0x0010 && Control.y.gipBit == 0x0080 && Control.guide.gipBit == 0, "GIP bits")
    expect(Control.a.xboxBit == 0x1000 && Control.guide.xboxBit == 0x0400 && Control.brake.xboxBit == 0, "Xbox bits")
    expect(Control(rawValue: 3)?.id == 3 && Control(rawValue: 99) == nil, "identifiable and bounds")
}

test("config encodes the 44-byte driver blob and decodes back") {
    let d = HORIConfig.default.encode()
    expect(d.count == 44, "encoded size")
    expect(d.u32(0) == 44 && d.u32(4) == 1, "size and version header")
    expect((0..<17).allSatisfy { d[8 + $0] == UInt8($0) }, "identity remap bytes")
    expect(d.i16(28) == 0 && d.i16(30) == -32768 && d.i16(32) == 32767, "default calibration")
    expect(d.u16(34) == 0 && d.u16(36) == 900 && d.u16(38) == 100 && d.u32(40) == 0, "default steering values")
    expect(HORIConfig.decode(d) == HORIConfig.default, "default round trip")

    var custom = HORIConfig.default
    custom.remap[0] = 255
    custom.remap[3] = 15
    custom.steerCenter = 120
    custom.steerLeft = -2000
    custom.steerRight = 2500
    custom.deadzonePct10 = 25
    custom.rangeDeg = 540
    custom.sensitivity = 150
    custom.generation = 9
    let e = custom.encode()
    expect(e[8] == 255 && e[11] == 15, "custom remap bytes")
    expect(e.i16(28) == 120 && e.i16(30) == -2000 && e.i16(32) == 2500, "custom calibration bytes")
    expect(e.u16(34) == 25 && e.u16(36) == 540 && e.u16(38) == 150 && e.u32(40) == 9, "custom steering bytes")
    expect(HORIConfig.decode(e) == custom, "custom round trip")
}

test("config sanitizes values like the driver") {
    var c = HORIConfig.default
    c.remap = [5, 17, 254, 255, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16]
    c.steerCenter = 32000
    c.steerLeft = 32000
    c.steerRight = -32000
    c.deadzonePct10 = 600
    c.rangeDeg = 10
    c.sensitivity = 400
    let s = c.sanitized()
    expect(s.remap[0] == 5 && s.remap[1] == 1 && s.remap[2] == 2 && s.remap[3] == 255, "remap clamps invalid entries to identity and keeps Nothing")
    expect(s.remap.count == 17, "remap stays 17 entries")
    expect(s.steerCenter == 30000, "center clamped to 30000")
    expect(s.steerLeft == 29000 && s.steerRight == 31000, "spans keep a 1000 margin around center")
    expect(s.deadzonePct10 == 500, "deadzone clamped to 50%")
    expect(s.rangeDeg == 90, "range clamped to 90")
    expect(s.sensitivity == 200, "sensitivity clamped to 200")

    var low = HORIConfig.default
    low.steerCenter = -32000
    low.steerLeft = 15000
    low.steerRight = -32000
    low.deadzonePct10 = 0
    low.rangeDeg = 2000
    low.sensitivity = 10
    let l = low.sanitized()
    expect(l.steerCenter == -30000, "negative center clamped")
    expect(l.steerLeft == -31000 && l.steerRight == -29000, "negative spans keep the margin")
    expect(l.rangeDeg == 1080 && l.sensitivity == 50, "range and sensitivity upper/lower clamps")
}

test("config JSON decode fills defaults and clamps") {
    let missing = try? JSONDecoder().decode(HORIConfig.self, from: Data("{}".utf8))
    expect(missing == HORIConfig.default, "empty JSON uses defaults")

    let partial = try? JSONDecoder().decode(HORIConfig.self, from: Data("{\"remap\":[1,2],\"rangeDeg\":5,\"deadzonePct10\":600,\"sensitivity\":500,\"steerCenter\":32000,\"steerLeft\":32000,\"steerRight\":-32000}".utf8))
    expect(partial != nil, "partial JSON decodes")
    expect(partial?.remap == HORIConfig.default.remap, "wrong remap count falls back to identity")
    expect(partial?.rangeDeg == 90 && partial?.deadzonePct10 == 500 && partial?.sensitivity == 200, "JSON values clamp")
    expect(partial?.steerCenter == 30000 && partial?.steerLeft == 29000 && partial?.steerRight == 31000, "JSON calibration clamps")

    let full = """
    {"remap":[5,1,2,3,4,6,7,8,9,10,11,12,13,14,15,16,255],"steerCenter":100,"steerLeft":-1200,"steerRight":1500,"deadzonePct10":25,"rangeDeg":540,"sensitivity":150,"generation":7}
    """
    let cfg = try? JSONDecoder().decode(HORIConfig.self, from: Data(full.utf8))
    expect(cfg?.remap[0] == 5 && cfg?.remap[16] == 255 && cfg?.remap[5] == 6, "remap values kept")
    expect(cfg?.steerCenter == 100 && cfg?.steerLeft == -1200 && cfg?.steerRight == 1500, "calibration values kept")
    expect(cfg?.deadzonePct10 == 25 && cfg?.rangeDeg == 540 && cfg?.sensitivity == 150 && cfg?.generation == 7, "steering values kept")
    expect((try? JSONDecoder().decode(HORIConfig.self, from: Data("{\"rangeDeg\":\"bad\"}".utf8))) == nil, "wrong JSON type is rejected")
    expect((try? JSONDecoder().decode(HORIConfig.self, from: Data("not json".utf8))) == nil, "bad JSON is rejected")
}

test("config decode rejects bad driver blobs") {
    expect(HORIConfig.decode(Data(count: 43)) == nil, "too short")
    expect(HORIConfig.decode(Data(count: 44)) == nil, "zeroed blob has wrong magic")
    var wrongVersion = HORIConfig.default.encode()
    wrongVersion.setU32(4, 2)
    expect(HORIConfig.decode(wrongVersion) == nil, "wrong blob version")
    var wrongSize = HORIConfig.default.encode()
    wrongSize.setU32(0, 43)
    expect(HORIConfig.decode(wrongSize) == nil, "wrong blob size field")
}

test("config helpers and summary") {
    var c = HORIConfig.default
    c.remap[0] = 255
    c.remap[2] = 1
    expect(c.changedRemapCount == 2, "changed remap count")
    expect(!c.isDefault && HORIConfig.default.isDefault, "isDefault")
    expect(c.destination(for: .a) == 255, "destination raw value")
    expect(c.destinationName(for: .a) == "Nothing (disabled)", "Nothing label")
    expect(c.destinationName(for: .x) == "B", "remapped destination label")
    expect(c.destinationName(for: .b) == "B", "identity label")
    expect(c.destination(for: .guide) == 14, "identity destination")
    expect(c.deadzonePercent == 0 && HORIConfig.default.halfRangeDegrees == 450, "steering helpers")
    c.rangeDeg = 540
    c.sensitivity = 150
    c.deadzonePct10 = 25
    c.steerCenter = 10
    c.steerLeft = -100
    c.steerRight = 200
    let s = c.summary
    expect(s.contains("range=540deg") && s.contains("sens=150%") && s.contains("deadzone=2.5%"), "summary steering")
    expect(s.contains("center=10") && s.contains("left=-100") && s.contains("right=200") && s.contains("remaps=2"), "summary calibration and remap count")
}

test("driver info blob decodes with bounds and ABI checks") {
    var info = Data(count: 124)
    info.setU32(0, 0x48445249)
    info.setU32(4, HORIInfo.abiVersion)
    info.setU32(8, 124)
    info.setU32(12, 1)
    info.setU32(16, 0x0F0D)
    info.setU32(20, 0x0152)
    put("HORI Racing Wheel Overdrive", into: &info, at: 24)
    put("1.0.1", into: &info, at: 88)
    info.setU32(112, 5)
    info.setU32(116, 6)
    info.setU32(120, 128)
    let decoded = HORIInfo.decode(info)
    expect(decoded != nil, "info decodes")
    expect(decoded?.isActive == true && decoded?.usbID == "0F0D:0152", "flags and USB ID")
    expect(decoded?.model == "HORI Racing Wheel Overdrive" && decoded?.version == "1.0.1", "model and version strings")
    expect(decoded?.configGeneration == 5 && decoded?.inputPackets == 6 && decoded?.logLength == 128, "counters")
    expect(HORIInfo.decode(Data(count: 123)) == nil, "short info rejected")
    var bad = info
    bad.setU32(4, 2)
    expect(HORIInfo.decode(bad) == nil, "wrong ABI rejected")
    bad = info
    bad.setU32(8, 120)
    expect(HORIInfo.decode(bad) == nil, "wrong struct size rejected")
    bad = info
    bad.setU32(0, 0)
    expect(HORIInfo.decode(bad) == nil, "wrong magic rejected")
}

test("live state blob decodes and computes pressed states and levels") {
    var st = Data(count: 104)
    st.setU32(0, 0x48445354)
    st.setU32(4, 104)
    st.setU32(8, 1)
    st.setU32(12, 50)
    st.setU32(16, 7)
    st.setU32(20, 0x0010)
    st.setU32(24, UInt32(bitPattern: Int32(-1234)))
    st.setU32(40, 1023)
    st.setU32(44, 0)
    st.setU32(48, 1)
    st.setU32(52, 0x1000)
    st.setU32(56, 255)
    st.setU32(60, 0)
    st.setU32(64, UInt32(bitPattern: Int32(1234)))
    st.setU32(80, 42)
    st.setU32(84, 1)
    let s = HORIState.decode(st)
    expect(s != nil, "state decodes")
    expect(s?.active == true && s?.inputAgeMs == 50 && s?.inputPackets == 7, "state header and counters")
    expect(s?.hasRecentInput == true && s?.hasEverHadInput == true, "input freshness")
    expect(s?.gipButtons == 0x0010 && s?.rawSteer == -1234 && s?.outLX == 1234, "raw and output steering")
    expect(s?.configGeneration == 42 && s?.remapActive == true && s?.hidLT == 255 && s?.hidRT == 0, "generation, remap flag, triggers")
    expect(s?.rawPressed(.a) == true && s?.rawPressed(.b) == false && s?.rawPressed(.guide) == true, "raw button states")
    expect(s?.rawPressed(.brake) == true && s?.rawPressed(.gas) == false, "raw pedal states")
    expect(s?.rawLevel(.brake) == 1.0 && s?.rawLevel(.gas) == 0.0 && s?.rawLevel(.a) == 1.0, "raw levels")
    expect(s?.outputPressed(.a) == true && s?.outputPressed(.b) == false, "output button states")
    expect(s?.outputPressed(.brake) == true && s?.outputPressed(.gas) == false, "output pedal states")
    expect(s?.outputLevel(.brake) == 1.0 && s?.outputLevel(.gas) == 0.0, "output levels")
    expect(HORIState.zero.active == false && HORIState.zero.hasRecentInput == false && HORIState.zero.hasEverHadInput == false, "zero state")
    expect(HORIState.decode(Data(count: 103)) == nil, "short state rejected")
    var bad = st
    bad.setU32(4, 100)
    expect(HORIState.decode(bad) == nil, "wrong state size rejected")
    bad = st
    bad.setU32(0, 1)
    expect(HORIState.decode(bad) == nil, "wrong state magic rejected")
}

test("live store copies state, round-trips, and matches HORIState control rules") {
    let store = LiveStore()
    func sample(brake: UInt16, gas: UInt16, lt: UInt8, rt: UInt8, guide: Bool, gip: UInt16, hid: UInt16) -> HORIState {
        HORIState(active: true, inputAgeMs: 50, inputPackets: 7, gipButtons: gip,
                  rawSteer: -1234, rawLY: 1, rawRX: 2, rawRY: 3, rawBrake: brake, rawGas: gas,
                  guidePressed: guide, hidButtons: hid, hidLT: lt, hidRT: rt,
                  outLX: 1234, outLY: 4, outRX: 5, outRY: 6, configGeneration: 42, remapActive: true)
    }
    let cases = [
        sample(brake: 512, gas: 511, lt: 8, rt: 7, guide: true, gip: 0x0010, hid: 0x1000),
        sample(brake: 511, gas: 1023, lt: 7, rt: 255, guide: false, gip: 0xFFFF, hid: 0xFFFF),
        HORIState.zero
    ]
    for s in cases {
        store.apply(s)
        expect(store.state == s, "state round-trips through apply")
        expect(store.hasRecentInput == s.hasRecentInput && store.hasEverHadInput == s.hasEverHadInput, "input flags copy")
        for c in Control.allCases {
            expect(store.rawPressed(c) == s.rawPressed(c), "rawPressed parity for \(c)")
            expect(store.rawLevel(c) == s.rawLevel(c), "rawLevel parity for \(c)")
            expect(store.outputPressed(c) == s.outputPressed(c), "outputPressed parity for \(c)")
            expect(store.outputLevel(c) == s.outputLevel(c), "outputLevel parity for \(c)")
        }
    }
    expect(store.active == false && store.rawSteer == 0 && store.outLX == 0, "zero state clears fields")
    expect(store.rawPressed(.a) == false && store.rawLevel(.brake) == 0 && store.outputLevel(.brake) == 0, "zero state helpers")

    // Exact thresholds used by both editions.
    store.apply(sample(brake: 512, gas: 511, lt: 8, rt: 7, guide: true, gip: 0x0010, hid: 0x1000))
    expect(store.rawPressed(.brake) && !store.rawPressed(.gas), "raw pedal threshold at 512")
    expect(store.rawLevel(.brake) > 0.5 && store.rawLevel(.gas) < 0.5, "raw pedal levels")
    expect(store.outputPressed(.brake) && !store.outputPressed(.gas), "output pedal threshold at 8")
    expect(store.outputLevel(.brake) > 0.03 && store.outputLevel(.gas) > 0 && store.outputLevel(.gas) < 0.03, "output pedal levels")
    expect(store.rawPressed(.guide), "guide state")
}

// MARK: - Versions and release feed

test("version normalize and numeric compare") {
    expect(UpdateChecker.normalize(" v1.0.1 ") == "1.0.1", "normalize strips v and spaces")
    expect(UpdateChecker.normalize("V2.0") == "2.0", "normalize is case-insensitive")
    expect(UpdateChecker.normalize("1.2.3") == "1.2.3", "plain version")
    expect(UpdateChecker.normalize("1.2\n.3") == "1.2.3", "normalize drops control characters")
    expect(UpdateChecker.normalize("v1.2.3\r\n") == "1.2.3", "normalize drops trailing CR/LF")
    expect(UpdateChecker.normalize("1.2\u{2028}.3\u{2029}") == "1.2.3", "normalize drops Unicode line separators")
    expect(UpdateChecker.normalize("\u{FEFF}1.2.3") == "\u{FEFF}1.2.3", "normalize keeps format characters like Rust and the root check")
    expect(UpdateChecker.normalize("\u{200B}1.2.3\u{200B}") == "\u{200B}1.2.3\u{200B}", "normalize keeps zero width space like Rust and the root check")
    expect(UpdateChecker.normalize("v\u{0301}1.0.2") == "\u{0301}1.0.2", "normalize strips v as a scalar, not a grapheme")
    expect(UpdateChecker.normalize("vv1.0.2") == "v1.0.2", "normalize strips only one leading v")
    let ordered = ["0.9.9", "1.0.0", "1.0.1", "1.2", "1.9.0", "1.10.0", "2.0"]
    for i in 0..<(ordered.count - 1) {
        expect(UpdateChecker.compareVersions(ordered[i], ordered[i + 1]) < 0, "\(ordered[i]) < \(ordered[i + 1])")
        expect(UpdateChecker.compareVersions(ordered[i + 1], ordered[i]) > 0, "\(ordered[i + 1]) > \(ordered[i])")
        expect(UpdateChecker.isNewer(ordered[i + 1], than: ordered[i]), "isNewer \(ordered[i + 1])")
        expect(!UpdateChecker.isNewer(ordered[i], than: ordered[i + 1]), "not newer \(ordered[i])")
    }
    expect(UpdateChecker.compareVersions("1.0.1", "v1.0.1") == 0, "v prefix ignored in compare")
    expect(UpdateChecker.compareVersions("1.2", "1.2.0") == 0, "missing parts are zero")
    expect(UpdateChecker.compareVersions("1.2.0.1", "1.2") > 0, "extra part matters")
}

test("prerelease and build metadata ordering") {
    expect(UpdateChecker.compareVersions("1.2.3-rc1", "1.2.3") < 0, "prerelease sorts before release")
    expect(UpdateChecker.compareVersions("1.2.3rc1", "1.2.3-rc1") == 0, "prerelease spellings equal")
    expect(UpdateChecker.compareVersions("1.2.3+build5", "1.2.3") == 0, "build metadata ignored")
    expect(UpdateChecker.compareVersions("1.2.4-rc1", "1.2.3") > 0, "higher prerelease number still wins")
    expect(UpdateChecker.compareVersions("999999999999999999999", "2.0") > 0, "huge numbers clamp instead of overflow")
    expect(UpdateChecker.compareVersions("999999999999999999999", "999999999999999999998") == 0, "both clamp to Int.max")
}

test("release feed picks the SwiftUI zip and ignores the Rust and kext zips") {
    let json: [String: Any] = [
        "tag_name": "v1.10.0",
        "name": "Release 1.10.0",
        "body": "Notes",
        "html_url": "https://github.com/NDKSMN/HORIGIPWeelMacDriver/releases/tag/v1.10.0",
        "assets": [
            ["name": "HORIDriverTool_Rust.zip", "browser_download_url": "https://example.com/HORIDriverTool_Rust.zip"],
            ["name": "HORIGIPWheel-1.10.0.kext.zip", "browser_download_url": "https://example.com/kext.zip"],
            ["name": "HORIDriverTool_Rust.dmg", "browser_download_url": "https://example.com/rust.dmg"],
            ["name": "HORIDriverTool-1.10.0.zip", "browser_download_url": "https://example.com/HORIDriverTool-1.10.0.zip"],
        ],
    ]
    let data = try? JSONSerialization.data(withJSONObject: json)
    let r = data.flatMap { UpdateChecker.parseRelease($0) }
    expect(r != nil, "release parses")
    expect(r?.version == "1.10.0" && r?.tag == "v1.10.0" && r?.name == "Release 1.10.0" && r?.notes == "Notes", "tag, version, name and notes")
    expect(r?.assetName == "HORIDriverTool-1.10.0.zip", "SwiftUI zip chosen")
    expect(r?.assetURL?.absoluteString == "https://example.com/HORIDriverTool-1.10.0.zip", "asset URL")
    expect(r?.htmlURL?.absoluteString.hasSuffix("/v1.10.0") == true, "html URL")

    let upper: [String: Any] = [
        "tag_name": "1.10.0",
        "assets": [["name": "HORIDRIVERTOOL-1.10.0.ZIP", "browser_download_url": "https://example.com/u.zip"]],
    ]
    let u = (try? JSONSerialization.data(withJSONObject: upper)).flatMap { UpdateChecker.parseRelease($0) }
    expect(u?.assetName == "HORIDRIVERTOOL-1.10.0.ZIP" && u?.assetURL?.absoluteString == "https://example.com/u.zip", "upper-case zip name accepted")
    expect(u?.version == "1.10.0" && u?.assetName != nil, "tag without v works")
}

test("release feed fallback and rejects bad input") {
    let onlyRust: [String: Any] = [
        "tag_name": "v1.0.2",
        "assets": [
            ["name": "HORIDriverTool_Rust.zip", "browser_download_url": "https://example.com/r.zip"],
            ["name": "HORIGIPWheel-1.0.2.kext.zip", "browser_download_url": "https://example.com/k.zip"],
            ["name": "HORIDriverTool_Rust.dmg", "browser_download_url": "https://example.com/r.dmg"],
        ],
    ]
    let r = (try? JSONSerialization.data(withJSONObject: onlyRust)).flatMap { UpdateChecker.parseRelease($0) }
    expect(r != nil && r?.assetURL == nil && r?.assetName == nil, "no SwiftUI zip means no asset")

    let fallback: [String: Any] = [
        "tag_name": "v1.0.2",
        "assets": [["name": "HORIDriverTool.zip", "browser_download_url": "https://example.com/f.zip"]],
    ]
    let f = (try? JSONSerialization.data(withJSONObject: fallback)).flatMap { UpdateChecker.parseRelease($0) }
    expect(f?.assetName == "HORIDriverTool.zip", "fallback accepts a plain tool zip")

    let noTag: [String: Any] = ["assets": []]
    expect((try? JSONSerialization.data(withJSONObject: noTag)).flatMap { UpdateChecker.parseRelease($0) } == nil, "missing tag rejected")
    expect(UpdateChecker.parseRelease(Data("not json".utf8)) == nil, "bad JSON rejected")
    let emptyTag: [String: Any] = ["tag_name": "v", "assets": []]
    expect((try? JSONSerialization.data(withJSONObject: emptyTag)).flatMap { UpdateChecker.parseRelease($0) } == nil, "empty tag rejected")
    let trimmed: [String: Any] = ["tag_name": "  V1.2.3  ", "assets": []]
    let t = (try? JSONSerialization.data(withJSONObject: trimmed)).flatMap { UpdateChecker.parseRelease($0) }
    expect(t?.version == "1.2.3", "tag is trimmed and normalized")
    let noAssets: [String: Any] = ["tag_name": "v1.0.2"]
    let n = (try? JSONSerialization.data(withJSONObject: noAssets)).flatMap { UpdateChecker.parseRelease($0) }
    expect(n?.assetURL == nil, "release without assets has no URL")
}

test("default update feed is HTTPS GitHub only") {
    expect(UpdateConfig.releasesURL.scheme == "https", "feed scheme is https")
    expect(UpdateConfig.releasesURL.host == "api.github.com", "feed host is api.github.com")
    expect(UpdateConfig.releasesURL.path == "/repos/NDKSMN/HORIGIPWeelMacDriver/releases/latest", "feed path")
    expect(UpdateConfig.isConfigured, "update config is enabled")
}

test("release feed strips a BOM and prefers the exact SwiftUI asset name") {
    let json: [String: Any] = [
        "tag_name": "v1.0.2",
        "assets": [
            ["name": "HORIDriverTool-1.0.2-rc.zip", "browser_download_url": "https://example.com/decoy.zip"],
            ["name": "HORIDriverTool_Rust.zip", "browser_download_url": "https://example.com/rust.zip"],
            ["name": "HORIDriverTool-1.0.2.zip", "browser_download_url": "https://example.com/real.zip"],
        ],
    ]
    var withBOM = Data([0xEF, 0xBB, 0xBF])
    withBOM.append((try? JSONSerialization.data(withJSONObject: json)) ?? Data())
    let r = UpdateChecker.parseRelease(withBOM)
    expect(r != nil, "feed with a UTF-8 BOM parses")
    expect(r?.version == "1.0.2", "BOM feed version")
    expect(r?.assetName == "HORIDriverTool-1.0.2.zip", "exact release zip wins over a look-alike listed first")
    expect(r?.assetURL?.absoluteString == "https://example.com/real.zip", "exact asset URL")

    let rc: [String: Any] = [
        "tag_name": "v1.0.2-RC1",
        "assets": [
            ["name": "HORIDriverTool-1.0.2-rc1-extra.zip", "browser_download_url": "https://example.com/decoy2.zip"],
            ["name": "HORIDriverTool-1.0.2-rc1.zip", "browser_download_url": "https://example.com/real2.zip"],
        ],
    ]
    let rcRelease = (try? JSONSerialization.data(withJSONObject: rc)).flatMap { UpdateChecker.parseRelease($0) }
    expect(rcRelease?.assetName == "HORIDriverTool-1.0.2-rc1.zip", "uppercase prerelease tag still finds the exact asset")
}

// MARK: - Digest and install script

test("shell digest matches the embedded digest function") {
    let dir = scratchDir("digest")
    writeFile(dir.appendingPathComponent("a/one.txt"), "one")
    writeFile(dir.appendingPathComponent("a/b/two.txt"), "two")
    writeFile(dir.appendingPathComponent("sp ace.txt"), "space")
    let digest = UpdateChecker.treeDigest(dir.path)
    expect(digest?.count == 64 && digest?.allSatisfy { $0.isHexDigit } == true, "digest is 64 hex characters")
    let out = runShell("/bin/bash", ["-c", UpdateChecker.treeDigestFunction + "\ndigest_tree \"$1\"", "bash", dir.path])
    expect(out.status == 0, "digest function exits 0")
    expect(out.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == digest, "function prints the same digest as treeDigest")
    expect(UpdateChecker.treeDigest(dir.appendingPathComponent("missing").path) == nil, "missing tree has no digest")
}

test("digest changes when content, names or files change") {
    let dir = scratchDir("digest-changes")
    writeFile(dir.appendingPathComponent("a/one.txt"), "one")
    writeFile(dir.appendingPathComponent("a/b/two.txt"), "two")
    let first = UpdateChecker.treeDigest(dir.path)
    expect(UpdateChecker.treeDigest(dir.path) == first, "same tree gives same digest")
    writeFile(dir.appendingPathComponent("a/one.txt"), "ONE")
    let changed = UpdateChecker.treeDigest(dir.path)
    expect(changed != nil && changed != first, "content change changes the digest")
    writeFile(dir.appendingPathComponent("a/one.txt"), "one")
    expect(UpdateChecker.treeDigest(dir.path) == first, "restoring content restores the digest")
    writeFile(dir.appendingPathComponent("a/b/three.txt"), "x")
    expect(UpdateChecker.treeDigest(dir.path) != first, "extra file changes the digest")
    try? FileManager.default.removeItem(at: dir.appendingPathComponent("a/b/three.txt"))
    try? FileManager.default.moveItem(at: dir.appendingPathComponent("a/one.txt"), to: dir.appendingPathComponent("a/renamed.txt"))
    expect(UpdateChecker.treeDigest(dir.path) != first, "rename changes the digest")
}

test("install script embeds the stored digest, checks it first and is valid shell") {
    UpdateChecker.clearStaging()
    try? FileManager.default.createDirectory(at: UpdateChecker.stagingDir, withIntermediateDirectories: true)
    let digest = String(repeating: "ab", count: 32)
    writeFile(UpdateChecker.stagedDigestURL, digest)
    let script = UpdateChecker.makeInstallScript()
    expect(script.contains(digest), "script embeds the recorded digest")
    expect(script.contains("exit 29"), "script aborts with 29 on mismatch")
    expect(script.contains("perl -CSD -0777 -pe 's/[\\p{Cc}\\x{2028}\\x{2029}]+//g;"), "root check normalizes characters like the user-side check")
    expect(!script.contains("GOT_VER#v") && !script.contains("KEXT_VERSION#v"), "root check strips only one leading v like staging")
    expect(script.contains(UpdateChecker.treeDigestFunction), "digest function embedded")
    let snapshotRange = script.range(of: "/bin/cp -R \"$NEWAPP\" \"$SNAP\"")
    let checkRange = script.range(of: "digest_tree \"$SNAP\"")
    let stopRange = script.range(of: "pgrep -x HORIDriverTool")
    let copyRange = script.range(of: "/usr/bin/ditto \"$SNAP\" \"$NEWAPP2\"")
    let renameRange = script.range(of: "rename($ARGV[0], $ARGV[1])")
    expect(snapshotRange != nil && checkRange != nil && stopRange != nil && copyRange != nil && renameRange != nil, "script has snapshot, check, stop, prepare and rename steps")
    if let n = snapshotRange, let c = checkRange, let s = stopRange, let d = copyRange, let r = renameRange {
        expect(n.lowerBound < c.lowerBound && c.lowerBound < s.lowerBound && c.lowerBound < d.lowerBound && d.lowerBound < r.lowerBound, "digest check runs on the root snapshot before stop and rename")
    }
    expect(!script.contains("/usr/bin/ditto \"$SNAP\" \"$APP\""), "the snapshot is not copied over a possibly raced destination")
    expect(script.contains("exit 30") && script.contains("mktemp -d") && script.contains("! -type f ! -type d"), "script snapshots the bundle and rejects links")
    expect(script.contains("install-ok") && script.contains("KEXT=\"$SNAP/Contents/Resources/HORIGIPWheel.kext\""), "script installs app + kext from the snapshot and reports install-ok")
    expect(script.contains("NEWAPP='" + UpdateChecker.stagedAppURL.path + "'"), "staged path is shell-quoted")
    let scriptURL = URL(fileURLWithPath: scratchRoot).appendingPathComponent("install-script.sh")
    writeFile(scriptURL, script)
    expect(runShell("/bin/bash", ["-n", scriptURL.path]).status == 0, "generated script passes bash -n")

    try? FileManager.default.removeItem(at: UpdateChecker.stagedDigestURL)
    let noDigest = UpdateChecker.makeInstallScript()
    expect(noDigest.contains("[ -z \"\" ]"), "script without a digest carries an empty value and hits the guard")
    writeFile(scriptURL, noDigest)
    expect(runShell("/bin/bash", ["-n", scriptURL.path]).status == 0, "no-digest script is still valid shell")
    UpdateChecker.clearStaging()
}

test("private script writer is exclusive and owner-only") {
    let dir = scratchDir("private-script")
    let path = dir.appendingPathComponent("install.sh").path
    do {
        try UpdateChecker.writePrivateScript("#!/bin/bash\necho ok\n", to: path)
        expect(true, "new private script is written")
    } catch {
        expect(false, "writePrivateScript threw: \(error)")
    }
    let attrs = try? FileManager.default.attributesOfItem(atPath: path)
    let perms = (attrs?[.posixPermissions] as? NSNumber)?.intValue ?? 0
    expect(perms == 0o700, "script permissions are 0700")
    expect((try? String(contentsOfFile: path, encoding: .utf8)) == "#!/bin/bash\necho ok\n", "script content written")
    var threw = false
    do { try UpdateChecker.writePrivateScript("evil", to: path) } catch { threw = true }
    expect(threw, "existing file is never overwritten")
    expect((try? String(contentsOfFile: path, encoding: .utf8)) == "#!/bin/bash\necho ok\n", "existing content unchanged")
    let linkPath = dir.appendingPathComponent("link.sh").path
    let targetURL = dir.appendingPathComponent("target.txt")
    writeFile(targetURL, "keep")
    try? FileManager.default.createSymbolicLink(atPath: linkPath, withDestinationPath: targetURL.path)
    var linkThrew = false
    do { try UpdateChecker.writePrivateScript("evil", to: linkPath) } catch { linkThrew = true }
    expect(linkThrew, "symlink at the script path is refused")
    expect((try? String(contentsOfFile: targetURL.path, encoding: .utf8)) == "keep", "symlink target untouched")
}

test("update notification has one visible Reboot Now button and closing means later") {
    expect(UpdateNotifier.categoryID == "HORIDRIVER_UPDATE_RESTART", "category id matches Rust")
    expect(UpdateNotifier.restartActionID == "HORIDRIVER_RESTART_NOW", "restart action id")
    expect(UpdateNotifier.doItLaterActionID == "HORIDRIVER_DO_IT_LATER", "legacy later action id")
    expect(UpdateNotifier.restartTitle == "Reboot Now", "button title")
    let categories = UpdateNotifier.makeCategory()
    expect(categories.actions.map(\.title) == ["Reboot Now"], "category has one visible action button")
    expect(UpdateNotifier.restartChoice(for: UpdateNotifier.restartActionID) == .restartNow, "Reboot Now action")
    expect(UpdateNotifier.restartChoice(for: UpdateNotifier.doItLaterActionID) == .doItLater, "legacy Do it later action still maps safely")
    expect(UpdateNotifier.restartChoice(for: UNNotificationDefaultActionIdentifier) == .opened, "opening the notification never restarts")
    expect(UpdateNotifier.restartChoice(for: UNNotificationDismissActionIdentifier) == .dismissed, "closing the notification never restarts")
    expect(UpdateNotifier.restartChoice(for: "something-else") == .unknown, "an unknown action never restarts")
    expect(UpdateNotifier.title == "Update installed", "notification title")
    expect(UpdateNotifier.body(version: "1.2.3") == "HORIDriver Tool 1.2.3 is installed. Reboot now, or close this notice to do it later.", "notification body")
}

test("shell and AppleScript quoting round-trip") {
    expect(UpdateChecker.shellQuote("plain") == "'plain'", "plain quote")
    expect(UpdateChecker.shellQuote("a'b") == "'a'\\''b'", "single quote escaped")
    let tricky = "a'b c $(touch nope) `id` \"q\" \\n"
    let out = runShell("/bin/bash", ["-c", "printf '%s' " + UpdateChecker.shellQuote(tricky), "bash"], cwd: URL(fileURLWithPath: scratchRoot))
    expect(out.status == 0 && out.stdout == tricky, "quoted value survives bash unchanged")
    expect(!FileManager.default.fileExists(atPath: URL(fileURLWithPath: scratchRoot).appendingPathComponent("nope").path), "no command substitution ran")
    expect(UpdateChecker.appleScriptLiteral("a\"b\\c") == "\"a\\\"b\\\\c\"", "AppleScript literal escape")
    let lit = UpdateChecker.appleScriptLiteral("x\"; do shell script \"evil")
    expect(lit.hasPrefix("\"") && lit.hasSuffix("\"") && lit.contains("\\\""), "AppleScript literal wraps and escapes quotes")
}

// MARK: - Staging

test("staged digest and version need valid files and the staged app") {
    UpdateChecker.clearStaging()
    try? FileManager.default.createDirectory(at: UpdateChecker.stagingDir, withIntermediateDirectories: true)
    expect(UpdateChecker.stagedDigest() == nil, "missing digest file means nil")
    writeFile(UpdateChecker.stagedDigestURL, "abc")
    expect(UpdateChecker.stagedDigest() == nil, "short digest rejected")
    writeFile(UpdateChecker.stagedDigestURL, String(repeating: "a", count: 63))
    expect(UpdateChecker.stagedDigest() == nil, "63-character digest rejected")
    writeFile(UpdateChecker.stagedDigestURL, String(repeating: "z", count: 64))
    expect(UpdateChecker.stagedDigest() == nil, "non-hex digest rejected")
    let digest = String(repeating: "aB", count: 32)
    writeFile(UpdateChecker.stagedDigestURL, " \n" + digest + "\n")
    expect(UpdateChecker.stagedDigest() == digest, "valid digest is trimmed and returned")
    expect(UpdateChecker.stagedVersion() == nil, "no app folder means no staged version")
    try? FileManager.default.createDirectory(at: UpdateChecker.stagedAppURL, withIntermediateDirectories: true)
    expect(UpdateChecker.stagedVersion() == nil, "no version file means no staged version")
    writeFile(UpdateChecker.stagedVersionURL, "  \n")
    expect(UpdateChecker.stagedVersion() == nil, "empty version file means no staged version")
    writeFile(UpdateChecker.stagedVersionURL, " 1.0.2 \n")
    expect(UpdateChecker.stagedVersion() == "1.0.2", "version is trimmed")
    try? FileManager.default.removeItem(at: UpdateChecker.stagedDigestURL)
    expect(UpdateChecker.stagedVersion() == nil, "staged update without its digest is not valid")
    UpdateChecker.clearStaging()
}

test("clearStaging removes a folder or a plain file") {
    UpdateChecker.clearStaging()
    try? FileManager.default.createDirectory(at: UpdateChecker.stagingDir.appendingPathComponent("inner"), withIntermediateDirectories: true)
    writeFile(UpdateChecker.stagingDir.appendingPathComponent("inner/file.txt"), "x")
    UpdateChecker.clearStaging()
    expect(!FileManager.default.fileExists(atPath: UpdateChecker.stagingDir.path), "folder removed")
    writeFile(UpdateChecker.stagingDir, "not a folder")
    expect(FileManager.default.fileExists(atPath: UpdateChecker.stagingDir.path), "plain file placed at staging path")
    UpdateChecker.clearStaging()
    expect(!FileManager.default.fileExists(atPath: UpdateChecker.stagingDir.path), "plain file removed")
}

test("staging accepts a valid SwiftUI zip and records digest + version") {
    UpdateChecker.clearStaging()
    let zip = makeReleaseZip("stage-valid", appVersion: "1.0.2")
    let err = UpdateChecker.downloadAndStage(release("1.0.2", asset: zip, assetName: "HORIDriverTool-1.0.2.zip"))
    expect(err == nil, "stage error: \(err ?? "none")")
    expect(FileManager.default.fileExists(atPath: UpdateChecker.stagedAppURL.path), "staged app exists")
    expect(FileManager.default.fileExists(atPath: UpdateChecker.stagedAppURL.appendingPathComponent("Contents/Resources/HORIGIPWheel.kext/Contents/Info.plist").path), "bundled kext is in the staged app")
    expect(UpdateChecker.stagedVersion() == "1.0.2", "staged version recorded")
    expect(UpdateChecker.stagedDigest() == UpdateChecker.treeDigest(UpdateChecker.stagedAppURL.path), "stored digest equals the staged tree digest")
    expect(UpdateChecker.stagedDigest()?.count == 64, "stored digest is 64 hex characters")
    expect(!FileManager.default.fileExists(atPath: UpdateChecker.stagedZipURL.path), "zip copy removed after unpacking")
    UpdateChecker.clearStaging()
    expect(!FileManager.default.fileExists(atPath: UpdateChecker.stagingDir.path), "staging cleared")
}

test("staging rejects downgrades and wrong editions") {
    UpdateChecker.clearStaging()
    let current = UpdateChecker.currentVersion

    let sameZip = makeReleaseZip("stage-same", appVersion: current)
    let sameErr = UpdateChecker.downloadAndStage(release(current, asset: sameZip), allowSameAsCurrent: false)
    expect(sameErr != nil && sameErr?.contains("not newer") == true, "same version rejected unless kext-only")
    expect(!FileManager.default.fileExists(atPath: UpdateChecker.stagingDir.path), "failed same-version staging leaves nothing")
    let kextOnlyErr = UpdateChecker.downloadAndStage(release(current, asset: sameZip), allowSameAsCurrent: true)
    expect(kextOnlyErr == nil && UpdateChecker.stagedVersion() == current, "kext-only update may reuse the same app version")

    let oldZip = makeReleaseZip("stage-old", appVersion: "0.9.0")
    let oldErr = UpdateChecker.downloadAndStage(release("0.9.0", asset: oldZip), allowSameAsCurrent: true)
    expect(oldErr != nil && oldErr?.contains("not newer") == true, "older release is rejected even for kext-only")
    expect(!FileManager.default.fileExists(atPath: UpdateChecker.stagingDir.path), "downgrade leaves no staging")

    let rustZip = makeReleaseZip("stage-rust", appVersion: "1.0.2", edition: "rust")
    let rustErr = UpdateChecker.downloadAndStage(release("1.0.2", asset: rustZip))
    expect(rustErr != nil && rustErr?.contains("rust edition") == true, "Rust-edition zip is rejected by the SwiftUI app")
    expect(!FileManager.default.fileExists(atPath: UpdateChecker.stagingDir.path), "wrong edition leaves no staging")

    let mismatchZip = makeReleaseZip("stage-mismatch", appVersion: "1.0.1")
    let mismatchErr = UpdateChecker.downloadAndStage(release("1.0.2", asset: mismatchZip))
    expect(mismatchErr != nil && mismatchErr?.contains("does not match release") == true, "asset version must match the release")
    expect(!FileManager.default.fileExists(atPath: UpdateChecker.stagingDir.path), "version mismatch leaves no staging")

    let kextMismatchZip = makeReleaseZip("stage-kext-mismatch", appVersion: "1.0.2", kextVersion: "1.0.1")
    let kextErr = UpdateChecker.downloadAndStage(release("1.0.2", asset: kextMismatchZip))
    expect(kextErr != nil && kextErr?.contains("bundled kext version") == true, "bundled kext must match the release")
    UpdateChecker.clearStaging()
}

test("staging rejects symlinks, stray files, non-HTTPS URLs and missing assets") {
    UpdateChecker.clearStaging()
    let linkDir = scratchDir("stage-link")
    let app = makeTestApp(in: linkDir, version: "1.0.2")
    try? FileManager.default.createSymbolicLink(atPath: app.appendingPathComponent("Contents/MacOS/link").path, withDestinationPath: "/etc/hosts")
    let linkZip = linkDir.appendingPathComponent("release.zip")
    _ = runShell("/usr/bin/zip", ["-r", "-q", "-y", linkZip.path, "HORIDriver Tool.app"], cwd: linkDir)
    let linkErr = UpdateChecker.downloadAndStage(release("1.0.2", asset: linkZip))
    expect(linkErr != nil && linkErr?.contains("links") == true, "zip with a symlink is rejected")
    expect(!FileManager.default.fileExists(atPath: UpdateChecker.stagingDir.path), "symlink zip leaves no staging")

    let strayZip = makeReleaseZip("stage-stray", appVersion: "1.0.2", extraEntries: ["stray.txt"])
    let strayErr = UpdateChecker.downloadAndStage(release("1.0.2", asset: strayZip))
    expect(strayErr != nil && strayErr?.contains("unexpected files") == true, "zip with a stray top-level file is rejected")
    expect(!FileManager.default.fileExists(atPath: UpdateChecker.stagingDir.path), "stray zip leaves no staging")

    let httpURL = URL(string: "http://example.com/HORIDriverTool-1.0.2.zip")!
    let httpErr = UpdateChecker.downloadAndStage(release("1.0.2", asset: httpURL))
    expect(httpErr != nil && httpErr?.contains("not HTTPS") == true, "http asset URL is rejected without a request")
    expect(!FileManager.default.fileExists(atPath: UpdateChecker.stagingDir.path), "rejected URL leaves no staging")

    let noAssetErr = UpdateChecker.downloadAndStage(release("1.0.2", asset: nil))
    expect(noAssetErr != nil && noAssetErr?.contains("no .zip asset") == true, "release without a zip asset is rejected")
    expect(!FileManager.default.fileExists(atPath: UpdateChecker.stagingDir.path), "missing asset leaves no staging")
}

// MARK: - Local stores

test("saved config store round-trips and tracks its signature") {
    let support = URL(fileURLWithPath: supportDir, isDirectory: true)
    expect(SavedConfigStore.directoryURL.path == support.path, "store lives in the support dir override")
    try? FileManager.default.removeItem(at: SavedConfigStore.fileURL)
    expect(SavedConfigStore.load() == nil, "no config file means nil")
    var cfg = HORIConfig.default
    expect(SavedConfigStore.save(cfg), "save succeeds")
    expect(SavedConfigStore.load() == cfg, "load returns what was saved")
    let first = SavedConfigStore.loadWithSignature()
    expect(first != nil && first?.config == cfg, "loadWithSignature returns config")
    cfg.rangeDeg = 540
    cfg.remap[0] = 255
    expect(SavedConfigStore.save(cfg), "second save succeeds")
    expect(SavedConfigStore.load() == cfg, "updated config loads")
    let second = SavedConfigStore.loadWithSignature()
    expect(second != nil && second?.signature != first?.signature, "signature changes when content changes")
    expect(SavedConfigStore.load()?.rangeDeg == 540, "changed field survives JSON round trip")

    writeFile(SavedConfigStore.fileURL, "not json")
    expect(SavedConfigStore.load() == nil, "invalid config JSON is not loaded")
    expect(SavedConfigStore.loadWithSignature() == nil, "invalid JSON gives no signature")
    expect(SavedConfigStore.fileStamp() != nil, "file stamp exists for invalid file")
    expect(SavedConfigStore.save(HORIConfig.default), "save recovers the file")
    try? FileManager.default.removeItem(at: SavedConfigStore.fileURL)
    expect(SavedConfigStore.fileStamp() == nil, "file stamp is nil when missing")
}

test("app log writes to the support dir and reads bounded tails") {
    AppLog.quiet = false
    try? FileManager.default.removeItem(at: AppLog.fileURL)
    AppLog.setup()
    expect(AppLog.fileURL.path.hasPrefix(URL(fileURLWithPath: supportDir).path), "log stays inside the override dir")
    AppLog.log("swift test line one", source: "test")
    AppLog.log("swift test line two", source: "agent")
    let tail = AppLog.readTail(maxBytes: 100_000)
    expect(tail.contains("swift test line one") && tail.contains("swift test line two"), "log lines are written")
    expect(tail.contains("[test]") && tail.contains("[agent]"), "source tag is written")
    let logAttrs = try? FileManager.default.attributesOfItem(atPath: AppLog.fileURL.path)
    let logPerms = (logAttrs?[.posixPermissions] as? NSNumber)?.intValue ?? 0
    expect(logPerms == 0o600, "app log is readable by the user only (0600)")
    expect(AppLog.readTail(maxBytes: 12).count == 12, "small tail is bounded")
    expect(AppLog.readTail(maxBytes: 0) == "", "zero tail is empty")
    expect(AppLog.readTail(maxBytes: -5) == "", "negative tail is empty")

    let home = FileManager.default.homeDirectoryForCurrentUser.path
    AppLog.log("first line\nsecond line\u{2028}third " + home + "/secret", source: "test")
    let safeTail = AppLog.readTail(maxBytes: 100_000)
    expect(!safeTail.contains("first line\nsecond line"), "newlines in log text are flattened")
    expect(!safeTail.contains(home + "/secret"), "home path is removed from log text")
    expect(safeTail.contains("~/secret"), "home path becomes ~ in log text")
}

test("update state round-trips with the same keys as Rust") {
    let state = UpdateState(
        lastCheck: Date(timeIntervalSince1970: 1_700_000_000),
        stagedVersion: "1.0.2",
        installedVersion: nil,
        lastAttemptVersion: "1.0.2",
        lastAttemptAt: Date(timeIntervalSince1970: 1_700_000_100)
    )
    UpdateChecker.saveState(state)
    let loaded = UpdateChecker.loadState()
    expect(loaded.lastCheck == state.lastCheck, "lastCheck round trip")
    expect(loaded.stagedVersion == "1.0.2" && loaded.installedVersion == nil, "staged and installed versions")
    expect(loaded.lastAttemptVersion == "1.0.2" && loaded.lastAttemptAt == state.lastAttemptAt, "last attempt round trip")

    let data = (try? Data(contentsOf: UpdateChecker.stateURL)) ?? Data()
    let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    expect(Set(obj?.keys.map { $0 } ?? []) == ["lastCheck", "stagedVersion", "lastAttemptVersion", "lastAttemptAt"], "state keys match Rust camelCase names")
    let dateText = obj?["lastCheck"] as? String ?? ""
    expect(dateText.contains("T") && dateText.hasSuffix("Z"), "dates are ISO-8601 UTC strings")

    // A state file written by the Rust edition must load in Swift.
    writeFile(UpdateChecker.stateURL, "{\"lastCheck\":\"2023-11-14T22:13:20Z\",\"stagedVersion\":\"1.0.2\",\"installedVersion\":\"1.0.1\"}")
    let rustState = UpdateChecker.loadState()
    expect(rustState.lastCheck == Date(timeIntervalSince1970: 1_700_000_000), "Rust ISO date decodes")
    expect(rustState.stagedVersion == "1.0.2" && rustState.installedVersion == "1.0.1", "Rust state values decode")
    expect(rustState.lastAttemptVersion == nil, "missing optional keys are nil")

    writeFile(UpdateChecker.stateURL, "{broken")
    let broken = UpdateChecker.loadState()
    expect(broken.stagedVersion == nil && broken.lastCheck == nil, "broken state file falls back to defaults")
    try? FileManager.default.removeItem(at: UpdateChecker.stateURL)
}

test("kext and updater version compare agree for numeric versions") {
    let pairs = [("1.0.1", "1.0.1"), ("1.10.0", "1.9.0"), ("1.0.0", "1.0.1"), ("2.0", "1.9.9"), ("1.2.3", "1.2")]
    for (a, b) in pairs {
        expect(DriverInstall.compareVersions(a, b) == UpdateChecker.compareVersions(a, b), "\(a) vs \(b)")
    }
    expect(DriverInstall.meetsMinimum("1.0.0") && DriverInstall.meetsMinimum("1.2.0") && !DriverInstall.meetsMinimum("0.9.9"), "kext minimum version check")
}

// MARK: - Summary

print("")
print("swift tests: \(checksPassed) checks passed, \(checksFailed) failed, \(testFailures) test(s) failed")
exit(checksFailed == 0 ? 0 : 1)
