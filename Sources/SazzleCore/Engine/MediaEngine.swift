import AVFoundation
import Foundation

public enum MediaEngine {
    public static let audioTargets: Set<String> = [
        "mp3", "wav", "m4a", "flac", "ogg", "aiff", "opus", "aac", "caf", "wma", "alac"
    ]

    public static let videoTargets: Set<String> = [
        "mp4", "mov", "webm", "mkv", "avi", "flv", "vid-gif", "vid-compress", "vid-mute", "vid-mp3", "vid-1080p", "vid-720p"
    ]

    public static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "webm", "avi", "flv", "wmv", "mpeg", "mpg", "ts", "3gp", "ogv"
    ]

    public static let audioExtensions: Set<String> = [
        "mp3", "wav", "m4a", "aac", "flac", "ogg", "oga", "opus", "aiff", "aif", "caf", "wma", "amr", "m4b", "alac"
    ]

    public static func isMediaTarget(_ target: String) -> Bool {
        audioTargets.contains(target) || videoTargets.contains(target)
    }

    public static func isVideoFile(_ url: URL) -> Bool {
        videoExtensions.contains(url.pathExtension.lowercased())
    }

    public static func isAudioFile(_ url: URL) -> Bool {
        audioExtensions.contains(url.pathExtension.lowercased())
    }

    public static func requiresFFmpeg(target: String, input: URL) -> Bool {
        if ["mp3", "ogg", "opus", "wma", "webm", "mkv", "avi", "flv", "vid-gif"].contains(target) {
            return true
        }
        return false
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

    public static func durationSeconds(of url: URL) -> Double? {
        let asset = AVURLAsset(url: url)
        guard let duration = try? syncLoad({ try await asset.load(.duration) }) else {
            return nil
        }
        let seconds = CMTimeGetSeconds(duration)
        return (seconds.isFinite && seconds > 0) ? seconds : nil
    }

    public static func convert(input: URL, target: String, outDir: URL?, ffmpegPath: String?) throws -> ConvertedItem {
        if audioTargets.contains(target) {
            return try convertAudio(input: input, format: target, outDir: outDir, ffmpegPath: ffmpegPath)
        }
        if target == "vid-mp3" {
            let fmt = ffmpegPath != nil ? "mp3" : "m4a"
            return try convertAudio(input: input, format: fmt, outDir: outDir, ffmpegPath: ffmpegPath)
        }
        return try convertVideo(input: input, format: target, outDir: outDir, ffmpegPath: ffmpegPath)
    }

    private static func convertAudio(input: URL, format: String, outDir: URL?, ffmpegPath: String?) throws -> ConvertedItem {
        let (outExt, suffix) = format == "alac" ? ("m4a", "alac") : (format, "converted")
        let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: suffix, ext: outExt)

        if let ffmpegPath {
            var args = ["-y", "-i", input.path, "-vn"]
            switch format {
            case "mp3": args += ["-c:a", "libmp3lame", "-q:a", "2"]
            case "wav": args += ["-c:a", "pcm_s16le"]
            case "m4a", "aac": args += ["-c:a", "aac", "-b:a", "192k"]
            case "alac": args += ["-c:a", "alac"]
            case "flac": args += ["-c:a", "flac"]
            case "ogg": args += ["-c:a", "libvorbis", "-q:a", "5"]
            case "opus": args += ["-c:a", "libopus", "-b:a", "128k"]
            case "aiff": args += ["-c:a", "pcm_s16be"]
            case "caf": args += ["-c:a", "pcm_s16le"]
            case "wma": args += ["-c:a", "wmav2", "-b:a", "192k"]
            default: break
            }
            args.append(outURL.path)
            try runCommand(ffmpegPath, args: args, name: input.lastPathComponent)
            return .file(input: input, output: outURL)
        }

        // Native macOS fallback: afconvert + avconvert
        let afMap: [String: (String, String)] = [
            "wav": ("WAVE", "LEI16"),
            "aiff": ("AIFF", "BEI16"),
            "caf": ("caff", "LEI16"),
            "m4a": ("m4af", "aac"),
            "aac": ("m4af", "aac"),
            "alac": ("m4af", "alac"),
            "flac": ("flac", "flac"),
        ]
        guard let (fileFmt, dataFmt) = afMap[format] else {
            throw NSError(domain: "MediaEngine", code: 1, userInfo: [NSLocalizedDescriptionKey: "Converting to \(format.uppercased()) requires FFmpeg (download in Settings -> Modules)."])
        }

        var sourceForAF = input
        var tempM4A: URL?
        if isVideoFile(input) {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("sazzle-aud-\(UUID().uuidString).m4a")
            try runCommand("/usr/bin/avconvert", args: ["--source", input.path, "--output", tmp.path, "--preset", "PresetAppleM4A", "--replace"], name: input.lastPathComponent)
            if format == "m4a" || format == "aac" {
                try FileManager.default.moveItem(at: tmp, to: outURL)
                return .file(input: input, output: outURL)
            }
            tempM4A = tmp
            sourceForAF = tmp
        }
        defer { if let tempM4A { try? FileManager.default.removeItem(at: tempM4A) } }

        try runCommand("/usr/bin/afconvert", args: ["-f", fileFmt, "-d", dataFmt, sourceForAF.path, outURL.path], name: input.lastPathComponent)
        return .file(input: input, output: outURL)
    }

    private static func convertVideo(input: URL, format: String, outDir: URL?, ffmpegPath: String?) throws -> ConvertedItem {
        let srcExt = input.pathExtension.lowercased()
        let (outExt, suffix): (String, String) = switch format {
        case "vid-gif": ("gif", "animated")
        case "vid-compress": ("mp4", "compressed")
        case "vid-mute": (srcExt == "mov" ? "mov" : "mp4", "muted")
        case "vid-1080p": ("mp4", "1080p")
        case "vid-720p": ("mp4", "720p")
        default: (format, "converted")
        }
        let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: suffix, ext: outExt)

        if let ffmpegPath {
            var args = ["-y", "-i", input.path]
            switch format {
            case "mp4", "mov":
                args += ["-c:v", "libx264", "-preset", "fast", "-crf", "23", "-c:a", "aac", "-movflags", "+faststart"]
            case "webm":
                args += ["-c:v", "libvpx-vp9", "-crf", "32", "-b:v", "0", "-c:a", "libopus"]
            case "mkv":
                args += ["-c:v", "libx264", "-preset", "fast", "-crf", "23", "-c:a", "aac"]
            case "avi":
                args += ["-c:v", "mpeg4", "-q:v", "4", "-c:a", "libmp3lame"]
            case "flv":
                args += ["-c:v", "flv", "-c:a", "libmp3lame"]
            case "vid-gif":
                args += ["-vf", "fps=12,scale=480:-1:flags=lanczos", "-loop", "0"]
            case "vid-compress":
                args += ["-c:v", "libx264", "-preset", "medium", "-crf", "28", "-c:a", "aac", "-b:a", "128k", "-movflags", "+faststart"]
            case "vid-mute":
                args += ["-an", "-c:v", "copy"]
            case "vid-1080p":
                args += ["-vf", "scale=-2:1080", "-c:v", "libx264", "-preset", "fast", "-crf", "23", "-c:a", "aac", "-movflags", "+faststart"]
            case "vid-720p":
                args += ["-vf", "scale=-2:720", "-c:v", "libx264", "-preset", "fast", "-crf", "23", "-c:a", "aac", "-movflags", "+faststart"]
            default:
                break
            }
            args.append(outURL.path)
            try runCommand(ffmpegPath, args: args, name: input.lastPathComponent)
            return .file(input: input, output: outURL)
        }

        // Native macOS avconvert / AVFoundation fallback
        switch format {
        case "mp4", "mov", "vid-compress", "vid-1080p", "vid-720p":
            let preset = switch format {
            case "vid-720p": "Preset1280x720"
            case "vid-compress": "PresetMediumQuality"
            default: "Preset1920x1080"
            }
            try runCommand("/usr/bin/avconvert", args: ["--source", input.path, "--output", outURL.path, "--preset", preset, "--replace"], name: input.lastPathComponent)
            return .file(input: input, output: outURL)
        case "vid-mute":
            try muteWithAVFoundation(input: input, output: outURL)
            return .file(input: input, output: outURL)
        default:
            throw NSError(domain: "MediaEngine", code: 2, userInfo: [NSLocalizedDescriptionKey: "Format \(format.uppercased()) requires FFmpeg (download in Settings -> Modules)."])
        }
    }

    private final class SendableRef<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }

    public static func compressMedia(
        input: URL,
        isVideo: Bool,
        videoKbps: Int,
        maxHeight: Int,
        audioKbps: Int,
        mono: Bool,
        outDir: URL?,
        ffmpegPath: String?
    ) throws -> ConvertedItem {
        if isVideo {
            let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "compressed", ext: "mp4")
            if let ffmpegPath {
                var args = ["-y", "-i", input.path]
                args += ["-vf", "scale=-2:'min(\(maxHeight),ih)'"]
                args += ["-c:v", "libx264", "-preset", "medium", "-pix_fmt", "yuv420p"]
                args += ["-b:v", "\(videoKbps)k", "-maxrate", "\(Int(Double(videoKbps) * 1.35))k", "-bufsize", "\(videoKbps * 2)k"]
                if mono { args += ["-ac", "1"] }
                args += ["-c:a", "aac", "-b:a", "\(audioKbps)k", "-movflags", "+faststart", outURL.path]
                try runCommand(ffmpegPath, args: args, name: input.lastPathComponent)
            } else if (try? compressVideoNative(input: input, output: outURL, videoKbps: videoKbps, maxHeight: maxHeight, audioKbps: audioKbps, mono: mono)) != true {
                let preset = maxHeight <= 480 ? "Preset640x480" : (maxHeight <= 720 ? "Preset1280x720" : "PresetMediumQuality")
                try runCommand("/usr/bin/avconvert", args: ["--source", input.path, "--output", outURL.path, "--preset", preset, "--replace"], name: input.lastPathComponent)
            }
            return .file(input: input, output: outURL)
        } else {
            let ext = (input.pathExtension.lowercased() == "mp3" && ffmpegPath != nil) ? "mp3" : "m4a"
            let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "compressed", ext: ext)
            if let ffmpegPath {
                var args = ["-y", "-i", input.path, "-vn"]
                if mono { args += ["-ac", "1"] }
                args += ["-c:a", ext == "mp3" ? "libmp3lame" : "aac", "-b:a", "\(audioKbps)k", outURL.path]
                try runCommand(ffmpegPath, args: args, name: input.lastPathComponent)
            } else {
                var afArgs = ["-f", "m4af", "-d", "aac", "-b", "\(audioKbps * 1000)"]
                if mono { afArgs += ["-c", "1"] }
                afArgs += [input.path, outURL.path]
                try runCommand("/usr/bin/afconvert", args: afArgs, name: input.lastPathComponent)
            }
            return .file(input: input, output: outURL)
        }
    }

    private static func compressVideoNative(
        input: URL,
        output: URL,
        videoKbps: Int,
        maxHeight: Int,
        audioKbps: Int,
        mono: Bool
    ) throws -> Bool {
        let meta = try syncLoad {
            let asset = AVURLAsset(url: input)
            let vTracks = try await asset.loadTracks(withMediaType: .video)
            guard let vTrack = vTracks.first else { return nil as (AVURLAsset, AVAssetTrack, CGSize, CGAffineTransform, AVAssetTrack?)? }
            let natural = try await vTrack.load(.naturalSize)
            let pref = try await vTrack.load(.preferredTransform)
            let aTrack = (try await asset.loadTracks(withMediaType: .audio)).first
            return (asset, vTrack, natural, pref, aTrack)
        }
        guard let (asset, vTrack, natural, pref, aTrack) = meta else { return false }

        let orientedRect = CGRect(origin: .zero, size: natural).applying(pref)
        let orientedH = max(2.0, abs(orientedRect.height))
        let scaleFactor = orientedH > CGFloat(maxHeight) ? CGFloat(maxHeight) / orientedH : 1.0
        func even(_ v: CGFloat) -> Int { max(2, ((Int(v.rounded()) + 1) / 2) * 2) }
        let writerW = even(natural.width * scaleFactor)
        let writerH = even(natural.height * scaleFactor)

        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true

        let vOut = AVAssetReaderTrackOutput(track: vTrack, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        vOut.alwaysCopiesSampleData = false
        guard reader.canAdd(vOut) else { return false }
        reader.add(vOut)

        let codec: AVVideoCodecType = videoKbps <= 1200 ? .hevc : .h264
        let vSettings: [String: Any] = [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: writerW,
            AVVideoHeightKey: writerH,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: videoKbps * 1000,
                AVVideoMaxKeyFrameIntervalKey: 60
            ]
        ]
        guard writer.canApply(outputSettings: vSettings, forMediaType: .video) else { return false }
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: vSettings)
        vIn.expectsMediaDataInRealTime = false
        vIn.transform = pref
        guard writer.canAdd(vIn) else { return false }
        writer.add(vIn)

        var aOut: AVAssetReaderTrackOutput?
        var aIn: AVAssetWriterInput?
        if let aTrack {
            let ao = AVAssetReaderTrackOutput(track: aTrack, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 44100,
                AVNumberOfChannelsKey: mono ? 1 : 2,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ])
            ao.alwaysCopiesSampleData = false
            let ai = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44100,
                AVNumberOfChannelsKey: mono ? 1 : 2,
                AVEncoderBitRateKey: audioKbps * 1000
            ])
            ai.expectsMediaDataInRealTime = false
            if reader.canAdd(ao) && writer.canAdd(ai) {
                reader.add(ao)
                writer.add(ai)
                aOut = ao
                aIn = ai
            }
        }

        guard reader.startReading(), writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)

        let group = DispatchGroup()
        group.enter()
        let vQueue = DispatchQueue(label: "sazzle.compress.video")
        let vRef = SendableRef((vOut, vIn))
        vIn.requestMediaDataWhenReady(on: vQueue) {
            let (ro, wi) = vRef.value
            while wi.isReadyForMoreMediaData {
                if let sample = ro.copyNextSampleBuffer() {
                    if !wi.append(sample) { break }
                } else {
                    wi.markAsFinished()
                    group.leave()
                    break
                }
            }
        }

        if let ao = aOut, let ai = aIn {
            group.enter()
            let aQueue = DispatchQueue(label: "sazzle.compress.audio")
            let aRef = SendableRef((ao, ai))
            ai.requestMediaDataWhenReady(on: aQueue) {
                let (ro, wi) = aRef.value
                while wi.isReadyForMoreMediaData {
                    if let sample = ro.copyNextSampleBuffer() {
                        if !wi.append(sample) { break }
                    } else {
                        wi.markAsFinished()
                        group.leave()
                        break
                    }
                }
            }
        }

        group.wait()
        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting { sem.signal() }
        sem.wait()
        if writer.status == .completed && FileManager.default.fileExists(atPath: output.path) {
            return true
        }
        try? FileManager.default.removeItem(at: output)
        return false
    }

    private static func muteWithAVFoundation(input: URL, output: URL) throws {
        let (duration, srcTrack, preferredTransform) = try syncLoad {
            let asset = AVURLAsset(url: input)
            let dur = try await asset.load(.duration)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard let track = tracks.first else {
                throw NSError(domain: "MediaEngine", code: 3, userInfo: [NSLocalizedDescriptionKey: "No video track found"])
            }
            let transform = try await track.load(.preferredTransform)
            return (dur, track, transform)
        }
        let composition = AVMutableComposition()
        guard let dstTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw NSError(domain: "MediaEngine", code: 3, userInfo: [NSLocalizedDescriptionKey: "No video track found"])
        }
        try dstTrack.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: srcTrack, at: .zero)
        dstTrack.preferredTransform = preferredTransform
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw NSError(domain: "MediaEngine", code: 4, userInfo: [NSLocalizedDescriptionKey: "Cannot export muted video"])
        }
        exporter.outputURL = output
        exporter.outputFileType = output.pathExtension.lowercased() == "mov" ? .mov : .mp4
        let sem = DispatchSemaphore(value: 0)
        exporter.exportAsynchronously { sem.signal() }
        sem.wait()
        if exporter.status != .completed {
            throw exporter.error ?? NSError(domain: "MediaEngine", code: 5, userInfo: [NSLocalizedDescriptionKey: "Mute failed"])
        }
    }

    private static func runCommand(_ exe: String, args: [String], name: String) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: exe)
        proc.arguments = args
        let err = Pipe()
        proc.standardOutput = Pipe()
        proc.standardError = err
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "Media tool failed"
            throw NSError(domain: "MediaEngine", code: 6, userInfo: [NSLocalizedDescriptionKey: "\"\(name)\": \(msg.suffix(220))"])
        }
    }
}
