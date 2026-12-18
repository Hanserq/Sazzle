import AppKit
import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

public enum PDFEngine {
    public static let renderDPI: CGFloat = 200.0
    public static let maxSide: CGFloat = 8000.0
    public static let pdfToolTargets: Set<String> = [
        "pdf-split", "pdf-rotate", "pdf-images", "pdf-unlock", "pdf-ocr", "pdf-numbers", "pdf-watermark"
    ]

    public static func isPDF(_ url: URL) -> Bool {
        if url.pathExtension.lowercased() == "pdf" { return true }
        guard let handle = try? FileHandle(forReadingFrom: url),
              let head = try? handle.read(upToCount: 5) else { return false }
        try? handle.close()
        return head.starts(with: Data("%PDF-".utf8))
    }

    public static func openDocument(at url: URL) throws -> PDFDocument {
        let name = url.lastPathComponent
        guard let doc = PDFDocument(url: url) else {
            throw NSError(domain: "PDFEngine", code: 1, userInfo: [NSLocalizedDescriptionKey: "\"\(name)\" could not be opened as a PDF"])
        }
        if doc.isLocked {
            throw NSError(domain: "PDFEngine", code: 2, userInfo: [NSLocalizedDescriptionKey: "\"\(name)\" is password-protected"])
        }
        return doc
    }

    public static func mergeToPDF(inputs: [URL], outDir: URL?, options: ConversionOptions) throws -> ConvertedItem {
        guard let first = inputs.first else {
            throw NSError(domain: "PDFEngine", code: 3, userInfo: [NSLocalizedDescriptionKey: "No files to merge"])
        }
        let outDoc = PDFDocument()
        var pageIndex = 0
        var defaultSize = CGSize(width: 595.28, height: 841.89) // A4 points

        for url in inputs {
            if isPDF(url) {
                let src = try openDocument(at: url)
                for i in 0..<src.pageCount {
                    if let page = src.page(at: i) {
                        defaultSize = page.bounds(for: .mediaBox).size
                        outDoc.insert(page, at: pageIndex)
                        pageIndex += 1
                    }
                }
            } else {
                let cg = ImageEngine.resize(try ImageEngine.decodeCGImage(at: url), rule: options.resize)
                let nsImage = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                if let page = PDFPage(image: nsImage) {
                    outDoc.insert(page, at: pageIndex)
                    pageIndex += 1
                } else {
                    let _ = defaultSize
                }
            }
        }
        let suffix = inputs.count > 1 ? "merged" : "converted"
        let outURL = OutputPath.uniqueFile(for: first, outDir: outDir, suffix: suffix, ext: "pdf")
        guard outDoc.write(to: outURL) else {
            throw NSError(domain: "PDFEngine", code: 4, userInfo: [NSLocalizedDescriptionKey: "Could not save merged PDF"])
        }
        return ConvertedItem(path: outURL.path, pages: pageIndex, bytesBefore: nil, bytesAfter: nil, note: "\(pageIndex) page\(pageIndex == 1 ? "" : "s")")
    }

    public static func pdfToImages(
        input: URL,
        targetExt: String,
        outDir: URL?,
        options: ConversionOptions,
        onPage: (Int, Int) -> Void
    ) throws -> ConvertedItem {
        let doc = try openDocument(at: input)
        let count = doc.pageCount
        guard count > 0 else {
            throw NSError(domain: "PDFEngine", code: 5, userInfo: [NSLocalizedDescriptionKey: "PDF has no pages"])
        }

        if count == 1, let page = doc.page(at: 0) {
            onPage(0, 1)
            let cg = renderPage(page, dpi: renderDPI)
            let resized = ImageEngine.resize(cg, rule: options.resize)
            let (data, ext) = try ImageEngine.encodeData(resized, format: targetExt, quality: options.quality)
            let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "converted", ext: ext)
            try data.write(to: outURL, options: .atomic)
            onPage(1, 1)
            return ConvertedItem(path: outURL.path, pages: 1, bytesBefore: nil, bytesAfter: nil, note: "1 page")
        }

        let folder = OutputPath.uniqueDirectory(for: input, outDir: outDir, suffix: "pages")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let width = max(2, String(count).count)

