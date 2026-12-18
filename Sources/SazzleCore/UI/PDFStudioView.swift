import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

extension Notification.Name {
    static let requestPDFClose = Notification.Name("Sazzle.requestPDFClose")
}

struct PDFStudioView: View {
    @ObservedObject var vm: OrbViewModel
    let path: String
    let toDownloads: Bool
    @State private var studio: PDFStudio?
    @State private var loadError: String?

    var body: some View {
        Group {
            if let studio {
                PDFWorkspace(studio: studio, toDownloads: toDownloads, name: URL(fileURLWithPath: path).lastPathComponent,
                             close: { vm.closeSidePanel() }, saved: { output in
                    vm.historyStore.record([output.path])
                    vm.onRefreshMenu?()
                    vm.closeSidePanel()
                    vm.setStatus(CoreStatus(title: "Saved PDF", hint: output.lastPathComponent,
                                            tone: .ok, outputs: [output.path]), clearAfter: 6)
                })
            } else if let loadError {
                VStack(spacing: 18) {
                    Image(systemName: "doc.badge.ellipsis").font(.largeTitle)
                    Text(loadError)
                    Button("Close") { vm.closeSidePanel() }
                }
            } else { ProgressView("Opening PDF…") }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.105))
        .environment(\.colorScheme, .dark)
        .clipShape(RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(0.14)))
        .task {
            do { studio = try PDFStudio(source: URL(fileURLWithPath: path)) }
            catch { loadError = error.localizedDescription }
        }
    }
}

private enum PDFTool: String, CaseIterable {
    case select = "Select", highlight = "Highlight", region = "Region", cell = "Field", move = "Move", text = "Text", note = "Note", pen = "Draw"
    case box = "Box", oval = "Oval", check = "Check", date = "Date", sign = "Sign", erase = "Erase"

    case image = "Image", line = "Line", arrow = "Arrow"
    case underline = "Underline", strike = "Strike"

    var markupKind: PDFAnnotationSubtype? {
        switch self {
        case .highlight: .highlight
        case .underline: .underline
        case .strike: .strikeOut
        default: nil
        }
    }

    var icon: String {
        switch self {
        case .image: "photo"
        case .line: "line.diagonal"
        case .arrow: "arrow.up.right"
        case .underline: "underline"
        case .strike: "strikethrough"
        case .highlight: "highlighter"
        case .region: "rectangle.dashed"
        case .cell: "rectangle.and.pencil.and.ellipsis"
        case .select: "cursorarrow"
        case .move: "arrow.up.and.down.and.arrow.left.and.right"
        case .text: "textformat"
        case .note: "note.text"
        case .pen: "pencil.tip"
        case .box: "rectangle"
        case .oval: "circle"
        case .check: "checkmark"
        case .date: "calendar"
        case .sign: "signature"
        case .erase: "eraser"
        }
    }

    var hint: String {
        switch self {
        case .select: "Click text or a cell · ⌘B/I style · ⌘−/+ size · ⌘Return apply"
        case .highlight, .underline, .strike: "Drag across text · Select to finish"
        case .region: "Draw around a logo, cell or line, then drag inside the outline to move it."
        case .cell: "Drag a fillable field inside a blank cell. Use Select to type."
        case .move: "Drag a paragraph or mark · Hold Option for one line · Region moves artwork"
        case .erase: "Click a mark to remove it."
        case .pen: "Drag to draw."
        case .image: "Drag a rectangle to place the image at its original proportions."
        case .box, .oval, .line, .arrow: "Drag across the page to draw a shape."
        case .text, .note: "Click the page, type, then press Return. Escape cancels."
        case .check, .date: "Click the page to place the stamp."
        case .sign: "Click to place your signature, or drag to set its size."
        }
    }
}

