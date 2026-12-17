import Foundation

public struct CoreText: Equatable {
    public let title: String
    public let hint: String
    public let badge: String?
}

public struct CompressEstimate: Equatable {
    public let id: String
    public let before: UInt64
    public let after: UInt64?
    public let note: String
    public let approximate: Bool
}

public struct CoreStatus: Equatable {
    public enum Tone: String {
        case idle, busy, ok, warn, error
    }
    public var title: String
    public var hint: String
    public var tone: Tone
    public var progress: Double?
    public var outputs: [String]
    public var isAI: Bool

    public init(title: String, hint: String, tone: Tone, progress: Double? = nil, outputs: [String] = [], isAI: Bool = false) {
        self.title = title
        self.hint = hint
        self.tone = tone
        self.progress = progress
        self.outputs = outputs
        self.isAI = isAI
    }
}

public enum ByteFormatter {
    public static func format(_ bytes: UInt64) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.0f KB", kb) }
        let mb = kb / 1024.0
        if mb < 1024 { return String(format: mb >= 10 ? "%.0f MB" : "%.1f MB", mb) }
        let gb = mb / 1024.0
        return String(format: "%.2f GB", gb)
    }
}

public enum CoreTextEngine {
    private static let categoryLabels: [RingId: String] = [
        .category: "Convert",
        .batch: "Batch",
        .photo: "Photo",
        .photoFormats: "Formats",
        .photoPro: "Pro / 3D",
        .photoTools: "Photo Tools",
        .photoCompress: "Compress",
        .photoUpscale: "Upscale",
        .photoTransform: "Transform",
        .office: "Office",
        .officeDocs: "Docs",
        .officeData: "Data",
        .officePdf: "PDF Tools",
        .video: "Video",
        .videoTools: "Video Tools",
        .videoUpscale: "Video AI",
        .music: "Music",
        .musicMore: "More Audio",
        .musicTranscribe: "Transcribe",
        .videoTranscribe: "Subtitles",
        .files: "Files",
        .filesMore: "Archives",
        .filesFonts: "Fonts",
        .size: "Size",
    ]

    public static func actionHint(id: String, fileCount: Int, mergeable: Bool) -> String {
        let merging = fileCount > 1 && mergeable
        switch id {
        case WorkshopCatalog.photoEditorId: return "to open in Photo Editor"
        case "clean": return "to strip metadata"
        case "copy-folder": return "to copy all files"
        case "zip", "zip-lock", "7z", "tar-gz": return fileCount > 1 ? "to pack all files" : "to archive"
        case "nobg": return fileCount > 1 ? "to cut out all photos" : "to remove background"
        case "colorize": return "to colour with AI"
        case _ where id.hasPrefix("up-"): return "to enlarge with AI"
        case "tr-srt", "tr-vtt": return "to make subtitles with AI"
        case _ where id.hasPrefix("tr-"): return "to write down what is said"
        case "square": return "to pad to 1:1 square"
        case "gif-anim": return "to combine into animated GIF"
        case "pptx" where merging: return "to combine into 1 presentation"
        case "pptx": return "to make PowerPoint slides"
        case "ico": return "for multi-size .ico"
        case "icns": return "for macOS .icns icon"
        case _ where id.hasPrefix("cmp-"): return "to compress file size"
        case _ where id.hasPrefix("rot-") || id.hasPrefix("flip-") || id == "grayscale": return "to transform photo"
        case "docx-ocr": return "to read scanned text into Word"
        case "pdf-ocr": return "to make scanned text searchable"
        case "pdf-numbers": return "to number every page"
        case "pdf-watermark": return "to stamp your words on every page"
        case "pdf-edit": return "to edit and sign"
        case "pdf-pages": return "to arrange the pages"
        case WorkshopCatalog.aiSummaryId: return "to explain it with AI"
        case "vid-compress": return "to shrink video file size"
        case "vid-mute": return "to strip audio track"
        case "vid-mp3": return "to extract audio track"
        case "vid-gif": return "to convert video clip to GIF"
        case "vid-1080p", "vid-720p": return "to resize video resolution"
        case "vup-turbo-1080p", "vup-turbo-4k": return "fast GPU clean + crisp upscale"
        case "vup-clean": return "to clean grain & noise"
        case "vup-clean-1080p", "vup-clean-4k": return "to degrain + upscale with AI"
        case _ where id.hasPrefix("vup-"): return "to upscale video with AI"
        case "sql": return "to generate SQL table & inserts"
        case "md-table": return "to export Markdown table"
        case "pdf" where merging: return "to merge into 1 PDF"
        default: return "to convert"
        }
    }

