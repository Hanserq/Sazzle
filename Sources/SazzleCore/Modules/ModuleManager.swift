import CryptoKit
import Foundation

public enum ModuleInstallState: Equatable {
    case notInstalled
    case systemInstalled(path: String)
    case downloaded(bytes: Int64)
    case downloading(progress: Double, label: String)
    case error(String)

    public var isReady: Bool {
        switch self {
        case .systemInstalled, .downloaded: return true
        default: return false
        }
    }
}

public struct PendingModulePrompt: Identifiable {
    public let id = UUID()
    public let moduleId: ModuleId
    public let actionLabel: String
    public let completion: (Bool) -> Void // true = proceed (downloaded or fallback), false = cancel
    public let allowFallback: Bool
    public var didChooseFallback: Bool = false
}

@MainActor
public final class ModuleManager: ObservableObject {
    @Published public private(set) var states: [ModuleId: ModuleInstallState] = [:]
    @Published public var activePrompt: PendingModulePrompt?

    public nonisolated let modelsDir: URL
    private let toolsDir: URL
    private let sessionConfiguration: URLSessionConfiguration
    private var downloadTokens: [ModuleId: UUID] = [:]

    public init(
        modelsDir: URL = AppPaths.modelsDir,
        toolsDir: URL = AppPaths.toolsDir,
        sessionConfiguration: URLSessionConfiguration = .default
    ) {
        self.modelsDir = modelsDir
        self.toolsDir = toolsDir
        self.sessionConfiguration = sessionConfiguration
        refreshAll()
    }

    public func refreshAll() {
        for spec in ModuleCatalog.all {
            states[spec.id] = computeState(for: spec)
        }
    }

    public func isReady(_ id: ModuleId) -> Bool {
        states[id]?.isReady ?? false
    }

    public var totalDownloadedBytes: Int64 {
        var total: Int64 = 0
        for state in states.values {
            if case .downloaded(let bytes) = state { total += bytes }
        }
        return total
    }

