import Foundation
import IOKit

/// Low-level IOKit connection to HORIGIPWheel's user client.
final class DriverClient {
    static let serviceClass = "HORIGIPWheel"
    static let userClientType: UInt32 = 0x48495249 // 'HIRI'

    enum Selector {
        static let getInfo: UInt32 = 0
        static let getConfig: UInt32 = 1
        static let applyConfig: UInt32 = 2
        static let setConfig: UInt32 = 3
        static let getState: UInt32 = 4
        static let getLog: UInt32 = 5
        static let clearLog: UInt32 = 6
    }

    private var connection: io_connect_t = 0
    private(set) var entryID: UInt64 = 0
    private(set) var lastError: String = ""

    var isOpen: Bool { connection != 0 }

    func close() {
        if connection != 0 {
            IOServiceClose(connection)
            connection = 0
        }
        entryID = 0
    }

    deinit { close() }

    /// Find a HORIGIPWheel instance and open our user client on it.
    @discardableResult
    func open() -> Bool {
        close()
        lastError = ""
        guard let matching = IOServiceMatching(Self.serviceClass) else {
            lastError = "IOServiceMatching failed"
            return false
        }
        var iterator: io_iterator_t = 0
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard kr == KERN_SUCCESS else {
            lastError = "IOServiceGetMatchingServices 0x\(hex(kr))"
            return false
        }
        defer { IOObjectRelease(iterator) }

        var service = IOIteratorNext(iterator)
        while service != 0 {
            var id: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(service, &id)
            var conn: io_connect_t = 0
            let r = IOServiceOpen(service, mach_task_self_, Self.userClientType, &conn)
            IOObjectRelease(service)
            if r == KERN_SUCCESS {
                connection = conn
                entryID = id
                return true
            }
            lastError = "IOServiceOpen failed 0x\(hex(r))"
            service = IOIteratorNext(iterator)
        }
        if lastError.isEmpty { lastError = "no driver service found" }
        return false
    }

    private func hex(_ v: Int32) -> String {
        String(format: "%x", UInt32(bitPattern: v))
    }

    private func structureCall(_ selector: UInt32, input: Data?, outputCapacity: Int) -> Data? {
        guard connection != 0 else {
            lastError = "not connected"
            return nil
        }
        var out = Data(count: max(outputCapacity, 1))
        var outSize = outputCapacity
        let kr: kern_return_t
        if let input = input {
            kr = input.withUnsafeBytes { inRaw in
                out.withUnsafeMutableBytes { outRaw in
                    IOConnectCallStructMethod(connection, selector, inRaw.baseAddress, input.count,
                                              outRaw.baseAddress, &outSize)
                }
            }
        } else {
            kr = out.withUnsafeMutableBytes { outRaw in
                IOConnectCallStructMethod(connection, selector, nil, 0, outRaw.baseAddress, &outSize)
            }
        }
        guard kr == KERN_SUCCESS else {
            lastError = String(format: "selector %u failed 0x%x", selector, kr)
            return nil
        }
        return out.prefix(outSize)
    }

    func getInfo() -> HORIInfo? {
        guard let data = structureCall(Selector.getInfo, input: nil, outputCapacity: 124),
              let info = HORIInfo.decode(data) else { return nil }
        return info
    }

    /// Open (if needed) and fetch driver info.
    func openAndGetInfo() -> HORIInfo? {
        if !isOpen {
            guard open() else { return nil }
        }
        guard let info = getInfo() else {
            close()
            return nil
        }
        return info
    }

    func getConfig() -> HORIConfig? {
        guard let data = structureCall(Selector.getConfig, input: nil, outputCapacity: HORIConfig.configSize) else {
            return nil
        }
        return HORIConfig.decode(data)
    }

    @discardableResult
    func applyConfig(_ config: HORIConfig) -> Bool {
        guard connection != 0 else {
            lastError = "not connected"
            return false
        }
        let input = config.encode()
        let kr = input.withUnsafeBytes { raw in
            IOConnectCallStructMethod(connection, Selector.applyConfig, raw.baseAddress, input.count, nil, nil)
        }
        guard kr == KERN_SUCCESS else {
            lastError = String(format: "applyConfig failed 0x%x", kr)
            return false
        }
        return true
    }

    @discardableResult
    func setConfig(_ config: HORIConfig) -> Bool {
        guard connection != 0 else {
            lastError = "not connected"
            return false
        }
        let input = config.encode()
        let kr = input.withUnsafeBytes { raw in
            IOConnectCallStructMethod(connection, Selector.setConfig, raw.baseAddress, input.count, nil, nil)
        }
        guard kr == KERN_SUCCESS else {
            lastError = String(format: "setConfig failed 0x%x", kr)
            return false
        }
        return true
    }

