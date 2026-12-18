import Foundation

public final class ConversionCancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

public enum ConversionPipeline {
    public static func requiredModule(for target: String, inputs: [URL], moduleManager: ModuleManager) async -> ModuleId? {
        if UpscaleColorizeEngine.upscaleTargets.contains(target) {
            return UpscaleColorizeEngine.requiredModule(for: target)
        }
        if VideoUpscaleEngine.videoUpscaleTargets.contains(target) {
            return VideoUpscaleEngine.requiredModule(for: target, modelsDir: moduleManager.modelsDir)
        }
        if TranscribeSubtitleEngine.transcribeTargets.contains(target) {
            let allSubtitles = !inputs.isEmpty && inputs.allSatisfy { TranscribeSubtitleEngine.isSubtitleFile($0) }
            if !allSubtitles {
                return .whisperTranscribe
            }
        }
        if MediaEngine.isMediaTarget(target) && inputs.contains(where: { MediaEngine.requiresFFmpeg(target: target, input: $0) }) {
            return .ffmpegMedia
        }
        if ArchiveEngine.needsSevenZip(target: target, inputs: inputs) {
            return .sevenZipArchive
        }
        return nil
    }

    public static func convertBatch(
        paths: [String],
        target: String,
        toDownloads: Bool,
        preset: String?,
        password: String?,
        watermarkText: String?,
        options: ConversionOptions,
        moduleManager: ModuleManager,
        useFallbackForModule: Bool,
        cancelToken: ConversionCancelToken? = nil,
        onProgress: @escaping @Sendable (ConversionProgress) -> Void
    ) async -> BatchResult {
        let urls = paths.map { URL(fileURLWithPath: $0) }
        let outDir: URL? = toDownloads ? AppPaths.downloadsDir : nil
        let suffix = switch preset {
        case "compress": "compressed"
        case .some: "resized"
        case .none: "converted"
        }

        let ffmpegPath = await moduleManager.binaryPath(for: .ffmpegMedia)
        let sevenZipPath = await moduleManager.binaryPath(for: .sevenZipArchive)
        let typstPath = await moduleManager.binaryPath(for: .typstTypesetter)
        let oxipngPath = await moduleManager.binaryPath(for: .oxipngOptimizer)
        let whisperCLIPath = await moduleManager.findSystemBinary(names: ["whisper-cli"])
        let whisperModel = await moduleManager.modelURL("whisper-small.bin")
        let whisperVAD = await moduleManager.modelURL("whisper-vad.bin")

        OutputPath.beginBatch()
        defer { OutputPath.endBatch() }

        return await Task.detached(priority: .userInitiated) {
            var batch = BatchResult()

            if cancelToken?.isCancelled == true { return batch }
            if target == "copy-folder", let first = urls.first {
                let parent = outDir ?? first.deletingLastPathComponent()
                let folder = OutputPath.namedDirectory(in: parent, baseName: "Sazzle Files")
                let destination = folder.resolvingSymlinksInPath().standardizedFileURL.path
                guard !urls.contains(where: { destination.hasPrefix($0.resolvingSymlinksInPath().standardizedFileURL.path + "/") }) else {
                    batch.errors.append("Choose a destination outside the selected folders.")
                    return batch
                }
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                } catch {
                    batch.errors.append(error.localizedDescription)
                    return batch
                }
                var copied = 0
                for (i, url) in urls.enumerated() {
                    if cancelToken?.isCancelled == true { break }
                    let name = url.lastPathComponent as NSString
                    let output = OutputPath.namedFile(in: folder, baseName: name.deletingPathExtension, ext: name.pathExtension)
                    do {
                        try FileManager.default.copyItem(at: url, to: output)
                        copied += 1
                    } catch {
                        batch.errors.append("\(name): \(error.localizedDescription)")
                    }
                    onProgress(ConversionProgress(done: i + 1, total: urls.count, unit: "file"))
                }
                if copied > 0 {
                    batch.outputs = [folder.path]
                    batch.note = "Copied \(copied) items to \(folder.lastPathComponent)"
                }
                return batch
            }

            // Multi-file merge or pack targets
            if ArchiveEngine.archiveTargets.contains(target) {
                onProgress(ConversionProgress(done: 0, total: 1, unit: "step"))
                do {
                    let item = try ArchiveEngine.run(inputs: urls, target: target, outDir: outDir, password: password, sevenZipPath: sevenZipPath)
                    batch.outputs.append(item.path)
                    batch.note = item.note
                    if let b = item.bytesBefore, let a = item.bytesAfter { batch.bytesBefore += b; batch.bytesAfter += a }
                } catch {
                    batch.errors.append(error.localizedDescription)
                }
                onProgress(ConversionProgress(done: 1, total: 1, unit: "step"))
                return batch
            }

            let allImages = !urls.isEmpty && urls.allSatisfy { ImageEngine.isImageFile($0) }
            if target == "pdf" && urls.count > 1 && urls.allSatisfy({ PDFEngine.isPDF($0) || ImageEngine.isImageFile($0) }) {
                do {
                    let item = try PDFEngine.mergeToPDF(inputs: urls, outDir: outDir, options: options)
                    batch.outputs.append(item.path)
                    batch.pages += item.pages
                    batch.note = item.note
                } catch {
                    batch.errors.append(error.localizedDescription)
                }
                onProgress(ConversionProgress(done: 1, total: 1, unit: "file"))
                return batch
            }

            if target == "gif-anim" && allImages {
                do {
                    let item = try ImageEngine.mergeToAnimatedGIF(inputs: urls, outDir: outDir, options: options)
                    batch.outputs.append(item.path)
                    batch.note = item.note
                } catch {
                    batch.errors.append(error.localizedDescription)
                }
                onProgress(ConversionProgress(done: 1, total: 1, unit: "file"))
                return batch
            }

            if target == "pptx" && urls.count > 1 && allImages {
                do {
                    let item = try OfficeDataEngine.mergeToPPTX(inputs: urls, outDir: outDir, options: options) { d, t in
                        onProgress(ConversionProgress(done: d, total: t, unit: "page"))
                    }
                    batch.outputs.append(item.path)
                    batch.note = item.note
                } catch {
                    batch.errors.append(error.localizedDescription)
                }
                onProgress(ConversionProgress(done: 1, total: 1, unit: "file"))
                return batch
            }

            // Per-file dispatch
            let total = urls.count
            for (idx, url) in urls.enumerated() {
                if cancelToken?.isCancelled == true { break }
                if total > 1 {
                    onProgress(ConversionProgress(done: idx, total: total, unit: "file"))
                }
                let onSub: @Sendable (Int, Int) -> Void = { d, t in
                    if total == 1 {
                        onProgress(ConversionProgress(done: d, total: max(t, 1), unit: "step"))
                    }
                }

                do {
                    let item = try convertSingle(
                        input: url,
                        target: target,
                        outDir: outDir,
                        options: options,
                        suffix: suffix,
                        watermarkText: watermarkText,
                        ffmpegPath: ffmpegPath,
                        typstPath: typstPath,
                        oxipngPath: oxipngPath,
                        whisperCLIPath: whisperCLIPath,
                        whisperModel: whisperModel,
                        whisperVAD: whisperVAD,
                        useSpeechFallback: useFallbackForModule,
                        moduleManager: moduleManager,
                        cancelToken: cancelToken,
                        onSubProgress: onSub
                    )
                    batch.outputs.append(item.path)
                    batch.pages += item.pages
                    if let b = item.bytesBefore, let a = item.bytesAfter {
                        batch.bytesBefore += b
                        batch.bytesAfter += a
                    }
                    if batch.note == nil { batch.note = item.note }
                } catch {
                    batch.errors.append(error.localizedDescription)
                }
            }
            if cancelToken?.isCancelled != true { onProgress(ConversionProgress(done: total, total: max(total, 1), unit: "file")) }
            return batch
        }.value
    }

    private static func convertSingle(
        input: URL,
        target: String,
        outDir: URL?,
        options: ConversionOptions,
        suffix: String,
        watermarkText: String?,
        ffmpegPath: String?,
        typstPath: String?,
        oxipngPath: String?,
        whisperCLIPath: String?,
        whisperModel: URL?,
        whisperVAD: URL?,
        useSpeechFallback: Bool,
        moduleManager: ModuleManager,
        cancelToken: ConversionCancelToken?,
        onSubProgress: @escaping @Sendable (Int, Int) -> Void
    ) throws -> ConvertedItem {
        if cancelToken?.isCancelled == true {
            throw CancellationError()
        }
        // 1. Compress level
        if let level = CompressLevel(rawValue: target) {
            return try CompressEngine.compressFile(input: input, level: level, outDir: outDir, ffmpegPath: ffmpegPath, oxipngPath: oxipngPath)
        }

        // 2. AI Upscale / Colorize (Photo & Video)
        if VideoUpscaleEngine.videoUpscaleTargets.contains(target) {
            return try VideoUpscaleEngine.run(
                input: input,
                target: target,
                outDir: outDir,
                ffmpegPath: ffmpegPath,
                moduleManager: moduleManager,
                isCancelled: { cancelToken?.isCancelled == true },
                onProgress: onSubProgress
            )
        }
        if UpscaleColorizeEngine.upscaleTargets.contains(target) {
            return try UpscaleColorizeEngine.run(input: input, target: target, outDir: outDir, moduleManager: moduleManager, onProgress: onSubProgress)
        }

        // 3. Transcribe / Subtitles
        if TranscribeSubtitleEngine.transcribeTargets.contains(target) {
            if TranscribeSubtitleEngine.isSubtitleFile(input) {
                return try TranscribeSubtitleEngine.convertSubtitle(input: input, target: target, outDir: outDir)
            }
            return try TranscribeSubtitleEngine.transcribeAndWrite(
                input: input,
                target: target,
                outDir: outDir,
                whisperModelURL: whisperModel,
                whisperVADURL: whisperVAD,
                whisperCLIPath: whisperCLIPath,
                ffmpegPath: ffmpegPath,
                useAppleSpeechFallback: useSpeechFallback || whisperCLIPath == nil || whisperModel == nil,
                onProgress: onSubProgress
            )
        }

        // 4. Fonts
        if FontEngine.fontTargets.contains(target) {
            return try FontEngine.convertFont(input: input, target: target, outDir: outDir)
        }

        // 5. PDF Tools
        if PDFEngine.pdfToolTargets.contains(target) {
            return try PDFEngine.runTool(input: input, tool: target, outDir: outDir, watermarkText: watermarkText, onPage: onSubProgress)
        }

        // 6. Video & Audio
        if MediaEngine.isMediaTarget(target) {
            return try MediaEngine.convert(input: input, target: target, outDir: outDir, ffmpegPath: ffmpegPath)
        }

        // 7. PDF input -> Image targets
        if PDFEngine.isPDF(input) && ImageEngine.directImageTargets.contains(target) {
            return try PDFEngine.pdfToImages(input: input, targetExt: target, outDir: outDir, options: options, onPage: onSubProgress)
        }

        // 8. PDF input -> PDF merge/copy
        if PDFEngine.isPDF(input) && target == "pdf" {
            return try PDFEngine.mergeToPDF(inputs: [input], outDir: outDir, options: options)
        }

        // 9. Photo -> PDF
        if ImageEngine.isImageFile(input) && target == "pdf" {
            return try PDFEngine.mergeToPDF(inputs: [input], outDir: outDir, options: options)
        }

        // 10. Office / Data / Document targets
        if OfficeDataEngine.docTargets.contains(target) || OfficeDataEngine.tabularTargets.contains(target) || OfficeDataEngine.isExtraInput(input) || PDFEngine.isPDF(input) {
            return try OfficeDataEngine.convert(input: input, target: target, outDir: outDir, options: options, typstPath: typstPath, onPage: onSubProgress)
        }

        // 11. Images & Image tools
        if ImageEngine.isImageFile(input) || ImageEngine.directImageTargets.contains(target) || ImageEngine.photoToolTargets.contains(target) || target == "same" {
            return try ImageEngine.convertImage(input: input, target: target, outDir: outDir, options: options, suffix: suffix, oxipngPath: oxipngPath)
        }

        throw NSError(domain: "ConversionPipeline", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot convert \"\(input.lastPathComponent)\" to \(target)"])
    }

    public static func buildToast(result: BatchResult, target: String, preset: String?) -> ToastPayload? {
        if !result.errors.isEmpty && result.outputs.isEmpty {
            return ToastPayload(
                tone: .error,
                title: result.errors.count == 1 ? "Couldn't convert" : "\(result.errors.count) failed",
                headline: result.errors.first,
                stat: nil,
                lines: result.errors.dropFirst().prefix(4).map { ToastLine(label: nil, text: $0) },
                moreCount: max(0, result.errors.count - 5),
                gains: [],
                risks: [],
                footer: nil,
                outputs: []
            )
        }

        let isCompress = preset == "compress" || RingLayout.compressLevels.contains(target) || target.hasPrefix("cmp-") || target == "vid-compress"
        if isCompress && result.bytesBefore > 0 && result.bytesAfter > 0 {
            let saved = result.bytesBefore > result.bytesAfter ? Int(((1.0 - Double(result.bytesAfter) / Double(result.bytesBefore)) * 100.0).rounded()) : 0
            let savedBytes = result.bytesBefore > result.bytesAfter ? result.bytesBefore - result.bytesAfter : 0
            var gains: [String] = []
            if savedBytes > 0 { gains.append("\(ByteFormatter.format(savedBytes)) saved") }
            if result.bytesAfter <= 10_000_000 { gains.append("Fits 10 MB uploads") }
            if result.bytesAfter <= 25_000_000 { gains.append("Fits 25 MB email") }

            return ToastPayload(
                tone: result.errors.isEmpty ? .info : .error,
                title: result.note == "Already compact" ? "Already compact" : "Compressed",
                headline: "\(ByteFormatter.format(result.bytesBefore)) → \(ByteFormatter.format(result.bytesAfter))",
                stat: saved > 0 ? "−\(saved)%" : nil,
                lines: result.errors.prefix(3).map { ToastLine(label: "Failed", text: $0) },
                moreCount: max(0, result.errors.count - 3),
                gains: gains,
                risks: result.note.map { [$0] } ?? [],
                footer: result.outputs.count > 1 ? "\(result.outputs.count) files" : nil,
                outputs: result.outputs
            )
        }

        if !result.errors.isEmpty {
            return ToastPayload(
                tone: .error,
                title: "Done with warnings",
                headline: "\(result.outputs.count) converted · \(result.errors.count) failed",
                stat: nil,
                lines: result.errors.prefix(4).map { ToastLine(label: "Error", text: $0) },
                moreCount: max(0, result.errors.count - 4),
                gains: [],
                risks: [],
                footer: nil,
                outputs: result.outputs
            )
        }

        return ToastPayload(
            tone: .info,
            title: "Done",
            headline: result.note ?? (result.outputs.count == 1 ? URL(fileURLWithPath: result.outputs[0]).lastPathComponent : "\(result.outputs.count) files ready"),
            stat: nil,
            lines: [],
            moreCount: 0,
            gains: [],
            risks: [],
            footer: nil,
            outputs: result.outputs
        )
    }
}
