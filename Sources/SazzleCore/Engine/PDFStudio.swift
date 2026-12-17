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
        commit({ mark.contents = text }, undo: { mark.contents = old })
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
