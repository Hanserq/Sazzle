import AppKit
import PDFKit

/// Only process the single-page, single-stream output of our own Quartz writer.
/// Never parse the input file's xref, filters, object streams or font encodings.
enum PDFVectorPage {
    static func failure(_ message: String) -> NSError {
        NSError(domain: "PDFStudio", code: 2, userInfo: [NSLocalizedDescriptionKey: message])
    }

    static func write(_ media: CGRect, draw: (CGContext) -> Void) throws -> Data {
        let data = NSMutableData()
        var box = media
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw CocoaError(.fileWriteUnknown) }
        context.beginPDFPage(nil)
        draw(context)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    static func page(_ data: Data) throws -> PDFPage {
        guard let page = PDFDocument(data: data)?.page(at: 0) else { throw CocoaError(.fileWriteUnknown) }
        return page
    }

    static func removing(_ lines: [CGRect], from page: PDFPage) throws -> (PDFPage, [CGRect]) {
        let unsupported = failure("Sazzle couldn’t isolate this text safely. The page is unchanged.")
        guard let source = page.pageRef else { throw unsupported }
        let data = try write(page.bounds(for: .mediaBox)) { $0.drawPDFPage(source) }
        let copy = try self.page(data)
        var stream: CGPDFStreamRef?
        var format = CGPDFDataFormat.raw
        guard let dict = copy.pageRef?.dictionary,
              CGPDFDictionaryGetStream(dict, "Contents", &stream), let stream,
              let decoded = CGPDFStreamCopyData(stream, &format), format == .raw else { throw unsupported }
        var content = QuartzContent(bytes: [UInt8](decoded as Data))
        let mask = try content.removeText(in: lines)
        // Supply a new Contents object in memory. The final export draws only
        // this revision into a clean PDF, without embedding the prior bytes.
        let trailer = String(decoding: data.suffix(1024), as: UTF8.self)
        func number(_ key: String) -> Int? {
            guard let r = trailer.range(of: key, options: .backwards) else { return nil }
            return Int(trailer[r.upperBound...].drop(while: { $0.isWhitespace }).prefix(while: { $0.isNumber }))
        }
        let header = String(decoding: data.prefix(120), as: UTF8.self)
        guard let offset = number("startxref"), offset > 0, offset < data.count,
              let size = number("/Size"), let root = number("/Root"),
              let object = header.split(separator: "\n").dropFirst(2).first?.split(separator: " ").first.flatMap({ Int($0) }),
              header.contains("\(object) 0 obj"), header.contains("stream"),
              let pageMarker = data.range(of: Data("/Contents \(object) 0 R".utf8)),
              pageMarker.lowerBound < offset else { throw unsupported }
        var revision = data
        revision.append(Data("\n\(object) 0 obj\n<< /Length \(content.bytes.count) >>\nstream\n".utf8))
        revision.append(contentsOf: content.bytes)
        revision.append(Data("\nendstream\nendobj\n".utf8))
        let xref = revision.count
        let entry = String(format: "%010ld 00000 n ", data.count + 1)
        revision.append(Data("xref\n\(object) 1\n\(entry)\ntrailer\n<< /Size \(size) /Root \(root) 0 R /Prev \(offset) >>\nstartxref\n\(xref)\n%%EOF\n".utf8))
        let cleaned = try self.page(revision)
        // Reject partial removals, including text inside opaque form XObjects.
        if cleaned.numberOfCharacters > 0 {
            let all = cleaned.selection(for: NSRange(location: 0, length: cleaned.numberOfCharacters))
            for remaining in all?.selectionsByLine() ?? [] {
                let box = remaining.bounds(for: cleaned)
                if lines.contains(where: { $0.contains(CGPoint(x: box.midX, y: box.midY)) }) { throw unsupported }
            }
        }
        return (cleaned, mask)
    }
}

/// Quartz emits an explicit text matrix for each positioned run. Remove only
/// its show operation, keeping all paths, images, colours and graphics state.
private struct QuartzContent {
    var bytes: [UInt8]
    private var index = 0
    init(bytes: [UInt8]) { self.bytes = bytes }

    mutating func removeText(in lines: [CGRect]) throws -> [CGRect] {
        let unsupported = PDFVectorPage.failure("This page uses an unsupported text layout. No changes were made.")
        var state = (matrix: CGAffineTransform.identity, mode: 0)
        var stack: [(matrix: CGAffineTransform, mode: Int)] = []
        var position: CGPoint?
        var operands: [CGFloat] = []
        var arrayStart: Int?
        var stringStart: Int?
        var removed = Set<Int>(), scanned = Set<Int>()
        while index < bytes.count {
            let start = index
            let token = next()
            if token == "[" { arrayStart = start; continue }
            if token == "]" { stringStart = arrayStart; arrayStart = nil; continue }
            if arrayStart != nil || token.isEmpty { continue }
            if token == "string" { stringStart = start; continue }
            if let number = Double(token) { operands.append(CGFloat(number)); continue }
            switch token {
            case "q": stack.append(state)
            case "Q":
                guard let saved = stack.popLast() else { throw unsupported }
                state = saved
            case "Tr": state.mode = operands.last == 3 ? 3 : 0
            case "BT", "ET": position = nil
            case "cm", "Tm":
                guard operands.count == 6 else { throw unsupported }
                let m = CGAffineTransform(a: operands[0], b: operands[1], c: operands[2], d: operands[3],
                                          tx: operands[4], ty: operands[5]).concatenating(state.matrix)
                if token == "cm" { state.matrix = m }
                else { position = CGPoint.zero.applying(m) }
            case "Tj", "TJ":
                guard let position, let first = stringStart else { throw unsupported }
                if let i = lines.firstIndex(where: { $0.insetBy(dx: -1.5, dy: -0.3).contains(position) }) {
                    for j in first..<index { bytes[j] = 32 }
                    removed.insert(i)
                    if state.mode == 3 { scanned.insert(i) }
                }
            case "BI", "Td", "TD", "T*", "'", "\"": throw unsupported
            default: break
            }
            operands.removeAll(keepingCapacity: true)
            stringStart = nil
        }
        guard !lines.isEmpty, removed.count == lines.count else { throw unsupported }
        return scanned.map { lines[$0].insetBy(dx: -0.5, dy: -lines[$0].height * 0.14) }
    }

    // Literal and hex strings are opaque glyph data, including escaped
    // parentheses. Never interpret operators inside strings, names or arrays.
    private mutating func next() -> String {
        let start = index
        let first = bytes[index]
        index += 1
        switch first {
        case 0...32: return ""
        case 37:
            while index < bytes.count && bytes[index] != 10 && bytes[index] != 13 { index += 1 }
            return ""
        case 40:
            var depth = 1
            while index < bytes.count && depth > 0 {
                let b = bytes[index]
                index += 1
                if b == 92 { index = min(bytes.count, index + 1) }
                if b == 40 { depth += 1 }
                if b == 41 { depth -= 1 }
            }
            return "string"
        case 60:
            if index < bytes.count && bytes[index] == 60 { index += 1; return "<<" }
            while index < bytes.count && bytes[index] != 62 { index += 1 }
            index = min(bytes.count, index + 1)
            return "string"
        case 91: return "["
        case 93: return "]"
        default:
            while index < bytes.count && bytes[index] > 32 && ![37,40,41,47,60,62,91,93].contains(bytes[index]) { index += 1 }
            return String(decoding: bytes[start..<index], as: UTF8.self)
        }
    }
}
