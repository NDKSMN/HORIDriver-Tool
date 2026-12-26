import Foundation
import AppKit

/// Where the app looks for new releases.
enum UpdateConfig {
    static let owner = "NDKSMN"
    static let repo = "HORIGIPWeelMacDriver"
    static let checkInterval: TimeInterval = 4 * 60 * 60

    static var releasesURL: URL {
        if let override = ProcessInfo.processInfo.environment["HORIDRIVER_UPDATE_FEED"],
           let url = URL(string: override) {
            return url
        }
        return URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest")!
    }

    static var isConfigured: Bool {
        let hasRepo = owner != "REPLACE_OWNER" && !owner.isEmpty
        let hasOverride = ProcessInfo.processInfo.environment["HORIDRIVER_UPDATE_FEED"] != nil
        return hasRepo || hasOverride
    }
}

struct ReleaseInfo: Equatable {
    let version: String
    let tag: String
    let name: String
    let notes: String
    let assetURL: URL?
    let assetName: String?
    let htmlURL: URL?
}

struct UpdateState: Codable {
    var lastCheck: Date?
    var stagedVersion: String?
    var installedVersion: String?
    var lastAttemptVersion: String?
    var lastAttemptAt: Date?
}

/// Digest and version validated in memory while staging.  The install script
/// must use these values, never the user-writable staging files.
struct StagedUpdate: Equatable {
    let version: String
    let digest: String
}

enum UpdateChecker {
    static let appName = "HORIDriver Tool.app"
    static let installedAppPath = "/Applications/HORIDriver Tool.app"

