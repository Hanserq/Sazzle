import AppKit
import PDFKit

/// Edits are applied to the in-memory PDF. Only Save Copy writes to disk.
@MainActor
public final class PDFStudio: ObservableObject {
    public let document: PDFDocument
    private let source: URL
    private struct Change {
        let apply: () -> Void
        let revert: () -> Void
    }
    private var history: [Change] = []
    @Published private var cursor = 0
    public var canUndo: Bool { cursor > 0 }
    public var canRedo: Bool { cursor < history.count }

    public init(source: URL) throws {
        self.source = source
        document = try PDFEngine.openDocument(at: source)
        guard document.pageCount > 0 else { throw CocoaError(.fileReadCorruptFile) }
    }

    private func commit(_ apply: @escaping () -> Void, undo: @escaping () -> Void) {
        history.removeSubrange(cursor...)
        apply()
        history.append(Change(apply: apply, revert: undo))
        cursor += 1
    }

    public func undo() {
        guard canUndo else { return }
        cursor -= 1
        history[cursor].revert()
    }

    public func redo() {
        guard canRedo else { return }
        history[cursor].apply()
        cursor += 1
    }

    public func add(_ marks: [(PDFPage, PDFAnnotation)]) {
        guard !marks.isEmpty, document.allowsCommenting else { return }
        commit({ marks.forEach { $0.0.addAnnotation($0.1) } },
               undo: { marks.forEach { $0.0.removeAnnotation($0.1) } })
    }

    func remove(_ mark: PDFAnnotation, from page: PDFPage) {
        guard document.allowsCommenting else { return }
        commit({ page.removeAnnotation(mark) }, undo: { page.addAnnotation(mark) })
    }

    func move(_ mark: PDFAnnotation, from start: CGRect, to end: CGRect) {
        guard document.allowsCommenting, start != end else { return }
        commit({ mark.bounds = end }, undo: { mark.bounds = start })
    }

    func update(_ mark: PDFAnnotation, text: String) {
        let old = mark.contents
        guard document.allowsCommenting, text != old else { return }
        let original = mark.bounds
        var bounds = original
        if mark.type == "FreeText", let page = mark.page, let font = mark.font {
            let sheet = page.bounds(for: .cropBox)
            let measured = (text as NSString).boundingRect(
                with: CGSize(width: max(1, sheet.width - 12), height: sheet.height),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).integral.size
            bounds.size.width = min(sheet.width, max(original.width, measured.width + 12))
            bounds.size.height = min(sheet.height, max(original.height, measured.height + 10))
            bounds.origin.x = min(original.minX, sheet.maxX - bounds.width)
            bounds.origin.y = max(sheet.minY, original.maxY - bounds.height)
        }
        commit({ mark.bounds = bounds; mark.contents = text },
               undo: { mark.bounds = original; mark.contents = old })
    }

    public func rotate(_ page: PDFPage, by degrees: Int) {
        guard document.allowsDocumentAssembly else { return }
        let old = page.rotation
        commit({ page.rotation = (old + degrees + 360) % 360 }, undo: { page.rotation = old })
    }

    public func delete(_ index: Int) {
        let doc = document
        guard doc.allowsDocumentAssembly, doc.pageCount > 1, let page = doc.page(at: index) else { return }
        commit({ doc.removePage(at: index) }, undo: { doc.insert(page, at: index) })
    }

    public func movePage(_ index: Int, to destination: Int) {
        let doc = document
        guard doc.allowsDocumentAssembly, index != destination,
              (0..<doc.pageCount).contains(index), (0..<doc.pageCount).contains(destination) else { return }
        let swap = { doc.exchangePage(at: index, withPageAt: destination) }
        commit(swap, undo: swap)
    }

    public func insert(_ pages: [PDFPage], at index: Int) {
        let doc = document
        guard doc.allowsDocumentAssembly, !pages.isEmpty, (0...doc.pageCount).contains(index) else { return }
        commit({
            for (offset, page) in pages.enumerated() { doc.insert(page, at: index + offset) }
        }, undo: {
            for _ in pages { doc.removePage(at: index) }
        })
    }

    /// Trace dark ink on white or transparent paper as short horizontal runs.
    /// The resulting signature uses the same editable PDF ink as hand drawing.
    public static func signatureLines(_ image: CGImage) throws -> [[CGPoint]] {
        let small = ImageEngine.resize(image, rule: .maxEdge(640))
        guard let (w, h, pixels) = ImageEngine.extractRGBA8(small) else { throw CocoaError(.fileReadCorruptFile) }
        var lines: [[CGPoint]] = []
        for y in 0..<h {
            var first: Int?
            for x in 0...w {
                let i = (y * w + x) * 4
                if x < w && pixels[i + 3] > 64 &&
                    Int(pixels[i]) + Int(pixels[i + 1]) + Int(pixels[i + 2]) < 525 {
                    if first == nil { first = x }
                } else if let start = first {
                    lines.append([CGPoint(x: start, y: y), CGPoint(x: x, y: y)])
                    first = nil
                }
            }
        }
        guard !lines.isEmpty && lines.count <= 12000 else {
            throw NSError(domain: "PDFStudio", code: 1, userInfo: [NSLocalizedDescriptionKey: "Choose a clear signature in dark ink on white or transparent paper."])
        }
        return lines
    }

