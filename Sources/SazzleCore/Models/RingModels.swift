import Foundation
import SwiftUI

public enum RingId: String, Codable, CaseIterable, Hashable {
    case category
    case batch
    case custom
    case photo
    case photoFormats = "photo-formats"
    case photoPro = "photo-pro"
    case photoTools = "photo-tools"
    case photoCompress = "photo-compress"
    case photoUpscale = "photo-upscale"
    case photoTransform = "photo-transform"
    case office
    case officeDocs = "office-docs"
    case officeData = "office-data"
    case officePdf = "office-pdf"
    case video
    case videoTools = "video-tools"
    case videoUpscale = "video-upscale"
    case music
    case musicMore = "music-more"
    case musicTranscribe = "music-transcribe"
    case videoTranscribe = "video-transcribe"
    case files
    case filesMore = "files-more"
    case filesFonts = "files-fonts"
    case size
}

public struct RingItem: Identifiable, Hashable, Codable {
    public let id: String
    public let label: String
    public let sub: String?
    public let disabled: Bool
    public let nav: RingId?
    public let preset: Bool

    public init(id: String, label: String, sub: String? = nil, disabled: Bool = false, nav: RingId? = nil, preset: Bool = false) {
        self.id = id
        self.label = label
        self.sub = sub
        self.disabled = disabled
        self.nav = nav
        self.preset = preset
    }
}

public struct Ring: Hashable {
    public let id: RingId
    public let items: [RingItem]
    public let start: Double
    public let sector: Double

    public init(id: RingId, items: [RingItem], start: Double = -.pi / 2) {
        self.id = id
        self.items = items
        self.start = start
        self.sector = (2 * .pi) / Double(max(items.count, 1))
    }

    public func angle(at index: Int) -> Double {
        start + Double(index) * sector
    }
}

public enum RingGeometry {
    public static let stageSize: CGFloat = 300
    public static let coreSize: CGFloat = 120
    public static let coreOpenScale: CGFloat = 0.86
    public static let deadZone: CGFloat = (coreSize / 2) * coreOpenScale
    public static let ringInner: CGFloat = deadZone + 6
    public static let ringOuter: CGFloat = 118
    public static let labelRadius: CGFloat = (ringInner + ringOuter) / 2
    public static let segmentGap: CGFloat = 3
    public static let segmentCorner: CGFloat = 7
    public static let hoverPop: CGFloat = 5
}

public enum RingZone: Equatable {
    case core
    case item(index: Int, item: RingItem)
}

public struct ZoneDetail: Equatable {
    public let zone: RingZone
    public let dx: Double
    public let dy: Double
    public let distance: Double
    public let angleDeg: Double
}

public enum RingLayout {
    public static let compressLevels: Set<String> = ["cmp-light", "cmp-balanced", "cmp-strong", "cmp-extreme"]

    public static func alignedSubRing(
        _ id: RingId,
        items: [RingItem],
        parent: Ring,
        viaNav: RingId,
        backNav: RingId
    ) -> Ring {
        let enterIdx = parent.items.firstIndex(where: { $0.nav == viaNav }) ?? 0
        let enterAngle = parent.start + Double(enterIdx) * parent.sector
        let backIdx = items.firstIndex(where: { $0.nav == backNav }) ?? 0
        let sector = (2 * .pi) / Double(max(items.count, 1))
        return Ring(id: id, items: items, start: enterAngle - Double(backIdx) * sector)
    }

    private static let categoryBase: Ring = Ring(
        id: .category,
        items: [
            RingItem(id: "cat-photo", label: "Photo", nav: .photo),
            RingItem(id: "cat-office", label: "Office", nav: .office),
            RingItem(id: "cat-video", label: "Video", nav: .video),
            RingItem(id: "cat-music", label: "Music", nav: .music),
            RingItem(id: "cat-files", label: "Files", nav: .files),
        ],
        start: -.pi / 2
    )