private struct PDFWorkspace: View {
    @ObservedObject var studio: PDFStudio
    let toDownloads: Bool
    let name: String
    let close: () -> Void
    let saved: (URL) -> Void
    @State private var saveSheet = false
    @State private var showMarks = false
    @State private var goToPage = ""
    @State private var zoom = 1.0
    @State private var matchCase = false
    @FocusState private var focusFind: Bool
    @StateObject private var canvas = StudioPDFView(frame: .zero)
    @State private var tool = PDFTool.select
    @State private var query = ""
    @State private var pageNumber = 1
    @State private var color = Color(nsColor: .black)
    @State private var fontSize = 16.0
    @State private var thickness = 2.0
    @State private var signature: [[CGPoint]] = []
    @State private var capturing = false
    @State private var imported = false
    @State private var image: CGImage?
    @State private var extracting = false
    @State private var showPages = true
    @State private var discard = false
    @State private var ocrTask: Task<Void, Never>?
    @State private var ocrStatus = ""
    @State private var error: String?
    private let accent = Color(red: 0.51, green: 0.94, blue: 0.83)
    private var doc: PDFDocument { studio.document }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            actions.background(.white.opacity(0.035))
            Divider()
            HStack(spacing: 0) {
                if showPages {
                    PageStrip(canvas: canvas).frame(width: 126)
                    Divider()
                }
                PDFSurface(canvas: canvas, studio: studio, tool: tool, color: NSColor(color),
                           fontSize: fontSize, thickness: thickness, signature: signature, imported: imported, image: image, busy: ocrTask != nil,
                           message: { error = $0 })
                Divider()
                if showMarks {
                    PDFReviewPanel(studio: studio, canvas: canvas, ink: NSColor(color))
                    Divider()
                }
                toolRail
            }
            Divider()
            bottomBar
        }
        .disabled(ocrTask != nil)
        .overlay {
            if ocrTask != nil {
                ZStack {
                    Color.black.opacity(0.32).contentShape(Rectangle()).onTapGesture {}
                    VStack(spacing: 14) {
                        ProgressView()
                        Text(ocrStatus).monospacedDigit()
                        Button("Stop OCR") { ocrTask?.cancel() }
                    }.padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
        }
        .onAppear {
            if doc.allowsDocumentChanges { recognize(all: true, automatic: true) }
        }
        .onDisappear { ocrTask?.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: .PDFViewScaleChanged, object: canvas)) { _ in
            zoom = canvas.scaleFactor
        }
        .sheet(isPresented: $extracting) {
            PDFExtractSheet(studio: studio, first: pageNumber, last: pageNumber)
        }
        .sheet(isPresented: $saveSheet) {
            PDFSaveSheet(studio: studio, toDownloads: toDownloads) { url in
                saveSheet = false
                saved(url)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .PDFViewPageChanged, object: canvas)) { _ in
            if let current = canvas.currentPage {
                let index = doc.index(for: current)
                if index < doc.pageCount { pageNumber = index + 1 }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .requestPDFClose)) { _ in discard = true }
        .onChange(of: tool) { _, _ in canvas.finishText() }
        .alert("PDF Studio", isPresented: Binding(get: { error != nil }, set: { _ in error = nil })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
        .confirmationDialog("Discard unsaved changes?", isPresented: $discard, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive, action: close)
            Button("Keep editing", role: .cancel) {}
        }
        .sheet(isPresented: $capturing) {
            SignaturePad { strokes, fromImage in
                imported = fromImage
                signature = strokes
                tool = .sign
            }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Button { canvas.window?.miniaturize(nil) } label: { Image(systemName: "minus.circle") }
                .keyboardShortcut("m").help("Minimize PDF Studio")
            Button { showPages.toggle() } label: { Image(systemName: "sidebar.left") }.help("Page thumbnails")
            HStack {
                Text(name).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
            }.frame(height: 48).overlay(EditorDragRegion())
            Button { studio.undo(); refresh() } label: { Image(systemName: "arrow.uturn.backward") }
                .help("Undo markup or page edit").disabled(!studio.canUndo)
            Button { studio.redo(); refresh() } label: { Image(systemName: "arrow.uturn.forward") }
                .help("Redo").disabled(!studio.canRedo)
            Divider().frame(height: 16)
            HStack(spacing: 7) {
                Button { focusFind = true } label: { Image(systemName: "magnifyingglass") }.keyboardShortcut("f")
                TextField("Find in PDF", text: $query).focused($focusFind)
                    .frame(width: 115).onSubmit { find() }
                Button("Aa") { matchCase.toggle() }.foregroundStyle(matchCase ? accent : .secondary)
                    .help("Match case")
                Button { find(backward: true) } label: { Image(systemName: "chevron.up") }
                    .keyboardShortcut("g", modifiers: [.command, .shift]).help("Previous match")
                Button { find() } label: { Image(systemName: "chevron.down") }
                    .keyboardShortcut("g").help("Next match")
            }.padding(7).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
            Button { showMarks.toggle() } label: { Image(systemName: "text.bubble") }
                .foregroundStyle(showMarks ? accent : .primary).help("Review annotations")
            Button {
                guard canvas.finishText(), canvas.window?.makeFirstResponder(nil) != false else { return }
                doc.printOperation(for: nil, scalingMode: .pageScaleToFit, autoRotate: true)?.run()
            } label: { Image(systemName: "printer") }.keyboardShortcut("p").disabled(!doc.allowsPrinting)
            Button("Close") { discard = true }.keyboardShortcut(.cancelAction)
            Button("Save…") {
                guard canvas.finishText(), canvas.window?.makeFirstResponder(nil) != false else { return }
                saveSheet = true
            }.buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black).keyboardShortcut("s")
        }
        .buttonStyle(.plain).padding(.horizontal, 16)
    }

    private var actions: some View {
        HStack(spacing: 12) {
            if tool == .text {
                Picker("Size", selection: $fontSize) {
                    ForEach([9, 12, 14, 16, 18, 24, 32, 48], id: \.self) { Text("\($0) pt").tag(Double($0)) }
                }.labelsHidden().fixedSize()
            } else if tool == .select || tool.markupKind != nil {
                HStack(spacing: 3) {
                    ForEach([PDFTool.highlight, .underline, .strike], id: \.self) { action in
                        Button {
                            if let selection = canvas.currentSelection, !(selection.string ?? "").isEmpty,
                               let kind = action.markupKind {
                                studio.markup(selection, kind: kind, color: NSColor(color))
                                canvas.clearSelection()
                            }
                            tool = tool == action ? .select : action
                        } label: {
                            Label(action.rawValue, systemImage: action.icon)
                                .padding(.horizontal, 7).padding(.vertical, 5)
                                .foregroundStyle(tool == action ? accent : .primary)
                                .background(tool == action ? accent.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        }.buttonStyle(.plain).help(action.hint)
                    }
                }.fixedSize().disabled(!doc.allowsCommenting)
            } else if tool == .sign {
                Button("New signature") { capturing = true }
                Button("Forget") { signature = []; tool = .select }
            } else if tool == .image {
                Button("Choose image…") { chooseImage() }
            } else if [.pen, .box, .oval, .line, .arrow].contains(tool) {
                Picker("Stroke", selection: $thickness) {
                    ForEach([1, 2, 3, 5, 8], id: \.self) { Text("\($0) pt").tag(Double($0)) }
                }.fixedSize()
            }
            if ![.move, .erase, .image, .region, .cell].contains(tool) {
                HStack(spacing: 5) {
                    ForEach([Color(nsColor: .black), .yellow, .orange, .pink, .green, .cyan, .blue, .purple, .white], id: \.self) { ink in
                        Button { color = ink } label: {
                            Circle().fill(ink).frame(width: 15, height: 15)
                                .overlay(Circle().stroke(.white.opacity(color == ink ? 1 : 0.3), lineWidth: color == ink ? 2 : 1))
                        }.buttonStyle(.plain).help(ink.description)
                    }
                }
            }
            Text(tool.hint).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Spacer()
            Menu("Forms") {
                Button("Add text field") { tool = .cell }.disabled(!doc.allowsCommenting)
                Divider()
                ForEach(PDFFormTemplate.allCases, id: \.self) { template in
                    Button("Insert " + template.rawValue) {
                        do { addPages([try template.makePage()]); tool = .select }
                        catch { self.error = error.localizedDescription }
                    }.disabled(!doc.allowsDocumentAssembly)
                }
                Menu("Save blank form…") {
                    ForEach(PDFFormTemplate.allCases, id: \.self) { template in
                        Button(template.rawValue) {
                            let panel = NSSavePanel()
                            panel.allowedContentTypes = [.pdf]
                            panel.nameFieldStringValue = template.rawValue + ".pdf"
                            guard panel.runModal() == .OK, let url = panel.url else { return }
                            do {
                                let form = PDFDocument()
                                form.insert(try template.makePage(), at: 0)
                                guard let data = form.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
                                try data.write(to: url, options: .atomic)
                            } catch { self.error = error.localizedDescription }
                        }
                    }
                }
                Button("Import PDF or Word form…") { insertPDF(allowWord: true) }.disabled(!doc.allowsDocumentAssembly)
            }.fixedSize()
            Menu("Pages") {
                Button("Extract pages…") { extracting = true }.disabled(!doc.allowsCopying)
                Button("Recognize imported scans") { recognize(all: true) }
                Divider()
                Button("Rotate left") { changePage { studio.rotate($0, by: -90) } }
                Button("Rotate right") { changePage { studio.rotate($0, by: 90) } }
                Divider()
                Button("Move earlier") { shift(-1) }.disabled(pageNumber <= 1)
                Button("Move later") { shift(1) }.disabled(pageNumber >= doc.pageCount)
                Button("Duplicate") {
                    guard let copy = canvas.currentPage?.copy() as? PDFPage else { return }
                    addPages([copy])
                }
                Button("Insert PDF…") { insertPDF() }
                Button("Add blank page") {
                    let page = PDFPage()
                    if let size = canvas.currentPage?.bounds(for: .mediaBox) { page.setBounds(size, for: .mediaBox) }
                    addPages([page])
                }
                Button("Delete page", role: .destructive) {
                    let target = pageNumber
                    studio.delete(target - 1)
                    refresh(goTo: min(target, doc.pageCount))
                }.disabled(doc.pageCount <= 1)
            }.fixedSize().disabled(!doc.allowsDocumentAssembly)
        }
        .controlSize(.small).padding(.horizontal, 16).frame(height: 44)
    }

    private var toolRail: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 3) {
                ForEach(PDFTool.allCases.filter { $0.markupKind == nil }, id: \.self) { item in
                    Button {
                        if item == .image { chooseImage() }
                        else if item == .sign && signature.isEmpty { capturing = true }
                        else { tool = item }
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: item.icon).font(.system(size: 15))
                            Text(item.rawValue).font(.system(size: 10, weight: .medium))
                        }.frame(width: 58, height: 44)
                        .foregroundStyle((tool == item || (item == .select && tool.markupKind != nil)) ? accent : .white.opacity(0.8))
                        .background((tool == item || (item == .select && tool.markupKind != nil)) ? accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 9))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).help(item.hint).disabled(item != .select && !doc.allowsCommenting)
                }
            }.padding(.vertical, 7)
        }.frame(width: 72)
    }

    private var bottomBar: some View {
        HStack(spacing: 16) {
            Button { canvas.goToPreviousPage(nil) } label: { Image(systemName: "chevron.left") }.disabled(pageNumber <= 1)
            HStack(spacing: 6) {
                Text("Page")
                TextField("\(pageNumber)", text: $goToPage)
                    .frame(width: 42).multilineTextAlignment(.center).textFieldStyle(.roundedBorder)
                    .onSubmit {
                        if let number = Int(goToPage) { refresh(goTo: number) }
                        goToPage = ""
                        canvas.window?.makeFirstResponder(canvas)
                    }
                Text("of \(doc.pageCount)")
            }.monospacedDigit()
            Button { canvas.goToNextPage(nil) } label: { Image(systemName: "chevron.right") }.disabled(pageNumber >= doc.pageCount)
            Spacer()
            Button { canvas.zoomOut(nil) } label: { Image(systemName: "minus.magnifyingglass") }
            Menu("\(Int((zoom * 100).rounded()))%") {
                Button("Fit page") { canvas.autoScales = true }
                Button("Fit width") {
                    guard let page = canvas.currentPage else { return }
                    let sheet = page.bounds(for: .cropBox)
                    canvas.autoScales = false
                    canvas.scaleFactor = max(1, canvas.bounds.width - 24) / max(1, page.rotation % 180 == 0 ? sheet.width : sheet.height)
                }
                Divider()
                ForEach([50, 75, 100, 125, 150, 200, 300, 400], id: \.self) { pct in
                    Button("\(pct)%") { canvas.autoScales = false; canvas.scaleFactor = CGFloat(pct) / 100 }
                }
            }.fixedSize()
            Button { canvas.zoomIn(nil) } label: { Image(systemName: "plus.magnifyingglass") }
        }.buttonStyle(.plain).font(.callout).padding(.horizontal, 20).frame(height: 38)
    }

    private func refresh(goTo number: Int? = nil) {
        let target = min(max(number ?? pageNumber, 1), doc.pageCount)
        canvas.layoutDocumentView()
        if let page = doc.page(at: target - 1) { canvas.go(to: page) }
        pageNumber = target
        canvas.documentView?.needsDisplay = true
    }

    private func changePage(_ block: (PDFPage) -> Void) {
        guard let page = canvas.currentPage else { return }
        block(page)
        refresh()
    }

    private func shift(_ delta: Int) {
        let target = pageNumber + delta
        studio.movePage(pageNumber - 1, to: target - 1)
        refresh(goTo: target)
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 4096
              ] as CFDictionary) else { error = "Could not open this image."; return }
        self.image = image
        tool = .image
    }

    private func addPages(_ pages: [PDFPage]) {
        let at = pageNumber
        studio.insert(pages, at: at)
        refresh(goTo: at + 1)
    }

    private func insertPDF(allowWord: Bool = false) {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.pdf]
        if allowWord {
            picker.allowedContentTypes += ["docx", "doc"].compactMap { UTType(filenameExtension: $0) }
            picker.message = "Word documents are converted to PDF. Layout can change. Use Field to add fillable areas."
        }
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: temporary) }
            var pdf = url
            if allowWord && url.pathExtension.lowercased() != "pdf" {
                try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
                let item = try OfficeDataEngine.convert(input: url, target: "pdf", outDir: temporary,
                                                        options: .default, typstPath: nil) { _, _ in }
                pdf = URL(fileURLWithPath: item.path)
            }
            let other = try PDFEngine.openDocument(at: pdf)
            guard other.allowsCopying else { throw CocoaError(.fileReadNoPermission) }
            let pages = (0..<other.pageCount).compactMap { other.page(at: $0)?.copy() as? PDFPage }
            guard !pages.isEmpty, pages.count == other.pageCount else { throw CocoaError(.fileReadCorruptFile) }
            addPages(pages)
        } catch { self.error = error.localizedDescription }
    }

    private func recognize(all: Bool, automatic: Bool = false) {
        guard ocrTask == nil, canvas.finishText() else { return }
        let initial = pageNumber
        let indices = all ? Array(0..<doc.pageCount) : [initial - 1]
        tool = .select
        ocrTask = Task { @MainActor in
            var count = 0
            defer {
                ocrTask = nil
                if count > 0 { refresh(goTo: initial) }
            }
            do {
                for index in indices {
                    try Task.checkCancellation()
                    guard let page = doc.page(at: index) else { continue }
                    guard (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          !page.annotations.contains(where: { $0.type == "Widget" }) else { continue }
                    ocrStatus = "Recognizing page \(index + 1) of \(doc.pageCount)…"
                    await Task.yield()
                    count += try await studio.recognizePage(page)
                }
                guard !automatic else { return }
                error = count == 0 ? "No new text found. OCR skips pages with existing text." :
                    "Recognized \(count) lines. Click text to edit it or use Find. Save Copy keeps the searchable layer."
            } catch is CancellationError {
                // Completed pages remain editable and individually undoable.
            } catch { self.error = error.localizedDescription }
        }
    }

    private func find(backward: Bool = false) {
        guard canvas.finishText(), !query.isEmpty else { return }
        var options: NSString.CompareOptions = matchCase ? [] : .caseInsensitive
        if backward { options.insert(.backwards) }
        guard let match = doc.findString(query, fromSelection: canvas.currentSelection, withOptions: options)
                ?? doc.findString(query, fromSelection: nil, withOptions: options) else {
            error = "No matches found."
            return
        }
        canvas.setCurrentSelection(match, animate: true)
        canvas.scrollSelectionToVisible(nil)
    }
}

