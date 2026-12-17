import type { CompressEstimate, CoreStatus, Ring, RingId, RingItem, WorkspaceConfig } from "./types";

export const RING_GEOMETRY = {
  stageSize: 300,
  coreSize: 120,
  coreOpenScale: 0.86,
  deadZone: (120 / 2) * 0.86, // 51.6
  ringInner: (120 / 2) * 0.86 + 6, // 57.6
  ringOuter: 118,
  labelRadius: ((120 / 2) * 0.86 + 6 + 118) / 2,
  segmentGap: 3,
  segmentCorner: 7,
  hoverPop: 5,
};

export interface CatalogEntry {
  item: RingItem;
  title: string;
  category:
    | "photo"
    | "photo-tools"
    | "compress"
    | "office"
    | "data"
    | "video"
    | "music"
    | "speech"
    | "files"
    | "nav";
}

export const CATALOG_CATEGORIES: Array<{ id: string; label: string }> = [
  { id: "all", label: "All" },
  { id: "photo", label: "Photo" },
  { id: "photo-tools", label: "Photo Tools" },
  { id: "compress", label: "Compress" },
  { id: "office", label: "Office & Docs" },
  { id: "data", label: "Data & Sheets" },
  { id: "video", label: "Video" },
  { id: "music", label: "Music" },
  { id: "speech", label: "Transcribe" },
  { id: "files", label: "Archives" },
  { id: "nav", label: "Sub-Rings" },
];

export const EDITABLE_RINGS: Array<{ id: RingId; label: string; group: string }> = [
  { id: "category", label: "Lobby (Rooms)", group: "Main" },
  { id: "photo", label: "Photo Main", group: "Photo" },
  { id: "photo-formats", label: "Photo Formats", group: "Photo" },
  { id: "photo-pro", label: "Photo Pro / 3D", group: "Photo" },
  { id: "photo-tools", label: "Photo Tools", group: "Photo" },
  { id: "office", label: "Office Main", group: "Office" },
  { id: "office-docs", label: "Office Docs", group: "Office" },
  { id: "office-data", label: "Office Data", group: "Office" },
  { id: "office-pdf", label: "Office PDF Tools", group: "Office" },
  { id: "video", label: "Video Main", group: "Video" },
  { id: "video-tools", label: "Video Tools", group: "Video" },
  { id: "video-upscale", label: "Video AI Upscale", group: "Video" },
  { id: "music", label: "Music Main", group: "Music" },
  { id: "music-more", label: "Music More", group: "Music" },
  { id: "music-transcribe", label: "Music Transcribe", group: "Music" },
  { id: "video-transcribe", label: "Video Subtitles", group: "Video" },
  { id: "files", label: "Files Main", group: "Files" },
  { id: "files-more", label: "Files More", group: "Files" },
  { id: "files-fonts", label: "Files Fonts", group: "Files" },
];

