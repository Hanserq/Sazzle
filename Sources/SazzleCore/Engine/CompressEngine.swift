import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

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
    case photo, pdf, document, book, archive, animation, video, audio
}

public enum CompressEngine {
    public static func kindOf(_ url: URL) -> CompressKind? {
        if PDFEngine.isPDF(url) { return .pdf }
        let ext = url.pathExtension.lowercased()
        if ["epub"].contains(ext) { return .book }
        if ["docx", "xlsx", "pptx", "odt", "ods", "odp"].contains(ext) { return .document }
        if ["zip", "cbz"].contains(ext) { return .archive }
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
        case (.pdf, .light): return "Pictures at 200 dpi · vector text preserved"
        case (.pdf, .balanced): return "Pictures at 150 dpi · text stays searchable"
        case (.pdf, .strong): return "Pictures at 110 dpi · compact & searchable"
        case (.pdf, .extreme): return "Pictures at 72 dpi · max squeeze"
        case (.document, .light): return "Pictures at 200 dpi · text untouched"
        case (.document, .balanced): return "Pictures at 150 dpi · fine on screens"
        case (.document, .strong): return "Pictures at 110 dpi · soft when printed"
        case (.document, .extreme): return "Pictures at 72 dpi · text untouched"
        case (.book, .light): return "Pictures up to 2400 px"
        case (.book, .balanced): return "Pictures up to 1800 px"
        case (.book, .strong): return "Pictures up to 1400 px"
        case (.book, .extreme): return "Pictures up to 1000 px"
        case (.archive, .light): return "Best DEFLATE · lossless"
        case (.archive, .balanced): return "Compact images up to 1800 px"
        case (.archive, .strong): return "Compact images up to 1400 px"
        case (.archive, .extreme): return "Maximum squeeze · 1000 px"
        case (.animation, .light): return "Looks the same · every frame kept"
        case (.animation, .balanced): return "Palette quantized · fewer colors"
        case (.animation, .strong): return "Compact palette · max 480 px"
        case (.animation, .extreme): return "Max squeeze · max 320 px"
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
        ffmpegPath: String?,
        oxipngPath: String? = nil
    ) throws -> ConvertedItem {
        guard let kind = kindOf(input) else {
            throw NSError(domain: "CompressEngine", code: 1, userInfo: [NSLocalizedDescriptionKey: "\"\(input.lastPathComponent)\" cannot be compressed at a level"])
        }
        let origSize = (try? FileManager.default.attributesOfItem(atPath: input.path)[.size] as? UInt64) ?? 0
        var produced: ConvertedItem

        switch kind {
        case .photo:
            let (data, ext, changed) = try compressPhotoBytes(input: input, level: level, oxipngPath: oxipngPath)
            let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "compressed", ext: ext)
            try data.write(to: outURL, options: .atomic)
            let note = changed.map { "\($0) · \(consequence(kind: kind, level: level))" } ?? consequence(kind: kind, level: level)
            produced = ConvertedItem.file(input: input, output: outURL, note: note)

        case .pdf:
            let raw = try Data(contentsOf: input)
            let (dpi, q): (CGFloat, Int) = switch level {
            case .light: (200, 86)
            case .balanced: (150, 74)
            case .strong: (110, 60)
            case .extreme: (72, 42)
            }
            let data = try PDFEngine.compressPDFBytes(data: raw, dpi: dpi, quality: q)
            let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "compressed", ext: "pdf")
            try data.write(to: outURL, options: .atomic)
            produced = ConvertedItem.file(input: input, output: outURL, note: consequence(kind: kind, level: level))