private struct PageStrip: NSViewRepresentable {
    let canvas: PDFView
    func makeNSView(context: Context) -> PDFThumbnailView {
        let strip = PDFThumbnailView()
        strip.pdfView = canvas
        strip.thumbnailSize = CGSize(width: 92, height: 118)
        strip.backgroundColor = NSColor(white: 0.14, alpha: 1)
        return strip
    }
    func updateNSView(_ strip: PDFThumbnailView, context: Context) {}
}

private struct PDFSurface: NSViewRepresentable {
    let canvas: StudioPDFView
    let studio: PDFStudio
    let tool: PDFTool
    let color: NSColor
    let fontSize: CGFloat
    let thickness: CGFloat
    let signature: [[CGPoint]]
    let imported: Bool
    let image: CGImage?
    let busy: Bool
    let message: (String) -> Void

    func makeNSView(context: Context) -> StudioPDFView {
        canvas.displayMode = .singlePageContinuous
        canvas.displayBox = .cropBox
        canvas.backgroundColor = NSColor(white: 0.22, alpha: 1)
        canvas.document = studio.document
        canvas.autoScales = true
        return canvas
    }
    func updateNSView(_ view: StudioPDFView, context: Context) { view.input = self }
    static func dismantleNSView(_ view: StudioPDFView, coordinator: ()) {
        view.finishText(cancel: true)
        view.input = nil
        view.document = nil
    }
}

