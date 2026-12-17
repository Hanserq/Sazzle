import AppKit
import CoreGraphics
import Foundation
import PDFKit
import Vision

public enum OfficeDataEngine {
    public enum DocBlock: Equatable {
        case heading(Int, String)
        case paragraph(String)
        case listItem(String)
        case codeBlock(String)
        case table([[String]])
        case pageBreak
    }

    public struct TableSheet: Equatable {
        public var name: String
        public var rows: [[String]]
    }

    public static let tabularTargets: Set<String> = [
        "xlsx", "csv", "tsv", "json", "jsonl", "yaml", "toml", "xml", "sql", "md-table"
    ]

    public static let docTargets: Set<String> = [
        "docx", "docx-ocr", "pptx", "md", "txt", "html", "rtf", "epub", "odt"
    ]

    public static let extraInputExtensions: Set<String> = [
        "docx", "doc", "dot", "xlsx", "xlsm", "xls", "ods", "pptx", "ppt", "ppsx", "odp",
        "md", "markdown", "txt", "html", "htm", "xhtml", "xht", "rtf", "epub", "odt", "fb2",
        "csv", "tsv", "tab", "json", "jsonl", "ndjson", "yaml", "yml", "xml", "toml", "ini", "properties"
    ]

    public static func isExtraInput(_ url: URL) -> Bool {
        extraInputExtensions.contains(url.pathExtension.lowercased())
    }

    public static func isTabularInput(_ url: URL) -> Bool {
        ["xlsx", "xlsm", "xls", "ods", "csv", "tsv", "tab", "json", "jsonl", "ndjson", "yaml", "yml", "xml", "toml", "ini", "properties"]
            .contains(url.pathExtension.lowercased())
    }

    public static func convert(
        input: URL,
        target: String,
        outDir: URL?,
        options: ConversionOptions,
        typstPath: String?,
        onPage: (Int, Int) -> Void
    ) throws -> ConvertedItem {
        // 1. WORD OCR (image or PDF -> editable DOCX)
        if target == "docx-ocr" {
            return try ocrToDocx(input: input, outDir: outDir, onPage: onPage)
        }

        // 2. Tabular targets
        if tabularTargets.contains(target) {
            let sheets: [TableSheet]
            if PDFEngine.isPDF(input) {
                sheets = try extractTablesFromPDF(input: input, onPage: onPage)
            } else {
                sheets = try readTables(input: input)
            }
            let outExt = target == "md-table" ? "md" : target
            let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "converted", ext: outExt)
            let data = try writeTables(sheets: sheets, target: target, tableName: input.deletingPathExtension().lastPathComponent)
            try data.write(to: outURL, options: .atomic)
            return .file(input: input, output: outURL)
        }

        // 3. Document / Slides / PDF targets
        if target == "pdf" {
            return try convertToPDF(input: input, outDir: outDir, options: options, typstPath: typstPath, onPage: onPage)
        }

        if target == "pptx" {
            return try convertToPPTX(inputs: [input], outDir: outDir, options: options, onPage: onPage)
        }

