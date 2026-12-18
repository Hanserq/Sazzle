import AppKit
import PDFKit

/// Preserve every positioned line break when opening a local text column.
@MainActor
public struct PDFParagraph {
    public let text: NSAttributedString
    public let frame: CGRect
    let cell: CGRect?
    let source: PDFPage
    let background: PDFPage
    let scanRects: [CGRect]
    let lineRects: [CGRect]
    let following: [(CGRect, NSAttributedString)]

    private struct Line {
        let range: NSRange
        let box: CGRect
        let font: NSFont
    }

    static func at(_ point: CGPoint, on page: PDFPage, singleLine: Bool = false) throws -> PDFParagraph? {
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
        let geometry = PDFVectorPage.geometry(at: point, on: page)
        let cell = geometry?.cell
        var lines: [Line] = []
        // A synthetic space in PDFKit can be the entire gap between columns.
        // Use selection bounds because characterBounds uses a different index
        // mapping for some PDFs with generated spaces.
        for line in all.selectionsByLine() {
            for part in 0..<line.numberOfTextRanges(on: page) {
                let range = line.range(at: part, on: page)
                guard range.location != NSNotFound, NSMaxRange(range) <= raw.length else { continue }
                var start = range.location
                func append(until end: Int) {
                    var r = NSRange(location: start, length: end - start)
                    while r.length > 0 && raw.character(at: NSMaxRange(r) - 1) <= 32 { r.length -= 1 }
                    while r.length > 0 && raw.character(at: r.location) <= 32 { r.location += 1; r.length -= 1 }
                    guard r.length > 0, var box = page.selection(for: r)?.bounds(for: page),
                          !box.isEmpty, sheet.intersects(box) else { return }
                    let font = style(r.location, box.height)
                    // A diagram may share a PDFKit line with a taller label in
                    // another column. Restore the individual run's baseline.
                    if box.height > font.pointSize * 1.25, let origins = geometry?.origins {
                        let candidates = origins.filter { abs($0.x - box.minX) < 0.5 && box.minY <= $0.y && $0.y <= box.maxY }
                        if candidates.count == 1 {
                            box.origin.y = candidates[0].y + font.descender
                            box.size.height = font.pointSize
                        }
                    }
                    lines.append(Line(range: r, box: box, font: font))
                }
                for i in range.location..<NSMaxRange(range) where raw.character(at: i) <= 32 {
                    let gap = page.selection(for: NSRange(location: i, length: 1))?.bounds(for: page)
                    if raw.character(at: i) < 32 || (gap?.width ?? 0) > max(4, (gap?.height ?? 0) * 0.85) {
                        append(until: i)
                        start = i + 1
                    }
                }
                append(until: NSMaxRange(range))
            }
        }
        if let cell {
            lines = lines.filter { cell.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }
                .sorted { $0.box.midY > $1.box.midY }
        }
        let hits = lines.indices.filter { cell != nil || lines[$0].box.insetBy(dx: -1, dy: -1).contains(point) }
        guard let hit = hits.min(by: { abs(lines[$0].box.midY - point.y) < abs(lines[$1].box.midY - point.y) }) else { return nil }
        guard page.rotation % 360 == 0 else { throw PDFVectorPage.failure("Rotate this page upright before editing its text.") }
        func adjacent(_ a: Line, _ b: Line) -> Bool {
            let em = a.font.pointSize
            let gap = a.box.midY - b.box.midY
            let sameColumn = abs(a.box.minX - b.box.minX) < 1.6 * em || abs(a.box.midX - b.box.midX) < em
            return !singleLine && sameColumn && gap > 0.65 * em && gap < 1.68 * em &&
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
                var run = attrs
                run[.font] = font
                run[.foregroundColor] = color
                run[.paragraphStyle] = paragraph
                piece.setAttributes(run,
                                    range: NSRange(location: range.location - line.range.location, length: range.length))
            }
            width = max(width, piece.size().width)
            if i > start {
                text.append(NSAttributedString(string: "\n", attributes: piece.attributes(at: 0, effectiveRange: nil)))
            }
            text.append(piece)
        }
        let other = lines.indices.filter { !(start...end).contains($0) }.map { lines[$0].box }
        let right = cell.map { $0.maxX - 1 } ?? other.filter { $0.minX >= bounds.maxX && $0.maxY > bounds.minY && $0.minY < bounds.maxY }
            .map(\.minX).min() ?? sheet.maxX
        if start == end { width = max(width, min(sheet.width * 0.75, width + em * 12)) }
        width = min(width + 1, centered ? 2 * min(bounds.midX - sheet.minX, right - bounds.midX) : right - bounds.minX)
        let x = centered ? bounds.midX - width / 2 : bounds.minX
        let top = bounds.maxY + (step - lines[start].box.height) / 2
        let following = lines.filter {
            $0.box.maxY <= bounds.minY && $0.box.maxX > x && $0.box.minX < x + width
        }.sorted { $0.box.maxY > $1.box.maxY }.map {
            ($0.box, attributed.attributedSubstring(from: $0.range))
        }
        guard width > 1 else { return nil }
        let background: PDFPage
        let masks: [CGRect]
        if let stripped = try? PDFVectorPage.removing(boxes, from: page, expected: text.string) {
            background = stripped.0
            masks = stripped.1
        } else {
            background = page
            masks = boxes.map { $0.insetBy(dx: -1.0, dy: -max(1.5, $0.height * 0.14)) }
        }
        return PDFParagraph(text: text, frame: CGRect(x: x, y: top - step * CGFloat(group.count),
                            width: width, height: step * CGFloat(group.count)), cell: cell, source: page,
                            background: background, scanRects: masks, lineRects: boxes,
                            following: following)
    }

    func drawBackground(_ context: CGContext) {
        if let original = background.pageRef { context.drawPDFPage(original) }
        context.setFillColor(NSColor.white.cgColor)
        for rect in scanRects { context.fill(rect) }
    }

    struct Placement {
        let box: CGRect
        let page: Int
        let dy: CGFloat
    }

    // Keep independent edits on a page in one Quartz pass. Redrawing each
    // earlier replacement as an embedded PDF produces a font subset per edit.
    final class Edits {
        let base: PDFPage
        let entries: [(CGRect, NSAttributedString)]
        init(base: PDFPage, entries: [(CGRect, NSAttributedString)]) {
            self.base = base
            self.entries = entries
        }
    }

    func render(_ value: NSAttributedString, preview: Bool = false,
                previousEdits: Edits? = nil) throws -> ([PDFPage], [Placement], Edits?) {
        let storage = NSTextStorage(attributedString: value)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: frame.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        let sheet = source.bounds(for: .cropBox)
        let margin = min(30, sheet.height * 0.05)
        var page = 0
        var top = frame.maxY
        var previous: CGFloat = 0
        var chunks: [[(NSRange, CGFloat)]] = [[]]
        var placements: [Placement] = []
        func fit(_ height: CGFloat) {
            let bottom = page == 0 ? min(frame.minY, sheet.minY + margin) : sheet.minY + margin
            if top - height < max(sheet.minY, bottom) - 0.5 {
                page += 1
                chunks.append([])
                top = sheet.maxY - margin
            }
        }
        layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: container)) { rect, _, _, range, _ in
            top -= rect.minY - previous
            fit(rect.height)
            chunks[page].append((range, top + rect.minY))
            previous = rect.maxY
            top -= rect.height
        }
        if value.string.last == "\n", layout.extraLineFragmentRect.height > 0 {
            let height = layout.extraLineFragmentRect.height
            fit(height)
            top -= height
            previous += height
        }
        if let cell, page > 0 || top < cell.minY - 0.5 {
            throw PDFVectorPage.failure("The text extends beyond this cell. Use ⌘− to reduce the text size or choose a wider cell.")
        }
        if cell == nil && (page > 0 || previous > frame.height + 1) {
            var baseline = frame.minY
            var offset: CGFloat = 0
            for (box, _) in following {
                if box.maxY <= baseline + 1 || placements.isEmpty {
                    top -= max(0, baseline - box.maxY)
                    fit(box.height)
                    offset = top - box.maxY
                    top -= box.height
                    baseline = box.minY
                }
                placements.append(Placement(box: box, page: page, dy: offset))
            }
        }
        var base = background
        var masks = scanRects
        var edits: Edits?
        if !placements.isEmpty {
            (base, masks) = try PDFVectorPage.removing(lineRects + placements.map(\.box), from: source)
        } else if !preview, chunks.count == 1, masks.isEmpty, previous <= frame.height + 1 {
            var entries: [(CGRect, NSAttributedString)] = []
            if let prior = previousEdits,
               !prior.entries.contains(where: { $0.0.intersects(frame) }),
               let stripped = try? PDFVectorPage.removing(lineRects, from: prior.base, expected: text.string),
               stripped.1.isEmpty {
                base = stripped.0
                entries = prior.entries
            }
            entries.append((frame, NSAttributedString(attributedString: value)))
            edits = Edits(base: base, entries: entries)
        }
        let pages = try chunks.indices.prefix(preview ? 1 : chunks.count).map { index -> PDFPage in
            let data = try PDFVectorPage.write(source.bounds(for: .mediaBox)) { context in
                if index == 0 {
                    if let original = base.pageRef { context.drawPDFPage(original) }
                    context.setFillColor(NSColor.white.cgColor)
                    for rect in masks { context.fill(rect) }
                }
                for (placement, item) in zip(placements, following) where placement.page == index {
                    let line = CTLineCreateWithAttributedString(item.1)
                    var descent: CGFloat = 0
                    let width = CTLineGetTypographicBounds(line, nil, &descent, nil)
                    context.saveGState()
                    context.translateBy(x: placement.box.minX, y: placement.box.minY + placement.dy + descent)
                    context.textMatrix = .identity
                    context.textPosition = .zero
                    if width > 0 { context.scaleBy(x: placement.box.width / width, y: 1) }
                    CTLineDraw(line, context)
                    context.restoreGState()
                }
                context.translateBy(x: frame.minX, y: 0)
                context.scaleBy(x: 1, y: -1)
                NSGraphicsContext.saveGraphicsState()
                defer { NSGraphicsContext.restoreGraphicsState() }
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
                if let edits {
                    for (rect, string) in edits.entries.dropLast() {
                        let prior = NSTextStorage(attributedString: string)
                        let manager = NSLayoutManager()
                        let box = NSTextContainer(size: CGSize(width: rect.width, height: .greatestFiniteMagnitude))
                        box.lineFragmentPadding = 0
                        manager.addTextContainer(box)
                        prior.addLayoutManager(manager)
                        manager.ensureLayout(for: box)
                        manager.drawGlyphs(forGlyphRange: manager.glyphRange(for: box),
                                           at: CGPoint(x: rect.minX - frame.minX, y: -rect.maxY))
                    }
                }
                for (range, origin) in chunks[index] {
                    layout.drawGlyphs(forGlyphRange: range, at: CGPoint(x: 0, y: -origin))
                }
            }
            let result = try PDFVectorPage.page(data)
            result.setBounds(sheet, for: .cropBox)
            return result
        }
        return (pages, placements, edits)
    }
}