private final class StudioPDFView: PDFView, ObservableObject, NSTextFieldDelegate, NSTextViewDelegate {
    private var clickMonitor: Any?
    private var clickStart: CGPoint?
    private var field: NSTextField?
    private var commitText: ((String) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor); self.clickMonitor = nil }
        guard window != nil else { return }
        // PDFKit's document subview handles selection and forms. Observe only
        // stationary clicks, leaving drag selection and links to PDFKit.
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .keyDown]) { [weak self] event in
            guard let self, let window = self.window, event.window === window else { return event }
            if self.input?.busy == true { return event }
            if event.type == .keyDown {
                if let editor = self.paragraph?.editor, window.firstResponder === editor,
                   event.modifierFlags.intersection([.command, .control, .option]) == .command {
                    switch event.charactersIgnoringModifiers?.lowercased() {
                    case "-", "=", "+", "b", "i":
                        (editor as? ParagraphEditor)?.format(event.charactersIgnoringModifiers ?? "")
                        return nil
                    case "a": editor.selectAll(nil)
                    case "c": editor.copy(nil)
                    case "v": editor.pasteAsPlainText(nil)
                    case "x": editor.cut(nil)
                    case "z":
                        if event.modifierFlags.contains(.shift) { editor.undoManager?.redo() }
                        else { editor.undoManager?.undo() }
                    default: break
                    }
                    if ["a", "c", "v", "x", "z"].contains(event.charactersIgnoringModifiers?.lowercased() ?? "") { return nil }
                }
                if event.keyCode == 36, event.modifierFlags.contains(.command), self.paragraph != nil {
                    self.finishText()
                    return nil
                }
                if event.keyCode == 53, self.field != nil || self.paragraph != nil {
                    self.finishText(cancel: true)
                    return nil
                }
                return event
            }
            let p = self.convert(event.locationInWindow, from: nil)
            if event.type == .leftMouseDown {
                self.clickStart = nil
                if let field = self.field, field.bounds.contains(field.convert(event.locationInWindow, from: nil)) { return event }
                if let layer = self.paragraph, layer.bounds.contains(layer.convert(event.locationInWindow, from: nil)) { return event }
                guard self.finishText() else { return nil }
                if self.visibleRect.contains(p), event.clickCount == 1, self.input?.tool == .select {
                    self.clickStart = p
                    // A native PDFKit tracking loop can consume mouse-up itself.
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.clickStart == p, NSEvent.pressedMouseButtons & 1 == 0,
                              let window = self.window else { return }
                        self.clickStart = nil
                        let end = self.convert(window.mouseLocationOutsideOfEventStream, from: nil)
                        if hypot(p.x - end.x, p.y - end.y) < 3 { self.selectParagraph(at: p) }
                    }
                }
            } else if let start = self.clickStart {
                self.clickStart = nil
                if hypot(p.x - start.x, p.y - start.y) < 3 {
                    DispatchQueue.main.async { [weak self] in self?.selectParagraph(at: p) }
                }
            }
            return event
        }
    }

    private func selectParagraph(at location: CGPoint) {
        guard let input, input.tool == .select, let page = page(for: location, nearest: false) else { return }
        let p = convert(location, to: page)
        if let mark = page.annotation(at: p), !["Highlight", "Underline", "StrikeOut"].contains(mark.type ?? "") {
            if ["FreeText", "Text"].contains(mark.type ?? ""), input.studio.document.allowsCommenting {
                editAnnotation(mark, page: page, input: input)
            }
            return
        }
        guard input.studio.document.allowsDocumentChanges, let host = documentView else { return }
        do {
            guard let block = try input.studio.paragraph(on: page, at: p) else {
                guard input.studio.document.allowsCommenting, page.rotation == 0,
                      let cell = PDFVectorPage.geometry(at: p, on: page)?.cell, cell.width > 8, cell.height > 8,
                      (page.selection(for: cell.insetBy(dx: 1, dy: 1))?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                let rect = cell.insetBy(dx: 2, dy: 1)
                let size = min(12, rect.height * 0.55)
                beginText(on: page, rect: rect, value: "", size: size) { text in
                    guard !text.isEmpty else { return }
                    let field = PDFAnnotation(bounds: rect, forType: .widget, withProperties: nil)
                    field.widgetFieldType = .text
                    field.fieldName = UUID().uuidString
                    field.font = .systemFont(ofSize: size)
                    field.widgetStringValue = text
                    field.backgroundColor = .clear
                    input.studio.add([(page, field)])
                }
                return
            }
            clearSelection()
            let layer = ParagraphLayer(block)
            host.addSubview(layer, positioned: .above, relativeTo: nil)
            paragraph = layer
            positionParagraph()
            let editor = layer.editor
            editor.delegate = self
            window?.makeFirstResponder(editor)
            let local = editor.convert(location, from: self)
            editor.setSelectedRange(NSRange(location: min(editor.characterIndexForInsertion(at: local), editor.string.utf16.count), length: 0))
        } catch { input.message(error.localizedDescription) }
    }

    private var paragraph: ParagraphLayer?
    private var flowPreview: FlowPreview?
    private var previewTask: Task<Void, Never>?

    private func positionParagraph() {
        guard let layer = paragraph, let host = layer.superview else { return }
        let rect = layer.block.frame
        let height = max(rect.height, layer.contentHeight)
        let available = max(rect.height, rect.maxY - layer.block.source.bounds(for: .cropBox).minY)
        let visible = min(available, height)
        let pageBox = CGRect(x: rect.minX, y: rect.maxY - visible, width: rect.width, height: visible)
        layer.frame = host.convert(convert(pageBox, from: layer.block.source), from: self)
        // The PDF document view may already be magnified. Use its coordinate
        // conversion exactly once, keeping TextKit in PDF points at every zoom.
        layer.bounds = CGRect(origin: .zero, size: pageBox.size)
        if let flowPreview {
            let sheet = layer.block.source.bounds(for: .cropBox)
            flowPreview.frame = host.convert(convert(sheet, from: layer.block.source), from: self)
            flowPreview.bounds = sheet
        }
        layer.viewport.frame = layer.bounds
        layer.editor.frame = CGRect(x: 0, y: 0, width: rect.width, height: height)
        layer.viewport.drawsBackground = height > rect.height + 1
        layer.viewport.hasVerticalScroller = height > visible
        layer.needsDisplay = true
    }

    override func layout() {
        super.layout()
        positionParagraph()
    }

    func textDidChange(_ notification: Notification) {
        positionParagraph()
        previewTask?.cancel()
        guard let layer = paragraph else { return }
        layer.editor.scrollRangeToVisible(layer.editor.selectedRange())
        guard !layer.block.following.isEmpty, layer.contentHeight > layer.block.frame.height + 1 else {
            flowPreview?.removeFromSuperview()
            flowPreview = nil
            return
        }
        // Preview the actual layout without replacing PDFKit's page during typing.
        previewTask = Task { @MainActor [weak self, weak layer] in
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled, let self, let layer, self.paragraph === layer,
                  let host = layer.superview,
                  let (pages, positions, _) = try? layer.block.render(layer.editor.attributedString(), preview: true),
                  let first = pages.first else { return }
            let overlay = FlowPreview()
            overlay.page = first
            overlay.regions = positions.flatMap { placement in
                var rects = [placement.box]
                if placement.page == 0 { rects.append(placement.box.offsetBy(dx: 0, dy: placement.dy)) }
                return rects.map { $0.insetBy(dx: -1, dy: -1) }
            }
            self.flowPreview?.removeFromSuperview()
            self.flowPreview = overlay
            host.addSubview(overlay, positioned: .below, relativeTo: layer)
            self.positionParagraph()
        }
    }

    private func endParagraph(cancel: Bool) -> Bool {
        guard let layer = paragraph, let input else { return true }
        let block = layer.block
        let scrollOrigin = documentView?.enclosingScrollView?.contentView.bounds.origin
        let text = layer.editor.attributedString()
        let changed = !cancel && (text.string != block.text.string || (layer.editor as? ParagraphEditor)?.formatted == true)
        paragraph = nil
        if changed {
            do {
                try input.studio.replace(block, with: text)
            } catch {
                paragraph = layer
                input.message(error.localizedDescription)
                return false
            }
        }
        previewTask?.cancel()
        flowPreview?.removeFromSuperview()
        flowPreview = nil
        layer.editor.delegate = nil
        layer.removeFromSuperview()
        if changed {
            layoutDocumentView()
            if let scrollOrigin, let scroll = documentView?.enclosingScrollView {
                scroll.contentView.scroll(to: scrollOrigin)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            documentView?.needsDisplay = true
        }
        return true
    }

    private func editAnnotation(_ mark: PDFAnnotation, page: PDFPage, input: PDFSurface) {
        beginText(on: page, rect: mark.bounds, value: mark.contents ?? "", size: mark.font?.pointSize ?? input.fontSize) { text in
            input.studio.update(mark, text: text)
        }
    }

    private func beginText(on page: PDFPage, rect: CGRect, value: String, size: CGFloat,
                           commit: @escaping (String) -> Void) {
        guard let host = documentView else { return }
        finishText()
        let area = host.convert(convert(rect, from: page), from: self)
        let field = NSTextField(string: value)
        field.font = .systemFont(ofSize: size * area.height / max(rect.height, 1))
        field.isBezeled = false
        field.backgroundColor = .white
        field.textColor = .black
        field.drawsBackground = true
        field.usesSingleLineMode = true
        field.focusRingType = .exterior
        let width = min(host.bounds.width, max(160, area.width + 30))
        let height = max(area.height, field.intrinsicContentSize.height)
        field.frame = CGRect(x: min(area.minX, host.bounds.maxX - width), y: area.midY - height / 2,
                             width: width, height: height)
        field.delegate = self
        host.addSubview(field, positioned: .above, relativeTo: nil)
        self.field = field
        commitText = commit
        window?.makeFirstResponder(field)
    }

    func controlTextDidEndEditing(_ obj: Notification) { finishText() }

    @discardableResult func finishText(cancel: Bool = false) -> Bool {
        guard endParagraph(cancel: cancel) else { return false }
        guard let editor = field else { return true }
        let text = editor.currentEditor()?.string ?? editor.stringValue
        let commit = commitText
        field = nil
        commitText = nil
        editor.delegate = nil
        editor.removeFromSuperview()
        if !cancel { commit?(text) }
        return true
    }


    private var regionPage: PDFPage?
    private var region: CGRect?
    private var selectingRegion = false
    private let outline = NSView()
    private func showOutline(_ rect: CGRect, on page: PDFPage) {
        outline.frame = convert(rect, from: page)
        outline.wantsLayer = true
        outline.layer?.borderColor = NSColor.systemBlue.cgColor
        outline.layer?.borderWidth = 1.5
        if outline.superview == nil { addSubview(outline) }
    }

    override func scrollWheel(with event: NSEvent) {
        if let scroll = documentView?.enclosingScrollView { scroll.scrollWheel(with: event) }
        else { super.scrollWheel(with: event) }
    }

    override func magnify(with event: NSEvent) {
        autoScales = false
        scaleFactor = min(maxScaleFactor, max(minScaleFactor, scaleFactor * (1 + event.magnification)))
    }

    var input: PDFSurface? {
        didSet {
            if oldValue?.tool != input?.tool {
                region = nil
                regionPage = nil
                outline.removeFromSuperview()
            }
        }
    }
    private var drawingPage: PDFPage?
    private var points: [CGPoint] = []
    private var moving: PDFAnnotation?
    private var original = CGRect.zero
    private var preview: PDFAnnotation?
    private var liveInk: InkOverlay?

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let layer = paragraph, let parent = layer.superview, let superview,
           let hit = layer.hitTest(parent.convert(point, from: superview)) { return hit }
        let hit = super.hitTest(point)
        if let field, let hit, hit === field || hit.isDescendant(of: field) { return hit }
        guard hit != nil, let input, input.tool != .select, !(hit is NSScroller) else { return hit }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        guard let input, input.tool != .select else { super.mouseDown(with: event); return }
        let location = convert(event.locationInWindow, from: nil)
        guard let page = page(for: location, nearest: false), input.studio.document.allowsCommenting else { return }
        window?.makeFirstResponder(self)
        let p = convert(location, to: page)
        drawingPage = page
        points = [p]
        if input.tool == .pen {
            let overlay = InkOverlay(frame: bounds)
            overlay.ink = input.color
            overlay.path.lineWidth = input.thickness * scaleFactor
            overlay.path.move(to: location)
            addSubview(overlay, positioned: .above, relativeTo: nil)
            liveInk = overlay
        }
        if input.tool == .region {
            selectingRegion = regionPage !== page || region?.contains(p) != true
            if selectingRegion { region = nil; outline.removeFromSuperview() }
            else if let region { original = region }
            return
        }
        if input.tool == .move || input.tool == .erase {
            guard let mark = page.annotation(at: p), let type = mark.type,
                  ["Ink", "FreeText", "Text", "Square", "Circle", "Highlight", "Underline", "StrikeOut", "Line", "Widget", "Stamp"].contains(type),
                  type != "Widget" || input.tool == .move else {
                if input.tool == .move {
                    do {
                        if let block = try PDFParagraph.at(p, on: page, singleLine: event.modifierFlags.contains(.option)) {
                            original = block.lineRects.reduce(CGRect.null) { $0.union($1) }
                            showOutline(original, on: page)
                            return
                        }
                    } catch { input.message(error.localizedDescription) }
                }
                drawingPage = nil
                return
            }
            if input.tool == .erase { input.studio.remove(mark, from: page); drawingPage = nil; return }
            moving = mark
            original = mark.bounds
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let page = drawingPage, let start = points.first, let input else {
            if input?.tool == .select { super.mouseDragged(with: event) }
            return
        }
        let p = pagePoint(event, on: page)
        if input.tool.markupKind != nil {
            setCurrentSelection(markupSelection(event, start: start, page: page), animate: false)
            return
        }
        if input.tool == .image || input.tool == .cell || (input.tool == .region && selectingRegion) {
            showOutline(CGRect(origin: start, size: .zero).union(CGRect(origin: p, size: .zero)), on: page)
            return
        }
        if input.tool == .move || input.tool == .region {
            let box = page.bounds(for: displayBox)
            var frame = original.offsetBy(dx: p.x - start.x, dy: p.y - start.y)
            frame.origin.x = max(box.minX, min(frame.minX, box.maxX - frame.width))
            frame.origin.y = max(box.minY, min(frame.minY, box.maxY - frame.height))
            if let moving { moving.bounds = frame }
            else { showOutline(frame, on: page) }
            return
        }
        guard [.pen, .box, .oval, .line, .arrow, .sign].contains(input.tool) else { return }
        if input.tool == .pen, let last = points.last {
            guard hypot(p.x - last.x, p.y - last.y) * scaleFactor >= 0.6 else { return }
            let filtered = CGPoint(x: last.x * 0.24 + p.x * 0.76, y: last.y * 0.24 + p.y * 0.76)
            points.append(filtered)
            liveInk?.path.line(to: convert(filtered, from: page))
            liveInk?.needsDisplay = true
            return
        }
        if let preview { page.removeAnnotation(preview) }
        preview = annotation(on: page, from: start, to: p, input: input)
        if let preview { page.addAnnotation(preview) }
    }

    override func mouseUp(with event: NSEvent) {
        guard let page = drawingPage, let start = points.first, let input else {
            if input?.tool == .select { super.mouseUp(with: event) }
            return
        }
        liveInk?.removeFromSuperview()
        liveInk = nil
        defer { drawingPage = nil; points = []; moving = nil; preview = nil }
        if let moving {
            if moving.bounds == original && ["Text", "FreeText"].contains(moving.type ?? "") {
                editAnnotation(moving, page: page, input: input)
            } else {
                input.studio.move(moving, from: original, to: moving.bounds)
            }
            return
        }
        if let preview { page.removeAnnotation(preview) }
        let end = pagePoint(event, on: page)
        if let kind = input.tool.markupKind {
            defer { clearSelection() }
            guard hypot(end.x - start.x, end.y - start.y) > 1,
                  let selection = markupSelection(event, start: start, page: page) else { return }
            input.studio.markup(selection, kind: kind, color: input.color)
            return
        }
        if input.tool == .image || input.tool == .cell || (input.tool == .region && selectingRegion) {
            let rect = CGRect(origin: start, size: .zero).union(CGRect(origin: end, size: .zero))
            outline.removeFromSuperview()
            guard rect.width > 3, rect.height > 3 else { return }
            if input.tool == .image, let image = input.image {
                do {
                    try input.studio.placeImage(image, on: page, in: rect)
                    layoutDocumentView()
                } catch { input.message(error.localizedDescription) }
            } else if input.tool == .cell {
                let field = PDFAnnotation(bounds: rect, forType: .widget, withProperties: nil)
                field.widgetFieldType = .text
                field.fieldName = UUID().uuidString
                field.font = .systemFont(ofSize: min(13, rect.height * 0.7))
                field.isMultiline = rect.height > 30
                field.backgroundColor = .clear
                input.studio.add([(page, field)])
            } else {
                region = rect
                regionPage = page
                showOutline(rect, on: page)
            }
            return
        }
        if input.tool == .region || input.tool == .move {
            outline.removeFromSuperview()
            region = nil
            regionPage = nil
            guard hypot(end.x - start.x, end.y - start.y) > 1 else { return }
            let sheet = page.bounds(for: displayBox)
            var dest = original.offsetBy(dx: end.x - start.x, dy: end.y - start.y)
            dest.origin.x = max(sheet.minX, min(dest.minX, sheet.maxX - dest.width))
            dest.origin.y = max(sheet.minY, min(dest.minY, sheet.maxY - dest.height))
            do {
                try input.studio.moveRegion(original, on: page, to: dest, textOnly: input.tool == .move)
                layoutDocumentView()
            } catch { input.message(error.localizedDescription) }
            return
        }
        if input.tool == .text || input.tool == .note {
            if let mark = page.annotation(at: start), ["FreeText", "Text"].contains(mark.type ?? "") {
                editAnnotation(mark, page: page, input: input)
                return
            }
            let rect = CGRect(x: start.x, y: start.y - input.fontSize, width: 200, height: input.fontSize)
            beginText(on: page, rect: rect, value: "", size: input.fontSize) { [weak self] text in
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      let mark = self?.annotation(on: page, from: start, to: end, input: input, entered: text) else { return }
                input.studio.add([(page, mark)])
            }
            return
        }
        if input.tool == .pen { points.append(end) }
        if let mark = annotation(on: page, from: start, to: end, input: input) {
            input.studio.add([(page, mark)])
        }
    }

    private func markupSelection(_ event: NSEvent, start: CGPoint, page: PDFPage) -> PDFSelection? {
        let location = convert(event.locationInWindow, from: nil)
        guard let last = self.page(for: location, nearest: true) else { return nil }
        return document?.selection(from: page, at: start, to: last, at: pagePoint(event, on: last))
    }

    private func pagePoint(_ event: NSEvent, on page: PDFPage) -> CGPoint {
        let point = convert(convert(event.locationInWindow, from: nil), to: page)
        let box = page.bounds(for: displayBox)
        return CGPoint(x: max(box.minX, min(point.x, box.maxX)), y: max(box.minY, min(point.y, box.maxY)))
    }

    private func annotation(on page: PDFPage, from start: CGPoint, to end: CGPoint, input: PDFSurface, entered: String = "") -> PDFAnnotation? {
        let sheet = page.bounds(for: displayBox)
        func place(_ size: CGSize) -> CGRect {
            let w = min(size.width, sheet.width), h = min(size.height, sheet.height)
            return CGRect(x: min(start.x, sheet.maxX - w), y: max(start.y - h, sheet.minY), width: w, height: h)
        }
        switch input.tool {
        case .select, .move, .erase, .highlight, .strike, .underline, .region, .cell, .image: return nil
        case .line, .arrow:
            guard hypot(start.x - end.x, start.y - end.y) > 2 else { return nil }
            let pad = max(4, input.thickness * 3)
            let box = CGRect(origin: start, size: .zero).union(CGRect(origin: end, size: .zero)).insetBy(dx: -pad, dy: -pad)
            let mark = PDFAnnotation(bounds: box, forType: .line, withProperties: nil)
            mark.startPoint = CGPoint(x: start.x - box.minX, y: start.y - box.minY)
            mark.endPoint = CGPoint(x: end.x - box.minX, y: end.y - box.minY)
            mark.endLineStyle = input.tool == .arrow ? .openArrow : .none
            let border = PDFBorder()
            border.lineWidth = input.thickness
            mark.border = border
            mark.color = input.color
            return mark
        case .pen:
            return PDFStudio.ink([points], color: input.color, width: input.thickness)
        case .sign, .check:
            let lines = input.tool == .check ? [[CGPoint(x: 0, y: 0.5), CGPoint(x: 0.35, y: 0.95), CGPoint(x: 1, y: 0)]] : input.signature
            guard !lines.isEmpty else { return nil }
            // Map the signature pad's top-left origin through PDFKit, including page rotation.
            let anchor = convert(start, from: page), last = convert(end, from: page)
            let source = lines.joined().reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
            let area = convert(sheet, from: page)
            let distance = abs(last.x - anchor.x)
            let width = input.tool == .check ? 16 * scaleFactor : (distance > 6 ? distance : 145 * scaleFactor)
            let factor = min(width / max(source.width, 1), area.width / max(source.width, 1), area.height / max(source.height, 1))
            let x = min(min(anchor.x, last.x), area.maxX - source.width * factor)
            let y = isFlipped ? min(anchor.y, area.maxY - source.height * factor) : max(anchor.y, area.minY + source.height * factor)
            let strokes = lines.map { line in line.map { p in
                convert(CGPoint(x: x + (p.x - source.minX) * factor,
                                y: y + (p.y - source.minY) * factor * (isFlipped ? 1 : -1)), to: page)
            } }
            let widthInPoints = input.tool == .sign && input.imported ? 1.25 * factor / scaleFactor : input.thickness
            return PDFStudio.ink(strokes, color: input.color, width: widthInPoints)
        case .box, .oval:
            let box = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                             width: abs(end.x - start.x), height: abs(end.y - start.y))
            guard box.width > 2, box.height > 2 else { return nil }
            let mark = PDFAnnotation(bounds: box, forType: input.tool == .box ? .square : .circle, withProperties: nil)
            let border = PDFBorder()
            border.lineWidth = input.thickness
            mark.border = border
            mark.color = input.color
            return mark
        case .text, .date, .note:
            let text = input.tool == .date ? Date.now.formatted(date: .abbreviated, time: .omitted) : entered
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            if input.tool == .note {
                let note = PDFAnnotation(bounds: place(CGSize(width: 20, height: 20)), forType: .text, withProperties: nil)
                note.contents = text
                note.color = .systemYellow
                return note
            }
            let font = NSFont.systemFont(ofSize: input.fontSize)
            let size = (text as NSString).boundingRect(with: CGSize(width: max(1, sheet.width - 12), height: sheet.height),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).integral.size
            let bounds = place(CGSize(width: size.width + 12, height: size.height + 10))
            let mark = PDFAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
            mark.contents = text
            mark.font = font
            mark.fontColor = input.color
            mark.color = .clear
            return mark
        }
    }
}

