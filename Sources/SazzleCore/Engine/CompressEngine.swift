import CoreGraphics
import Foundation
import ImageIO

public enum CompressLevel: String, CaseIterable {
    case light = "cmp-light"
    case balanced = "cmp-balanced"
    case strong = "cmp-strong"
    case extreme = "cmp-extreme"

    public var label: String {
        switch self {
        case .light: return "Light"
        case .balanced: return "Balanced"
        case .strong: return "Strong"
        case .extreme: return "Extreme"
        }
    }
}

public enum CompressKind {
    case photo, pdf, document, book, animation, video, audio
}

public enum CompressEngine {
    public static func kindOf(_ url: URL) -> CompressKind? {
        if PDFEngine.isPDF(url) { return .pdf }
        let ext = url.pathExtension.lowercased()
        if ["epub"].contains(ext) { return .book }
        if ["docx", "xlsx", "pptx", "odt", "ods", "odp"].contains(ext) { return .document }
        if ext == "gif" { return .animation }
        if MediaEngine.isVideoFile(url) { return .video }
        if MediaEngine.isAudioFile(url) { return .audio }
        if ImageEngine.isImageFile(url) { return .photo }
        return nil
    }

    public static func consequence(kind: CompressKind, level: CompressLevel) -> String {
        switch (kind, level) {
        case (.photo, .light): return "Looks the same"
        case (.photo, .balanced): return "Hard to tell apart"
        case (.photo, .strong): return "Fine detail softens · max 1920 px"
        case (.photo, .extreme): return "Visibly soft · max 1280 px"
        case (.pdf, .light): return "Pictures at 200 dpi · text untouched"
        case (.pdf, .balanced): return "Pictures at 150 dpi · fine on screens"
        case (.pdf, .strong): return "Pictures at 110 dpi · soft when printed"
        case (.pdf, .extreme): return "Pictures at 72 dpi · text stays sharp"
        case (.document, .light): return "Pictures at 200 dpi · text untouched"
        case (.document, .balanced): return "Pictures at 150 dpi · fine on screens"
        case (.document, .strong): return "Pictures at 110 dpi · soft when printed"
        case (.document, .extreme): return "Pictures at 72 dpi · text untouched"
        case (.book, .light): return "Pictures up to 2400 px"
        case (.book, .balanced): return "Pictures up to 1800 px"
        case (.book, .strong): return "Pictures up to 1400 px"
        case (.book, .extreme): return "Pictures up to 1000 px"
        case (.animation, .light): return "Looks the same · every frame kept"
        case (.animation, .balanced): return "Hard to tell apart · fewer colours"
        case (.animation, .strong): return "Fewer details · max 480 px"
        case (.animation, .extreme): return "Choppier · max 320 px"
        case (.video, .light): return "Looks the same · up to 1080p"
        case (.video, .balanced): return "Slightly softer · up to 1080p"
        case (.video, .strong): return "Softer · 720p"
        case (.video, .extreme): return "Blocky in motion · 480p"
        case (.audio, .light): return "Sounds the same · 160 kbps"
        case (.audio, .balanced): return "Fine for music · 128 kbps"
        case (.audio, .strong): return "Duller highs · 96 kbps"
        case (.audio, .extreme): return "Voice only · 48 kbps mono"
        }
    }

    public static func compressFile(
        input: URL,
        level: CompressLevel,
        outDir: URL?,
        ffmpegPath: String?
    ) throws -> ConvertedItem {
        guard let kind = kindOf(input) else {
            throw NSError(domain: "CompressEngine", code: 1, userInfo: [NSLocalizedDescriptionKey: "\"\(input.lastPathComponent)\" cannot be compressed at a level"])
        }
        let origSize = (try? FileManager.default.attributesOfItem(atPath: input.path)[.size] as? UInt64) ?? 0
        var produced: ConvertedItem

        switch kind {
        case .photo:
            let (data, ext, changed) = try compressPhotoBytes(input: input, level: level)
            let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "compressed", ext: ext)
            try data.write(to: outURL, options: .atomic)
            let note = changed.map { "\($0) · \(consequence(kind: kind, level: level))" } ?? consequence(kind: kind, level: level)
            produced = ConvertedItem.file(input: input, output: outURL, note: note)

        case .pdf:
            let raw = try Data(contentsOf: input)
            let (dpi, q): (CGFloat, Int) = switch level {
            case .light: (200, 88)
            case .balanced: (150, 78)
            case .strong: (110, 65)
            case .extreme: (72, 48)
            }
            let data = try PDFEngine.compressPDFBytes(data: raw, dpi: dpi, quality: q)
            let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "compressed", ext: "pdf")
            try data.write(to: outURL, options: .atomic)
            produced = ConvertedItem.file(input: input, output: outURL, note: consequence(kind: kind, level: level))