    private static let photoRing: Ring = Ring(
        id: .photo,
        items: [
            RingItem(id: "jpg", label: "JPG"),
            RingItem(id: "png", label: "PNG"),
            RingItem(id: "webp", label: "WEBP"),
            RingItem(id: "heic", label: "HEIC"),
            RingItem(id: "pdf", label: "PDF"),
            RingItem(id: "photo-edit", label: "Edit", sub: "studio"),
            RingItem(id: "photo-formats-nav", label: "Formats", sub: "•••", nav: .photoFormats),
            RingItem(id: "photo-tools-nav", label: "Tools", sub: "✦", nav: .photoTools),
            RingItem(id: "back", label: "Back", sub: "‹", nav: .category),
        ]
    )

    private static let photoFormats: Ring = alignedSubRing(
        .photoFormats,
        items: [
            RingItem(id: "avif", label: "AVIF"),
            RingItem(id: "tiff", label: "TIFF"),
            RingItem(id: "gif", label: "GIF"),
            RingItem(id: "bmp", label: "BMP"),
            RingItem(id: "ico", label: "ICO", sub: "multi"),
            RingItem(id: "icns", label: "ICNS", sub: "macOS"),
            RingItem(id: "photo-pro-nav", label: "Pro / 3D", sub: "•••", nav: .photoPro),
            RingItem(id: "back", label: "Back", sub: "‹", nav: .photo),
        ],
        parent: photoRing,
        viaNav: .photoFormats,
        backNav: .photo
    )

    private static let photoPro: Ring = alignedSubRing(
        .photoPro,
        items: [
            RingItem(id: "jpeg", label: "JPEG"),
            RingItem(id: "tga", label: "TGA", sub: "game"),
            RingItem(id: "exr", label: "EXR", sub: "32f HDR"),
            RingItem(id: "hdr", label: "HDR", sub: "RGBE"),
            RingItem(id: "qoi", label: "QOI", sub: "fast"),
            RingItem(id: "jxl", label: "JXL", sub: "lossless"),
            RingItem(id: "ppm", label: "PPM", sub: "netpbm"),
            RingItem(id: "svg", label: "SVG", sub: "embed"),
            RingItem(id: "back", label: "Back", sub: "‹", nav: .photoFormats),
        ],
        parent: photoFormats,
        viaNav: .photoPro,
        backNav: .photoFormats
    )

    private static let photoTools: Ring = alignedSubRing(
        .photoTools,
        items: [
            RingItem(id: "photo-compress-nav", label: "Compress", sub: "size", nav: .photoCompress),
            RingItem(id: "nobg", label: "Remove", sub: "BG"),
            RingItem(id: "photo-upscale-nav", label: "Upscale", sub: "AI ✦", nav: .photoUpscale),
            RingItem(id: "colorize", label: "Colorize", sub: "B&W"),
            RingItem(id: "photo-transform-nav", label: "Transform", sub: "↻", nav: .photoTransform),
            RingItem(id: "square", label: "Square", sub: "1:1"),
            RingItem(id: "gif-anim", label: "GIF", sub: "anim"),
            RingItem(id: "pptx", label: "Slides", sub: "pptx"),
            RingItem(id: "clean", label: "Clean", sub: "EXIF"),
            RingItem(id: "back", label: "Back", sub: "‹", nav: .photo),
        ],
        parent: photoRing,
        viaNav: .photoTools,
        backNav: .photo
    )

    private static let photoCompress: Ring = alignedSubRing(
        .photoCompress,
        items: [
            RingItem(id: "cmp-auto", label: "Auto", sub: "smaller"),
            RingItem(id: "cmp-1m", label: "1 MB", sub: "max"),
            RingItem(id: "cmp-500k", label: "500 KB", sub: "max"),
            RingItem(id: "cmp-200k", label: "200 KB", sub: "max"),
            RingItem(id: "cmp-100k", label: "100 KB", sub: "max"),
            RingItem(id: "cmp-lossless", label: "Lossless", sub: "exact"),
            RingItem(id: "back", label: "Back", sub: "‹", nav: .photoTools),
        ],
        parent: photoTools,
        viaNav: .photoCompress,
        backNav: .photoTools
    )