private final class FlowPreview: NSView {
    var page: PDFPage?
    var regions: [CGRect] = []
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        guard !regions.isEmpty, let ref = page?.pageRef, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: regions)
        context.setFillColor(NSColor.white.cgColor)
        context.fill(bounds)
        context.drawPDFPage(ref)
    }
}

private final class ParagraphEditor: NSTextView {
    private(set) var formatted = false

    func format(_ key: String) {
        guard let storage = textStorage, storage.length > 0 else { return }
        let range = selectedRange().length == 0 ? NSRange(location: 0, length: storage.length) : selectedRange()
        guard shouldChangeText(in: range, replacementString: nil) else { return }
        let manager = NSFontManager.shared
        storage.beginEditing()
        storage.enumerateAttribute(.font, in: range) { value, part, _ in
            guard let font = value as? NSFont else { return }
            let next: NSFont
            if key == "b" || key == "i" {
                let trait: NSFontTraitMask = key == "b" ? .boldFontMask : .italicFontMask
                next = manager.traits(of: font).contains(trait) ? manager.convert(font, toNotHaveTrait: trait) : manager.convert(font, toHaveTrait: trait)
            } else {
                next = manager.convert(font, toSize: max(3, font.pointSize + (key == "-" ? -0.5 : 0.5)))
            }
            storage.addAttribute(.font, value: next, range: part)
        }
        storage.endEditing()
        formatted = true
        didChangeText()
    }

