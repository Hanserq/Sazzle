import CommonCrypto
import Compression
import Foundation
import zlib

public enum ArchiveEngine {
    public static let archiveTargets: Set<String> = [
        "zip", "7z", "tar-gz", "tar", "tar-xz", "tar-zst", "tar-bz2", "zip-lock", "7z-lock", "cbz", "extract"
    ]

    public static let archiveExtensions: Set<String> = [
        "zip", "zipx", "7z", "tar", "tgz", "gz", "txz", "xz", "tzst", "zst", "tbz2", "tbz", "bz2",
        "lz", "rar", "iso", "cab", "xar", "cpio", "deb", "cbz", "cbr", "cb7", "cbt"
    ]

    public static func isArchiveFile(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        if name.hasSuffix(".tar.gz") || name.hasSuffix(".tar.xz") || name.hasSuffix(".tar.zst") || name.hasSuffix(".tar.bz2") || name.hasSuffix(".tar.lz") {
            return true
        }
        return archiveExtensions.contains(url.pathExtension.lowercased())
    }

    public static func needsSevenZip(target: String, inputs: [URL]) -> Bool {
        if target == "7z" || target == "7z-lock" { return true }
        if target == "extract" && inputs.contains(where: { $0.pathExtension.lowercased() == "7z" || $0.pathExtension.lowercased() == "cb7" }) {
            return false // bsdtar extracts standard 7z too, only encrypted 7z needs 7zz
        }
        return false
    }

    public static func run(
        inputs: [URL],
        target: String,
        outDir: URL?,
        password: String?,
        sevenZipPath: String?
    ) throws -> ConvertedItem {
        guard let first = inputs.first else {
            throw NSError(domain: "ArchiveEngine", code: 1, userInfo: [NSLocalizedDescriptionKey: "No files dropped"])
        }

        if target == "extract" {
            return try extract(input: first, outDir: outDir, password: password, sevenZipPath: sevenZipPath)
        }

        let cleanPassword = password?.isEmpty == false ? password : nil
        if (target == "zip-lock" || target == "7z-lock") {
            guard let p = cleanPassword, p.count >= 4 else {
                throw NSError(domain: "ArchiveEngine", code: 2, userInfo: [NSLocalizedDescriptionKey: "A password needs at least 4 characters"])
            }
        }

        let allArchives = inputs.allSatisfy { isArchiveFile($0) }
        if allArchives && inputs.count == 1 && (cleanPassword != nil || !isAlready(first, target: target)) {
            return try convertArchive(input: first, target: target, outDir: outDir, password: cleanPassword, sevenZipPath: sevenZipPath)
        }

        return try pack(inputs: inputs, target: target, outDir: outDir, password: cleanPassword, sevenZipPath: sevenZipPath)
    }

    private static func isAlready(_ url: URL, target: String) -> Bool {
        let name = url.lastPathComponent.lowercased()
        switch target {
        case "zip": return name.hasSuffix(".zip")
        case "7z": return name.hasSuffix(".7z")
        case "tar": return name.hasSuffix(".tar")
        case "tar-gz": return name.hasSuffix(".tar.gz") || name.hasSuffix(".tgz")
        case "tar-xz": return name.hasSuffix(".tar.xz") || name.hasSuffix(".txz")
        case "tar-zst": return name.hasSuffix(".tar.zst") || name.hasSuffix(".tzst")
        case "tar-bz2": return name.hasSuffix(".tar.bz2") || name.hasSuffix(".tbz2") || name.hasSuffix(".tbz")
        case "cbz": return name.hasSuffix(".cbz")
        default: return false
        }
    }

    // MARK: - Pack

