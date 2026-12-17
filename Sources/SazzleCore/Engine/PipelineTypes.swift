import Foundation

public struct ConversionProgress: Equatable {
    public let done: Int
    public let total: Int
    public let unit: String // "file", "page", "step"

    public var fraction: Double {
        guard total > 0 else { return 0 }
        return min(1.0, max(0.0, Double(done) / Double(total)))
    }
}

public struct ConvertedItem {
    public let path: String
    public let pages: Int
    public let bytesBefore: UInt64?
    public let bytesAfter: UInt64?
    public let note: String?

    public static func file(input: URL, output: URL, note: String? = nil) -> ConvertedItem {
        let sizeOf: (URL) -> UInt64 = { url in
            (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? UInt64) ?? 0
        }
        return ConvertedItem(
            path: output.path,
            pages: 0,
            bytesBefore: sizeOf(input),
            bytesAfter: sizeOf(output),
            note: note
        )
    }
}

public struct BatchResult {
    public var outputs: [String] = []
    public var errors: [String] = []
    public var pages: Int = 0
    public var bytesBefore: UInt64 = 0
    public var bytesAfter: UInt64 = 0
    public var note: String? = nil
}

public struct ToastLine: Identifiable, Equatable {
    public let id = UUID()
    public let label: String?
    public let text: String
}

public struct ToastPayload: Equatable {
    public enum Tone: Equatable {
        case info, error
    }
    public let tone: Tone
    public let title: String
    public let headline: String?
    public let stat: String?
    public let lines: [ToastLine]
    public let moreCount: Int
    public let gains: [String]
    public let risks: [String]
    public let footer: String?
    public let outputs: [String]
}

public struct PDFPageItem: Identifiable, Equatable {
    public let id = UUID()
    public let originalIndex: Int
    public var rotationDegrees: Int // 0, 90, 180, 270
    public var included: Bool
    public let thumbnailPNG: Data
}

public struct SummaryFact: Codable, Identifiable, Equatable {
    public var id: String { "\(label)-\(value)" }
    public let label: String
    public let value: String
}

public struct SummaryContent: Codable, Equatable {
    public var type: String?
    public var title: String?
    public var tldr: String?
    public var points: [String]?
    public var facts: [SummaryFact]?
    public var actions: [String]?
    public var keywords: [String]?
    public var questions: [String]?
}

public struct SummaryQAItem: Identifiable, Equatable {
    public let id = UUID()
    public let question: String
    public var answer: String
    public var finished: Bool
}

public struct SummaryDocumentJob: Identifiable, Equatable {
    public let id: String // input path
    public let name: String
    public var kind: String?
    public var pages: Int?
    public var rawText: String
    public var peekSentences: [String] = []
    public var statusText: String = "Reading document…"
    public var busy: Bool = true
    public var error: String?
    public var documentLanguage: String?
    public var outputLanguage: String?
    public var summary: SummaryContent?
    public var notes: [String] = []
    public var seconds: Double?
    public var qa: [SummaryQAItem] = []
    public var savedPath: String?
}