    public static func ink(_ strokes: [[CGPoint]], color: NSColor, width: CGFloat) -> PDFAnnotation? {
        let lines = strokes.filter { $0.count > 1 }
        guard !lines.isEmpty else { return nil }
        let bounds = lines.joined().reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
            .insetBy(dx: -width, dy: -width)
        let mark = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        mark.color = color
        let border = PDFBorder()
        border.lineWidth = width
        mark.border = border
        for line in lines {
            let path = NSBezierPath()
            for (i, p) in line.enumerated() {
                let local = CGPoint(x: p.x - bounds.minX, y: p.y - bounds.minY)
                if i == 0 { path.move(to: local) } else { path.line(to: local) }
            }
            mark.add(path)
        }
        return mark
    }

    /// Rebuild only the page whose embedded text changed. A clipping mask alone
    /// would leave the previous word in PDFKit's search results.
    public func replaceWord(on page: PDFPage, selection: PDFSelection, with text: String) throws {
        guard document.allowsDocumentChanges, let ref = page.pageRef,
              let string = page.string, selection.pages.first === page else { throw CocoaError(.fileWriteNoPermission) }
        let range = selection.range(at: 0, on: page)
        let sheet = page.bounds(for: .mediaBox)
        let box = selection.bounds(for: page)
        let scale = min(4, 4608 / max(sheet.width, sheet.height, 1))
        guard range.location != NSNotFound, !box.isEmpty, !sheet.isEmpty,
              let bitmap = CGContext(data: nil, width: Int(ceil(sheet.width * scale)),
                  height: Int(ceil(sheet.height * scale)), bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw CocoaError(.fileWriteUnknown) }
        bitmap.scaleBy(x: scale, y: scale)
        bitmap.translateBy(x: -sheet.minX, y: -sheet.minY)
        bitmap.setFillColor(NSColor.white.cgColor)
        bitmap.fill(sheet)
        bitmap.drawPDFPage(ref)
        bitmap.setFillColor(NSColor.white.cgColor)
        bitmap.fill(box)
        let data = NSMutableData()
        var media = sheet
        guard let image = bitmap.makeImage(), let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &media, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        context.beginPDFPage(nil)
        context.draw(image, in: sheet)

        // Keep unchanged text selectable at its old coordinates. Set the
        // replacement in the original word's space, without moving adjacent text.
        let original = selection.attributedString
        func draw(_ word: String, in rect: CGRect, visible: Bool) {
            guard !word.isEmpty, !rect.isEmpty else { return }
            let font = visible && (original?.length ?? 0) > 0 ? original?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont : nil
            let color = visible && (original?.length ?? 0) > 0 ? original?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor : nil
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: word, attributes: [
                .font: font ?? NSFont.systemFont(ofSize: rect.height * 0.85), .foregroundColor: color ?? NSColor.black
            ]))
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            guard width > 0 else { return }
            let heightScale = rect.height / max(1, ascent + descent)
            context.saveGState()
            context.setTextDrawingMode(visible ? .fill : .invisible)
            context.textMatrix = .identity
            context.translateBy(x: rect.minX, y: rect.minY + descent * heightScale)
            context.scaleBy(x: min(visible ? heightScale : .greatestFiniteMagnitude, rect.width / width), y: heightScale)
            context.textPosition = .zero
            CTLineDraw(line, context)
            context.restoreGState()
        }
        let raw = string as NSString
        let tokens = try NSRegularExpression(pattern: #"\S+"#)
        var inserted = false
        for match in tokens.matches(in: string, range: NSRange(location: 0, length: raw.length)) {
            let token = match.range
            if NSIntersectionRange(token, range).length == 0 {
                if let bounds = page.selection(for: token)?.bounds(for: page) {
                    draw(raw.substring(with: token), in: bounds, visible: false)
                }
            } else {
                if token.location < range.location {
                    let prefix = NSRange(location: token.location, length: range.location - token.location)
                    if let bounds = page.selection(for: prefix)?.bounds(for: page) { draw(raw.substring(with: prefix), in: bounds, visible: false) }
                }
                if !inserted { draw(text, in: box, visible: true); inserted = true }
                if NSMaxRange(token) > NSMaxRange(range) {
                    let suffix = NSRange(location: NSMaxRange(range), length: NSMaxRange(token) - NSMaxRange(range))
                    if let bounds = page.selection(for: suffix)?.bounds(for: page) { draw(raw.substring(with: suffix), in: bounds, visible: false) }
                }
            }
        }
        context.endPDFPage()
        context.closePDF()
        guard inserted, let updated = PDFDocument(data: data as Data)?.page(at: 0) else { throw CocoaError(.fileWriteUnknown) }
        updated.rotation = page.rotation
        updated.setBounds(page.bounds(for: .cropBox), for: .cropBox)
        let doc = document
        let index = doc.index(for: page)
        guard index < doc.pageCount else { throw CocoaError(.fileWriteUnknown) }
        func swap(_ from: PDFPage, _ to: PDFPage) {
            for annotation in from.annotations {
                from.removeAnnotation(annotation)
                to.addAnnotation(annotation)
            }
            doc.insert(to, at: index)
            doc.removePage(at: index + 1)
        }
        commit({ swap(page, updated) }, undo: { swap(updated, page) })
    }

    public func saveCopy(toDownloads: Bool) throws -> URL {
        let folder = toDownloads ? AppPaths.downloadsDir : nil
        let output = OutputPath.uniqueFile(for: source, outDir: folder, suffix: "edited", ext: "pdf")
        guard let data = document.dataRepresentation(), PDFDocument(data: data)?.pageCount == document.pageCount else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: output, options: .withoutOverwriting)
        return output
    }
}
