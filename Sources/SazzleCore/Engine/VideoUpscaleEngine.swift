import AVFoundation
import CoreGraphics
import CoreImage
import CoreML
import CoreVideo
import Foundation

public struct VideoUpscaleProfile: Sendable {
    public let targetShortSide: Int?
    public let targetScale: Int?
    public let cleanGrain: Bool
    public let preferFastModel: Bool
    public let useAIUpscale: Bool
    public let suffix: String
    public let bitRate: Int
    public let displayTag: String
}

public enum VideoUpscaleEngine {
    public static let tileSize = UpscaleColorizeEngine.tileSize
    public static let margin = 8
    public static let aiScale = UpscaleColorizeEngine.scale
    private static let maxBatchTiles = 8
    private static let byteToUnitFloat: [Float] = (0..<256).map { Float($0) / 255.0 }

    public static let videoUpscaleTargets: Set<String> = [
        "vup-turbo-1080p", "vup-turbo-4k",
        "vup-1080p", "vup-2k", "vup-4k", "vup-clean", "vup-clean-1080p", "vup-clean-4k", "vup-fast"
    ]

    public static func profile(for target: String) -> VideoUpscaleProfile? {
        switch target {
        case "vup-turbo-1080p":
            return VideoUpscaleProfile(targetShortSide: 1080, targetScale: nil, cleanGrain: true, preferFastModel: false, useAIUpscale: false, suffix: "fast-1080p", bitRate: 14_000_000, displayTag: "Fast 1080p")
        case "vup-turbo-4k":
            return VideoUpscaleProfile(targetShortSide: 2160, targetScale: nil, cleanGrain: true, preferFastModel: false, useAIUpscale: false, suffix: "fast-4k", bitRate: 42_000_000, displayTag: "Fast 4K")
        case "vup-1080p":
            return VideoUpscaleProfile(targetShortSide: 1080, targetScale: nil, cleanGrain: false, preferFastModel: false, useAIUpscale: true, suffix: "ai-1080p", bitRate: 14_000_000, displayTag: "AI 1080p")
        case "vup-2k":
            return VideoUpscaleProfile(targetShortSide: 1440, targetScale: nil, cleanGrain: false, preferFastModel: false, useAIUpscale: true, suffix: "ai-2k", bitRate: 24_000_000, displayTag: "AI 2K")
        case "vup-4k":
            return VideoUpscaleProfile(targetShortSide: 2160, targetScale: nil, cleanGrain: false, preferFastModel: false, useAIUpscale: true, suffix: "ai-4k", bitRate: 42_000_000, displayTag: "AI 4K")
        case "vup-clean":
            return VideoUpscaleProfile(targetShortSide: nil, targetScale: 1, cleanGrain: true, preferFastModel: false, useAIUpscale: false, suffix: "clean-grain", bitRate: 12_000_000, displayTag: "Clean Grain")
        case "vup-clean-1080p":
            return VideoUpscaleProfile(targetShortSide: 1080, targetScale: nil, cleanGrain: true, preferFastModel: false, useAIUpscale: true, suffix: "clean-1080p", bitRate: 14_000_000, displayTag: "Clean + AI 1080p")
        case "vup-clean-4k":
            return VideoUpscaleProfile(targetShortSide: 2160, targetScale: nil, cleanGrain: true, preferFastModel: false, useAIUpscale: true, suffix: "clean-4k", bitRate: 42_000_000, displayTag: "Clean + AI 4K")
        case "vup-fast":
            return VideoUpscaleProfile(targetShortSide: nil, targetScale: 2, cleanGrain: false, preferFastModel: true, useAIUpscale: true, suffix: "ai-2x", bitRate: 14_000_000, displayTag: "AI Fast 2×")
        default:
            return nil
        }
    }

    public static func resolveModelURL(for target: String, modelsDir: URL = AppPaths.modelsDir) -> URL? {
        guard let prof = profile(for: target), prof.useAIUpscale else { return nil }
        let lookupTarget = prof.preferFastModel ? "up-plain-2x" : "up-2x"
        return UpscaleColorizeEngine.resolveUpscaleModelURL(target: lookupTarget, modelsDir: modelsDir)
    }

    public static func requiredModule(for target: String, modelsDir: URL = AppPaths.modelsDir) -> ModuleId? {
        guard let prof = profile(for: target) else { return nil }
        if !prof.useAIUpscale {
            // Clean Grain uses GPU CoreImage noise reduction (0 MB) + optional dejpeg if present
            return nil
        }
        if resolveModelURL(for: target, modelsDir: modelsDir) != nil {
            return nil
        }
        return prof.preferFastModel ? .upscaleFastFaces : .upscaleProColorize
    }