export const CATALOG_ENTRIES: CatalogEntry[] = [
  { item: { id: "jpg", label: "JPG" }, title: "JPG Image", category: "photo" },
  { item: { id: "png", label: "PNG" }, title: "PNG Lossless", category: "photo" },
  { item: { id: "webp", label: "WEBP" }, title: "WebP Image", category: "photo" },
  { item: { id: "heic", label: "HEIC" }, title: "Apple HEIC", category: "photo" },
  { item: { id: "avif", label: "AVIF" }, title: "AVIF Image", category: "photo" },
  { item: { id: "gif", label: "GIF" }, title: "Static GIF", category: "photo" },
  { item: { id: "tiff", label: "TIFF" }, title: "TIFF Archival", category: "photo" },
  { item: { id: "bmp", label: "BMP" }, title: "Bitmap BMP", category: "photo" },
  { item: { id: "ico", label: "ICO", sub: "multi" }, title: "Windows Multi-Size .ICO", category: "photo" },
  { item: { id: "icns", label: "ICNS", sub: "macOS" }, title: "macOS App Icon .ICNS", category: "photo" },
  { item: { id: "svg", label: "SVG", sub: "embed" }, title: "SVG Vector Wrapper", category: "photo" },
  { item: { id: "tga", label: "TGA", sub: "game" }, title: "Truevision TGA", category: "photo" },
  { item: { id: "exr", label: "EXR", sub: "32f HDR" }, title: "OpenEXR 32-bit HDR", category: "photo" },
  { item: { id: "hdr", label: "HDR", sub: "RGBE" }, title: "Radiance HDR", category: "photo" },
  { item: { id: "qoi", label: "QOI", sub: "fast" }, title: "Quite OK Image (QOI)", category: "photo" },
  { item: { id: "jxl", label: "JXL", sub: "lossless" }, title: "JPEG XL (.jxl)", category: "photo" },
  { item: { id: "ppm", label: "PPM", sub: "netpbm" }, title: "Netpbm PPM", category: "photo" },
  { item: { id: "jpeg", label: "JPEG" }, title: "JPEG (.jpeg)", category: "photo" },

  { item: { id: "photo-edit", label: "Edit", sub: "studio" }, title: "Photo Studio (Crop, Adjust, Looks, Resize)", category: "photo-tools" },
  { item: { id: "nobg", label: "Remove", sub: "BG" }, title: "Remove Background", category: "photo-tools" },
  { item: { id: "colorize", label: "Colorize", sub: "B&W" }, title: "Colorize Photo", category: "photo-tools" },
  { item: { id: "up-2x", label: "Photo", sub: "2×" }, title: "Upscale Photo 2×", category: "photo-tools" },
  { item: { id: "up-4x", label: "Photo", sub: "4×" }, title: "Upscale Photo 4×", category: "photo-tools" },
  { item: { id: "up-text-2x", label: "Text", sub: "2×" }, title: "Upscale Text 2×", category: "photo-tools" },
  { item: { id: "up-text-4x", label: "Text", sub: "4×" }, title: "Upscale Text 4×", category: "photo-tools" },
  { item: { id: "up-plain-2x", label: "Plain", sub: "2×" }, title: "Upscale Plain 2×", category: "photo-tools" },
  { item: { id: "up-plain-4x", label: "Plain", sub: "4×" }, title: "Upscale Plain 4×", category: "photo-tools" },
  { item: { id: "clean", label: "Clean", sub: "EXIF" }, title: "Strip EXIF & GPS Metadata", category: "photo-tools" },
  { item: { id: "square", label: "Square", sub: "1:1" }, title: "Pad to 1:1 Square", category: "photo-tools" },
  { item: { id: "gif-anim", label: "GIF", sub: "anim" }, title: "Combine Photos -> Animated GIF", category: "photo-tools" },
  { item: { id: "cmp-auto", label: "Auto", sub: "smaller" }, title: "Auto Compress Photo", category: "photo-tools" },
  { item: { id: "cmp-1m", label: "1 MB", sub: "max" }, title: "Compress Under 1 MB", category: "photo-tools" },
  { item: { id: "cmp-500k", label: "500 KB", sub: "max" }, title: "Compress Under 500 KB", category: "photo-tools" },
  { item: { id: "cmp-200k", label: "200 KB", sub: "max" }, title: "Compress Under 200 KB", category: "photo-tools" },
  { item: { id: "cmp-100k", label: "100 KB", sub: "max" }, title: "Compress Under 100 KB", category: "photo-tools" },
  { item: { id: "cmp-lossless", label: "Lossless", sub: "exact" }, title: "Lossless Optimize", category: "photo-tools" },
  { item: { id: "rot-r", label: "Rotate", sub: "90° ›" }, title: "Rotate 90° Clockwise", category: "photo-tools" },
  { item: { id: "rot-l", label: "Rotate", sub: "‹ 90°" }, title: "Rotate 90° CCW", category: "photo-tools" },
  { item: { id: "rot-180", label: "Rotate", sub: "180°" }, title: "Rotate 180°", category: "photo-tools" },
  { item: { id: "flip-h", label: "Flip", sub: "horiz" }, title: "Flip Horizontal", category: "photo-tools" },
  { item: { id: "flip-v", label: "Flip", sub: "vert" }, title: "Flip Vertical", category: "photo-tools" },
  { item: { id: "grayscale", label: "B&W", sub: "gray" }, title: "Convert to Grayscale", category: "photo-tools" },

  { item: { id: "cmp-light", label: "Light", sub: "compress" }, title: "Compress Light", category: "compress" },
  { item: { id: "cmp-balanced", label: "Balanced", sub: "compress" }, title: "Compress Balanced", category: "compress" },
  { item: { id: "cmp-strong", label: "Strong", sub: "compress" }, title: "Compress Strong", category: "compress" },
  { item: { id: "cmp-extreme", label: "Extreme", sub: "compress" }, title: "Compress Extreme", category: "compress" },

  { item: { id: "pdf", label: "PDF" }, title: "PDF Document / Merge Photos", category: "office" },
  { item: { id: "docx", label: "WORD", sub: "docx" }, title: "Word Document (.docx)", category: "office" },
  { item: { id: "docx-ocr", label: "WORD", sub: "OCR" }, title: "Word OCR", category: "office" },
  { item: { id: "pptx", label: "SLIDES", sub: "pptx" }, title: "PowerPoint Slides (.pptx)", category: "office" },
  { item: { id: "md", label: "MD", sub: "markdown" }, title: "Markdown (.md)", category: "office" },
  { item: { id: "txt", label: "TXT", sub: "plain" }, title: "Plain Text (.txt)", category: "office" },
  { item: { id: "html", label: "HTML", sub: "web" }, title: "HTML Web Page (.html)", category: "office" },
  { item: { id: "rtf", label: "RTF", sub: "rich text" }, title: "Rich Text (.rtf)", category: "office" },
  { item: { id: "epub", label: "EPUB", sub: "e-book" }, title: "EPUB E-Book", category: "office" },
  { item: { id: "odt", label: "ODT", sub: "open doc" }, title: "OpenDocument Text", category: "office" },
  { item: { id: "pdf-edit", label: "Edit", sub: "PDF" }, title: "PDF Studio (annotate, sign, arrange)", category: "office" },
  { item: { id: "pdf-split", label: "Split", sub: "pages" }, title: "Split PDF Pages", category: "office" },
  { item: { id: "pdf-rotate", label: "Rotate", sub: "90° ›" }, title: "Rotate PDF 90° CW", category: "office" },
  { item: { id: "pdf-images", label: "Images", sub: "extract" }, title: "Extract PDF Images", category: "office" },
  { item: { id: "pdf-numbers", label: "Numbers", sub: "1 2 3" }, title: "Number PDF Pages", category: "office" },
  { item: { id: "pdf-watermark", label: "Watermark", sub: "text" }, title: "Watermark PDF", category: "office" },
  { item: { id: "ai-summary", label: "AI ✦", sub: "summary" }, title: "AI Summary & Q&A", category: "office" },

  { item: { id: "xlsx", label: "EXCEL", sub: "xlsx" }, title: "Excel Workbook (.xlsx)", category: "data" },
  { item: { id: "csv", label: "CSV" }, title: "CSV Comma-Separated", category: "data" },
  { item: { id: "tsv", label: "TSV", sub: "tabs" }, title: "TSV Tab-Separated", category: "data" },
  { item: { id: "json", label: "JSON" }, title: "JSON Records", category: "data" },
  { item: { id: "yaml", label: "YAML" }, title: "YAML Data", category: "data" },
  { item: { id: "xml", label: "XML" }, title: "XML Workbook", category: "data" },
  { item: { id: "sql", label: "SQL", sub: "insert" }, title: "SQL CREATE + INSERT", category: "data" },
  { item: { id: "md-table", label: "MD", sub: "table" }, title: "Markdown Table", category: "data" },
  { item: { id: "toml", label: "TOML", sub: "config" }, title: "TOML Config", category: "data" },
  { item: { id: "jsonl", label: "JSONL", sub: "lines" }, title: "JSON Lines", category: "data" },

  { item: { id: "mp4", label: "MP4" }, title: "MP4 Video (H.264)", category: "video" },
  { item: { id: "mov", label: "MOV" }, title: "QuickTime MOV", category: "video" },
  { item: { id: "webm", label: "WEBM" }, title: "WebM Video (VP9)", category: "video" },
  { item: { id: "mkv", label: "MKV" }, title: "Matroska MKV", category: "video" },
  { item: { id: "avi", label: "AVI" }, title: "AVI Video", category: "video" },
  { item: { id: "flv", label: "FLV" }, title: "Flash FLV", category: "video" },
  { item: { id: "vid-gif", label: "GIF", sub: "clip" }, title: "Video -> Animated GIF", category: "video" },
  { item: { id: "vid-compress", label: "Compress", sub: "smaller" }, title: "Compress Video", category: "video" },
  { item: { id: "vid-mute", label: "Mute", sub: "no audio" }, title: "Strip Video Audio", category: "video" },
  { item: { id: "vid-mp3", label: "Audio", sub: "extract" }, title: "Extract Audio (MP3)", category: "video" },
  { item: { id: "vid-1080p", label: "1080p", sub: "Full HD" }, title: "Resize Video 1080p", category: "video" },
  { item: { id: "vid-720p", label: "720p", sub: "HD" }, title: "Resize Video 720p", category: "video" },
  { item: { id: "vup-1080p", label: "AI 1080p", sub: "sharp" }, title: "Upscale Video 1080p", category: "video" },
  { item: { id: "vup-2k", label: "AI 2K", sub: "1440p" }, title: "Upscale Video 2K", category: "video" },
  { item: { id: "vup-4k", label: "AI 4K", sub: "Ultra HD" }, title: "Upscale Video 4K", category: "video" },
  { item: { id: "vup-clean", label: "Clean Grain", sub: "denoise" }, title: "Denoise Video", category: "video" },
  { item: { id: "vup-fast", label: "AI Fast", sub: "2× compact" }, title: "2× Video Upscale", category: "video" },

  { item: { id: "mp3", label: "MP3" }, title: "MP3 Audio", category: "music" },
  { item: { id: "wav", label: "WAV" }, title: "WAV PCM", category: "music" },
  { item: { id: "m4a", label: "M4A", sub: "AAC" }, title: "M4A / AAC Audio", category: "music" },
  { item: { id: "flac", label: "FLAC" }, title: "FLAC Lossless", category: "music" },
  { item: { id: "ogg", label: "OGG" }, title: "OGG Vorbis", category: "music" },
  { item: { id: "aiff", label: "AIFF", sub: "studio" }, title: "AIFF Audio", category: "music" },
  { item: { id: "opus", label: "OPUS" }, title: "Opus Audio", category: "music" },
  { item: { id: "aac", label: "AAC" }, title: "Raw AAC", category: "music" },
  { item: { id: "caf", label: "CAF", sub: "Apple" }, title: "CoreAudio CAF", category: "music" },
  { item: { id: "alac", label: "ALAC", sub: "lossless" }, title: "Apple Lossless", category: "music" },
  { item: { id: "wma", label: "WMA" }, title: "Windows Media Audio", category: "music" },

  { item: { id: "tr-srt", label: "SRT", sub: "subtitles" }, title: "Whisper Subtitles (.srt)", category: "speech" },
  { item: { id: "tr-vtt", label: "VTT", sub: "web subs" }, title: "Web Subtitles (.vtt)", category: "speech" },
  { item: { id: "tr-lrc", label: "LRC", sub: "lyrics" }, title: "Synced Lyrics (.lrc)", category: "speech" },
  { item: { id: "tr-txt", label: "TXT", sub: "transcript" }, title: "Plain Transcript (.txt)", category: "speech" },

  { item: { id: "zip", label: "ZIP" }, title: "ZIP Archive", category: "files" },
  { item: { id: "7z", label: "7Z", sub: "smallest" }, title: "7-Zip Archive", category: "files" },
  { item: { id: "tar-gz", label: "TAR.GZ" }, title: "Gzipped TAR", category: "files" },
  { item: { id: "tar-xz", label: "TAR.XZ", sub: "small" }, title: "XZ TAR", category: "files" },
  { item: { id: "tar-zst", label: "TAR.ZST", sub: "fast" }, title: "Zstandard TAR", category: "files" },
  { item: { id: "tar-bz2", label: "TAR.BZ2" }, title: "Bzip2 TAR", category: "files" },
  { item: { id: "tar", label: "TAR", sub: "plain" }, title: "Plain TAR", category: "files" },
  { item: { id: "extract", label: "Extract", sub: "unzip" }, title: "Extract Archive", category: "files" },
  { item: { id: "zip-lock", label: "ZIP", sub: "password" }, title: "Locked ZIP (AES-256)", category: "files" },
  { item: { id: "7z-lock", label: "7Z", sub: "password" }, title: "Locked 7Z (AES-256)", category: "files" },
  { item: { id: "cbz", label: "CBZ", sub: "comics" }, title: "Comic Book (.cbz)", category: "files" },

  { item: { id: "cat-photo", label: "Photo", nav: "photo" }, title: "Open Photo Room", category: "nav" },
  { item: { id: "cat-office", label: "Office", nav: "office" }, title: "Open Office Room", category: "nav" },
  { item: { id: "cat-video", label: "Video", nav: "video" }, title: "Open Video Room", category: "nav" },
  { item: { id: "cat-music", label: "Music", nav: "music" }, title: "Open Music Room", category: "nav" },
  { item: { id: "cat-files", label: "Files", nav: "files" }, title: "Open Files Room", category: "nav" },
  { item: { id: "photo-formats-nav", label: "Formats", sub: "•••", nav: "photo-formats" }, title: "Photo Formats", category: "nav" },
  { item: { id: "photo-pro-nav", label: "Pro / 3D", sub: "•••", nav: "photo-pro" }, title: "Photo Pro / 3D", category: "nav" },
  { item: { id: "photo-tools-nav", label: "Tools", sub: "✦", nav: "photo-tools" }, title: "Photo Tools", category: "nav" },
  { item: { id: "photo-compress-nav", label: "Compress", sub: "size", nav: "photo-compress" }, title: "Photo Compress", category: "nav" },
  { item: { id: "photo-upscale-nav", label: "Upscale", sub: "AI ✦", nav: "photo-upscale" }, title: "Photo Upscale", category: "nav" },
  { item: { id: "photo-transform-nav", label: "Transform", sub: "↻", nav: "photo-transform" }, title: "Photo Transform", category: "nav" },
  { item: { id: "office-docs-nav", label: "Docs", sub: "•••", nav: "office-docs" }, title: "Office Docs", category: "nav" },
  { item: { id: "office-data-nav", label: "Data", sub: "•••", nav: "office-data" }, title: "Office Data", category: "nav" },
  { item: { id: "office-pdf-nav", label: "PDF", sub: "tools ✦", nav: "office-pdf" }, title: "PDF Tools", category: "nav" },
  { item: { id: "video-tools-nav", label: "Tools", sub: "✦", nav: "video-tools" }, title: "Video Tools", category: "nav" },
  { item: { id: "video-upscale-nav", label: "Upscale", sub: "AI ✦", nav: "video-upscale" }, title: "Video Upscale", category: "nav" },
  { item: { id: "music-more-nav", label: "More", sub: "•••", nav: "music-more" }, title: "More Audio", category: "nav" },
  { item: { id: "music-transcribe-nav", label: "Transcribe", sub: "✦", nav: "music-transcribe" }, title: "Music Transcribe", category: "nav" },
  { item: { id: "video-transcribe-nav", label: "Subtitles", sub: "✦", nav: "video-transcribe" }, title: "Video Subtitles", category: "nav" },
  { item: { id: "files-more-nav", label: "More", sub: "•••", nav: "files-more" }, title: "More Archives", category: "nav" },
];

