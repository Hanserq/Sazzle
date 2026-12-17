import Foundation

public enum ModuleId: String, CaseIterable, Identifiable, Codable {
    case upscaleFastFaces = "upscale-fast-faces"
    case upscaleProColorize = "upscale-pro-colorize"
    case whisperTranscribe = "whisper-transcribe"
    case ffmpegMedia = "ffmpeg-media"
    case sevenZipArchive = "sevenzip-archive"
    case typstTypesetter = "typst-typesetter"
    case oxipngOptimizer = "oxipng-optimizer"

    public var id: String { rawValue }
}

public struct PinnedArtifact {
    public let url: String
    public let archiveSHA256: String?
    public let maxBytes: Int64
    public let expectedFiles: [String: String] // relative path -> sha256 (optional for single tools)
    public let extractMembers: [String]
    public let singleFileName: String?
}

public struct ServiceModuleSpec: Identifiable {
    public let id: ModuleId
    public let name: String
    public let subtitle: String
    public let estimatedMB: Int
    public let systemBinaryNames: [String]
    public let requiredArtifacts: [PinnedArtifact]
    public let storageKind: StorageKind

    public enum StorageKind {
        case models
        case binary(executableName: String)
    }

    public var supportsBuiltInFallback: Bool {
        switch id {
        case .whisperTranscribe, .typstTypesetter, .oxipngOptimizer, .ffmpegMedia:
            return true
        case .upscaleFastFaces, .upscaleProColorize, .sevenZipArchive:
            return false
        }
    }

    public var fallbackNote: String? {
        switch id {
        case .whisperTranscribe: return "Use Apple On-Device Speech (installed OS languages)"
        case .typstTypesetter: return "Use Built-in WebKit/CoreText PDF Renderer"
        case .oxipngOptimizer: return "Use Standard PNG Compression (0 MB)"
        case .ffmpegMedia: return "Use macOS Built-In Media (MP4/MOV/M4A/WAV/FLAC)"
        default: return nil
        }
    }
}

public enum ModuleCatalog {
    private static let flipfileRelease = "https://github.com/wcksnrdn/flipfile/releases/download"

