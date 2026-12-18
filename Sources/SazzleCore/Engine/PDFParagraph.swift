import AppKit
import PDFKit

/// PDF lines are positioned independently. Infer a local text column and
/// preserve explicit breaks for short, centred lines such as cover captions.
@MainActor
public struct PDFParagraph {
    public let text: NSAttributedString
    public let frame: CGRect
    let source: PDFPage
    let background: PDFPage
    let scanRects: [CGRect]
    let lineRects: [CGRect]
    let maxHeight: CGFloat

    private struct Line {
        let range: NSRange
        let box: CGRect
        let font: NSFont
    }

    static func at(_ point: CGPoint, on page: PDFPage) throws -> PDFParagraph? {
        guard page.numberOfCharacters > 0,
              let all = page.selection(for: NSRange(location: 0, length: page.numberOfCharacters)),
              let attributed = page.attributedString else { return nil }
        let raw = attributed.string as NSString
        let sheet = page.bounds(for: .cropBox)
        func style(_ index: Int, _ height: CGFloat) -> NSFont {
            let font = attributed.attribute(.font, at: index, effectiveRange: nil) as? NSFont
            let size = font?.pointSize ?? height
            // Some PDFs use a 1 pt font with an external text transformation.
            let points = (height * 0.55 ... height * 1.45).contains(size) ? size : height
            let name = font?.fontName.split(separator: "+").last.map(String.init) ?? "Helvetica"
            if let local = NSFont(name: name, size: points) { return local }
            if let font, let family = font.familyName,
               let match = NSFontManager.shared.font(withFamily: family, traits: NSFontManager.shared.traits(of: font),
                                                      weight: NSFontManager.shared.weight(of: font), size: points) { return match }
            return NSFont.systemFont(ofSize: points, weight: name.lowercased().contains("bold") ? .bold : .regular)
        }
        let lines: [Line] = all.selectionsByLine().compactMap { line in
            guard line.numberOfTextRanges(on: page) == 1 else { return nil }
            var r = line.range(at: 0, on: page)
            guard r.location != NSNotFound, NSMaxRange(r) <= raw.length else { return nil }
            while r.length > 0 && raw.character(at: NSMaxRange(r) - 1) <= 32 { r.length -= 1 }
            while r.length > 0 && raw.character(at: r.location) <= 32 { r.location += 1; r.length -= 1 }
            let box = line.bounds(for: page)
            guard r.length > 0, !box.isEmpty, sheet.intersects(box) else { return nil }
            return Line(range: r, box: box, font: style(r.location, box.height))
        }
        let hits = lines.indices.filter { lines[$0].box.insetBy(dx: -1, dy: -1).contains(point) }
        guard let hit = hits.min(by: { abs(lines[$0].box.midY - point.y) < abs(lines[$1].box.midY - point.y) }) else { return nil }
        guard page.rotation % 360 == 0 else { throw PDFVectorPage.failure("Rotate this page upright before editing its text.") }
        func adjacent(_ a: Line, _ b: Line) -> Bool {
            let em = a.font.pointSize
            let gap = a.box.midY - b.box.midY
            let sameColumn = abs(a.box.minX - b.box.minX) < 1.6 * em || abs(a.box.midX - b.box.midX) < em
            return sameColumn && gap > 0.65 * em && gap < 1.68 * em &&
                abs(b.font.pointSize - em) < 0.15 * em &&
                NSFontManager.shared.traits(of: a.font).contains(.boldFontMask) == NSFontManager.shared.traits(of: b.font).contains(.boldFontMask)
        }
        var start = hit, end = hit
        while start > 0 && adjacent(lines[start - 1], lines[start]) { start -= 1 }
        while end + 1 < lines.count && adjacent(lines[end], lines[end + 1]) { end += 1 }
        let group = lines[start...end]
        let boxes = group.map(\.box)
        let bounds = boxes.reduce(CGRect.null) { $0.union($1) }
        let em = lines[start].font.pointSize
        let centered = abs(bounds.midX - sheet.midX) < em * 1.5 && boxes.allSatisfy { abs($0.midX - bounds.midX) < em }
        let step = end > start ? (lines[start].box.midY - lines[end].box.midY) / CGFloat(end - start) : em * 1.2
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = centered ? .center : .left
        paragraph.minimumLineHeight = step
        paragraph.maximumLineHeight = step
        paragraph.lineBreakMode = .byWordWrapping
        let text = NSMutableAttributedString()
        var width = bounds.width
        for i in group.indices {
            let line = lines[i]
            let piece = NSMutableAttributedString(string: raw.substring(with: line.range))
            attributed.enumerateAttributes(in: line.range) { attrs, range, _ in
                let font = style(range.location, line.box.height)
                let color = attrs[.foregroundColor] as? NSColor ?? .black
                piece.setAttributes([.font: font, .foregroundColor: color, .paragraphStyle: paragraph],
                                    range: NSRange(location: range.location - line.range.location, length: range.length))
            }
            width = max(width, piece.size().width)
            if i > start {
                let separator = centered || lines[i - 1].box.width < bounds.width * 0.68 ? "\n" : " "
                text.append(NSAttributedString(string: separator, attributes: piece.attributes(at: 0, effectiveRange: nil)))
            }
            text.append(piece)
        }
        let other = lines.indices.filter { !(start...end).contains($0) }.map { lines[$0].box }
        let right = other.filter { $0.minX >= bounds.maxX && $0.maxY > bounds.minY && $0.minY < bounds.maxY }
            .map(\.minX).min() ?? sheet.maxX
        if start == end { width = max(width, min(sheet.width * 0.75, width + em * 12)) }
        width = min(width + 1, centered ? 2 * min(bounds.midX - sheet.minX, right - bounds.midX) : right - bounds.minX)
        let x = centered ? bounds.midX - width / 2 : bounds.minX
        let top = bounds.maxY + (step - lines[start].box.height) / 2
        let bottom = other.filter { $0.maxY <= bounds.minY && $0.maxX > x && $0.minX < x + width }
            .map(\.maxY).max() ?? sheet.minY
        guard width > 1 else { return nil }
        let (background, masks) = try PDFVectorPage.removing(boxes, from: page)
        // Refuse edits that would also remove a neighboring column or caption.
        let remaining = (background.string ?? "").filter { !$0.isWhitespace }
        for index in lines.indices where !(start...end).contains(index) {
            let expected = raw.substring(with: lines[index].range).filter { !$0.isWhitespace }
            if !expected.isEmpty && !remaining.contains(expected) {
                throw PDFVectorPage.failure("This text shares a layout with another part of the page. No changes were made.")
            }
        }
        return PDFParagraph(text: text, frame: CGRect(x: x, y: top - step * CGFloat(group.count),
                            width: width, height: step * CGFloat(group.count)), source: page,
                            background: background, scanRects: masks, lineRects: boxes,
                            maxHeight: max(top - bottom, step * CGFloat(group.count)))
    }

    func drawBackground(_ context: CGContext) {
        if let original = background.pageRef { context.drawPDFPage(original) }
        context.setFillColor(NSColor.white.cgColor)
        for rect in scanRects { context.fill(rect) }
    }

    func render(_ value: NSAttributedString) throws -> PDFPage {
        let storage = NSTextStorage(attributedString: value)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: frame.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        guard layout.usedRect(for: container).maxY <= maxHeight + 1 else {
            throw PDFVectorPage.failure("This paragraph would overlap the text below or run off the page. Shorten it before applying.")
        }
        let data = try PDFVectorPage.write(source.bounds(for: .mediaBox)) { context in
            drawBackground(context)
            context.translateBy(x: frame.minX, y: frame.maxY)
            context.scaleBy(x: 1, y: -1)
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            layout.drawGlyphs(forGlyphRange: layout.glyphRange(for: container), at: .zero)
        }
        return try PDFVectorPage.page(data)
    }
}