    private static let photoUpscale: Ring = alignedSubRing(
        .photoUpscale,
        items: [
            RingItem(id: "up-2x", label: "Photo", sub: "2×"),
            RingItem(id: "up-4x", label: "Photo", sub: "4×"),
            RingItem(id: "up-text-2x", label: "Text", sub: "2×"),
            RingItem(id: "up-text-4x", label: "Text", sub: "4×"),
            RingItem(id: "up-plain-2x", label: "Plain", sub: "2×"),
            RingItem(id: "up-plain-4x", label: "Plain", sub: "4×"),
            RingItem(id: "back", label: "Back", sub: "‹", nav: .photoTools),
        ],
        parent: photoTools,
        viaNav: .photoUpscale,
        backNav: .photoTools
    )

    private static let photoTransform: Ring = alignedSubRing(
        .photoTransform,
        items: [
            RingItem(id: "rot-r", label: "Rotate", sub: "90° ›"),
            RingItem(id: "rot-l", label: "Rotate", sub: "‹ 90°"),
            RingItem(id: "rot-180", label: "Rotate", sub: "180°"),
            RingItem(id: "flip-h", label: "Flip", sub: "horiz"),
            RingItem(id: "flip-v", label: "Flip", sub: "vert"),
            RingItem(id: "grayscale", label: "B&W", sub: "gray"),
            RingItem(id: "back", label: "Back", sub: "‹", nav: .photoTools),
        ],
        parent: photoTools,
        viaNav: .photoTransform,
        backNav: .photoTools
    )

    private static let officeRing: Ring = Ring(
        id: .office,
        items: [
            RingItem(id: "pdf", label: "PDF"),
            RingItem(id: "docx", label: "WORD", sub: "docx"),
            RingItem(id: "docx-ocr", label: "WORD", sub: "OCR"),
            RingItem(id: "xlsx", label: "EXCEL", sub: "xlsx"),
            RingItem(id: "pptx", label: "SLIDES", sub: "pptx"),
            RingItem(id: "csv", label: "CSV"),
            RingItem(id: "office-docs-nav", label: "Docs", sub: "•••", nav: .officeDocs),
            RingItem(id: "office-data-nav", label: "Data", sub: "•••", nav: .officeData),
            RingItem(id: "office-pdf-nav", label: "PDF", sub: "tools ✦", nav: .officePdf),
            RingItem(id: "back", label: "Back", sub: "‹", nav: .category),
        ]
    )

    private static let officeDocs: Ring = alignedSubRing(
        .officeDocs,
        items: [
            RingItem(id: "md", label: "MD", sub: "markdown"),
            RingItem(id: "txt", label: "TXT", sub: "plain"),
            RingItem(id: "html", label: "HTML", sub: "web"),
            RingItem(id: "rtf", label: "RTF", sub: "rich text"),
            RingItem(id: "epub", label: "EPUB", sub: "e-book"),
            RingItem(id: "odt", label: "ODT", sub: "open doc"),
            RingItem(id: "back", label: "Back", sub: "‹", nav: .office),
        ],
        parent: officeRing,
        viaNav: .officeDocs,
        backNav: .office
    )

    private static let officeData: Ring = alignedSubRing(
        .officeData,
        items: [
            RingItem(id: "json", label: "JSON"),
            RingItem(id: "tsv", label: "TSV", sub: "tabs"),
            RingItem(id: "yaml", label: "YAML"),
            RingItem(id: "xml", label: "XML"),
            RingItem(id: "sql", label: "SQL", sub: "insert"),
            RingItem(id: "md-table", label: "MD", sub: "table"),
            RingItem(id: "toml", label: "TOML", sub: "config"),
            RingItem(id: "jsonl", label: "JSONL", sub: "lines"),
            RingItem(id: "back", label: "Back", sub: "‹", nav: .office),
        ],
        parent: officeRing,
        viaNav: .officeData,
        backNav: .office
    )