    public static func fittedVideoSize(orientedWidth: Int, orientedHeight: Int, profile: VideoUpscaleProfile) -> (width: Int, height: Int) {
        let safeW = max(2, orientedWidth)
        let safeH = max(2, orientedHeight)
        func even(_ v: Int) -> Int { max(2, ((v + 1) / 2) * 2) }

        if let shortTarget = profile.targetShortSide {
            let landscape = safeW >= safeH
            let srcShort = min(safeW, safeH)
            let srcLong = max(safeW, safeH)
            let aspect = Double(srcLong) / Double(srcShort)

            // Snap clean 16:9 inputs to exact broadcast dims (1920x1080, 2560x1440, 3840x2160)
            var outShort = shortTarget
            var outLong: Int
            if abs(aspect - (16.0 / 9.0)) < 0.015 {
                outLong = Int((Double(shortTarget) * 16.0 / 9.0).rounded())
            } else {
                outLong = even(Int((Double(shortTarget) * aspect).rounded()))
            }

            if outLong > 4096 {
                let clampRatio = 4096.0 / Double(outLong)
                outLong = 4096
                outShort = even(Int((Double(outShort) * clampRatio).rounded()))
            }
            return landscape ? (even(outLong), even(outShort)) : (even(outShort), even(outLong))
        }

        let scale = max(1, profile.targetScale ?? 1)
        var outW = even(safeW * scale)
        var outH = even(safeH * scale)
        let maxDim = max(outW, outH)
        if maxDim > 4096 {
            let ratio = 4096.0 / Double(maxDim)
            outW = even(Int((Double(outW) * ratio).rounded()))
            outH = even(Int((Double(outH) * ratio).rounded()))
        }
        return (outW, outH)
    }

    // MARK: - Streaming Video Conversion

    public static func run(
        input: URL,
        target: String,
        outDir: URL?,
        ffmpegPath: String?,
        moduleManager: ModuleManager,
        isCancelled: @escaping @Sendable () -> Bool = { false },
        onProgress: @escaping @Sendable (Int, Int) -> Void
    ) throws -> ConvertedItem {
        guard let prof = profile(for: target) else {
            throw NSError(domain: "VideoUpscale", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unknown video upscale target: \(target)"])
        }

        var upscaleModel: MLModel? = nil
        if prof.useAIUpscale {
            guard let modelURL = resolveModelURL(for: target, modelsDir: moduleManager.modelsDir) else {
                throw NSError(domain: "VideoUpscale", code: 2, userInfo: [NSLocalizedDescriptionKey: "Upscale AI model missing"])
            }
            let cfg = MLModelConfiguration()
            cfg.computeUnits = .all
            upscaleModel = try MLModel(contentsOf: modelURL, configuration: cfg)
        }

        var dejpegModel: MLModel? = nil
        if prof.cleanGrain && !prof.useAIUpscale {
            let dejpegURL = moduleManager.modelsDir.appendingPathComponent("dejpeg.mlmodelc")
            if FileManager.default.fileExists(atPath: dejpegURL.appendingPathComponent("coremldata.bin").path) {
                let cfg = MLModelConfiguration()
                cfg.computeUnits = .all
                dejpegModel = try? MLModel(contentsOf: dejpegURL, configuration: cfg)
            }
        }

        // Convert container with FFmpeg first only when AVFoundation has no native video track (MKV/AVI/WEBM/FLV)
        var workingInput = input
        var tempRemuxURL: URL? = nil
        defer {
            if let tempRemuxURL {
                try? FileManager.default.removeItem(at: tempRemuxURL)
            }
        }

        var meta = try? loadTrackMetadata(url: input)
        if meta == nil, let ffmpegPath {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("sazzle-vremux-\(UUID().uuidString).mp4")
            try remuxForAVFoundation(input: input, output: tmp, ffmpegPath: ffmpegPath)
            tempRemuxURL = tmp
            workingInput = tmp
            meta = try? loadTrackMetadata(url: tmp)
        }

        guard let meta else {
            throw NSError(domain: "VideoUpscale", code: 3, userInfo: [NSLocalizedDescriptionKey: "Cannot read video track from \"\(input.lastPathComponent)\". Install FFmpeg for MKV/AVI/WEBM/FLV."])
        }

        let (outW, outH) = fittedVideoSize(orientedWidth: meta.orientedWidth, orientedHeight: meta.orientedHeight, profile: prof)
        let outPixels = UInt64(meta.orientedWidth * aiScale) * UInt64(meta.orientedHeight * aiScale)
        guard outPixels <= 200_000_000 else {
            throw NSError(domain: "VideoUpscale", code: 4, userInfo: [NSLocalizedDescriptionKey: "Video resolution exceeds AI upscaler limit"])
        }

        let finalURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: prof.suffix, ext: "mp4")
        let tempOutURL = finalURL.deletingLastPathComponent().appendingPathComponent(".sazzle-vup-\(UUID().uuidString).mp4")
        defer {
            if FileManager.default.fileExists(atPath: tempOutURL.path) {
                try? FileManager.default.removeItem(at: tempOutURL)
            }
        }

        let framesDone = try processStreaming(
            assetURL: workingInput,
            meta: meta,
            outW: outW,
            outH: outH,
            profile: prof,
            upscaleModel: upscaleModel,
            dejpegModel: dejpegModel,
            tempOutURL: tempOutURL,
            externalCancel: isCancelled,
            onProgress: onProgress
        )

        try? FileManager.default.removeItem(at: finalURL)
        try FileManager.default.moveItem(at: tempOutURL, to: finalURL)

        let note = "\(meta.orientedWidth)x\(meta.orientedHeight) → \(outW)x\(outH) · \(framesDone)f"
        return .file(input: input, output: finalURL, note: note)
    }