export const ENTRY_MAP = new Map<string, CatalogEntry>(CATALOG_ENTRIES.map((e) => [e.item.id, e]));

export const DEFAULT_SLOTS: Record<RingId, string[]> = {
  category: ["cat-photo", "cat-office", "cat-video", "cat-music", "cat-files", "ai-summary"],
  batch: [],
  custom: ["png", "jpg", "webp", "nobg", "pdf", "docx", "xlsx", "mp4"],
  photo: ["jpg", "png", "webp", "heic", "pdf", "photo-edit", "photo-formats-nav", "photo-tools-nav"],
  "photo-formats": ["avif", "tiff", "gif", "bmp", "ico", "icns", "photo-pro-nav"],
  "photo-pro": ["jpeg", "tga", "exr", "hdr", "qoi", "jxl", "ppm", "svg"],
  "photo-tools": ["photo-compress-nav", "nobg", "photo-upscale-nav", "colorize", "photo-transform-nav", "square", "gif-anim", "clean"],
  "photo-compress": ["cmp-auto", "cmp-1m", "cmp-500k", "cmp-200k", "cmp-100k", "cmp-lossless"],
  "photo-upscale": ["up-2x", "up-4x", "up-text-2x", "up-text-4x", "up-plain-2x", "up-plain-4x"],
  "photo-transform": ["rot-r", "rot-l", "rot-180", "flip-h", "flip-v", "grayscale"],
  office: ["pdf", "docx", "docx-ocr", "xlsx", "pptx", "csv", "office-docs-nav", "office-data-nav", "office-pdf-nav"],
  "office-docs": ["md", "txt", "html", "rtf", "epub", "odt"],
  "office-data": ["json", "tsv", "yaml", "xml", "sql", "md-table", "toml", "jsonl"],
  "office-pdf": ["pdf-edit", "pdf-split", "pdf-rotate", "pdf-images", "pdf-numbers", "pdf-watermark"],
  video: ["mp4", "mov", "webm", "mkv", "avi", "vid-gif", "video-tools-nav"],
  "video-tools": ["vid-compress", "vid-mute", "vid-mp3", "video-upscale-nav", "vid-1080p", "vid-720p", "flv", "video-transcribe-nav"],
  "video-upscale": ["vup-1080p", "vup-2k", "vup-4k", "vup-clean", "vup-fast"],
  music: ["mp3", "wav", "m4a", "flac", "ogg", "music-more-nav", "music-transcribe-nav"],
  "music-more": ["aiff", "opus", "aac", "caf", "alac", "wma"],
  "music-transcribe": ["tr-lrc", "tr-srt", "tr-vtt", "tr-txt"],
  "video-transcribe": ["tr-srt", "tr-vtt", "tr-lrc", "tr-txt"],
  files: ["zip", "7z", "tar-gz", "extract", "zip-lock", "files-more-nav"],
  "files-more": ["tar", "tar-xz", "tar-zst", "tar-bz2", "7z-lock", "cbz"],
  "files-fonts": [],
  size: ["cmp-light", "cmp-balanced", "cmp-strong", "cmp-extreme", "half", "1080p", "720p", "original"],
};