    public static func pack(
        inputs: [URL],
        target: String,
        outDir: URL?,
        password: String?,
        sevenZipPath: String?
    ) throws -> ConvertedItem {
        let first = inputs[0]
        let destDir = outDir ?? first.deletingLastPathComponent()
        let isDir = (try? first.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        let baseName = inputs.count > 1 ? "Archive" : (isDir ? first.lastPathComponent : first.deletingPathExtension().lastPathComponent)

        let ext = switch target {
        case "zip", "zip-lock": "zip"
        case "7z", "7z-lock": "7z"
        case "tar": "tar"
        case "tar-gz": "tar.gz"
        case "tar-xz": "tar.xz"
        case "tar-zst": "tar.zst"
        case "tar-bz2": "tar.bz2"
        case "cbz": "cbz"
        default: "zip"
        }

        let outURL = OutputPath.namedFile(in: destDir, baseName: baseName, ext: ext)
        let files = collectFiles(roots: inputs)

        switch target {
        case "zip", "cbz":
            try PureZipWriter.write(entries: files, to: outURL, password: nil)
        case "zip-lock":
            try PureZipWriter.write(entries: files, to: outURL, password: password)
        case "7z", "7z-lock":
            guard let bin = sevenZipPath else {
                throw NSError(domain: "ArchiveEngine", code: 10, userInfo: [NSLocalizedDescriptionKey: "7-Zip (7zz) engine is required to create .7z archives"])
            }
            try run7zPack(bin: bin, inputs: inputs, output: outURL, password: password)
        case "tar", "tar-gz", "tar-bz2", "tar-xz":
            try runBsdtarPack(inputs: inputs, target: target, output: outURL)
        case "tar-zst":
            try runTarZstPack(inputs: inputs, output: outURL)
        default:
            try PureZipWriter.write(entries: files, to: outURL, password: nil)
        }
        return ConvertedItem(path: outURL.path, pages: files.count, bytesBefore: nil, bytesAfter: nil, note: "\(files.count) item\(files.count == 1 ? "" : "s")")
    }

    // MARK: - Extract (with zip-slip & single-root unwrap)

    public static func extract(
        input: URL,
        outDir: URL?,
        password: String?,
        sevenZipPath: String?
    ) throws -> ConvertedItem {
        let name = input.lastPathComponent
        let destParent = outDir ?? input.deletingLastPathComponent()
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("sazzle-ext-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }

        let lower = name.lowercased()
        // Single compressed stream (.gz, .bz2, .xz, .zst, not .tar.*)
        if !lower.contains(".tar."), let singleExt = ["gz", "bz2", "xz", "zst"].first(where: { lower.hasSuffix(".\($0)") }) {
            let unpackedName = String(name.dropLast(singleExt.count + 1))
            let targetFile = OutputPath.namedFile(in: destParent, baseName: (unpackedName as NSString).deletingPathExtension, ext: (unpackedName as NSString).pathExtension)
            try decompressSingleFile(input: input, ext: singleExt, output: targetFile)
            return ConvertedItem.file(input: input, output: targetFile, note: "Decompressed")
        }

        // Handle native WinZip AES-256 (.zip / .cbz) directly without needing external tools
        if (lower.hasSuffix(".zip") || lower.hasSuffix(".cbz")), PureZipWriter.containsWinZipAES(at: input) {
            if let sevenZipPath {
                try run7zExtract(bin: sevenZipPath, archive: input, into: staging, password: password)
            } else {
                try PureZipWriter.extractWinZipAES(archive: input, into: staging, password: password)
            }
        } else if let sevenZipPath, (lower.hasSuffix(".7z") || lower.hasSuffix(".cb7") || password != nil) {
            try run7zExtract(bin: sevenZipPath, archive: input, into: staging, password: password)
        } else if lower.hasSuffix(".zip") || lower.hasSuffix(".cbz"), let password, !password.isEmpty {
            if let sevenZipPath {
                try run7zExtract(bin: sevenZipPath, archive: input, into: staging, password: password)
            } else {
                try runUnzip(archive: input, into: staging, password: password)
            }
        } else {
            do {
                try runBsdtarExtract(archive: input, into: staging)
            } catch {
                if let sevenZipPath {
                    try run7zExtract(bin: sevenZipPath, archive: input, into: staging, password: password)
                } else {
                    throw error
                }
            }
        }

        try sanitizeExtractedTree(at: staging)

        let topEntries = (try? FileManager.default.contentsOfDirectory(at: staging, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        if topEntries.count == 1 {
            let only = topEntries[0]
            let isDir = (try? only.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                let finalDir = OutputPath.namedDirectory(in: destParent, baseName: only.lastPathComponent)
                try FileManager.default.moveItem(at: only, to: finalDir)
                return ConvertedItem(path: finalDir.path, pages: 1, bytesBefore: nil, bytesAfter: nil, note: "Extracted folder")
            } else {
                let finalFile = OutputPath.namedFile(in: destParent, baseName: only.deletingPathExtension().lastPathComponent, ext: only.pathExtension)
                try FileManager.default.moveItem(at: only, to: finalFile)
                return ConvertedItem(path: finalFile.path, pages: 1, bytesBefore: nil, bytesAfter: nil, note: "Extracted file")
            }
        }

        let archiveStem = stripArchiveExt(name)
        let finalDir = OutputPath.namedDirectory(in: destParent, baseName: archiveStem)
        try FileManager.default.moveItem(at: staging, to: finalDir)
        return ConvertedItem(path: finalDir.path, pages: topEntries.count, bytesBefore: nil, bytesAfter: nil, note: "\(topEntries.count) items extracted")
    }

    private static func convertArchive(
        input: URL,
        target: String,
        outDir: URL?,
        password: String?,
        sevenZipPath: String?
    ) throws -> ConvertedItem {
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("sazzle-conv-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }

        let extracted = try extract(input: input, outDir: staging, password: password, sevenZipPath: sevenZipPath)
        let extractedURL = URL(fileURLWithPath: extracted.path)
        let isDir = (try? extractedURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        let inputsToPack: [URL]
        if isDir {
            inputsToPack = ((try? FileManager.default.contentsOfDirectory(at: extractedURL, includingPropertiesForKeys: nil)) ?? [])
        } else {
            inputsToPack = [extractedURL]
        }
        return try pack(inputs: inputsToPack.isEmpty ? [extractedURL] : inputsToPack, target: target, outDir: outDir, password: password, sevenZipPath: sevenZipPath)
    }

    // MARK: - Subprocess Runners

    private static func runBsdtarPack(inputs: [URL], target: String, output: URL) throws {
        let flag = switch target {
        case "tar-gz": "-czf"
        case "tar-bz2": "-cjf"
        case "tar-xz": "-cJf"
        default: "-cf"
        }
        let parent = inputs[0].deletingLastPathComponent()
        let names = inputs.map(\.lastPathComponent)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
        proc.currentDirectoryURL = parent
        proc.arguments = [flag, output.path, "--exclude", ".DS_Store", "--exclude", "Thumbs.db"] + names
        let err = Pipe()
        proc.standardError = err
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "bsdtar failed"
            throw NSError(domain: "ArchiveEngine", code: 20, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    private static func runTarZstPack(inputs: [URL], output: URL) throws {
        guard let zstd = ImageEngine.findSystemTool("zstd") else {
            throw NSError(domain: "ArchiveEngine", code: 21, userInfo: [NSLocalizedDescriptionKey: "Creating .tar.zst requires `zstd` (`brew install zstd`)"])
        }
        let tmpTar = FileManager.default.temporaryDirectory.appendingPathComponent("sazzle-\(UUID().uuidString).tar")
        defer { try? FileManager.default.removeItem(at: tmpTar) }
        try runBsdtarPack(inputs: inputs, target: "tar", output: tmpTar)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: zstd)
        proc.arguments = ["-q", "-19", "-T0", tmpTar.path, "-o", output.path]
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            throw NSError(domain: "ArchiveEngine", code: 22, userInfo: [NSLocalizedDescriptionKey: "zstd compression failed"])
        }
    }

    private static func runBsdtarExtract(archive: URL, into dir: URL) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
        proc.arguments = ["-xf", archive.path, "-C", dir.path]
        let err = Pipe()
        proc.standardError = err
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            if msg.lowercased().contains("passphrase") || msg.lowercased().contains("encrypted") || msg.lowercased().contains("password") {
                throw NSError(domain: "ArchiveEngine", code: 100, userInfo: [NSLocalizedDescriptionKey: "\"\(archive.lastPathComponent)\" is password-protected"])
            }
            throw NSError(domain: "ArchiveEngine", code: 23, userInfo: [NSLocalizedDescriptionKey: msg.isEmpty ? "Could not extract archive" : msg])
        }
    }

    private static func runUnzip(archive: URL, into dir: URL, password: String) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        proc.arguments = ["-q", "-P", password, archive.path, "-d", dir.path]
        let err = Pipe()
        proc.standardError = err
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            if msg.lowercased().contains("password") || proc.terminationStatus == 82 {
                throw NSError(domain: "ArchiveEngine", code: 101, userInfo: [NSLocalizedDescriptionKey: "wrong password: it didn't open the archive"])
            }
            throw NSError(domain: "ArchiveEngine", code: 24, userInfo: [NSLocalizedDescriptionKey: msg.isEmpty ? "Failed to unzip archive" : msg])
        }
    }

    private static func run7zPack(bin: String, inputs: [URL], output: URL, password: String?) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: bin)
        var args = ["a", "-t7z", "-mx=9", "-mmt=on", output.path]
        if let password, !password.isEmpty {
            args.append("-p\(password)")
            args.append("-mhe=on") // hide filenames in header
        }
        args.append(contentsOf: inputs.map(\.path))
        proc.arguments = args
        let err = Pipe()
        proc.standardOutput = Pipe()
        proc.standardError = err
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "7zz failed"
            throw NSError(domain: "ArchiveEngine", code: 25, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    private static func run7zExtract(bin: String, archive: URL, into dir: URL, password: String?) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: bin)
        var args = ["x", "-y", "-o\(dir.path)"]
        if let password, !password.isEmpty {
            args.append("-p\(password)")
        } else {
            args.append("-p") // fail immediately if password required instead of hanging stdin
        }
        args.append(archive.path)
        proc.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let msg = (String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "")
                + (String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "")
            if msg.lowercased().contains("wrong password") {
                let text = (password == nil || password?.isEmpty == true)
                    ? "\"\(archive.lastPathComponent)\" is password-protected"
                    : "wrong password: it didn't open the archive"
                throw NSError(domain: "ArchiveEngine", code: 102, userInfo: [NSLocalizedDescriptionKey: text])
            }
            if msg.lowercased().contains("encrypted") || msg.lowercased().contains("password") {
                throw NSError(domain: "ArchiveEngine", code: 103, userInfo: [NSLocalizedDescriptionKey: "\"\(archive.lastPathComponent)\" is password-protected"])
            }
            throw NSError(domain: "ArchiveEngine", code: 26, userInfo: [NSLocalizedDescriptionKey: "7-Zip extraction failed"])
        }
    }

    private static func decompressSingleFile(input: URL, ext: String, output: URL) throws {
        let tool: String = switch ext {
        case "gz": "/usr/bin/gzip"
        case "bz2": "/usr/bin/bzip2"
        case "xz": ImageEngine.findSystemTool("xz") ?? "/usr/bin/tar"
        case "zst": ImageEngine.findSystemTool("zstd") ?? ""
        default: ""
        }
        guard !tool.isEmpty, FileManager.default.isExecutableFile(atPath: tool) else {
            throw NSError(domain: "ArchiveEngine", code: 27, userInfo: [NSLocalizedDescriptionKey: "Cannot decompress .\(ext) without \(ext) tool"])
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: tool)
        proc.arguments = ["-dc", input.path]
        FileManager.default.createFile(atPath: output.path, contents: nil)
        proc.standardOutput = try FileHandle(forWritingTo: output)
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            try? FileManager.default.removeItem(at: output)
            throw NSError(domain: "ArchiveEngine", code: 28, userInfo: [NSLocalizedDescriptionKey: "Decompression failed"])
        }
    }

    private static func sanitizeExtractedTree(at root: URL) throws {
        let rootPath = root.standardizedFileURL.path
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey]) else { return }
        for case let item as URL in e {
            let vals = try? item.resourceValues(forKeys: [.isSymbolicLinkKey])
            if vals?.isSymbolicLink == true {
                let resolved = item.resolvingSymlinksInPath().standardizedFileURL.path
                if !resolved.hasPrefix(rootPath) {
                    try? FileManager.default.removeItem(at: item)
                }
            }
        }
    }

    private static func stripArchiveExt(_ name: String) -> String {
        for suffix in [".tar.gz", ".tar.xz", ".tar.zst", ".tar.bz2", ".tar.lz"] {
            if name.lowercased().hasSuffix(suffix) {
                return String(name.dropLast(suffix.count))
            }
        }
        return (name as NSString).deletingPathExtension
    }

    // MARK: - File Collector

    public struct FileEntry {
        public let relativePath: String
        public let url: URL
        public let isDirectory: Bool
    }

    public static func collectFiles(roots: [URL]) -> [FileEntry] {
        var out: [FileEntry] = []
        for root in roots {
            let isDir = (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if !isDir {
                out.append(FileEntry(relativePath: root.lastPathComponent, url: root, isDirectory: false))
                continue
            }
            let base = root.lastPathComponent
            let baseLen = root.path.count + 1
            if let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]) {
                for case let url as URL in e {
                    let name = url.lastPathComponent
                    if name == ".DS_Store" || name == "Thumbs.db" { continue }
                    let sub = url.path.count >= baseLen ? String(url.path.dropFirst(baseLen)) : name
                    let subIsDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    out.append(FileEntry(relativePath: "\(base)/\(sub)", url: url, isDirectory: subIsDir))
                }
            }
        }
        return out
    }
}

