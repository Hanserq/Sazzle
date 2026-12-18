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

    public static let redactionTag = "__SAZZLE_REDACT__"

    public struct SignaturePreset: Codable, Identifiable, Equatable {
        public let id: UUID
        public var name: String
        public var strokes: [[CGPoint]]
        public var imported: Bool

        public init(id: UUID = UUID(), name: String, strokes: [[CGPoint]], imported: Bool) {
            self.id = id
            self.name = name
            self.strokes = strokes
            self.imported = imported
        }
    }

    public enum StampPreset: String, CaseIterable, Identifiable {
        case approved = "APPROVED"
        case confidential = "CONFIDENTIAL"
        case draft = "DRAFT"
        case final = "FINAL"
        case paid = "PAID"
        case reviewed = "REVIEWED"
        case void = "VOID"

        public var id: String { rawValue }

        public var color: NSColor {
            switch self {
            case .approved: return NSColor(calibratedRed: 0.09, green: 0.64, blue: 0.29, alpha: 1)
            case .confidential: return NSColor(calibratedRed: 0.86, green: 0.15, blue: 0.15, alpha: 1)
            case .draft: return NSColor(calibratedRed: 0.85, green: 0.47, blue: 0.02, alpha: 1)
            case .final: return NSColor(calibratedRed: 0.15, green: 0.39, blue: 0.92, alpha: 1)
            case .paid: return NSColor(calibratedRed: 0.05, green: 0.58, blue: 0.53, alpha: 1)
            case .reviewed: return NSColor(calibratedRed: 0.49, green: 0.23, blue: 0.93, alpha: 1)
            case .void: return NSColor(calibratedRed: 0.39, green: 0.45, blue: 0.55, alpha: 1)
            }
        }
    }

    public enum ReviewStatus: String, CaseIterable {
        case none = "None"
        case accepted = "Accepted"
        case rejected = "Rejected"
        case resolved = "Resolved"
    }

    public struct SecurityOptions: Equatable {
        public var userPassword: String
        public var ownerPassword: String
        public var allowPrinting: Bool
        public var allowCopying: Bool
        public var allowEditing: Bool

        public init(userPassword: String = "", ownerPassword: String = "",
                    allowPrinting: Bool = true, allowCopying: Bool = true, allowEditing: Bool = true) {
            self.userPassword = userPassword
            self.ownerPassword = ownerPassword
            self.allowPrinting = allowPrinting
            self.allowCopying = allowCopying
            self.allowEditing = allowEditing
        }

        public var isActive: Bool {
            !userPassword.isEmpty || !ownerPassword.isEmpty
        }
    }

    public struct DocumentMetadata: Equatable {
        public var title: String
        public var author: String
        public var subject: String
        public var keywords: String

        public init(title: String = "", author: String = "", subject: String = "", keywords: String = "") {
            self.title = title
            self.author = author
            self.subject = subject
            self.keywords = keywords
        }
    }

    public struct OutlineItem: Identifiable {
        public let id = UUID()
        public let title: String
        public let level: Int
        public let pageIndex: Int
        public let destination: PDFDestination?
    }

    public static func loadSavedSignatures(in dir: URL = AppPaths.appSupportDir) -> [SignaturePreset] {
        let url = dir.appendingPathComponent("signatures.json")
        guard let data = try? Data(contentsOf: url),
              let items = try? JSONDecoder().decode([SignaturePreset].self, from: data) else { return [] }
        return items
    }

    public static func saveSignaturePresets(_ presets: [SignaturePreset], in dir: URL = AppPaths.appSupportDir) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("signatures.json")
        if let data = try? JSONEncoder().encode(presets) {
            try? data.write(to: url, options: .atomic)
        }
    }

    public var pendingRedactionCount: Int {
        (0..<document.pageCount).compactMap { document.page(at: $0) }
            .flatMap(\.annotations)
            .filter { $0.contents == Self.redactionTag }
            .count
    }

    public var interactiveFieldCount: Int {
        (0..<document.pageCount).compactMap { document.page(at: $0) }
            .flatMap(\.annotations)
            .filter { $0.type == "Widget" }
            .count
    }

    public static func makeStamp(title: String, color: NSColor, at point: CGPoint, on page: PDFPage) -> PDFAnnotation {
        let label = title.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let font = NSFont.boldSystemFont(ofSize: 13)
        let sz = (label as NSString).size(withAttributes: [.font: font])
        let sheet = page.bounds(for: .cropBox)
        let w = min(sheet.width, max(92, sz.width + 24))
        let h = min(sheet.height, max(28, sz.height + 12))
        let x = max(sheet.minX, min(point.x - w / 2, sheet.maxX - w))
        let y = max(sheet.minY, min(point.y - h / 2, sheet.maxY - h))
        let mark = PDFAnnotation(bounds: CGRect(x: x, y: y, width: w, height: h), forType: .freeText, withProperties: nil)
        mark.contents = label
        mark.font = font
        mark.fontColor = color
        mark.color = color.withAlphaComponent(0.12)
        mark.alignment = .center
        mark.userName = "Stamp"
        mark.modificationDate = Date()
        let border = PDFBorder()
        border.lineWidth = 2.0
        mark.border = border
        return mark
    }

    public func markRedaction(bounds: CGRect, on page: PDFPage) {
        guard document.allowsCommenting, bounds.width > 2, bounds.height > 2 else { return }
        let mark = PDFAnnotation(bounds: bounds, forType: .square, withProperties: nil)
        mark.contents = Self.redactionTag
        mark.color = NSColor.systemRed
        mark.interiorColor = NSColor.systemRed.withAlphaComponent(0.28)
        let border = PDFBorder()
        border.lineWidth = 1.5
        border.style = .dashed
        border.dashPattern = [4, 3]
        mark.border = border
        mark.userName = "Redaction"
        add([(page, mark)])
    }

    public func markSelectionForRedaction(_ selection: PDFSelection) {
        var marks: [(PDFPage, PDFAnnotation)] = []
        for line in selection.selectionsByLine() {
            for page in line.pages {
                let rect = line.bounds(for: page)
                guard !rect.isEmpty else { continue }
                let mark = PDFAnnotation(bounds: rect.insetBy(dx: -1, dy: -1), forType: .square, withProperties: nil)
                mark.contents = Self.redactionTag
                mark.color = NSColor.systemRed
                mark.interiorColor = NSColor.systemRed.withAlphaComponent(0.28)
                mark.userName = "Redaction"
                marks.append((page, mark))
            }
        }
        add(marks)
    }

    public func applyRedactions(fillColor: NSColor = .black) throws -> Int {
        guard document.allowsDocumentChanges else { throw CocoaError(.fileWriteNoPermission) }
        var total = 0
        var pageTargets: [(index: Int, oldPage: PDFPage, marks: [PDFAnnotation], newPage: PDFPage)] = []
        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { continue }
            let marks = page.annotations.filter { $0.contents == Self.redactionTag }
            guard !marks.isEmpty else { continue }
            total += marks.count
            let rects = marks.map(\.bounds)
            for m in marks { page.removeAnnotation(m) }
            let updated: PDFPage
            do {
                updated = try PDFVectorPage.redact(rects, on: page, fillColor: fillColor)
            } catch {
                for m in marks { page.addAnnotation(m) }
                throw error
            }
            for m in marks { page.addAnnotation(m) }
            for ann in page.annotations where ann.contents != Self.redactionTag {
                if !rects.contains(where: { $0.intersects(ann.bounds) }) {
                    updated.addAnnotation(ann)
                }
            }
            pageTargets.append((i, page, marks, updated))
        }
        guard !pageTargets.isEmpty else { return 0 }
        let doc = document
        commit({
            for entry in pageTargets.reversed() {
                doc.insert(entry.newPage, at: entry.index)
                doc.removePage(at: entry.index + 1)
            }
        }, undo: {
            for entry in pageTargets.reversed() {
                doc.insert(entry.oldPage, at: entry.index)
                doc.removePage(at: entry.index + 1)
            }
        })
        return total
    }

    public func crop(_ page: PDFPage, to rect: CGRect) {
        guard document.allowsDocumentAssembly else { return }
        let media = page.bounds(for: .mediaBox)
        let clamped = rect.intersection(media)
        guard clamped.width >= 36, clamped.height >= 36 else { return }
        let old = page.bounds(for: .cropBox)
        commit({ page.setBounds(clamped, for: .cropBox) },
               undo: { page.setBounds(old, for: .cropBox) })
    }

    public func resetCrop(_ page: PDFPage) {
        guard document.allowsDocumentAssembly else { return }
        let old = page.bounds(for: .cropBox)
        let media = page.bounds(for: .mediaBox)
        guard old != media else { return }
        commit({ page.setBounds(media, for: .cropBox) },
               undo: { page.setBounds(old, for: .cropBox) })
    }

    public var metadata: DocumentMetadata {
        let attrs = document.documentAttributes ?? [:]
        let kw = (attrs[PDFDocumentAttribute.keywordsAttribute] as? [String])?.joined(separator: ", ")
            ?? (attrs[PDFDocumentAttribute.keywordsAttribute] as? String) ?? ""
        return DocumentMetadata(
            title: attrs[PDFDocumentAttribute.titleAttribute] as? String ?? "",
            author: attrs[PDFDocumentAttribute.authorAttribute] as? String ?? "",
            subject: attrs[PDFDocumentAttribute.subjectAttribute] as? String ?? "",
            keywords: kw
        )
    }

    public func updateMetadata(_ next: DocumentMetadata) {
        let prev = document.documentAttributes ?? [:]
        var updated = prev
        updated[PDFDocumentAttribute.titleAttribute] = next.title
        updated[PDFDocumentAttribute.authorAttribute] = next.author
        updated[PDFDocumentAttribute.subjectAttribute] = next.subject
        let kwList = next.keywords.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        updated[PDFDocumentAttribute.keywordsAttribute] = kwList
        let doc = document
        commit({ doc.documentAttributes = updated }, undo: { doc.documentAttributes = prev })
    }

    public func updateAnnotation(_ mark: PDFAnnotation, contents: String, status: ReviewStatus) {
        guard document.allowsCommenting else { return }
        let oldContents = mark.contents
        let oldDate = mark.modificationDate
        let prefixRemoved = contents.replacingOccurrences(of: #"^\[(Accepted|Rejected|Resolved)\]\s*"#, with: "", options: .regularExpression)
        let finalContents = status == .none ? prefixRemoved : "[\(status.rawValue)] \(prefixRemoved)"
        commit({
            mark.contents = finalContents
            mark.modificationDate = Date()
        }, undo: {
            mark.contents = oldContents
            mark.modificationDate = oldDate
        })
    }

    public static func reviewStatus(of mark: PDFAnnotation) -> ReviewStatus {
        let text = mark.contents ?? ""
        for s in ReviewStatus.allCases where s != .none {
            if text.hasPrefix("[\(s.rawValue)]") { return s }
        }
        return .none
    }

    public func outlineItems() -> [OutlineItem] {
        guard let root = document.outlineRoot else { return [] }
        var items: [OutlineItem] = []
        func walk(_ node: PDFOutline, level: Int) {
            for i in 0..<node.numberOfChildren {
                guard let child = node.child(at: i) else { continue }
                let label = (child.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !label.isEmpty {
                    let pageIdx = child.destination?.page.map { document.index(for: $0) } ?? 0
                    items.append(OutlineItem(title: label, level: level, pageIndex: pageIdx, destination: child.destination))
                }
                walk(child, level: level + 1)
            }
        }
        walk(root, level: 0)
        return items
    }

    public func addBookmark(title: String, pageIndex: Int) {
        guard let page = document.page(at: pageIndex) else { return }
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let root = document.outlineRoot ?? PDFOutline()
        if document.outlineRoot == nil { document.outlineRoot = root }
        let node = PDFOutline()
        node.label = clean
        let bounds = page.bounds(for: .cropBox)
        node.destination = PDFDestination(page: page, at: CGPoint(x: bounds.minX, y: bounds.maxY))
        let doc = document
        let idx = root.numberOfChildren
        commit({
            if doc.outlineRoot == nil { doc.outlineRoot = root }
            root.insertChild(node, at: idx)
        }, undo: {
            node.removeFromParent()
        })
    }

    public func duplicatePages(at indices: [Int]) {
        guard document.allowsDocumentAssembly else { return }
        let sorted = indices.sorted()
        guard let last = sorted.last else { return }
        let copies = sorted.compactMap { document.page(at: $0)?.copy() as? PDFPage }
        insert(copies, at: last + 1)
    }

    public func rotatePages(at indices: [Int], by degrees: Int) {
        guard document.allowsDocumentAssembly else { return }
        let targets = indices.compactMap { document.page(at: $0) }
        guard !targets.isEmpty else { return }
        let olds = targets.map(\.rotation)
        commit({
            for p in targets { p.rotation = (p.rotation + degrees + 360) % 360 }
        }, undo: {
            for (p, r) in zip(targets, olds) { p.rotation = r }
        })
    }

    public func deletePages(at indices: [Int]) {
        guard document.allowsDocumentAssembly else { return }
        let sorted = Array(Set(indices)).filter { (0..<document.pageCount).contains($0) }.sorted(by: >)
        guard !sorted.isEmpty, document.pageCount - sorted.count >= 1 else { return }
        let pairs: [(Int, PDFPage)] = sorted.compactMap { idx in
            guard let p = document.page(at: idx) else { return nil }
            return (idx, p)
        }
        let doc = document
        commit({
            for (idx, _) in pairs { doc.removePage(at: idx) }
        }, undo: {
            for (idx, p) in pairs.reversed() { doc.insert(p, at: idx) }
        })
    }

    public func applyHeaderFooter(left: String, center: String, right: String,
                                  batesPrefix: String, startNumber: Int, isHeader: Bool) {
        guard document.allowsCommenting else { return }
        let count = document.pageCount
        var marks: [(PDFPage, PDFAnnotation)] = []
        for i in 0..<count {
            guard let page = document.page(at: i) else { continue }
            let box = page.bounds(for: .cropBox)
            let bates = batesPrefix.isEmpty ? "" : String(format: "%@%04d", batesPrefix, startNumber + i)
            func expand(_ s: String) -> String {
                s.replacingOccurrences(of: "{page}", with: "\(i + 1)")
                    .replacingOccurrences(of: "{total}", with: "\(count)")
                    .replacingOccurrences(of: "{bates}", with: bates)
            }
            let y = isHeader ? box.maxY - 28 : box.minY + 12
            let items: [(String, NSTextAlignment, CGFloat)] = [
                (expand(left), .left, box.minX + 36),
                (expand(center), .center, box.midX - 90),
                (expand(right), .right, box.maxX - 216),
            ]
            for (text, align, x) in items where !text.trimmingCharacters(in: .whitespaces).isEmpty {
                let mark = PDFAnnotation(bounds: CGRect(x: x, y: y, width: 180, height: 18), forType: .freeText, withProperties: nil)
                mark.contents = text
                mark.font = .systemFont(ofSize: 10)
                mark.fontColor = NSColor(white: 0.25, alpha: 1)
                mark.color = .clear
                mark.alignment = align
                marks.append((page, mark))
            }
        }
        add(marks)
    }

    public func exportData(optimizeImages: Bool = false, flattenAnnotations: Bool = false, security: SecurityOptions? = nil) throws -> Data {
        var baseOptions: [PDFDocumentWriteOption: Any] = [:]
        if flattenAnnotations {
            baseOptions[.burnInAnnotationsOption] = true
        }
        if let security, security.isActive {
            let owner = security.ownerPassword.isEmpty ? security.userPassword : security.ownerPassword
            baseOptions[.ownerPasswordOption] = owner
            if !security.userPassword.isEmpty {
                baseOptions[.userPasswordOption] = security.userPassword
            }
            var permsRaw: UInt = 0
            if security.allowPrinting {
                permsRaw |= PDFAccessPermissions.allowsHighQualityPrinting.rawValue
                permsRaw |= PDFAccessPermissions.allowsLowQualityPrinting.rawValue
            }
            if security.allowCopying {
                permsRaw |= PDFAccessPermissions.allowsContentCopying.rawValue
                permsRaw |= PDFAccessPermissions.allowsContentAccessibility.rawValue
            }
            if security.allowEditing {
                permsRaw |= PDFAccessPermissions.allowsDocumentChanges.rawValue
                permsRaw |= PDFAccessPermissions.allowsDocumentAssembly.rawValue
                permsRaw |= PDFAccessPermissions.allowsCommenting.rawValue
                permsRaw |= PDFAccessPermissions.allowsFormFieldEntry.rawValue
            }
            baseOptions[.accessPermissionsOption] = NSNumber(value: permsRaw)
        }

        let standard = baseOptions.isEmpty
            ? document.dataRepresentation()
            : document.dataRepresentation(options: baseOptions)
        guard let standard else { throw CocoaError(.fileWriteUnknown) }
        if security?.isActive == true {
            return standard
        }
        guard let reopened = PDFDocument(data: standard),
              reopened.pageCount == document.pageCount else { throw CocoaError(.fileWriteUnknown) }
        var result = standard
        if optimizeImages {
            var opt = baseOptions
            opt[.optimizeImagesForScreenOption] = true
            opt[.saveImagesAsJPEGOption] = true
            if let optimized = document.dataRepresentation(options: opt),
               optimized.count < result.count, let check = PDFDocument(data: optimized),
               check.pageCount == reopened.pageCount, check.string == reopened.string,
               (0..<check.pageCount).allSatisfy({ check.page(at: $0)?.annotations.count == reopened.page(at: $0)?.annotations.count }) {
                result = optimized
            }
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