const PARENT_MAP: Partial<Record<RingId, RingId>> = {
  photo: "category",
  "photo-formats": "photo",
  "photo-pro": "photo-formats",
  "photo-tools": "photo",
  "photo-compress": "photo-tools",
  "photo-upscale": "photo-tools",
  "photo-transform": "photo-tools",
  office: "category",
  "office-docs": "office",
  "office-data": "office",
  "office-pdf": "office",
  video: "category",
  "video-tools": "video",
  "video-upscale": "video-tools",
  "video-transcribe": "video-tools",
  music: "category",
  "music-more": "music",
  "music-transcribe": "music",
  files: "category",
  "files-more": "files",
};

function makeRing(id: RingId, items: RingItem[], start = -Math.PI / 2): Ring {
  return {
    id,
    items,
    start,
    sector: (2 * Math.PI) / Math.max(items.length, 1),
  };
}

export function ringAngle(ring: Ring, index: number): number {
  return ring.start + index * ring.sector;
}

export function buildRings(workspace: WorkspaceConfig, includeFolder: boolean): Record<RingId, Ring> {
  const out = {} as Record<RingId, Ring>;
  const getSlots = (rid: RingId): string[] => {
    if (rid === "custom") {
      return workspace.customSlots.length ? workspace.customSlots : DEFAULT_SLOTS.custom;
    }
    const custom = workspace.roomSlots[rid];
    return custom && custom.length ? custom : DEFAULT_SLOTS[rid];
  };

  for (const rid of Object.keys(DEFAULT_SLOTS) as RingId[]) {
    if (rid === "batch") continue;
    if (rid === "size") {
      out.size = makeRing("size", [
        { id: "cmp-light", label: "Light", sub: "subtle" },
        { id: "cmp-balanced", label: "Balanced", sub: "smaller" },
        { id: "cmp-strong", label: "Strong", sub: "much smaller" },
        { id: "cmp-extreme", label: "Extreme", sub: "tiny" },
        { id: "half", label: "50%", sub: "size", preset: true },
        { id: "1080p", label: "1080p", sub: "1920 px", preset: true },
        { id: "720p", label: "720p", sub: "1280 px", preset: true },
        { id: "original", label: "Original", sub: "size", preset: true },
      ]);
      continue;
    }
    const items = getSlots(rid)
      .map((id) => ENTRY_MAP.get(id)?.item)
      .filter((x): x is RingItem => Boolean(x))
      .map((x) => ({ ...x }));
    const parent = PARENT_MAP[rid];
    if (parent) {
      items.push({ id: "back", label: "Back", sub: "‹", nav: parent });
    }
    out[rid] = makeRing(rid, items);
  }

  if (includeFolder) {
    for (const rid of Object.keys(out) as RingId[]) {
      if (rid === "size") continue;
      const items = [...out[rid].items];
      if (!items.some((x) => x.id === "copy-folder")) {
        const backIdx = items.findIndex((x) => x.id === "back");
        const folderItem: RingItem = { id: "copy-folder", label: "Folder", sub: "copy all" };
        if (backIdx >= 0) items.splice(backIdx, 0, folderItem);
        else items.push(folderItem);
        out[rid] = makeRing(rid, items, out[rid].start);
      }
    }
  }

  const edges: Array<[RingId, RingId]> = [
    ["photo", "photo-formats"],
    ["photo-formats", "photo-pro"],
    ["photo", "photo-tools"],
    ["photo-tools", "photo-compress"],
    ["photo-tools", "photo-upscale"],
    ["photo-tools", "photo-transform"],
    ["office", "office-docs"],
    ["office", "office-data"],
    ["office", "office-pdf"],
    ["video", "video-tools"],
    ["video-tools", "video-upscale"],
    ["video-tools", "video-transcribe"],
    ["music", "music-more"],
    ["music", "music-transcribe"],
    ["files", "files-more"],
  ];
  for (const [parentId, childId] of edges) {
    const parentRing = out[parentId];
    const childRing = out[childId];
    if (!parentRing || !childRing) continue;
    const enterIdx = parentRing.items.findIndex((x) => x.nav === childId);
    const backIdx = childRing.items.findIndex((x) => x.nav === parentId);
    if (enterIdx < 0 || backIdx < 0) continue;
    const enterAngle = ringAngle(parentRing, enterIdx);
    out[childId] = makeRing(childId, childRing.items, enterAngle - backIdx * childRing.sector);
  }
  return out;
}