    private let edits = UndoManager()
    override var undoManager: UndoManager? { edits }
}

private final class ParagraphLayer: NSView {
    let block: PDFParagraph
    let editor: NSTextView
    let viewport = NSScrollView()
    override var isFlipped: Bool { true }

    init(_ block: PDFParagraph) {
        self.block = block
        editor = ParagraphEditor(frame: CGRect(origin: .zero, size: block.frame.size))
        super.init(frame: .zero)
        editor.isRichText = true
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.drawsBackground = false
        editor.insertionPointColor = .systemBlue
        editor.focusRingType = .none
        editor.textContainerInset = .zero
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = false
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.heightTracksTextView = false
        editor.textContainer?.containerSize = CGSize(width: block.frame.width, height: .greatestFiniteMagnitude)
        editor.textStorage?.setAttributedString(block.text)
        editor.typingAttributes = block.text.attributes(at: 0, effectiveRange: nil)
        viewport.backgroundColor = .white
        viewport.scrollerStyle = .overlay
        viewport.documentView = editor
        addSubview(viewport)
    }

    required init?(coder: NSCoder) { nil }

    var contentHeight: CGFloat {
        guard let layout = editor.layoutManager, let container = editor.textContainer else { return block.frame.height }
        layout.ensureLayout(for: container)
        return max(layout.usedRect(for: container).maxY, layout.extraLineFragmentRect.maxY)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: -block.frame.minX, y: block.frame.maxY)
        context.scaleBy(x: 1, y: -1)
        context.clip(to: block.lineRects)
        context.setFillColor(NSColor.white.cgColor)
        context.fill(block.frame)
        block.drawBackground(context)
    }
}