// MARK: - Pure Swift PKZIP + WinZip AES-256 Writer & Reader

public enum PureZipWriter {
    public struct InMemoryEntry {
        public let path: String
        public let data: Data
        public init(path: String, data: Data) {
            self.path = path
            self.data = data
        }
    }

    public static func write(entries: [ArchiveEngine.FileEntry], to output: URL, password: String?) throws {
        var mem: [InMemoryEntry] = []
        for e in entries where !e.isDirectory {
            let data = (try? Data(contentsOf: e.url)) ?? Data()
            mem.append(InMemoryEntry(path: e.relativePath, data: data))
        }
        let zipData = try buildZipData(entries: mem, password: password)
        try zipData.write(to: output, options: .atomic)
    }

    public static func buildZipData(entries: [InMemoryEntry], password: String?) throws -> Data {
        var out = Data()
        struct CentralRecord {
            let pathBytes: Data
            let crc: UInt32
            let compSize: UInt32
            let uncompSize: UInt32
            let method: UInt16
            let flags: UInt16
            let offset: UInt32
            let extra: Data
        }
        var central: [CentralRecord] = []

        for entry in entries {
            let offset = UInt32(out.count)
            let pathData = Data(entry.path.utf8)
            let crc = crc32(entry.data)
            let compressed = deflateRaw(entry.data)
            let useDeflate = compressed.count < entry.data.count
            let payloadRaw = useDeflate ? compressed : entry.data
            let actualMethod: UInt16 = useDeflate ? 8 : 0

            let finalPayload: Data
            let headerMethod: UInt16
            let flags: UInt16
            var extra = Data()

            if let password, !password.isEmpty {
                finalPayload = try winZipAES256Encrypt(plaintext: payloadRaw, password: password)
                headerMethod = 99 // WinZip AE-2
                flags = 0x0801 // UTF-8 + encrypted
                // WinZip AES Extra Field (0x9901): ID(2)=0x9901, len(2)=7, ver(2)=2 (AE-2), vendor(2)="AE", strength(1)=3 (256-bit), compMethod(2)
                appendLE16(&extra, 0x9901)
                appendLE16(&extra, 7)
                appendLE16(&extra, 2)
                extra.append(contentsOf: "AE".utf8)
                extra.append(3)
                appendLE16(&extra, actualMethod)
            } else {
                finalPayload = payloadRaw
                headerMethod = actualMethod
                flags = 0x0800 // UTF-8
            }

            let recordCRC: UInt32 = (password != nil && password?.isEmpty == false) ? 0 : crc // AE-2 uses 0 CRC in header

            // Local file header
            appendLE32(&out, 0x04034B50)
            appendLE16(&out, password != nil ? 51 : 20)
            appendLE16(&out, flags)
            appendLE16(&out, headerMethod)
            appendLE16(&out, 0) // mod time
            appendLE16(&out, 0x5421) // mod date
            appendLE32(&out, recordCRC)
            appendLE32(&out, UInt32(finalPayload.count))
            appendLE32(&out, UInt32(entry.data.count))
            appendLE16(&out, UInt16(pathData.count))
            appendLE16(&out, UInt16(extra.count))
            out.append(pathData)
            out.append(extra)
            out.append(finalPayload)

            central.append(CentralRecord(
                pathBytes: pathData,
                crc: recordCRC,
                compSize: UInt32(finalPayload.count),
                uncompSize: UInt32(entry.data.count),
                method: headerMethod,
                flags: flags,
                offset: offset,
                extra: extra
            ))
        }

        let cdOffset = UInt32(out.count)
        for rec in central {
            appendLE32(&out, 0x02014B50)
            appendLE16(&out, 0x0333)
            appendLE16(&out, password != nil ? 51 : 20)
            appendLE16(&out, rec.flags)
            appendLE16(&out, rec.method)
            appendLE16(&out, 0)
            appendLE16(&out, 0x5421)
            appendLE32(&out, rec.crc)
            appendLE32(&out, rec.compSize)
            appendLE32(&out, rec.uncompSize)
            appendLE16(&out, UInt16(rec.pathBytes.count))
            appendLE16(&out, UInt16(rec.extra.count))
            appendLE16(&out, 0) // comment len
            appendLE16(&out, 0) // disk
            appendLE16(&out, 0) // internal attrs
            appendLE32(&out, 0) // external attrs
            appendLE32(&out, rec.offset)
            out.append(rec.pathBytes)
            out.append(rec.extra)
        }

        let cdSize = UInt32(out.count) - cdOffset
        appendLE32(&out, 0x06054B50)
        appendLE16(&out, 0)
        appendLE16(&out, 0)
        appendLE16(&out, UInt16(central.count))
        appendLE16(&out, UInt16(central.count))
        appendLE32(&out, cdSize)
        appendLE32(&out, cdOffset)
        appendLE16(&out, 0)
        return out
    }

