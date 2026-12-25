import Foundation
import Darwin

/// App-side log file (~/Library/Logs/HORIDriverTool.log) and saved config file.
enum AppLog {
    /// Logs live in ~/Library/Logs.  HORIDRIVER_SUPPORT_DIR keeps test runs
    /// inside the isolated support folder (same as the Rust edition).
    static var logsDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["HORIDRIVER_SUPPORT_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true).appendingPathComponent("Logs", isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs", isDirectory: true)
    }
    static var fileURL: URL { logsDirectory.appendingPathComponent("HORIDriverTool.log") }

    /// Set in hidden preview mode so test runs do not touch the real log.
    static var quiet = false

    private static let queue = DispatchQueue(label: "com.local.horidrivertool.applog")
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    static func setup() {
        try? FileManager.default.createDirectory(at: logsDirectory, withIntermediateDirectories: true)
        if let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
           let size = attrs[.size] as? NSNumber, size.intValue > 1_500_000 {
            let tail = readTail(maxBytes: 400_000)
            try? tail.write(to: fileURL, atomically: true, encoding: .utf8)
        }
        // The log can sit in the shared ~/Library/Logs folder: keep it readable
        // by the user only.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    /// Keep a log message on one line and replace the user's home path with
    /// `~`, so shared logs do not expose the user name and feed/device text
    /// cannot forge extra log lines.
    static func logSafe(_ message: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let text = (home.count > 1 && message.contains(home))
            ? message.replacingOccurrences(of: home, with: "~")
            : message
        let flattened = text.components(separatedBy: .controlCharacters).joined(separator: " ")
        return flattened
            .replacingOccurrences(of: "\u{2028}", with: " ")
            .replacingOccurrences(of: "\u{2029}", with: " ")
    }

    static func log(_ message: String, source: String = "app") {
        if quiet { return }
        queue.sync {
            let line = "[\(formatter.string(from: Date()))] [\(source)] \(Self.logSafe(message))\n"
            guard let data = line.data(using: .utf8) else { return }
            if !FileManager.default.fileExists(atPath: logsDirectory.path) {
                try? FileManager.default.createDirectory(at: logsDirectory, withIntermediateDirectories: true)
            }
            // O_APPEND makes every write atomic at end-of-file, so the app and
            // the background agent (separate processes) cannot overwrite each
            // other's lines.
            let fd = open(fileURL.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
            guard fd >= 0 else { return }
            defer { close(fd) }
            _ = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        }
    }

    static func readTail(maxBytes: Int) -> String {
        guard maxBytes > 0, let handle = try? FileHandle(forReadingFrom: fileURL) else { return "" }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd() else { return "" }
        let start = end > UInt64(maxBytes) ? end - UInt64(maxBytes) : 0
        do {
            try handle.seek(toOffset: start)
            guard let data = try handle.readToEnd() else { return "" }
            return String(decoding: data, as: UTF8.self)
        } catch {
            return ""
        }
    }
}

/// Saved settings live in ~/Library/Application Support/HORIDriverTool/config.json.
/// The background agent re-applies them to the driver after boot / replug.
enum SavedConfigStore {
    static var directoryURL: URL {
        // HORIDRIVER_SUPPORT_DIR lets tests use an isolated state folder
        // (same override as UpdateChecker.supportDir).
        if let override = ProcessInfo.processInfo.environment["HORIDRIVER_SUPPORT_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HORIDriverTool", isDirectory: true)
    }
    static var fileURL: URL { directoryURL.appendingPathComponent("config.json") }

    static func load() -> HORIConfig? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(HORIConfig.self, from: data)
    }

    @discardableResult
    static func save(_ config: HORIConfig) -> Bool {
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try enc.encode(config)
            try data.write(to: fileURL, options: .atomic)
            return true
        } catch {
            AppLog.log("Could not save config file: \(error.localizedDescription)")
            return false
        }
    }

    /// Content signature so the agent notices saves without re-applying on
    /// every poll (re-applying would overwrite an unsaved preview in the app).
    static func loadWithSignature() -> (config: HORIConfig, signature: String)? {
        guard let data = try? Data(contentsOf: fileURL),
              let config = try? JSONDecoder().decode(HORIConfig.self, from: data) else { return nil }
        var hash: UInt64 = 0xcbf29ce484222325
        for b in data {
            hash ^= UInt64(b)
            hash = hash &* 0x100000001b3
        }
        return (config, String(hash, radix: 16))
    }

    /// Cheap stamp (modification time + size) for a config file that exists but
    /// could not be decoded.  Lets the agent log the problem once per change.
    static func fileStamp() -> String? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let size = attrs[.size] as? NSNumber,
              let mod = attrs[.modificationDate] as? Date else { return nil }
        return "\(Int(mod.timeIntervalSince1970))-\(size.intValue)"
    }
}