        case .document, .book:
            let raw = try Data(contentsOf: input)
            let data = try compressPackageBytes(data: raw, level: level)
            let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "compressed", ext: input.pathExtension.lowercased())
            try data.write(to: outURL, options: .atomic)
            produced = ConvertedItem.file(input: input, output: outURL, note: consequence(kind: kind, level: level))

        case .animation:
            let maxEdge: Int = switch level {
            case .light: 10_000
            case .balanced: 720
            case .strong: 480
            case .extreme: 320
            }
            let cg = ImageEngine.resize(try ImageEngine.decodeCGImage(at: input), rule: .maxEdge(maxEdge))
            let data = try ImageEngine.encodeData(cg, format: "gif", quality: 80).data
            let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "compressed", ext: "gif")
            try data.write(to: outURL, options: .atomic)
            produced = ConvertedItem.file(input: input, output: outURL, note: consequence(kind: kind, level: level))

        case .video:
            let (vk, mh, ak): (Int, Int, Int) = switch level {
            case .light: (3200, 1080, 160)
            case .balanced: (1800, 1080, 128)
            case .strong: (900, 720, 96)
            case .extreme: (450, 480, 64)
            }
            var item = try MediaEngine.compressMedia(input: input, isVideo: true, videoKbps: vk, maxHeight: mh, audioKbps: ak, mono: false, outDir: outDir, ffmpegPath: ffmpegPath)
            item = ConvertedItem(path: item.path, pages: 0, bytesBefore: origSize, bytesAfter: item.bytesAfter, note: consequence(kind: kind, level: level))
            produced = item

        case .audio:
            let (ak, mono): (Int, Bool) = switch level {
            case .light: (160, false)
            case .balanced: (128, false)
            case .strong: (96, false)
            case .extreme: (48, true)
            }
            var item = try MediaEngine.compressMedia(input: input, isVideo: false, videoKbps: 0, maxHeight: 0, audioKbps: ak, mono: mono, outDir: outDir, ffmpegPath: ffmpegPath)
            item = ConvertedItem(path: item.path, pages: 0, bytesBefore: origSize, bytesAfter: item.bytesAfter, note: consequence(kind: kind, level: level))
            produced = item
        }

        // Never return larger than original
        let outURL = URL(fileURLWithPath: produced.path)
        let afterSize = (try? FileManager.default.attributesOfItem(atPath: outURL.path)[.size] as? UInt64) ?? 0
        if origSize > 0 && (afterSize == 0 || afterSize >= origSize) {
            try? FileManager.default.removeItem(at: outURL)
            let fallbackURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "compressed", ext: input.pathExtension.lowercased())
            try FileManager.default.copyItem(at: input, to: fallbackURL)
            return ConvertedItem.file(input: input, output: fallbackURL, note: "Already compact")
        }
        return produced
    }

    // MARK: - Live Pre-Drop Estimates (Option key held)

    public static func estimateAllLevels(paths: [URL], ffmpegAvailable: Bool) -> [String: CompressEstimate] {
        let sizeOf: (URL) -> UInt64 = { (try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? UInt64) ?? 0 }
        let totalBefore = paths.reduce(0) { $0 + sizeOf($1) }
        let kinds = paths.map { kindOf($0) }
        let commonKind = kinds.first.flatMap { k in kinds.allSatisfy({ $0 == k }) ? k : nil }
        let samples = Array(paths.filter { kindOf($0) != nil }.sorted { sizeOf($0) > sizeOf($1) }.prefix(3))

        var out: [String: CompressEstimate] = [:]
        for level in CompressLevel.allCases {
            var sampleBefore: UInt64 = 0
            var sampleAfter: UInt64 = 0
            var formatChange: String?
            for url in samples {
                let b = sizeOf(url)
                if let measured = measureSingle(url: url, level: level, bytes: b, ffmpegAvailable: ffmpegAvailable) {
                    sampleBefore += b
                    sampleAfter += min(b, measured.after)
                    if formatChange == nil { formatChange = measured.changed }
                }
            }
            let after: UInt64? = sampleBefore > 0
                ? UInt64((Double(totalBefore) * (Double(sampleAfter) / Double(sampleBefore))).rounded())
                : nil
            let baseNote = commonKind.map { consequence(kind: $0, level: level) } ?? "Each file in its own way"
            let note = formatChange.map { "\($0) · \(baseNote)" } ?? baseNote
            let byBitrate = commonKind == .video || commonKind == .audio
            out[level.rawValue] = CompressEstimate(
                id: level.rawValue,
                before: totalBefore,
                after: after,
                note: note,
                approximate: samples.count < paths.count || byBitrate
            )
        }
        return out
    }

    private static func measureSingle(url: URL, level: CompressLevel, bytes: UInt64, ffmpegAvailable: Bool) -> (after: UInt64, changed: String?)? {
        guard let kind = kindOf(url) else { return nil }
        switch kind {
        case .photo:
            guard let (data, _, changed) = try? compressPhotoBytes(input: url, level: level) else { return nil }
            return (UInt64(data.count), changed)
        case .pdf:
            guard bytes <= 40 * 1024 * 1024, let raw = try? Data(contentsOf: url) else { return nil }
            let (dpi, q): (CGFloat, Int) = switch level {
            case .light: (200, 88); case .balanced: (150, 78); case .strong: (110, 65); case .extreme: (72, 48)
            }
            guard let out = try? PDFEngine.compressPDFBytes(data: raw, dpi: dpi, quality: q) else { return nil }
            return (UInt64(out.count), nil)
        case .document, .book:
            guard bytes <= 50 * 1024 * 1024, let raw = try? Data(contentsOf: url),
                  let out = try? compressPackageBytes(data: raw, level: level) else { return nil }
            return (UInt64(out.count), nil)
        case .video:
            guard let sec = MediaEngine.durationSeconds(of: url) else { return nil }
            let kbps: Double = switch level { case .light: 3360; case .balanced: 1928; case .strong: 996; case .extreme: 514 }
            return (UInt64(sec * kbps * 1000.0 / 8.0 * 1.02), url.pathExtension.lowercased() == "mp4" ? nil : "\(url.pathExtension.uppercased()) → MP4")
        case .audio:
            guard let sec = MediaEngine.durationSeconds(of: url) else { return nil }
            let kbps: Double = switch level { case .light: 160; case .balanced: 128; case .strong: 96; case .extreme: 48 }
            let ext = (url.pathExtension.lowercased() == "mp3" && ffmpegAvailable) ? "mp3" : "m4a"
            return (UInt64(sec * kbps * 1000.0 / 8.0 * 1.02), url.pathExtension.lowercased() == ext ? nil : "\(url.pathExtension.uppercased()) → \(ext.uppercased())")
        case .animation:
            return (bytes / 2, nil)
        }
    }

    private static func compressPhotoBytes(input: URL, level: CompressLevel) throws -> (Data, String, String?) {
        let decoded = try ImageEngine.decodeCGImage(at: input)
        let rule: ResizeRule = switch level {
        case .light, .balanced: .original
        case .strong: .maxEdge(1920)
        case .extreme: .maxEdge(1280)
        }
        let quality: Int = switch level {
        case .light: 90
        case .balanced: 78
        case .strong: 65
        case .extreme: 45
        }
        let resized = ImageEngine.resize(decoded, rule: rule)
        let own = ImageEngine.ownWritableExt(input)
        let alpha = ImageEngine.hasAlpha(resized)
        let targetExt: String
        if ["jpg", "jpeg", "webp", "avif", "heic"].contains(own) {
            targetExt = own
        } else if level == .light {
            targetExt = own
        } else {
            targetExt = alpha ? "webp" : "jpg"
        }
        let (data, finalExt) = try ImageEngine.encodeData(resized, format: targetExt, quality: quality)
        let changed = own.lowercased() != finalExt.lowercased() ? "\(own.uppercased()) → \(finalExt.uppercased())" : nil
        return (data, finalExt, changed)
    }

    private static func compressPackageBytes(data: Data, level: CompressLevel) throws -> Data {
        let entries = try PureZipWriter.readEntries(from: data)
        guard !entries.isEmpty else { return data }
        let (maxEdge, q): (Int, Int) = switch level {
        case .light: (2400, 88)
        case .balanced: (1800, 78)
        case .strong: (1400, 65)
        case .extreme: (1000, 48)
        }
        var rebuilt: [PureZipWriter.InMemoryEntry] = []
        for (path, entryData) in entries {
            let ext = (path as NSString).pathExtension.lowercased()
            if ["jpg", "jpeg", "png"].contains(ext),
               let src = CGImageSourceCreateWithData(entryData as CFData, nil),
               let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                let scaled = ImageEngine.resize(cg, rule: .maxEdge(maxEdge))
                let targetFmt = (ext == "png" && ImageEngine.hasAlpha(scaled)) ? "png" : (level == .light && ext == "png" ? "png" : "jpg")
                if targetFmt == ext, let outData = try? ImageEngine.encodeData(scaled, format: targetFmt, quality: q).data, outData.count < entryData.count {
                    rebuilt.append(PureZipWriter.InMemoryEntry(path: path, data: outData))
                    continue
                }
            }
            rebuilt.append(PureZipWriter.InMemoryEntry(path: path, data: entryData))
        }
        return try PureZipWriter.buildZipData(entries: rebuilt, password: nil)
    }
}