    public func findSystemBinary(names: [String]) -> String? {
        let searchDirs = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
        ]
        for name in names {
            for dir in searchDirs {
                let candidate = "\(dir)/\(name)"
                if FileManager.default.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    public func binaryPath(for id: ModuleId) -> String? {
        let spec = ModuleCatalog.spec(id)
        if case .binary(let execName) = spec.storageKind {
            let local = toolsDir.appendingPathComponent(id.rawValue).appendingPathComponent(execName)
            if FileManager.default.isExecutableFile(atPath: local.path) {
                return local.path
            }
        }
        return findSystemBinary(names: spec.systemBinaryNames)
    }

    public func modelURL(_ relative: String) -> URL? {
        let url = modelsDir.appendingPathComponent(relative)
        if relative.hasSuffix(".mlmodelc") {
            let ok = FileManager.default.fileExists(atPath: url.appendingPathComponent("coremldata.bin").path)
            return ok ? url : nil
        }
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func computeState(for spec: ServiceModuleSpec, ignoreInProgress: Bool = false) -> ModuleInstallState {
        if !ignoreInProgress, case .downloading = states[spec.id] {
            return states[spec.id]!
        }
        switch spec.storageKind {
        case .models:
            var totalBytes: Int64 = 0
            for artifact in spec.requiredArtifacts {
                if let single = artifact.singleFileName {
                    let fileURL = modelsDir.appendingPathComponent(single)
                    guard FileManager.default.fileExists(atPath: fileURL.path) else {
                        return .notInstalled
                    }
                    totalBytes += directoryOrFileSize(fileURL)
                } else {
                    for entry in artifact.extractMembers {
                        let entryURL = modelsDir.appendingPathComponent(entry)
                        guard FileManager.default.fileExists(atPath: entryURL.path) else {
                            return .notInstalled
                        }
                        totalBytes += directoryOrFileSize(entryURL)
                    }
                }
            }
            return .downloaded(bytes: totalBytes)

        case .binary(let execName):
            let localDir = toolsDir.appendingPathComponent(spec.id.rawValue)
            let localBin = localDir.appendingPathComponent(execName)
            if FileManager.default.isExecutableFile(atPath: localBin.path) {
                return .downloaded(bytes: directoryOrFileSize(localDir))
            }
            if let sys = findSystemBinary(names: spec.systemBinaryNames) {
                return .systemInstalled(path: sys)
            }
            return .notInstalled
        }
    }

    public func ensureModuleOrPrompt(
        _ id: ModuleId,
        actionLabel: String,
        allowFallback: Bool = false
    ) async -> (ready: Bool, usedFallback: Bool) {
        refreshAll()
        if isReady(id) { return (true, false) }

        return await withCheckedContinuation { continuation in
            self.activePrompt = PendingModulePrompt(
                moduleId: id,
                actionLabel: actionLabel,
                completion: { [weak self] proceed in
                    let usedFallback = self?.activePrompt?.didChooseFallback ?? false
                    self?.activePrompt = nil
                    continuation.resume(returning: (proceed, usedFallback))
                },
                allowFallback: allowFallback
            )
        }
    }

    public func download(_ id: ModuleId) async -> Bool {
        if case .downloading = states[id] {
            return false
        }
        let spec = ModuleCatalog.spec(id)
        let token = UUID()
        downloadTokens[id] = token
        defer {
            if downloadTokens[id] == token {
                downloadTokens[id] = nil
            }
        }
        states[id] = .downloading(progress: 0.02, label: "Starting download…")
        do {
            try FileManager.default.createDirectory(at: modelsDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: toolsDir, withIntermediateDirectories: true)

            let total = Double(max(spec.requiredArtifacts.count, 1))
            for (index, artifact) in spec.requiredArtifacts.enumerated() {
                let prefix = Double(index) / total
                states[id] = .downloading(progress: max(0.04, prefix), label: "Fetching \(index + 1)/\(spec.requiredArtifacts.count)…")
                try await fetchAndInstall(
                    spec: spec,
                    artifact: artifact,
                    onProgress: { [weak self] frac in
                        let downloadSlice = frac * 0.88
                        Task { @MainActor in
                            guard let self, self.downloadTokens[id] == token else { return }
                            let overall = min(0.99, prefix + downloadSlice / total)
                            let pct = min(99, max(1, Int((overall * 100).rounded())))
                            self.states[id] = .downloading(progress: overall, label: "Downloading \(pct)%…")
                        }
                    },
                    onStage: { [weak self] stageLabel in
                        Task { @MainActor in
                            guard let self, self.downloadTokens[id] == token else { return }
                            let overall = min(0.99, prefix + 0.93 / total)
                            self.states[id] = .downloading(progress: overall, label: stageLabel)
                        }
                    }
                )
            }
            downloadTokens[id] = nil
            let verifiedState = computeState(for: spec, ignoreInProgress: true)
            if verifiedState.isReady {
                states[id] = verifiedState
                return true
            } else {
                states[id] = .error("Install finished, but files could not be verified on disk.")
                return false
            }
        } catch {
            downloadTokens[id] = nil
            states[id] = .error(error.localizedDescription)
            return false
        }
    }

    public func remove(_ id: ModuleId) {
        downloadTokens[id] = nil
        let spec = ModuleCatalog.spec(id)
        switch spec.storageKind {
        case .models:
            for artifact in spec.requiredArtifacts {
                if let single = artifact.singleFileName {
                    try? FileManager.default.removeItem(at: modelsDir.appendingPathComponent(single))
                } else {
                    for entry in artifact.extractMembers {
                        try? FileManager.default.removeItem(at: modelsDir.appendingPathComponent(entry))
                    }
                }
            }
        case .binary:
            let localDir = toolsDir.appendingPathComponent(id.rawValue)
            try? FileManager.default.removeItem(at: localDir)
        }
        states[id] = computeState(for: spec, ignoreInProgress: true)
    }

    private func fetchAndInstall(
        spec: ServiceModuleSpec,
        artifact: PinnedArtifact,
        onProgress: @escaping @Sendable (Double) -> Void,
        onStage: @escaping @Sendable (String) -> Void
    ) async throws {
        guard let url = URL(string: artifact.url), url.scheme == "https" else {
            throw NSError(domain: "SazzleModules", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid module URL"])
        }

        let (tempURL, response) = try await downloadFileWithProgress(
            url: url,
            maxBytes: artifact.maxBytes,
            sessionConfiguration: sessionConfiguration,
            onProgress: onProgress
        )
        defer { try? FileManager.default.removeItem(at: tempURL) }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(domain: "SazzleModules", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
        }

        let fileSize = (try? FileManager.default.attributesOfItem(atPath: tempURL.path)[.size] as? Int64) ?? 0
        if fileSize > artifact.maxBytes || fileSize == 0 {
            throw NSError(domain: "SazzleModules", code: 2, userInfo: [NSLocalizedDescriptionKey: "Unexpected download size (\(fileSize) bytes)"])
        }

        onStage("Verifying & installing…")

        let modelsDir = self.modelsDir
        let toolsDir = self.toolsDir
        try await Task.detached(priority: .userInitiated) {
            try Self.verifyAndInstallArtifact(
                tempURL: tempURL,
                spec: spec,
                artifact: artifact,
                modelsDir: modelsDir,
                toolsDir: toolsDir
            )
        }.value
    }

    private nonisolated static func verifyAndInstallArtifact(
        tempURL: URL,
        spec: ServiceModuleSpec,
        artifact: PinnedArtifact,
        modelsDir: URL,
        toolsDir: URL
    ) throws {
        if let expectedHash = artifact.archiveSHA256 {
            let actual = try sha256Hex(fileURL: tempURL)
            if actual != expectedHash {
                throw NSError(domain: "SazzleModules", code: 3, userInfo: [NSLocalizedDescriptionKey: "SHA-256 verification failed"])
            }
        }

        if let singleName = artifact.singleFileName {
            let dest = modelsDir.appendingPathComponent(singleName)
            let partial = modelsDir.appendingPathComponent("\(singleName).partial")
            try? FileManager.default.removeItem(at: partial)
            try FileManager.default.copyItem(at: tempURL, to: partial)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: partial, to: dest)
            return
        }

        let work = FileManager.default.temporaryDirectory.appendingPathComponent("sazzle-mod-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        if artifact.url.lowercased().hasSuffix(".zip") {
            try runUnzip(archive: tempURL, into: work)
        } else {
            try runTarExtract(archive: tempURL, into: work)
        }

        switch spec.storageKind {
        case .models:
            for (relPath, hash) in artifact.expectedFiles {
                let file = work.appendingPathComponent(relPath)
                let actual = try sha256Hex(fileURL: file)
                if actual != hash {
                    throw NSError(domain: "SazzleModules", code: 4, userInfo: [NSLocalizedDescriptionKey: "Extracted file hash mismatch: \(relPath)"])
                }
            }
            for entry in artifact.extractMembers {
                let src = findEntry(named: entry, inside: work)
                guard let src, FileManager.default.fileExists(atPath: src.path) else {
                    throw NSError(domain: "SazzleModules", code: 5, userInfo: [NSLocalizedDescriptionKey: "Missing expected entry: \(entry)"])
                }
                let dest = modelsDir.appendingPathComponent(entry)
                let partial = modelsDir.appendingPathComponent("\(entry).partial")
                try? FileManager.default.removeItem(at: partial)
                try FileManager.default.copyItem(at: src, to: partial)
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: partial, to: dest)
            }

        case .binary(let execName):
            guard let foundBin = findExecutable(named: execName, inside: work) else {
                throw NSError(domain: "SazzleModules", code: 6, userInfo: [NSLocalizedDescriptionKey: "Executable '\(execName)' not found in archive"])
            }
            let destDir = toolsDir.appendingPathComponent(spec.id.rawValue)
            try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
            let destBin = destDir.appendingPathComponent(execName)
            let partialBin = destDir.appendingPathComponent("\(execName).partial")
            try? FileManager.default.removeItem(at: partialBin)
            try FileManager.default.copyItem(at: foundBin, to: partialBin)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: partialBin.path)
            try? FileManager.default.removeItem(at: destBin)
            try FileManager.default.moveItem(at: partialBin, to: destBin)
        }
    }

    private nonisolated static func findEntry(named entry: String, inside dir: URL) -> URL? {
        let direct = dir.appendingPathComponent(entry)
        if FileManager.default.fileExists(atPath: direct.path) {
            return direct
        }
        guard let children = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return nil
        }
        for child in children {
            let nested = child.appendingPathComponent(entry)
            if FileManager.default.fileExists(atPath: nested.path) {
                return nested
            }
        }
        return nil
    }