    func getState() -> HORIState? {
        guard let data = structureCall(Selector.getState, input: nil, outputCapacity: 104),
              let state = HORIState.decode(data) else { return nil }
        return state
    }

    func getLog() -> String {
        guard connection != 0 else { return "" }
        let chunk = 4000
        var result = Data()
        var offset: UInt64 = 0
        for _ in 0..<16 {
            var out = Data(count: chunk)
            var outSize = chunk
            var scalar = offset
            let kr: kern_return_t = withUnsafePointer(to: &scalar) { sp in
                out.withUnsafeMutableBytes { outRaw in
                    IOConnectCallMethod(connection, Selector.getLog, sp, 1, nil, 0,
                                        nil, nil, outRaw.baseAddress, &outSize)
                }
            }
            if kr != KERN_SUCCESS || outSize == 0 { break }
            result.append(out.prefix(outSize))
            offset += UInt64(outSize)
            if outSize < chunk { break }
        }
        return String(decoding: result, as: UTF8.self)
    }

    @discardableResult
    func clearLog() -> Bool {
        guard connection != 0 else { return false }
        let kr = IOConnectCallScalarMethod(connection, Selector.clearLog, nil, 0, nil, nil)
        return kr == KERN_SUCCESS
    }
}

// MARK: - Kext install inspection / installer

enum DriverInstall {
    static let kextName = "HORIGIPWheel.kext"
    static let installedPath = "/Library/Extensions/HORIGIPWheel.kext"
    static let minimumVersion = "1.0.0"

    static func versionComponents(_ s: String) -> [Int] {
        s.split(separator: ".").map { Int($0) ?? 0 }
    }

    static func compareVersions(_ a: String, _ b: String) -> Int {
        let pa = versionComponents(a)
        let pb = versionComponents(b)
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }

    static func meetsMinimum(_ version: String) -> Bool {
        compareVersions(version, minimumVersion) >= 0
    }

    /// Version of the kext file in /Library/Extensions, nil if not there.
    static func installedVersion() -> String? {
        let plistPath = installedPath + "/Contents/Info.plist"
        guard let data = FileManager.default.contents(atPath: plistPath),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return nil
        }
        return (plist["CFBundleShortVersionString"] as? String) ?? (plist["CFBundleVersion"] as? String)
    }

    /// Version reported by kmutil showloaded, nil if the kext is not loaded.
    static func loadedVersion() -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/kmutil")
        p.arguments = ["showloaded"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let out = String(decoding: data, as: UTF8.self)
        guard let range = out.range(of: "com.local.HORIGIPWheel (") else { return nil }
        let rest = out[range.upperBound...]
        guard let end = rest.firstIndex(of: ")") else { return nil }
        return String(rest[..<end])
    }

    /// The kext bundled in the app.  Never install a kext from a user-writable
    /// folder such as the Desktop.
    static func installSource() -> String? {
        if let res = Bundle.main.resourceURL {
            let bundled = res.appendingPathComponent(kextName).path
            if FileManager.default.fileExists(atPath: bundled + "/Contents/Info.plist") { return bundled }
        }
        return nil
    }

    private static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Run the privileged install.  Returns nil on success, or an error text.
    static func install(source: String) -> String? {
        // The kext source can sit in a user-writable place: hash it now and
        // make the root script check again before it copies anything.
        guard let digest = UpdateChecker.treeDigest(source) else {
            return "could not read the kext files"
        }
        let scriptPath = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("horidriver_install_\(getpid())_\(UUID().uuidString).sh").path
        let script = """
        #!/bin/bash
        set -u
        SRC=\(shellQuote(source))
        DST=\(shellQuote(installedPath))
        \(UpdateChecker.treeDigestFunction)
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
        if [ -z "\(digest)" ] || [ "$GOT" != "\(digest)" ]; then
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
        """
        do {
            try UpdateChecker.writePrivateScript(script, to: scriptPath)
        } catch {
            return "could not write installer script: \(error.localizedDescription)"
        }
        defer { try? FileManager.default.removeItem(atPath: scriptPath) }

        let shellCommand = "/bin/bash " + shellQuote(scriptPath) + " 2>&1"
        let appleScript = "do shell script \(UpdateChecker.appleScriptLiteral(shellCommand)) with administrator privileges"
        // Same 300 s timeout as the update installer: an ignored password
        // prompt must not leave the UI in "Installing the driver…" forever.
        let result = UpdateChecker.runAppleScriptProcess(appleScript, timeout: 300)
        let out = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status == 0 {
            AppLog.log("Installer output: \(out.isEmpty ? "(none)" : out.replacingOccurrences(of: "\n", with: " | "))")
            return nil
        }
        if out.isEmpty { return result.status == -1 ? "installer timed out after 300 seconds" : "installer exited with code \(result.status)" }
        return out
    }
}