    private static let officePdf: Ring = alignedSubRing(
        .officePdf,
        items: [
            RingItem(id: "pdf-edit", label: "Edit", sub: "PDF"),
            RingItem(id: "pdf-split", label: "Split", sub: "pages"),
            RingItem(id: "pdf-rotate", label: "Rotate", sub: "90° ›"),
            RingItem(id: "pdf-images", label: "Images", sub: "extract"),
            RingItem(id: "pdf-unlock", label: "Unlock", sub: "no limits"),
            RingItem(id: "pdf-ocr", label: "Searchable", sub: "OCR"),
            RingItem(id: "pdf-numbers", label: "Numbers", sub: "1 2 3"),
            RingItem(id: "pdf-watermark", label: "Watermark", sub: "text"),
            RingItem(id: "pdf-pages", label: "Pages", sub: "arrange"),
            RingItem(id: "back", label: "Back", sub: "‹", nav: .office),
        ],
        parent: officeRing,
        viaNav: .officePdf,
        backNav: .office
    )

    private static let videoRing: Ring = Ring(
        id: .video,
        items: [
            RingItem(id: "mp4", label: "MP4"),
            RingItem(id: "mov", label: "MOV"),
            RingItem(id: "webm", label: "WEBM"),
            RingItem(id: "mkv", label: "MKV"),
            RingItem(id: "avi", label: "AVI"),
            RingItem(id: "vid-gif", label: "GIF", sub: "clip"),
            RingItem(id: "video-tools-nav", label: "Tools", sub: "✦", nav: .videoTools),
            RingItem(id: "back", label: "Back", sub: "‹", nav: .category),
        ]
    )

    private static let videoTools: Ring = alignedSubRing(
        .videoTools,
        items: [
            RingItem(id: "vid-compress", label: "Compress", sub: "smaller"),
            RingItem(id: "vid-mute", label: "Mute", sub: "no audio"),
            RingItem(id: "vid-mp3", label: "Audio", sub: "extract"),
            RingItem(id: "video-upscale-nav", label: "Upscale", sub: "AI ✦", nav: .videoUpscale),
            RingItem(id: "vid-1080p", label: "1080p", sub: "Full HD"),
            RingItem(id: "vid-720p", label: "720p", sub: "HD"),
            RingItem(id: "flv", label: "FLV"),
            RingItem(id: "video-transcribe-nav", label: "Subtitles", sub: "✦", nav: .videoTranscribe),
            RingItem(id: "back", label: "Back", sub: "‹", nav: .video),
        ],
        parent: videoRing,
        viaNav: .videoTools,
        backNav: .video
    )

    private static let videoUpscale: Ring = alignedSubRing(
        .videoUpscale,
        items: [
            RingItem(id: "vup-turbo-1080p", label: "Fast 1080", sub: "degrain ⚡"),
            RingItem(id: "vup-turbo-4k", label: "Fast 4K", sub: "degrain ⚡"),
            RingItem(id: "vup-clean", label: "Clean Grain", sub: "denoise"),
            RingItem(id: "vup-clean-1080p", label: "Clean 1080", sub: "AI +"),
            RingItem(id: "vup-1080p", label: "AI 1080p", sub: "sharp"),
            RingItem(id: "vup-2k", label: "AI 2K", sub: "1440p"),
            RingItem(id: "vup-4k", label: "AI 4K", sub: "Ultra HD"),
            RingItem(id: "vup-fast", label: "AI Fast", sub: "2× compact"),
            RingItem(id: "back", label: "Back", sub: "‹", nav: .videoTools),
        ],
        parent: videoTools,
        viaNav: .videoUpscale,
        backNav: .videoTools
    )

    private static let musicRing: Ring = Ring(
        id: .music,
        items: [
            RingItem(id: "mp3", label: "MP3"),
            RingItem(id: "wav", label: "WAV"),
            RingItem(id: "m4a", label: "M4A", sub: "AAC"),
            RingItem(id: "flac", label: "FLAC"),
            RingItem(id: "ogg", label: "OGG"),
            RingItem(id: "music-more-nav", label: "More", sub: "•••", nav: .musicMore),
            RingItem(id: "music-transcribe-nav", label: "Transcribe", sub: "✦", nav: .musicTranscribe),
            RingItem(id: "back", label: "Back", sub: "‹", nav: .category),
        ]
    )