    private nonisolated static func findExecutable(named name: String, inside dir: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey]) else { return nil }
        for case let url as URL in enumerator {
            if url.lastPathComponent == name {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue {
                    return url
                }
            }
        }
        return nil
    }

    private nonisolated static func runTarExtract(archive: URL, into dir: URL) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        proc.arguments = ["-xf", archive.path, "-C", dir.path]
        let errPipe = Pipe()
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let msg = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "tar failed"
            throw NSError(domain: "SazzleModules", code: 7, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    private nonisolated static func runUnzip(archive: URL, into dir: URL) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = ["-xk", archive.path, dir.path]
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            throw NSError(domain: "SazzleModules", code: 8, userInfo: [NSLocalizedDescriptionKey: "Failed to unpack zip archive"])
        }
    }

    private nonisolated static func sha256Hex(fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = handle.readData(ofLength: 1024 * 1024)
            if chunk.isEmpty { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func directoryOrFileSize(_ url: URL) -> Int64 {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            return (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        }
        var total: Int64 = 0
        if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) {
            for case let item as URL in e {
                if let vals = try? item.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                   vals.isRegularFile == true {
                    total += Int64(vals.fileSize ?? 0)
                }
            }
        }
        return total
    }

    private func downloadFileWithProgress(
        url: URL,
        maxBytes: Int64,
        sessionConfiguration: URLSessionConfiguration,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> (URL, URLResponse) {
        final class Delegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
            let onProgress: @Sendable (Double) -> Void
            let maxBytes: Int64
            private let lock = NSLock()
            private var continuation: CheckedContinuation<(URL, URLResponse), Error>?

            init(maxBytes: Int64, onProgress: @escaping @Sendable (Double) -> Void) {
                self.maxBytes = maxBytes
                self.onProgress = onProgress
            }

            func setContinuation(_ cont: CheckedContinuation<(URL, URLResponse), Error>) {
                lock.lock()
                continuation = cont
                lock.unlock()
            }

            private func finish(returning value: (URL, URLResponse)) {
                lock.lock()
                let cont = continuation
                continuation = nil
                lock.unlock()
                cont?.resume(returning: value)
            }

            private func finish(throwing error: Error) {
                lock.lock()
                let cont = continuation
                continuation = nil
                lock.unlock()
                cont?.resume(throwing: error)
            }

            func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
                if totalBytesWritten > maxBytes {
                    downloadTask.cancel()
                    return
                }
                if totalBytesExpectedToWrite > 0 {
                    onProgress(min(1.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
                }
            }

            func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
                let nameHint = downloadTask.originalRequest?.url?.lastPathComponent ?? "artifact.bin"
                let copyURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("sazzle-dl-\(UUID().uuidString)-\(nameHint)")
                do {
                    try FileManager.default.copyItem(at: location, to: copyURL)
                    guard let resp = downloadTask.response else {
                        try? FileManager.default.removeItem(at: copyURL)
                        throw NSError(domain: "SazzleModules", code: -1, userInfo: [NSLocalizedDescriptionKey: "Missing URL response"])
                    }
                    finish(returning: (copyURL, resp))
                } catch {
                    finish(throwing: error)
                }
            }

            func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
                if let error {
                    finish(throwing: error)
                }
            }
        }

        let delegate = Delegate(maxBytes: maxBytes, onProgress: onProgress)
        let session = URLSession(configuration: sessionConfiguration, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withCheckedThrowingContinuation { cont in
            delegate.setContinuation(cont)
            session.downloadTask(with: url).resume()
        }
    }
}