const IMAGE_EXTS = new Set(["jpg", "jpeg", "png", "webp", "heic", "avif", "tiff", "tif", "gif", "bmp", "ico", "tga", "qoi", "ppm", "hdr", "svg"]);
const VIDEO_EXTS = new Set(["mp4", "mov", "webm", "mkv", "avi", "flv", "m4v"]);
const AUDIO_EXTS = new Set(["mp3", "wav", "m4a", "flac", "ogg", "aiff", "opus", "aac", "wma"]);
const DATA_EXTS = new Set(["csv", "tsv", "json", "jsonl", "yaml", "yml", "toml", "xml", "xlsx"]);
const DOC_EXTS = new Set(["docx", "md", "txt", "html", "htm", "rtf"]);
const ARCHIVE_EXTS = new Set(["zip", "7z", "tar", "gz", "tgz", "xz", "bz2", "zst", "rar", "cbz"]);

export function fileExt(p: string): string {
  const name = p.split(/[\\/]/).pop()?.toLowerCase() ?? "";
  return name.includes(".") ? name.split(".").pop() ?? "" : "";
}

export function resolveOpeningRing(paths: string[], workspace: WorkspaceConfig): RingId {
  if (workspace.mode === "direct") return "custom";
  if (!paths.length) return "category";
  const kinds = new Set<RingId>();
  for (const p of paths) {
    const ext = fileExt(p);
    if (IMAGE_EXTS.has(ext)) kinds.add("photo");
    else if (VIDEO_EXTS.has(ext)) kinds.add("video");
    else if (AUDIO_EXTS.has(ext)) kinds.add("music");
    else if (ext === "pdf") kinds.add("office-pdf");
    else if (DATA_EXTS.has(ext)) kinds.add("office-data");
    else if (DOC_EXTS.has(ext)) kinds.add("office");
    else if (ARCHIVE_EXTS.has(ext)) kinds.add("files");
    else kinds.add("category");
  }
  if (kinds.size > 1) return "files";
  const only = [...kinds][0];
  if (only === "photo" && paths.length > 1) return "photo-tools";
  return only;
}