    public static func readEntries(from zipData: Data) throws -> [String: Data] {
        // Locate EOCD
        guard zipData.count >= 22 else { return [:] }
        var eocd = -1
        for i in stride(from: zipData.count - 22, through: max(0, zipData.count - 65557), by: -1) {
            if readLE32(zipData, i) == 0x06054B50 { eocd = i; break }
        }
        guard eocd >= 0 else { return [:] }
        let entryCount = Int(readLE16(zipData, eocd + 10))
        var ptr = Int(readLE32(zipData, eocd + 16))
        var result: [String: Data] = [:]

        for _ in 0..<entryCount {
            guard ptr + 46 <= zipData.count, readLE32(zipData, ptr) == 0x02014B50 else { break }
            let method = readLE16(zipData, ptr + 10)
            let compSize = Int(readLE32(zipData, ptr + 20))
            let uncompSize = Int(readLE32(zipData, ptr + 24))
            let nameLen = Int(readLE16(zipData, ptr + 28))
            let extraLen = Int(readLE16(zipData, ptr + 30))
            let commentLen = Int(readLE16(zipData, ptr + 32))
            let localOffset = Int(readLE32(zipData, ptr + 42))
            let nameData = zipData[(ptr + 46)..<(ptr + 46 + nameLen)]
            let name = String(data: nameData, encoding: .utf8) ?? ""
            ptr += 46 + nameLen + extraLen + commentLen

            guard localOffset + 30 <= zipData.count else { continue }
            let lNameLen = Int(readLE16(zipData, localOffset + 26))
            let lExtraLen = Int(readLE16(zipData, localOffset + 28))
            let dataStart = localOffset + 30 + lNameLen + lExtraLen
            guard dataStart + compSize <= zipData.count else { continue }
            let raw = zipData[dataStart..<(dataStart + compSize)]
            if method == 0 {
                result[name] = Data(raw)
            } else if method == 8 {
                if let inflated = inflateRaw(Data(raw), expectedSize: max(uncompSize, compSize * 4)) {
                    result[name] = inflated
                }
            }
        }
        return result
    }