    public static let all: [ServiceModuleSpec] = [
        ServiceModuleSpec(
            id: .upscaleFastFaces,
            name: "AI Upscale (Plain + Face HD)",
            subtitle: "Real-ESRGAN compact, RestoreFormer++, 4xFaceUp (Core ML Neural Engine)",
            estimatedMB: 115,
            systemBinaryNames: [],
            requiredArtifacts: [
                PinnedArtifact(
                    url: "\(flipfileRelease)/models-2/flipfile-models-2.tar.gz",
                    archiveSHA256: "42af598dcdbd6935e7f7ca262e8d2dd9b08fb8c750b27318186fadbd95b7028a",
                    maxBytes: 160 * 1024 * 1024,
                    expectedFiles: [
                        "upscale.mlmodelc/analytics/coremldata.bin": "939bd25cb6f733debaff2d96656db1d243ef104879967caf2b73be26b1560ff2",
                        "upscale.mlmodelc/coremldata.bin": "9ab3dd8c107a184c44f096d44ddbc2093886a81618838e4d3916cd07b4c194aa",
                        "upscale.mlmodelc/model.mil": "4fac2a38cbe1a49e35771d4b5a30978b23578c9fb00d27f93f6298c9703d0149",
                        "upscale.mlmodelc/weights/weight.bin": "54850b2138ac1a8489448b93e8bc0b50fb24530d2999ff035c573f1cb7ff86b6",
                        "faces.mlmodelc/analytics/coremldata.bin": "e9e8208bf1d6e7df3838a2cfe7872a2b50a22241a28995fbdac8d526c1b0751b",
                        "faces.mlmodelc/coremldata.bin": "22ae07ebcb7266421763cfcdeb456dcdcfb79f440d464c53e4e2a8232952cfaa",
                        "faces.mlmodelc/model.mil": "e8eca3e9eff9c6f88fbc6fff9c029dbe536d18ac2040cebfa5435e4beea507d3",
                        "faces.mlmodelc/weights/weight.bin": "9781e5c1d2f0d25c0ad1a83d77bc4b57260e97d32ec8dc30437c3fb392f62f52",
                        "faces-upscale.mlmodelc/analytics/coremldata.bin": "00b579b74ef1392028e063e15079ad928d8f37662c52e2bc3332a96f4e52922a",
                        "faces-upscale.mlmodelc/coremldata.bin": "775ef3470bff2a16e88bdc10426e475883d2b7458cb7504970ace1f2ff85599b",
                        "faces-upscale.mlmodelc/model.mil": "91d3d2f06594905a3b52c38d980afbe387d06958f03be6a37a5fd212841dc7a9",
                        "faces-upscale.mlmodelc/weights/weight.bin": "163b35b5ed44e505371b2e962be6d9daf648f9da7d078ce8b0910a3aa510f36d",
                    ],
                    extractMembers: ["upscale.mlmodelc", "faces.mlmodelc", "faces-upscale.mlmodelc"],
                    singleFileName: nil
                )
            ],
            storageKind: .models
        ),
        ServiceModuleSpec(
            id: .upscaleProColorize,
            name: "AI Upscale Photo, Text & Colorize",
            subtitle: "RealESRGAN+Nomos8kSC, Upscale Text (RealESRNet+FBCNN+Fonts), DDColor",
            estimatedMB: 350,
            systemBinaryNames: [],
            requiredArtifacts: [
                PinnedArtifact(
                    url: "\(flipfileRelease)/models-3/flipfile-models-3.tar.gz",
                    archiveSHA256: "8a36f889ddc861b0711424972f0c4609dc046c758930f395f0ece093589c2350",
                    maxBytes: 310 * 1024 * 1024,
                    expectedFiles: [
                        "upscale-text.mlmodelc/analytics/coremldata.bin": "ceb5b061ec036c134a94b668e66d22190c1851fbe3f4e6318220b3613f963637",
                        "upscale-text.mlmodelc/coremldata.bin": "60d3d67c292df57252650820a3df15c727b9f87593a7e31f4d2875a572af9f09",
                        "upscale-text.mlmodelc/model.mil": "a2dc13f1c563c76e8525046f337fd580ef3a5901ce4ec8d28fd36ddde6caf487",
                        "upscale-text.mlmodelc/weights/weight.bin": "496a870deac4a7faaeb72677c3312a5e02d9be02e0f1da009f662f3d22acffd1",
                        "dejpeg.mlmodelc/analytics/coremldata.bin": "7734829bec25e6f35c34aab053082ec453ba3b4acaa58582cd82440beb84ade3",
                        "dejpeg.mlmodelc/coremldata.bin": "db4c88a31942759e4dd9fed96e5216305858b3943c9e13b46b31f3618b6b7d03",
                        "dejpeg.mlmodelc/model.mil": "7bc8dece75345c930026b8ab43cd7c8a8ba048b727c5da328b5bbad631893b6b",
                        "dejpeg.mlmodelc/weights/weight.bin": "a8a12b8e0ab57f0c865ea2ed5113b242782c375b4ff28899999187f3dbe5ef33",
                        "colorize.mlmodelc/analytics/coremldata.bin": "675c0e12399471d9ccd0adcb1674bc07d0ba9c7d38f92d22a93ba37d6f68c04e",
                        "colorize.mlmodelc/coremldata.bin": "c714cd4241ebe236fb7c3a4192e2ff918bd8afff369782a595c7f2880e386c80",
                        "colorize.mlmodelc/model.mil": "3b0f093da52325efe9fdf0ee4500aa523e9bc9a117d4d280e673800adfb22e1f",
                        "colorize.mlmodelc/weights/weight.bin": "e4c0a38e521c8bd5b502ea390417e9cccc42dcbeb8e7d4b3c7586283ab67585b",
                    ],
                    extractMembers: ["upscale-text.mlmodelc", "dejpeg.mlmodelc", "colorize.mlmodelc"],
                    singleFileName: nil
                ),
                PinnedArtifact(
                    url: "\(flipfileRelease)/models-4/flipfile-models-4.tar.gz",
                    archiveSHA256: "11fe5bdae8f69469da65445437731c66fca8656557020a0d101b51dd73049576",
                    maxBytes: 160 * 1024 * 1024,
                    expectedFiles: [
                        "upscale-photo.mlmodelc/analytics/coremldata.bin": "61c0f45a8a06bdafecdc31fd3add16964ec76d2cbef088bd71f409603d679a49",
                        "upscale-photo.mlmodelc/coremldata.bin": "658b4ac9d246021e6f8d78a6e34830bc21274f3748d37a2f398f0c830fc011f7",
                        "upscale-photo.mlmodelc/model.mil": "c1a2a3837192fd96b5dc67b5a722f84c0156f60612a795ff9f7302ea853e5d8f",
                        "upscale-photo.mlmodelc/weights/weight.bin": "6665d498288f761e443e01bccdd63b963f267d676634eb6d5d11f64025824e63",
                    ],
                    extractMembers: ["upscale-photo.mlmodelc"],
                    singleFileName: nil
                ),
                PinnedArtifact(
                    url: "\(flipfileRelease)/models-3/flipfile-text-3.tar.gz",
                    archiveSHA256: "36c1d9e790daa556ebf518fab45a46638986e3ec9e8b8e7c3706fab0563dfdc3",
                    maxBytes: 12 * 1024 * 1024,
                    expectedFiles: [
                        "words.txt": "7e2c95e3ce133699fb23226cff35a5d40f05f992b60a7c10da0784077c18974f",
                    ],
                    extractMembers: ["fonts", "words.txt"],
                    singleFileName: nil
                ),
            ],
            storageKind: .models
        ),
        ServiceModuleSpec(
            id: .whisperTranscribe,
            name: "Whisper Speech Models (99 Languages)",
            subtitle: "OpenAI Whisper small (q5_1) + Silero VAD; pairs with whisper-cli or Apple Speech",
            estimatedMB: 192,
            systemBinaryNames: ["whisper-cli"],
            requiredArtifacts: [
                PinnedArtifact(
                    url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin",
                    archiveSHA256: "ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb",
                    maxBytes: 210 * 1024 * 1024,
                    expectedFiles: [
                        "whisper-small.bin": "ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb",
                    ],
                    extractMembers: [],
                    singleFileName: "whisper-small.bin"
                ),
                PinnedArtifact(
                    url: "https://huggingface.co/ggml-org/whisper-vad/resolve/main/ggml-silero-v6.2.0.bin",
                    archiveSHA256: "2aa269b785eeb53a82983a20501ddf7c1d9c48e33ab63a41391ac6c9f7fb6987",
                    maxBytes: 4 * 1024 * 1024,
                    expectedFiles: [
                        "whisper-vad.bin": "2aa269b785eeb53a82983a20501ddf7c1d9c48e33ab63a41391ac6c9f7fb6987",
                    ],
                    extractMembers: [],
                    singleFileName: "whisper-vad.bin"
                ),
            ],
            storageKind: .models
        ),
        ServiceModuleSpec(
            id: .ffmpegMedia,
            name: "FFmpeg Media Engine",
            subtitle: "WEBM, MKV, AVI, FLV, GIF clip, MP3, OGG, OPUS, WMA",
            estimatedMB: 45,
            systemBinaryNames: ["ffmpeg"],
            requiredArtifacts: [
                PinnedArtifact(
                    url: "https://evermeet.cx/ffmpeg/getrelease/zip",
                    archiveSHA256: nil,
                    maxBytes: 120 * 1024 * 1024,
                    expectedFiles: [:],
                    extractMembers: ["ffmpeg"],
                    singleFileName: nil
                ),
            ],
            storageKind: .binary(executableName: "ffmpeg")
        ),
        ServiceModuleSpec(
            id: .sevenZipArchive,
            name: "7-Zip (7zz) Archive Engine",
            subtitle: "Solid LZMA2 .7z & AES-256 encrypted .7z archives",
            estimatedMB: 2,
            systemBinaryNames: ["7zz", "7z"],
            requiredArtifacts: [
                PinnedArtifact(
                    url: "https://github.com/ip7z/7zip/releases/download/24.09/7z2409-mac.tar.xz",
                    archiveSHA256: nil,
                    maxBytes: 16 * 1024 * 1024,
                    expectedFiles: [:],
                    extractMembers: ["7zz"],
                    singleFileName: nil
                ),
            ],
            storageKind: .binary(executableName: "7zz")
        ),
        ServiceModuleSpec(
            id: .typstTypesetter,
            name: "Typst Document Typesetter",
            subtitle: "Magazine-grade Word / Excel / PowerPoint → PDF layout",
            estimatedMB: 15,
            systemBinaryNames: ["typst"],
            requiredArtifacts: [
                PinnedArtifact(
                    url: "https://github.com/typst/typst/releases/latest/download/typst-aarch64-apple-darwin.tar.xz",
                    archiveSHA256: nil,
                    maxBytes: 40 * 1024 * 1024,
                    expectedFiles: [:],
                    extractMembers: ["typst"],
                    singleFileName: nil
                ),
            ],
            storageKind: .binary(executableName: "typst")
        ),
        ServiceModuleSpec(
            id: .oxipngOptimizer,
            name: "OxiPNG Lossless Compressor",
            subtitle: "Multi-core lossless PNG size optimizer",
            estimatedMB: 2,
            systemBinaryNames: ["oxipng"],
            requiredArtifacts: [
                PinnedArtifact(
                    url: "https://github.com/shssoichiro/oxipng/releases/latest/download/oxipng-10.2.1-aarch64-apple-darwin.tar.gz",
                    archiveSHA256: nil,
                    maxBytes: 16 * 1024 * 1024,
                    expectedFiles: [:],
                    extractMembers: ["oxipng"],
                    singleFileName: nil
                ),
            ],
            storageKind: .binary(executableName: "oxipng")
        ),
    ]

    public static func spec(_ id: ModuleId) -> ServiceModuleSpec {
        all.first(where: { $0.id == id })!
    }
}