export function zoneAtPoint(x: number, y: number, ring: Ring): { zone: "core" | "item"; index: number; item?: RingItem } {
  const c = RING_GEOMETRY.stageSize / 2;
  const dx = x - c;
  const dy = y - c;
  const dist = Math.hypot(dx, dy);
  if (dist <= RING_GEOMETRY.deadZone || !ring.items.length) {
    return { zone: "core", index: -1 };
  }
  let rel = (Math.atan2(dy, dx) - ring.start) % (2 * Math.PI);
  if (rel < 0) rel += 2 * Math.PI;
  const index = Math.round(rel / ring.sector) % ring.items.length;
  return { zone: "item", index, item: ring.items[index] };
}

export function segmentSvgPath(ring: Ring, index: number): string {
  const c = RING_GEOMETRY.stageSize / 2;
  const inner = RING_GEOMETRY.ringInner;
  const outer = RING_GEOMETRY.ringOuter;
  const gap = RING_GEOMETRY.segmentGap;
  const corner = RING_GEOMETRY.segmentCorner;
  const mid = ringAngle(ring, index);
  const half = (rad: number) => ring.sector / 2 - Math.asin(Math.min(0.99, Math.max(-0.99, gap / 2 / rad)));
  const polar = (r: number, a: number) => ({ x: c + Math.cos(a) * r, y: c + Math.sin(a) * r });
  const lerp = (p: { x: number; y: number }, q: { x: number; y: number }, t: number) => ({
    x: p.x + (q.x - p.x) * t,
    y: p.y + (q.y - p.y) * t,
  });

  const ho = half(outer);
  const hi = half(inner);
  const o0 = polar(outer, mid - ho);
  const o1 = polar(outer, mid + ho);
  const i1 = polar(inner, mid + hi);
  const i0 = polar(inner, mid - hi);
  const side = Math.hypot(o1.x - i1.x, o1.y - i1.y);
  const t = Math.min(0.45, corner / Math.max(side, 1));
  const oStart = polar(outer, mid - ho + corner / outer);
  const oEnd = polar(outer, mid + ho - corner / outer);
  const iStart = polar(inner, mid + hi - corner / inner);
  const iEnd = polar(inner, mid - hi + corner / inner);
  const q1 = lerp(o1, i1, t);
  const q2 = lerp(i1, o1, t);
  const q3 = lerp(i0, o0, t);
  const q4 = lerp(o0, i0, t);
  const largeOuter = ho * 2 - (2 * corner) / outer > Math.PI ? 1 : 0;
  const largeInner = hi * 2 - (2 * corner) / inner > Math.PI ? 1 : 0;

  return [
    `M ${oStart.x.toFixed(2)} ${oStart.y.toFixed(2)}`,
    `A ${outer} ${outer} 0 ${largeOuter} 1 ${oEnd.x.toFixed(2)} ${oEnd.y.toFixed(2)}`,
    `Q ${o1.x.toFixed(2)} ${o1.y.toFixed(2)} ${q1.x.toFixed(2)} ${q1.y.toFixed(2)}`,
    `L ${q2.x.toFixed(2)} ${q2.y.toFixed(2)}`,
    `Q ${i1.x.toFixed(2)} ${i1.y.toFixed(2)} ${iStart.x.toFixed(2)} ${iStart.y.toFixed(2)}`,
    `A ${inner} ${inner} 0 ${largeInner} 0 ${iEnd.x.toFixed(2)} ${iEnd.y.toFixed(2)}`,
    `Q ${i0.x.toFixed(2)} ${i0.y.toFixed(2)} ${q3.x.toFixed(2)} ${q3.y.toFixed(2)}`,
    `L ${q4.x.toFixed(2)} ${q4.y.toFixed(2)}`,
    `Q ${o0.x.toFixed(2)} ${o0.y.toFixed(2)} ${oStart.x.toFixed(2)} ${oStart.y.toFixed(2)}`,
    "Z",
  ].join(" ");
}

