import AppKit
import Foundation

public struct SazzleReleaseInfo: Equatable, Sendable {
    public let version: String
    public let releaseURL: URL
    public let downloadURL: URL?
    public let assetName: String?
    public let notes: String

    public init(
        version: String,
        releaseURL: URL,
        downloadURL: URL? = nil,
        assetName: String? = nil,
        notes: String = ""
    ) {
        self.version = version
        self.releaseURL = releaseURL
        self.downloadURL = downloadURL
        self.assetName = assetName
        self.notes = notes
    }
}

public enum UpdateCheckStatus: Equatable, Sendable {
    case idle
    case checking
    case upToDate(version: String)
    case updateAvailable(SazzleReleaseInfo)
    case failed(String)
}

public enum UpdateInstallState: Equatable, Sendable {
    case idle
    case downloading(progress: Double)
    case installing
    case failed(String)
}

public enum UpdateScheduleLogic {
    public static let sevenDaysSeconds: TimeInterval = 7 * 24 * 60 * 60

    public static func shouldRunScheduledCheck(
        autoEnabled: Bool,
        lastCheck: Date?,
        now: Date = Date()
    ) -> Bool {
        guard autoEnabled else { return false }
        guard let lastCheck else { return true }
        return now.timeIntervalSince(lastCheck) >= sevenDaysSeconds
    }

    public static func isNewerVersion(_ candidate: String, than current: String) -> Bool {
        let a = parseVersionComponents(candidate)
        let b = parseVersionComponents(current)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let va = i < a.count ? a[i] : 0
            let vb = i < b.count ? b[i] : 0
            if va != vb {
                return va > vb
            }
        }
        return false
    }

    public static func normalizeVersionTag(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
    }

    private static func parseVersionComponents(_ raw: String) -> [Int] {
        let cleaned = normalizeVersionTag(raw)
            .split(separator: "-", maxSplits: 1)
            .first
            .map(String.init) ?? ""
        return cleaned.split(separator: ".").map { Int($0) ?? 0 }
    }

    public static func isAllowedAssetURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else {
            return false
        }
        return host == "github.com"
            || host == "objects.githubusercontent.com"
            || host == "release-assets.githubusercontent.com"
            || host.hasSuffix(".githubusercontent.com")
    }

    public static func selectPreferredZipAsset(
        from assets: [(name: String, url: URL)],
        isArm64: Bool
    ) -> (name: String, url: URL)? {
        let validZips = assets.filter { item in
            let lower = item.name.lowercased()
            return lower.hasSuffix(".zip")
                && (lower.contains("macos") || lower.contains("darwin") || !lower.contains("windows") && !lower.contains("linux"))
                && isAllowedAssetURL(item.url)
        }
        let preferredTokens = isArm64
            ? ["macos-arm64.zip", "-arm64.zip", "-universal.zip"]
            : ["macos-x64.zip", "-x86_64.zip", "-x64.zip", "-universal.zip"]
        for suffix in preferredTokens {
            if let match = validZips.first(where: { $0.name.lowercased().hasSuffix(suffix) }) {
                return match
            }
        }
        return validZips.first
    }
}

/// Checks GitHub Releases for newer Sazzle builds, downloads & verifies .app ZIPs, replaces in place, and relaunches cleanly.
public final class UpdateChecker: ObservableObject {
    public static let releasesPageURL = URL(string: "https://github.com/Hanserq/Sazzle/releases/latest")!
    private static let latestAPIURL = URL(string: "https://api.github.com/repos/Hanserq/Sazzle/releases/latest")!
    private static let lastCheckKey = "com.sazzle.app.lastUpdateCheckDate"
    private static let lastPromptedVersionKey = "com.sazzle.app.lastPromptedUpdateVersion"

    @Published public var status: UpdateCheckStatus = .idle
    @Published public var availableRelease: SazzleReleaseInfo?
    @Published public var installState: UpdateInstallState = .idle

    public let currentVersion: String
    private let defaults: UserDefaults
    private var scheduledTimer: Timer?
    private var downloadSession: URLSession?
    private var downloadDelegate: DownloadDelegate?

    private struct GitHubReleaseAsset: Decodable {
        let name: String
        let browser_download_url: String
    }

    private struct GitHubReleaseResponse: Decodable {
        let tag_name: String
        let html_url: String
        let body: String?
        let assets: [GitHubReleaseAsset]?
    }