        for i in 0..<count {
            onPage(i, count)
            guard let page = doc.page(at: i) else { continue }
            let cg = renderPage(page, dpi: renderDPI)
            let resized = ImageEngine.resize(cg, rule: options.resize)
            let (data, ext) = try ImageEngine.encodeData(resized, format: targetExt, quality: options.quality)
            let num = String(format: "%0\(width)d", i + 1)
            let fileURL = folder.appendingPathComponent("page-\(num).\(ext)")
            try data.write(to: fileURL, options: .atomic)
        }
        onPage(count, count)
        return ConvertedItem(path: folder.path, pages: count, bytesBefore: nil, bytesAfter: nil, note: "\(count) pages")
    }

    public static func runTool(
        input: URL,
        tool: String,
        outDir: URL?,
        watermarkText: String? = nil,
        onPage: (Int, Int) -> Void
    ) throws -> ConvertedItem {
        switch tool {
        case "pdf-split":
            return try splitPDF(input: input, outDir: outDir, onPage: onPage)
        case "pdf-rotate":
            return try rotatePDF(input: input, outDir: outDir)
        case "pdf-images":
            return try extractImages(input: input, outDir: outDir, onPage: onPage)
        case "pdf-unlock":
            return try unlockPDF(input: input, outDir: outDir)
        case "pdf-ocr":
            return try makeSearchableOCR(input: input, outDir: outDir, onPage: onPage)
        case "pdf-numbers":
            return try numberPages(input: input, outDir: outDir)
        case "pdf-watermark":
            return try watermarkPDF(input: input, text: watermarkText ?? "CONFIDENTIAL", outDir: outDir)
        default:
            throw NSError(domain: "PDFEngine", code: 6, userInfo: [NSLocalizedDescriptionKey: "Unknown PDF tool: \(tool)"])
        }
    }

    public static func splitPDF(input: URL, outDir: URL?, onPage: (Int, Int) -> Void) throws -> ConvertedItem {
        let doc = try openDocument(at: input)
        let count = doc.pageCount
        let folder = OutputPath.uniqueDirectory(for: input, outDir: outDir, suffix: "pages")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let width = max(2, String(count).count)

        for i in 0..<count {
            onPage(i, count)
            guard let page = doc.page(at: i) else { continue }
            let single = PDFDocument()
            single.insert(page, at: 0)
            let num = String(format: "%0\(width)d", i + 1)
            let fileURL = folder.appendingPathComponent("page-\(num).pdf")
            single.write(to: fileURL)
        }
        onPage(count, count)
        return ConvertedItem(path: folder.path, pages: count, bytesBefore: nil, bytesAfter: nil, note: "\(count) PDFs")
    }

    public static func rotatePDF(input: URL, outDir: URL?) throws -> ConvertedItem {
        let doc = try openDocument(at: input)
        for i in 0..<doc.pageCount {
            if let page = doc.page(at: i) {
                page.rotation = (page.rotation + 90) % 360
            }
        }
        let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "rotated", ext: "pdf")
        guard doc.write(to: outURL) else {
            throw NSError(domain: "PDFEngine", code: 7, userInfo: [NSLocalizedDescriptionKey: "Could not save rotated PDF"])
        }
        return .file(input: input, output: outURL, note: "\(doc.pageCount) pages rotated 90°")
    }

    public static func unlockPDF(input: URL, outDir: URL?) throws -> ConvertedItem {
        let doc = try openDocument(at: input)
        let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "unlocked", ext: "pdf")
        guard let cgDoc = CGPDFDocument(input as CFURL) else {
            throw NSError(domain: "PDFEngine", code: 8, userInfo: [NSLocalizedDescriptionKey: "Could not read PDF"])
        }
        if cgDoc.isEncrypted && !cgDoc.unlockWithPassword("") {
            throw NSError(domain: "PDFEngine", code: 9, userInfo: [NSLocalizedDescriptionKey: "\"\(input.lastPathComponent)\" requires an open password"])
        }
        guard let consumer = CGDataConsumer(url: outURL as CFURL) else {
            throw NSError(domain: "PDFEngine", code: 10, userInfo: [NSLocalizedDescriptionKey: "Could not create unlocked PDF"])
        }
        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw NSError(domain: "PDFEngine", code: 11, userInfo: [NSLocalizedDescriptionKey: "Could not initialize PDF context"])
        }
        for i in 1...cgDoc.numberOfPages {
            guard let page = cgDoc.page(at: i) else { continue }
            var box = page.getBoxRect(.mediaBox)
            ctx.beginPage(mediaBox: &box)
            ctx.drawPDFPage(page)
            ctx.endPage()
        }
        ctx.closePDF()
        return .file(input: input, output: outURL, note: "\(doc.pageCount) pages unlocked")
    }

    public static func extractImages(input: URL, outDir: URL?, onPage: (Int, Int) -> Void) throws -> ConvertedItem {
        guard let cgDoc = CGPDFDocument(input as CFURL) else {
            throw NSError(domain: "PDFEngine", code: 12, userInfo: [NSLocalizedDescriptionKey: "Could not read PDF"])
        }
        if cgDoc.isEncrypted && !cgDoc.unlockWithPassword("") {
            throw NSError(domain: "PDFEngine", code: 13, userInfo: [NSLocalizedDescriptionKey: "PDF is password-protected"])
        }
        let folder = OutputPath.uniqueDirectory(for: input, outDir: outDir, suffix: "images")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        var seenHashes = Set<Int>()
        var extractedCount = 0

        func scanResources(_ res: CGPDFDictionaryRef) {
            var xobj: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(res, "XObject", &xobj), let xobjDict = xobj else { return }
            CGPDFDictionaryApplyBlock(xobjDict, { _, obj, _ in
                var stream: CGPDFStreamRef?
                guard CGPDFObjectGetValue(obj, .stream, &stream), let s = stream,
                      let dict = CGPDFStreamGetDictionary(s) else { return true }
                var subtypePtr: UnsafePointer<Int8>?
                if CGPDFDictionaryGetName(dict, "Subtype", &subtypePtr),
                   let subtypePtr, String(cString: subtypePtr) == "Image" {
                    var fmt = CGPDFDataFormat.raw
                    if let data = CGPDFStreamCopyData(s, &fmt) as Data? {
                        let hash = data.hashValue
                        if seenHashes.insert(hash).inserted {
                            if fmt == .jpegEncoded {
                                extractedCount += 1
                                let out = folder.appendingPathComponent(String(format: "image-%02d.jpg", extractedCount))
                                try? data.write(to: out)
                            } else if let cg = decodeRawPDFImageStream(dict: dict, data: data) {
                                extractedCount += 1
                                let out = folder.appendingPathComponent(String(format: "image-%02d.png", extractedCount))
                                if let png = try? ImageEngine.encodeData(cg, format: "png", quality: 100).data {
                                    try? png.write(to: out)
                                }
                            }
                        }
                    }
                } else if CGPDFDictionaryGetName(dict, "Subtype", &subtypePtr),
                          let subtypePtr, String(cString: subtypePtr) == "Form" {
                    var nested: CGPDFDictionaryRef?
                    if CGPDFDictionaryGetDictionary(dict, "Resources", &nested), let n = nested {
                        scanResources(n)
                    }
                }
                return true
            }, nil)
        }

        let total = cgDoc.numberOfPages
        for i in 1...max(1, total) {
            onPage(i - 1, total)
            if let page = cgDoc.page(at: i), let pageDict = page.dictionary {
                var res: CGPDFDictionaryRef?
                if CGPDFDictionaryGetDictionary(pageDict, "Resources", &res), let r = res {
                    scanResources(r)
                }
            }
        }
        onPage(total, total)

        if extractedCount == 0 {
            try? FileManager.default.removeItem(at: folder)
            throw NSError(domain: "PDFEngine", code: 14, userInfo: [NSLocalizedDescriptionKey: "No embedded images found in \"\(input.lastPathComponent)\""])
        }
        return ConvertedItem(path: folder.path, pages: extractedCount, bytesBefore: nil, bytesAfter: nil, note: "\(extractedCount) image\(extractedCount == 1 ? "" : "s")")
    }

    private static func decodeRawPDFImageStream(dict: CGPDFDictionaryRef, data: Data) -> CGImage? {
        var width: CGPDFInteger = 0
        var height: CGPDFInteger = 0
        var bpc: CGPDFInteger = 8
        guard CGPDFDictionaryGetInteger(dict, "Width", &width),
              CGPDFDictionaryGetInteger(dict, "Height", &height),
              width > 0, height > 0 else { return nil }
        _ = CGPDFDictionaryGetInteger(dict, "BitsPerComponent", &bpc)
        let expectedRGB = width * height * 3
        let expectedGray = width * height
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        if data.count >= expectedRGB {
            return CGImage(width: width, height: height, bitsPerComponent: bpc, bitsPerPixel: bpc * 3, bytesPerRow: width * 3, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        } else if data.count >= expectedGray {
            return CGImage(width: width, height: height, bitsPerComponent: bpc, bitsPerPixel: bpc, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
        return nil
    }

    // MARK: - Searchable OCR PDF (macOS Vision + Invisible PDF Text Layer)

    public static func makeSearchableOCR(
        input: URL,
        outDir: URL?,
        onPage: (Int, Int) -> Void
    ) throws -> ConvertedItem {
        let isInputPDF = isPDF(input)
        let pagesToProcess: [(pageSize: CGSize, cgImage: CGImage?, pdfPage: PDFPage?, needsOCR: Bool)]

        if isInputPDF {
            let doc = try openDocument(at: input)
            var list: [(CGSize, CGImage?, PDFPage?, Bool)] = []
            for i in 0..<doc.pageCount {
                guard let page = doc.page(at: i) else { continue }
                let existingChars = (page.string ?? "").filter { !$0.isWhitespace }.count
                let size = page.bounds(for: .mediaBox).size
                if existingChars >= 16 {
                    list.append((size, nil, page, false))
                } else {
                    let scan = renderPage(page, dpi: 250)
                    list.append((size, scan, page, true))
                }
            }
            pagesToProcess = list
        } else {
            let img = try ImageEngine.decodeCGImage(at: input)
            let width: CGFloat = 595.3
            let height = width * CGFloat(img.height) / CGFloat(max(img.width, 1))
            pagesToProcess = [(CGSize(width: width, height: height), img, nil, true)]
        }

        let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "searchable", ext: "pdf")
        guard let consumer = CGDataConsumer(url: outURL as CFURL) else {
            throw NSError(domain: "PDFEngine", code: 15, userInfo: [NSLocalizedDescriptionKey: "Could not create searchable PDF"])
        }
        var dummyBox = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &dummyBox, nil) else {
            throw NSError(domain: "PDFEngine", code: 16, userInfo: [NSLocalizedDescriptionKey: "Could not start PDF writer"])
        }

        var totalWords = 0
        let total = pagesToProcess.count
        for (idx, item) in pagesToProcess.enumerated() {
            onPage(idx, total)
            var box = CGRect(origin: .zero, size: item.pageSize)
            ctx.beginPage(mediaBox: &box)
            if let page = item.pdfPage {
                page.draw(with: .mediaBox, to: ctx)
            } else if let img = item.cgImage {
                ctx.draw(img, in: box)
            }

            if item.needsOCR, let img = item.cgImage {
                let observations = try recognizeLines(in: img)
                ctx.saveGState()
                ctx.setTextDrawingMode(.invisible)
                for obs in observations {
                    guard let candidate = obs.topCandidates(1).first else { continue }
                    let text = candidate.string
                    totalWords += text.split(separator: " ").count
                    let b = obs.boundingBox // normalized bottom-left 0..1
                    let rect = CGRect(
                        x: b.origin.x * box.width,
                        y: b.origin.y * box.height,
                        width: max(1, b.width * box.width),
                        height: max(6, b.height * box.height)
                    )
                    drawInvisibleOCRString(text, in: rect, context: ctx)
                }
                ctx.restoreGState()
            }
            ctx.endPage()
        }
        ctx.closePDF()
        onPage(total, total)

        return .file(input: input, output: outURL, note: totalWords > 0 ? "\(totalWords) words recognized" : "Searchable PDF saved")
    }

    static func drawInvisibleOCRString(_ text: String, in rect: CGRect, context: CGContext) {
        let font = CTFontCreateWithName("Helvetica" as CFString, rect.height * 0.88, nil)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attrStr)
        let lineWidth = CTLineGetTypographicBounds(line, nil, nil, nil)
        let xScale = lineWidth > 1 ? rect.width / lineWidth : 1.0
        context.saveGState()
        context.textMatrix = CGAffineTransform(translationX: rect.minX, y: rect.minY + rect.height * 0.12)
            .scaledBy(x: xScale, y: 1.0)
        CTLineDraw(line, context)
        context.restoreGState()
    }

    public static func recognizeLines(in cgImage: CGImage) throws -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])
        return request.results ?? []
    }

    // MARK: - Page Numbers & Watermark

    public static func numberPages(input: URL, outDir: URL?) throws -> ConvertedItem {
        let doc = try openDocument(at: input)
        let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "numbered", ext: "pdf")
        try stampPages(doc: doc, outURL: outURL) { ctx, pageIndex, bounds in
            let label = "\(pageIndex + 1)" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10),
                .foregroundColor: NSColor(white: 0.35, alpha: 1.0),
            ]
            let size = label.size(withAttributes: attrs)
            let x = bounds.midX - size.width / 2
            let y = bounds.minY + 18
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            label.draw(at: NSPoint(x: x, y: y), withAttributes: attrs)
            NSGraphicsContext.restoreGraphicsState()
        }
        return .file(input: input, output: outURL, note: "\(doc.pageCount) pages numbered")
    }

    public static func watermarkPDF(input: URL, text: String, outDir: URL?) throws -> ConvertedItem {
        let cleaned = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !cleaned.isEmpty else {
            throw NSError(domain: "PDFEngine", code: 17, userInfo: [NSLocalizedDescriptionKey: "Watermark text cannot be empty"])
        }
        let clipped = String(cleaned.prefix(40))
        let doc = try openDocument(at: input)
        let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "watermarked", ext: "pdf")
        try stampPages(doc: doc, outURL: outURL) { ctx, _, bounds in
            let diag = hypot(bounds.width, bounds.height)
            let fontSize = max(24, min(96, diag * 0.65 / CGFloat(max(clipped.count, 4))))
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.boldSystemFont(ofSize: fontSize),
                .foregroundColor: NSColor(white: 0.45, alpha: 0.18),
            ]
            let str = clipped as NSString
            let sz = str.size(withAttributes: attrs)
            ctx.saveGState()
            ctx.translateBy(x: bounds.midX, y: bounds.midY)
            ctx.rotate(by: atan2(bounds.height, bounds.width))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            str.draw(at: NSPoint(x: -sz.width / 2, y: -sz.height / 2), withAttributes: attrs)
            NSGraphicsContext.restoreGraphicsState()
            ctx.restoreGState()
        }
        return .file(input: input, output: outURL, note: "Watermark applied")
    }

    private static func stampPages(
        doc: PDFDocument,
        outURL: URL,
        drawOverlay: (CGContext, Int, CGRect) -> Void
    ) throws {
        guard let consumer = CGDataConsumer(url: outURL as CFURL) else {
            throw NSError(domain: "PDFEngine", code: 18, userInfo: [NSLocalizedDescriptionKey: "Could not write PDF"])
        }
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw NSError(domain: "PDFEngine", code: 19, userInfo: [NSLocalizedDescriptionKey: "Could not create PDF context"])
        }
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            var pageBox = page.bounds(for: .mediaBox)
            ctx.beginPage(mediaBox: &pageBox)
            page.draw(with: .mediaBox, to: ctx)
            drawOverlay(ctx, i, pageBox)
            ctx.endPage()
        }
        ctx.closePDF()
    }

    // MARK: - Pages Arrange Card

    public static func loadArrangeItems(input: URL) throws -> [PDFPageItem] {
        let doc = try openDocument(at: input)
        let count = doc.pageCount
        guard count <= 500 else {
            throw NSError(domain: "PDFEngine", code: 20, userInfo: [NSLocalizedDescriptionKey: "Pages arranges up to 500 pages"])
        }
        var items: [PDFPageItem] = []
        for i in 0..<count {
            guard let page = doc.page(at: i) else { continue }
            let thumb = page.thumbnail(of: NSSize(width: 240, height: 240), for: .mediaBox)
            if let tiff = thumb.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                items.append(PDFPageItem(originalIndex: i, rotationDegrees: 0, included: true, thumbnailPNG: png))
            }
        }
        return items
    }

    public static func saveArrangedPages(input: URL, items: [PDFPageItem], outDir: URL?) throws -> URL {
        let doc = try openDocument(at: input)
        let kept = items.filter(\.included)
        guard !kept.isEmpty else {
            throw NSError(domain: "PDFEngine", code: 21, userInfo: [NSLocalizedDescriptionKey: "Keep at least one page"])
        }
        let outDoc = PDFDocument()
        for (idx, item) in kept.enumerated() {
            guard let page = doc.page(at: item.originalIndex)?.copy() as? PDFPage else { continue }
            page.rotation = (page.rotation + item.rotationDegrees) % 360
            outDoc.insert(page, at: idx)
        }
        let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "pages", ext: "pdf")
        guard outDoc.write(to: outURL) else {
            throw NSError(domain: "PDFEngine", code: 22, userInfo: [NSLocalizedDescriptionKey: "Could not save arranged PDF"])
        }
        return outURL
    }

    // MARK: - PDF Compression

    public static func compressPDFBytes(data: Data, dpi: CGFloat, quality: Int) throws -> Data {
        guard let doc = PDFDocument(data: data), !doc.isLocked else {
            throw NSError(domain: "PDFEngine", code: 23, userInfo: [NSLocalizedDescriptionKey: "Cannot compress locked or invalid PDF"])
        }
        // Tier 1: Vector-preserving image optimization + lossless stream repacking
        var vectorCandidate: Data?
        let writeOpts: [PDFDocumentWriteOption: Any] = [
            .saveImagesAsJPEGOption: true,
            .optimizeImagesForScreenOption: dpi <= 150
        ]
        if let rawOpt = doc.dataRepresentation(options: writeOpts) {
            let repacked = PDFCompact.repack(rawOpt)
            vectorCandidate = (repacked != nil && repacked!.count < rawOpt.count) ? repacked : rawOpt
        } else if let plain = doc.dataRepresentation() {
            vectorCandidate = PDFCompact.repack(plain) ?? plain
        }
        if dpi >= 180, let vec = vectorCandidate, vec.count < Int(Double(data.count) * 0.92),
           let check = PDFDocument(data: vec), check.pageCount == doc.pageCount {
            return vec
        }

        // Tier 2: Re-render dense/scanned pages at target DPI + JPEG quality, preserving selectable text layer
        let out = NSMutableData()
        guard let consumer = CGDataConsumer(data: out) else {
            throw NSError(domain: "PDFEngine", code: 24, userInfo: [NSLocalizedDescriptionKey: "PDF compression consumer failed"])
        }
        var dummy = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &dummy, nil) else {
            throw NSError(domain: "PDFEngine", code: 25, userInfo: [NSLocalizedDescriptionKey: "PDF compression context failed"])
        }
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            var box = page.bounds(for: .mediaBox)
            let cg = renderPage(page, dpi: dpi)
            let jpeg = try ImageEngine.encodeData(cg, format: "jpg", quality: quality).data
            ctx.beginPage(mediaBox: &box)
            if let src = CGImageSourceCreateWithData(jpeg as CFData, nil),
               let jpgCG = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                ctx.draw(jpgCG, in: box)
            }
            if page.numberOfCharacters > 0, let fullStr = page.string as NSString? {
                ctx.saveGState()
                ctx.setTextDrawingMode(.invisible)
                var lineStart = 0
                for end in 0...fullStr.length where end == fullStr.length || fullStr.character(at: end) == 10 {
                    if end > lineStart {
                        let rng = NSRange(location: lineStart, length: end - lineStart)
                        let lineText = fullStr.substring(with: rng).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !lineText.isEmpty, let sel = page.selection(for: rng) {
                            let lineBox = sel.bounds(for: page)
                            if lineBox.width > 1 && lineBox.height > 1 {
                                drawInvisibleOCRString(lineText, in: lineBox, context: ctx)
                            }
                        }
                    }
                    lineStart = end + 1
                }
                ctx.restoreGState()
            }
            ctx.endPage()
        }
        ctx.closePDF()
        let rasterRaw = out as Data
        let rasterRepacked = PDFCompact.repack(rasterRaw)
        let rasterCandidate = (rasterRepacked != nil && rasterRepacked!.count < rasterRaw.count) ? rasterRepacked! : rasterRaw

        if let vec = vectorCandidate, let check = PDFDocument(data: vec), check.pageCount == doc.pageCount {
            if vec.count <= rasterCandidate.count { return vec }
        }
        return rasterCandidate
    }

    public static func renderPage(_ page: PDFPage, dpi: CGFloat) -> CGImage {
        let bounds = page.bounds(for: .mediaBox)
        let scale = min(dpi / 72.0, maxSide / max(bounds.width, bounds.height, 1))
        let w = max(1, Int((bounds.width * scale).rounded()))
        let h = max(1, Int((bounds.height * scale).rounded()))
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: srgb, bitmapInfo: info)!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -bounds.minX, y: -bounds.minY)
        page.draw(with: .mediaBox, to: ctx)
        return ctx.makeImage()!
    }
}