export function formatBytes(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  const kb = bytes / 1024;
  if (kb < 1024) return `${Math.round(kb)} KB`;
  const mb = kb / 1024;
  if (mb < 1024) return `${mb >= 10 ? Math.round(mb) : mb.toFixed(1)} MB`;
  return `${(mb / 1024).toFixed(2)} GB`;
}

export function computeCoreText(opts: {
  open: boolean;
  dragging: boolean;
  workshopOpen: boolean;
  ringId: RingId;
  rings: Record<RingId, Ring>;
  hoveredId: string | null;
  preset: string | null;
  estimates: Record<string, CompressEstimate>;
  fileCount: number;
  activeWorkspace: WorkspaceConfig;
  status: CoreStatus | null;
}): { title: string; hint: string; badge: string | null } {
  if (opts.workshopOpen) {
    const label = opts.hoveredId ? ENTRY_MAP.get(opts.hoveredId)?.item.label : null;
    return {
      title: label ?? (opts.activeWorkspace.mode === "direct" ? opts.activeWorkspace.name : opts.ringId),
      hint: label ? "Click to toggle" : "Edit slots on panel",
      badge: "Workshop",
    };
  }
  if (opts.open && opts.hoveredId && ["cmp-light", "cmp-balanced", "cmp-strong", "cmp-extreme"].includes(opts.hoveredId)) {
    const est = opts.estimates[opts.hoveredId];
    if (est && est.after && est.before > 0) {
      const saved = Math.round((1 - est.after / est.before) * 100);
      return {
        title: `${formatBytes(est.before)} → ≈ ${formatBytes(est.after)}`,
        hint: `−${saved}% · ${est.note}`,
        badge: "Compress",
      };
    }
  }
  if (opts.open) {
    const ring = opts.rings[opts.ringId];
    const item = ring?.items.find((x) => x.id === opts.hoveredId);
    if (item) {
      return {
        title: item.nav ? (item.id === "back" ? "Back" : item.label) : item.label,
        hint: item.nav ? "Hover or click" : opts.dragging ? "Release to convert" : "Click to run",
        badge: opts.preset ? `Size: ${opts.preset}` : "Hold Alt to resize",
      };
    }
    return {
      title: opts.ringId === "category" ? "Convert" : opts.ringId.replace("-", " ").toUpperCase(),
      hint: opts.fileCount ? `${opts.fileCount} file${opts.fileCount === 1 ? "" : "s"} · Pick action` : "Pick a format",
      badge: opts.preset ? `Size: ${opts.preset}` : "Hold Alt to resize",
    };
  }
  if (opts.status) {
    return { title: opts.status.title, hint: opts.status.hint, badge: null };
  }
  return {
    title: "Convert",
    hint: "Drop files here",
    badge: opts.activeWorkspace.id !== "all-rooms" ? opts.activeWorkspace.name : "Customize",
  };
}
