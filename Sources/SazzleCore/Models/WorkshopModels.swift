import Foundation

public enum CatalogCategory: String, CaseIterable, Codable, Identifiable {
    case all
    case photo
    case photoTools = "photo-tools"
    case compress
    case office
    case data
    case video
    case music
    case speech
    case files
    case nav

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .all: return "All"
        case .photo: return "Photo"
        case .photoTools: return "Photo Tools"
        case .compress: return "Compress"
        case .office: return "Office & Docs"
        case .data: return "Data & Sheets"
        case .video: return "Video"
        case .music: return "Music"
        case .speech: return "Transcribe"
        case .files: return "Archives"
        case .nav: return "Sub-Rings"
        }
    }
}

public struct CatalogEntry: Identifiable, Hashable {
    public let item: RingItem
    public let title: String
    public let category: CatalogCategory

    public var id: String { item.id }
    public var label: String { item.label }
    public var sub: String? { item.sub }
    public var nav: RingId? { item.nav }

    public init(id: String, label: String, sub: String? = nil, nav: RingId? = nil, title: String, category: CatalogCategory) {
        self.item = RingItem(id: id, label: label, sub: sub, nav: nav)
        self.title = title
        self.category = category
    }
}

public enum WorkspaceMode: String, Codable {
    case rooms
    case direct
}

public struct WorkspaceConfig: Identifiable, Codable, Equatable {
    public var id: String
    public var name: String
    public var mode: WorkspaceMode
    public var customSlots: [String]
    public var roomSlots: [String: [String]]
    public var builtin: Bool

    public init(id: String, name: String, mode: WorkspaceMode, customSlots: [String], roomSlots: [String: [String]] = [:], builtin: Bool = false) {
        self.id = id
        self.name = name
        self.mode = mode
        self.customSlots = customSlots
        self.roomSlots = roomSlots
        self.builtin = builtin
    }
}

public struct WorkspacesState: Codable, Equatable {
    public var activeId: String
    public var workspaces: [WorkspaceConfig]
}

public enum WorkshopCatalog {
    public static let aiSummaryId = "ai-summary"
    public static let photoEditorId = "photo-edit"
    public static let pdfEditorId = "pdf-edit"
    public static let pdfPagesId = "pdf-pages"
    public static let minSlots = 2
    public static let maxSlots = 10

    public static let editableRings: [(id: RingId, label: String, group: String)] = [
        (.category, "Lobby (Rooms)", "Main"),
        (.photo, "Photo Main", "Photo"),
        (.photoFormats, "Photo Formats", "Photo"),
        (.photoPro, "Photo Pro / 3D", "Photo"),
        (.photoTools, "Photo Tools", "Photo"),
        (.office, "Office Main", "Office"),
        (.officeDocs, "Office Docs", "Office"),
        (.officeData, "Office Data", "Office"),
        (.officePdf, "Office PDF Tools", "Office"),
        (.video, "Video Main", "Video"),
        (.videoTools, "Video Tools", "Video"),
        (.videoUpscale, "Video AI Upscale", "Video"),
        (.music, "Music Main", "Music"),
        (.musicMore, "Music More", "Music"),
        (.musicTranscribe, "Music Transcribe", "Music"),
        (.videoTranscribe, "Video Subtitles", "Video"),
        (.files, "Files Main", "Files"),
        (.filesMore, "Files More", "Files"),
        (.filesFonts, "Files Fonts", "Files"),
    ]

