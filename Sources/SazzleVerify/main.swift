import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import AppKit
import CoreText
import SazzleCore

final class MockModuleURLProtocol: URLProtocol {
    static var payloads: [String: Data] = [:]

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: NSError(domain: "MockURL", code: -1))
            return
        }
        guard let data = Self.payloads[url.absoluteString] else {
            let resp = HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let resp = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Content-Length": "\(data.count)"]
        )!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        // Deliver in two chunks so URLSession fires didWriteData reaching 100% right before finish
        let mid = max(1, data.count / 2)
        client?.urlProtocol(self, didLoad: data.prefix(mid))
        if mid < data.count {
            client?.urlProtocol(self, didLoad: data.suffix(data.count - mid))
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() {
        throw NSError(domain: "SazzleVerify", code: 1, userInfo: [NSLocalizedDescriptionKey: "ASSERTION FAILED: \(message)"])
    }
}

func makeTestImage(width: Int = 48, height: Int = 36) -> CGImage {
    var rgba = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let i = (y * width + x) * 4
            rgba[i]     = UInt8((x * 255) / max(width - 1, 1))
            rgba[i + 1] = UInt8((y * 255) / max(height - 1, 1))
            rgba[i + 2] = 140
            rgba[i + 3] = 255
        }
    }
    return ImageEngine.makeCGImage(rgba: rgba, width: width, height: height)!
}