        // PPTX -> DOCX (handout) or other doc formats
        let blocks = try readDocumentBlocks(input: input, onPage: onPage)
        let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "converted", ext: target)
        let data = try writeDocumentBlocks(blocks: blocks, target: target, title: input.deletingPathExtension().lastPathComponent)
        try data.write(to: outURL, options: .atomic)
        return .file(input: input, output: outURL)
    }

    public static func mergeToPPTX(inputs: [URL], outDir: URL?, options: ConversionOptions, onPage: (Int, Int) -> Void) throws -> ConvertedItem {
        try convertToPPTX(inputs: inputs, outDir: outDir, options: options, onPage: onPage)
    }

    // MARK: - Readable Text Extraction (for AI Summary)

    public static func extractReadableText(from url: URL) -> (text: String, kind: String, pages: Int?) {
        let ext = url.pathExtension.lowercased()
        if PDFEngine.isPDF(url), let doc = try? PDFEngine.openDocument(at: url) {
            var chunks: [String] = []
            for i in 0..<doc.pageCount {
                if let page = doc.page(at: i) {
                    var s = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if s.isEmpty {
                        let cg = PDFEngine.renderPage(page, dpi: 180)
                        if let obs = try? PDFEngine.recognizeLines(in: cg) {
                            s = obs.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
                        }
                    }
                    if !s.isEmpty { chunks.append(s) }
                }
            }
            return (chunks.joined(separator: "\n\n"), "PDF", doc.pageCount)
        }

        if ImageEngine.isImageFile(url), let cg = try? ImageEngine.decodeCGImage(at: url),
           let obs = try? PDFEngine.recognizeLines(in: cg) {
            let txt = obs.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            return (txt, "Scanned Image", 1)
        }

        if let blocks = try? readDocumentBlocks(input: url, onPage: { _, _ in }) {
            let md = writeMarkdown(blocks: blocks)
            return (md, ext.uppercased(), nil)
        }

        if let raw = try? Data(contentsOf: url) {
            return (TranscribeSubtitleEngine.decodeText(raw), ext.uppercased(), nil)
        }
        return ("", ext.uppercased(), nil)
    }

    // MARK: - OCR to DOCX

    private static func ocrToDocx(input: URL, outDir: URL?, onPage: (Int, Int) -> Void) throws -> ConvertedItem {
        var blocks: [DocBlock] = []
        if PDFEngine.isPDF(input) {
            let doc = try PDFEngine.openDocument(at: input)
            for i in 0..<doc.pageCount {
                onPage(i, doc.pageCount)
                guard let page = doc.page(at: i) else { continue }
                if i > 0 { blocks.append(.pageBreak) }
                let cg = PDFEngine.renderPage(page, dpi: 220)
                let obs = try PDFEngine.recognizeLines(in: cg)
                for o in obs {
                    if let s = o.topCandidates(1).first?.string { blocks.append(.paragraph(s)) }
                }
            }
            onPage(doc.pageCount, doc.pageCount)
        } else {
            onPage(0, 1)
            let cg = try ImageEngine.decodeCGImage(at: input)
            let obs = try PDFEngine.recognizeLines(in: cg)
            for o in obs {
                if let s = o.topCandidates(1).first?.string { blocks.append(.paragraph(s)) }
            }
            onPage(1, 1)
        }
        if blocks.isEmpty { blocks.append(.paragraph("(No text recognized)")) }
        let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "ocr", ext: "docx")
        let data = try buildDocx(blocks: blocks)
        try data.write(to: outURL, options: .atomic)
        return .file(input: input, output: outURL, note: "OCR → Word")
    }

    // MARK: - Office / Document Readers

    public static func readDocumentBlocks(input: URL, onPage: (Int, Int) -> Void) throws -> [DocBlock] {
        let ext = input.pathExtension.lowercased()
        let data = try Data(contentsOf: input)

        if PDFEngine.isPDF(input) {
            let doc = try PDFEngine.openDocument(at: input)
            var blocks: [DocBlock] = []
            for i in 0..<doc.pageCount {
                onPage(i, doc.pageCount)
                guard let page = doc.page(at: i) else { continue }
                if i > 0 { blocks.append(.pageBreak) }
                let pageText = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if pageText.isEmpty {
                    let cg = PDFEngine.renderPage(page, dpi: 180)
                    let obs = (try? PDFEngine.recognizeLines(in: cg)) ?? []
                    for o in obs {
                        if let s = o.topCandidates(1).first?.string { blocks.append(.paragraph(s)) }
                    }
                } else {
                    for line in pageText.components(separatedBy: "\n\n") {
                        let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !t.isEmpty { blocks.append(.paragraph(t)) }
                    }
                }
            }
            onPage(doc.pageCount, doc.pageCount)
            return blocks
        }

        switch ext {
        case "docx", "docm":
            return try parseDocx(data: data)
        case "pptx", "ppsx", "pptm":
            return try parsePPTX(data: data)
        case "odt":
            return try parseODT(data: data)
        case "epub":
            return try parseEPUB(data: data)
        case "fb2":
            return parseFB2(text: TranscribeSubtitleEngine.decodeText(data))
        case "rtf":
            if let attr = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) {
                return attr.string.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map { .paragraph($0) }
            }
            return [.paragraph(TranscribeSubtitleEngine.decodeText(data))]
        case "html", "htm", "xhtml", "xht":
            return parseHTMLBlocks(TranscribeSubtitleEngine.decodeText(data))
        case "md", "markdown":
            return parseMarkdownBlocks(TranscribeSubtitleEngine.decodeText(data))
        case "txt", "typ", "tex":
            return TranscribeSubtitleEngine.decodeText(data).components(separatedBy: "\n\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .map { .paragraph($0) }
        default:
            if isTabularInput(input), let sheets = try? readTables(input: input) {
                return sheets.flatMap { sheet -> [DocBlock] in
                    sheet.rows.isEmpty ? [] : [.heading(2, sheet.name), .table(sheet.rows)]
                }
            }
            return [.paragraph(TranscribeSubtitleEngine.decodeText(data))]
        }
    }

    // MARK: - Office -> PDF

    private static func convertToPDF(
        input: URL,
        outDir: URL?,
        options: ConversionOptions,
        typstPath: String?,
        onPage: (Int, Int) -> Void
    ) throws -> ConvertedItem {
        // Check LibreOffice first if installed
        if let soffice = findLibreOffice() {
            if let item = try? runLibreOfficeToPDF(soffice: soffice, input: input, outDir: outDir) {
                return item
            }
        }

        let blocks = try readDocumentBlocks(input: input, onPage: onPage)
        let title = input.deletingPathExtension().lastPathComponent
        let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "converted", ext: "pdf")

        // Use Typst if user downloaded or installed Typst
        if let typstPath {
            let typSource = renderTypstDocument(title: title, blocks: blocks)
            let tmpTyp = FileManager.default.temporaryDirectory.appendingPathComponent("sazzle-\(UUID().uuidString).typ")
            defer { try? FileManager.default.removeItem(at: tmpTyp) }
            try typSource.write(to: tmpTyp, atomically: true, encoding: .utf8)
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: typstPath)
            proc.arguments = ["compile", tmpTyp.path, outURL.path]
            proc.standardOutput = Pipe()
            proc.standardError = Pipe()
            try proc.run()
            proc.waitUntilExit()
            if proc.terminationStatus == 0 && FileManager.default.fileExists(atPath: outURL.path) {
                return .file(input: input, output: outURL, note: "Typeset via Typst")
            }
        }

        // Built-in pure CoreText / NSAttributedString multi-page PDF writer (0 MB)
        let html = writeHTML(blocks: blocks, title: title)
        try renderHTMLToPDF(html: html, to: outURL)
        return .file(input: input, output: outURL)
    }

    private static func renderHTMLToPDF(html: String, to outURL: URL) throws {
        let data = Data(html.utf8)
        guard let attr = try? NSAttributedString(
            data: data,
            options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue],
            documentAttributes: nil
        ) else {
            throw NSError(domain: "OfficeDataEngine", code: 20, userInfo: [NSLocalizedDescriptionKey: "Failed to layout document for PDF"])
        }

        let pageSize = CGSize(width: 595.28, height: 841.89) // A4
        let margin: CGFloat = 48
        let printable = CGRect(x: margin, y: margin, width: pageSize.width - margin * 2, height: pageSize.height - margin * 2)

        guard let consumer = CGDataConsumer(url: outURL as CFURL) else {
            throw NSError(domain: "OfficeDataEngine", code: 21, userInfo: [NSLocalizedDescriptionKey: "Cannot open PDF output"])
        }
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw NSError(domain: "OfficeDataEngine", code: 22, userInfo: [NSLocalizedDescriptionKey: "Cannot create PDF context"])
        }

        let framesetter = CTFramesetterCreateWithAttributedString(attr)
        var currentRange = CFRange(location: 0, length: 0)
        repeat {
            ctx.beginPage(mediaBox: &mediaBox)
            let path = CGPath(rect: printable, transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, currentRange, path, nil)
            CTFrameDraw(frame, ctx)
            let visible = CTFrameGetVisibleStringRange(frame)
            currentRange.location += max(1, visible.length)
            ctx.endPage()
        } while currentRange.location < attr.length

        ctx.closePDF()
    }

    private static func renderTypstDocument(title: String, blocks: [DocBlock]) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\")
             .replacingOccurrences(of: "#", with: "\\#")
             .replacingOccurrences(of: "$", with: "\\$")
             .replacingOccurrences(of: "*", with: "\\*")
             .replacingOccurrences(of: "_", with: "\\_")
             .replacingOccurrences(of: "<", with: "\\<")
             .replacingOccurrences(of: ">", with: "\\>")
             .replacingOccurrences(of: "@", with: "\\@")
        }
        var out = """
        #set page(paper: "a4", margin: 2cm)
        #set text(size: 10.5pt)
        """
        for block in blocks {
            switch block {
            case .heading(let lvl, let text):
                out += "\n\(String(repeating: "=", count: max(1, min(4, lvl)))) \(esc(text))\n"
            case .paragraph(let text):
                out += "\n\(esc(text))\n"
            case .listItem(let text):
                out += "- \(esc(text))\n"
            case .codeBlock(let code):
                out += "\n```\n\(code)\n```\n"
            case .pageBreak:
                out += "\n#pagebreak()\n"
            case .table(let rows):
                guard let cols = rows.first?.count, cols > 0 else { continue }
                out += "\n#table(columns: \(cols),\n"
                for row in rows {
                    for cell in row.prefix(cols) {
                        out += "  [\(esc(cell))],\n"
                    }
                }
                out += ")\n"
            }
        }
        let _ = title
        return out
    }

    // MARK: - OOXML Writers (.docx, .xlsx, .pptx)

    public static func buildDocx(blocks: [DocBlock]) throws -> Data {
        func xmlEsc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
             .replacingOccurrences(of: "<", with: "&lt;")
             .replacingOccurrences(of: ">", with: "&gt;")
             .replacingOccurrences(of: "\"", with: "&quot;")
        }

        var bodyXML = ""
        for block in blocks {
            switch block {
            case .heading(let lvl, let text):
                let sz = max(22, 36 - lvl * 4)
                bodyXML += "<w:p><w:r><w:rPr><w:b/><w:sz w:val=\"\(sz)\"/></w:rPr><w:t xml:space=\"preserve\">\(xmlEsc(text))</w:t></w:r></w:p>"
            case .paragraph(let text):
                bodyXML += "<w:p><w:r><w:t xml:space=\"preserve\">\(xmlEsc(text))</w:t></w:r></w:p>"
            case .listItem(let text):
                bodyXML += "<w:p><w:r><w:t xml:space=\"preserve\">• \(xmlEsc(text))</w:t></w:r></w:p>"
            case .codeBlock(let code):
                for line in code.split(separator: "\n", omittingEmptySubsequences: false) {
                    bodyXML += "<w:p><w:r><w:rPr><w:rFonts w:ascii=\"Courier New\"/><w:sz w:val=\"19\"/></w:rPr><w:t xml:space=\"preserve\">\(xmlEsc(String(line)))</w:t></w:r></w:p>"
                }
            case .pageBreak:
                bodyXML += "<w:p><w:r><w:br w:type=\"page\"/></w:r></w:p>"
            case .table(let rows):
                bodyXML += "<w:tbl><w:tblPr><w:tblBorders><w:top w:val=\"single\" w:sz=\"4\" w:color=\"CCCCCC\"/><w:bottom w:val=\"single\" w:sz=\"4\" w:color=\"CCCCCC\"/><w:insideH w:val=\"single\" w:sz=\"4\" w:color=\"EEEEEE\"/></w:tblBorders></w:tblPr>"
                for row in rows {
                    bodyXML += "<w:tr>"
                    for cell in row {
                        bodyXML += "<w:tc><w:p><w:r><w:t xml:space=\"preserve\">\(xmlEsc(cell))</w:t></w:r></w:p></w:tc>"
                    }
                    bodyXML += "</w:tr>"
                }
                bodyXML += "</w:tbl>"
            }
        }

        let documentXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
          <w:body>\(bodyXML)<w:sectPr/></w:body>
        </w:document>
        """
        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
        </Types>
        """
        let rels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
        </Relationships>
        """

        return try PureZipWriter.buildZipData(entries: [
            PureZipWriter.InMemoryEntry(path: "[Content_Types].xml", data: Data(contentTypes.utf8)),
            PureZipWriter.InMemoryEntry(path: "_rels/.rels", data: Data(rels.utf8)),
            PureZipWriter.InMemoryEntry(path: "word/document.xml", data: Data(documentXML.utf8)),
        ], password: nil)
    }

    public static func buildXlsx(sheets: [TableSheet]) throws -> Data {
        func xmlEsc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
             .replacingOccurrences(of: "<", with: "&lt;")
             .replacingOccurrences(of: ">", with: "&gt;")
             .replacingOccurrences(of: "\"", with: "&quot;")
        }
        func colName(_ index: Int) -> String {
            var n = index + 1
            var str = ""
            while n > 0 {
                let rem = (n - 1) % 26
                str = String(UnicodeScalar(65 + rem)!) + str
                n = (n - 1) / 26
            }
            return str
        }

        let safeSheets = sheets.isEmpty ? [TableSheet(name: "Sheet1", rows: [])] : sheets
        var entries: [PureZipWriter.InMemoryEntry] = []
        var sheetOverrides = ""
        var workbookSheets = ""
        var workbookRels = ""

        for (i, sheet) in safeSheets.enumerated() {
            let id = i + 1
            let name = String(sheet.name.prefix(31))
            sheetOverrides += "<Override PartName=\"/xl/worksheets/sheet\(id).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
            workbookSheets += "<sheet name=\"\(xmlEsc(name))\" sheetId=\"\(id)\" r:id=\"rId\(id)\"/>"
            workbookRels += "<Relationship Id=\"rId\(id)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\(id).xml\"/>"

            var rowsXML = ""
            for (rIdx, row) in sheet.rows.enumerated() {
                rowsXML += "<row r=\"\(rIdx + 1)\">"
                for (cIdx, val) in row.enumerated() {
                    let ref = "\(colName(cIdx))\(rIdx + 1)"
                    if let num = Double(val), !val.hasPrefix("0") || val == "0" || val.hasPrefix("0.") {
                        rowsXML += "<c r=\"\(ref)\"><v>\(num)</v></c>"
                    } else {
                        rowsXML += "<c r=\"\(ref)\" t=\"inlineStr\"><is><t>\(xmlEsc(val))</t></is></c>"
                    }
                }
                rowsXML += "</row>"
            }
            let sheetXML = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>\(rowsXML)</sheetData></worksheet>
            """
            entries.append(PureZipWriter.InMemoryEntry(path: "xl/worksheets/sheet\(id).xml", data: Data(sheetXML.utf8)))
        }

        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
          \(sheetOverrides)
        </Types>
        """
        let rootRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
        </Relationships>
        """
        let workbook = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
          <sheets>\(workbookSheets)</sheets>
        </workbook>
        """
        let wbRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\(workbookRels)</Relationships>
        """
        entries.append(PureZipWriter.InMemoryEntry(path: "[Content_Types].xml", data: Data(contentTypes.utf8)))
        entries.append(PureZipWriter.InMemoryEntry(path: "_rels/.rels", data: Data(rootRels.utf8)))
        entries.append(PureZipWriter.InMemoryEntry(path: "xl/workbook.xml", data: Data(workbook.utf8)))
        entries.append(PureZipWriter.InMemoryEntry(path: "xl/_rels/workbook.xml.rels", data: Data(wbRels.utf8)))
        return try PureZipWriter.buildZipData(entries: entries, password: nil)
    }

    private static func convertToPPTX(inputs: [URL], outDir: URL?, options: ConversionOptions, onPage: (Int, Int) -> Void) throws -> ConvertedItem {
        guard let first = inputs.first else {
            throw NSError(domain: "OfficeDataEngine", code: 30, userInfo: [NSLocalizedDescriptionKey: "No inputs for PowerPoint"])
        }
        var slidesImages: [Data] = []
        var slidesText: [String] = []

        for url in inputs {
            if ImageEngine.isImageFile(url) {
                let cg = ImageEngine.resize(try ImageEngine.decodeCGImage(at: url), rule: options.resize)
                let jpg = try ImageEngine.encodeData(cg, format: "jpg", quality: options.quality).data
                slidesImages.append(jpg)
            } else if PDFEngine.isPDF(url) {
                let doc = try PDFEngine.openDocument(at: url)
                for i in 0..<doc.pageCount {
                    onPage(i, doc.pageCount)
                    if let page = doc.page(at: i) {
                        let cg = PDFEngine.renderPage(page, dpi: 150)
                        let jpg = try ImageEngine.encodeData(cg, format: "jpg", quality: 88).data
                        slidesImages.append(jpg)
                    }
                }
            } else {
                let blocks = try readDocumentBlocks(input: url, onPage: onPage)
                for b in blocks {
                    switch b {
                    case .heading(_, let t), .paragraph(let t), .listItem(let t):
                        slidesText.append(t)
                    default: break
                    }
                }
            }
        }

        let pptxData = try buildPPTX(imageSlides: slidesImages, textParagraphs: slidesText)
        let suffix = inputs.count > 1 ? "merged" : "converted"
        let outURL = OutputPath.uniqueFile(for: first, outDir: outDir, suffix: suffix, ext: "pptx")
        try pptxData.write(to: outURL, options: .atomic)
        return .file(input: first, output: outURL)
    }

    private static func buildPPTX(imageSlides: [Data], textParagraphs: [String]) throws -> Data {
        func xmlEsc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        var entries: [PureZipWriter.InMemoryEntry] = []
        var slideIdsXML = ""
        var presRelsXML = ""
        var slideOverrides = ""
        var slideCount = 0

        func addTextSlide(_ lines: [String]) {
            slideCount += 1
            let id = slideCount
            slideIdsXML += "<p:sldId id=\"\(255 + id)\" r:id=\"rId\(id)\"/>"
            presRelsXML += "<Relationship Id=\"rId\(id)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide\(id).xml\"/>"
            slideOverrides += "<Override PartName=\"/ppt/slides/slide\(id).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>"
            let paras = lines.map { "<a:p><a:r><a:rPr lang=\"en-US\" sz=\"2000\"/><a:t>\(xmlEsc($0))</a:t></a:r></a:p>" }.joined()
            let slideXML = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
              <p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>
              <p:sp><p:nvSpPr><p:cNvPr id="2" name="TextBox"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr>
              <p:spPr><a:xfrm><a:off x="609600" y="609600"/><a:ext cx="10972800" cy="5638800"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr>
              <p:txBody><a:bodyPr wrap="square"/><a:lstStyle/>\(paras)</p:txBody></p:sp>
              </p:spTree></p:cSld>
            </p:sld>
            """
            entries.append(PureZipWriter.InMemoryEntry(path: "ppt/slides/slide\(id).xml", data: Data(slideXML.utf8)))
        }

        for jpg in imageSlides {
            slideCount += 1
            let id = slideCount
            slideIdsXML += "<p:sldId id=\"\(255 + id)\" r:id=\"rId\(id)\"/>"
            presRelsXML += "<Relationship Id=\"rId\(id)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide\(id).xml\"/>"
            slideOverrides += "<Override PartName=\"/ppt/slides/slide\(id).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>"
            entries.append(PureZipWriter.InMemoryEntry(path: "ppt/media/image\(id).jpg", data: jpg))
            let slideRels = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
              <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/image\(id).jpg"/>
            </Relationships>
            """
            entries.append(PureZipWriter.InMemoryEntry(path: "ppt/slides/_rels/slide\(id).xml.rels", data: Data(slideRels.utf8)))
            let slideXML = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
              <p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>
              <p:pic><p:nvPicPr><p:cNvPr id="2" name="Picture"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr>
              <p:blipFill><a:blip r:embed="rId1"/><a:stretch><a:fillRect/></a:stretch></p:blipFill>
              <p:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="12192000" cy="6858000"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr>
              </p:pic></p:spTree></p:cSld>
            </p:sld>
            """
            entries.append(PureZipWriter.InMemoryEntry(path: "ppt/slides/slide\(id).xml", data: Data(slideXML.utf8)))
        }

        if !textParagraphs.isEmpty {
            for chunkStart in stride(from: 0, to: textParagraphs.count, by: 6) {
                let end = min(textParagraphs.count, chunkStart + 6)
                addTextSlide(Array(textParagraphs[chunkStart..<end]))
            }
        }
        if slideCount == 0 { addTextSlide(["Sazzle Presentation"]) }

        let presentation = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:presentation xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
          <p:sldIdLst>\(slideIdsXML)</p:sldIdLst>
          <p:sldSz cx="12192000" cy="6858000"/>
          <p:notesSz cx="6858000" cy="9144000"/>
        </p:presentation>
        """
        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Default Extension="jpg" ContentType="image/jpeg"/>
          <Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>
          \(slideOverrides)
        </Types>
        """
        let rootRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="ppt/presentation.xml"/>
        </Relationships>
        """
        let pRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\(presRelsXML)</Relationships>
        """
        entries.append(PureZipWriter.InMemoryEntry(path: "[Content_Types].xml", data: Data(contentTypes.utf8)))
        entries.append(PureZipWriter.InMemoryEntry(path: "_rels/.rels", data: Data(rootRels.utf8)))
        entries.append(PureZipWriter.InMemoryEntry(path: "ppt/presentation.xml", data: Data(presentation.utf8)))
        entries.append(PureZipWriter.InMemoryEntry(path: "ppt/_rels/presentation.xml.rels", data: Data(pRels.utf8)))
        return try PureZipWriter.buildZipData(entries: entries, password: nil)
    }

    // MARK: - OOXML / Document Parsers

    private static func parseDocx(data: Data) throws -> [DocBlock] {
        let entries = try PureZipWriter.readEntries(from: data)
        guard let docXML = entries["word/document.xml"], let xml = String(data: docXML, encoding: .utf8) else {
            throw NSError(domain: "OfficeDataEngine", code: 40, userInfo: [NSLocalizedDescriptionKey: "Invalid DOCX archive"])
        }
        return extractParagraphTags(xml: xml, tag: "w:p")
    }

    private static func parsePPTX(data: Data) throws -> [DocBlock] {
        let entries = try PureZipWriter.readEntries(from: data)
        let slides = entries.keys.filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }.sorted()
        var blocks: [DocBlock] = []
        for (idx, key) in slides.enumerated() {
            blocks.append(.heading(2, "Slide \(idx + 1)"))
            if let slideData = entries[key], let xml = String(data: slideData, encoding: .utf8) {
                blocks.append(contentsOf: extractParagraphTags(xml: xml, tag: "a:p"))
            }
        }
        return blocks
    }

    private static func parseODT(data: Data) throws -> [DocBlock] {
        let entries = try PureZipWriter.readEntries(from: data)
        guard let xmlData = entries["content.xml"], let xml = String(data: xmlData, encoding: .utf8) else { return [] }
        return extractParagraphTags(xml: xml, tag: "text:p")
    }

    private static func parseEPUB(data: Data) throws -> [DocBlock] {
        let entries = try PureZipWriter.readEntries(from: data)
        let htmlKeys = entries.keys.filter { $0.hasSuffix(".xhtml") || $0.hasSuffix(".html") || $0.hasSuffix(".htm") }.sorted()
        var blocks: [DocBlock] = []
        for k in htmlKeys {
            if let d = entries[k] {
                blocks.append(contentsOf: parseHTMLBlocks(TranscribeSubtitleEngine.decodeText(d)))
            }
        }
        return blocks
    }

    private static func parseFB2(text: String) -> [DocBlock] {
        extractParagraphTags(xml: text, tag: "p")
    }

    private static func extractParagraphTags(xml: String, tag: String) -> [DocBlock] {
        var blocks: [DocBlock] = []
        let pattern = "<\(tag)\\b[^>]*>([\\s\\S]*?)</\(tag)>"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        for m in regex.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)) {
            guard let r = Range(m.range(at: 1), in: xml) else { continue }
            let raw = String(xml[r])
                .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty { blocks.append(.paragraph(raw)) }
        }
        return blocks
    }

    private static func parseHTMLBlocks(_ html: String) -> [DocBlock] {
        let cleaned = html
            .replacingOccurrences(of: #"<(script|style)\b[^>]*>[\s\S]*?</\1>"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"</?(p|div|li|h[1-6]|tr|br)\b[^>]*>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        return cleaned.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { .paragraph($0) }
    }

    private static func parseMarkdownBlocks(_ md: String) -> [DocBlock] {
        var blocks: [DocBlock] = []
        for line in md.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("#") {
                let lvl = trimmed.prefix(while: { $0 == "#" }).count
                let txt = String(trimmed.dropFirst(lvl)).trimmingCharacters(in: .whitespaces)
                blocks.append(.heading(lvl, txt))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                blocks.append(.listItem(String(trimmed.dropFirst(2))))
            } else {
                blocks.append(.paragraph(trimmed))
            }
        }
        return blocks
    }

    // MARK: - Document Writers

    public static func writeDocumentBlocks(blocks: [DocBlock], target: String, title: String) throws -> Data {
        switch target {
        case "docx":
            return try buildDocx(blocks: blocks)
        case "md":
            return Data(writeMarkdown(blocks: blocks).utf8)
        case "txt":
            return Data(writePlainText(blocks: blocks).utf8)
        case "html":
            return Data(writeHTML(blocks: blocks, title: title).utf8)
        case "rtf":
            let htmlData = Data(writeHTML(blocks: blocks, title: title).utf8)
            if let attr = try? NSAttributedString(data: htmlData, options: [.documentType: NSAttributedString.DocumentType.html], documentAttributes: nil),
               let rtf = try? attr.data(from: NSRange(location: 0, length: attr.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
                return rtf
            }
            return Data(("{\\rtf1\\ansi " + writePlainText(blocks: blocks) + "}").utf8)
        case "epub":
            return try buildEPUB(blocks: blocks, title: title)
        case "odt":
            return try buildODT(blocks: blocks)
        default:
            return Data(writePlainText(blocks: blocks).utf8)
        }
    }

    private static func writeMarkdown(blocks: [DocBlock]) -> String {
        blocks.map { block in
            switch block {
            case .heading(let l, let t): return "\(String(repeating: "#", count: max(1, min(6, l)))) \(t)"
            case .paragraph(let t): return t
            case .listItem(let t): return "- \(t)"
            case .codeBlock(let c): return "```\n\(c)\n```"
            case .pageBreak: return "---"
            case .table(let rows): return writeMarkdownTable(rows)
            }
        }.joined(separator: "\n\n") + "\n"
    }

    private static func writePlainText(blocks: [DocBlock]) -> String {
        blocks.compactMap { block -> String? in
            switch block {
            case .heading(_, let t), .paragraph(let t), .codeBlock(let t): return t
            case .listItem(let t): return "• \(t)"
            case .pageBreak: return nil
            case .table(let rows): return rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
            }
        }.joined(separator: "\n\n") + "\n"
    }

    private static func writeHTML(blocks: [DocBlock], title: String) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        var body = ""
        for b in blocks {
            switch b {
            case .heading(let l, let t): body += "<h\(min(6, max(1, l)))>\(esc(t))</h\(min(6, max(1, l)))>\n"
            case .paragraph(let t): body += "<p>\(esc(t))</p>\n"
            case .listItem(let t): body += "<ul><li>\(esc(t))</li></ul>\n"
            case .codeBlock(let c): body += "<pre><code>\(esc(c))</code></pre>\n"
            case .pageBreak: body += "<hr/>\n"
            case .table(let rows):
                body += "<table border=\"1\" cellspacing=\"0\" cellpadding=\"4\">"
                for r in rows {
                    body += "<tr>" + r.map { "<td>\(esc($0))</td>" }.joined() + "</tr>"
                }
                body += "</table>\n"
            }
        }
        return """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"><title>\(esc(title))</title>
        <style>body{font-family:-apple-system,sans-serif;line-height:1.5;max-width:740px;margin:2rem auto;padding:0 1rem;color:#1d1d1f;}</style>
        </head><body>\(body)</body></html>
        """
    }

    private static func buildEPUB(blocks: [DocBlock], title: String) throws -> Data {
        let html = writeHTML(blocks: blocks, title: title)
        let opf = """
        <?xml version="1.0" encoding="utf-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="uid">sazzle-\(UUID().uuidString)</dc:identifier><dc:title>\(title)</dc:title><dc:language>en</dc:language></metadata>
          <manifest><item id="ch1" href="chapter1.xhtml" media-type="application/xhtml+xml"/></manifest>
          <spine><itemref idref="ch1"/></spine>
        </package>
        """
        let container = """
        <?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>
        """
        return try PureZipWriter.buildZipData(entries: [
            PureZipWriter.InMemoryEntry(path: "mimetype", data: Data("application/epub+zip".utf8)),
            PureZipWriter.InMemoryEntry(path: "META-INF/container.xml", data: Data(container.utf8)),
            PureZipWriter.InMemoryEntry(path: "OEBPS/content.opf", data: Data(opf.utf8)),
            PureZipWriter.InMemoryEntry(path: "OEBPS/chapter1.xhtml", data: Data(html.utf8)),
        ], password: nil)
    }

    private static func buildODT(blocks: [DocBlock]) throws -> Data {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        var body = ""
        for b in blocks {
            switch b {
            case .heading(let l, let t): body += "<text:h text:outline-level=\"\(l)\">\(esc(t))</text:h>"
            case .paragraph(let t), .listItem(let t), .codeBlock(let t): body += "<text:p>\(esc(t))</text:p>"
            case .pageBreak: break
            case .table(let rows):
                for r in rows { body += "<text:p>\(esc(r.joined(separator: " | ")))</text:p>" }
            }
        }
        let content = """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0">
          <office:body><office:text>\(body)</office:text></office:body>
        </office:document-content>
        """
        return try PureZipWriter.buildZipData(entries: [
            PureZipWriter.InMemoryEntry(path: "mimetype", data: Data("application/vnd.oasis.opendocument.text".utf8)),
            PureZipWriter.InMemoryEntry(path: "content.xml", data: Data(content.utf8)),
        ], password: nil)
    }

    // MARK: - Tabular / Developer Data Readers & Writers

    public static func readTables(input: URL) throws -> [TableSheet] {
        let ext = input.pathExtension.lowercased()
        let data = try Data(contentsOf: input)
        let name = input.deletingPathExtension().lastPathComponent

        switch ext {
        case "xlsx", "xlsm":
            return try readXlsx(data: data)
        case "csv":
            let text = TranscribeSubtitleEngine.decodeText(data)
            let sep: Character = text.prefix(2048).filter({ $0 == ";" }).count > text.prefix(2048).filter({ $0 == "," }).count ? ";" : ","
            return [TableSheet(name: name, rows: parseDelimited(text, delimiter: sep))]
        case "tsv", "tab":
            return [TableSheet(name: name, rows: parseDelimited(TranscribeSubtitleEngine.decodeText(data), delimiter: "\t"))]
        case "json":
            return [TableSheet(name: name, rows: try parseJSONTable(data))]
        case "jsonl", "ndjson":
            return [TableSheet(name: name, rows: parseJSONLines(TranscribeSubtitleEngine.decodeText(data)))]
        case "yaml", "yml":
            return [TableSheet(name: name, rows: parseYAMLTable(TranscribeSubtitleEngine.decodeText(data)))]
        case "toml":
            return [TableSheet(name: name, rows: parseTOMLTable(TranscribeSubtitleEngine.decodeText(data)))]
        case "ini", "properties":
            return [TableSheet(name: name, rows: parseINITable(TranscribeSubtitleEngine.decodeText(data)))]
        case "xml":
            return [TableSheet(name: name, rows: parseXMLTable(TranscribeSubtitleEngine.decodeText(data)))]
        case "md", "markdown":
            return [TableSheet(name: name, rows: parseMarkdownTable(TranscribeSubtitleEngine.decodeText(data)))]
        default:
            return [TableSheet(name: name, rows: parseDelimited(TranscribeSubtitleEngine.decodeText(data), delimiter: ","))]
        }
    }

    private static func extractTablesFromPDF(input: URL, onPage: (Int, Int) -> Void) throws -> [TableSheet] {
        let doc = try PDFEngine.openDocument(at: input)
        var rows: [[String]] = []
        for i in 0..<doc.pageCount {
            onPage(i, doc.pageCount)
            if let page = doc.page(at: i), let str = page.string {
                for line in str.components(separatedBy: "\n") {
                    let cols = line.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
                    if cols.count > 1 {
                        rows.append(cols)
                    } else {
                        let splitMultiSpace = line.replacingOccurrences(of: #"\s{2,}"#, with: "\t", options: .regularExpression)
                            .components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
                        if !splitMultiSpace.joined().isEmpty { rows.append(splitMultiSpace) }
                    }
                }
            }
        }
        onPage(doc.pageCount, doc.pageCount)
        return [TableSheet(name: input.deletingPathExtension().lastPathComponent, rows: rows)]
    }

    public static func writeTables(sheets: [TableSheet], target: String, tableName: String) throws -> Data {
        let rows = sheets.first?.rows ?? []
        switch target {
        case "xlsx": return try buildXlsx(sheets: sheets)
        case "csv": return Data(writeDelimited(rows, sep: ",").utf8)
        case "tsv": return Data(writeDelimited(rows, sep: "\t").utf8)
        case "json": return try writeJSONTable(rows)
        case "jsonl": return try writeJSONLines(rows)
        case "yaml": return Data(writeYAMLTable(rows).utf8)
        case "toml": return Data(writeTOMLTable(rows).utf8)
        case "xml": return Data(writeXMLTable(rows).utf8)
        case "sql": return Data(writeSQLTable(rows, name: tableName).utf8)
        case "md-table": return Data(writeMarkdownTable(rows).utf8)
        default: return Data(writeDelimited(rows, sep: ",").utf8)
        }
    }

    // MARK: - Tabular Format Helpers

    private static func readXlsx(data: Data) throws -> [TableSheet] {
        let entries = try PureZipWriter.readEntries(from: data)
        var sharedStrings: [String] = []
        if let ssData = entries["xl/sharedStrings.xml"], let ssXML = String(data: ssData, encoding: .utf8) {
            let pattern = #"<si\b[^>]*>([\s\S]*?)</si>"#
            if let regex = try? NSRegularExpression(pattern: pattern) {
                for m in regex.matches(in: ssXML, range: NSRange(ssXML.startIndex..., in: ssXML)) {
                    if let r = Range(m.range(at: 1), in: ssXML) {
                        let txt = String(ssXML[r]).replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                        sharedStrings.append(txt)
                    }
                }
            }
        }
        let sheetKeys = entries.keys.filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }.sorted()
        var out: [TableSheet] = []
        for (idx, key) in sheetKeys.enumerated() {
            guard let sData = entries[key], let xml = String(data: sData, encoding: .utf8) else { continue }
            var rows: [[String]] = []
            let rowRegex = try? NSRegularExpression(pattern: #"<row\b[^>]*>([\s\S]*?)</row>"#)
            let cellRegex = try? NSRegularExpression(pattern: #"<c\b([^>]*)>([\s\S]*?)</c>"#)
            for rm in rowRegex?.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)) ?? [] {
                guard let rr = Range(rm.range(at: 1), in: xml) else { continue }
                let rowStr = String(xml[rr])
                var rowVals: [String] = []
                for cm in cellRegex?.matches(in: rowStr, range: NSRange(rowStr.startIndex..., in: rowStr)) ?? [] {
                    guard let ar = Range(cm.range(at: 1), in: rowStr),
                          let cr = Range(cm.range(at: 2), in: rowStr) else { continue }
                    let attrs = String(rowStr[ar])
                    let body = String(rowStr[cr])
                    let val = body.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                    if attrs.contains("t=\"s\""), let sIdx = Int(val.trimmingCharacters(in: .whitespacesAndNewlines)), sIdx < sharedStrings.count {
                        rowVals.append(sharedStrings[sIdx])
                    } else {
                        rowVals.append(val.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                }
                if !rowVals.isEmpty { rows.append(rowVals) }
            }
            out.append(TableSheet(name: "Sheet\(idx + 1)", rows: rows))
        }
        return out
    }

    public static func parseDelimited(_ text: String, delimiter: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var chars = text.replacingOccurrences(of: "\r\n", with: "\n").makeIterator()
        while let ch = chars.next() {
            if inQuotes {
                if ch == "\"" {
                    // Peek next
                    inQuotes = false
                } else {
                    field.append(ch)
                }
            } else {
                if ch == "\"" {
                    inQuotes = true
                } else if ch == delimiter {
                    row.append(field); field = ""
                } else if ch == "\n" {
                    row.append(field); field = ""
                    if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
                    row = []
                } else {
                    field.append(ch)
                }
            }
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }

    private static func writeDelimited(_ rows: [[String]], sep: String) -> String {
        rows.map { row in
            row.map { cell in
                if cell.contains(sep) || cell.contains("\"") || cell.contains("\n") {
                    return "\"\(cell.replacingOccurrences(of: "\"", with: "\"\""))\""
                }
                return cell
            }.joined(separator: sep)
        }.joined(separator: "\n") + "\n"
    }

    private static func parseJSONTable(_ data: Data) throws -> [[String]] {
        let obj = try JSONSerialization.jsonObject(with: data)
        if let arr = obj as? [[String: Any]], let first = arr.first {
            let keys = Array(first.keys).sorted()
            var rows = [keys]
            for dict in arr {
                rows.append(keys.map { "\(dict[$0] ?? "")" })
            }
            return rows
        }
        if let arr = obj as? [[Any]] {
            return arr.map { $0.map { "\($0)" } }
        }
        if let dict = obj as? [String: Any] {
            return [["key", "value"]] + dict.keys.sorted().map { [$0, "\(dict[$0] ?? "")"] }
        }
        return []
    }

    private static func writeJSONTable(_ rows: [[String]]) throws -> Data {
        guard let headers = rows.first, !headers.isEmpty else { return Data("[]\n".utf8) }
        var objs: [[String: String]] = []
        for row in rows.dropFirst() {
            var d: [String: String] = [:]
            for (i, h) in headers.enumerated() {
                d[h] = i < row.count ? row[i] : ""
            }
            objs.append(d)
        }
        return try JSONSerialization.data(withJSONObject: objs, options: [.prettyPrinted, .sortedKeys])
    }

    private static func parseJSONLines(_ text: String) -> [[String]] {
        let lines = text.split(separator: "\n").compactMap { line -> [String: Any]? in
            guard let d = line.data(using: .utf8) else { return nil }
            return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
        }
        guard let first = lines.first else { return [] }
        let keys = Array(first.keys).sorted()
        return [keys] + lines.map { dict in keys.map { "\(dict[$0] ?? "")" } }
    }

    private static func writeJSONLines(_ rows: [[String]]) throws -> Data {
        guard let headers = rows.first else { return Data() }
        var out = ""
        for row in rows.dropFirst() {
            var d: [String: String] = [:]
            for (i, h) in headers.enumerated() { d[h] = i < row.count ? row[i] : "" }
            let data = try JSONSerialization.data(withJSONObject: d, options: [.sortedKeys])
            if let s = String(data: data, encoding: .utf8) { out += s + "\n" }
        }
        return Data(out.utf8)
    }

    private static func parseYAMLTable(_ text: String) -> [[String]] {
        var rows: [[String]] = [["key", "value"]]
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if let idx = trimmed.firstIndex(of: ":") {
                let k = String(trimmed[..<idx]).trimmingCharacters(in: CharacterSet(charactersIn: "- "))
                let v = String(trimmed[trimmed.index(after: idx)...]).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                rows.append([k, v])
            }
        }
        return rows
    }

    private static func writeYAMLTable(_ rows: [[String]]) -> String {
        guard let headers = rows.first else { return "" }
        return rows.dropFirst().map { row in
            var lines: [String] = []
            for (i, h) in headers.enumerated() {
                let prefix = i == 0 ? "- " : "  "
                let val = i < row.count ? row[i] : ""
                lines.append("\(prefix)\(h): \"\(val.replacingOccurrences(of: "\"", with: "\\\""))\"")
            }
            return lines.joined(separator: "\n")
        }.joined(separator: "\n") + "\n"
    }

    private static func parseTOMLTable(_ text: String) -> [[String]] {
        var rows: [[String]] = [["key", "value"]]
        var section = ""
        for line in text.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("#") { continue }
            if t.hasPrefix("[") && t.hasSuffix("]") {
                section = String(t.dropFirst().dropLast()).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            } else if let eq = t.firstIndex(of: "=") {
                let k = String(t[..<eq]).trimmingCharacters(in: .whitespaces)
                let v = String(t[t.index(after: eq)...]).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                rows.append([section.isEmpty ? k : "\(section).\(k)", v])
            }
        }
        return rows
    }

    private static func writeTOMLTable(_ rows: [[String]]) -> String {
        guard let headers = rows.first else { return "" }
        return rows.dropFirst().map { row in
            var lines = ["[[rows]]"]
            for (i, h) in headers.enumerated() {
                let val = i < row.count ? row[i] : ""
                lines.append("\(h.replacingOccurrences(of: " ", with: "_")) = \"\(val.replacingOccurrences(of: "\"", with: "\\\""))\"")
            }
            return lines.joined(separator: "\n")
        }.joined(separator: "\n\n") + "\n"
    }

    private static func parseINITable(_ text: String) -> [[String]] {
        var rows: [[String]] = [["section", "key", "value"]]
        var section = ""
        for line in text.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("#") || t.hasPrefix(";") { continue }
            if t.hasPrefix("[") && t.hasSuffix("]") {
                section = String(t.dropFirst().dropLast())
            } else if let eq = t.firstIndex(of: "=") {
                rows.append([section, String(t[..<eq]).trimmingCharacters(in: .whitespaces), String(t[t.index(after: eq)...]).trimmingCharacters(in: .whitespaces)])
            }
        }
        return rows
    }

    private static func parseXMLTable(_ xml: String) -> [[String]] {
        var rows: [[String]] = []
        let rowRegex = try? NSRegularExpression(pattern: #"<(?:row|item|record)\b[^>]*>([\s\S]*?)</(?:row|item|record)>"#)
        let tagRegex = try? NSRegularExpression(pattern: #"<([A-Za-z0-9_:-]+)>([^<]*)</\1>"#)
        var headers: [String] = []
        for rm in rowRegex?.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)) ?? [] {
            guard let rr = Range(rm.range(at: 1), in: xml) else { continue }
            let body = String(xml[rr])
            var dict: [String: String] = [:]
            for tm in tagRegex?.matches(in: body, range: NSRange(body.startIndex..., in: body)) ?? [] {
                if let kr = Range(tm.range(at: 1), in: body), let vr = Range(tm.range(at: 2), in: body) {
                    let k = String(body[kr])
                    if !headers.contains(k) { headers.append(k) }
                    dict[k] = String(body[vr])
                }
            }
            if !dict.isEmpty { rows.append(headers.map { dict[$0] ?? "" }) }
        }
        if !headers.isEmpty { rows.insert(headers, at: 0) }
        return rows
    }

    private static func writeXMLTable(_ rows: [[String]]) -> String {
        guard let headers = rows.first else { return "<table/>\n" }
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") }
        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<table>\n"
        for row in rows.dropFirst() {
            out += "  <row>\n"
            for (i, h) in headers.enumerated() {
                let tag = h.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
                let val = i < row.count ? row[i] : ""
                out += "    <\(tag.isEmpty ? "col" : tag)>\(esc(val))</\(tag.isEmpty ? "col" : tag)>\n"
            }
            out += "  </row>\n"
        }
        return out + "</table>\n"
    }

    private static func writeSQLTable(_ rows: [[String]], name: String) -> String {
        guard let headers = rows.first, !headers.isEmpty else { return "" }
        let tbl = name.replacingOccurrences(of: "[^A-Za-z0-9_]", with: "_", options: .regularExpression)
        let cols = headers.map { $0.replacingOccurrences(of: "[^A-Za-z0-9_]", with: "_", options: .regularExpression) }
        var out = "CREATE TABLE \(tbl) (\n  \(cols.map { "\($0) TEXT" }.joined(separator: ",\n  "))\n);\n\n"
        for row in rows.dropFirst() {
            let vals = cols.indices.map { i -> String in
                let v = i < row.count ? row[i] : ""
                return "'" + v.replacingOccurrences(of: "'", with: "''") + "'"
            }
            out += "INSERT INTO \(tbl) (\(cols.joined(separator: ", "))) VALUES (\(vals.joined(separator: ", ")));\n"
        }
        return out
    }

    private static func parseMarkdownTable(_ md: String) -> [[String]] {
        var rows: [[String]] = []
        for line in md.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("|") else { continue }
            let cells = t.trimmingCharacters(in: CharacterSet(charactersIn: "|")).split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            if cells.allSatisfy({ $0.allSatisfy({ $0 == "-" || $0 == ":" }) }) { continue }
            rows.append(cells)
        }
        return rows
    }

    public static func writeMarkdownTable(_ rows: [[String]]) -> String {
        guard let header = rows.first, !header.isEmpty else { return "" }
        var lines = [
            "| " + header.joined(separator: " | ") + " |",
            "| " + header.map { _ in "---" }.joined(separator: " | ") + " |"
        ]
        for row in rows.dropFirst() {
            let padded = (0..<header.count).map { $0 < row.count ? row[$0] : "" }
            lines.append("| " + padded.joined(separator: " | ") + " |")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - LibreOffice optional helper

    private static func findLibreOffice() -> String? {
        let paths = ["/Applications/LibreOffice.app/Contents/MacOS/soffice"]
        return paths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func runLibreOfficeToPDF(soffice: String, input: URL, outDir: URL?) throws -> ConvertedItem {
        let dir = outDir ?? input.deletingLastPathComponent()
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("sazzle-lo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: soffice)
        proc.arguments = ["--headless", "--convert-to", "pdf", "--outdir", tmp.path, input.path]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            throw NSError(domain: "OfficeDataEngine", code: 50, userInfo: [NSLocalizedDescriptionKey: "LibreOffice failed"])
        }
        let stem = input.deletingPathExtension().lastPathComponent
        let produced = tmp.appendingPathComponent("\(stem).pdf")
        let finalURL = OutputPath.uniqueFile(for: input, outDir: dir, suffix: "converted", ext: "pdf")
        try FileManager.default.moveItem(at: produced, to: finalURL)
        return .file(input: input, output: finalURL)
    }
}