    // MARK: - Track Metadata & Streaming

    private struct TrackMetadata {
        let durationSeconds: Double
        let estimatedFrames: Int
        let rawWidth: Int
        let rawHeight: Int
        let orientedWidth: Int
        let orientedHeight: Int
        let exifOrientation: CGImagePropertyOrientation
        let sessionStart: CMTime
        let hasAudio: Bool
        let sampleRate: Double
        let channelCount: Int
    }

    private final class AsyncBox<T>: @unchecked Sendable {
        var result: Result<T, Error>?
    }

    private static func syncLoad<T>(_ op: @escaping @Sendable () async throws -> T) throws -> T {
        let box = AsyncBox<T>()
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                box.result = .success(try await op())
            } catch {
                box.result = .failure(error)
            }
            sem.signal()
        }
        sem.wait()
        return try box.result!.get()
    }

    private static func loadTrackMetadata(url: URL) throws -> TrackMetadata {
        try syncLoad {
            let asset = AVURLAsset(url: url)
            let vTracks = try await asset.loadTracks(withMediaType: .video)
            guard let vTrack = vTracks.first else {
                throw NSError(domain: "VideoUpscale", code: 5, userInfo: [NSLocalizedDescriptionKey: "No video track found"])
            }
            let dur = try await asset.load(.duration)
            let nat = try await vTrack.load(.naturalSize)
            let transform = try await vTrack.load(.preferredTransform)
            let fps = try await vTrack.load(.nominalFrameRate)
            let vRange = try await vTrack.load(.timeRange)
            let aTracks = try await asset.loadTracks(withMediaType: .audio)

            var sessionStart = vRange.start
            var sr = 44_100.0
            var ch = 2
            if let aTrack = aTracks.first {
                if let aRange = try? await aTrack.load(.timeRange), aRange.start < sessionStart {
                    sessionStart = aRange.start
                }
                if let descs = try? await aTrack.load(.formatDescriptions),
                   let desc = descs.first,
                   let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
                    if asbd.mSampleRate > 0 { sr = asbd.mSampleRate }
                    if asbd.mChannelsPerFrame > 0 { ch = Int(asbd.mChannelsPerFrame) }
                }
            }

            let rawW = max(2, Int(abs(nat.width).rounded()))
            let rawH = max(2, Int(abs(nat.height).rounded()))
            let orientedRect = CGRect(origin: .zero, size: nat).applying(transform)
            let oriW = max(2, Int(abs(orientedRect.width).rounded()))
            let oriH = max(2, Int(abs(orientedRect.height).rounded()))
            let orient = exifOrientation(for: transform)

            let sec = CMTimeGetSeconds(dur)
            let safeSec = (sec.isFinite && sec > 0) ? sec : 1.0
            let safeFPS = Double(fps > 0 ? fps : 30.0)
            let est = max(1, Int((safeSec * safeFPS).rounded()))

            return TrackMetadata(
                durationSeconds: safeSec,
                estimatedFrames: est,
                rawWidth: rawW,
                rawHeight: rawH,
                orientedWidth: oriW,
                orientedHeight: oriH,
                exifOrientation: orient,
                sessionStart: sessionStart,
                hasAudio: !aTracks.isEmpty,
                sampleRate: sr,
                channelCount: ch
            )
        }
    }

    private static func exifOrientation(for transform: CGAffineTransform) -> CGImagePropertyOrientation {
        let angle = atan2(transform.b, transform.a)
        let deg = (angle * 180.0 / .pi).truncatingRemainder(dividingBy: 360.0)
        let norm = deg < 0 ? deg + 360.0 : deg
        switch Int((norm / 90.0).rounded()) % 4 {
        case 1: return .right   // 90° CW
        case 2: return .down    // 180°
        case 3: return .left    // 270° CW
        default: return .up
        }
    }

    private final class ReaderBox: @unchecked Sendable {
        let reader: AVAssetReader
        let videoOutput: AVAssetReaderTrackOutput
        let audioOutput: AVAssetReaderTrackOutput?
        init(reader: AVAssetReader, videoOutput: AVAssetReaderTrackOutput, audioOutput: AVAssetReaderTrackOutput?) {
            self.reader = reader
            self.videoOutput = videoOutput
            self.audioOutput = audioOutput
        }
    }

    private final class WriterBox: @unchecked Sendable {
        let writer: AVAssetWriter
        let videoInput: AVAssetWriterInput
        let adaptor: AVAssetWriterInputPixelBufferAdaptor
        let audioInput: AVAssetWriterInput?
        init(writer: AVAssetWriter, videoInput: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor, audioInput: AVAssetWriterInput?) {
            self.writer = writer
            self.videoInput = videoInput
            self.adaptor = adaptor
            self.audioInput = audioInput
        }
    }

    private final class PumpState: @unchecked Sendable {
        let lock = NSLock()
        var videoFinished = false
        var audioFinished = false
        var error: Error?
        var cancelled = false
        var framesWritten = 0
    }

    private static func processStreaming(
        assetURL: URL,
        meta: TrackMetadata,
        outW: Int,
        outH: Int,
        profile: VideoUpscaleProfile,
        upscaleModel: MLModel?,
        dejpegModel: MLModel?,
        tempOutURL: URL,
        externalCancel: @escaping @Sendable () -> Bool,
        onProgress: @escaping @Sendable (Int, Int) -> Void
    ) throws -> Int {
        let asset = AVURLAsset(url: assetURL)
        let (vTrack, aTrack): (AVAssetTrack, AVAssetTrack?) = try syncLoad {
            let vt = try await asset.loadTracks(withMediaType: .video)
            guard let v = vt.first else {
                throw NSError(domain: "VideoUpscale", code: 6, userInfo: [NSLocalizedDescriptionKey: "No video track available"])
            }
            let at = try await asset.loadTracks(withMediaType: .audio)
            return (v, at.first)
        }

        let reader = try AVAssetReader(asset: asset)
        let videoReadSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ]
        let videoOutput = AVAssetReaderTrackOutput(track: vTrack, outputSettings: videoReadSettings)
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else {
            throw NSError(domain: "VideoUpscale", code: 7, userInfo: [NSLocalizedDescriptionKey: "Cannot read video stream"])
        }
        reader.add(videoOutput)

        var audioOutput: AVAssetReaderTrackOutput? = nil
        if let aTrack {
            let audioReadSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: meta.sampleRate,
                AVNumberOfChannelsKey: meta.channelCount,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]
            let ao = AVAssetReaderTrackOutput(track: aTrack, outputSettings: audioReadSettings)
            ao.alwaysCopiesSampleData = false
            if reader.canAdd(ao) {
                reader.add(ao)
                audioOutput = ao
            }
        }

        let writer = try AVAssetWriter(outputURL: tempOutURL, fileType: .mp4)
        let videoWriteSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: outW,
            AVVideoHeightKey: outH,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: profile.bitRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoWriteSettings)
        videoInput.expectsMediaDataInRealTime = false
        let adaptorAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: outW,
            kCVPixelBufferHeightKey as String: outH,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: adaptorAttrs)
        guard writer.canAdd(videoInput) else {
            throw NSError(domain: "VideoUpscale", code: 8, userInfo: [NSLocalizedDescriptionKey: "Cannot configure hardware H.264 encoder for \(outW)x\(outH)"])
        }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput? = nil
        if audioOutput != nil {
            let audioWriteSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: meta.sampleRate,
                AVNumberOfChannelsKey: meta.channelCount,
                AVEncoderBitRateKey: 192_000,
            ]
            let ai = AVAssetWriterInput(mediaType: .audio, outputSettings: audioWriteSettings)
            ai.expectsMediaDataInRealTime = false
            if writer.canAdd(ai) {
                writer.add(ai)
                audioInput = ai
            }
        }

        guard reader.startReading() else {
            throw reader.error ?? NSError(domain: "VideoUpscale", code: 9, userInfo: [NSLocalizedDescriptionKey: "Failed to start video reader"])
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw writer.error ?? NSError(domain: "VideoUpscale", code: 10, userInfo: [NSLocalizedDescriptionKey: "Failed to start video writer"])
        }
        writer.startSession(atSourceTime: meta.sessionStart.isValid ? meta.sessionStart : .zero)

        let readerBox = ReaderBox(reader: reader, videoOutput: videoOutput, audioOutput: audioOutput)
        let writerBox = WriterBox(writer: writer, videoInput: videoInput, adaptor: adaptor, audioInput: audioInput)
        let state = PumpState()
        let parentTaskCancelled: @Sendable () -> Bool = { Task.isCancelled || externalCancel() }

        // Pre-allocated single reusable buffers per video (flat RAM regardless of video duration)
        let ciContext = CIContext(options: [.cacheIntermediates: false, .useSoftwareRenderer: false])
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let srcW = meta.orientedWidth
        let srcH = meta.orientedHeight
        let needNeuralPass = upscaleModel != nil || dejpegModel != nil

        var workingBGRA = needNeuralPass ? [UInt8](repeating: 0, count: srcW * srcH * 4) : []
        let upScale = upscaleModel != nil ? aiScale : 1
        let upW = srcW * upScale
        let upH = srcH * upScale
        var upscaledBGRA = needNeuralPass ? [UInt8](repeating: 255, count: upW * upH * 4) : []

        var tilePool: [(multi: MLMultiArray, provider: MLFeatureProvider)] = []
        if needNeuralPass {
            let step = tileSize - 2 * margin
            let totalTiles = ((srcW + step - 1) / step) * ((srcH + step - 1) / step)
            let batchCap = min(maxBatchTiles, max(1, totalTiles))
            for _ in 0..<batchCap {
                let multi = try MLMultiArray(shape: [1, 3, NSNumber(value: tileSize), NSNumber(value: tileSize)], dataType: .float32)
                let prov = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(multiArray: multi)])
                tilePool.append((multi, prov))
            }
        }

        let group = DispatchGroup()
        let videoQueue = DispatchQueue(label: "sazzle.videoupscale.video", qos: .userInitiated)
        let audioQueue = DispatchQueue(label: "sazzle.videoupscale.audio", qos: .userInitiated)

        group.enter()
        if let ai = writerBox.audioInput, let ao = readerBox.audioOutput {
            group.enter()
            ai.requestMediaDataWhenReady(on: audioQueue) {
                while ai.isReadyForMoreMediaData {
                    state.lock.lock()
                    let stop = state.cancelled || state.audioFinished || parentTaskCancelled()
                    state.lock.unlock()
                    if stop {
                        state.lock.lock()
                        if !state.audioFinished {
                            state.audioFinished = true
                            ai.markAsFinished()
                            group.leave()
                        }
                        state.lock.unlock()
                        return
                    }
                    if let sample = ao.copyNextSampleBuffer() {
                        ai.append(sample)
                    } else {
                        state.lock.lock()
                        if !state.audioFinished {
                            state.audioFinished = true
                            ai.markAsFinished()
                            group.leave()
                        }
                        state.lock.unlock()
                        return
                    }
                }
            }
        } else {
            state.audioFinished = true
        }

        let totalEst = meta.estimatedFrames
        let ori = meta.exifOrientation
        let needClean = profile.cleanGrain
        let needAI = upscaleModel != nil

        videoInput.requestMediaDataWhenReady(on: videoQueue) {
            while writerBox.videoInput.isReadyForMoreMediaData {
                state.lock.lock()
                let stop = state.cancelled || state.videoFinished || parentTaskCancelled()
                if parentTaskCancelled() { state.cancelled = true }
                state.lock.unlock()
                if stop {
                    state.lock.lock()
                    if !state.videoFinished {
                        state.videoFinished = true
                        writerBox.videoInput.markAsFinished()
                        group.leave()
                    }
                    state.lock.unlock()
                    return
                }

                guard let sample = readerBox.videoOutput.copyNextSampleBuffer() else {
                    state.lock.lock()
                    if !state.videoFinished {
                        state.videoFinished = true
                        writerBox.videoInput.markAsFinished()
                        group.leave()
                    }
                    state.lock.unlock()
                    return
                }

                guard let srcBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                let pts = CMSampleBufferGetPresentationTimeStamp(sample)

                do {
                    try autoreleasepool {
                        guard let pool = writerBox.adaptor.pixelBufferPool else {
                            throw NSError(domain: "VideoUpscale", code: 11, userInfo: [NSLocalizedDescriptionKey: "Encoder pixel pool unavailable"])
                        }
                        var maybeOutBuf: CVPixelBuffer?
                        let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &maybeOutBuf)
                        guard status == kCVReturnSuccess, let dstBuffer = maybeOutBuf else {
                            throw NSError(domain: "VideoUpscale", code: 12, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate video output frame"])
                        }

                        // Step 1: Orient + optional CoreImage grain/artifact cleanup on Metal GPU
                        var ci = CIImage(cvPixelBuffer: srcBuffer)
                        if ori != .up {
                            ci = ci.oriented(ori)
                        }
                        if needClean {
                            ci = applyGrainCleanupCI(ci, sharpenExtra: !needAI)
                        }

                        // Zero-CPU-copy Metal GPU fast path for Fast 1080p / Fast 4K / Clean Grain
                        if !needNeuralPass {
                            let gpuScaled = fitAndSharpenCI(ci, srcW: srcW, srcH: srcH, outW: outW, outH: outH, sharpenOutput: needClean && (outW > srcW || outH > srcH))
                            ciContext.render(gpuScaled, to: dstBuffer, bounds: CGRect(x: 0, y: 0, width: outW, height: outH), colorSpace: srgb)
                            writerBox.adaptor.append(dstBuffer, withPresentationTime: pts)
                            return
                        }

                        let srcBounds = CGRect(x: 0, y: 0, width: srcW, height: srcH)
                        workingBGRA.withUnsafeMutableBytes { rawPtr in
                            ciContext.render(
                                ci,
                                toBitmap: rawPtr.baseAddress!,
                                rowBytes: srcW * 4,
                                bounds: srcBounds,
                                format: .BGRA8,
                                colorSpace: srgb
                            )
                        }

                        // Step 2: Batched Core ML tile inference
                        if let dejpegModel {
                            try runTiledBGRA(
                                srcBGRA: workingBGRA,
                                dstBGRA: &upscaledBGRA,
                                width: srcW,
                                height: srcH,
                                outScale: 1,
                                model: dejpegModel,
                                outputName: "cleaned",
                                tilePool: tilePool,
                                isCancelled: { parentTaskCancelled() || state.cancelled }
                            )
                        } else if let upscaleModel {
                            try runTiledBGRA(
                                srcBGRA: workingBGRA,
                                dstBGRA: &upscaledBGRA,
                                width: srcW,
                                height: srcH,
                                outScale: aiScale,
                                model: upscaleModel,
                                outputName: "upscaled",
                                tilePool: tilePool,
                                isCancelled: { parentTaskCancelled() || state.cancelled }
                            )
                        }

                        // Step 3: Fit/resize into hardware encoder IOSurface pixel buffer
                        let renderedCI = upscaledBGRA.withUnsafeBytes { bytes -> CIImage in
                            let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: bytes.baseAddress!), count: upscaledBGRA.count, deallocator: .none)
                            return CIImage(
                                bitmapData: data,
                                bytesPerRow: upW * 4,
                                size: CGSize(width: upW, height: upH),
                                format: .BGRA8,
                                colorSpace: srgb
                            )
                        }

                        let outCI = scaleCI(renderedCI, from: (upW, upH), to: (outW, outH))
                        ciContext.render(outCI, to: dstBuffer, bounds: CGRect(x: 0, y: 0, width: outW, height: outH), colorSpace: srgb)
                        writerBox.adaptor.append(dstBuffer, withPresentationTime: pts)
                    }

                    state.lock.lock()
                    state.framesWritten += 1
                    let count = state.framesWritten
                    state.lock.unlock()
                    onProgress(min(count, totalEst), max(totalEst, count))
                } catch {
                    state.lock.lock()
                    if state.error == nil { state.error = error }
                    state.cancelled = true
                    if !state.videoFinished {
                        state.videoFinished = true
                        writerBox.videoInput.markAsFinished()
                        group.leave()
                    }
                    state.lock.unlock()
                    return
                }
            }
        }

        group.wait()

        if Task.isCancelled || state.cancelled {
            reader.cancelReading()
            writer.cancelWriting()
            if let err = state.error { throw err }
            throw CancellationError()
        }

        if let err = state.error {
            reader.cancelReading()
            writer.cancelWriting()
            throw err
        }

        if reader.status == .failed {
            writer.cancelWriting()
            throw reader.error ?? NSError(domain: "VideoUpscale", code: 13, userInfo: [NSLocalizedDescriptionKey: "Video read failed"])
        }

        let finSem = DispatchSemaphore(value: 0)
        writer.finishWriting { finSem.signal() }
        finSem.wait()

        if writer.status != .completed {
            throw writer.error ?? NSError(domain: "VideoUpscale", code: 14, userInfo: [NSLocalizedDescriptionKey: "Failed to finalize upscaled video"])
        }

        return state.framesWritten
    }

    // MARK: - CoreImage Grain Cleaner & Reusable Core ML Tiler

    private static func scaleCI(_ img: CIImage, from src: (Int, Int), to dst: (Int, Int)) -> CIImage {
        if src.0 == dst.0 && src.1 == dst.1 { return img }
        let sx = CGFloat(dst.0) / CGFloat(src.0)
        let sy = CGFloat(dst.1) / CGFloat(src.1)
        let lanczos = CIFilter(name: "CILanczosScaleTransform")
        lanczos?.setValue(img, forKey: kCIInputImageKey)
        lanczos?.setValue(sy, forKey: kCIInputScaleKey)
        lanczos?.setValue(sx / sy, forKey: kCIInputAspectRatioKey)
        return (lanczos?.outputImage ?? img.transformed(by: CGAffineTransform(scaleX: sx, y: sy)))
            .cropped(to: CGRect(x: 0, y: 0, width: dst.0, height: dst.1))
    }

    private static func fitAndSharpenCI(_ input: CIImage, srcW: Int, srcH: Int, outW: Int, outH: Int, sharpenOutput: Bool) -> CIImage {
        var working = scaleCI(input, from: (srcW, srcH), to: (outW, outH))
        if sharpenOutput {
            if let unsharp = CIFilter(name: "CIUnsharpMask") {
                unsharp.setValue(working, forKey: kCIInputImageKey)
                unsharp.setValue(1.35, forKey: kCIInputRadiusKey)
                unsharp.setValue(0.55, forKey: kCIInputIntensityKey)
                if let out = unsharp.outputImage { working = out }
            }
            if let sharp = CIFilter(name: "CISharpenLuminance") {
                sharp.setValue(working, forKey: kCIInputImageKey)
                sharp.setValue(0.36, forKey: kCIInputSharpnessKey)
                if let out = sharp.outputImage { working = out }
            }
        }
        return working.cropped(to: CGRect(x: 0, y: 0, width: outW, height: outH))
    }

    private static func applyGrainCleanupCI(_ input: CIImage, sharpenExtra: Bool) -> CIImage {
        var working = input
        if let nr = CIFilter(name: "CINoiseReduction") {
            nr.setValue(working, forKey: kCIInputImageKey)
            nr.setValue(0.032, forKey: "inputNoiseLevel")
            nr.setValue(0.54, forKey: "inputSharpness")
            if let out = nr.outputImage { working = out }
        }
        if let sharpen = CIFilter(name: "CISharpenLuminance") {
            sharpen.setValue(working, forKey: kCIInputImageKey)
            sharpen.setValue(sharpenExtra ? 0.48 : 0.24, forKey: kCIInputSharpnessKey)
            if let out = sharpen.outputImage { working = out }
        }
        return working.cropped(to: input.extent)
    }

    private static func runTiledBGRA(
        srcBGRA: [UInt8],
        dstBGRA: inout [UInt8],
        width w: Int,
        height h: Int,
        outScale: Int,
        model: MLModel,
        outputName: String,
        tilePool: [(multi: MLMultiArray, provider: MLFeatureProvider)],
        isCancelled: () -> Bool
    ) throws {
        let outW = w * outScale
        let step = tileSize - 2 * margin
        let nx = (w + step - 1) / step
        let ny = (h + step - 1) / step
        let planeSize = tileSize * tileSize
        let outTile = tileSize * outScale
        let outPlane = outTile * outTile
        let lut = byteToUnitFloat

        var coords: [(x0: Int, y0: Int, x1: Int, y1: Int, srcX: Int, srcY: Int)] = []
        coords.reserveCapacity(nx * ny)
        for ty in 0..<ny {
            let y0 = ty * step
            let y1 = min(h, y0 + step)
            let srcY = y0 - margin
            for tx in 0..<nx {
                let x0 = tx * step
                let x1 = min(w, x0 + step)
                let srcX = x0 - margin
                coords.append((x0, y0, x1, y1, srcX, srcY))
            }
        }

        let batchSize = max(1, tilePool.count)
        var offset = 0
        while offset < coords.count {
            if isCancelled() { throw CancellationError() }
            let end = min(coords.count, offset + batchSize)
            let chunkCount = end - offset

            // Pack chunk into pre-allocated MLMultiArrays via L1 LUT
            srcBGRA.withUnsafeBufferPointer { srcBuf in
                let srcPtr = srcBuf.baseAddress!
                for bIdx in 0..<chunkCount {
                    let c = coords[offset + bIdx]
                    let ptr = tilePool[bIdx].multi.dataPointer.assumingMemoryBound(to: Float32.self)
                    for py in 0..<tileSize {
                        let sy = min(max(c.srcY + py, 0), h - 1)
                        let rowBase = sy * w
                        let dstRow = py * tileSize
                        for px in 0..<tileSize {
                            let sx = min(max(c.srcX + px, 0), w - 1)
                            let sIdx = (rowBase + sx) * 4
                            let dIdx = dstRow + px
                            ptr[dIdx] = lut[Int(srcPtr[sIdx + 2])]
                            ptr[planeSize + dIdx] = lut[Int(srcPtr[sIdx + 1])]
                            ptr[2 * planeSize + dIdx] = lut[Int(srcPtr[sIdx])]
                        }
                    }
                }
            }

            let batchProvider = MLArrayBatchProvider(array: (0..<chunkCount).map { tilePool[$0].provider })
            let batchOut = try model.predictions(fromBatch: batchProvider)

            dstBGRA.withUnsafeMutableBufferPointer { dstBuf in
                let dstPtr = dstBuf.baseAddress!
                for bIdx in 0..<chunkCount {
                    let c = coords[offset + bIdx]
                    let pred = batchOut.features(at: bIdx)
                    guard let outArr = pred.featureValue(for: outputName)?.multiArrayValue
                            ?? pred.featureNames.compactMap({ pred.featureValue(for: $0)?.multiArrayValue }).first else {
                        continue
                    }
                    let outPtr = outArr.dataPointer.assumingMemoryBound(to: Float32.self)
                    for oy in (c.y0 * outScale)..<(c.y1 * outScale) {
                        let tyLocal = oy - (c.srcY * outScale)
                        let dstRowBase = oy * outW
                        let srcRowBase = tyLocal * outTile
                        for ox in (c.x0 * outScale)..<(c.x1 * outScale) {
                            let sIdx = srcRowBase + (ox - (c.srcX * outScale))
                            let dIdx = (dstRowBase + ox) * 4
                            let r = outPtr[sIdx]
                            let g = outPtr[outPlane + sIdx]
                            let b = outPtr[2 * outPlane + sIdx]
                            dstPtr[dIdx]     = UInt8((b <= 0 ? 0 : (b >= 1 ? 255 : Int(b * 255.0 + 0.5))))
                            dstPtr[dIdx + 1] = UInt8((g <= 0 ? 0 : (g >= 1 ? 255 : Int(g * 255.0 + 0.5))))
                            dstPtr[dIdx + 2] = UInt8((r <= 0 ? 0 : (r >= 1 ? 255 : Int(r * 255.0 + 0.5))))
                            dstPtr[dIdx + 3] = 255
                        }
                    }
                }
            }

            offset = end
        }
    }

    private static func remuxForAVFoundation(input: URL, output: URL, ffmpegPath: String) throws {
        // Fast stream copy first; fall back to lossless-ish H.264 if codec (e.g. VP9/FLV/WMV) isn't native to MOV/MP4
        let fast = Process()
        fast.executableURL = URL(fileURLWithPath: ffmpegPath)
        fast.arguments = ["-y", "-i", input.path, "-c:v", "copy", "-c:a", "aac", output.path]
        fast.standardOutput = Pipe()
        fast.standardError = Pipe()
        try fast.run()
        fast.waitUntilExit()
        if fast.terminationStatus == 0 { return }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffmpegPath)
        proc.arguments = ["-y", "-i", input.path, "-c:v", "libx264", "-preset", "ultrafast", "-crf", "12", "-c:a", "aac", output.path]
        let err = Pipe()
        proc.standardOutput = Pipe()
        proc.standardError = err
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "FFmpeg decode failed"
            throw NSError(domain: "VideoUpscale", code: 16, userInfo: [NSLocalizedDescriptionKey: String(msg.suffix(200))])
        }
    }
}