    public init(
        currentVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.3",
        defaults: UserDefaults = .standard
    ) {
        self.currentVersion = currentVersion
        self.defaults = defaults
    }

    deinit {
        scheduledTimer?.invalidate()
    }

    public var lastCheckDate: Date? {
        get { defaults.object(forKey: Self.lastCheckKey) as? Date }
        set { defaults.set(newValue, forKey: Self.lastCheckKey) }
    }

    public func startPeriodicChecks(
        isAutoCheckEnabled: @escaping () -> Bool,
        isAutoInstallEnabled: @escaping () -> Bool,
        canAutoInstallNow: @escaping () -> Bool,
        onNewReleaseFound: @escaping (SazzleReleaseInfo) -> Void
    ) {
        scheduledTimer?.invalidate()

        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
            self?.runScheduledCheckIfDue(
                isAutoCheckEnabled: isAutoCheckEnabled,
                isAutoInstallEnabled: isAutoInstallEnabled,
                canAutoInstallNow: canAutoInstallNow,
                onNewReleaseFound: onNewReleaseFound
            )
        }

        scheduledTimer = Timer.scheduledTimer(withTimeInterval: 12 * 60 * 60, repeats: true) { [weak self] _ in
            self?.runScheduledCheckIfDue(
                isAutoCheckEnabled: isAutoCheckEnabled,
                isAutoInstallEnabled: isAutoInstallEnabled,
                canAutoInstallNow: canAutoInstallNow,
                onNewReleaseFound: onNewReleaseFound
            )
        }
    }

    public func stop() {
        scheduledTimer?.invalidate()
        scheduledTimer = nil
    }

    public func runScheduledCheckIfDue(
        isAutoCheckEnabled: () -> Bool,
        isAutoInstallEnabled: @escaping () -> Bool,
        canAutoInstallNow: @escaping () -> Bool,
        onNewReleaseFound: @escaping (SazzleReleaseInfo) -> Void
    ) {
        guard UpdateScheduleLogic.shouldRunScheduledCheck(autoEnabled: isAutoCheckEnabled(), lastCheck: lastCheckDate) else {
            return
        }
        checkNow(manual: false) { [weak self] release in
            guard let self else { return }
            if isAutoInstallEnabled(), canAutoInstallNow(), release.downloadURL != nil {
                self.installAvailableUpdate()
            } else {
                onNewReleaseFound(release)
            }
        }
    }

    public func checkNow(manual: Bool, onNewReleaseFound: ((SazzleReleaseInfo) -> Void)? = nil) {
        if case .checking = status { return }
        if manual {
            DispatchQueue.main.async {
                self.status = .checking
            }
        }

        var request = URLRequest(url: Self.latestAPIURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Sazzle/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config)

        session.dataTask(with: request) { [weak self] data, response, error in
            defer { session.finishTasksAndInvalidate() }
            guard let self else { return }

            if let error {
                if manual {
                    DispatchQueue.main.async {
                        self.status = .failed(error.localizedDescription)
                    }
                }
                return
            }

            guard let http = response as? HTTPURLResponse else { return }
            if http.statusCode == 404 {
                self.lastCheckDate = Date()
                DispatchQueue.main.async {
                    self.availableRelease = nil
                    if manual {
                        self.status = .upToDate(version: self.currentVersion)
                    }
                }
                return
            }

            guard (200...299).contains(http.statusCode), let data else {
                if manual {
                    DispatchQueue.main.async {
                        self.status = .failed("HTTP \(http.statusCode)")
                    }
                }
                return
            }

            do {
                let decoded = try JSONDecoder().decode(GitHubReleaseResponse.self, from: data)
                self.lastCheckDate = Date()
                let latest = UpdateScheduleLogic.normalizeVersionTag(decoded.tag_name)

                if UpdateScheduleLogic.isNewerVersion(latest, than: self.currentVersion) {
                    let parsedURL = URL(string: decoded.html_url)
                    let safeURL = (parsedURL?.host == "github.com") ? parsedURL! : Self.releasesPageURL

                    let parsedAssets: [(name: String, url: URL)] = (decoded.assets ?? []).compactMap { asset in
                        guard let url = URL(string: asset.browser_download_url) else { return nil }
                        return (name: asset.name, url: url)
                    }
                    #if arch(arm64)
                    let isArm64 = true
                    #else
                    let isArm64 = false
                    #endif
                    let preferredZip = UpdateScheduleLogic.selectPreferredZipAsset(from: parsedAssets, isArm64: isArm64)

                    let release = SazzleReleaseInfo(
                        version: latest,
                        releaseURL: safeURL,
                        downloadURL: preferredZip?.url,
                        assetName: preferredZip?.name,
                        notes: decoded.body ?? ""
                    )
                    let lastPrompted = self.defaults.string(forKey: Self.lastPromptedVersionKey)

                    DispatchQueue.main.async {
                        self.availableRelease = release
                        self.status = .updateAvailable(release)
                        if manual || lastPrompted != latest {
                            self.defaults.set(latest, forKey: Self.lastPromptedVersionKey)
                            onNewReleaseFound?(release)
                        }
                    }
                } else {
                    DispatchQueue.main.async {
                        self.availableRelease = nil
                        if manual {
                            self.status = .upToDate(version: self.currentVersion)
                        }
                    }
                }
            } catch {
                if manual {
                    DispatchQueue.main.async {
                        self.status = .failed("Invalid release response")
                    }
                }
            }
        }.resume()
    }

    public func openReleaseDownload() {
        let target = availableRelease?.releaseURL ?? Self.releasesPageURL
        NSWorkspace.shared.open(target)
    }

    /// Downloads the release ZIP in-app, verifies its signature & bundle ID, swaps Sazzle.app atomically, and relaunches.
    public func installAvailableUpdate() {
        guard let release = availableRelease else { return }
        switch installState {
        case .downloading, .installing:
            return
        case .idle, .failed:
            break
        }

        guard let downloadURL = release.downloadURL else {
            openReleaseDownload()
            return
        }

        let targetApp = Bundle.main.bundleURL
        guard targetApp.pathExtension == "app",
              FileManager.default.isWritableFile(atPath: targetApp.deletingLastPathComponent().path) else {
            installState = .failed("Move Sazzle.app to Applications to update automatically.")
            return
        }

        installState = .downloading(progress: 0)

        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false

        let delegate = DownloadDelegate(
            onProgress: { [weak self] progress in
                DispatchQueue.main.async {
                    self?.installState = .downloading(progress: progress)
                }
            },
            onDownloaded: { [weak self] stagedZip, workDir in
                self?.finishInstall(from: stagedZip, workDir: workDir, targetApp: targetApp)
            },
            onError: { [weak self] message in
                DispatchQueue.main.async {
                    self?.installState = .failed(message)
                    self?.downloadSession?.invalidateAndCancel()
                    self?.downloadSession = nil
                    self?.downloadDelegate = nil
                }
            }
        )

        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        downloadDelegate = delegate
        downloadSession = session

        var request = URLRequest(url: downloadURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("Sazzle/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        session.downloadTask(with: request).resume()
    }

    /// Spawns a detached shell helper waiting for the current process to exit and reopens Sazzle cleanly.
    public static func relaunchCurrentApp() {
        let appURL = Bundle.main.bundleURL
        guard appURL.pathExtension == "app" else { return }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = [
            "-c",
            "OLD_PID=\"$1\"; TARGET_APP=\"$2\"; while kill -0 \"$OLD_PID\" 2>/dev/null; do sleep 0.1; done; /usr/bin/open -n \"$TARGET_APP\"",
            "relaunch",
            "\(ProcessInfo.processInfo.processIdentifier)",
            appURL.path
        ]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
        DispatchQueue.main.async {
            NSApp.terminate(nil)
        }
    }

    private func finishInstall(from zipURL: URL, workDir: URL, targetApp: URL) {
        DispatchQueue.main.async {
            self.installState = .installing
            self.downloadSession?.finishTasksAndInvalidate()
            self.downloadSession = nil
            self.downloadDelegate = nil
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let fm = FileManager.default
            let extractDir = workDir.appendingPathComponent("extracted", isDirectory: true)

            do {
                try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
                let dittoStatus = Self.runProcess("/usr/bin/ditto", arguments: ["-x", "-k", zipURL.path, extractDir.path])
                guard dittoStatus == 0 else {
                    throw UpdateInstallError.message("Failed to extract update archive.")
                }

                guard let newApp = Self.findAppBundle(in: extractDir) else {
                    throw UpdateInstallError.message("Update archive did not contain Sazzle.app.")
                }

                let expectedID = Bundle.main.bundleIdentifier ?? "com.sazzle.app"
                let newBundleID = Bundle(url: newApp)?.bundleIdentifier
                guard newBundleID == expectedID else {
                    throw UpdateInstallError.message("Update bundle identifier mismatch.")
                }

                let verifyStatus = Self.runProcess("/usr/bin/codesign", arguments: ["--verify", "--deep", "--strict", newApp.path])
                guard verifyStatus == 0 else {
                    throw UpdateInstallError.message("Update signature verification failed.")
                }

                let scriptURL = workDir.appendingPathComponent("apply-update.sh")
                let script = """
                #!/bin/sh
                OLD_PID="$1"
                TARGET_APP="$2"
                NEW_APP="$3"
                WORK_DIR="$4"
                BACKUP_APP="${TARGET_APP}.backup-$$"

                while kill -0 "$OLD_PID" 2>/dev/null; do
                  sleep 0.1
                done

                /usr/bin/xattr -cr "$NEW_APP" 2>/dev/null || true
                rm -rf "$BACKUP_APP"
                if mv "$TARGET_APP" "$BACKUP_APP"; then
                  if mv "$NEW_APP" "$TARGET_APP"; then
                    rm -rf "$BACKUP_APP" "$WORK_DIR"
                    /usr/bin/open "$TARGET_APP"
                    exit 0
                  else
                    mv "$BACKUP_APP" "$TARGET_APP" 2>/dev/null || true
                  fi
                fi
                rm -rf "$WORK_DIR"
                exit 1
                """
                try script.write(to: scriptURL, atomically: true, encoding: .utf8)

                let helper = Process()
                helper.executableURL = URL(fileURLWithPath: "/bin/sh")
                helper.arguments = [
                    scriptURL.path,
                    "\(ProcessInfo.processInfo.processIdentifier)",
                    targetApp.path,
                    newApp.path,
                    workDir.path
                ]
                helper.standardOutput = FileHandle.nullDevice
                helper.standardError = FileHandle.nullDevice
                try helper.run()

                DispatchQueue.main.async {
                    NSApp.terminate(nil)
                }
            } catch let err as UpdateInstallError {
                try? fm.removeItem(at: workDir)
                DispatchQueue.main.async {
                    self?.installState = .failed(err.text)
                }
            } catch {
                try? fm.removeItem(at: workDir)
                DispatchQueue.main.async {
                    self?.installState = .failed(error.localizedDescription)
                }
            }
        }
    }

    private static func runProcess(_ path: String, arguments: [String]) -> Int32 {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = arguments
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus
        } catch {
            return -1
        }
    }

    private static func findAppBundle(in root: URL) -> URL? {
        let fm = FileManager.default
        let direct = root.appendingPathComponent("Sazzle.app", isDirectory: true)
        if fm.fileExists(atPath: direct.path) {
            return direct
        }
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        for case let url as URL in enumerator {
            if url.pathExtension == "app" {
                return url
            }
        }
        return nil
    }
}

private enum UpdateInstallError: Error {
    case message(String)
    var text: String {
        switch self {
        case .message(let s): return s
        }
    }
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private let onProgress: (Double) -> Void
    private let onDownloaded: (URL, URL) -> Void
    private let onError: (String) -> Void
    private var completed = false

    init(
        onProgress: @escaping (Double) -> Void,
        onDownloaded: @escaping (URL, URL) -> Void,
        onError: @escaping (String) -> Void
    ) {
        self.onProgress = onProgress
        self.onDownloaded = onDownloaded
        self.onError = onError
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let ratio = min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        onProgress(ratio)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            completed = true
            onError("Download failed (HTTP \(http.statusCode))")
            return
        }

        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("sazzle-update-\(UUID().uuidString)", isDirectory: true)
        let stagedZip = workDir.appendingPathComponent("Sazzle-update.zip")
        do {
            try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
            try fm.moveItem(at: location, to: stagedZip)
            completed = true
            onDownloaded(stagedZip, workDir)
        } catch {
            try? fm.removeItem(at: workDir)
            completed = true
            onError(error.localizedDescription)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard !completed, let error else { return }
        completed = true
        onError(error.localizedDescription)
    }
}