    public static let entries: [CatalogEntry] = [
        // Photo Formats
        CatalogEntry(id: "jpg", label: "JPG", title: "JPG Image", category: .photo),
        CatalogEntry(id: "png", label: "PNG", title: "PNG Lossless", category: .photo),
        CatalogEntry(id: "webp", label: "WEBP", title: "WebP Image", category: .photo),
        CatalogEntry(id: "heic", label: "HEIC", title: "Apple HEIC", category: .photo),
        CatalogEntry(id: "avif", label: "AVIF", title: "AVIF Image", category: .photo),
        CatalogEntry(id: "gif", label: "GIF", title: "Static GIF", category: .photo),
        CatalogEntry(id: "tiff", label: "TIFF", title: "TIFF Archival", category: .photo),
        CatalogEntry(id: "bmp", label: "BMP", title: "Bitmap BMP", category: .photo),
        CatalogEntry(id: "ico", label: "ICO", sub: "multi", title: "Windows Multi-Size .ICO", category: .photo),
        CatalogEntry(id: "icns", label: "ICNS", sub: "macOS", title: "macOS App Icon .ICNS", category: .photo),
        CatalogEntry(id: "svg", label: "SVG", sub: "embed", title: "SVG Vector Wrapper", category: .photo),
        CatalogEntry(id: "tga", label: "TGA", sub: "game", title: "Truevision TGA (Game/VFX)", category: .photo),
        CatalogEntry(id: "exr", label: "EXR", sub: "32f HDR", title: "OpenEXR 32-bit HDR", category: .photo),
        CatalogEntry(id: "hdr", label: "HDR", sub: "RGBE", title: "Radiance HDR", category: .photo),
        CatalogEntry(id: "qoi", label: "QOI", sub: "fast", title: "Quite OK Image (QOI)", category: .photo),
        CatalogEntry(id: "jxl", label: "JXL", sub: "lossless", title: "JPEG XL, lossless (.jxl)", category: .photo),
        CatalogEntry(id: "ppm", label: "PPM", sub: "netpbm", title: "Netpbm PPM", category: .photo),
        CatalogEntry(id: "jpeg", label: "JPEG", title: "JPEG (.jpeg ext)", category: .photo),

        // Photo Smart Tools
        CatalogEntry(id: photoEditorId, label: "Edit", sub: "studio", title: "Photo Editor (Crop, Adjust, Looks, Resize)", category: .photoTools),
        CatalogEntry(id: "nobg", label: "Remove", sub: "BG", title: "AI Remove Background", category: .photoTools),
        CatalogEntry(id: "colorize", label: "Colorize", sub: "B&W", title: "AI Colorize a black-and-white photo", category: .photoTools),
        CatalogEntry(id: "up-2x", label: "Photo", sub: "2×", title: "AI Upscale Photo 2× (colour, texture, faces)", category: .photoTools),
        CatalogEntry(id: "up-4x", label: "Photo", sub: "4×", title: "AI Upscale Photo 4× (colour, texture, faces)", category: .photoTools),
        CatalogEntry(id: "up-text-2x", label: "Text", sub: "2×", title: "AI Upscale Text 2× (documents, screenshots, chats)", category: .photoTools),
        CatalogEntry(id: "up-text-4x", label: "Text", sub: "4×", title: "AI Upscale Text 4× (documents, screenshots, chats)", category: .photoTools),
        CatalogEntry(id: "up-plain-2x", label: "Plain", sub: "2×", title: "AI Upscale 2×, colours untouched", category: .photoTools),
        CatalogEntry(id: "up-plain-4x", label: "Plain", sub: "4×", title: "AI Upscale 4×, colours untouched", category: .photoTools),
        CatalogEntry(id: "clean", label: "Clean", sub: "EXIF", title: "Strip EXIF & GPS Metadata", category: .photoTools),
        CatalogEntry(id: "square", label: "Square", sub: "1:1", title: "Pad to 1:1 Square", category: .photoTools),
        CatalogEntry(id: "gif-anim", label: "GIF", sub: "anim", title: "Combine Photos → Animated GIF", category: .photoTools),
        CatalogEntry(id: "cmp-auto", label: "Auto", sub: "smaller", title: "Auto Compress Photo", category: .photoTools),
        CatalogEntry(id: "cmp-1m", label: "1 MB", sub: "max", title: "Compress Under 1 MB", category: .photoTools),
        CatalogEntry(id: "cmp-500k", label: "500 KB", sub: "max", title: "Compress Under 500 KB", category: .photoTools),
        CatalogEntry(id: "cmp-200k", label: "200 KB", sub: "max", title: "Compress Under 200 KB", category: .photoTools),
        CatalogEntry(id: "cmp-100k", label: "100 KB", sub: "max", title: "Compress Under 100 KB", category: .photoTools),
        CatalogEntry(id: "cmp-lossless", label: "Lossless", sub: "exact", title: "Lossless Optimize", category: .photoTools),
        CatalogEntry(id: "rot-r", label: "Rotate", sub: "90° ›", title: "Rotate 90° Clockwise", category: .photoTools),
        CatalogEntry(id: "rot-l", label: "Rotate", sub: "‹ 90°", title: "Rotate 90° Counter-Clockwise", category: .photoTools),
        CatalogEntry(id: "rot-180", label: "Rotate", sub: "180°", title: "Rotate 180°", category: .photoTools),
        CatalogEntry(id: "flip-h", label: "Flip", sub: "horiz", title: "Flip Horizontal", category: .photoTools),
        CatalogEntry(id: "flip-v", label: "Flip", sub: "vert", title: "Flip Vertical", category: .photoTools),
        CatalogEntry(id: "grayscale", label: "B&W", sub: "gray", title: "Convert to Grayscale (B&W)", category: .photoTools),

        // Compress levels
        CatalogEntry(id: "cmp-light", label: "Light", sub: "compress", title: "Compress · Light (looks the same)", category: .compress),
        CatalogEntry(id: "cmp-balanced", label: "Balanced", sub: "compress", title: "Compress · Balanced", category: .compress),
        CatalogEntry(id: "cmp-strong", label: "Strong", sub: "compress", title: "Compress · Strong", category: .compress),
        CatalogEntry(id: "cmp-extreme", label: "Extreme", sub: "compress", title: "Compress · Extreme (smallest)", category: .compress),

        // Office & Documents
        CatalogEntry(id: "pdf", label: "PDF", title: "PDF Document (or Merge Photos)", category: .office),
        CatalogEntry(id: "docx", label: "WORD", sub: "docx", title: "Word Document (.docx)", category: .office),
        CatalogEntry(id: "docx-ocr", label: "WORD", sub: "OCR", title: "Word OCR (Read Scanned Text)", category: .office),
        CatalogEntry(id: "pptx", label: "SLIDES", sub: "pptx", title: "PowerPoint Presentation (.pptx)", category: .office),
        CatalogEntry(id: "md", label: "MD", sub: "markdown", title: "Markdown (.md)", category: .office),
        CatalogEntry(id: "txt", label: "TXT", sub: "plain", title: "Plain Text (.txt)", category: .office),
        CatalogEntry(id: "html", label: "HTML", sub: "web", title: "HTML Web Page (.html)", category: .office),
        CatalogEntry(id: "rtf", label: "RTF", sub: "rich text", title: "Rich Text Format (.rtf)", category: .office),
        CatalogEntry(id: "epub", label: "EPUB", sub: "e-book", title: "EPUB E-Book (.epub)", category: .office),
        CatalogEntry(id: "odt", label: "ODT", sub: "open doc", title: "OpenDocument Text (.odt)", category: .office),
        CatalogEntry(id: "pdf-split", label: "Split", sub: "pages", title: "Split PDF (every page its own PDF)", category: .office),
        CatalogEntry(id: "pdf-rotate", label: "Rotate", sub: "90° ›", title: "Rotate PDF Pages 90° Clockwise", category: .office),
        CatalogEntry(id: "pdf-images", label: "Images", sub: "extract", title: "Extract Pictures from a PDF", category: .office),
        CatalogEntry(id: "pdf-unlock", label: "Unlock", sub: "no limits", title: "Remove PDF Restrictions", category: .office),
        CatalogEntry(id: "pdf-ocr", label: "Searchable", sub: "OCR", title: "Searchable PDF (OCR text layer)", category: .office),
        CatalogEntry(id: "pdf-numbers", label: "Numbers", sub: "1 2 3", title: "Number every page of a PDF", category: .office),
        CatalogEntry(id: "pdf-watermark", label: "Watermark", sub: "text", title: "Watermark every page of a PDF", category: .office),
        CatalogEntry(id: pdfEditorId, label: "Edit", sub: "PDF", title: "PDF Studio (annotate, sign and organize)", category: .office),
        CatalogEntry(id: pdfPagesId, label: "Pages", sub: "arrange", title: "Arrange PDF pages (reorder, turn, remove)", category: .office),
        CatalogEntry(id: aiSummaryId, label: "AI ✦", sub: "summary", title: "AI Summary (Apple Intelligence)", category: .office),

        // Spreadsheets & Data
        CatalogEntry(id: "xlsx", label: "EXCEL", sub: "xlsx", title: "Excel Workbook (.xlsx)", category: .data),
        CatalogEntry(id: "csv", label: "CSV", title: "CSV Comma-Separated (.csv)", category: .data),
        CatalogEntry(id: "tsv", label: "TSV", sub: "tabs", title: "TSV Tab-Separated (.tsv)", category: .data),
        CatalogEntry(id: "json", label: "JSON", title: "JSON Records (.json)", category: .data),
        CatalogEntry(id: "yaml", label: "YAML", title: "YAML Data (.yaml)", category: .data),
        CatalogEntry(id: "xml", label: "XML", title: "XML Workbook (.xml)", category: .data),
        CatalogEntry(id: "sql", label: "SQL", sub: "insert", title: "SQL CREATE + INSERT (.sql)", category: .data),
        CatalogEntry(id: "md-table", label: "MD", sub: "table", title: "Markdown Table (.md)", category: .data),
        CatalogEntry(id: "toml", label: "TOML", sub: "config", title: "TOML (.toml)", category: .data),
        CatalogEntry(id: "jsonl", label: "JSONL", sub: "lines", title: "JSON Lines (.jsonl)", category: .data),

        // Video
        CatalogEntry(id: "mp4", label: "MP4", title: "MP4 Video (H.264)", category: .video),
        CatalogEntry(id: "mov", label: "MOV", title: "QuickTime MOV Video", category: .video),
        CatalogEntry(id: "webm", label: "WEBM", title: "WebM Video (VP9)", category: .video),
        CatalogEntry(id: "mkv", label: "MKV", title: "Matroska MKV Video", category: .video),
        CatalogEntry(id: "avi", label: "AVI", title: "AVI Video", category: .video),
        CatalogEntry(id: "flv", label: "FLV", title: "Flash FLV Video", category: .video),
        CatalogEntry(id: "vid-gif", label: "GIF", sub: "clip", title: "Video Clip → Animated GIF", category: .video),
        CatalogEntry(id: "vid-compress", label: "Compress", sub: "smaller", title: "Compress Video Size", category: .video),
        CatalogEntry(id: "vid-mute", label: "Mute", sub: "no audio", title: "Remove Audio from Video", category: .video),
        CatalogEntry(id: "vid-mp3", label: "Audio", sub: "extract", title: "Extract Audio from Video", category: .video),
        CatalogEntry(id: "vid-1080p", label: "1080p", sub: "Full HD", title: "Resize Video to 1080p", category: .video),
        CatalogEntry(id: "vid-720p", label: "720p", sub: "HD", title: "Resize Video to 720p", category: .video),
        CatalogEntry(id: "vup-turbo-1080p", label: "Fast 1080", sub: "degrain ⚡", title: "Fast GPU Degrain + Upscale → 1080p (~20s/min)", category: .video),
        CatalogEntry(id: "vup-turbo-4k", label: "Fast 4K", sub: "degrain ⚡", title: "Fast GPU Degrain + Upscale → 4K UHD (~25s/min)", category: .video),
        CatalogEntry(id: "vup-1080p", label: "AI 1080p", sub: "sharp", title: "AI Upscale Video → 1080p Full HD", category: .video),
        CatalogEntry(id: "vup-2k", label: "AI 2K", sub: "1440p", title: "AI Upscale Video → 2K QHD", category: .video),
        CatalogEntry(id: "vup-4k", label: "AI 4K", sub: "Ultra HD", title: "AI Upscale Video → 4K UHD", category: .video),
        CatalogEntry(id: "vup-clean", label: "Clean Grain", sub: "denoise", title: "Clean Old Grain & Artifacts (Video)", category: .video),
        CatalogEntry(id: "vup-clean-1080p", label: "Clean 1080", sub: "degrain+", title: "Clean Grain + AI Upscale → 1080p", category: .video),
        CatalogEntry(id: "vup-clean-4k", label: "Clean 4K", sub: "degrain+", title: "Clean Grain + AI Upscale → 4K", category: .video),
        CatalogEntry(id: "vup-fast", label: "AI Fast", sub: "2× compact", title: "Fast AI Video Upscale 2×", category: .video),

        // Music / Audio
        CatalogEntry(id: "mp3", label: "MP3", title: "MP3 Audio", category: .music),
        CatalogEntry(id: "wav", label: "WAV", title: "WAV Uncompressed PCM", category: .music),
        CatalogEntry(id: "m4a", label: "M4A", sub: "AAC", title: "M4A / AAC Audio", category: .music),
        CatalogEntry(id: "flac", label: "FLAC", title: "FLAC Lossless Audio", category: .music),
        CatalogEntry(id: "ogg", label: "OGG", title: "OGG Vorbis Audio", category: .music),
        CatalogEntry(id: "aiff", label: "AIFF", sub: "studio", title: "AIFF Studio Audio", category: .music),
        CatalogEntry(id: "opus", label: "OPUS", title: "Opus Audio", category: .music),
        CatalogEntry(id: "aac", label: "AAC", title: "Raw AAC Audio", category: .music),
        CatalogEntry(id: "caf", label: "CAF", sub: "Apple", title: "Apple CoreAudio (.caf)", category: .music),
        CatalogEntry(id: "alac", label: "ALAC", sub: "lossless", title: "Apple Lossless (.m4a)", category: .music),
        CatalogEntry(id: "wma", label: "WMA", title: "Windows Media Audio (.wma)", category: .music),

        // Transcribe
        CatalogEntry(id: "tr-srt", label: "SRT", sub: "subtitles", title: "Transcribe → Subtitles (.srt)", category: .speech),
        CatalogEntry(id: "tr-vtt", label: "VTT", sub: "web subs", title: "Transcribe → Web Subtitles (.vtt)", category: .speech),
        CatalogEntry(id: "tr-lrc", label: "LRC", sub: "lyrics", title: "Transcribe → Synced Lyrics (.lrc)", category: .speech),
        CatalogEntry(id: "tr-ass", label: "ASS", sub: "styled", title: "Transcribe → Styled Subtitles (.ass)", category: .speech),
        CatalogEntry(id: "tr-sbv", label: "SBV", sub: "YouTube", title: "Transcribe → YouTube Subtitles (.sbv)", category: .speech),
        CatalogEntry(id: "tr-ttml", label: "TTML", sub: "broadcast", title: "Transcribe → TTML Subtitles (.ttml)", category: .speech),
        CatalogEntry(id: "tr-txt", label: "TXT", sub: "transcript", title: "Transcribe → Plain Text (.txt)", category: .speech),
        CatalogEntry(id: "tr-docx", label: "WORD", sub: "transcript", title: "Transcribe → Word Document (.docx)", category: .speech),
        CatalogEntry(id: "tr-md", label: "MD", sub: "notes", title: "Transcribe → Markdown Notes (.md)", category: .speech),

        // Archives & Fonts
        CatalogEntry(id: "zip", label: "ZIP", title: "ZIP Archive (.zip)", category: .files),
        CatalogEntry(id: "7z", label: "7Z", sub: "smallest", title: "7-Zip Archive (.7z)", category: .files),
        CatalogEntry(id: "tar-gz", label: "TAR.GZ", title: "Gzipped TAR (.tar.gz)", category: .files),
        CatalogEntry(id: "tar-xz", label: "TAR.XZ", sub: "small", title: "XZ TAR (.tar.xz)", category: .files),
        CatalogEntry(id: "tar-zst", label: "TAR.ZST", sub: "fast", title: "Zstandard TAR (.tar.zst)", category: .files),
        CatalogEntry(id: "tar-bz2", label: "TAR.BZ2", title: "Bzip2 TAR (.tar.bz2)", category: .files),
        CatalogEntry(id: "tar", label: "TAR", sub: "plain", title: "Plain TAR (.tar)", category: .files),
        CatalogEntry(id: "extract", label: "Extract", sub: "unzip", title: "Extract Any Archive", category: .files),
        CatalogEntry(id: "zip-lock", label: "ZIP", sub: "password", title: "ZIP with Password (AES-256)", category: .files),
        CatalogEntry(id: "7z-lock", label: "7Z", sub: "password", title: "7Z with Password (AES-256)", category: .files),
        CatalogEntry(id: "cbz", label: "CBZ", sub: "comics", title: "Comic Book (.cbz)", category: .files),
        CatalogEntry(id: "font-desktop", label: "TTF/OTF", sub: "desktop", title: "Font → Desktop TTF/OTF", category: .files),
        CatalogEntry(id: "woff", label: "WOFF", sub: "web", title: "Font → WOFF Web Font", category: .files),
        CatalogEntry(id: "woff2", label: "WOFF2", sub: "web, small", title: "Font → WOFF2 Web Font", category: .files),
        CatalogEntry(id: "eot", label: "EOT", sub: "old IE", title: "Font → EOT Web Font", category: .files),

        // Sub-Ring Nav
        CatalogEntry(id: "cat-photo", label: "Photo", nav: .photo, title: "Open Photo Room", category: .nav),
        CatalogEntry(id: "cat-office", label: "Office", nav: .office, title: "Open Office Room", category: .nav),
        CatalogEntry(id: "cat-video", label: "Video", nav: .video, title: "Open Video Room", category: .nav),
        CatalogEntry(id: "cat-music", label: "Music", nav: .music, title: "Open Music Room", category: .nav),
        CatalogEntry(id: "cat-files", label: "Files", nav: .files, title: "Open Files Room", category: .nav),
        CatalogEntry(id: "photo-formats-nav", label: "Formats", sub: "•••", nav: .photoFormats, title: "Open Photo Formats Ring", category: .nav),
        CatalogEntry(id: "photo-pro-nav", label: "Pro / 3D", sub: "•••", nav: .photoPro, title: "Open Photo Pro / 3D Ring", category: .nav),
        CatalogEntry(id: "photo-tools-nav", label: "Tools", sub: "✦", nav: .photoTools, title: "Open Photo Tools Ring", category: .nav),
        CatalogEntry(id: "photo-compress-nav", label: "Compress", sub: "size", nav: .photoCompress, title: "Open Photo Compress Ring", category: .nav),
        CatalogEntry(id: "photo-upscale-nav", label: "Upscale", sub: "AI ✦", nav: .photoUpscale, title: "Open Photo Upscale Ring", category: .nav),
        CatalogEntry(id: "photo-transform-nav", label: "Transform", sub: "↻", nav: .photoTransform, title: "Open Photo Transform Ring", category: .nav),
        CatalogEntry(id: "office-docs-nav", label: "Docs", sub: "•••", nav: .officeDocs, title: "Open Office Docs Ring", category: .nav),
        CatalogEntry(id: "office-data-nav", label: "Data", sub: "•••", nav: .officeData, title: "Open Office Data Ring", category: .nav),
        CatalogEntry(id: "office-pdf-nav", label: "PDF", sub: "tools ✦", nav: .officePdf, title: "Open PDF Tools Ring", category: .nav),
        CatalogEntry(id: "video-tools-nav", label: "Tools", sub: "✦", nav: .videoTools, title: "Open Video Tools Ring", category: .nav),
        CatalogEntry(id: "video-upscale-nav", label: "Upscale", sub: "AI ✦", nav: .videoUpscale, title: "Open Video AI Upscale Ring", category: .nav),
        CatalogEntry(id: "music-more-nav", label: "More", sub: "•••", nav: .musicMore, title: "Open More Audio Ring", category: .nav),
        CatalogEntry(id: "music-transcribe-nav", label: "Transcribe", sub: "✦", nav: .musicTranscribe, title: "Open Transcribe Ring", category: .nav),
        CatalogEntry(id: "video-transcribe-nav", label: "Subtitles", sub: "✦", nav: .videoTranscribe, title: "Open Video Subtitles Ring", category: .nav),
        CatalogEntry(id: "files-more-nav", label: "More", sub: "•••", nav: .filesMore, title: "Open More Archives Ring", category: .nav),
        CatalogEntry(id: "files-fonts-nav", label: "Fonts", sub: "Aa", nav: .filesFonts, title: "Open Fonts Ring", category: .nav),
    ]