    public static func compute(
        open: Bool,
        dragging: Bool,
        picking: Bool,
        workshopOpen: Bool,
        ringId: RingId,
        rings: [RingId: Ring],
        hovered: String?,
        preset: String?,
        estimates: [String: CompressEstimate],
        fileCount: Int,
        mergeable: Bool,
        settingsSummary: String?,
        activeWorkspace: WorkspaceConfig,
        status: CoreStatus?,
        editingName: String?
    ) -> CoreText {
        if workshopOpen {
            let hoveredLabel = hovered.flatMap { RingLayout.labelOf($0) }
            if let hoveredLabel {
                return CoreText(title: hoveredLabel, hint: "Click to toggle", badge: "Workshop")
            }
            let title = activeWorkspace.mode == .direct ? activeWorkspace.name : (categoryLabels[ringId] ?? "Ring")
            return CoreText(title: title, hint: "Edit slots on panel", badge: "Workshop")
        }

        if let editingName {
            if let status { return CoreText(title: status.title, hint: status.hint, badge: nil) }
            return CoreText(title: "Editing", hint: editingName, badge: nil)
        }

        if open, let hovered, RingLayout.compressLevels.contains(hovered) {
            let level = (RingLayout.labelOf(hovered) ?? "").replacingOccurrences(of: "Compress · ", with: "")
            let badge = "Compress: \(level)"
            if let est = estimates[hovered], let after = est.after, est.before > 0 {
                let saved = Int(((1.0 - Double(after) / Double(est.before)) * 100.0).rounded())
                let approx = est.approximate ? "≈ " : ""
                let title = saved > 0 ? "\(ByteFormatter.format(est.before)) → \(approx)\(ByteFormatter.format(after))" : ByteFormatter.format(est.before)
                let hint = saved > 0 ? "−\(saved)% · \(est.note)" : "Already compact"
                return CoreText(title: title, hint: hint, badge: badge)
            }
            return CoreText(title: level, hint: estimates[hovered]?.note ?? "Working out the size…", badge: badge)
        }

        if open, ringId == .size {
            let presetLabel = preset.flatMap { RingLayout.labelOf($0) }
            return CoreText(
                title: presetLabel ?? "Compress or resize",
                hint: presetLabel != nil ? "\(dragging ? "Drop" : "Click"): same format, or release ⌥" : "Point to a level or a size",
                badge: nil
            )
        }

        if open {
            let verb = dragging ? "Release" : "Click"
            let presetLabel = preset.flatMap { RingLayout.labelOf($0) }
            let isAI = hovered == WorkshopCatalog.aiSummaryId || hovered?.hasPrefix("up-") == true || hovered?.hasPrefix("tr-") == true
            let badge: String? = isAI ? "On-device" : (presetLabel.map { "Size: \($0)" } ?? "Hold ⌥ to resize")

            if let hovered, let tile = rings[ringId]?.items.first(where: { $0.id == hovered }),
               let destination = tile.nav {
                let name = destination == .category ? "All Rooms" : (categoryLabels[destination] ?? tile.label)
                let title = tile.id == "back" ? "Back to \(name)" : name
                return CoreText(title: title, hint: dragging ? "Hold to open" : "Click or hover", badge: nil)
            }
            if ringId == .category && hovered == nil {
                let countHint = fileCount > 0 ? "\(fileCount == 1 ? "1 file" : "\(fileCount) files") · Pick a category" : "Pick a category"
                return CoreText(title: "Convert", hint: countHint, badge: badge)
            }
            if let hovered, let hoveredLabel = RingLayout.labelOf(hovered) {
                return CoreText(title: hoveredLabel, hint: "\(verb) \(actionHint(id: hovered, fileCount: fileCount, mergeable: mergeable))", badge: badge)
            }
            let title = categoryLabels[ringId] ?? (fileCount == 1 ? "1 file" : "\(fileCount) files")
            let filePrefix = fileCount == 1 ? "1 file · " : "\(fileCount) files · "
            let hint = dragging ? "\(filePrefix)Point to a format" : "\(filePrefix)Click a tile\n2-finger tap cancels"
            return CoreText(title: title, hint: hint, badge: badge)
        }

        let badge = settingsSummary ?? (activeWorkspace.id != "all-rooms" ? activeWorkspace.name : "Customize")
        if let status {
            return CoreText(title: status.title, hint: status.hint, badge: badge)
        }
        return CoreText(title: "Convert", hint: "Drop files here", badge: badge)
    }
}
