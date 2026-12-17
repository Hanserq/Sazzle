import Foundation
import Speech

public struct SubtitleCue: Equatable {
    public var start: Double
    public var end: Double
    public var text: String
}

public enum TranscribeSubtitleEngine {
    public static let transcribeTargets: Set<String> = [
        "tr-srt", "tr-vtt", "tr-lrc", "tr-ass", "tr-sbv", "tr-ttml", "tr-txt", "tr-docx", "tr-md"
    ]

    public static let subtitleExtensions: Set<String> = [
        "srt", "vtt", "webvtt", "ass", "ssa", "lrc", "sbv", "ttml", "dfxp", "smi", "sami", "sub"
    ]

    public static func isSubtitleFile(_ url: URL) -> Bool {
        subtitleExtensions.contains(url.pathExtension.lowercased())
    }

    public static func convertSubtitle(input: URL, target: String, outDir: URL?) throws -> ConvertedItem {
        let data = try Data(contentsOf: input)
        let text = decodeText(data)
        let cues = parseSubtitles(text: text, ext: input.pathExtension.lowercased())
        guard !cues.isEmpty else {
            throw NSError(domain: "Subtitles", code: 1, userInfo: [NSLocalizedDescriptionKey: "\"\(input.lastPathComponent)\" has no subtitles Sazzle can read"])
        }
        return try writeOutput(cues: cues, input: input, target: target, outDir: outDir, language: nil)
    }