    /// Ephemeral session: no cookies, no cache and no stored credentials.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 600
        return URLSession(configuration: config)
    }()

    static var supportDir: URL {
        // HORIDRIVER_SUPPORT_DIR lets tests use an isolated state folder.
        if let override = ProcessInfo.processInfo.environment["HORIDRIVER_SUPPORT_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HORIDriverTool", isDirectory: true)
    }
    static var stateURL: URL { supportDir.appendingPathComponent("update_state.json") }
    static var stagingDir: URL { supportDir.appendingPathComponent("Update", isDirectory: true) }
    static var stagedAppURL: URL { stagingDir.appendingPathComponent(appName) }
    static var stagedVersionURL: URL { stagingDir.appendingPathComponent("staged_version.txt") }
    static var stagedDigestURL: URL { stagingDir.appendingPathComponent("staged_digest.txt") }
    static var stagedZipURL: URL { stagingDir.appendingPathComponent("update.zip") }

    // MARK: Versions

    static var currentVersion: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return normalize(v ?? "1.0.0")
    }

    private static func trimUnicodeWhitespace(_ text: String) -> String {
        var scalars = Array(text.unicodeScalars)
        while let first = scalars.first, first.properties.isWhitespace { scalars.removeFirst() }
        while let last = scalars.last, last.properties.isWhitespace { scalars.removeLast() }
        return String(String.UnicodeScalarView(scalars))
    }

    static func normalize(_ version: String) -> String {
        // Control characters (Unicode category Cc, like Rust's is_control)
        // are dropped so a feed tag can never forge log lines or terminal
        // output. Whitespace trimming uses the Unicode White_Space property
        // so Swift, Rust and the root Perl check agree on every scalar.
        var v = String(String.UnicodeScalarView(version.unicodeScalars.filter { scalar in
            scalar.properties.generalCategory != .control && scalar != "\u{2028}" && scalar != "\u{2029}"
        }))
        v = trimUnicodeWhitespace(v)
        if v.lowercased().hasPrefix("v") { v.removeFirst() }
        return trimUnicodeWhitespace(v)
    }

    private struct VersionParts {
        var numbers: [Int]
        var prerelease: Bool
    }

    /// Parse "1.2.3", "v1.2", "1.2.3-rc1", "1.2.3rc1" or "1.2.3+build".
    /// The leading digits of each dot-separated part count; a trailing
    /// non-digit suffix marks a pre-release, which sorts before the plain
    /// version.  Build metadata (after '+') is ignored.  Huge numbers clamp
    /// to Int.max instead of overflowing.
    private static func parseVersionParts(_ version: String) -> VersionParts {
        var v = normalize(version)
        if let plus = v.firstIndex(of: "+") { v = String(v[..<plus]) }
        guard !v.isEmpty else { return VersionParts(numbers: [], prerelease: false) }
        var numbers: [Int] = []
        var prerelease = false
        for rawPart in v.split(separator: ".", omittingEmptySubsequences: false) {
            let part = String(rawPart)
            let digits = part.prefix { $0.isASCII && $0.isNumber }
            if digits.count < part.count { prerelease = true }
            let significant = digits.drop { $0 == "0" }
            if significant.isEmpty {
                numbers.append(0)
            } else if significant.count > 18 {
                numbers.append(Int.max)
            } else {
                numbers.append(Int(significant) ?? Int.max)
            }
        }
        return VersionParts(numbers: numbers, prerelease: prerelease)
    }

    static func compareVersions(_ a: String, _ b: String) -> Int {
        let pa = parseVersionParts(a)
        let pb = parseVersionParts(b)
        for i in 0..<max(pa.numbers.count, pb.numbers.count) {
            let x = i < pa.numbers.count ? pa.numbers[i] : 0
            let y = i < pb.numbers.count ? pb.numbers[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        if pa.prerelease != pb.prerelease { return pa.prerelease ? -1 : 1 }
        return 0
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        compareVersions(candidate, current) > 0
    }

    // MARK: State file

    static func loadState() -> UpdateState {
        guard let data = try? Data(contentsOf: stateURL) else { return UpdateState() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(UpdateState.self, from: data)) ?? UpdateState()
    }

    private static let saveErrorLock = NSLock()
    private static var lastSaveErrorLog: Date?

    /// Returns false when the state could not be saved.  The worker must then
    /// stop before network or install work, or it would repeat every 2 seconds.
    @discardableResult
    static func saveState(_ state: UpdateState) -> Bool {
        do {
            try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            enc.dateEncodingStrategy = .iso8601
            let data = try enc.encode(state)
            guard AppLog.writeOwnerOnly(data, to: stateURL) else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(EIO),
                              userInfo: [NSLocalizedDescriptionKey: "could not replace update state file"])
            }
            return true
        } catch {
            saveErrorLock.lock()
            let now = Date()
            let shouldLog = lastSaveErrorLog.map { now.timeIntervalSince($0) > 60 } ?? true
            if shouldLog { lastSaveErrorLog = now }
            saveErrorLock.unlock()
            if shouldLog {
                AppLog.log("Could not save update state: \(error.localizedDescription)", source: "agent")
            }
            return false
        }
    }

    // MARK: GitHub release feed

    static func parseRelease(_ data: Data) -> ReleaseInfo? {
        // A saved feed may start with a UTF-8 byte order mark; strip it like
        // the Rust edition does, or JSONSerialization rejects the file.
        let payload = data.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(data.dropFirst(3)) : data
        guard let json = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let tag = json["tag_name"] as? String else { return nil }
        let version = normalize(tag)
        guard !version.isEmpty else { return nil }
        let assets = json["assets"] as? [[String: Any]] ?? []
        var chosen: [String: Any]?
        // The exact SwiftUI asset name wins over look-alike names, so a decoy
        // that only shares a prefix cannot win.
        let exact = "horidrivertool-\(version.lowercased()).zip"
        for asset in assets where (asset["name"] as? String ?? "").lowercased() == exact {
            chosen = asset
            break
        }
        // Only the SwiftUI package: the Rust edition ships as a separate
        // asset (name contains "rust") and updates itself.
        if chosen == nil {
            for asset in assets {
                let name = (asset["name"] as? String ?? "").lowercased()
                if name.hasSuffix(".zip") && (name.contains("horidriver") || name.contains("tool")) && !name.contains("kext") && !name.contains("rust") {
                    chosen = asset
                    break
                }
            }
        }
        if chosen == nil {
            chosen = assets.first { asset in
                let name = (asset["name"] as? String ?? "").lowercased()
                return name.hasSuffix(".zip") && !name.contains("kext") && !name.contains("rust")
            }
        }
        let assetURL = (chosen?["browser_download_url"] as? String).flatMap { URL(string: $0) }
        let htmlURL = (json["html_url"] as? String).flatMap { URL(string: $0) }
        return ReleaseInfo(
            version: version,
            tag: tag,
            name: json["name"] as? String ?? tag,
            notes: json["body"] as? String ?? "",
            assetURL: assetURL,
            assetName: chosen?["name"] as? String,
            htmlURL: htmlURL
        )
    }

    /// A file URL is allowed only for local test hooks: no remote host and an
    /// absolute path.  `file://evil/tmp/x` must not read as a local file.
    static func isLocalFileURL(_ url: URL) -> Bool {
        guard url.isFileURL, url.path.hasPrefix("/") else { return false }
        let host = (url.host ?? "").lowercased()
        return host.isEmpty || host == "localhost"
    }

    static func fetchLatestRelease() -> ReleaseInfo? {
        let url = UpdateConfig.releasesURL
        if url.isFileURL {
            guard isLocalFileURL(url), let data = try? Data(contentsOf: url) else { return nil }
            return parseRelease(data)
        }
        // Network URLs must be HTTPS.
        guard url.scheme?.lowercased() == "https" else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("HORIDriverTool/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let semaphore = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var result: ReleaseInfo?
        let task = session.dataTask(with: request) { data, response, _ in
            defer { semaphore.signal() }
            guard let data = data,
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  response?.url?.scheme?.lowercased() == "https" else { return }
            let parsed = parseRelease(data)
            lock.lock()
            result = parsed
            lock.unlock()
        }
        task.resume()
        if semaphore.wait(timeout: .now() + 25) == .timedOut {
            task.cancel()
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        return result
    }

    // MARK: Download + staging

    private static let stagedLock = NSLock()
    private static var lastValidatedStaged: StagedUpdate?

    static func clearStaging() {
        stagedLock.lock()
        lastValidatedStaged = nil
        stagedLock.unlock()
        try? FileManager.default.removeItem(at: stagingDir)
    }

    /// Return and clear the digest/version validated by the last successful
    /// downloadAndStage call.  Disk staging files are only a completeness marker.
    static func takeValidatedStagedUpdate() -> StagedUpdate? {
        stagedLock.lock()
        defer { stagedLock.unlock() }
        let update = lastValidatedStaged
        lastValidatedStaged = nil
        return update
    }

    /// Download the release zip and unpack the app into the staging folder.
    /// `allowSameAsCurrent` lets a kext-only update reuse an app whose version
    /// already equals the running app version.
    /// Returns nil on success, or an error text.
    static func downloadAndStage(_ release: ReleaseInfo, allowSameAsCurrent: Bool = false) -> String? {
        // A release without a usable asset must not leave an older staged
        // update in place.
        clearStaging()
        guard let assetURL = release.assetURL else { return "the release has no .zip asset" }
        AppLog.log("Downloading update \(release.version) from \(release.assetName ?? assetURL.lastPathComponent)", source: "agent")
        do {
            try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        } catch {
            return "cannot create staging folder: \(error.localizedDescription)"
        }

        // Any failure from here on removes the staging folder so partial
        // downloads or broken app bundles never linger.
        var succeeded = false
        defer { if !succeeded { clearStaging() } }

        // Remove any older staged files.
        for name in [appName, "update.zip", "staged_version.txt", "staged_digest.txt"] {
            try? FileManager.default.removeItem(at: stagingDir.appendingPathComponent(name))
        }

        let zipURL = stagedZipURL
        if assetURL.isFileURL {
            guard isLocalFileURL(assetURL) else {
                return "download failed: the update file URL is not a local file"
            }
            do {
                try FileManager.default.copyItem(at: assetURL, to: zipURL)
            } catch {
                return "cannot copy update zip: \(error.localizedDescription)"
            }
        } else {
            // Only HTTPS: the asset URL comes from the release feed.
            guard assetURL.scheme?.lowercased() == "https" else {
                return "download failed: the update URL is not HTTPS"
            }
            let semaphore = DispatchSemaphore(value: 0)
            let lock = NSLock()
            var downloadError: String?
            func fail(_ message: String) {
                lock.lock()
                downloadError = message
                lock.unlock()
            }
            let task = session.downloadTask(with: assetURL) { tempURL, response, error in
                defer { semaphore.signal() }
                if let error = error {
                    fail(error.localizedDescription)
                    return
                }
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    fail("server returned \((response as? HTTPURLResponse)?.statusCode ?? 0)")
                    return
                }
                guard (response?.url?.scheme ?? "").lowercased() == "https" else {
                    fail("server redirected to a non-HTTPS URL")
                    return
                }
                guard let tempURL = tempURL else {
                    fail("no downloaded file")
                    return
                }
                do {
                    try? FileManager.default.removeItem(at: zipURL)
                    try FileManager.default.moveItem(at: tempURL, to: zipURL)
                } catch {
                    fail("cannot store update zip: \(error.localizedDescription)")
                }
            }
            task.resume()
            if semaphore.wait(timeout: .now() + 600) == .timedOut {
                task.cancel()
                return "download failed: timed out"
            }
            lock.lock()
            let error = downloadError
            lock.unlock()
            if let error = error { return "download failed: \(error)" }
            // Never unpack a missing or partial zip after a failed download.
            guard FileManager.default.fileExists(atPath: zipURL.path) else {
                return "download failed: no file"
            }
        }

        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", zipURL.path, stagingDir.path]
        let pipe = Pipe()
        unzip.standardOutput = pipe
        unzip.standardError = pipe
        do {
            try unzip.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            unzip.waitUntilExit()
            if unzip.terminationStatus != 0 {
                let msg = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                return "could not unpack update: \(msg.isEmpty ? "ditto failed" : msg)"
            }
        } catch {
            return "could not run ditto: \(error.localizedDescription)"
        }

        // `ditto` keeps symlinks from the zip.  The install script runs as
        // root, so refuse a staged bundle that has a link anywhere inside it
        // (the link target would be copied into /Applications or the app
        // would not launch).
        let stagedApp = stagedAppURL
        if bundleHasSymlink(stagedApp) {
            return "the downloaded update contains links where the app bundle is expected"
        }
        // `ditto` also writes entries that sit next to the app bundle (stray
        // files, and traversal names it flattens into the staging folder): the
        // update must contain only the app bundle (and our own zip copy).
        let allowedItems: Set<String> = [appName, zipURL.lastPathComponent]
        if let items = try? FileManager.default.contentsOfDirectory(atPath: stagingDir.path) {
            for item in items where !allowedItems.contains(item) {
                return "the downloaded update contains unexpected files"
            }
        }
        let plistPath = stagedAppURL.appendingPathComponent("Contents/Info.plist").path
        guard let plistData = FileManager.default.contents(atPath: plistPath),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any],
              let rawVersion = (plist["CFBundleShortVersionString"] as? String) else {
            return "the downloaded update does not contain \(appName) (expected HORIDriver Tool.app at the top of the zip)"
        }
        // Normalize before comparing, saving and logging: control characters
        // in a version string must never reach logs or notifications.
        let stagedVersion = normalize(rawVersion)
        guard !stagedVersion.isEmpty else {
            return "the downloaded update has an invalid version"
        }
        guard compareVersions(stagedVersion, release.version) == 0 else {
            return "the downloaded app version \(stagedVersion) does not match release \(release.version)"
        }
        // Edition marker: a zip built for the other edition must never be
        // installed over this app.  Old zips have no marker and are allowed.
        if let edition = plist["HORIEdition"] as? String, edition != "swiftui" {
            return "the downloaded update is the \(edition) edition, not the SwiftUI edition"
        }
        // Same-version staging is only for a kext-only update; a release older
        // than the running app is never staged (it would be a downgrade).
        let sameAsCurrent = compareVersions(stagedVersion, currentVersion) == 0
        guard isNewer(stagedVersion, than: currentVersion) || (allowSameAsCurrent && sameAsCurrent) else {
            return "the downloaded app version \(stagedVersion) is not newer than \(currentVersion)"
        }
        let kextInfoPath = stagedAppURL.appendingPathComponent("Contents/Resources/HORIGIPWheel.kext/Contents/Info.plist").path
        guard let kextData = FileManager.default.contents(atPath: kextInfoPath),
              let kextPlist = try? PropertyListSerialization.propertyList(from: kextData, options: [], format: nil) as? [String: Any],
              let kextVersion = (kextPlist["CFBundleShortVersionString"] as? String) else {
            return "the downloaded app does not include HORIGIPWheel.kext"
        }
        guard compareVersions(kextVersion, release.version) == 0 else {
            return "the bundled kext version \(kextVersion) does not match release \(release.version)"
        }
        // Remember the digest of the validated bundle now.  The install script
        // embeds this stored value (never a fresh hash), so a bundle swapped in
        // the user-writable staging folder after this point fails the root check.
        guard let digest = treeDigest(stagedAppURL.path) else {
            return "could not hash the staged update"
        }
        // Hold the validated values in memory for the install step.  Never
        // trust the user-writable digest file as install authorization.
        stagedLock.lock()
        lastValidatedStaged = StagedUpdate(version: stagedVersion, digest: digest)
        stagedLock.unlock()
        guard AppLog.writeOwnerOnly(Data(digest.utf8), to: stagedDigestURL) else {
            return "could not record the staged update digest"
        }
        guard AppLog.writeOwnerOnly(Data(stagedVersion.utf8), to: stagedVersionURL) else {
            return "could not record the staged update version"
        }
        try? FileManager.default.removeItem(at: zipURL)
        succeeded = true
        AppLog.log("Update \(stagedVersion) (kext \(kextVersion)) downloaded and staged", source: "agent")
        return nil
    }

    /// Digest recorded when the update was staged.  Only this stored value is
    /// put into the install script; the staged files are never hashed again at
    /// install time, or a swap after validation would pass.
    static func stagedDigest() -> String? {
        guard let raw = try? String(contentsOf: stagedDigestURL, encoding: .utf8) else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count == 64, text.allSatisfy({ $0.isHexDigit }) else { return nil }
        return text
    }

    static func stagedVersion() -> String? {
        guard FileManager.default.fileExists(atPath: stagedAppURL.path) else { return nil }
        // A staging folder without its recorded digest is not a valid staged
        // update: do not try to install it, download it again instead.
        guard stagedDigest() != nil else { return nil }
        guard let raw = try? String(contentsOf: stagedVersionURL, encoding: .utf8) else { return nil }
        let version = normalize(raw)
        return version.isEmpty ? nil : version
    }

    // MARK: Privileged install + restart

    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Escape text for use inside an AppleScript double-quoted string literal.
    static func appleScriptLiteral(_ text: String) -> String {
        "\"" + text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            + "\""
    }

    /// True when `url` or any entry inside it is a symbolic link.
    private static func bundleHasSymlink(_ url: URL) -> Bool {
        var st = stat()
        if lstat(url.path, &st) == 0, (st.st_mode & mode_t(S_IFMT)) == mode_t(S_IFLNK) { return true }
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) else { return false }
        for case let item as URL in enumerator {
            var ist = stat()
            if lstat(item.path, &ist) == 0, (ist.st_mode & mode_t(S_IFMT)) == mode_t(S_IFLNK) { return true }
        }
        return false
    }

    /// Write a temporary root shell script with owner-only permissions.
    /// Creates the file exclusively (O_EXCL, mode 0700) so an existing file
    /// or symlink at `path` is never followed or overwritten.
    static func writePrivateScript(_ script: String, to path: String) throws {
        let fd = Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL, 0o700)
        if fd < 0 {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno),
                          userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(errno))])
        }
        defer { Darwin.close(fd) }
        let bytes = Array(script.utf8)
        var offset = 0
        while offset < bytes.count {
            let n = bytes[offset...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if n < 0 {
                if errno == EINTR { continue }
                try? FileManager.default.removeItem(atPath: path)
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno),
                              userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(errno))])
            }
            offset += n
        }
    }

    /// Script that replaces the installed app + kext from the staging folder.
    /// It does NOT restart the Mac: the agent posts a notification after
    /// this succeeds and restarts only if the user clicks "Reboot Now" in
    /// the notification.
    /// Run as root through osascript.
    /// Shell function for generated install scripts: prints a SHA-256 digest
    /// over the files in the tree given as $1.  Must match treeDigest.
    static let treeDigestFunction = """
    digest_tree() {
        ( set -o pipefail
          cd "$1" 2>/dev/null || exit 1
          /usr/bin/find . -type f -print0 | LC_ALL=C /usr/bin/sort -z | /usr/bin/xargs -0 /usr/bin/shasum -a 256 | /usr/bin/shasum -a 256 | /usr/bin/awk '{print $1}' )
    }
    """

    /// Hash a directory tree as the user before the admin prompt.  The install
    /// script runs the same pipeline as root and stops when the digest changed
    /// (files were swapped while the prompt was open).
    static func treeDigest(_ path: String) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", "set -o pipefail; cd \"$1\" 2>/dev/null || exit 1; /usr/bin/find . -type f -print0 | LC_ALL=C /usr/bin/sort -z | /usr/bin/xargs -0 /usr/bin/shasum -a 256 | /usr/bin/shasum -a 256 | /usr/bin/awk '{print $1}'", "bash", path]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count == 64, text.allSatisfy({ $0.isHexDigit }) else { return nil }
        return text
    }

    /// Build the root install script.  Production passes the in-memory digest
    /// and version from the validated download; the defaults keep the script
    /// testable.
    static func makeInstallScript(digest expectedDigest: String? = nil, version expectedVersion: String = "") -> String {
        let newApp = stagedAppURL.path
        let dstApp = installedAppPath
        // The digest validated at staging time, re-checked as root before
        // anything is stopped or copied.
        let digest = expectedDigest ?? stagedDigest() ?? ""
        return """
        #!/bin/bash
        set -u
        NEWAPP=\(shellQuote(newApp))
        APP=\(shellQuote(dstApp))
        EXPECTED_VERSION=\(shellQuote(expectedVersion))
        \(treeDigestFunction)
        if [ ! -d "$NEWAPP" ]; then echo "staged app missing"; exit 20; fi
        # Refuse links and special files (a FIFO would block the copy) before copying.
        if [ -n "$(/usr/bin/find "$NEWAPP" ! -type f ! -type d -print -quit 2>/dev/null)" ]; then
            echo "The staged update contains links or special files. Nothing was installed." >&2
            exit 30
        fi
        # Copy the staged bundle into a root-owned private folder first.  The
        # staging folder is user-writable and hashing it directly leaves a
        # window between the check and the copy below.
        TMP="$(/usr/bin/mktemp -d /private/tmp/horidriver-update.XXXXXX)" || exit 19
        trap '/bin/rm -rf "$TMP"' EXIT
        SNAP="$TMP/app"
        KEXT="$SNAP/Contents/Resources/HORIGIPWheel.kext"
        /bin/cp -R "$NEWAPP" "$SNAP" || exit 19
        if [ -n "$(/usr/bin/find "$SNAP" ! -type f ! -type d -print -quit 2>/dev/null)" ]; then
            echo "The staged update contains links or special files. Nothing was installed." >&2
            exit 30
        fi
        GOT="$(digest_tree "$SNAP")"
        if [ -z "\(digest)" ] || [ "$GOT" != "\(digest)" ]; then
            echo "The staged update changed after it was checked. Nothing was installed." >&2
            exit 29
        fi
        # Re-check the release identity in the root-owned snapshot as well.
        PB=/usr/libexec/PlistBuddy
        if [ -n "$EXPECTED_VERSION" ]; then
            GOT_VER="$("$PB" -c "Print :CFBundleShortVersionString" "$SNAP/Contents/Info.plist" 2>/dev/null || true)"
            GOT_VER="$(printf '%s' "$GOT_VER" | /usr/bin/perl -CSD -pe 's/[\\p{Cc}\\x{2028}\\x{2029}]+//g; s/^\\p{White_Space}+//; s/\\p{White_Space}+$//; s/^[vV]//; s/^\\p{White_Space}+//; s/\\p{White_Space}+$//')"
            GOT_VER="${GOT_VER#v}"; GOT_VER="${GOT_VER#V}"
            if [ "$GOT_VER" != "$EXPECTED_VERSION" ]; then
                echo "The staged update version does not match the release. Nothing was installed." >&2
                exit 32
            fi
            GOT_EDITION="$("$PB" -c "Print :HORIEdition" "$SNAP/Contents/Info.plist" 2>/dev/null || true)"
            if [ -n "$GOT_EDITION" ] && [ "$GOT_EDITION" != "swiftui" ]; then
                echo "The staged update is not the SwiftUI edition. Nothing was installed." >&2
                exit 32
            fi
            KEXT_VERSION="$("$PB" -c "Print :CFBundleShortVersionString" "$SNAP/Contents/Resources/HORIGIPWheel.kext/Contents/Info.plist" 2>/dev/null || true)"
            KEXT_VERSION="$(printf '%s' "$KEXT_VERSION" | /usr/bin/perl -CSD -pe 's/[\\p{Cc}\\x{2028}\\x{2029}]+//g; s/^\\p{White_Space}+//; s/\\p{White_Space}+$//; s/^[vV]//; s/^\\p{White_Space}+//; s/\\p{White_Space}+$//')"
            KEXT_VERSION="${KEXT_VERSION#v}"; KEXT_VERSION="${KEXT_VERSION#V}"
            if [ "$KEXT_VERSION" != "$EXPECTED_VERSION" ]; then
                echo "The staged update kext version does not match the release. Nothing was installed." >&2
                exit 32
            fi
        fi
        # Strip ACLs and extended attributes from the downloaded files before
        # they reach /Applications or /Library/Extensions.
        /bin/chmod -R -N "$SNAP" || exit 31
        /usr/bin/xattr -cr "$SNAP" || exit 31
        # Stop the window app so the bundle can be replaced.  Keep the
        # background agent (--background-agent) alive: it shows the message.
        for pid in $(/usr/bin/pgrep -x HORIDriverTool 2>/dev/null); do
            ARGS=$(/bin/ps -p "$pid" -o args= 2>/dev/null || true)
            case "$ARGS" in
                *--background-agent*) ;;
                *) /bin/kill "$pid" 2>/dev/null || true ;;
            esac
        done
        /bin/sleep 1
        # Prepare the new app in the root-only temp folder, then replace the
        # destination with rename(2), which replaces a symlink instead of
        # following it (a plain copy into a raced symlink would follow it).
        NEWAPP2="$TMP/newapp"
        /usr/bin/ditto "$SNAP" "$NEWAPP2" || exit 22
        /usr/sbin/chown -R root:wheel "$NEWAPP2" || exit 23
        /bin/chmod -R 755 "$NEWAPP2" || exit 24
        /bin/chmod -R -N "$NEWAPP2" || exit 31
        /usr/bin/xattr -cr "$NEWAPP2" || exit 31
        /bin/rm -rf "$APP" || exit 21
        /usr/bin/perl -e 'rename($ARGV[0], $ARGV[1]) or die "$!\n"' "$NEWAPP2" "$APP" || exit 22
        if [ -d "$KEXT" ]; then
            /bin/rm -rf /Library/Extensions/HORIGIPWheel.kext || exit 25
            /bin/cp -R "$KEXT" /Library/Extensions/HORIGIPWheel.kext || exit 26
            /usr/sbin/chown -R root:wheel /Library/Extensions/HORIGIPWheel.kext || exit 27
            /bin/chmod -R 755 /Library/Extensions/HORIGIPWheel.kext || exit 28
            /bin/chmod -R -N /Library/Extensions/HORIGIPWheel.kext || exit 31
            /usr/bin/xattr -cr /Library/Extensions/HORIGIPWheel.kext || exit 31
            /usr/bin/kmutil load -z -p /Library/Extensions/HORIGIPWheel.kext 2>&1 || true
        fi
        echo "install-ok"
        exit 0
        """
    }

    /// Run osascript with a timeout so an ignored password prompt can never
    /// block the worker forever.  Returns (status, output); status -1 means
    /// launch failure or timeout.
    static func runAppleScriptProcess(_ script: String, timeout: TimeInterval) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return (-1, "could not run osascript: \(error.localizedDescription)")
        }
        let semaphore = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var output = ""
        var status: Int32 = -1
        DispatchQueue.global(qos: .userInitiated).async {
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let text = String(decoding: data, as: UTF8.self)
            let code = process.terminationStatus
            lock.lock()
            output = text
            status = code
            lock.unlock()
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            if semaphore.wait(timeout: .now() + 5) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = semaphore.wait(timeout: .now() + 2)
            }
            return (-1, "timed out after \(Int(timeout)) seconds")
        }
        lock.lock()
        defer { lock.unlock() }
        return (status, output)
    }

    /// Run a shell script as root through osascript.  The script is base64
    /// encoded inside the command and piped to bash from stdin, so no script
    /// file is written to a user-writable temp folder that another process
    /// could swap while the admin prompt is open.
    static func runScriptAsAdmin(_ script: String, timeout: TimeInterval) -> (status: Int32, output: String) {
        let encoded = Data(script.utf8).base64EncodedString()
        let shellCommand = "set -o pipefail; printf %s \(encoded) | /usr/bin/base64 -D | /bin/bash 2>&1"
        let appleScript = "do shell script \(appleScriptLiteral(shellCommand)) with administrator privileges"
        return runAppleScriptProcess(appleScript, timeout: timeout)
    }

    /// Install the staged app + kext through one admin prompt.  Returns true
    /// only when the script finished and printed "install-ok".  The prompt is
    /// given up to 5 minutes; after that the worker keeps running.  `digest`
    /// must come from the validated download, not from the staging folder.
    static func installStaged(digest: String, version: String = "") -> Bool {
        guard digest.count == 64, digest.allSatisfy({ $0.isHexDigit }) else {
            AppLog.log("Staged update digest is missing; download the update again", source: "agent")
            return false
        }
        let result = runScriptAsAdmin(makeInstallScript(digest: digest, version: version), timeout: 300)
        let out = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        AppLog.log("Update install output (status \(result.status)): \(out.isEmpty ? "(none)" : out)", source: "agent")
        return result.status == 0 && out.contains("install-ok")
    }

    /// Restart the Mac after an update (asks for the admin password once more).
    static func restartNow() {
        let script = "do shell script \"(sleep 1; /sbin/shutdown -r now) >/dev/null 2>&1 &\" with administrator privileges"
        let result = runAppleScriptProcess(script, timeout: 120)
        let out = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        AppLog.log("Restart after update requested (status \(result.status)\(out.isEmpty ? "" : ": \(out)"))", source: "agent")
    }
}