    private static let musicMore: Ring = alignedSubRing(
        .musicMore,
        items: [
            RingItem(id: "aiff", label: "AIFF", sub: "studio"),
            RingItem(id: "opus", label: "OPUS"),
            RingItem(id: "aac", label: "AAC"),
            RingItem(id: "caf", label: "CAF", sub: "Apple"),
            RingItem(id: "alac", label: "ALAC", sub: "lossless"),
            RingItem(id: "wma", label: "WMA"),
            RingItem(id: "back", label: "Back", sub: "‹", nav: .music),
        ],
        parent: musicRing,
        viaNav: .musicMore,
        backNav: .music
    )

    private static let transcribeItems: [RingItem] = [
        RingItem(id: "tr-srt", label: "SRT", sub: "subtitles"),
        RingItem(id: "tr-vtt", label: "VTT", sub: "web subs"),
        RingItem(id: "tr-lrc", label: "LRC", sub: "lyrics"),
        RingItem(id: "tr-ass", label: "ASS", sub: "styled"),
        RingItem(id: "tr-txt", label: "TXT", sub: "transcript"),
        RingItem(id: "tr-docx", label: "WORD", sub: "transcript"),
        RingItem(id: "tr-md", label: "MD", sub: "notes"),
    ]

    private static let musicTranscribe: Ring = alignedSubRing(
        .musicTranscribe,
        items: transcribeItems + [RingItem(id: "back", label: "Back", sub: "‹", nav: .music)],
        parent: musicRing,
        viaNav: .musicTranscribe,
        backNav: .music
    )

    private static let videoTranscribe: Ring = alignedSubRing(
        .videoTranscribe,
        items: transcribeItems + [RingItem(id: "back", label: "Back", sub: "‹", nav: .videoTools)],
        parent: videoTools,
        viaNav: .videoTranscribe,
        backNav: .videoTools
    )

    private static let filesRing: Ring = Ring(
        id: .files,
        items: [
            RingItem(id: "zip", label: "ZIP"),
            RingItem(id: "7z", label: "7Z", sub: "smallest"),
            RingItem(id: "tar-gz", label: "TAR.GZ"),
            RingItem(id: "extract", label: "Extract", sub: "unzip"),
            RingItem(id: "zip-lock", label: "ZIP", sub: "password"),
            RingItem(id: "files-more-nav", label: "More", sub: "•••", nav: .filesMore),
            RingItem(id: "files-fonts-nav", label: "Fonts", sub: "Aa", nav: .filesFonts),
            RingItem(id: "back", label: "Back", sub: "‹", nav: .category),
        ]
    )

    private static let filesMore: Ring = alignedSubRing(
        .filesMore,
        items: [
            RingItem(id: "tar", label: "TAR", sub: "plain"),
            RingItem(id: "tar-xz", label: "TAR.XZ", sub: "small"),
            RingItem(id: "tar-zst", label: "TAR.ZST", sub: "fast"),
            RingItem(id: "tar-bz2", label: "TAR.BZ2"),
            RingItem(id: "7z-lock", label: "7Z", sub: "password"),
            RingItem(id: "cbz", label: "CBZ", sub: "comics"),
            RingItem(id: "back", label: "Back", sub: "‹", nav: .files),
        ],
        parent: filesRing,
        viaNav: .filesMore,
        backNav: .files
    )

    private static let filesFonts: Ring = alignedSubRing(
        .filesFonts,
        items: [
            RingItem(id: "font-desktop", label: "TTF/OTF", sub: "desktop"),
            RingItem(id: "woff", label: "WOFF", sub: "web"),
            RingItem(id: "woff2", label: "WOFF2", sub: "web, small"),
            RingItem(id: "eot", label: "EOT", sub: "old IE"),
            RingItem(id: "back", label: "Back", sub: "‹", nav: .files),
        ],
        parent: filesRing,
        viaNav: .filesFonts,
        backNav: .files
    )

    public static let sizeRing: Ring = Ring(
        id: .size,
        items: [
            RingItem(id: "cmp-light", label: "Light", sub: "subtle"),
            RingItem(id: "cmp-balanced", label: "Balanced", sub: "smaller"),
            RingItem(id: "cmp-strong", label: "Strong", sub: "much smaller"),
            RingItem(id: "cmp-extreme", label: "Extreme", sub: "tiny"),
            RingItem(id: "half", label: "50%", sub: "size", preset: true),
            RingItem(id: "1080p", label: "1080p", sub: "1920 px", preset: true),
            RingItem(id: "720p", label: "720p", sub: "1280 px", preset: true),
            RingItem(id: "original", label: "Original", sub: "size", preset: true),
        ]
    )