    public static func transcribeAndWrite(
        input: URL,
        target: String,
        outDir: URL?,
        whisperModelURL: URL?,
        whisperVADURL: URL?,
        whisperCLIPath: String?,
        ffmpegPath: String?,
        useAppleSpeechFallback: Bool,
        onProgress: (Int, Int) -> Void
    ) throws -> ConvertedItem {
        onProgress(5, 100)
        // Extract 16kHz mono WAV first
        let wavURL = FileManager.default.temporaryDirectory.appendingPathComponent("sazzle-asr-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: wavURL) }
        try convertTo16kMonoWAV(input: input, outputWAV: wavURL, ffmpegPath: ffmpegPath)
        onProgress(20, 100)

        var cues: [SubtitleCue] = []
        if !useAppleSpeechFallback, let cli = whisperCLIPath, let model = whisperModelURL {
            cues = try runWhisperCLI(cli: cli, model: model, vad: whisperVADURL, wav: wavURL)
            onProgress(90, 100)
        } else {
            cues = try runAppleOnDeviceSpeech(wav: wavURL)
            onProgress(90, 100)
        }

        if cues.isEmpty {
            throw NSError(domain: "Transcribe", code: 2, userInfo: [NSLocalizedDescriptionKey: "No speech detected in \"\(input.lastPathComponent)\""])
        }
        onProgress(100, 100)
        return try writeOutput(cues: cues, input: input, target: target, outDir: outDir, language: nil)
    }

    private static func convertTo16kMonoWAV(input: URL, outputWAV: URL, ffmpegPath: String?) throws {
        if let ffmpegPath {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: ffmpegPath)
            proc.arguments = ["-y", "-i", input.path, "-vn", "-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le", outputWAV.path]
            proc.standardOutput = Pipe()
            proc.standardError = Pipe()
            try proc.run()
            proc.waitUntilExit()
            if proc.terminationStatus == 0 { return }
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
        proc.arguments = ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", input.path, outputWAV.path]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            throw NSError(domain: "Transcribe", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not decode audio stream (install FFmpeg for exotic formats)"])
        }
    }

    private static func runWhisperCLI(cli: String, model: URL, vad: URL?, wav: URL) throws -> [SubtitleCue] {
        let outBase = FileManager.default.temporaryDirectory.appendingPathComponent("sazzle-wsp-\(UUID().uuidString)")
        let srtFile = URL(fileURLWithPath: outBase.path + ".srt")
        defer { try? FileManager.default.removeItem(at: srtFile) }

        var args = ["-m", model.path, "-f", wav.path, "-l", "auto", "--output-srt", "-of", outBase.path]
        if let vad, FileManager.default.fileExists(atPath: vad.path) {
            args += ["--vad", "--vad-model", vad.path]
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: cli)
        proc.arguments = args
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0,
              let srtData = try? Data(contentsOf: srtFile) else {
            throw NSError(domain: "Transcribe", code: 4, userInfo: [NSLocalizedDescriptionKey: "Whisper transcription failed"])
        }
        return parseSubtitles(text: decodeText(srtData), ext: "srt")
    }

    private static func runAppleOnDeviceSpeech(wav: URL) throws -> [SubtitleCue] {
        let sem = DispatchSemaphore(value: 0)
        var authStatus: SFSpeechRecognizerAuthorizationStatus = SFSpeechRecognizer.authorizationStatus()
        if authStatus == .notDetermined {
            SFSpeechRecognizer.requestAuthorization { status in
                authStatus = status
                sem.signal()
            }
            sem.wait()
        }
        guard authStatus == .authorized else {
            throw NSError(domain: "Transcribe", code: 5, userInfo: [NSLocalizedDescriptionKey: "Speech recognition permission denied in System Settings (or install Whisper in Settings -> Modules)."])
        }
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            throw NSError(domain: "Transcribe", code: 6, userInfo: [NSLocalizedDescriptionKey: "Apple Speech recognizer unavailable; install Whisper Small in Settings -> Modules."])
        }
        let request = SFSpeechURLRecognitionRequest(url: wav)
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        request.shouldReportPartialResults = false

        var resultCues: [SubtitleCue] = []
        var recError: Error?
        let recSem = DispatchSemaphore(value: 0)
        recognizer.recognitionTask(with: request) { result, error in
            if let error {
                recError = error
                recSem.signal()
                return
            }
            if let result, result.isFinal {
                let segs = result.bestTranscription.segments
                // Group into sentence-sized cues (~6s or punctuation)
                var currentWords: [String] = []
                var cueStart: Double?
                var cueEnd: Double = 0
                for seg in segs {
                    if cueStart == nil { cueStart = seg.timestamp }
                    currentWords.append(seg.substring)
                    cueEnd = seg.timestamp + seg.duration
                    let dur = cueEnd - (cueStart ?? cueEnd)
                    if dur >= 5.0 || seg.substring.hasSuffix(".") || seg.substring.hasSuffix("?") || seg.substring.hasSuffix("!") {
                        resultCues.append(SubtitleCue(start: cueStart ?? 0, end: max(cueEnd, (cueStart ?? 0) + 0.4), text: currentWords.joined(separator: " ")))
                        currentWords.removeAll()
                        cueStart = nil
                    }
                }
                if !currentWords.isEmpty {
                    resultCues.append(SubtitleCue(start: cueStart ?? 0, end: max(cueEnd, (cueStart ?? 0) + 0.4), text: currentWords.joined(separator: " ")))
                }
                recSem.signal()
            }
        }
        recSem.wait()
        if let recError { throw recError }
        return resultCues
    }

    // MARK: - Output Formatting

    private static func writeOutput(
        cues: [SubtitleCue],
        input: URL,
        target: String,
        outDir: URL?,
        language: String?
    ) throws -> ConvertedItem {
        let ext = String(target.dropFirst(3)) // tr-srt -> srt
        let title = input.deletingPathExtension().lastPathComponent
        let data: Data
        switch ext {
        case "srt": data = Data(writeSRT(cues).utf8)
        case "vtt": data = Data(writeVTT(cues).utf8)
        case "ass": data = Data(writeASS(cues, title: title).utf8)
        case "lrc": data = Data(writeLRC(cues).utf8)
        case "sbv": data = Data(writeSBV(cues).utf8)
        case "ttml": data = Data(writeTTML(cues).utf8)
        case "txt": data = Data(writePlainText(cues).utf8)
        case "md": data = Data(("# \(title)\n\n" + writeMarkdown(cues)).utf8)
        case "docx":
            var blocks: [OfficeDataEngine.DocBlock] = [.heading(1, title)]
            for cue in cues {
                blocks.append(.paragraph("[\(formatClockShort(cue.start))] \(cue.text)"))
            }
            data = try OfficeDataEngine.buildDocx(blocks: blocks)
        default:
            data = Data(writeSRT(cues).utf8)
        }

        let isTranscriptDoc = ["txt", "md", "docx"].contains(ext)
        let outURL = isTranscriptDoc
            ? OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "transcript", ext: ext)
            : OutputPath.siblingFile(for: input, outDir: outDir, ext: ext)
        try data.write(to: outURL, options: .atomic)
        let note = language.map { "\($0) · \(cues.count) cues" } ?? "\(cues.count) cues"
        return ConvertedItem(path: outURL.path, pages: 0, bytesBefore: nil, bytesAfter: UInt64(data.count), note: note)
    }

    // MARK: - Subtitle Parsers & Writers

    public static func decodeText(_ data: Data) -> String {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            return String(data: data.dropFirst(3), encoding: .utf8) ?? ""
        }
        if data.starts(with: [0xFF, 0xFE]) {
            return String(data: data.dropFirst(2), encoding: .utf16LittleEndian) ?? ""
        }
        if data.starts(with: [0xFE, 0xFF]) {
            return String(data: data.dropFirst(2), encoding: .utf16BigEndian) ?? ""
        }
        return String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .windowsCP1252)
            ?? String(decoding: data, as: UTF8.self)
    }

    public static func parseSubtitles(text rawText: String, ext: String) -> [SubtitleCue] {
        let text = rawText.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let cues: [SubtitleCue]
        if ext == "ass" || ext == "ssa" || text.contains("[Script Info]") || text.contains("\nDialogue:") {
            cues = parseASS(text)
        } else if ext == "lrc" || text.range(of: #"\[\d{1,2}:\d{2}(?:\.\d{1,3})?\]"#, options: .regularExpression) != nil {
            cues = parseLRC(text)
        } else if ext == "ttml" || ext == "dfxp" || text.contains("<tt") {
            cues = parseTTML(text)
        } else if ext == "sbv" || ext == "sub" {
            cues = parseSBV(text.replacingOccurrences(of: "[br]", with: "\n"))
        } else {
            cues = parseSRTOrVTT(text)
        }
        return cues.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.end >= $0.start }
            .sorted { $0.start < $1.start }
    }

    private static func parseSRTOrVTT(_ text: String) -> [SubtitleCue] {
        var cues: [SubtitleCue] = []
        let blocks = text.components(separatedBy: "\n\n")
        for block in blocks {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard let arrowIdx = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let times = lines[arrowIdx].components(separatedBy: "-->")
            guard times.count >= 2,
                  let start = parseTimestamp(times[0]),
                  let end = parseTimestamp(times[1].split(separator: " ").first.map(String.init) ?? "") else { continue }
            let body = lines[(arrowIdx + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            cues.append(SubtitleCue(start: start, end: end, text: stripTags(body)))
        }
        return cues
    }

    private static func parseSBV(_ text: String) -> [SubtitleCue] {
        var cues: [SubtitleCue] = []
        for block in text.components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n").map(String.init)
            guard lines.count >= 2 else { continue }
            let parts = lines[0].split(separator: ",").map(String.init)
            guard parts.count == 2, let s = parseTimestamp(parts[0]), let e = parseTimestamp(parts[1]) else { continue }
            cues.append(SubtitleCue(start: s, end: e, text: lines.dropFirst().joined(separator: "\n")))
        }
        return cues
    }

    private static func parseASS(_ text: String) -> [SubtitleCue] {
        var cues: [SubtitleCue] = []
        for line in text.split(separator: "\n") {
            guard line.hasPrefix("Dialogue:") else { continue }
            let payload = String(line.dropFirst(9))
            let parts = payload.split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 10,
                  let s = parseTimestamp(parts[1]),
                  let e = parseTimestamp(parts[2]) else { continue }
            let body = parts[9]
                .replacingOccurrences(of: #"\{[^}]*\}"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\N", with: "\n")
                .replacingOccurrences(of: "\\n", with: "\n")
            cues.append(SubtitleCue(start: s, end: e, text: body.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        return cues
    }

    private static func parseLRC(_ text: String) -> [SubtitleCue] {
        var raw: [(Double, String)] = []
        let regex = try? NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#)
        for line in text.split(separator: "\n").map(String.init) {
            guard let regex,
                  let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let mRange = Range(match.range(at: 1), in: line),
                  let sRange = Range(match.range(at: 2), in: line) else { continue }
            let mins = Double(line[mRange]) ?? 0
            let secs = Double(line[sRange]) ?? 0
            var frac = 0.0
            if match.range(at: 3).location != NSNotFound, let fRange = Range(match.range(at: 3), in: line) {
                let fStr = String(line[fRange])
                frac = (Double(fStr) ?? 0) / pow(10.0, Double(fStr.count))
            }
            let fullEnd = Range(match.range(at: 0), in: line)!.upperBound
            let txt = String(line[fullEnd...]).trimmingCharacters(in: .whitespaces)
            raw.append((mins * 60 + secs + frac, txt))
        }
        raw.sort { $0.0 < $1.0 }
        var cues: [SubtitleCue] = []
        for i in 0..<raw.count {
            let start = raw[i].0
            let end = i + 1 < raw.count ? max(start + 0.5, raw[i + 1].0) : start + 4.0
            if !raw[i].1.isEmpty {
                cues.append(SubtitleCue(start: start, end: end, text: raw[i].1))
            }
        }
        return cues
    }

    private static func parseTTML(_ text: String) -> [SubtitleCue] {
        var cues: [SubtitleCue] = []
        let pattern = #"<p\b[^>]*begin="([^"]+)"[^>]*end="([^"]+)"[^>]*>([\s\S]*?)</p>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        for m in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r1 = Range(m.range(at: 1), in: text),
                  let r2 = Range(m.range(at: 2), in: text),
                  let r3 = Range(m.range(at: 3), in: text),
                  let s = parseTimestamp(String(text[r1])),
                  let e = parseTimestamp(String(text[r2])) else { continue }
            let body = String(text[r3]).replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: .regularExpression)
            cues.append(SubtitleCue(start: s, end: e, text: stripTags(body).trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        return cues
    }

    private static func parseTimestamp(_ raw: String) -> Double? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "s", with: "")
        let parts = s.split(whereSeparator: { $0 == "," || $0 == "." })
        let clockParts = (parts.first ?? "").split(separator: ":")
        guard !clockParts.isEmpty && clockParts.count <= 3 else { return nil }
        var sec = 0.0
        for p in clockParts {
            guard let v = Double(p) else { return nil }
            sec = sec * 60 + v
        }
        if parts.count > 1, let frac = Double("0.\(parts[1])") { sec += frac }
        return sec
    }

    private static func stripTags(_ s: String) -> String {
        s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
    }

    public static func writeSRT(_ cues: [SubtitleCue]) -> String {
        cues.enumerated().map { idx, c in
            "\(idx + 1)\n\(formatSRT(c.start)) --> \(formatSRT(c.end))\n\(c.text)"
        }.joined(separator: "\n\n") + "\n"
    }

    public static func writeVTT(_ cues: [SubtitleCue]) -> String {
        "WEBVTT\n\n" + cues.map { c in
            "\(formatVTT(c.start)) --> \(formatVTT(c.end))\n\(c.text)"
        }.joined(separator: "\n\n") + "\n"
    }

    public static func writeSBV(_ cues: [SubtitleCue]) -> String {
        cues.map { c in
            "\(formatVTT(c.start)),\(formatVTT(c.end))\n\(c.text)"
        }.joined(separator: "\n\n") + "\n"
    }

    public static func writeLRC(_ cues: [SubtitleCue]) -> String {
        cues.map { c in
            let m = Int(c.start) / 60
            let s = c.start.truncatingRemainder(dividingBy: 60)
            return String(format: "[%02d:%05.2f]%@", m, s, c.text.replacingOccurrences(of: "\n", with: " "))
        }.joined(separator: "\n") + "\n"
    }

    public static func writeASS(_ cues: [SubtitleCue], title: String) -> String {
        var lines = [
            "[Script Info]",
            "Title: \(title)",
            "ScriptType: v4.00+",
            "[V4+ Styles]",
            "Format: Name, Fontname, Fontsize, PrimaryColour, BackColour, Bold, Italic, Alignment, MarginL, MarginR, MarginV, Encoding",
            "Style: Default,Arial,20,&H00FFFFFF,&H80000000,0,0,2,10,10,16,1",
            "[Events]",
            "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text",
        ]
        for c in cues {
            let txt = c.text.replacingOccurrences(of: "\n", with: "\\N")
            lines.append("Dialogue: 0,\(formatASS(c.start)),\(formatASS(c.end)),Default,,0,0,0,,\(txt)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func writeTTML(_ cues: [SubtitleCue]) -> String {
        let body = cues.map { c in
            let esc = c.text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: "\n", with: "<br/>")
            return "      <p begin=\"\(formatVTT(c.start))\" end=\"\(formatVTT(c.end))\">\(esc)</p>"
        }.joined(separator: "\n")
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <tt xmlns="http://www.w3.org/ns/ttml">
          <body>
            <div>
        \(body)
            </div>
          </body>
        </tt>
        """
    }

    private static func writePlainText(_ cues: [SubtitleCue]) -> String {
        cues.map { "[\(formatClockShort($0.start))] \($0.text.replacingOccurrences(of: "\n", with: " "))" }.joined(separator: "\n") + "\n"
    }

    private static func writeMarkdown(_ cues: [SubtitleCue]) -> String {
        cues.map { "**[\(formatClockShort($0.start))]** \($0.text.replacingOccurrences(of: "\n", with: " "))" }.joined(separator: "\n\n") + "\n"
    }

    private static func formatSRT(_ t: Double) -> String {
        let ms = Int((t * 1000).rounded())
        let h = ms / 3_600_000, m = (ms / 60_000) % 60, s = (ms / 1000) % 60, rem = ms % 1000
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, rem)
    }
    private static func formatVTT(_ t: Double) -> String {
        formatSRT(t).replacingOccurrences(of: ",", with: ".")
    }
    private static func formatASS(_ t: Double) -> String {
        let cs = Int((t * 100).rounded())
        let h = cs / 360_000, m = (cs / 6000) % 60, s = (cs / 100) % 60, rem = cs % 100
        return String(format: "%d:%02d:%02d.%02d", h, m, s, rem)
    }
    private static func formatClockShort(_ t: Double) -> String {
        let sec = Int(t)
        return String(format: "%02d:%02d", sec / 60, sec % 60)
    }
}
