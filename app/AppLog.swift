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

    /// Atomic write through a fresh sibling temp file created 0600, then rename.
    /// A symlink at `to` is replaced, never followed.
    static func writeOwnerOnly(_ data: Data, to url: URL) -> Bool {
        let dir = url.deletingLastPathComponent()
        let tmp = dir.appendingPathComponent(".\(url.lastPathComponent).\(getpid()).\(UUID().uuidString).tmp")
        let fd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { return false }
        var ok = true
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    ok = false
                    break
                }
                offset += n
            }
        }
        if ok { _ = fchmod(fd, 0o600) }
        Darwin.close(fd)
        if !ok {
            try? FileManager.default.removeItem(atPath: tmp.path)
            return false
        }
        if rename(tmp.path, url.path) != 0 {
            try? FileManager.default.removeItem(atPath: tmp.path)
            return false
        }
        return true
    }

    static func setup() {
        try? FileManager.default.createDirectory(at: logsDirectory, withIntermediateDirectories: true)
        var st = stat()
        guard lstat(fileURL.path, &st) == 0 else { return }
        if (st.st_mode & mode_t(S_IFMT)) != mode_t(S_IFREG) {
            // Never follow a symlink or block on a FIFO at the log path.
            try? FileManager.default.removeItem(atPath: fileURL.path)
        } else if st.st_size > 1_500_000 {
            let tail = readTail(maxBytes: 400_000)
            _ = writeOwnerOnly(Data(tail.utf8), to: fileURL)
        } else {
            // The log can sit in a shared ~/Library/Logs folder: keep it
            // readable by the user only.  Open the file and chmod the fd,
            // never a path that could be swapped for a symlink after lstat.
            let fd = open(fileURL.path, O_WRONLY | O_NOFOLLOW | O_NONBLOCK)
            if fd >= 0 {
                var opened = stat()
                if fstat(fd, &opened) == 0,
                   (opened.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) {
                    _ = fchmod(fd, 0o600)
                }
                close(fd)
            }
        }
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
            let fd = open(fileURL.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_NONBLOCK, 0o600)
            guard fd >= 0 else { return }
            defer { close(fd) }
            var st = stat()
            guard fstat(fd, &st) == 0,
                  (st.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else { return }
            _ = fchmod(fd, 0o600)
            _ = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        }
    }

    static func readTail(maxBytes: Int) -> String {
        guard maxBytes > 0 else { return "" }
        let fd = open(fileURL.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return "" }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0,
              (st.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else { return "" }
        let end = lseek(fd, 0, SEEK_END)
        guard end >= 0 else { return "" }
        let start = end > off_t(maxBytes) ? end - off_t(maxBytes) : 0
        guard lseek(fd, start, SEEK_SET) >= 0 else { return "" }
        let want = Int(end - start)
        var data = Data(count: want)
        var total = 0
        let ok = data.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return want == 0 }
            while total < want {
                let n = Darwin.read(fd, base.advanced(by: total), want - total)
                if n < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if n == 0 { break }
                total += n
            }
            return true
        }
        guard ok else { return "" }
        if total < want { data.removeSubrange(total..<want) }
        return String(decoding: data, as: UTF8.self)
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
            guard AppLog.writeOwnerOnly(data, to: fileURL) else {
                AppLog.log("Could not save config file: could not replace the file")
                return false
            }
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
