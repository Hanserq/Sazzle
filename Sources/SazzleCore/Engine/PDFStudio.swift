import AppKit
import PDFKit
import Vision
import CryptoKit

/// Changes stay in memory until the user selects a destination.
@MainActor
public final class PDFStudio: ObservableObject {
    public let document: PDFDocument
    let source: URL
    private var openedDigest: SHA256.Digest
    public private(set) var originalSize: Int
    private struct Change {
        let apply: () -> Void
        let revert: () -> Void
    }
    private let edits = NSMapTable<PDFPage, PDFParagraph.Edits>(keyOptions: .weakMemory, valueOptions: .strongMemory)
    private var history: [Change] = []
    @Published private var cursor = 0
    public var canUndo: Bool { cursor > 0 }
    public var canRedo: Bool { cursor < history.count }

    public init(source: URL) throws {
        self.source = source
        let input = try Data(contentsOf: source, options: .mappedIfSafe)
        openedDigest = SHA256.hash(data: input)
        originalSize = input.count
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

    public func markup(_ selection: PDFSelection, kind: PDFAnnotationSubtype, color: NSColor) {
        let ink = kind == .highlight && color == .black ? NSColor.systemYellow : color
        var marks: [(PDFPage, PDFAnnotation)] = []
        for line in selection.selectionsByLine() {
            for page in line.pages {
                let rect = line.bounds(for: page)
                guard !rect.isEmpty else { continue }
                let mark = PDFAnnotation(bounds: rect, forType: kind, withProperties: nil)
                mark.color = kind == .highlight ? ink.withAlphaComponent(0.45) : ink
                marks.append((page, mark))
            }
        }
        add(marks)
    }

    func recolor(_ mark: PDFAnnotation, using color: NSColor) {
        guard document.allowsCommenting else { return }
        if mark.type == "FreeText" {
            let old = mark.fontColor
            commit({ mark.fontColor = color }, undo: { mark.fontColor = old })
            return
        }
        let old = mark.color
        let next = mark.type == "Highlight" ? color.withAlphaComponent(0.45) : color
        commit({ mark.color = next }, undo: { mark.color = old })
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

    public func paragraph(on page: PDFPage, at point: CGPoint) throws -> PDFParagraph? {
        guard document.allowsDocumentChanges, document.index(for: page) < document.pageCount else { return nil }
        return try PDFParagraph.at(point, on: page)
    }

    /// Move a rectangular piece of page artwork. Keep text outside the
    /// selection out of the translated layer so searches don't find duplicates.
    public func moveRegion(_ rect: CGRect, on page: PDFPage, to destination: CGRect, textOnly: Bool) throws {
        guard document.allowsDocumentChanges, page.rotation == 0, !rect.isEmpty,
              page.pageRef != nil else { throw PDFVectorPage.failure("Move requires an upright, editable page.") }
        let all = page.numberOfCharacters == 0 ? nil : page.selection(for: NSRange(location: 0, length: page.numberOfCharacters))
        let lines = (all?.selectionsByLine() ?? []).map { $0.bounds(for: page) }.filter { !$0.isEmpty }
        let selected = lines.filter { rect.contains(CGPoint(x: $0.midX, y: $0.midY)) }
        if !textOnly && lines.contains(where: { line in
            let overlap = rect.intersection(line)
            return overlap.width > 1 && overlap.height > 1 && !rect.insetBy(dx: -1, dy: -1).contains(line)
        }) {
            throw PDFVectorPage.failure("Include the whole text line in the region to avoid cutting off letters.")
        }
        let rest = lines.filter { !selected.contains($0) }
        let base = selected.isEmpty ? page : try PDFVectorPage.removing(selected, from: page).0
        let piece = rest.isEmpty ? page : try PDFVectorPage.removing(rest, from: page).0
        guard let baseRef = base.pageRef, let pieceRef = piece.pageRef else { throw CocoaError(.fileReadUnknown) }
        let media = page.bounds(for: .mediaBox)
        let data = try PDFVectorPage.write(media) { context in
            context.saveGState()
            if !textOnly {
                context.addRect(media)
                context.addRect(rect)
                context.clip(using: .evenOdd)
            }
            context.drawPDFPage(baseRef)
            context.restoreGState()
            context.translateBy(x: destination.minX - rect.minX, y: destination.minY - rect.minY)
            context.clip(to: rect)
            context.drawPDFPage(pieceRef)
        }
        let target = try PDFVectorPage.page(data)
        let moved = page.annotations.filter { rect.contains($0.bounds) }
        try swapPage(page, with: target, moving: moved,
                     delta: CGSize(width: destination.minX - rect.minX, height: destination.minY - rect.minY))
    }

    public func replace(_ paragraph: PDFParagraph, with text: NSAttributedString) throws {
        guard document.allowsDocumentChanges else { throw CocoaError(.fileWriteNoPermission) }
        if text.isEqual(to: paragraph.text) { return }
        let (pages, placements, layer) = try paragraph.render(text, previousEdits: edits.object(forKey: paragraph.source))
        if let layer { edits.setObject(layer, forKey: pages[0]) }
        let doc = document
        let source = paragraph.source
        let index = doc.index(for: source)
        guard index < doc.pageCount, pages.count == 1 || doc.allowsDocumentAssembly else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let marks = source.annotations.map { mark in
            (mark, mark.bounds, placements.first { $0.box.intersects(mark.bounds) })
        }
        commit({
            for (mark, rect, target) in marks {
                source.removeAnnotation(mark)
                mark.bounds = rect.offsetBy(dx: 0, dy: target?.dy ?? 0)
                pages[target?.page ?? 0].addAnnotation(mark)
            }
            for (offset, page) in pages.enumerated() { doc.insert(page, at: index + offset) }
            doc.removePage(at: index + pages.count)
        }, undo: {
            for (mark, rect, target) in marks {
                pages[target?.page ?? 0].removeAnnotation(mark)
                mark.bounds = rect
                source.addAnnotation(mark)
            }
            doc.insert(source, at: index)
            for _ in pages { doc.removePage(at: index + 1) }
        })
    }

    /// Work one scan at a time. Only the Vision input is a bitmap. The original
    /// page remains the background of the searchable vector PDF.
    public func recognizePage(_ page: PDFPage) async throws -> Int {
        guard document.allowsDocumentChanges else { throw CocoaError(.fileWriteNoPermission) }
        guard (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let source = page.pageRef else { return 0 }
        let sheet = page.bounds(for: .mediaBox)
        let rotation = page.rotation
        let result = try await Task.detached(priority: .userInitiated) { () -> (Data, Int)? in
            let rotated = rotation % 180 != 0
            let width = rotated ? sheet.height : sheet.width, height = rotated ? sheet.width : sheet.height
            let scale = min(3.5, 3600 / max(width, height, 1))
            let target = CGRect(x: 0, y: 0, width: ceil(width * scale), height: ceil(height * scale))
            guard !target.isEmpty, let bitmap = CGContext(data: nil, width: Int(target.width), height: Int(target.height),
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw CocoaError(.fileReadCorruptFile) }
            let transform = source.getDrawingTransform(.mediaBox, rect: target,
                rotate: Int32(rotation) - source.rotationAngle, preserveAspectRatio: false)
            bitmap.setFillColor(NSColor.white.cgColor)
            bitmap.fill(target)
            bitmap.concatenate(transform)
            bitmap.drawPDFPage(source)
            guard let image = bitmap.makeImage() else { throw CocoaError(.fileReadCorruptFile) }
            let lines = try PDFEngine.recognizeLines(in: image).compactMap { observation -> (String, CGRect)? in
                guard let text = observation.topCandidates(1).first?.string, !text.isEmpty else { return nil }
                return (text, VNImageRectForNormalizedRect(observation.boundingBox, image.width, image.height))
            }
            guard !lines.isEmpty else { return nil }
            let data = try PDFVectorPage.write(sheet) { context in
                context.drawPDFPage(source)
                context.concatenate(transform.inverted())
                context.setTextDrawingMode(.invisible)
                for (text, box) in lines { PDFEngine.drawInvisibleOCRString(text, in: box, context: context) }
            }
            return (data, lines.count)
        }.value
        try Task.checkCancellation()
        guard let (data, count) = result else { return 0 }
        let updated = try PDFVectorPage.page(data)
        guard updated.numberOfCharacters > 0 else { throw CocoaError(.fileWriteUnknown) }
        try swapPage(page, with: updated)
        return count
    }

    private func swapPage(_ page: PDFPage, with updated: PDFPage,
                          moving: [PDFAnnotation] = [], delta: CGSize = .zero) throws {
        updated.rotation = page.rotation
        updated.setBounds(page.bounds(for: .cropBox), for: .cropBox)
        let doc = document
        let index = doc.index(for: page)
        guard index < doc.pageCount else { throw CocoaError(.fileWriteUnknown) }
        func swap(_ from: PDFPage, _ to: PDFPage) {
            for annotation in from.annotations {
                from.removeAnnotation(annotation)
                if moving.contains(where: { $0 === annotation }) {
                    let sign: CGFloat = from === page ? 1 : -1
                    annotation.bounds = annotation.bounds.offsetBy(dx: sign * delta.width, dy: sign * delta.height)
                }
                to.addAnnotation(annotation)
            }
            doc.insert(to, at: index)
            doc.removePage(at: index + 1)
        }
        commit({ swap(page, updated) }, undo: { swap(updated, page) })
    }

    func placeImage(_ image: CGImage, on page: PDFPage, in rect: CGRect) throws {
        guard document.allowsDocumentChanges, let original = page.pageRef, page.rotation == 0 else {
            throw PDFVectorPage.failure("Choose an upright, editable page for the image.")
        }
        let factor = min(rect.width / CGFloat(image.width), rect.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * factor, height: CGFloat(image.height) * factor)
        let data = try PDFVectorPage.write(page.bounds(for: .mediaBox)) { context in
            context.drawPDFPage(original)
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                                            width: size.width, height: size.height))
        }
        try swapPage(page, with: PDFVectorPage.page(data))
    }

    public func extract(_ range: ClosedRange<Int>) throws -> Data {
        guard document.allowsCopying, range.lowerBound >= 1, range.upperBound <= document.pageCount else {
            throw CocoaError(.fileReadNoPermission)
        }
        let result = PDFDocument()
        for number in range {
            guard let page = document.page(at: number - 1)?.copy() as? PDFPage else { throw CocoaError(.fileReadUnknown) }
            result.insert(page, at: result.pageCount)
        }
        guard let data = result.dataRepresentation(), PDFDocument(data: data)?.pageCount == range.count else {
            throw CocoaError(.fileWriteUnknown)
        }
        return data
    }

    public func exportData(optimizeImages: Bool = false) throws -> Data {
        guard let standard = document.dataRepresentation(), let reopened = PDFDocument(data: standard),
              reopened.pageCount == document.pageCount else { throw CocoaError(.fileWriteUnknown) }
        var result = standard
        if optimizeImages,
           let optimized = document.dataRepresentation(options: [PDFDocumentWriteOption.optimizeImagesForScreenOption: true, PDFDocumentWriteOption.saveImagesAsJPEGOption: true]),
           optimized.count < result.count, let check = PDFDocument(data: optimized),
           check.pageCount == reopened.pageCount, check.string == reopened.string,
           (0..<check.pageCount).allSatisfy({ check.page(at: $0)?.annotations.count == reopened.page(at: $0)?.annotations.count }) {
            result = optimized
        }
        if let compact = PDFCompact.repack(result), let check = PDFDocument(data: compact),
           check.pageCount == reopened.pageCount, check.string == reopened.string {
            result = compact
        }
        return result
    }

    public func saveOriginal(_ data: Data) throws {
        guard let saved = PDFDocument(data: data), saved.pageCount == document.pageCount else {
            throw CocoaError(.fileWriteUnknown)
        }
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: source, options: .forReplacing, error: &coordinationError) { url in
            do {
                let current = try Data(contentsOf: url, options: .mappedIfSafe)
                guard SHA256.hash(data: current) == openedDigest else {
                    throw PDFVectorPage.failure("The original changed since you opened it. Save as a new file to keep both versions.")
                }
                try data.write(to: url, options: .atomic)
                openedDigest = SHA256.hash(data: data)
                originalSize = data.count
            } catch { writeError = error }
        }
        if let coordinationError { throw coordinationError }
        if let writeError { throw writeError }
    }

    public func saveCopy(toDownloads: Bool) throws -> URL {
        let folder = toDownloads ? AppPaths.downloadsDir : nil
        let output = OutputPath.uniqueFile(for: source, outDir: folder, suffix: "edited", ext: "pdf")
        try exportData().write(to: output, options: .withoutOverwriting)
        return output
    }
}