@main
struct SazzleVerifyRunner {
    static func main() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sazzle-verify-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        var passed = 0
        func runTest(_ name: String, _ block: () async throws -> Void) async {
            do {
                try await block()
                print("PASS  \(name)")
                passed += 1
            } catch {
                fputs("FAIL  \(name): \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }

        await runTest("Ring geometry & sector hit-testing") {
            let cat = RingLayout.baseRings[.category]!
            try check(cat.items.count == 5, "category ring has 5 rooms")
            let center = CGPoint(x: 150, y: 150)
            let inside = RingLayout.zoneAt(point: center, center: center, ring: cat)
            try check(inside.zone == .core, "center hits dead zone")
            let top = RingLayout.zoneAt(point: CGPoint(x: 150, y: 65), center: center, ring: cat)
            if case .item(_, let item) = top.zone {
                try check(item.id == "cat-photo", "top slice hits cat-photo")
            } else {
                try check(false, "expected item hit")
            }
            for i in 0..<cat.items.count {
                let bounds = RingLayout.segmentPath(ring: cat, index: i, center: center).boundingRect
                try check(bounds.minX >= 25 && bounds.maxX <= 275 && bounds.minY >= 25 && bounds.maxY <= 275, "segment \(i) centered in stage")
            }
            let legacyJSON = Data("{}".utf8)
            let decodedSettings = try JSONDecoder().decode(StoredSettings.self, from: legacyJSON)
            try check(!decodedSettings.keepOrbVisible && decodedSettings.summonOnDrag, "default on-demand orb settings")
        }

        await runTest("Image encode & decode round-trips (14 formats incl. WebP/QOI/HDR/HEIC/AVIF)") {
            let cg = makeTestImage(width: 48, height: 36)
            for fmt in ["jpg", "png", "heic", "avif", "tiff", "bmp", "gif", "ico", "icns", "qoi", "hdr", "ppm", "svg", "webp"] {
                let (data, ext) = try ImageEngine.encodeData(cg, format: fmt, quality: 85)
                try check(!data.isEmpty, "non-empty output for \(fmt)")
                let outURL = dir.appendingPathComponent("test.\(ext)")
                try data.write(to: outURL)
                if fmt != "svg" {
                    let decoded = try ImageEngine.decodeCGImage(at: outURL)
                    try check(decoded.width > 0 && decoded.height > 0, "decoded \(fmt)")
                }
            }
        }

        await runTest("Photo Editor transforms, crop & CoreImage render") {
            let cg = makeTestImage(width: 40, height: 20)
            var edits = EditorEdits.identity
            edits = PhotoEditorEngine.turn(edits, clockwise: true)
            try check(edits.rotation == 90, "rotation 90")
            let size = PhotoEditorEngine.outputSize(originalWidth: 40, originalHeight: 20, edits: edits)
            try check(size.width == 20 && size.height == 40, "swapped dimensions")
            edits.adjust.contrast = 25
            edits.adjust.warmth = 30
            edits.adjust.exposure = -15
            edits.adjust.highlights = -25
            edits.adjust.shadows = 40
            edits.adjust.vibrance = 30
            edits.adjust.tint = 12
            edits.adjust.vignette = 30
            edits.adjust.sharpness = 25
            let rendered = PhotoEditorEngine.render(cg, edits: edits)
            try check(rendered.width == 20 && rendered.height == 40, "rendered dimensions")
        }

        await runTest("Free crop drawing, moving, edge handles and rotation") {
            let canvas = CGSize(width: 400, height: 200)
            let crop = EditorCrop.full.dragged(from: CGPoint(x: 300, y: 150), to: CGPoint(x: 100, y: 50), in: canvas)
            try check(crop.rect(in: canvas) == CGRect(x: 100, y: 50, width: 200, height: 100), "draw in reverse")
            var view = PhotoViewport()
            view.zoom(by: 2, at: CGPoint(x: 300, y: 100), fitted: canvas, canvas: canvas)
            try check(view.offset.width == -100 && view.scale == 2, "zoom anchors at cursor")
            view.pan(by: CGSize(width: 999, height: -999), fitted: canvas, canvas: canvas)
            try check(view.offset == CGSize(width: 200, height: -100), "pan clamps to photo")
            view.zoom(by: 0.1, at: .zero, fitted: canvas, canvas: canvas)
            try check(view.scale == 1 && view.offset == .zero, "fit clears pan")
            let inset = EditorCrop.full.scaled(by: 0.5)
            try check(inset == crop && inset.scaled(by: 3) == .full, "pinch stays centered within the photo")
            let moved = crop.dragged(from: CGPoint(x: 200, y: 100), to: CGPoint(x: 700, y: -100), in: canvas)
            try check(moved.rect(in: canvas) == CGRect(x: 200, y: 0, width: 200, height: 100), "move clamps inside photo")
            let edge = crop.dragged(from: CGPoint(x: 100, y: 100), to: CGPoint(x: -80, y: 40), in: canvas)
            try check(edge.rect(in: canvas) == CGRect(x: 0, y: 50, width: 300, height: 100), "left edge changes width only")
            let corner = crop.dragged(from: CGPoint(x: 300, y: 150), to: CGPoint(x: 450, y: 210), in: canvas)
            var edits = EditorEdits.identity
            edits.crop = corner
            edits = PhotoEditorEngine.turn(edits, clockwise: true)
            let size = PhotoEditorEngine.outputSize(originalWidth: 4000, originalHeight: 2000, edits: edits)
            try check(size.width == 1500 && size.height == 3000, "full resolution after crop and turn")
            let rendered = PhotoEditorEngine.render(makeTestImage(width: 400, height: 200), edits: edits)
            let subject = ImageEngine.makeCGImage(rgba: [0,0,0,0, 15,20,50,255], width: 2, height: 1)!
            var isolated = EditorEdits.identity
            isolated.cutout = true
            let cutout = try PhotoEditorEngine.saveEdited(input: dir.appendingPathComponent("subject.jpg"),
                                                          edits: isolated, outDir: dir, foreground: subject)
            let pixels = ImageEngine.extractRGBA8(try ImageEngine.decodeCGImage(at: cutout))!.2
            try check(cutout.pathExtension == "png" && pixels[3] == 0 && pixels[7] == 255, "cutout preserves transparency")
            try check(rendered.width == 150 && rendered.height == 300, "cropped output matches dimensions")
        }

        await runTest("Lightroom & Snapseed Photo Studio (LUT HSL, curves, selective points, heal, histogram, auto tone)") {
            // Create a vivid 120x80 sky+skin+shadow gradient test photo
            var rgba = [UInt8](repeating: 255, count: 120 * 80 * 4)
            for y in 0..<80 {
                for x in 0..<120 {
                    let i = (y * 120 + x) * 4
                    rgba[i]     = UInt8(min(255, 30 + x * 2))
                    rgba[i + 1] = UInt8(min(255, 40 + y * 2))
                    rgba[i + 2] = y < 40 ? 220 : 65
                    rgba[i + 3] = 255
                }
            }
            let src = ImageEngine.makeCGImage(rgba: rgba, width: 120, height: 80)!
            let hist = PhotoEditorEngine.histogram(for: src)
            try check(hist.red.count == 64 && hist.luma.count == 64, "histogram has 64 bins")
            let auto = PhotoEditorEngine.autoTone(for: src)
            var edits = EditorEdits.identity
            edits.adjust = auto
            edits.adjust.whites = 12
            edits.adjust.blacks = -8
            edits.adjust.texture = 25
            edits.adjust.clarity = 30
            edits.adjust.ambiance = 28
            edits.adjust.dehaze = 18
            edits.adjust.fade = 10
            edits.adjust.noiseReduction = 15
            edits.adjust.grain = 12
            edits.adjust.shadowHue = 200
            edits.adjust.shadowSat = 25
            edits.adjust.highlightHue = 40
            edits.adjust.highlightSat = 25
            edits.adjust.curve = ToneCurveAdjust(blacks: 5, shadows: 8, midtones: 10, highlights: -6, whites: 4)
            edits.adjust.hsl.saturation[HSLBand.blue.rawValue] = -40
            edits.adjust.hsl.hue[HSLBand.orange.rawValue] = 25
            edits.straighten = 3.5
            edits.perspectiveV = 6.0
            edits.selectivePoints = [SelectiveControlPoint(x: 0.5, y: 0.3, radius: 0.35, brightness: 20, contrast: 15, saturation: 20, structure: 25)]
            edits.healSpots = [HealSpot(x: 0.5, y: 0.5, sourceX: 0.6, sourceY: 0.5, radius: 0.05)]

            let proOut = PhotoEditorEngine.render(src, edits: edits)
            try check(proOut.width == 120 && proOut.height == 80, "Lightroom/Snapseed full pipeline renders clean dimensions")
            let presetDir = dir.appendingPathComponent("presets")
            let custom = EditorLook(id: "pro-test", label: "Pro Test", adjust: edits.adjust)
            EditorLooks.saveCustomPresets([custom], in: presetDir)
            try check(EditorLooks.loadCustomPresets(in: presetDir).first?.label == "Pro Test", "custom presets persist")
            let srcURL = dir.appendingPathComponent("pro.png")
            try ImageEngine.encodeData(src, format: "png", quality: 100).data.write(to: srcURL)
            let exported = try PhotoEditorEngine.saveEdited(input: srcURL, edits: edits, outDir: dir, quality: 88, format: "jpg")
            try check(exported.pathExtension == "jpg" && FileManager.default.fileExists(atPath: exported.path), "format override exports jpg")
        }

        await runTest("PDF Studio vector paragraph editing, reflow and undo") {
            try await MainActor.run {
                let ink = ImageEngine.makeCGImage(rgba: [255,255,255,255, 0,0,0,255, 0,0,0,0], width: 3, height: 1)!
                let lines = try PDFStudio.signatureLines(ink)
                try check(lines == [[CGPoint(x: 1, y: 0), CGPoint(x: 2, y: 0)]], "signature keeps dark ink only")
                let url = dir.appendingPathComponent("words.pdf")
                var sheet = CGRect(x: 0, y: 0, width: 400, height: 300)
                let context = CGContext(url as CFURL, mediaBox: &sheet, nil)!
                context.beginPDFPage(nil)
                context.stroke(CGRect(x: 15, y: 15, width: 370, height: 270))
                context.textPosition = CGPoint(x: 50, y: 220)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Submitted to", attributes: [.font: NSFont(name: "Helvetica-Bold", size: 13)!])), context)
                context.textPosition = CGPoint(x: 50, y: 100)
                let line = NSAttributedString(string: "Hello world neighbor", attributes: [.font: NSFont(name: "Helvetica", size: 15)!])
                CTLineDraw(CTLineCreateWithAttributedString(line), context)
                context.textPosition = CGPoint(x: 50, y: 82)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "second line", attributes: [.font: NSFont(name: "Helvetica", size: 15)!])), context)
                context.endPDFPage()
                context.closePDF()
                let studio = try PDFStudio(source: url)
                let page = studio.document.page(at: 0)!
                guard let block = try studio.paragraph(on: page, at: CGPoint(x: 98, y: 103)) else { throw CocoaError(.fileReadUnknown) }
                try check(block.text.string == "Hello world neighbor\nsecond line", "paragraph includes both lines: \(block.text.string)")
                let area = CGRect(x: 42, y: 75, width: 170, height: 44)
                try studio.moveRegion(area, on: page, to: area.offsetBy(dx: 80, dy: 50), textOnly: true)
                let moved = studio.document.page(at: 0)!
                let hits = studio.document.findString("world", withOptions: [])
                try check(hits.count == 1 && hits[0].bounds(for: moved).minY > 135, "move searchable paragraph once")
                studio.undo()
                let edited = NSMutableAttributedString(attributedString: block.text)
                edited.replaceCharacters(in: NSRange(location: 6, length: 5), with: "Earth and our lovely")
                try studio.replace(block, with: edited)
                studio.undo()
                try check(studio.document.string?.contains("world") == true, "undo restores old text")
                studio.redo()
                let result = try PDFEngine.openDocument(at: studio.saveCopy(toDownloads: false))
                let output = result.string ?? ""
                let saved = result.page(at: 0)!
                var resources: CGPDFDictionaryRef?, objects: CGPDFDictionaryRef?
                let hasImages = CGPDFDictionaryGetDictionary(saved.pageRef!.dictionary!, "Resources", &resources) &&
                    CGPDFDictionaryGetDictionary(resources!, "XObject", &objects)
                guard let label = try studio.paragraph(on: studio.document.page(at: 0)!, at: CGPoint(x: 65, y: 224)) else { throw CocoaError(.fileReadUnknown) }
                let font = label.text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
                try check(label.text.string == "Submitted to" && font?.pointSize == 13 && font?.fontName == "Helvetica-Bold", "full label with original weight and size")
                try check(!hasImages && output.contains("Submitted to") && output.contains("second"), "vector page and neighboring label survive: \(output)")
                try check(output.contains("Earth") && !output.contains("world") && output.contains("neighbor") && output.contains("Hello"), "searchable replacement: \\(output)")
                let long = NSAttributedString(string: String(repeating: "More\n", count: 34) + "Last",
                                              attributes: label.text.attributes(at: 0, effectiveRange: nil))
                try studio.replace(label, with: long)
                let flowed = try PDFEngine.openDocument(at: studio.saveCopy(toDownloads: false))
                try check(flowed.pageCount >= 3 && flowed.page(at: flowed.pageCount - 1)?.string?.contains("Earth") == true &&
                          flowed.string?.contains("Last") == true, "continuations preserve following text")
                studio.undo()
                try check(studio.document.pageCount == 1, "undo all continuation pages")
                studio.redo()
                try check(studio.document.pageCount == flowed.pageCount, "redo reflow")
            }
        }
        await runTest("Cover captions preserve breaks and push the following line down") {
            try await MainActor.run {
                let url = dir.appendingPathComponent("cover.pdf")
                var box = CGRect(x: 0, y: 0, width: 440, height: 320)
                let context = CGContext(url as CFURL, mediaBox: &box, nil)!
                context.beginPDFPage(nil)
                let captions = ["Rakhib Khan", "B.Tech CSE – 5th Semester", "Rayat Bahra University (Sunstone)"]
                for (index, caption) in captions.enumerated() {
                    context.textPosition = CGPoint(x: 24, y: 270 - index * 22)
                    let font = NSFont(name: index == 0 ? "Helvetica-Bold" : "Helvetica", size: 16)!
                    CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: caption, attributes: [.font: font])), context)
                }
                context.endPDFPage()
                context.closePDF()
                let studio = try PDFStudio(source: url)
                let page = studio.document.page(at: 0)!
                for y in [252, 230] {
                    let block = try studio.paragraph(on: page, at: CGPoint(x: 55, y: y))
                    try check(block?.text.string == captions.dropFirst().joined(separator: "\n"), "both clicks preserve cover layout")
                }
                guard let heading = try studio.paragraph(on: page, at: CGPoint(x: 55, y: 274)) else { throw CocoaError(.fileReadUnknown) }
                let text = NSAttributedString(string: "Rakhib Khan\nStudent", attributes: heading.text.attributes(at: 0, effectiveRange: nil))
                try studio.replace(heading, with: text)
                let saved = try PDFEngine.openDocument(at: studio.saveCopy(toDownloads: false))
                let hits = saved.findString("Rayat", withOptions: [])
                try check(hits.count == 1 && hits[0].bounds(for: saved.page(at: 0)!).midY < 220, "university moves down once")
            }
        }
        await runTest("PDF Studio index, table cells, repeated edits and markup") {
            try await MainActor.run {
                let url = dir.appendingPathComponent("table.pdf")
                var box = CGRect(x: 0, y: 0, width: 430, height: 400)
                let context = CGContext(url as CFURL, mediaBox: &box, nil)!
                context.beginPDFPage(nil)
                func label(_ text: String, _ x: CGFloat, _ y: CGFloat, bold: Bool = false) {
                    context.textPosition = CGPoint(x: x, y: y)
                    let font = NSFont(name: bold ? "Helvetica-Bold" : "Helvetica", size: bold ? 15 : 8)!
                    CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font])), context)
                }
                label("INDEX", 24, 353, bold: true)
                for x: CGFloat in [20, 54, 300, 370, 405] {
                    context.move(to: CGPoint(x: x, y: 86))
                    context.addLine(to: CGPoint(x: x, y: 306))
                    context.strokePath()
                }
                for i in 0...10 {
                    let y = CGFloat(306 - i * 22)
                    context.move(to: CGPoint(x: 20, y: y))
                    context.addLine(to: CGPoint(x: 405, y: y))
                    context.strokePath()
                    if i == 10 { break }
                    label(String(i + 1), 24, y - 14)
                    label("Network Topologies", 58, y - 14)
                    label("02/09/2026", 304, y - 14)
                }
                context.endPDFPage()
                context.closePDF()
                let studio = try PDFStudio(source: url)
                let doc = studio.document
                for (x, y, old, new) in [(32, 359, "INDEX", "CONTENTS"), (65, 295, "Network Topologies", "Local Area Networks"),
                                          (307, 295, "02/09/2026", "15/09/2026"), (26, 295, "1", "15")] {
                    guard let page = doc.page(at: 0), let block = try studio.paragraph(on: page, at: CGPoint(x: x, y: y)) else {
                        throw CocoaError(.fileReadUnknown)
                    }
                    try check(block.text.string == old, "only selected cell is edited: \(block.text.string)")
                    try studio.replace(block, with: NSAttributedString(string: new, attributes: block.text.attributes(at: 0, effectiveRange: nil)))
                }
                for (word, kind) in [("CONTENTS", PDFAnnotationSubtype.highlight), ("Local", .underline), ("Area", .strikeOut)] {
                    guard let hit = doc.findString(word, withOptions: []).first else { throw CocoaError(.fileReadUnknown) }
                    studio.markup(hit, kind: kind, color: .blue)
                }
                studio.undo()
                try check(doc.page(at: 0)?.annotations.count == 2, "markup undo")
                studio.redo()
                let output = try studio.exportData()
                guard let reopened = PDFDocument(data: output), let page = reopened.page(at: 0) else { throw CocoaError(.fileReadUnknown) }
                try check(Set(page.annotations.compactMap(\.type)) == ["Highlight", "Underline", "StrikeOut"], "all markup modes persist")
                try check(reopened.findString("Network Topologies", withOptions: []).count == 9 &&
                          reopened.findString("02/09/2026", withOptions: []).count == 9 &&
                          reopened.string?.contains("15/09/2026") == true, "neighbors survive")
                try check(output.count <= doc.dataRepresentation()!.count, "compression never increases export size")
            }
        }
        await runTest("PDF Studio original save and external change protection") {
            try await MainActor.run {
                let url = dir.appendingPathComponent("in-place.pdf")
                try FileManager.default.copyItem(at: dir.appendingPathComponent("table.pdf"), to: url)
                let studio = try PDFStudio(source: url)
                let page = studio.document.page(at: 0)!
                studio.rotate(page, by: 90)
                let data = try studio.exportData()
                try studio.saveOriginal(data)
                try check(PDFDocument(url: url)?.page(at: 0)?.rotation == 90, "saves to original URL")
                let external = Data("External version".utf8)
                try external.write(to: url, options: .atomic)
                var refused = false
                do { try studio.saveOriginal(data) } catch { refused = true }
                let contents = try Data(contentsOf: url)
                try check(refused && contents == external, "external file preserved")
            }
        }
        await runTest("Fillable PDF templates retain entered values after export") {
            try await MainActor.run {
                let studio = try PDFStudio(source: dir.appendingPathComponent("words.pdf"))
                for template in PDFFormTemplate.allCases {
                    let page = try template.makePage()
                    studio.insert([page], at: studio.document.pageCount)
                    guard let field = page.annotations.first else { throw CocoaError(.fileReadUnknown) }
                    field.widgetStringValue = "Sample"
                }
                let saved = try PDFEngine.openDocument(at: studio.saveCopy(toDownloads: false))
                try check(saved.pageCount == 4, "three forms inserted")
                let extracted = try studio.extract(2...3)
                try check(PDFDocument(data: extracted)?.pageCount == 2 && studio.document.pageCount == 4,
                          "extraction keeps original pages")
                let optimized = try studio.exportData(optimizeImages: true)
                try check(PDFDocument(data: optimized)?.page(at: 1)?.annotations.first?.widgetStringValue == "Sample",
                          "optional optimization keeps filled fields")
                for index in 1..<saved.pageCount {
                    try check(saved.page(at: index)?.annotations.contains { $0.widgetStringValue == "Sample" } == true,
                              "saved field on form \(index)")
                }
            }
        }
        await runTest("Scanned PDF Vision OCR, editing and searchable save") {
            let url = dir.appendingPathComponent("scanned.pdf")
            let bitmap = CGContext(data: nil, width: 1200, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            bitmap.setFillColor(NSColor.white.cgColor)
            bitmap.fill(CGRect(x: 0, y: 0, width: 1200, height: 600))
            bitmap.setFillColor(NSColor.black.cgColor)
            bitmap.textPosition = CGPoint(x: 100, y: 300)
            let caption = NSAttributedString(string: "Computer Science", attributes: [.font: NSFont(name: "Helvetica", size: 78)!])
            CTLineDraw(CTLineCreateWithAttributedString(caption), bitmap)
            var box = CGRect(x: 0, y: 0, width: 400, height: 200)
            let writer = CGContext(url as CFURL, mediaBox: &box, nil)!
            writer.beginPDFPage(nil)
            writer.draw(bitmap.makeImage()!, in: box)
            writer.endPDFPage()
            writer.closePDF()
            let studio = try await MainActor.run { try PDFStudio(source: url) }
            let scanned = await MainActor.run { studio.document.page(at: 0)! }
            let count = try await studio.recognizePage(scanned)
            try await MainActor.run {
                let page = studio.document.page(at: 0)!
                try check(count > 0 && page.string?.contains("Science") == true, "Vision added searchable text")
                guard let block = try studio.paragraph(on: page, at: CGPoint(x: 75, y: 108)) else { throw CocoaError(.fileReadUnknown) }
                let value = NSMutableAttributedString(attributedString: block.text)
                value.replaceCharacters(in: NSRange(location: 0, length: value.length), with: "Mathematics")
                try studio.replace(block, with: value)
                let saved = try PDFEngine.openDocument(at: studio.saveCopy(toDownloads: false))
                let output = saved.string ?? ""
                try check(output.contains("Mathematics") && !output.contains("Science"), "OCR replacement persists: \(output)")
            }
        }
        await runTest("PDF Studio signature, editable text, pages, undo and save copy") {
            let image = dir.appendingPathComponent("studio.png")
            try ImageEngine.encodeData(makeTestImage(width: 240, height: 300), format: "png", quality: 100).data.write(to: image)
            let source = try PDFEngine.mergeToPDF(inputs: [image, image], outDir: dir, options: .default)
            let url = URL(fileURLWithPath: source.path)
            let original = try Data(contentsOf: url)
            try await MainActor.run {
                let workspace = WorkshopCatalog.defaultWorkspaces[0]
                let tiles = WorkshopCatalog.buildRings(for: workspace, aiSupported: false)[.officePdf]?.items ?? []
                try check(tiles.contains { $0.id == WorkshopCatalog.pdfEditorId } && tiles.contains { $0.id == WorkshopCatalog.pdfPagesId }, "Edit and Pages both reachable")
                let session = try PDFStudio(source: url)
                let page = session.document.page(at: 0)!
                let signature = PDFStudio.ink([[CGPoint(x: 20, y: 35), CGPoint(x: 40, y: 10), CGPoint(x: 65, y: 55)],
                                               [CGPoint(x: 35, y: 25), CGPoint(x: 70, y: 25)]], color: .black, width: 2)
                try check(signature?.paths?.count == 2, "signature stores both strokes")
                let text = PDFAnnotation(bounds: CGRect(x: 20, y: 75, width: 100, height: 30), forType: .freeText, withProperties: nil)
                text.contents = "Sazzle"
                session.add([(page, signature!), (page, text)])
                session.undo()
                try check(page.annotations.isEmpty && session.canRedo, "undo markup")
                session.redo()
                session.rotate(page, by: 90)
                session.movePage(0, to: 1)
                session.insert([PDFPage()], at: 1)
                session.delete(0)
                session.undo()
                try check(session.document.pageCount == 3 && session.document.page(at: 2) === page, "restore page order")
                let out = try session.saveCopy(toDownloads: false)
                let result = try PDFEngine.openDocument(at: out)
                let saved = result.page(at: 2)
                try check(saved?.rotation == 90 && saved?.annotations.contains(where: { $0.contents == "Sazzle" }) == true, "rotation and editable text persist")
                try check(saved?.annotations.contains(where: { $0.paths?.count == 2 }) == true, "signature is still vector ink")
                let untouched = try Data(contentsOf: url)
                try check(url != out && untouched == original, "source remains unchanged")
            }
        }

        await runTest("PDF Craft studio (redaction, encryption, flattening, stamps, crop, metadata, Bates, bookmarks, signatures)") {
            let craftURL = dir.appendingPathComponent("craft.pdf")
            var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
            guard let ctx = CGContext(craftURL as CFURL, mediaBox: &mediaBox, nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            func drawLine(_ text: String, at pt: CGPoint) {
                let attr = NSAttributedString(string: text, attributes: [
                    .font: NSFont(name: "Helvetica", size: 14) ?? NSFont.systemFont(ofSize: 14),
                    .foregroundColor: NSColor.black
                ])
                let line = CTLineCreateWithAttributedString(attr)
                ctx.textMatrix = .identity
                ctx.textPosition = pt
                CTLineDraw(line, ctx)
            }
            ctx.beginPDFPage(nil)
            drawLine("Public Invoice Total", at: CGPoint(x: 60, y: 700))
            drawLine("SECRET-SSN-999", at: CGPoint(x: 60, y: 620))
            ctx.endPDFPage()
            ctx.beginPDFPage(nil)
            drawLine("Appendix Page Two", at: CGPoint(x: 60, y: 700))
            ctx.endPDFPage()
            ctx.closePDF()

            let studio = try PDFStudio(source: craftURL)
            try check(studio.document.pageCount == 2, "created 2-page PDF for craft tests")

            // Metadata + undo/redo
            studio.updateMetadata(PDFStudio.DocumentMetadata(title: "Craft Spec", author: "Sazzle", subject: "Audit", keywords: "pdf, craft"))
            try check(studio.metadata.title == "Craft Spec" && studio.metadata.keywords == "pdf, craft", "metadata updates")
            studio.undo()
            try check(studio.metadata.title != "Craft Spec", "metadata undo works")
            studio.redo()
            try check(studio.metadata.title == "Craft Spec", "metadata redo works")

            // Bookmarks + outline
            studio.addBookmark(title: "Summary", pageIndex: 0)
            studio.addBookmark(title: "Appendix", pageIndex: 1)
            try check(studio.outlineItems().map(\.title) == ["Summary", "Appendix"], "bookmarks added")
            studio.undo()
            try check(studio.outlineItems().map(\.title) == ["Summary"], "bookmark undo works")
            studio.redo()
            try check(studio.outlineItems().map(\.title) == ["Summary", "Appendix"], "bookmark redo works")

            // Header/Footer/Bates numbering
            studio.applyHeaderFooter(left: "Confidential", center: "Page {page}/{total}", right: "{bates}", batesPrefix: "SAZ-", startNumber: 1, isHeader: false)
            let p0Texts = (studio.document.page(at: 0)?.annotations ?? []).compactMap(\.contents)
            let p1Texts = (studio.document.page(at: 1)?.annotations ?? []).compactMap(\.contents)
            try check(p0Texts.contains("Confidential") && p0Texts.contains("Page 1/2") && p0Texts.contains("SAZ-0001"), "page 1 Bates/footer expanded")
            try check(p1Texts.contains("Page 2/2") && p1Texts.contains("SAZ-0002"), "page 2 Bates/footer expanded")

            // Stamp + Review status
            let p0 = studio.document.page(at: 0)!
            let stamp = PDFStudio.makeStamp(title: "approved", color: PDFStudio.StampPreset.approved.color, at: CGPoint(x: 200, y: 500), on: p0)
            try check(stamp.contents == "APPROVED", "stamp title uppercased")
            studio.add([(p0, stamp)])
            studio.updateAnnotation(stamp, contents: "Signed off", status: .accepted)
            try check(PDFStudio.reviewStatus(of: stamp) == .accepted && stamp.contents == "[Accepted] Signed off", "review status updates")

            // Crop + reset crop
            let p1 = studio.document.page(at: 1)!
            studio.crop(p1, to: CGRect(x: 40, y: 40, width: 400, height: 600))
            try check(p1.bounds(for: .cropBox).size == CGSize(width: 400, height: 600), "page crop applies")
            studio.resetCrop(p1)
            try check(p1.bounds(for: .cropBox) == p1.bounds(for: .mediaBox), "crop reset restores mediaBox")

            // Organize pages: duplicate, rotate, delete
            studio.duplicatePages(at: [1])
            try check(studio.document.pageCount == 3, "duplicate page adds page")
            studio.rotatePages(at: [2], by: 90)
            try check(studio.document.page(at: 2)?.rotation == 90, "rotatePages rotates target")
            studio.deletePages(at: [2])
            try check(studio.document.pageCount == 2, "deletePages removes target")

            // Permanent Redaction (stripping vector text + undo/redo)
            let hits = studio.document.findString("SECRET-SSN-999", withOptions: [])
            try check(!hits.isEmpty, "secret string exists before redaction")
            studio.markSelectionForRedaction(hits[0])
            try check(studio.pendingRedactionCount >= 1, "pending redaction marked")
            let applied = try studio.applyRedactions(fillColor: .black)
            try check(applied >= 1 && studio.pendingRedactionCount == 0, "redactions applied")
            try check(studio.document.findString("SECRET-SSN-999", withOptions: []).isEmpty, "redacted text is permanently stripped from PDF stream")
            try check(studio.document.string?.contains("Public Invoice Total") == true, "non-redacted text stays searchable")
            studio.undo()
            try check(!studio.document.findString("SECRET-SSN-999", withOptions: []).isEmpty, "undo restores pre-redaction page")
            studio.redo()
            try check(studio.document.findString("SECRET-SSN-999", withOptions: []).isEmpty, "redo reapplies redaction")

            // Flattening annotations
            let flatData = try studio.exportData(optimizeImages: false, flattenAnnotations: true)
            let flatDoc = PDFDocument(data: flatData)
            try check((flatDoc?.page(at: 0)?.annotations ?? []).isEmpty, "flattenAnnotations burns annotations out of active widgets")

            // Password encryption & permissions
            let sec = PDFStudio.SecurityOptions(userPassword: "open123", ownerPassword: "admin456", allowPrinting: true, allowCopying: false, allowEditing: false)
            let lockedData = try studio.exportData(optimizeImages: false, flattenAnnotations: false, security: sec)
            let lockedDoc = PDFDocument(data: lockedData)
            try check(lockedDoc?.isEncrypted == true && lockedDoc?.isLocked == true, "exported PDF is encrypted and locked")
            try check(lockedDoc?.unlock(withPassword: "wrong") == false, "wrong password rejected")
            try check(lockedDoc?.unlock(withPassword: "open123") == true && lockedDoc?.isLocked == false, "user password unlocks document")
            try check(lockedDoc?.allowsPrinting == true && lockedDoc?.allowsCopying == false, "access permissions enforced")

            // Signature vault persistence
            let sigDir = dir.appendingPathComponent("sig-vault")
            let sig = PDFStudio.SignaturePreset(name: "Alex", strokes: [[CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 30)]], imported: false)
            PDFStudio.saveSignaturePresets([sig], in: sigDir)
            try check(PDFStudio.loadSavedSignatures(in: sigDir) == [sig], "signature vault round-trips JSON")

            // Multi-PDF tab queueing in OrbViewModel (never discard other PDFs)
            let secondPDF = dir.appendingPathComponent("second.pdf")
            try studio.exportData().write(to: secondPDF)
            try await MainActor.run {
                let vm = OrbViewModel(
                    settingsStore: AppSettingsStore(directory: dir.appendingPathComponent("s")),
                    historyStore: HistoryStore(directory: dir.appendingPathComponent("h")),
                    moduleManager: ModuleManager(modelsDir: dir.appendingPathComponent("m"), toolsDir: dir.appendingPathComponent("t"))
                )
                vm.openPDFs(paths: [craftURL.path, secondPDF.path], toDownloads: false)
                guard case .pdfEditor(let firstPath, _) = vm.sidePanel else {
                    try check(false, "expected pdfEditor panel")
                    return
                }
                try check(firstPath == craftURL.path && vm.consumePendingPDFPaths() == [secondPDF.path], "opening 2 PDFs preserves both tabs")
                let thirdPDF = dir.appendingPathComponent("third.pdf")
                try Data(contentsOf: secondPDF).write(to: thirdPDF)
                vm.openPDFs(paths: [thirdPDF.path], toDownloads: false)
                try check(vm.consumePendingPDFPaths() == [thirdPDF.path], "opening another PDF while open queues tab instead of discarding")
            }
        }

        await runTest("PDF merge, numbers, watermark, rotate, split, compress, arrange") {
            let img1 = dir.appendingPathComponent("a.png")
            let img2 = dir.appendingPathComponent("b.png")
            try ImageEngine.encodeData(makeTestImage(width: 100, height: 120), format: "png", quality: 100).data.write(to: img1)
            try ImageEngine.encodeData(makeTestImage(width: 100, height: 120), format: "png", quality: 100).data.write(to: img2)

            let merged = try PDFEngine.mergeToPDF(inputs: [img1, img2], outDir: dir, options: .default)
            let pdfURL = URL(fileURLWithPath: merged.path)
            let doc = try PDFEngine.openDocument(at: pdfURL)
            try check(doc.pageCount == 2, "merged 2 pages")

            let numbered = try PDFEngine.numberPages(input: pdfURL, outDir: dir)
            let watermarked = try PDFEngine.watermarkPDF(input: pdfURL, text: "CONFIDENTIAL", outDir: dir)
            let rotated = try PDFEngine.rotatePDF(input: pdfURL, outDir: dir)
            let split = try PDFEngine.splitPDF(input: pdfURL, outDir: dir, onPage: { _, _ in })
            let items = try PDFEngine.loadArrangeItems(input: pdfURL)
            let arranged = try PDFEngine.saveArrangedPages(input: pdfURL, items: Array(items.reversed()), outDir: dir)

            try check(FileManager.default.fileExists(atPath: numbered.path), "numbered pdf")
            try check(FileManager.default.fileExists(atPath: watermarked.path), "watermarked pdf")
            try check(FileManager.default.fileExists(atPath: rotated.path), "rotated pdf")
            try check(split.pages == 2, "split 2 pdfs")
            try check(FileManager.default.fileExists(atPath: arranged.path), "arranged pdf")
        }

        await runTest("Tabular & Office conversions (CSV/JSON/XLSX/YAML/TOML/SQL/DOCX/EPUB/ODT/PDF/PPTX)") {
            let csvURL = dir.appendingPathComponent("sample.csv")
            try "name,score\nAlice,95\nBob,88\n".write(to: csvURL, atomically: true, encoding: .utf8)
            for target in ["json", "jsonl", "xlsx", "yaml", "toml", "xml", "sql", "md-table", "tsv"] {
                let item = try OfficeDataEngine.convert(input: csvURL, target: target, outDir: dir, options: .default, typstPath: nil, onPage: { _, _ in })
                try check(FileManager.default.fileExists(atPath: item.path), "tabular \(target)")
            }

            let mdURL = dir.appendingPathComponent("note.md")
            try "# Heading\n\nHello Sazzle world.\n\n- Item 1\n".write(to: mdURL, atomically: true, encoding: .utf8)
            for target in ["docx", "html", "txt", "rtf", "epub", "odt", "pdf", "pptx"] {
                let item = try OfficeDataEngine.convert(input: mdURL, target: target, outDir: dir, options: .default, typstPath: nil, onPage: { _, _ in })
                try check(FileManager.default.fileExists(atPath: item.path), "doc \(target)")
            }
        }

        await runTest("Subtitle conversions (SRT -> VTT/ASS/LRC/SBV/TTML/TXT/MD/DOCX)") {
            let srtURL = dir.appendingPathComponent("clip.srt")
            let srt = "1\n00:00:01,000 --> 00:00:03,500\nHello world\n\n2\n00:00:04,000 --> 00:00:06,200\nSecond line\n"
            try srt.write(to: srtURL, atomically: true, encoding: .utf8)
            for target in ["tr-vtt", "tr-ass", "tr-lrc", "tr-sbv", "tr-ttml", "tr-txt", "tr-md", "tr-docx"] {
                let item = try TranscribeSubtitleEngine.convertSubtitle(input: srtURL, target: target, outDir: dir)
                try check(FileManager.default.fileExists(atPath: item.path), "subtitle \(target)")
            }
        }

        await runTest("Archives (ZIP + WinZip AES-256 + TAR.GZ + Extract)") {
            let fileA = dir.appendingPathComponent("hello.txt")
            try "Secret payload 12345".write(to: fileA, atomically: true, encoding: .utf8)

            let plainZip = try ArchiveEngine.pack(inputs: [fileA], target: "zip", outDir: dir, password: nil, sevenZipPath: nil)
            let tarGz = try ArchiveEngine.pack(inputs: [fileA], target: "tar-gz", outDir: dir, password: nil, sevenZipPath: nil)
            let lockedZip = try ArchiveEngine.pack(inputs: [fileA], target: "zip-lock", outDir: dir, password: "secret99", sevenZipPath: nil)

            let extDir = dir.appendingPathComponent("out", isDirectory: true)
            try FileManager.default.createDirectory(at: extDir, withIntermediateDirectories: true)
            let extracted = try ArchiveEngine.extract(input: URL(fileURLWithPath: plainZip.path), outDir: extDir, password: nil, sevenZipPath: nil)

            try check(FileManager.default.fileExists(atPath: plainZip.path), "plain zip")
            try check(FileManager.default.fileExists(atPath: tarGz.path), "tar.gz")
            try check(FileManager.default.fileExists(atPath: lockedZip.path), "AES-256 zip")
            try check(FileManager.default.fileExists(atPath: extracted.path), "extracted zip")
        }

        await runTest("Fonts (SFNT <-> WOFF <-> EOT <-> WOFF2)") {
            let dummyTables: [(tag: UInt32, data: Data)] = [
                (0x68656164, Data(repeating: 0, count: 54)),
                (0x6E616D65, Data(repeating: 0, count: 16)),
            ]
            let sfnt = FontEngine.SFNTFont(flavor: 0x00010000, tables: dummyTables)
            let sfntBytes = FontEngine.writeSFNT(sfnt)
            let woffBytes = FontEngine.writeWOFF(sfnt)
            let eotBytes = FontEngine.writeEOT(sfnt)

            try check(FontEngine.detectKind(sfntBytes) == .sfnt, "detect sfnt")
            try check(FontEngine.detectKind(woffBytes) == .woff, "detect woff")
            try check(FontEngine.detectKind(eotBytes) == .eot, "detect eot")

            let roundTripped = try FontEngine.parseFont(data: woffBytes, kind: .woff)
            try check(roundTripped.tables.count == 2, "woff round-trip")

            if ImageEngine.findSystemTool("brotli") != nil {
                let woff2Bytes = try FontEngine.writeWOFF2(sfnt)
                try check(FontEngine.detectKind(woff2Bytes) == .woff2, "detect woff2")
                let parsed2 = try FontEngine.parseFont(data: woff2Bytes, kind: .woff2)
                try check(parsed2.tables.count == 2, "woff2 round-trip")
            }
        }

        await runTest("On-Demand Module Catalog & Manager lifecycle") {
            let ffReady = try await MainActor.run {
                let mgr = ModuleManager(
                    modelsDir: dir.appendingPathComponent("models"),
                    toolsDir: dir.appendingPathComponent("tools")
                )
                try check(ModuleCatalog.all.count == 7, "catalog has 7 modules")
                try check(!mgr.isReady(.upscaleFastFaces), "upscaleFastFaces not preinstalled")
                try check(!mgr.isReady(.whisperTranscribe), "whisperTranscribe not preinstalled")
                return mgr.isReady(.ffmpegMedia)
            }
            print("      (ffmpeg detected on system: \(ffReady))")
        }

        await runTest("Compress levels & live pre-drop estimate") {
            let img = dir.appendingPathComponent("photo.png")
            try ImageEngine.encodeData(makeTestImage(width: 240, height: 180), format: "png", quality: 100).data.write(to: img)
            let est = CompressEngine.estimateAllLevels(paths: [img], ffmpegAvailable: true)
            try check(est.count == 4, "4 compress level estimates")
            let out = try CompressEngine.compressFile(input: img, level: .strong, outDir: dir, ffmpegPath: nil)
            try check(FileManager.default.fileExists(atPath: out.path), "compressed output exists")

            // Transparent PNG target compress must not bloat using uncompressed VP8L
            var alphaPixels = [UInt8](repeating: 0, count: 160 * 160 * 4)
            for y in 0..<160 {
                for x in 0..<160 {
                    let i = (y * 160 + x) * 4
                    alphaPixels[i] = UInt8((x * 255) / 160)
                    alphaPixels[i + 1] = UInt8((y * 255) / 160)
                    alphaPixels[i + 2] = 200
                    alphaPixels[i + 3] = (x + y) % 5 == 0 ? 180 : 255
                }
            }
            let alphaURL = dir.appendingPathComponent("alpha.png")
            let rawPNG = try ImageEngine.encodeData(ImageEngine.makeCGImage(rgba: alphaPixels, width: 160, height: 160)!, format: "png", quality: 100).data
            try rawPNG.write(to: alphaURL)
            let alphaCmp = try CompressEngine.compressFile(input: alphaURL, level: .balanced, outDir: dir, ffmpegPath: nil)
            try check((alphaCmp.bytesAfter ?? UInt64.max) < UInt64(rawPNG.count), "transparent image compresses smaller (\(alphaCmp.bytesAfter ?? 0) < \(rawPNG.count))")

            // Multi-frame animated GIF compression keeps all frames
            let gifURL = dir.appendingPathComponent("anim.gif")
            let gifData = NSMutableData()
            let gifDest = CGImageDestinationCreateWithData(gifData, "com.compuserve.gif" as CFString, 4, nil)!
            for k in 0..<4 {
                CGImageDestinationAddImage(gifDest, makeTestImage(width: 120 + k * 2, height: 90), [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.2]] as CFDictionary)
            }
            try check(CGImageDestinationFinalize(gifDest), "created multi-frame gif")
            try (gifData as Data).write(to: gifURL)
            let gifCmp = try CompressEngine.compressFile(input: gifURL, level: .strong, outDir: dir, ffmpegPath: nil)
            let gifSrc = CGImageSourceCreateWithURL(URL(fileURLWithPath: gifCmp.path) as CFURL, nil)!
            try check(CGImageSourceGetCount(gifSrc) == 4, "animated GIF compression keeps all frames")

            // Searchable PDF compression retains selectable text
            let txtPDF = dir.appendingPathComponent("invoice.pdf")
            var box = CGRect(x: 0, y: 0, width: 612, height: 792)
            let ctx = CGContext(txtPDF as CFURL, mediaBox: &box, nil)!
            ctx.beginPDFPage(nil)
            ctx.draw(makeTestImage(width: 400, height: 300), in: CGRect(x: 60, y: 200, width: 480, height: 360))
            let attr = NSAttributedString(string: "Invoice #9941 Total", attributes: [.font: NSFont.systemFont(ofSize: 16)])
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: 60, y: 700)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
            ctx.endPDFPage()
            ctx.closePDF()
            let pdfCmp = try CompressEngine.compressFile(input: txtPDF, level: .strong, outDir: dir, ffmpegPath: nil)
            let reopenedPDF = PDFDocument(url: URL(fileURLWithPath: pdfCmp.path))
            try check(reopenedPDF?.string?.contains("Invoice") == true, "compressed PDF preserves searchable text")

            // ZIP Archive compression
            let zipURL = dir.appendingPathComponent("bundle.zip")
            try PureZipWriter.buildZipData(entries: [
                PureZipWriter.InMemoryEntry(path: "doc.txt", data: Data(repeating: 65, count: 4096)),
                PureZipWriter.InMemoryEntry(path: "img.png", data: rawPNG)
            ], password: nil).write(to: zipURL)
            let zipCmp = try CompressEngine.compressFile(input: zipURL, level: .balanced, outDir: dir, ffmpegPath: nil)
            try check(FileManager.default.fileExists(atPath: zipCmp.path), "archive compression succeeds")
        }

        await runTest("Adversarial Submenu Anti-Jitter Matrix (all rings + motionless dwell + fast sweep)") {
            func stagePoint(ring: Ring, index: Int, radius: CGFloat = 90) -> CGPoint {
                let a = ring.angle(at: index)
                return CGPoint(x: 150 + CGFloat(cos(a)) * radius, y: 150 + CGFloat(sin(a)) * radius)
            }
            func stagePoint(angleOffsetFromItem: Double, ring: Ring, index: Int, radius: CGFloat = 90) -> CGPoint {
                let a = ring.angle(at: index) + angleOffsetFromItem
                return CGPoint(x: 150 + CGFloat(cos(a)) * radius, y: 150 + CGFloat(sin(a)) * radius)
            }
            @MainActor func makeIsolatedVM() -> OrbViewModel {
                let stateDir = dir.appendingPathComponent("vm-\(UUID().uuidString)", isDirectory: true)
                return OrbViewModel(
                    settingsStore: AppSettingsStore(directory: stateDir),
                    historyStore: HistoryStore(directory: stateDir),
                    moduleManager: ModuleManager(modelsDir: stateDir.appendingPathComponent("m"), toolsDir: stateDir.appendingPathComponent("t"))
                )
            }

            let probeFile = dir.appendingPathComponent("probe.unknown").path
            try Data("probe".utf8).write(to: URL(fileURLWithPath: probeFile))

            let vm = await MainActor.run { makeIsolatedVM() }
            // Wait up to 0.5s for async `sazzle-ai status` check so category ring doesn't mutate mid-traversal
            try? await Task.sleep(nanoseconds: 250_000_000)
            let liveRings = await MainActor.run { vm.builtRings }
            var verifiedTransitions = 0

            // Find deterministic shortest nav path from .category to target using live builtRings
            func navPath(to goal: RingId, in rings: [RingId: Ring]) -> [(RingId, Int)]? {
                if goal == .category { return [] }
                var visited: Set<RingId> = [.category]
                var queue: [(RingId, [(RingId, Int)])] = [(.category, [])]
                while !queue.isEmpty {
                    let (curr, steps) = queue.removeFirst()
                    guard let ring = rings[curr] else { continue }
                    for (i, item) in ring.items.enumerated() {
                        guard let nxt = item.nav, !visited.contains(nxt) else { continue }
                        let nextSteps = steps + [(curr, i)]
                        if nxt == goal { return nextSteps }
                        visited.insert(nxt)
                        queue.append((nxt, nextSteps))
                    }
                }
                return nil
            }

            for parentId in RingId.allCases where parentId != .size && parentId != .custom {
                guard let parentRing = liveRings[parentId], let pathToParent = navPath(to: parentId, in: liveRings) else { continue }
                for (navIdx, navItem) in parentRing.items.enumerated() {
                    guard let targetId = navItem.nav, liveRings[targetId] != nil else { continue }
                    let p = stagePoint(ring: parentRing, index: navIdx)
                    let t0 = Date(timeIntervalSince1970: 10_000)

                    try await MainActor.run {
                        vm.startPicking(paths: [probeFile], toDownloads: false, fromPaste: false)
                        for (stepRingId, stepIdx) in pathToParent {
                            try check(vm.ringId == stepRingId, "expected \(stepRingId.rawValue) before nav click")
                            let stepRing = vm.builtRings[stepRingId]!
                            vm.handleStageClick(at: stagePoint(ring: stepRing, index: stepIdx))
                        }
                        try check(vm.ringId == parentId, "did not reach \(parentId.rawValue): got \(vm.ringId.rawValue)")
                    }

                    // 1) Sweep onto nav slice: must NOT fire prematurely at 0.05s or 0.14s
                    try await MainActor.run {
                        vm.updatePointer(pointInStage: CGPoint(x: 150, y: 150), isDrag: false, now: t0)
                        vm.updatePointer(pointInStage: p, isDrag: false, now: t0)
                        try check(vm.ringId == parentId, "\(parentId.rawValue) must not switch at 0.00s")
                        vm.updatePointer(pointInStage: p, isDrag: false, now: t0.addingTimeInterval(0.05))
                        try check(vm.ringId == parentId, "\(parentId.rawValue) must not switch at 0.05s")
                        vm.updatePointer(pointInStage: p, isDrag: false, now: t0.addingTimeInterval(0.14))
                        try check(vm.ringId == parentId, "\(parentId.rawValue) must not switch at 0.14s")

                        // 2) Dwell completes at 0.25s -> switches into targetId
                        vm.updatePointer(pointInStage: p, isDrag: false, now: t0.addingTimeInterval(0.25))
                        try check(vm.ringId == targetId, "expected \(parentId.rawValue)->\(targetId.rawValue), got \(vm.ringId.rawValue)")

                        // 3) Motionless + +-2.5deg jitter for 5 full seconds at same position -> MUST NEVER bounce back!
                        for step in 1...10 {
                            let jitterAngle = (step % 2 == 0 ? 0.02 : -0.02)
                            let jp = stagePoint(angleOffsetFromItem: jitterAngle, ring: parentRing, index: navIdx)
                            vm.updatePointer(pointInStage: jp, isDrag: false, now: t0.addingTimeInterval(0.25 + Double(step) * 0.5))
                            try check(vm.ringId == targetId, "JITTER BOUNCE on \(parentId.rawValue)->\(targetId.rawValue) at step \(step)")
                        }

                        // 4) Move to neighboring slice in targetRing (if non-nav exists, test both slice switch & re-arm):
                        // AI availability can add a lobby slice after the initial snapshot.
                        let targetRing = vm.currentRing
                        if let backIdx = targetRing.items.firstIndex(where: { $0.nav == parentId }) {
                            let otherIdx = (backIdx + 1) % targetRing.items.count
                            let otherPt = stagePoint(ring: targetRing, index: otherIdx)
                            vm.updatePointer(pointInStage: otherPt, isDrag: false, now: t0.addingTimeInterval(6.0))
                            // Now return cleanly to Back and dwell 0.25s -> must return to parentId!
                            let backPt = stagePoint(ring: targetRing, index: backIdx)
                            vm.updatePointer(pointInStage: backPt, isDrag: false, now: t0.addingTimeInterval(6.1))
                            try check(vm.ringId == targetId, "must dwell before going back")
                            vm.updatePointer(pointInStage: backPt, isDrag: false, now: t0.addingTimeInterval(6.35))
                            try check(vm.ringId == parentId, "did not return from \(targetId.rawValue) to \(parentId.rawValue)")
                            // Holding on parent slice for another 2s must ALSO stay latched on parentId!
                            vm.updatePointer(pointInStage: backPt, isDrag: false, now: t0.addingTimeInterval(8.35))
                            try check(vm.ringId == parentId, "bounced back into \(targetId.rawValue) after returning to \(parentId.rawValue)")
                        }
                    }
                    verifiedTransitions += 1
                }
            }
            try check(verifiedTransitions >= 30, "expected >=30 verified bidirectional nav transitions, tested \(verifiedTransitions)")

            // 5) Fast sweep across multiple nav tiles + real async motionless dwell (no follow-up move event!)
            let liveCat = await MainActor.run { vm.builtRings[.category]! }
            let filesIdx = liveCat.items.firstIndex(where: { $0.nav == .files }) ?? 4
            let tSweep = Date(timeIntervalSince1970: 20_000)
            try await MainActor.run {
                vm.startPicking(paths: [probeFile], toDownloads: false, fromPaste: false)
                for idx in 0..<4 {
                    vm.updatePointer(pointInStage: stagePoint(ring: liveCat, index: idx), isDrag: false, now: tSweep.addingTimeInterval(Double(idx) * 0.04))
                    try check(vm.ringId == .category, "fast sweep triggered premature nav at idx \(idx)")
                }
                // Land motionless on Files using wall-clock timer (zero extra mouseMoved calls):
                vm.updatePointer(pointInStage: stagePoint(ring: liveCat, index: filesIdx), isDrag: false, now: Date())
            }
            var openedFiles = false
            for _ in 0..<15 {
                try await Task.sleep(nanoseconds: 50_000_000)
                if await MainActor.run(body: { vm.ringId == .files }) {
                    openedFiles = true
                    break
                }
            }
            try await MainActor.run {
                try check(openedFiles, "motionless background dwell task must open .files cleanly (got \(vm.ringId.rawValue))")
                vm.closePicking(markConsumed: false)
            }
        }

        await runTest("Mixed PDF merge, duplicate names, batch cancellation and preferences") {
            let mgr = await MainActor.run { ModuleManager(modelsDir: dir.appendingPathComponent("m"), toolsDir: dir.appendingPathComponent("t")) }
            func run(_ urls: [URL], _ target: String, token: ConversionCancelToken? = nil) async -> BatchResult {
                await ConversionPipeline.convertBatch(paths: urls.map(\.path), target: target, toDownloads: false,
                    preset: nil, password: nil, watermarkText: nil, options: .default, moduleManager: mgr,
                    useFallbackForModule: false, cancelToken: token, onProgress: { _ in })
            }
            let fm = FileManager.default
            let other = dir.appendingPathComponent("other")
            try fm.createDirectory(at: other, withIntermediateDirectories: true)
            let first = dir.appendingPathComponent("sample.png")
            let second = other.appendingPathComponent("sample.png")
            try ImageEngine.encodeData(makeTestImage(width: 48, height: 64), format: "png", quality: 100).data.write(to: first)
            try Data("different".utf8).write(to: second)
            let pdf = try PDFEngine.mergeToPDF(inputs: [first, first], outDir: dir, options: .default)
            let merged = await run([first, URL(fileURLWithPath: pdf.path)], "pdf")
            try check(merged.outputs.count == 1 && merged.errors.isEmpty, "one combined output")
            let pages = try PDFEngine.openDocument(at: URL(fileURLWithPath: merged.outputs[0])).pageCount
            try check(pages == 3, "image plus two-page PDF keeps all pages")
            let folder = await run([first, second], "copy-folder")
            try check(folder.outputs.count == 1 && folder.errors.isEmpty, "one folder created")
            let names = try fm.contentsOfDirectory(atPath: folder.outputs[0])
            try check(Set(names) == ["sample.png", "sample_2.png"] && fm.fileExists(atPath: first.path) && fm.fileExists(atPath: second.path), "copies preserve originals and duplicate names")
            let token = ConversionCancelToken()
            token.cancel()
            let stopped = await run([first, second], "jpg", token: token)
            try check(stopped.outputs.isEmpty && stopped.errors.isEmpty, "cancel before first file")
            var old = try JSONDecoder().decode(StoredSettings.self, from: Data("{}".utf8))
            try check(!old.requireControlDrag && !old.hoverHaptics && !old.conversionSounds, "existing preferences stay quiet")
            try check(old.dragShortcut.key == nil && old.dragShortcut.modifiers != 0, "migrated Control shortcut")
            old.dragShortcut.key = 14
            old.dragShortcut.modifiers = 1 << 20
            old.requireControlDrag = true
            old.hoverHaptics = true
            old.conversionSounds = true
            let decoded = try JSONDecoder().decode(StoredSettings.self, from: JSONEncoder().encode(old))
            try check(decoded == old, "feedback and drag preferences persist")
        }

        await runTest("File-aware opening rings and Workshop overrides") {
            var workspace = WorkspaceConfig(id: "test", name: "Test", mode: .rooms, customSlots: [])
            let cases: [([String], RingId)] = [
                ([], .category), (["a.unknown"], .category), (["a.JPG"], .photo),
                (["a.png", "b.jpg"], .photoTools), (["a.mp4"], .video),
                (["a.wav"], .music), (["a.pdf"], .officePdf), (["a.docx"], .office),
                (["a.csv"], .officeData), (["a.ttf"], .filesFonts),
                (["a.srt"], .videoTranscribe), (["a.zip"], .files),
                (["a.pdf", "b.jpg"], .office), (["a.pdf", "b.pdf"], .office),
                (["a.mp4", "b.png"], .files), (["a.jpg", "b.pdf", "c.mov"], .files)
            ]
            for (paths, expected) in cases {
                try check(OpeningRing.resolve(paths: paths, workspace: workspace) == expected, "route \(paths) to \(expected)")
            }
            workspace.roomSlots[RingId.photo.rawValue] = ["png", "webp"]
            try check(OpeningRing.resolve(paths: ["a.png", "b.jpg"], workspace: workspace) == .photo, "preserve Photo shortcuts")
            workspace.roomSlots[RingId.category.rawValue] = ["cat-files", "jpg"]
            try check(OpeningRing.resolve(paths: ["a.mp4"], workspace: workspace) == .category, "preserve lobby")
            workspace.mode = .direct
            try check(OpeningRing.resolve(paths: ["a.mp4"], workspace: workspace) == .custom, "preserve direct workspace")
        }

        await runTest("Hands-free Selection Sync, Cancel Zombie Guard & Option-Resize Click") {
            let f1 = dir.appendingPathComponent("big1.png")
            let f2 = dir.appendingPathComponent("big2.png")
            let f3 = dir.appendingPathComponent("big3.png")
            try ImageEngine.encodeData(makeTestImage(width: 1600, height: 900), format: "png", quality: 100).data.write(to: f1)
            try Data("2".utf8).write(to: f2)
            try Data("3".utf8).write(to: f3)

            let vm = await MainActor.run {
                let stateDir = dir.appendingPathComponent("vm-handsfree-\(UUID().uuidString)", isDirectory: true)
                return OrbViewModel(
                    settingsStore: AppSettingsStore(directory: stateDir),
                    historyStore: HistoryStore(directory: stateDir),
                    moduleManager: ModuleManager(modelsDir: stateDir.appendingPathComponent("m"), toolsDir: stateDir.appendingPathComponent("t"))
                )
            }
            var cancelCallbacks = 0

            try await MainActor.run {
                vm.onWheelCancelled = { cancelCallbacks += 1 }
                // A) Open wheel with 0 selected files -> remains idle until user selects files
                vm.beginHotkeySession(selection: [])
                try check(vm.pickingPaths == nil && !vm.isRingOpen, "empty selection keeps wheel closed until file selected")

                vm.applyLiveSelection(["one.mp4", "two.mp4"])
                try check(vm.currentRing.items.contains { $0.id == "copy-folder" }, "multi-video wheel offers Folder")
                // B) User selects f1 -> wheel opens; traverses to Photo -> Formats; selects f2 + f3 live
                vm.applyLiveSelection([f1.path])
                try check(vm.pickingPaths == [f1.path], "opened wheel for 1st file")
                try check(vm.ringId == .photo, "Finder image opens Photo")
                vm.updateOptionKey(true)
                vm.applyLiveSelection([f1.path, "movie.mp4"])
                try check(vm.ringId == .size, "live changes preserve the Option overlay")
                vm.updateOptionKey(false)
                try check(vm.ringId == .batch && vm.currentRing.items.contains { $0.id == "copy-folder" }, "mixed live selection offers copy folder")
                try check(!vm.currentRing.items.contains { $0.id == "extract" || $0.id == "nobg" }, "mixed wheel avoids incompatible tools")
                vm.applyLiveSelection([f1.path])
                let photo = vm.currentRing
                let fmtIdx = photo.items.firstIndex(where: { $0.nav == .photoFormats })!
                vm.handleStageClick(at: CGPoint(x: 150 + CGFloat(cos(photo.angle(at: fmtIdx))) * 90, y: 150 + CGFloat(sin(photo.angle(at: fmtIdx))) * 90))
                try check(vm.ringId == .photoFormats, "navigated to photoFormats")

                vm.applyLiveSelection([f1.path, f2.path, f3.path])
                try check(vm.pickingPaths == [f1.path, f2.path, f3.path], "updated live to 3 files")
                try check(vm.ringId == .photoFormats, "live file selection MUST NOT reset current submenu ringId")

                // C) Two-finger cancel while Finder still reports same 3 files -> must NOT zombie-reopen!
                vm.cancelPickingWheel()
                try check(cancelCallbacks == 1 && vm.pickingPaths == nil, "two-finger cancel closes wheel")
                for _ in 0..<5 {
                    vm.applyLiveSelection([f1.path, f2.path, f3.path])
                    try check(vm.pickingPaths == nil, "consumed selection MUST NOT zombie-reopen wheel")
                }

                // D) Selecting a DIFFERENT set re-arms; pasting must NOT be overwritten by Finder poll
                vm.applyLiveSelection([f1.path, f2.path])
                try check(vm.pickingPaths == [f1.path, f2.path], "changed selection opens wheel")
                vm.startPicking(paths: [f3.path], toDownloads: true, fromPaste: true)
                try check(vm.ringId == .photo, "pasted image opens Photo")
                vm.applyLiveSelection([f1.path, f2.path, f3.path])
                try check(vm.pickingPaths == [f3.path], "Finder poll must NOT clobber clipboard paste session")

                // E) Hands-free Option key preset (720p) + release Option cleanly + click JPG
                vm.beginHotkeySession(selection: [f1.path])
                try check(vm.ringId == .photo, "hotkey opens Photo")
                vm.updateOptionKey(true)
                try check(vm.ringId == .size, "Option opens .size")
                let sizeRing = RingLayout.sizeRing
                let p720Idx = sizeRing.items.firstIndex(where: { $0.id == "720p" })!
                vm.updatePointer(pointInStage: CGPoint(x: 150 + CGFloat(cos(sizeRing.angle(at: p720Idx))) * 90, y: 150 + CGFloat(sin(sizeRing.angle(at: p720Idx))) * 90), isDrag: false)
                try check(vm.activePreset == "720p", "720p preset hovered")
                vm.updateOptionKey(false)
                try check(vm.ringId == .photo, "releasing Option returns cleanly to .photo")
                let jpgPt = CGPoint(x: 150 + CGFloat(cos(photo.angle(at: 0))) * 90, y: 150 + CGFloat(sin(photo.angle(at: 0))) * 90)
                vm.handleStageClick(at: jpgPt)
                try check(vm.pickingPaths == nil, "clicking JPG executes and closes picking")
            }

            // Wait cleanly until asynchronous conversion finishes (.ok or .error)
            var finalStatus: CoreStatus? = nil
            for _ in 0..<80 {
                finalStatus = await MainActor.run { vm.status }
                if finalStatus?.tone == .ok || finalStatus?.tone == .error { break }
                try await Task.sleep(nanoseconds: 40_000_000)
            }
            try check(finalStatus?.tone == .ok, "expected .ok conversion status, got \(String(describing: finalStatus))")
            let outPath = finalStatus?.outputs.first
            try check(outPath != nil, "expected JPG output from hands-free click execution")
            if let outPath {
                let resized = try ImageEngine.decodeCGImage(at: URL(fileURLWithPath: outPath))
                try check(resized.width == 1280 && resized.height == 720, "720p preset + JPG click produced \(resized.width)x\(resized.height)")
            }
            // Same Finder selection unchanged after click conversion MUST stay closed:
            try await MainActor.run {
                vm.applyLiveSelection([f1.path])
                try check(vm.pickingPaths == nil, "completed click selection must not reopen wheel")

                // F) Dragging files and dropping on CENTER core grabs them into hands-free picking mode!
                let centerPt = CGPoint(x: 150, y: 150)
                vm.handleDragEntered(paths: [f1.path, f2.path], pointInStage: centerPt)
                let grabbed = vm.handleDragDrop(paths: [f1.path, f2.path], pointInStage: centerPt)
                try check(grabbed && vm.pickingPaths == [f1.path, f2.path] && !vm.isDragging && vm.isRingOpen, "center drop MUST grab multiple files into hands-free picking")
                try check(vm.ringId == .batch && vm.currentRing.items.contains { $0.id == "nobg" }, "batch grab exposes Remove BG")
                let tools = vm.currentRing
                let backAngle = tools.angle(at: tools.items.firstIndex { $0.id == "back" }!)
                let toPhoto = CGPoint(x: 150 + cos(backAngle) * 90, y: 150 + sin(backAngle) * 90)
                vm.updatePointer(pointInStage: toPhoto, isDrag: false)
                try check(vm.currentCoreText.title == "Back to Photo", "Back previews its actual parent")
                vm.handleStageClick(at: toPhoto)
                try check(vm.ringId == .photo && vm.pickingPaths?.count == 2, "Back keeps the batch selected")
                vm.cancelPickingWheel()
                try check(vm.pickingPaths == nil, "cancel after center grab closes cleanly")

                // G) Drop on Back to grab the file and browse all rooms.
                vm.handleDragEntered(paths: [f1.path], pointInStage: centerPt)
                let ring = vm.currentRing
                let angle = ring.angle(at: ring.items.firstIndex { $0.nav == .category }!)
                let back = CGPoint(x: 150 + cos(angle) * 90, y: 150 + sin(angle) * 90)
                vm.handleDragUpdated(pointInStage: back)
                try check(vm.currentCoreText.title == "Back to All Rooms", "Back previews the lobby")
                let grabbedOnNav = vm.handleDragDrop(paths: [f1.path], pointInStage: back)
                try check(grabbedOnNav && vm.pickingPaths == [f1.path] && vm.ringId == .category, "Back drop grabs file and enters lobby")
                vm.closePicking(markConsumed: false)
            }
        }

        await runTest("Adversarial Paths, Wrong-Password Archive & Corrupt Input Resilience") {
            let weirdPNG = dir.appendingPathComponent("café résumé (final) 'v2' [test].png")
            let weirdCSV = dir.appendingPathComponent("hello 'world' & data.csv")
            let bogusPNG = dir.appendingPathComponent("corrupt_zero.png")
            try ImageEngine.encodeData(makeTestImage(width: 64, height: 48), format: "png", quality: 100).data.write(to: weirdPNG)
            try "col,val\n\"a,b\",42\n".write(to: weirdCSV, atomically: true, encoding: .utf8)
            try Data().write(to: bogusPNG)

            // Record-separator Finder output parser: dedup, directory trailing slash strip, drop missing paths, preserve Unicode/quotes
            let parsed = FinderSelectionReader.parseSelectionOutput(
                "\(weirdPNG.path)\u{001E}\(dir.path)/\u{001E}/no/such/path.png\u{001E}\(weirdPNG.path)\u{001E}\(weirdCSV.path)"
            )
            try check(parsed == [weirdPNG.path, dir.path, weirdCSV.path], "Finder parser edge cases: \(parsed)")

            // Unicode/special filename conversions
            let convWeird = try ImageEngine.convertImage(input: weirdPNG, target: "webp", outDir: dir, options: .default)
            try check(FileManager.default.fileExists(atPath: convWeird.path), "special filename webp exists")
            let csvOut = try OfficeDataEngine.convert(input: weirdCSV, target: "json", outDir: dir, options: .default, typstPath: nil, onPage: { _, _ in })
            try check(FileManager.default.fileExists(atPath: csvOut.path), "special csv json exists")

            // Wrong-password archive failure vs correct password extract
            let secretFile = dir.appendingPathComponent("vault.txt")
            try "top secret payload".write(to: secretFile, atomically: true, encoding: .utf8)
            let locked = try ArchiveEngine.pack(inputs: [secretFile], target: "zip-lock", outDir: dir, password: "correct-horse", sevenZipPath: nil)
            let extractOut = dir.appendingPathComponent("extracted_vault", isDirectory: true)
            try FileManager.default.createDirectory(at: extractOut, withIntermediateDirectories: true)
            var missingPwdPrompted = false
            do {
                _ = try ArchiveEngine.extract(input: URL(fileURLWithPath: locked.path), outDir: extractOut, password: nil, sevenZipPath: nil)
            } catch {
                missingPwdPrompted = error.localizedDescription.contains("password-protected")
            }
            try check(missingPwdPrompted, "missing password MUST report password-protected")

            var wrongRejected = false
            do {
                _ = try ArchiveEngine.extract(input: URL(fileURLWithPath: locked.path), outDir: extractOut, password: "wrong-password", sevenZipPath: nil)
            } catch {
                wrongRejected = error.localizedDescription.contains("wrong password")
            }
            try check(wrongRejected, "wrong archive password MUST report wrong password")

            let okExtract = try ArchiveEngine.extract(input: URL(fileURLWithPath: locked.path), outDir: extractOut, password: "correct-horse", sevenZipPath: nil)
            try check(FileManager.default.fileExists(atPath: okExtract.path), "correct password extracts cleanly")
            let recoveredText = try String(contentsOfFile: okExtract.path, encoding: .utf8)
            try check(recoveredText == "top secret payload", "extracted payload byte mismatch: \(recoveredText)")

            // Corrupt 0-byte input gracefully reports errors via pipeline without crashing
            let mgr = await MainActor.run { ModuleManager(modelsDir: dir.appendingPathComponent("m"), toolsDir: dir.appendingPathComponent("t")) }
            let batchErr = await ConversionPipeline.convertBatch(
                paths: [bogusPNG.path, dir.appendingPathComponent("missing.png").path],
                target: "jpg",
                toDownloads: false,
                preset: nil,
                password: nil,
                watermarkText: nil,
                options: .default,
                moduleManager: mgr,
                useFallbackForModule: false,
                onProgress: { _ in }
            )
            try check(batchErr.outputs.isEmpty && batchErr.errors.count == 2, "corrupt/missing batch should cleanly report 2 errors, got \(batchErr.errors.count)")
        }

        await runTest("Adaptive Display Bounds (4 corners, small displays, negative monitors, toast flip & timeout)") {
            let screens = [
                NSRect(x: 0, y: 0, width: 1440, height: 900),
                NSRect(x: 0, y: 0, width: 1024, height: 640),              // Compact laptop / scaled resolution
                NSRect(x: -1440, y: 120, width: 1440, height: 900),       // External display left of main
            ]
            let panelSizes = [
                NSSize(width: 960, height: 630),
                NSSize(width: 1120, height: 720),                         // Larger than 1024x640 screen!
            ]
            let pad: CGFloat = 16
            let orbSz = NSSize(width: 320, height: 320)

            for vf in screens {
                let studio = ScreenLayout.editorFrame(in: vf)
                try check(abs(studio.midX - vf.midX) < 0.01 && abs(studio.midY - vf.midY) < 0.01 &&
                    abs(studio.width - vf.width * 0.8) < 0.01 && abs(studio.height - vf.height * 0.8) < 0.01,
                    "center photo studio in the visible display")
                let safe = ScreenLayout.safeBounds(for: vf, edgePadding: pad)
                for point in [NSPoint(x: vf.midX, y: vf.maxY + 8), NSPoint(x: vf.midX, y: vf.minY - 8),
                              NSPoint(x: vf.minX, y: vf.midY), NSPoint(x: vf.maxX, y: vf.midY),
                              NSPoint(x: vf.midX, y: vf.midY)] {
                    let origin = ScreenLayout.clampedOrbOrigin(around: point, orbSize: orbSz, offsetAside: true, visibleFrame: vf)
                    let frame = NSRect(origin: origin, size: orbSz)
                    try check(safe.contains(frame), "drag target must clear menu bar and Dock")
                    try check(abs(hypot(frame.midX - point.x, frame.midY - point.y) - 185) < 0.5, "direct approach to drag target")
                    if point.y == vf.midY {
                        try check(frame.midY == point.y, "prefer horizontal approach away from top and bottom")
                    }
                }
                let cursor = NSPoint(x: vf.midX, y: vf.midY)
                let hotkey = ScreenLayout.clampedOrbOrigin(around: cursor, orbSize: orbSz, offsetAside: false, visibleFrame: vf)
                try check(hotkey == NSPoint(x: vf.midX - 160, y: vf.midY - 160), "hotkey remains centered")
                let corners: [(name: String, point: NSPoint, expectedSide: PanelPlacementSide)] = [
                    ("top-right",    NSPoint(x: vf.maxX - 5, y: vf.maxY - 5),   .leading),
                    ("bottom-right", NSPoint(x: vf.maxX - 5, y: vf.minY + 5),   .leading),
                    ("top-left",     NSPoint(x: vf.minX + 5, y: vf.maxY - 5),   .trailing),
                    ("bottom-left",  NSPoint(x: vf.minX + 5, y: vf.minY + 5),   .trailing),
                ]

                for corner in corners {
                    let orbOrigin = ScreenLayout.clampedOrbOrigin(around: corner.point, orbSize: orbSz, offsetAside: true, visibleFrame: vf, edgePadding: pad)
                    let orbRect = NSRect(origin: orbOrigin, size: orbSz)
                    try check(orbRect.minX >= safe.minX - 0.5 && orbRect.maxX <= safe.maxX + 0.5, "orb horizontal OOB at \(corner.name)")
                    try check(orbRect.minY >= safe.minY - 0.5 && orbRect.maxY <= safe.maxY + 0.5, "orb vertical OOB at \(corner.name)")

                    for desired in panelSizes {
                        let (pf, side) = ScreenLayout.sidePanelFrameAndSide(orbFrame: orbRect, desiredSize: desired, visibleFrame: vf, edgePadding: pad)
                        try check(side == corner.expectedSide, "expected side \(corner.expectedSide) at \(corner.name), got \(side)")
                        try check(pf.minX >= safe.minX - 0.5 && pf.maxX <= safe.maxX + 0.5, "panel horizontal OOB \(pf) in \(safe)")
                        try check(pf.minY >= safe.minY - 0.5 && pf.maxY <= safe.maxY + 0.5, "panel vertical OOB \(pf) in \(safe)")

                        let ret = ScreenLayout.orbReturnFrame(panelFrame: pf, side: side, orbSize: orbSz, visibleFrame: vf, edgePadding: pad)
                        try check(ret.minX >= safe.minX - 0.5 && ret.maxX <= safe.maxX + 0.5, "return orb X OOB")
                        try check(ret.minY >= safe.minY - 0.5 && ret.maxY <= safe.maxY + 0.5, "return orb Y OOB")
                    }

                    let toastSz = NSSize(width: 288, height: 140)
                    let tOrigin = ScreenLayout.clampedToastOrigin(orbFrame: orbRect, toastSize: toastSz, visibleFrame: vf, edgePadding: pad)
                    let tRect = NSRect(origin: tOrigin, size: toastSz)
                    try check(tRect.minX >= safe.minX - 0.5 && tRect.maxX <= safe.maxX + 0.5, "toast horizontal OOB at \(corner.name)")
                    try check(tRect.minY >= safe.minY - 0.5 && tRect.maxY <= safe.maxY + 0.5, "toast vertical OOB at \(corner.name)")

                    let promptRect = ScreenLayout.clampedPromptOrbFrame(
                        currentFrame: orbRect,
                        promptSize: NSSize(width: 452, height: 320),
                        visibleFrame: vf,
                        edgePadding: pad
                    )
                    try check(promptRect.width >= 440, "prompt orb window wide enough for 408pt ModulePromptSheet")
                    try check(promptRect.minX >= safe.minX - 0.5 && promptRect.maxX <= safe.maxX + 0.5, "prompt X OOB at \(corner.name)")
                    try check(promptRect.minY >= safe.minY - 0.5 && promptRect.maxY <= safe.maxY + 0.5, "prompt Y OOB at \(corner.name)")
                }
            }

            // Ensure default theme & timeout-bounded FinderSelectionReader never block >1s
            let tStart = Date()
            _ = FinderSelectionReader.readSelectionSync(timeout: 0.15)
            try check(Date().timeIntervalSince(tStart) < 1.0, "FinderSelectionReader timeout safety exceeded")
            try check(LookSettings.default.themeId == "rose-gold", "default Rose Gold palette active")
        }

        await runTest("ModuleManager async download, nested install, progress transition & SHA mismatch") {
            let modWork = dir.appendingPathComponent("mod-test", isDirectory: true)
            let modelsDir = modWork.appendingPathComponent("models", isDirectory: true)
            let toolsDir = modWork.appendingPathComponent("tools", isDirectory: true)
            let payloadSrc = modWork.appendingPathComponent("payload-src", isDirectory: true)
            try FileManager.default.createDirectory(at: payloadSrc.appendingPathComponent("nested-bin"), withIntermediateDirectories: true)

            // Build nested tar.gz payload for oxipngOptimizer
            let oxiSrc = payloadSrc.appendingPathComponent("nested-bin/oxipng")
            try Data("#!/bin/sh\necho oxipng-mock\n".utf8).write(to: oxiSrc)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: oxiSrc.path)
            let tarOut = modWork.appendingPathComponent("oxipng.tar.gz")
            let tarProc = Process()
            tarProc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            tarProc.arguments = ["-czf", tarOut.path, "-C", payloadSrc.path, "nested-bin"]
            try tarProc.run()
            tarProc.waitUntilExit()
            try check(tarProc.terminationStatus == 0, "tar build fixture failed")

            // Build nested zip payload for ffmpegMedia
            let zipSrcDir = modWork.appendingPathComponent("zip-src", isDirectory: true)
            try FileManager.default.createDirectory(at: zipSrcDir, withIntermediateDirectories: true)
            let ffSrc = zipSrcDir.appendingPathComponent("ffmpeg")
            try Data("#!/bin/sh\necho ffmpeg-mock\n".utf8).write(to: ffSrc)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ffSrc.path)
            let zipOut = modWork.appendingPathComponent("ffmpeg.zip")
            let dittoProc = Process()
            dittoProc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            dittoProc.arguments = ["-c", "-k", "--keepParent", ffSrc.path, zipOut.path]
            try dittoProc.run()
            dittoProc.waitUntilExit()
            try check(dittoProc.terminationStatus == 0, "ditto build fixture failed")

            MockModuleURLProtocol.payloads = [
                ModuleCatalog.spec(.oxipngOptimizer).requiredArtifacts[0].url: try Data(contentsOf: tarOut),
                ModuleCatalog.spec(.ffmpegMedia).requiredArtifacts[0].url: try Data(contentsOf: zipOut),
                ModuleCatalog.spec(.whisperTranscribe).requiredArtifacts[0].url: Data("bad-checksum-bytes".utf8),
            ]

            let cfg = URLSessionConfiguration.ephemeral
            cfg.protocolClasses = [MockModuleURLProtocol.self]
            let mgr = await MainActor.run {
                ModuleManager(modelsDir: modelsDir, toolsDir: toolsDir, sessionConfiguration: cfg)
            }

            // 1. tar.gz download -> MUST finish as .downloaded (NOT stuck at Downloading 100%)
            let okTar = await mgr.download(.oxipngOptimizer)
            try check(okTar, "oxipng download should succeed")
            try await Task.sleep(nanoseconds: 60_000_000) // Verify no late MainActor progress Task overwrites .downloaded!
            let stateAfterTar = await MainActor.run { mgr.states[.oxipngOptimizer] }
            if case .downloaded(let bytes) = stateAfterTar {
                try check(bytes > 0, "installed module byte size > 0")
            } else {
                try check(false, "expected .downloaded after tar install, got \(String(describing: stateAfterTar))")
            }
            let installedOxi = toolsDir.appendingPathComponent("\(ModuleId.oxipngOptimizer.rawValue)/oxipng")
            try check(FileManager.default.isExecutableFile(atPath: installedOxi.path), "oxipng binary installed & executable")

            await MainActor.run { mgr.remove(.oxipngOptimizer) }
            try check(!FileManager.default.fileExists(atPath: installedOxi.path), "remove() deletes local binary cleanly")

            // 2. zip download -> MUST finish as .downloaded
            let okZip = await mgr.download(.ffmpegMedia)
            try check(okZip, "ffmpeg zip download should succeed")
            try await Task.sleep(nanoseconds: 60_000_000)
            let stateAfterZip = await MainActor.run { mgr.states[.ffmpegMedia] }
            if case .downloaded = stateAfterZip {
                // ok
            } else {
                try check(false, "expected .downloaded after zip install, got \(String(describing: stateAfterZip))")
            }

            // 3. SHA-256 mismatch -> MUST transition to .error, never stuck at Downloading 100%
            let okBad = await mgr.download(.whisperTranscribe)
            try check(!okBad, "corrupt SHA-256 download must return false")
            let errState = await MainActor.run { mgr.states[.whisperTranscribe] }
            if case .error(let msg) = errState {
                try check(msg.contains("SHA-256"), "expected SHA-256 mismatch error, got \(msg)")
            } else {
                try check(false, "expected .error on corrupt SHA-256, got \(String(describing: errState))")
            }

            // 4. Upscale Photo 2x/4x resolves upscale-photo.mlmodelc WITHOUT requiring upscaleFastFaces (upscale.mlmodelc)
            let photoModelDir = modelsDir.appendingPathComponent("upscale-photo.mlmodelc", isDirectory: true)
            try FileManager.default.createDirectory(at: photoModelDir, withIntermediateDirectories: true)
            try Data("dummy-coreml".utf8).write(to: photoModelDir.appendingPathComponent("coremldata.bin"))
            let resolved2x = UpscaleColorizeEngine.resolveUpscaleModelURL(target: "up-2x", modelsDir: modelsDir)
            try check(resolved2x?.lastPathComponent == "upscale-photo.mlmodelc", "up-2x should resolve upscale-photo.mlmodelc without Plain pack")
            let resolved4x = UpscaleColorizeEngine.resolveUpscaleModelURL(target: "up-4x", modelsDir: modelsDir)
            try check(resolved4x?.lastPathComponent == "upscale-photo.mlmodelc", "up-4x should resolve upscale-photo.mlmodelc without Plain pack")
            let resolvedPlainFallback = UpscaleColorizeEngine.resolveUpscaleModelURL(target: "up-plain-2x", modelsDir: modelsDir)
            try check(resolvedPlainFallback?.lastPathComponent == "upscale-photo.mlmodelc", "up-plain-2x falls back to upscale-photo.mlmodelc when installed")
        }

        await runTest("Video AI Upscale ring, aspect fitting, streaming H.264 render & cancellation") {
            let vTools = RingLayout.baseRings[.videoTools]!
            try check(vTools.items.contains(where: { $0.id == "video-upscale-nav" && $0.nav == .videoUpscale }), "video-tools exposes Upscale AI nav")
            let vUp = RingLayout.baseRings[.videoUpscale]!
            let expectedTargets: Set<String> = ["vup-turbo-1080p", "vup-turbo-4k", "vup-1080p", "vup-2k", "vup-4k", "vup-clean", "vup-clean-1080p", "vup-fast"]
            try check(expectedTargets.isSubset(of: Set(vUp.items.map(\.id))), "video-upscale ring contains all targets")

            // Back slice aligns with video-upscale-nav on video-tools
            let enterIdx = vTools.items.firstIndex(where: { $0.nav == .videoUpscale })!
            let backIdx = vUp.items.firstIndex(where: { $0.nav == .videoTools })!
            var angleDiff = abs(vTools.angle(at: enterIdx) - vUp.angle(at: backIdx)).truncatingRemainder(dividingBy: 2 * .pi)
            if angleDiff > .pi { angleDiff = 2 * .pi - angleDiff }
            try check(angleDiff < 0.01, "videoUpscale Back slice misaligned with videoTools nav")

            // Aspect-preserving output sizes (even dims, 16:9 snap, portrait, 4:3)
            let p1080 = VideoUpscaleEngine.profile(for: "vup-1080p")!
            let p2k = VideoUpscaleEngine.profile(for: "vup-2k")!
            let p4k = VideoUpscaleEngine.profile(for: "vup-4k")!
            let s1080 = VideoUpscaleEngine.fittedVideoSize(orientedWidth: 854, orientedHeight: 480, profile: p1080)
            let s2k = VideoUpscaleEngine.fittedVideoSize(orientedWidth: 854, orientedHeight: 480, profile: p2k)
            let s4k = VideoUpscaleEngine.fittedVideoSize(orientedWidth: 854, orientedHeight: 480, profile: p4k)
            let sport = VideoUpscaleEngine.fittedVideoSize(orientedWidth: 480, orientedHeight: 854, profile: p1080)
            let s43 = VideoUpscaleEngine.fittedVideoSize(orientedWidth: 640, orientedHeight: 480, profile: p1080)
            try check(s1080 == (1920, 1080), "480p -> 1080p got \(s1080)")
            try check(s2k == (2560, 1440), "480p -> 2K got \(s2k)")
            try check(s4k == (3840, 2160), "480p -> 4K got \(s4k)")
            try check(sport == (1080, 1920), "portrait 480p -> portrait 1080p got \(sport)")
            try check(s43 == (1440, 1080), "4:3 640x480 -> 1440x1080 got \(s43)")

            // Module resolution: empty dir vs upscale-photo installed
            let emptyModels = dir.appendingPathComponent("empty-vmodels", isDirectory: true)
            let fullModels = dir.appendingPathComponent("pro-vmodels", isDirectory: true)
            try FileManager.default.createDirectory(at: emptyModels, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: fullModels.appendingPathComponent("upscale-photo.mlmodelc"), withIntermediateDirectories: true)
            try Data("m".utf8).write(to: fullModels.appendingPathComponent("upscale-photo.mlmodelc/coremldata.bin"))
            try check(VideoUpscaleEngine.requiredModule(for: "vup-clean", modelsDir: emptyModels) == nil, "Clean Grain needs 0 MB extra")
            try check(VideoUpscaleEngine.requiredModule(for: "vup-turbo-1080p", modelsDir: emptyModels) == nil, "Fast 1080 needs 0 MB extra")
            try check(VideoUpscaleEngine.requiredModule(for: "vup-turbo-4k", modelsDir: emptyModels) == nil, "Fast 4K needs 0 MB extra")
            try check(VideoUpscaleEngine.requiredModule(for: "vup-4k", modelsDir: emptyModels) == .upscaleProColorize, "4K prompts for Pro pack when absent")
            try check(VideoUpscaleEngine.requiredModule(for: "vup-4k", modelsDir: fullModels) == nil, "4K ready with Pro pack only")

            // Synthesize real 64x64 6-frame H.264 MP4 (white top half, noisy dark bottom half) -> run Clean Grain & check upright orientation
            let vidSrc = dir.appendingPathComponent("grainy.mp4")
            let writer = try AVAssetWriter(outputURL: vidSrc, fileType: .mp4)
            let wSettings: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64]
            let wInput = AVAssetWriterInput(mediaType: .video, outputSettings: wSettings)
            let wAdaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: wInput,
                sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64]
            )
            writer.add(wInput)
            writer.startWriting()
            writer.startSession(atSourceTime: .zero)
            for f in 0..<6 {
                while !wInput.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
                var pb: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, wAdaptor.pixelBufferPool!, &pb)
                let buf = pb!
                CVPixelBufferLockBaseAddress(buf, [])
                let ptr = CVPixelBufferGetBaseAddress(buf)!.assumingMemoryBound(to: UInt8.self)
                let bpr = CVPixelBufferGetBytesPerRow(buf)
                for y in 0..<64 {
                    for x in 0..<64 {
                        let i = y * bpr + x * 4
                        let luma: UInt8 = y < 32 ? 235 : UInt8((x * 3 + y * 5 + f) % 45)
                        ptr[i] = luma; ptr[i + 1] = luma; ptr[i + 2] = luma; ptr[i + 3] = 255
                    }
                }
                CVPixelBufferUnlockBaseAddress(buf, [])
                wAdaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 30))
            }
            wInput.markAsFinished()
            await writer.finishWriting()
            try check(writer.status == .completed, "synthetic MP4 writer failed")

            let modMgr = await MainActor.run { ModuleManager(modelsDir: emptyModels, toolsDir: dir.appendingPathComponent("empty-vtools")) }
            let cleanOutDir = dir.appendingPathComponent("vout", isDirectory: true)
            try FileManager.default.createDirectory(at: cleanOutDir, withIntermediateDirectories: true)
            final class Counter: @unchecked Sendable {
                let lock = NSLock()
                var count = 0
                func bump() { lock.lock(); count += 1; lock.unlock() }
            }
            let tickCounter = Counter()
            let cleanItem = try VideoUpscaleEngine.run(
                input: vidSrc,
                target: "vup-clean",
                outDir: cleanOutDir,
                ffmpegPath: nil,
                moduleManager: modMgr,
                onProgress: { _, _ in tickCounter.bump() }
            )
            try check(FileManager.default.fileExists(atPath: cleanItem.path), "cleaned MP4 exists")
            try check(tickCounter.count == 6, "expected 6 frame ticks, got \(tickCounter.count)")

            // Decode first frame of cleaned MP4 to verify orientation isn't inverted (top remains brighter than bottom)
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: cleanItem.path)))
            gen.appliesPreferredTrackTransform = true
            let thumbCG = try gen.copyCGImage(at: .zero, actualTime: nil)
            let (_, th, thumbRGBA) = ImageEngine.extractRGBA8(thumbCG)!
            let topLuma = Int(thumbRGBA[(th / 4 * thumbCG.width + thumbCG.width / 2) * 4])
            let botLuma = Int(thumbRGBA[((th * 3 / 4) * thumbCG.width + thumbCG.width / 2) * 4])
            try check(topLuma > botLuma + 80, "video Y-orientation inverted! top=\(topLuma) bottom=\(botLuma)")

            // Fast Metal GPU 1080p upscale (vup-turbo-1080p): scales 64x64 -> 1080x1080 cleanly via zero-CPU-copy Metal path
            let turboItem = try VideoUpscaleEngine.run(
                input: vidSrc,
                target: "vup-turbo-1080p",
                outDir: cleanOutDir,
                ffmpegPath: nil,
                moduleManager: modMgr,
                onProgress: { _, _ in }
            )
            try check(FileManager.default.fileExists(atPath: turboItem.path), "turbo 1080p MP4 exists")
            let turboAsset = AVURLAsset(url: URL(fileURLWithPath: turboItem.path))
            let turboTrack = try await turboAsset.loadTracks(withMediaType: .video).first!
            let turboSize = try await turboTrack.load(.naturalSize)
            try check(Int(turboSize.width) == 1080 && Int(turboSize.height) == 1080, "expected 1080x1080 fast upscale, got \(turboSize)")

            // Pre-cancelled run throws CancellationError and leaves no partial files
            var cancelThrew = false
            do {
                _ = try VideoUpscaleEngine.run(
                    input: vidSrc,
                    target: "vup-clean",
                    outDir: cleanOutDir,
                    ffmpegPath: nil,
                    moduleManager: modMgr,
                    isCancelled: { true },
                    onProgress: { _, _ in }
                )
            } catch is CancellationError {
                cancelThrew = true
            }
            try check(cancelThrew, "pre-cancelled VideoUpscaleEngine should throw CancellationError")
            let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: cleanOutDir.path)) ?? []
            try check(!leftovers.contains(where: { $0.hasPrefix(".sazzle-vup-") }), "temp partial mp4 must be deleted on cancel")
        }

        await runTest("In-app auto-updater semver, HTTPS allowlist, schedule & asset selection") {
            try check(UpdateScheduleLogic.normalizeVersionTag("v1.0.2") == "1.0.2", "normalize v tag")
            try check(UpdateScheduleLogic.isNewerVersion("v1.0.2", than: "1.0.1"), "1.0.2 > 1.0.1")
            try check(!UpdateScheduleLogic.isNewerVersion("v1.0.1", than: "1.0.1"), "equal version not newer")
            try check(!UpdateScheduleLogic.shouldRunScheduledCheck(autoEnabled: false, lastCheck: nil), "disabled check skipped")
            try check(UpdateScheduleLogic.shouldRunScheduledCheck(autoEnabled: true, lastCheck: nil), "first run triggers")
            try check(!UpdateScheduleLogic.shouldRunScheduledCheck(autoEnabled: true, lastCheck: Date()), "recent check skipped")
            try check(UpdateScheduleLogic.isAllowedAssetURL(URL(string: "https://github.com/Hanserq/Sazzle/releases/download/v1.0.2/Sazzle-macOS-arm64.zip")!), "github HTTPS allowed")
            try check(!UpdateScheduleLogic.isAllowedAssetURL(URL(string: "http://evil.com/x.zip")!), "non-HTTPS/non-github rejected")

            let picked = UpdateScheduleLogic.selectPreferredZipAsset(
                from: [
                    (name: "Sazzle-windows-x64-portable.zip", url: URL(string: "https://github.com/Hanserq/Sazzle/releases/download/v1.0.2/win.zip")!),
                    (name: "Sazzle-macos-x64.zip", url: URL(string: "https://github.com/Hanserq/Sazzle/releases/download/v1.0.2/x64.zip")!),
                    (name: "Sazzle-macOS-arm64.zip", url: URL(string: "https://github.com/Hanserq/Sazzle/releases/download/v1.0.2/arm64.zip")!)
                ],
                isArm64: true
            )
            try check(picked?.name == "Sazzle-macOS-arm64.zip", "arm64 zip selected cleanly, got \(picked?.name ?? "nil")")
        }

        print("\nALL \(passed) VERIFICATION SUITES PASSED")
    }
}