/// Runs inside the background agent: checks GitHub every 4 hours, downloads a
/// newer app + kext in the background, installs both with one admin prompt and
/// posts a restart notification.  Runs at login with no window.
enum UpdateAgent {

    /// Called often (every ~2 s) by the background agent.  It only does work
    /// when a 4-hour check is due or a downloaded update is waiting to install.
    static func tickIfDue() {
        guard UpdateConfig.isConfigured else { return }
        var state = UpdateChecker.loadState()
        let now = Date()

        let stagingExists = FileManager.default.fileExists(atPath: UpdateChecker.stagingDir.path)
        // Drop a staged update only when it is obsolete: older than the running
        // app, already installed (pending restart), or already active for both
        // app and kext.  Incomplete staging is cleared too.
        if let staged = UpdateChecker.stagedVersion() {
            let installedKext = DriverInstall.installedVersion()
            let appAtOrAbove = UpdateChecker.compareVersions(UpdateChecker.currentVersion, staged) >= 0
            let kextAtOrAbove = installedKext.map { UpdateChecker.compareVersions($0, staged) >= 0 } ?? false
            let obsolete = UpdateChecker.compareVersions(staged, UpdateChecker.currentVersion) < 0
                || state.installedVersion == staged
                || (appAtOrAbove && kextAtOrAbove)
            if obsolete {
                UpdateChecker.clearStaging()
                state.stagedVersion = nil
                UpdateChecker.saveState(state)
            }
        } else if stagingExists {
            UpdateChecker.clearStaging()
            state.stagedVersion = nil
            UpdateChecker.saveState(state)
        }

        // 4-hour release check.  A staged copy is never trusted on its own: if
        // one exists, check the release feed now and download it again so it
        // is validated fresh before any admin prompt.  A lastCheck in the
        // future (clock change) must not pause checks.
        let hadStaged = UpdateChecker.stagedVersion() != nil
        if let last = state.lastCheck, last <= now,
           now.timeIntervalSince(last) < UpdateConfig.checkInterval, !hadStaged {
            return
        }
        state.lastCheck = now
        guard UpdateChecker.saveState(state) else { return }

        guard let release = UpdateChecker.fetchLatestRelease() else {
            AppLog.log("Update check: could not read the release feed; retrying in 15 minutes", source: "agent")
            // Try again sooner than 4 hours when the network or GitHub is down.
            UpdateChecker.clearStaging()
            state.stagedVersion = nil
            state.lastCheck = now.addingTimeInterval(15 * 60 - UpdateConfig.checkInterval)
            UpdateChecker.saveState(state)
            return
        }

        let installedKext = DriverInstall.installedVersion()
        let appNeeds = UpdateChecker.isNewer(release.version, than: UpdateChecker.currentVersion)
        let kextNeeds = installedKext.map { UpdateChecker.isNewer(release.version, than: $0) } ?? false
        AppLog.log("Update check: app \(UpdateChecker.currentVersion), kext \(installedKext ?? "not installed"), latest \(release.version)", source: "agent")

        guard appNeeds || kextNeeds else {
            if FileManager.default.fileExists(atPath: UpdateChecker.stagingDir.path) {
                UpdateChecker.clearStaging()
                state.stagedVersion = nil
                UpdateChecker.saveState(state)
            }
            return
        }
        if state.installedVersion == release.version && !kextNeeds {
            AppLog.log("Update \(release.version) is installed and waits for a restart", source: "agent")
            UpdateChecker.clearStaging()
            state.stagedVersion = nil
            UpdateChecker.saveState(state)
            return
        }

        AppLog.log("Update \(release.version) found (app: \(appNeeds), kext: \(kextNeeds)); downloading", source: "agent")
        UpdateChecker.clearStaging()
        state.stagedVersion = nil
        UpdateChecker.saveState(state)
        if let error = UpdateChecker.downloadAndStage(release, allowSameAsCurrent: UpdateChecker.compareVersions(release.version, UpdateChecker.currentVersion) == 0) {
            AppLog.log("Update \(release.version) download failed: \(error)", source: "agent")
            state.lastCheck = now.addingTimeInterval(15 * 60 - UpdateConfig.checkInterval)
            UpdateChecker.saveState(state)
            return
        }
        guard let ready = UpdateChecker.takeValidatedStagedUpdate() else {
            AppLog.log("Staged update had no validated digest in memory; download the update again", source: "agent")
            UpdateChecker.clearStaging()
            state.stagedVersion = nil
            state.lastCheck = now.addingTimeInterval(15 * 60 - UpdateConfig.checkInterval)
            UpdateChecker.saveState(state)
            return
        }
        state.stagedVersion = ready.version
        UpdateChecker.saveState(state)
        _ = install(staged: ready, state: &state)
    }

    /// Install the staged update, save the pending-restart state and post the
    /// restart notification.  Returns true when the install succeeded.
    private static func install(staged: StagedUpdate, state: inout UpdateState) -> Bool {
        if UpdateChecker.installStaged(digest: staged.digest, version: staged.version) {
            // The install script also removes staging; do it here too so a
            // failed cleanup can never leave a staged copy behind.
            UpdateChecker.clearStaging()
            state.installedVersion = staged.version
            state.stagedVersion = nil
            state.lastAttemptVersion = nil
            state.lastAttemptAt = nil
            UpdateChecker.saveState(state)
            AppLog.log("Update \(staged.version) installed; restart pending", source: "agent")
            UpdateNotifier.notifyUpdateInstalled(version: staged.version)
            return true
        }
        UpdateChecker.clearStaging()
        state.stagedVersion = nil
        state.lastAttemptVersion = staged.version
        state.lastAttemptAt = Date()
        UpdateChecker.saveState(state)
        AppLog.log("Update \(staged.version) was not installed (cancelled or failed); retrying on the next check", source: "agent")
        return false
    }
}