    public static func containsWinZipAES(at archive: URL) -> Bool {
        guard let zipData = try? Data(contentsOf: archive, options: .mappedIfSafe),
              zipData.count >= 22 else { return false }
        var eocd = -1
        for i in stride(from: zipData.count - 22, through: max(0, zipData.count - 65557), by: -1) {
            if readLE32(zipData, i) == 0x06054B50 { eocd = i; break }
        }
        guard eocd >= 0 else { return false }
        let entryCount = Int(readLE16(zipData, eocd + 10))
        var ptr = Int(readLE32(zipData, eocd + 16))
        for _ in 0..<entryCount {
            guard ptr + 46 <= zipData.count, readLE32(zipData, ptr) == 0x02014B50 else { break }
            let method = readLE16(zipData, ptr + 10)
            if method == 99 { return true }
            let nameLen = Int(readLE16(zipData, ptr + 28))
            let extraLen = Int(readLE16(zipData, ptr + 30))
            let commentLen = Int(readLE16(zipData, ptr + 32))
            ptr += 46 + nameLen + extraLen + commentLen
        }
        return false
    }

    public static func extractWinZipAES(archive: URL, into dir: URL, password: String?) throws {
        let zipData = try Data(contentsOf: archive)
        guard zipData.count >= 22 else {
            throw NSError(domain: "ArchiveEngine", code: 30, userInfo: [NSLocalizedDescriptionKey: "Invalid ZIP archive"])
        }
        var eocd = -1
        for i in stride(from: zipData.count - 22, through: max(0, zipData.count - 65557), by: -1) {
            if readLE32(zipData, i) == 0x06054B50 { eocd = i; break }
        }
        guard eocd >= 0 else {
            throw NSError(domain: "ArchiveEngine", code: 31, userInfo: [NSLocalizedDescriptionKey: "Corrupt ZIP central directory"])
        }
        let entryCount = Int(readLE16(zipData, eocd + 10))
        var ptr = Int(readLE32(zipData, eocd + 16))
        let fm = FileManager.default
        let resolvedRoot = dir.standardizedFileURL.path

        for _ in 0..<entryCount {
            guard ptr + 46 <= zipData.count, readLE32(zipData, ptr) == 0x02014B50 else { break }
            let method = readLE16(zipData, ptr + 10)
            let compSize = Int(readLE32(zipData, ptr + 20))
            let uncompSize = Int(readLE32(zipData, ptr + 24))
            let nameLen = Int(readLE16(zipData, ptr + 28))
            let extraLen = Int(readLE16(zipData, ptr + 30))
            let commentLen = Int(readLE16(zipData, ptr + 32))
            let localOffset = Int(readLE32(zipData, ptr + 42))
            let nameData = zipData[(ptr + 46)..<(ptr + 46 + nameLen)]
            let cdExtra = (extraLen > 0 && ptr + 46 + nameLen + extraLen <= zipData.count)
                ? Data(zipData[(ptr + 46 + nameLen)..<(ptr + 46 + nameLen + extraLen)])
                : Data()
            let name = String(data: nameData, encoding: .utf8) ?? ""
            ptr += 46 + nameLen + extraLen + commentLen

            guard !name.isEmpty, !name.hasSuffix("/") else { continue }
            guard localOffset + 30 <= zipData.count else { continue }
            let lNameLen = Int(readLE16(zipData, localOffset + 26))
            let lExtraLen = Int(readLE16(zipData, localOffset + 28))
            let dataStart = localOffset + 30 + lNameLen + lExtraLen
            guard dataStart + compSize <= zipData.count else { continue }
            let lExtra = (lExtraLen > 0 && localOffset + 30 + lNameLen + lExtraLen <= zipData.count)
                ? Data(zipData[(localOffset + 30 + lNameLen)..<(localOffset + 30 + lNameLen + lExtraLen)])
                : Data()
            let raw = Data(zipData[dataStart..<(dataStart + compSize)])

            let plain: Data
            if method == 99 {
                guard let password, !password.isEmpty else {
                    throw NSError(domain: "ArchiveEngine", code: 100, userInfo: [NSLocalizedDescriptionKey: "\"\(archive.lastPathComponent)\" is password-protected"])
                }
                let aesField = parseAESExtra(lExtra) ?? parseAESExtra(cdExtra)
                let strength = aesField?.strength ?? 3
                let innerMethod = aesField?.innerMethod ?? 8
                let decrypted = try winZipAESDecrypt(payload: raw, strength: strength, password: password)
                if innerMethod == 0 {
                    plain = decrypted
                } else if innerMethod == 8 {
                    guard let inflated = inflateRaw(decrypted, expectedSize: max(uncompSize, decrypted.count * 4)) else {
                        throw NSError(domain: "ArchiveEngine", code: 32, userInfo: [NSLocalizedDescriptionKey: "Corrupt compressed entry in archive"])
                    }
                    plain = inflated
                } else {
                    throw NSError(domain: "ArchiveEngine", code: 33, userInfo: [NSLocalizedDescriptionKey: "Unsupported AES compression method \(innerMethod)"])
                }
            } else if method == 0 {
                plain = raw
            } else if method == 8 {
                guard let inflated = inflateRaw(raw, expectedSize: max(uncompSize, compSize * 4)) else {
                    throw NSError(domain: "ArchiveEngine", code: 34, userInfo: [NSLocalizedDescriptionKey: "Corrupt deflate entry in archive"])
                }
                plain = inflated
            } else {
                throw NSError(domain: "ArchiveEngine", code: 35, userInfo: [NSLocalizedDescriptionKey: "Unsupported ZIP method \(method)"])
            }

            let sanitizedParts = name.split(separator: "/").map(String.init).filter { !$0.isEmpty && $0 != "." && $0 != ".." }
            guard !sanitizedParts.isEmpty else { continue }
            var dest = dir
            for comp in sanitizedParts { dest.appendPathComponent(comp) }
            guard dest.standardizedFileURL.path.hasPrefix(resolvedRoot + "/") else {
                throw NSError(domain: "ArchiveEngine", code: 36, userInfo: [NSLocalizedDescriptionKey: "Blocked unsafe archive path: \(name)"])
            }
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try plain.write(to: dest, options: .atomic)
        }
    }