    public static let baseRings: [RingId: Ring] = [
        .category: categoryBase,
        .custom: photoRing,
        .photo: photoRing,
        .photoFormats: photoFormats,
        .photoPro: photoPro,
        .photoTools: photoTools,
        .photoCompress: photoCompress,
        .photoUpscale: photoUpscale,
        .photoTransform: photoTransform,
        .office: officeRing,
        .officeDocs: officeDocs,
        .officeData: officeData,
        .officePdf: officePdf,
        .video: videoRing,
        .videoTools: videoTools,
        .videoUpscale: videoUpscale,
        .music: musicRing,
        .musicMore: musicMore,
        .musicTranscribe: musicTranscribe,
        .videoTranscribe: videoTranscribe,
        .files: filesRing,
        .filesMore: filesMore,
        .filesFonts: filesFonts,
        .size: sizeRing,
    ]

    public static let customLabels: [String: String] = [
        "docx-ocr": "WORD OCR",
        "nobg": "Remove BG",
        "copy-folder": "New Folder",
        "photo-edit": "Photo Editor",
        "colorize": "Colorize",
        "up-2x": "Upscale Photo 2×",
        "up-4x": "Upscale Photo 4×",
        "up-text-2x": "Upscale Text 2×",
        "up-text-4x": "Upscale Text 4×",
        "up-plain-2x": "Upscale Plain 2×",
        "up-plain-4x": "Upscale Plain 4×",
        "gif-anim": "Animated GIF",
        "cmp-auto": "Auto Compress",
        "cmp-light": "Compress · Light",
        "cmp-balanced": "Compress · Balanced",
        "cmp-strong": "Compress · Strong",
        "cmp-extreme": "Compress · Extreme",
        "cmp-1m": "Max 1 MB",
        "cmp-500k": "Max 500 KB",
        "cmp-200k": "Max 200 KB",
        "cmp-100k": "Max 100 KB",
        "cmp-lossless": "Lossless",
        "rot-r": "Rotate 90° CW",
        "rot-l": "Rotate 90° CCW",
        "rot-180": "Rotate 180°",
        "flip-h": "Flip Horizontal",
        "flip-v": "Flip Vertical",
        "grayscale": "Grayscale",
        "square": "Square 1:1",
        "md-table": "MD Table",
        "vid-gif": "Video → GIF",
        "vid-compress": "Compress Video",
        "vid-mute": "Mute Video",
        "vid-mp3": "Extract Audio",
        "vid-1080p": "1080p Video",
        "vid-720p": "720p Video",
        "vup-turbo-1080p": "Fast Clean & Upscale → 1080p",
        "vup-turbo-4k": "Fast Clean & Upscale → 4K",
        "vup-1080p": "AI Upscale Video → 1080p",
        "vup-2k": "AI Upscale Video → 2K",
        "vup-4k": "AI Upscale Video → 4K",
        "vup-clean": "Clean Video Grain & Artifacts",
        "vup-clean-1080p": "Clean Grain + AI 1080p",
        "vup-clean-4k": "Clean Grain + AI 4K",
        "vup-fast": "AI Fast Video 2×",
        "ai-summary": "AI Summary",
        "tr-srt": "Subtitles (SRT)",
        "tr-vtt": "Subtitles (VTT)",
        "tr-txt": "Transcript",
        "tr-docx": "Transcript (Word)",
        "tr-md": "Transcript (MD)",
        "tr-lrc": "Lyrics (LRC)",
        "tr-ass": "Subtitles (ASS)",
        "tr-sbv": "Subtitles (SBV)",
        "tr-ttml": "Subtitles (TTML)",
        "tar-gz": "TAR.GZ",
        "tar-xz": "TAR.XZ",
        "tar-zst": "TAR.ZST",
        "tar-bz2": "TAR.BZ2",
        "cbz": "Comic Book (CBZ)",
        "jsonl": "JSON Lines",
        "extract": "Extract",
        "zip-lock": "Locked ZIP",
        "7z-lock": "Locked 7Z",
        "font-desktop": "TTF/OTF",
        "pdf-split": "Split PDF",
        "pdf-rotate": "Rotate PDF",
        "pdf-images": "PDF Images",
        "pdf-unlock": "Unlock PDF",
        "pdf-ocr": "Searchable PDF",
        "pdf-numbers": "Number Pages",
        "pdf-watermark": "Watermark PDF",
        "pdf-pages": "Arrange Pages",
        "pdf-edit": "Edit PDF",
    ]