    public static let entryMap: [String: CatalogEntry] = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })

    public static func defaultSlots(for ringId: RingId, aiSupported: Bool) -> [String] {
        switch ringId {
        case .category:
            return aiSupported
                ? ["cat-photo", "cat-office", "cat-video", "cat-music", "cat-files", aiSummaryId]
                : ["cat-photo", "cat-office", "cat-video", "cat-music", "cat-files"]
        case .custom:
            return ["png", "jpg", "webp", "nobg", "pdf", "docx", "xlsx", "mp4"]
        case .photo:
            return ["jpg", "png", "webp", "heic", "pdf", photoEditorId, "photo-formats-nav", "photo-tools-nav"]
        case .photoFormats:
            return ["avif", "tiff", "gif", "bmp", "ico", "icns", "photo-pro-nav"]
        case .photoPro:
            return ["jpeg", "tga", "exr", "hdr", "qoi", "jxl", "ppm", "svg"]
        case .photoTools:
            return ["photo-compress-nav", "nobg", "photo-upscale-nav", "colorize", "photo-transform-nav", "square", "gif-anim", "clean"]
        case .photoCompress:
            return ["cmp-auto", "cmp-1m", "cmp-500k", "cmp-200k", "cmp-100k", "cmp-lossless"]
        case .photoUpscale:
            return ["up-2x", "up-4x", "up-text-2x", "up-text-4x", "up-plain-2x", "up-plain-4x"]
        case .photoTransform:
            return ["rot-r", "rot-l", "rot-180", "flip-h", "flip-v", "grayscale"]
        case .office:
            return ["pdf", "docx", "docx-ocr", "xlsx", "pptx", "csv", "office-docs-nav", "office-data-nav", "office-pdf-nav"]
        case .officeDocs:
            return ["md", "txt", "html", "rtf", "epub", "odt"]
        case .officeData:
            return ["json", "tsv", "yaml", "xml", "sql", "md-table", "toml", "jsonl"]
        case .officePdf:
            return [pdfEditorId, "pdf-split", "pdf-rotate", "pdf-images", "pdf-unlock", "pdf-ocr", "pdf-numbers", "pdf-watermark", pdfPagesId]
        case .video:
            return ["mp4", "mov", "webm", "mkv", "avi", "vid-gif", "video-tools-nav"]
        case .videoTools:
            return ["vid-compress", "vid-mute", "vid-mp3", "video-upscale-nav", "vid-1080p", "vid-720p", "flv", "video-transcribe-nav"]
        case .videoUpscale:
            return ["vup-turbo-1080p", "vup-turbo-4k", "vup-clean", "vup-clean-1080p", "vup-1080p", "vup-2k", "vup-4k", "vup-fast"]
        case .music:
            return ["mp3", "wav", "m4a", "flac", "ogg", "music-more-nav", "music-transcribe-nav"]
        case .musicMore:
            return ["aiff", "opus", "aac", "caf", "alac", "wma"]
        case .musicTranscribe:
            return ["tr-lrc", "tr-srt", "tr-vtt", "tr-ass", "tr-txt", "tr-docx", "tr-md"]
        case .videoTranscribe:
            return ["tr-srt", "tr-vtt", "tr-ass", "tr-lrc", "tr-txt", "tr-docx", "tr-md"]
        case .files:
            return ["zip", "7z", "tar-gz", "extract", "zip-lock", "files-more-nav", "files-fonts-nav"]
        case .filesMore:
            return ["tar", "tar-xz", "tar-zst", "tar-bz2", "7z-lock", "cbz"]
        case .filesFonts:
            return ["font-desktop", "woff", "woff2", "eot"]
        case .size, .batch:
            return []
        }
    }

    public static let defaultWorkspaces: [WorkspaceConfig] = [
        WorkspaceConfig(id: "all-rooms", name: "All Rooms (Default)", mode: .rooms, customSlots: defaultSlots(for: .custom, aiSupported: true), builtin: true),
        WorkspaceConfig(id: "quick-custom", name: "My Custom Ring", mode: .direct, customSlots: ["png", "jpg", "webp", "nobg", "pdf", "docx", "xlsx", "mp4"], builtin: true),
        WorkspaceConfig(id: "web-designer", name: "Designer & Web", mode: .direct, customSlots: ["webp", "png", "avif", "svg", "ico", "nobg", "cmp-100k", "square"], builtin: true),
        WorkspaceConfig(id: "dev-data", name: "Developer & Data", mode: .direct, customSlots: ["json", "csv", "xlsx", "sql", "yaml", "md", "webp", "ico"], builtin: true),
        WorkspaceConfig(id: "office-admin", name: "Office & Docs", mode: .direct, customSlots: ["pdf", "docx", "docx-ocr", "xlsx", "csv", "epub", "jpg", "cmp-1m"], builtin: true),
        WorkspaceConfig(id: "creator-media", name: "Creator & Media", mode: .direct, customSlots: ["mp4", "vid-gif", "vid-compress", "vid-1080p", "tr-srt", "mp3", "webp", "nobg"], builtin: true),
    ]

    public static func slots(for workspace: WorkspaceConfig, ringId: RingId, aiSupported: Bool) -> [String] {
        if ringId == .custom {
            return workspace.customSlots.isEmpty ? defaultSlots(for: .custom, aiSupported: aiSupported) : workspace.customSlots
        }
        if let custom = workspace.roomSlots[ringId.rawValue], !custom.isEmpty {
            return custom
        }
        return defaultSlots(for: ringId, aiSupported: aiSupported)
    }

    public static func isDefaultLayout(ringId: RingId, slots: [String], aiSupported: Bool) -> Bool {
        slots == defaultSlots(for: ringId, aiSupported: aiSupported)
    }

    public static func buildRings(for workspace: WorkspaceConfig, aiSupported: Bool, includeFolder: Bool = false) -> [RingId: Ring] {
        var out = RingLayout.baseRings
        let customItems = slots(for: workspace, ringId: .custom, aiSupported: aiSupported)
            .compactMap { entryMap[$0]?.item }
        out[.custom] = Ring(id: .custom, items: customItems.isEmpty ? RingLayout.baseRings[.photo]!.items : customItems)

        // Rebuild customizable room rings with back item preserved
        for meta in editableRings {
            let rid = meta.id
            guard let base = RingLayout.baseRings[rid] else { continue }
            let slotIds = slots(for: workspace, ringId: rid, aiSupported: aiSupported)
            var items = slotIds.compactMap { id -> RingItem? in
                guard var item = entryMap[id]?.item else { return nil }
                if id == aiSummaryId && !aiSupported {
                    item = RingItem(id: item.id, label: item.label, sub: item.sub, disabled: true, nav: item.nav, preset: item.preset)
                }
                return item
            }
            if let backItem = base.items.first(where: { $0.id == "back" }) {
                items.append(backItem)
            }
            out[rid] = Ring(id: rid, items: items, start: base.start)
        }

        if includeFolder {
            for (id, ring) in out where id != .size && !ring.items.contains(where: { $0.id == "copy-folder" }) {
                var items = ring.items
                items.insert(RingItem(id: "copy-folder", label: "Folder", sub: "copy all"),
                             at: items.firstIndex(where: { $0.id == "back" }) ?? items.count)
                out[id] = Ring(id: id, items: items, start: ring.start)
            }
        }

        // Re-align child sub-rings in topological order so "Back" always lines up with its parent nav slice even after customization
        let alignedEdges: [(parent: RingId, child: RingId)] = [
            (.photo, .photoFormats),
            (.photoFormats, .photoPro),
            (.photo, .photoTools),
            (.photoTools, .photoCompress),
            (.photoTools, .photoUpscale),
            (.photoTools, .photoTransform),
            (.office, .officeDocs),
            (.office, .officeData),
            (.office, .officePdf),
            (.video, .videoTools),
            (.videoTools, .videoUpscale),
            (.videoTools, .videoTranscribe),
            (.music, .musicMore),
            (.music, .musicTranscribe),
            (.files, .filesMore),
            (.files, .filesFonts),
        ]
        for (parentId, childId) in alignedEdges {
            guard let parentRing = out[parentId],
                  let childRing = out[childId],
                  let enterIdx = parentRing.items.firstIndex(where: { $0.nav == childId }),
                  let backIdx = childRing.items.firstIndex(where: { $0.nav == parentId }) else { continue }
            let enterAngle = parentRing.angle(at: enterIdx)
            out[childId] = Ring(id: childId, items: childRing.items, start: enterAngle - Double(backIdx) * childRing.sector)
        }
        return out
    }
}