    private static func parseAESExtra(_ extra: Data) -> (strength: UInt8, innerMethod: UInt16)? {
        var i = 0
        while i + 4 <= extra.count {
            let tag = readLE16(extra, i)
            let len = Int(readLE16(extra, i + 2))
            if i + 4 + len <= extra.count, tag == 0x9901, len >= 7 {
                let strength = extra[i + 8]
                let inner = readLE16(extra, i + 9)
                return (strength, inner)
            }
            i += 4 + len
        }
        return nil
    }

    private static func winZipAESDecrypt(payload: Data, strength: UInt8, password: String) throws -> Data {
        let keyLen: Int
        let saltLen: Int
        switch strength {
        case 1: keyLen = 16; saltLen = 8
        case 2: keyLen = 24; saltLen = 12
        default: keyLen = 32; saltLen = 16
        }
        guard payload.count >= saltLen + 2 + 10 else {
            throw NSError(domain: "ArchiveEngine", code: 37, userInfo: [NSLocalizedDescriptionKey: "Truncated encrypted archive entry"])
        }
        let salt = Array(payload[0..<saltLen])
        let verifier = Array(payload[saltLen..<(saltLen + 2)])
        let ciphertext = payload[(saltLen + 2)..<(payload.count - 10)]
        let expectedMac = Array(payload[(payload.count - 10)..<payload.count])

        let pwdBytes = Array(password.utf8)
        let derivedLen = keyLen * 2 + 2
        var derived = [UInt8](repeating: 0, count: derivedLen)
        let rc = pwdBytes.withUnsafeBytes { pPtr in
            salt.withUnsafeBytes { sPtr in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    pPtr.bindMemory(to: Int8.self).baseAddress, pwdBytes.count,
                    sPtr.bindMemory(to: UInt8.self).baseAddress, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1),
                    1000,
                    &derived, derivedLen
                )
            }
        }
        guard rc == kCCSuccess else {
            throw NSError(domain: "ArchiveEngine", code: 38, userInfo: [NSLocalizedDescriptionKey: "Key derivation failed"])
        }
        let aesKey = Array(derived[0..<keyLen])
        let hmacKey = Array(derived[keyLen..<(keyLen * 2)])
        let derivedVerifier = Array(derived[(keyLen * 2)..<(keyLen * 2 + 2)])
        guard derivedVerifier == verifier else {
            throw NSError(domain: "ArchiveEngine", code: 101, userInfo: [NSLocalizedDescriptionKey: "wrong password: it didn't open the archive"])
        }

        var mac = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        hmacKey.withUnsafeBytes { kPtr in
            ciphertext.withUnsafeBytes { cPtr in
                CCHmac(CCHmacAlgorithm(kCCHmacAlgSHA1), kPtr.baseAddress, hmacKey.count, cPtr.baseAddress, ciphertext.count, &mac)
            }
        }
        guard Array(mac[0..<10]) == expectedMac else {
            throw NSError(domain: "ArchiveEngine", code: 101, userInfo: [NSLocalizedDescriptionKey: "wrong password: it didn't open the archive"])
        }

        var decrypted = Data(capacity: ciphertext.count)
        var counter: UInt64 = 1
        var blockIn = [UInt8](repeating: 0, count: 16)
        var blockOut = [UInt8](repeating: 0, count: 16)
        ciphertext.withUnsafeBytes { rawPtr in
            let bytes = rawPtr.bindMemory(to: UInt8.self)
            var offset = 0
            while offset < bytes.count {
                var c = counter.littleEndian
                withUnsafeBytes(of: &c) { cBytes in
                    for k in 0..<8 { blockIn[k] = cBytes[k] }
                    for k in 8..<16 { blockIn[k] = 0 }
                }
                var outLen = 0
                CCCrypt(
                    CCOperation(kCCEncrypt),
                    CCAlgorithm(kCCAlgorithmAES),
                    CCOptions(kCCOptionECBMode),
                    aesKey, keyLen,
                    nil,
                    blockIn, 16,
                    &blockOut, 16,
                    &outLen
                )
                let take = min(16, bytes.count - offset)
                for j in 0..<take {
                    decrypted.append(bytes[offset + j] ^ blockOut[j])
                }
                offset += take
                counter += 1
            }
        }
        return decrypted
    }

    private static func winZipAES256Encrypt(plaintext: Data, password: String) throws -> Data {
        var salt = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, 16, &salt)
        let pwdBytes = Array(password.utf8)
        // PBKDF2-HMAC-SHA1: 32 bytes AES key + 32 bytes HMAC key + 2 bytes password verifier = 66 bytes
        var derived = [UInt8](repeating: 0, count: 66)
        let rc = pwdBytes.withUnsafeBytes { pPtr in
            salt.withUnsafeBytes { sPtr in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    pPtr.bindMemory(to: Int8.self).baseAddress, pwdBytes.count,
                    sPtr.bindMemory(to: UInt8.self).baseAddress, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1),
                    1000,
                    &derived, 66
                )
            }
        }
        guard rc == kCCSuccess else {
            throw NSError(domain: "PureZipWriter", code: 1, userInfo: [NSLocalizedDescriptionKey: "Key derivation failed"])
        }
        let aesKey = Array(derived[0..<32])
        let hmacKey = Array(derived[32..<64])
        let verifier = Array(derived[64..<66])

        // AES-256 CTR with little-endian 16-byte counter starting at 1
        var encrypted = Data(capacity: plaintext.count)
        var counter: UInt64 = 1
        var blockIn = [UInt8](repeating: 0, count: 16)
        var blockOut = [UInt8](repeating: 0, count: 16)

        plaintext.withUnsafeBytes { rawPtr in
            let bytes = rawPtr.bindMemory(to: UInt8.self)
            var offset = 0
            while offset < bytes.count {
                var c = counter.littleEndian
                withUnsafeBytes(of: &c) { cBytes in
                    for k in 0..<8 { blockIn[k] = cBytes[k] }
                    for k in 8..<16 { blockIn[k] = 0 }
                }
                var outLen = 0
                CCCrypt(
                    CCOperation(kCCEncrypt),
                    CCAlgorithm(kCCAlgorithmAES),
                    CCOptions(kCCOptionECBMode),
                    aesKey, 32,
                    nil,
                    blockIn, 16,
                    &blockOut, 16,
                    &outLen
                )
                let take = min(16, bytes.count - offset)
                for j in 0..<take {
                    encrypted.append(bytes[offset + j] ^ blockOut[j])
                }
                offset += take
                counter += 1
            }
        }

        // HMAC-SHA1-80 (10 bytes)
        var mac = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        hmacKey.withUnsafeBytes { kPtr in
            encrypted.withUnsafeBytes { ePtr in
                CCHmac(CCHmacAlgorithm(kCCHmacAlgSHA1), kPtr.baseAddress, hmacKey.count, ePtr.baseAddress, encrypted.count, &mac)
            }
        }

        var out = Data(salt)
        out.append(contentsOf: verifier)
        out.append(encrypted)
        out.append(contentsOf: mac[0..<10])
        return out
    }

    public static func deflateRaw(_ data: Data) -> Data {
        guard !data.isEmpty else { return Data() }
        var stream = z_stream()
        let initStatus = deflateInit2_(
            &stream,
            Z_BEST_COMPRESSION,
            Z_DEFLATED,
            -MAX_WBITS,
            9,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        if initStatus == Z_OK {
            defer { deflateEnd(&stream) }
            let bound = Int(deflateBound(&stream, uLong(data.count)))
            var out = [UInt8](repeating: 0, count: max(64, bound))
            let ok: Bool = data.withUnsafeBytes { src in
                guard let inPtr = src.baseAddress?.assumingMemoryBound(to: Bytef.self) else { return false }
                stream.next_in = UnsafeMutablePointer(mutating: inPtr)
                stream.avail_in = uInt(data.count)
                return out.withUnsafeMutableBufferPointer { dst in
                    stream.next_out = dst.baseAddress
                    stream.avail_out = uInt(dst.count)
                    return deflate(&stream, Z_FINISH) == Z_STREAM_END
                }
            }
            if ok && stream.total_out > 0 && Int(stream.total_out) < data.count {
                return Data(out.prefix(Int(stream.total_out)))
            }
        }
        let cap = max(64, data.count + 64)
        var dst = [UInt8](repeating: 0, count: cap)
        let written = data.withUnsafeBytes { src -> Int in
            guard let base = src.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
            return compression_encode_buffer(&dst, cap, base, data.count, nil, COMPRESSION_ZLIB)
        }
        guard written > 0 else { return data }
        return Data(dst.prefix(written))
    }

    public static func inflateRaw(_ data: Data, expectedSize: Int) -> Data? {
        guard !data.isEmpty else { return Data() }
        var cap = max(expectedSize + 64, data.count * 8)
        for _ in 0..<4 {
            var dst = [UInt8](repeating: 0, count: cap)
            let read = data.withUnsafeBytes { src -> Int in
                guard let base = src.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
                return compression_decode_buffer(&dst, cap, base, data.count, nil, COMPRESSION_ZLIB)
            }
            if read > 0 && read < cap {
                return Data(dst.prefix(read))
            }
            cap *= 4
        }
        return nil
    }

    private static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1) }
        return c
    }

    public static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for b in data {
            crc = crcTable[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    private static func appendLE16(_ d: inout Data, _ v: UInt16) {
        var le = v.littleEndian; d.append(Data(bytes: &le, count: 2))
    }
    private static func appendLE32(_ d: inout Data, _ v: UInt32) {
        var le = v.littleEndian; d.append(Data(bytes: &le, count: 4))
    }
    private static func readLE16(_ d: Data, _ o: Int) -> UInt16 {
        UInt16(d[o]) | (UInt16(d[o + 1]) << 8)
    }
    private static func readLE32(_ d: Data, _ o: Int) -> UInt32 {
        UInt32(d[o]) | (UInt32(d[o + 1]) << 8) | (UInt32(d[o + 2]) << 16) | (UInt32(d[o + 3]) << 24)
    }
}
