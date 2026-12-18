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

    /// Read only Quartz's own normalized drawing commands. Cell boundaries
    /// come from stroked rules, independent of PDFKit's reading order.
    static func geometry(at point: CGPoint, on page: PDFPage) -> (cell: CGRect?, origins: [CGPoint])? {
        guard let ref = page.pageRef,
              let data = try? write(page.bounds(for: .mediaBox), draw: { $0.drawPDFPage(ref) }),
              let copy = try? self.page(data), let dict = copy.pageRef?.dictionary else { return nil }
        var stream: CGPDFStreamRef?
        var format = CGPDFDataFormat.raw
        guard CGPDFDictionaryGetStream(dict, "Contents", &stream), let stream,
              let decoded = CGPDFStreamCopyData(stream, &format), format == .raw else { return nil }
        var content = QuartzContent(bytes: [UInt8](decoded as Data))
        guard (try? content.removeText(in: [])) != nil else { return nil }
        return (content.cell(at: point), content.origins)
    }

    static func removing(_ lines: [CGRect], from page: PDFPage, expected: String? = nil) throws -> (PDFPage, [CGRect]) {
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
        // Compare the same Quartz representation before and after removal.
        // PDFKit may reorder columns, join cells or insert synthetic spaces.
        // Account for duplicate characters without depending on reading order.
        if let expected {
            func counts(_ text: String) -> [Unicode.Scalar: Int] {
                var result: [Unicode.Scalar: Int] = [:]
                for scalar in text.decomposedStringWithCompatibilityMapping.unicodeScalars
                    where !scalar.properties.isWhitespace { result[scalar, default: 0] += 1 }
                return result
            }
            var actual = counts(cleaned.string ?? "")
            for (scalar, n) in counts(expected) { actual[scalar, default: 0] += n }
            guard actual == counts(copy.string ?? "") else { throw unsupported }
        } else if cleaned.numberOfCharacters > 0 {
            // The midpoint of a line can be empty space between two cells.
            // Check the remaining words rather than the combined row.
            let raw = (cleaned.string ?? "") as NSString
            var start = 0
            for end in 0...raw.length where end == raw.length || raw.character(at: end) <= 32 {
                defer { start = end + 1 }
                guard end > start, let box = cleaned.selection(for: NSRange(location: start, length: end - start))?.bounds(for: cleaned) else { continue }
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

    private var rules: [CGRect] = []
    var origins: [CGPoint] = []

    func cell(at point: CGPoint) -> CGRect? {
        let vertical = rules.filter { $0.width < 0.5 && $0.height > 5 && $0.minY <= point.y && $0.maxY >= point.y }
        let horizontal = rules.filter { $0.height < 0.5 && $0.width > 5 && $0.minX <= point.x && $0.maxX >= point.x }
        guard let left = vertical.filter({ $0.midX < point.x }).max(by: { $0.midX < $1.midX }),
              let right = vertical.filter({ $0.midX > point.x }).min(by: { $0.midX < $1.midX }),
              let bottom = horizontal.filter({ $0.midY < point.y }).max(by: { $0.midY < $1.midY }),
              let top = horizontal.filter({ $0.midY > point.y }).min(by: { $0.midY < $1.midY }),
              [left, right].allSatisfy({ $0.minY <= bottom.midY + 1 && $0.maxY >= top.midY - 1 }),
              [bottom, top].allSatisfy({ $0.minX <= left.midX + 1 && $0.maxX >= right.midX - 1 }),
              top.midY - bottom.midY < 180 else { return nil }
        return CGRect(x: left.midX, y: bottom.midY, width: right.midX - left.midX, height: top.midY - bottom.midY)
    }

    mutating func removeText(in lines: [CGRect]) throws -> [CGRect] {
        let unsupported = PDFVectorPage.failure("This page uses an unsupported text layout. No changes were made.")
        var state = (matrix: CGAffineTransform.identity, mode: 0)
        var stack: [(matrix: CGAffineTransform, mode: Int)] = []
        var position: CGPoint?
        var cursor: CGPoint?
        var path: [CGRect] = []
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
            case "m", "l":
                if lines.isEmpty, operands.count == 2 {
                    let next = CGPoint(x: operands[0], y: operands[1]).applying(state.matrix)
                    if token == "l", let cursor {
                        path.append(CGRect(origin: cursor, size: .zero).union(CGRect(origin: next, size: .zero)))
                    }
                    cursor = next
                }
            case "re":
                if lines.isEmpty, operands.count == 4 {
                    let r = CGRect(x: operands[0], y: operands[1], width: operands[2], height: operands[3]).applying(state.matrix)
                    for x in [r.minX, r.maxX] { path.append(CGRect(x: x, y: r.minY, width: 0, height: r.height)) }
                    for y in [r.minY, r.maxY] { path.append(CGRect(x: r.minX, y: y, width: r.width, height: 0)) }
                }
            case "S", "s", "B", "B*", "b", "b*", "f", "f*", "n":
                if !["f", "f*", "n"].contains(token) { rules.append(contentsOf: path) }
                path.removeAll(keepingCapacity: true)
                cursor = nil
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
                if lines.isEmpty { origins.append(position) }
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
        guard removed.count == lines.count else { throw unsupported }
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

extension PDFVectorPage {
    /// Permanently removes text and pixels inside `rects` and paints solid redaction bars.
    static func redact(_ rects: [CGRect], on page: PDFPage, fillColor: NSColor) throws -> PDFPage {
        let valid = rects.filter { !$0.isEmpty }
        guard !valid.isEmpty, let source = page.pageRef else { return page }
        let media = page.bounds(for: .mediaBox)
        let crop = page.bounds(for: .cropBox)

        // Collect every individual word whose midpoint or significant overlap falls inside any redaction rect.
        var hitWordBoxes: [CGRect] = []
        if page.numberOfCharacters > 0 {
            let raw = (page.string ?? "") as NSString
            var start = 0
            for end in 0...raw.length where end == raw.length || raw.character(at: end) <= 32 {
                defer { start = end + 1 }
                guard end > start,
                      let box = page.selection(for: NSRange(location: start, length: end - start))?.bounds(for: page),
                      !box.isEmpty else { continue }
                let overlaps = valid.contains { r in
                    let inter = r.intersection(box)
                    return !inter.isEmpty && (inter.width * inter.height >= box.width * box.height * 0.25 || r.contains(CGPoint(x: box.midX, y: box.midY)))
                }
                if overlaps { hitWordBoxes.append(box) }
            }
        }

        // Fast vector path: strip all intersecting text runs cleanly from the stream and paint opaque redaction rects.
        if hitWordBoxes.isEmpty || ((try? removing(hitWordBoxes, from: page)) != nil) {
            let base = hitWordBoxes.isEmpty ? page : (try? removing(hitWordBoxes, from: page).0) ?? page
            let hasRemainingSecret = valid.contains { r in
                guard base.numberOfCharacters > 0,
                      let str = base.selection(for: r)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
                return !str.isEmpty
            }
            if !hasRemainingSecret, let baseRef = base.pageRef {
                let data = try write(media) { context in
                    context.drawPDFPage(baseRef)
                    context.setFillColor(fillColor.cgColor)
                    for r in valid { context.fill(r) }
                }
                let out = try self.page(data)
                out.rotation = page.rotation
                out.setBounds(crop, for: .cropBox)
                return out
            }
        }

        // Guaranteed-burn fallback: rasterize page at crisp 220 DPI, paint over redaction regions,
        // re-run Vision OCR ONLY outside redaction boxes so zero redacted text survives anywhere.
        let scale: CGFloat = min(3.0, 3200.0 / max(media.width, media.height, 1))
        let pw = max(1, Int((media.width * scale).rounded()))
        let ph = max(1, Int((media.height * scale).rounded()))
        guard let bitmap = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        bitmap.setFillColor(NSColor.white.cgColor)
        bitmap.fill(CGRect(x: 0, y: 0, width: pw, height: ph))
        bitmap.saveGState()
        bitmap.scaleBy(x: scale, y: scale)
        bitmap.translateBy(x: -media.minX, y: -media.minY)
        bitmap.drawPDFPage(source)
        bitmap.setFillColor(fillColor.cgColor)
        for r in valid { bitmap.fill(r) }
        bitmap.restoreGState()
        guard let burned = bitmap.makeImage() else { throw CocoaError(.fileWriteUnknown) }

        // Mask redactions white on OCR input image so OCR cannot hallucinate artifacts on edges.
        let ocrLines: [(String, CGRect)]
        if let ocrCtx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
            ocrCtx.draw(burned, in: CGRect(x: 0, y: 0, width: pw, height: ph))
            ocrCtx.saveGState()
            ocrCtx.scaleBy(x: scale, y: scale)
            ocrCtx.translateBy(x: -media.minX, y: -media.minY)
            ocrCtx.setFillColor(NSColor.white.cgColor)
            for r in valid { ocrCtx.fill(r.insetBy(dx: -2, dy: -2)) }
            ocrCtx.restoreGState()
            if let cleanImg = ocrCtx.makeImage(), let obs = try? PDFEngine.recognizeLines(in: cleanImg) {
                ocrLines = obs.compactMap { o in
                    guard let s = o.topCandidates(1).first?.string, !s.isEmpty else { return nil }
                    let imgRect = CGRect(x: o.boundingBox.minX * CGFloat(pw), y: o.boundingBox.minY * CGFloat(ph),
                                         width: o.boundingBox.width * CGFloat(pw), height: o.boundingBox.height * CGFloat(ph))
                    let pdfRect = CGRect(x: media.minX + imgRect.minX / scale, y: media.minY + imgRect.minY / scale,
                                         width: imgRect.width / scale, height: imgRect.height / scale)
                    return valid.contains(where: { $0.intersects(pdfRect) }) ? nil : (s, pdfRect)
                }
            } else {
                ocrLines = []
            }
        } else {
            ocrLines = []
        }

        let data = try write(media) { context in
            context.draw(burned, in: media)
            context.setTextDrawingMode(.invisible)
            for (txt, r) in ocrLines { PDFEngine.drawInvisibleOCRString(txt, in: r, context: context) }
        }
        let out = try self.page(data)
        out.rotation = page.rotation
        out.setBounds(crop, for: .cropBox)
        return out
    }
}