    public static func labelOf(_ id: String) -> String? {
        if let custom = customLabels[id] { return custom }
        for ring in baseRings.values {
            if let item = ring.items.first(where: { $0.id == id }) {
                return item.label
            }
        }
        return nil
    }

    public static func zoneAt(point: CGPoint, center: CGPoint, ring: Ring) -> ZoneDetail {
        let dx = Double(point.x - center.x)
        let dy = Double(point.y - center.y)
        let distance = hypot(dx, dy)
        var rel = (atan2(dy, dx) - ring.start).truncatingRemainder(dividingBy: 2 * .pi)
        if rel < 0 { rel += 2 * .pi }
        let index = Int((rel / ring.sector).rounded()) % max(ring.items.count, 1)
        let angleDeg = rel * 180 / .pi
        let zone: RingZone = (distance <= Double(RingGeometry.deadZone) || ring.items.isEmpty)
            ? .core
            : .item(index: index, item: ring.items[index])
        return ZoneDetail(zone: zone, dx: dx, dy: dy, distance: distance, angleDeg: angleDeg)
    }

    public static func segmentPath(
        ring: Ring,
        index: Int,
        center: CGPoint = .zero,
        inner: CGFloat = RingGeometry.ringInner,
        outer: CGFloat = RingGeometry.ringOuter,
        gap: CGFloat = RingGeometry.segmentGap,
        corner: CGFloat = RingGeometry.segmentCorner
    ) -> Path {
        let mid = ring.angle(at: index)
        func half(_ rad: CGFloat) -> Double {
            let arg = min(0.99, max(-0.99, Double(gap / 2 / rad)))
            return ring.sector / 2 - asin(arg)
        }
        func polar(_ r: CGFloat, _ a: Double) -> CGPoint {
            CGPoint(x: center.x + CGFloat(cos(a)) * r, y: center.y + CGFloat(sin(a)) * r)
        }
        func lerp(_ p: CGPoint, _ q: CGPoint, _ t: CGFloat) -> CGPoint {
            CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t)
        }

        let ho = half(outer)
        let hi = half(inner)
        let o0 = polar(outer, mid - ho)
        let o1 = polar(outer, mid + ho)
        let i1 = polar(inner, mid + hi)
        let i0 = polar(inner, mid - hi)
        let side = hypot(o1.x - i1.x, o1.y - i1.y)
        let t = min(0.45, corner / max(side, 1))

        let oStart = polar(outer, mid - ho + Double(corner / outer))
        let iEnd = polar(inner, mid + hi - Double(corner / inner))

        var path = Path()
        path.move(to: oStart)
        path.addArc(
            center: center,
            radius: outer,
            startAngle: .radians(mid - ho + Double(corner / outer)),
            endAngle: .radians(mid + ho - Double(corner / outer)),
            clockwise: false
        )
        path.addQuadCurve(to: lerp(o1, i1, t), control: o1)
        path.addLine(to: lerp(i1, o1, t))
        path.addQuadCurve(to: iEnd, control: i1)
        path.addArc(
            center: center,
            radius: inner,
            startAngle: .radians(mid + hi - Double(corner / inner)),
            endAngle: .radians(mid - hi + Double(corner / inner)),
            clockwise: true
        )
        path.addQuadCurve(to: lerp(i0, o0, t), control: i0)
        path.addLine(to: lerp(o0, i0, t))
        path.addQuadCurve(to: oStart, control: o0)
        path.closeSubpath()
        return path
    }
}