        case .document, .book, .archive:
            let raw = try Data(contentsOf: input)
            let data = try compressPackageBytes(data: raw, level: level, oxipngPath: oxipngPath)
            let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "compressed", ext: input.pathExtension.lowercased())
            try data.write(to: outURL, options: .atomic)
            produced = ConvertedItem.file(input: input, output: outURL, note: consequence(kind: kind, level: level))

        case .animation:
            let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "compressed", ext: "gif")
            let data = try compressAnimationBytes(input: input, level: level, ffmpegPath: ffmpegPath)
            try data.write(to: outURL, options: .atomic)
            produced = ConvertedItem.file(input: input, output: outURL, note: consequence(kind: kind, level: level))

        case .video:
            let (vk, mh, ak): (Int, Int, Int) = switch level {
            case .light: (3000, 1080, 160)
            case .balanced: (1600, 1080, 128)
            case .strong: (800, 720, 96)
            case .extreme: (400, 480, 64)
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
            guard let (data, _, changed) = try? compressPhotoBytes(input: url, level: level, oxipngPath: nil) else { return nil }
            return (UInt64(data.count), changed)
        case .pdf:
            guard bytes <= 40 * 1024 * 1024, let raw = try? Data(contentsOf: url) else { return nil }
            let (dpi, q): (CGFloat, Int) = switch level {
            case .light: (200, 86); case .balanced: (150, 74); case .strong: (110, 60); case .extreme: (72, 42)
            }
            guard let out = try? PDFEngine.compressPDFBytes(data: raw, dpi: dpi, quality: q) else { return nil }
            return (UInt64(out.count), nil)
        case .document, .book, .archive:
            guard bytes <= 50 * 1024 * 1024, let raw = try? Data(contentsOf: url),
                  let out = try? compressPackageBytes(data: raw, level: level, oxipngPath: nil) else { return nil }
            return (UInt64(out.count), nil)
        case .video:
            guard let sec = MediaEngine.durationSeconds(of: url) else { return nil }
            let kbps: Double = switch level { case .light: 3160; case .balanced: 1728; case .strong: 896; case .extreme: 464 }
            return (UInt64(sec * kbps * 1000.0 / 8.0 * 1.02), url.pathExtension.lowercased() == "mp4" ? nil : "\(url.pathExtension.uppercased()) → MP4")
        case .audio:
            guard let sec = MediaEngine.durationSeconds(of: url) else { return nil }
            let kbps: Double = switch level { case .light: 160; case .balanced: 128; case .strong: 96; case .extreme: 48 }
            let ext = (url.pathExtension.lowercased() == "mp3" && ffmpegAvailable) ? "mp3" : "m4a"
            return (UInt64(sec * kbps * 1000.0 / 8.0 * 1.02), url.pathExtension.lowercased() == ext ? nil : "\(url.pathExtension.uppercased()) → \(ext.uppercased())")
        case .animation:
            let ratio: Double = switch level { case .light: 0.75; case .balanced: 0.50; case .strong: 0.35; case .extreme: 0.22 }
            return (UInt64(Double(bytes) * ratio), nil)
        }
    }

    private static func compressPhotoBytes(input: URL, level: CompressLevel, oxipngPath: String?) throws -> (Data, String, String?) {
        let decoded = try ImageEngine.decodeCGImage(at: input)
        let rule: ResizeRule = switch level {
        case .light, .balanced: .original
        case .strong: .maxEdge(1920)
        case .extreme: .maxEdge(1280)
        }
        let quality: Int = switch level {
        case .light: 88
        case .balanced: 76
        case .strong: 62
        case .extreme: 42
        }
        let resized = ImageEngine.resize(decoded, rule: rule)
        let own = ImageEngine.ownWritableExt(input)
        let alpha = ImageEngine.hasAlpha(resized)
        let oxi = oxipngPath ?? ImageEngine.findSystemTool("oxipng")

        // For lossless formats on Light, optimize natively without switching formats; otherwise race compact codecs.
        var candidates: [String] = []
        if level == .light {
            candidates = [own]
        } else if alpha {
            if ["heic", "avif"].contains(own) { candidates.append(own) }
            if ImageEngine.findSystemTool("cwebp") != nil { candidates.append("webp") }
            candidates.append("heic")
            candidates.append("png")
        } else {
            if ["heic", "avif"].contains(own) {
                candidates = [own, "jpg"]
            } else {
                candidates = (level == .strong || level == .extreme) ? ["jpg", "heic"] : ["jpg"]
            }
        }

        var bestData: Data?
        var bestExt = own
        for fmt in candidates {
            if let encoded = try? ImageEngine.encodeData(resized, format: fmt, quality: quality, oxipngPath: oxi) {
                if bestData == nil || encoded.data.count < bestData!.count {
                    bestData = encoded.data
                    bestExt = encoded.ext
                }
            }
        }
        let data = try bestData ?? ImageEngine.encodeData(resized, format: own, quality: quality, oxipngPath: oxi).data
        let changed = own.lowercased() != bestExt.lowercased() ? "\(own.uppercased()) → \(bestExt.uppercased())" : nil
        return (data, bestExt, changed)
    }

    private static func compressAnimationBytes(input: URL, level: CompressLevel, ffmpegPath: String?) throws -> Data {
        let maxEdge: Int = switch level {
        case .light: 10_000
        case .balanced: 720
        case .strong: 480
        case .extreme: 320
        }
        if let ffmpegPath {
            let maxColors: Int = switch level { case .light: 256; case .balanced: 128; case .strong: 96; case .extreme: 64 }
            let fps: Int = switch level { case .light: 24; case .balanced: 18; case .strong: 14; case .extreme: 10 }
            let tmpOut = FileManager.default.temporaryDirectory.appendingPathComponent("sazzle-gif-\(UUID().uuidString).gif")
            defer { try? FileManager.default.removeItem(at: tmpOut) }
            let vf = "fps=min(source_fps\\,\(fps)),scale='min(\(maxEdge),iw)':-1:flags=lanczos,split[s0][s1];[s0]palettegen=max_colors=\(maxColors):stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=3"
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: ffmpegPath)
            proc.arguments = ["-y", "-i", input.path, "-vf", vf, "-loop", "0", tmpOut.path]
            proc.standardOutput = Pipe()
            proc.standardError = Pipe()
            try proc.run()
            proc.waitUntilExit()
            if proc.terminationStatus == 0, let d = try? Data(contentsOf: tmpOut), !d.isEmpty {
                return d
            }
        }

        // Native multi-frame ImageIO animated GIF preservation
        guard let src = CGImageSourceCreateWithURL(input as CFURL, nil) else {
            let cg = ImageEngine.resize(try ImageEngine.decodeCGImage(at: input), rule: .maxEdge(maxEdge))
            return try ImageEngine.encodeData(cg, format: "gif", quality: 80).data
        }
        let total = CGImageSourceGetCount(src)
        guard total > 1 else {
            let cg = ImageEngine.resize(try ImageEngine.decodeCGImage(at: input), rule: .maxEdge(maxEdge))
            return try ImageEngine.encodeData(cg, format: "gif", quality: 80).data
        }

        let strideStep = (level == .extreme && total > 12) ? 2 : 1
        var keptIndices: [Int] = []
        for idx in stride(from: 0, to: total, by: strideStep) { keptIndices.append(idx) }

        let out = NSMutableData()
        let srcProps = CGImageSourceCopyProperties(src, nil) as? [CFString: Any]
        let loopCount = (srcProps?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFLoopCount] ?? 0
        let gifProps: [CFString: Any] = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: loopCount]]
        guard let dest = CGImageDestinationCreateWithData(out, UTType.gif.identifier as CFString, keptIndices.count, gifProps as CFDictionary) else {
            throw NSError(domain: "CompressEngine", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create animated GIF"])
        }

        for idx in keptIndices {
            guard let frameCG = CGImageSourceCreateImageAtIndex(src, idx, nil) else { continue }
            let resized = ImageEngine.resize(frameCG, rule: .maxEdge(maxEdge))
            let frameMeta = CGImageSourceCopyPropertiesAtIndex(src, idx, nil) as? [CFString: Any]
            let gifMeta = frameMeta?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            var delay = (gifMeta?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                ?? (gifMeta?[kCGImagePropertyGIFDelayTime] as? Double)
                ?? 0.1
            if strideStep == 2 { delay *= 2.0 }
            let perFrameProps: [CFString: Any] = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: max(0.02, delay)]]
            CGImageDestinationAddImage(dest, resized, perFrameProps as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "CompressEngine", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to finalize animated GIF"])
        }
        return out as Data
    }

    private static func compressPackageBytes(data: Data, level: CompressLevel, oxipngPath: String?) throws -> Data {
        let entries = try PureZipWriter.readEntries(from: data)
        guard !entries.isEmpty else { return data }
        let (maxEdge, q): (Int, Int) = switch level {
        case .light: (2400, 86)
        case .balanced: (1800, 76)
        case .strong: (1400, 62)
        case .extreme: (1000, 44)
        }
        let oxi = oxipngPath ?? ImageEngine.findSystemTool("oxipng")
        var rebuilt: [PureZipWriter.InMemoryEntry] = []
        for (path, entryData) in entries {
            let ext = (path as NSString).pathExtension.lowercased()
            if ["jpg", "jpeg", "png", "tiff", "tif", "bmp"].contains(ext),
               let src = CGImageSourceCreateWithData(entryData as CFData, nil),
               let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                let scaled = ImageEngine.resize(cg, rule: .maxEdge(maxEdge))
                if let outData = try? ImageEngine.encodeData(scaled, format: ext == "tif" ? "tiff" : ext, quality: q, oxipngPath: oxi).data,
                   outData.count < entryData.count {
                    rebuilt.append(PureZipWriter.InMemoryEntry(path: path, data: outData))
                    continue
                }
            }
            rebuilt.append(PureZipWriter.InMemoryEntry(path: path, data: entryData))
        }
        return try PureZipWriter.buildZipData(entries: rebuilt, password: nil)
    }
}