private final class InkOverlay: NSView {
    let path = NSBezierPath()
    var ink = NSColor.black
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        ink.setStroke()
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()
    }
}

private struct SignaturePad: View {
    let accept: ([[CGPoint]], Bool) -> Void
    @State private var importError: String?
    @Environment(\.dismiss) private var dismiss
    @State private var strokes: [[CGPoint]] = []
    @State private var current: [CGPoint] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Your signature").font(.title2.bold())
                Spacer()
                Button("Import Image…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.image]
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    do {
                        let lines = try PDFStudio.signatureLines(ImageEngine.decodeCGImage(at: url))
                        accept(lines, true)
                        dismiss()
                    } catch { importError = error.localizedDescription }
                }
            }
            if let importError { Text(importError).foregroundStyle(.red) }
            Text("Draw below or import dark ink on white or transparent paper.")
                .foregroundStyle(.secondary)
            Canvas { context, size in
                var guide = Path()
                guide.move(to: CGPoint(x: 20, y: size.height * 0.74))
                guide.addLine(to: CGPoint(x: size.width - 20, y: size.height * 0.74))
                context.stroke(guide, with: .color(.gray.opacity(0.4)), lineWidth: 1)
                for line in strokes + [current] where !line.isEmpty {
                    var path = Path()
                    path.addLines(line)
                    context.stroke(path, with: .color(.black), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                }
            }
            .frame(width: 480, height: 180)
            .background(.white).clipShape(RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                current.append(CGPoint(x: min(480, max(0, value.location.x)), y: min(180, max(0, value.location.y))))
            }.onEnded { _ in
                if current.count > 1 { strokes.append(current) }
                current = []
            })
            HStack {
                Button("Undo stroke") { _ = strokes.popLast() }.disabled(strokes.isEmpty)
                Button("Clear") { strokes = [] }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Use signature") { accept(strokes, false); dismiss() }
                    .disabled(strokes.isEmpty).keyboardShortcut(.defaultAction)
            }
        }.padding(24)
    }
}
