import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

extension Notification.Name {
    static let requestPDFClose = Notification.Name("Sazzle.requestPDFClose")
}

private enum PDFRibbonMode: String, CaseIterable, Identifiable {
    case allTools = "All tools"
    case read = "Read"
    case edit = "Edit"
    case annotate = "Annotate"
    case organize = "Organize"
    case protect = "Protect"
    case eSign = "E-Sign"

    var id: String { rawValue }
}

private enum PDFReadLayout: String, CaseIterable {
    case continuous = "Continuous"
    case single = "Single"
    case twoUp = "Two-Up"
}

private enum PDFPaperTone: String, CaseIterable {
    case normal = "Paper"
    case sepia = "Sepia"
    case dark = "Night"
}

@MainActor
private final class PDFTabState: ObservableObject {
    let canvas = StudioPDFView(frame: .zero)
    var didConfigureScale = false
    var didInitialOCR = false

    @Published var mode: PDFRibbonMode = .allTools
    @Published var showAllToolsDrawer = true
    @Published var showPagesStrip = true
    @Published var rightTab: PDFRightTab? = nil
    @Published var showCommandPalette = false
    @Published var showFormBanner = true
    @Published var highlightFields = false

    @Published var readLayout: PDFReadLayout = .continuous
    @Published var paperTone: PDFPaperTone = .normal

    @Published var security = PDFStudio.SecurityOptions()
    @Published var goToPage = ""
    @Published var zoom = 1.0
    @Published var matchCase = false
    @Published var tool = PDFTool.select
    @Published var query = ""
    @Published var pageNumber = 1
    @Published var color = Color(nsColor: .black)
    @Published var fontSize = 15.0
    @Published var thickness = 2.0
    @Published var stampPreset: PDFStudio.StampPreset = .approved
    @Published var customStampText = ""
    @Published var signature: [[CGPoint]] = []
    @Published var imported = false
    @Published var image: CGImage?
}

@MainActor
private struct PDFTabDocument: Identifiable {
    let id = UUID()
    let url: URL
    let canonicalPath: String
    let studio: PDFStudio
    let state = PDFTabState()

    init(url: URL, studio: PDFStudio) {
        self.url = url
        self.canonicalPath = url.standardizedFileURL.resolvingSymlinksInPath().path
        self.studio = studio
    }
}

struct PDFStudioView: View {
    @ObservedObject var vm: OrbViewModel
    let path: String
    let toDownloads: Bool

    @State private var tabs: [PDFTabDocument] = []
    @State private var activeTabId: UUID?
    @State private var tabClosePrompt: PDFTabDocument?
    @State private var loadError: String?
    @State private var isDropTargeted = false
    @AppStorage("Sazzle.PDFStudio.darkMode") private var darkMode = true

    private var activeTab: PDFTabDocument? {
        tabs.first(where: { $0.id == activeTabId }) ?? tabs.first
    }

    private var palette: PDFStudioPalette { PDFStudioPalette(dark: darkMode) }

    var body: some View {
        Group {
            if let tab = activeTab {
                VStack(spacing: 0) {
                    appTabBar
                    Divider().overlay(palette.hairline)
                    PDFWorkspace(
                        studio: tab.studio,
                        state: tab.state,
                        toDownloads: toDownloads,
                        name: tab.url.lastPathComponent,
                        palette: palette,
                        darkMode: $darkMode,
                        openAnotherPDF: openAdditionalPDF,
                        close: {
                            if tabs.count > 1 {
                                closeTab(tab.id)
                            } else {
                                vm.closeSidePanel()
                            }
                        },
                        saved: { output in
                            vm.historyStore.record([output.path])
                            vm.onRefreshMenu?()
                            if tabs.count > 1 {
                                closeTab(tab.id)
                            } else {
                                vm.closeSidePanel()
                            }
                            vm.setStatus(
                                CoreStatus(title: "Saved PDF", hint: output.lastPathComponent, tone: .ok, outputs: [output.path]),
                                clearAfter: 6
                            )
                        }
                    )
                }
            } else if let loadError {
                VStack(spacing: 18) {
                    Image(systemName: "doc.badge.ellipsis").font(.largeTitle)
                    Text(loadError)
                    Button("Close") { vm.closeSidePanel() }
                }
            } else {
                ProgressView("Opening PDF Studio…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.shellBg)
        .foregroundStyle(palette.textPrimary)
        .environment(\.colorScheme, darkMode ? .dark : .light)
        .clipShape(RoundedRectangle(cornerRadius: vm.isEditorFullscreen ? 0 : 17))
        .overlay(
            RoundedRectangle(cornerRadius: vm.isEditorFullscreen ? 0 : 17)
                .strokeBorder(isDropTargeted ? palette.blue : palette.hairline, lineWidth: isDropTargeted ? 2 : 1)
        )
        .task {
            if tabs.isEmpty {
                let extra = vm.consumePendingPDFPaths()
                openPaths([path] + extra, activateLast: !extra.isEmpty ? false : true)
            }
        }
        .onChange(of: path) { _, newPath in
            openPaths([newPath], activateLast: true)
        }
        .onChange(of: vm.pendingPDFPaths) { _, _ in
            let extra = vm.consumePendingPDFPaths()
            if !extra.isEmpty {
                openPaths(extra, activateLast: true)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDroppedProviders(providers)
        }
        .alert("PDF Studio", isPresented: Binding(get: { loadError != nil && !tabs.isEmpty }, set: { if !$0 { loadError = nil } })) {
            Button("OK") { loadError = nil }
        } message: {
            Text(loadError ?? "")
        }
        .confirmationDialog("Discard unsaved changes in \(tabClosePrompt?.url.lastPathComponent ?? "PDF")?",
                            isPresented: Binding(get: { tabClosePrompt != nil }, set: { if !$0 { tabClosePrompt = nil } }),
                            titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) {
                if let tab = tabClosePrompt {
                    tabClosePrompt = nil
                    if tabs.count > 1 { closeTab(tab.id) } else { vm.closeSidePanel() }
                }
            }
            Button("Keep editing", role: .cancel) { tabClosePrompt = nil }
        }
    }

    private var appTabBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Button {
                    NotificationCenter.default.post(name: .requestPDFClose, object: nil)
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color.red.opacity(0.88))
                }.buttonStyle(.plain).help("Close PDF Studio")

                Button { vm.orbMiniaturize?() } label: {
                    Image(systemName: "minus.circle.fill").foregroundStyle(Color.yellow.opacity(0.88))
                }.buttonStyle(.plain).help("Minimize PDF Studio")

                Button { vm.orbToggleFullscreen?() } label: {
                    Image(systemName: vm.isEditorFullscreen ? "arrow.down.right.and.arrow.up.left.circle.fill" : "plus.circle.fill")
                        .foregroundStyle(Color.green.opacity(0.88))
                }
                .buttonStyle(.plain)
                .keyboardShortcut("f", modifiers: [.control, .command])
                .help(vm.isEditorFullscreen ? "Exit Fullscreen (⌃⌘F)" : "Fullscreen PDF Studio (⌃⌘F)")
            }

            HStack(spacing: 6) {
                Text("PDF")
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(palette.crimson, in: RoundedRectangle(cornerRadius: 5))
                Text("Studio")
                    .font(.system(size: 12.5, weight: .bold))
            }.padding(.leading, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(tabs) { tab in
                        let isActive = tab.id == activeTab?.id
                        HStack(spacing: 6) {
                            Button {
                                activeTabId = tab.id
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "doc.richtext")
                                        .font(.system(size: 10))
                                        .foregroundStyle(isActive ? palette.crimson : palette.textMuted)
                                    Text(tab.url.lastPathComponent)
                                        .font(.system(size: 11.5, weight: isActive ? .semibold : .medium))
                                        .lineLimit(1).truncationMode(.middle)
                                        .frame(maxWidth: 170)
                                    if tab.studio.canUndo {
                                        Circle().fill(palette.blue).frame(width: 5, height: 5)
                                    }
                                }
                            }.buttonStyle(.plain)
                            if tabs.count > 1 {
                                Button {
                                    if tab.studio.canUndo {
                                        tabClosePrompt = tab
                                    } else {
                                        closeTab(tab.id)
                                    }
                                } label: {
                                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(palette.textMuted)
                                }.buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(isActive ? palette.raisedBg : palette.cardBg, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isActive ? palette.hairline : .clear, lineWidth: 1))
                    }
                    Button {
                        openAdditionalPDF()
                    } label: {
                        Label("Open", systemImage: "plus")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(palette.cardBg, in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain).help("Open additional PDF tabs (keep existing open)")
                }
            }

            Spacer(minLength: 4)
            HStack(spacing: 6) {
                Button {
                    vm.orbToggleFullscreen?()
                } label: {
                    Image(systemName: vm.isEditorFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(6)
                        .background(palette.cardBg, in: RoundedRectangle(cornerRadius: 7))
                }.buttonStyle(.plain).help(vm.isEditorFullscreen ? "Exit Fullscreen" : "Enter Fullscreen")

                Button {
                    darkMode.toggle()
                } label: {
                    Image(systemName: darkMode ? "sun.max" : "moon")
                        .font(.system(size: 12.5, weight: .semibold))
                        .padding(6)
                        .background(palette.cardBg, in: RoundedRectangle(cornerRadius: 7))
                }.buttonStyle(.plain).help(darkMode ? "Switch to Light Craft theme" : "Switch to Dark Craft theme")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .background(
            palette.sunkenBg
                .overlay(EditorDragRegion(onDoubleClick: { vm.orbToggleFullscreen?() }))
        )
    }

    private func closeTab(_ id: UUID) {
        tabs.removeAll { $0.id == id }
        if activeTabId == id { activeTabId = tabs.first?.id }
    }

    private func openPaths(_ paths: [String], activateLast: Bool) {
        var addedLast: UUID?
        for p in paths {
            let url = URL(fileURLWithPath: p)
            let canonical = url.standardizedFileURL.resolvingSymlinksInPath().path
            if let existing = tabs.first(where: { $0.canonicalPath == canonical }) {
                if activateLast { addedLast = existing.id }
                continue
            }
            guard PDFEngine.isPDF(url) else { continue }
            do {
                let tab = PDFTabDocument(url: url, studio: try PDFStudio(source: url))
                tabs.append(tab)
                addedLast = tab.id
            } catch {
                loadError = error.localizedDescription
            }
        }
        if let target = addedLast {
            activeTabId = target
        } else if activeTabId == nil {
            activeTabId = tabs.first?.id
        }
    }

    private func openAdditionalPDF() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        openPaths(panel.urls.map(\.path), activateLast: true)
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL? = if let data = item as? Data {
                    URL(dataRepresentation: data, relativeTo: nil)
                } else {
                    item as? URL
                }
                guard let url, PDFEngine.isPDF(url) else { return }
                Task { @MainActor in
                    openPaths([url.path], activateLast: true)
                }
            }
        }
        return accepted
    }
}

private enum PDFTool: String, CaseIterable {
    case select = "Select", pan = "Hand", highlight = "Highlight", underline = "Underline", strike = "Strike"
    case text = "Text", note = "Note", pen = "Draw", line = "Line", arrow = "Arrow"
    case box = "Box", oval = "Oval", check = "Check", date = "Date", stamp = "Stamp"
    case sign = "Sign", image = "Image", cell = "Field", region = "Region"
    case move = "Move", redact = "Redact", crop = "Crop", erase = "Erase"

    var markupKind: PDFAnnotationSubtype? {
        switch self {
        case .highlight: return .highlight
        case .underline: return .underline
        case .strike: return .strikeOut
        default: return nil
        }
    }

    var icon: String {
        switch self {
        case .select: return "cursorarrow"
        case .pan: return "hand.raised"
        case .highlight: return "highlighter"
        case .underline: return "underline"
        case .strike: return "strikethrough"
        case .text: return "textformat"
        case .note: return "note.text"
        case .pen: return "pencil.tip"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .box: return "rectangle"
        case .oval: return "circle"
        case .check: return "checkmark"
        case .date: return "calendar"
        case .stamp: return "seal"
        case .sign: return "signature"
        case .image: return "photo"
        case .cell: return "rectangle.and.pencil.and.ellipsis"
        case .region: return "rectangle.dashed"
        case .move: return "arrow.up.and.down.and.arrow.left.and.right"
        case .redact: return "eye.slash.fill"
        case .crop: return "crop"
        case .erase: return "eraser"
        }
    }

    var hint: String {
        switch self {
        case .select: return "Click text/cell to edit · Drag to copy · ⌘B/I style · ⌘Return apply"
        case .pan: return "Drag canvas to pan across pages"
        case .highlight, .underline, .strike: return "Drag across text · Click Select when finished"
        case .region: return "Draw around a logo, cell or line, then drag inside the outline to move"
        case .cell: return "Drag a fillable text field inside any blank area"
        case .move: return "Drag a paragraph or mark · Option-drag targets one line"
        case .erase: return "Click any annotation or redaction box to remove it"
        case .pen: return "Drag to sketch freehand ink"
        case .image: return "Drag a rectangle to embed the chosen image"
        case .box, .oval, .line, .arrow: return "Drag across the page to draw a vector shape"
        case .text, .note: return "Click the page, type, and press Return"
        case .check, .date: return "Click the page to place the stamp"
        case .stamp: return "Click the page to place the selected review stamp"
        case .sign: return "Click to place your signature, or drag to resize"
        case .redact: return "Drag boxes over sensitive content, then click Apply Redactions to burn permanently"
        case .crop: return "Drag a frame to crop the current page's visible area"
        }
    }
}

private struct PDFWorkspace: View {
    @ObservedObject var studio: PDFStudio
    @ObservedObject var state: PDFTabState
    let toDownloads: Bool
    let name: String
    let palette: PDFStudioPalette
    @Binding var darkMode: Bool
    let openAnotherPDF: () -> Void
    let close: () -> Void
    let saved: (URL) -> Void

    @State private var saveSheet = false
    @State private var protectSheet = false
    @State private var headerFooterSheet = false
    @State private var metadataSheet = false
    @State private var exportSheet = false
    @State private var extracting = false
    @State private var capturing = false
    @State private var discard = false
    @State private var savedSignatures: [PDFStudio.SignaturePreset] = PDFStudio.loadSavedSignatures()
    @FocusState private var focusFind: Bool
    @State private var ocrTask: Task<Void, Never>?
    @State private var ocrStatus = ""
    @State private var error: String?

    private var canvas: StudioPDFView { state.canvas }
    private var mode: PDFRibbonMode { get { state.mode } nonmutating set { state.mode = newValue } }
    private var showAllToolsDrawer: Bool { get { state.showAllToolsDrawer } nonmutating set { state.showAllToolsDrawer = newValue } }
    private var showPagesStrip: Bool { get { state.showPagesStrip } nonmutating set { state.showPagesStrip = newValue } }
    private var rightTab: PDFRightTab? { get { state.rightTab } nonmutating set { state.rightTab = newValue } }
    private var showCommandPalette: Bool { get { state.showCommandPalette } nonmutating set { state.showCommandPalette = newValue } }
    private var showFormBanner: Bool { get { state.showFormBanner } nonmutating set { state.showFormBanner = newValue } }
    private var highlightFields: Bool { get { state.highlightFields } nonmutating set { state.highlightFields = newValue } }
    private var readLayout: PDFReadLayout { get { state.readLayout } nonmutating set { state.readLayout = newValue } }
    private var paperTone: PDFPaperTone { get { state.paperTone } nonmutating set { state.paperTone = newValue } }
    private var security: PDFStudio.SecurityOptions { get { state.security } nonmutating set { state.security = newValue } }
    private var goToPage: String { get { state.goToPage } nonmutating set { state.goToPage = newValue } }
    private var zoom: Double { get { state.zoom } nonmutating set { state.zoom = newValue } }
    private var matchCase: Bool { get { state.matchCase } nonmutating set { state.matchCase = newValue } }
    private var tool: PDFTool { get { state.tool } nonmutating set { state.tool = newValue } }
    private var query: String { get { state.query } nonmutating set { state.query = newValue } }
    private var pageNumber: Int { get { state.pageNumber } nonmutating set { state.pageNumber = newValue } }
    private var color: Color { get { state.color } nonmutating set { state.color = newValue } }
    private var fontSize: Double { get { state.fontSize } nonmutating set { state.fontSize = newValue } }
    private var thickness: Double { get { state.thickness } nonmutating set { state.thickness = newValue } }
    private var stampPreset: PDFStudio.StampPreset { get { state.stampPreset } nonmutating set { state.stampPreset = newValue } }
    private var customStampText: String { get { state.customStampText } nonmutating set { state.customStampText = newValue } }
    private var signature: [[CGPoint]] { get { state.signature } nonmutating set { state.signature = newValue } }
    private var imported: Bool { get { state.imported } nonmutating set { state.imported = newValue } }
    private var image: CGImage? { get { state.image } nonmutating set { state.image = newValue } }

    private var doc: PDFDocument { studio.document }

    var body: some View {
        VStack(spacing: 0) {
            modeRibbonBar
            Divider().overlay(palette.hairline)
            if mode != .organize {
                contextualActionBar
                Divider().overlay(palette.hairline)
            }
            if showFormBanner && studio.interactiveFieldCount > 0 && mode != .organize {
                interactiveFormBanner
                Divider().overlay(palette.hairline)
            }

            if mode == .organize {
                PDFOrganizeGridView(
                    studio: studio,
                    palette: palette,
                    onSelectPageAndClose: { idx in
                        mode = .edit
                        refresh(goTo: idx + 1)
                    },
                    onInsertPDF: { insertPDF() },
                    onExtract: { extracting = true }
                )
            } else {
                HStack(spacing: 0) {
                    if showAllToolsDrawer {
                        allToolsSidebar
                        Divider().overlay(palette.hairline)
                    }
                    if showPagesStrip {
                        PageStrip(canvas: canvas, bgColor: darkMode ? NSColor(white: 0.11, alpha: 1) : NSColor(white: 0.94, alpha: 1))
                            .id(ObjectIdentifier(canvas))
                            .frame(width: 118)
                        Divider().overlay(palette.hairline)
                    }
                    ZStack(alignment: .leading) {
                        PDFSurface(
                            canvas: canvas,
                            studio: studio,
                            tool: tool,
                            color: NSColor(color),
                            fontSize: fontSize,
                            thickness: thickness,
                            signature: signature,
                            imported: imported,
                            image: image,
                            stampTitle: customStampText.isEmpty ? stampPreset.rawValue : customStampText,
                            stampColor: stampPreset.color,
                            bgColor: palette.canvasBg,
                            readLayout: readLayout,
                            highlightFields: highlightFields,
                            busy: ocrTask != nil,
                            message: { error = $0 }
                        )
                        .id(ObjectIdentifier(canvas))
                        .colorInvert(active: paperTone == .dark)
                        .overlay {
                            if paperTone == .sepia {
                                Color(red: 0.96, green: 0.88, blue: 0.72).opacity(0.24).allowsHitTesting(false)
                            }
                        }

                        floatingCanvasDock.padding(.leading, 12)
                    }

                    if let activeRight = rightTab {
                        Divider().overlay(palette.hairline)
                        PDFRightInspectorPanel(
                            studio: studio,
                            canvas: canvas,
                            ink: NSColor(color),
                            palette: palette,
                            tab: Binding(get: { activeRight }, set: { rightTab = $0 }),
                            currentPageIndex: pageNumber - 1,
                            savedSignatures: savedSignatures,
                            onSelectSignature: { preset in
                                signature = preset.strokes
                                imported = preset.imported
                                tool = .sign
                            },
                            onDeleteSignature: { id in
                                savedSignatures.removeAll { $0.id == id }
                                PDFStudio.saveSignaturePresets(savedSignatures)
                            },
                            onNewSignature: { capturing = true },
                            onOpenMetadata: { metadataSheet = true },
                            onOpenProtect: { protectSheet = true },
                            onClose: { rightTab = nil }
                        )
                    }

                    Divider().overlay(palette.hairline)
                    rightIconRail
                }
            }

            Divider().overlay(palette.hairline)
            bottomBar
        }
        .disabled(ocrTask != nil)
        .overlay {
            if ocrTask != nil {
                ZStack {
                    Color.black.opacity(0.36).contentShape(Rectangle()).onTapGesture {}
                    VStack(spacing: 14) {
                        ProgressView()
                        Text(ocrStatus).monospacedDigit()
                        Button("Stop OCR") { ocrTask?.cancel() }
                    }.padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            } else if showCommandPalette {
                PDFCommandPalette(items: commandPaletteItems, palette: palette, isPresented: $state.showCommandPalette)
            }
        }
        .onAppear {
            if state.signature.isEmpty, let firstSig = savedSignatures.first {
                signature = firstSig.strokes
                imported = firstSig.imported
            }
            if !state.didInitialOCR {
                state.didInitialOCR = true
                if doc.allowsDocumentChanges { recognize(all: true, automatic: true) }
            }
        }
        .onDisappear { ocrTask?.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: .PDFViewScaleChanged, object: canvas)) { _ in
            zoom = canvas.scaleFactor
        }
        .onReceive(NotificationCenter.default.publisher(for: .PDFViewPageChanged, object: canvas)) { _ in
            if let current = canvas.currentPage {
                let index = doc.index(for: current)
                if index < doc.pageCount { pageNumber = index + 1 }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .requestPDFClose)) { _ in
            if studio.canUndo { discard = true } else { close() }
        }
        .onChange(of: tool) { _, _ in canvas.finishText() }
        .sheet(isPresented: $extracting) { PDFExtractSheet(studio: studio, first: pageNumber, last: pageNumber) }
        .sheet(isPresented: $protectSheet) { PDFProtectSheet(security: $state.security) {} }
        .sheet(isPresented: $headerFooterSheet) {
            PDFHeaderFooterSheet(pageCount: doc.pageCount) { l, c, r, bp, st, hdr in
                studio.applyHeaderFooter(left: l, center: c, right: r, batesPrefix: bp, startNumber: st, isHeader: hdr)
            }
        }
        .sheet(isPresented: $metadataSheet) { PDFMetadataSheet(studio: studio) }
        .sheet(isPresented: $exportSheet) {
            PDFExportSheet(studio: studio, toDownloads: toDownloads) { out in
                error = "Exported to \(out.lastPathComponent)"
            }
        }
        .sheet(isPresented: $saveSheet) {
            PDFSaveSheet(studio: studio, toDownloads: toDownloads, security: $state.security) { url in
                saveSheet = false
                saved(url)
            }
        }
        .sheet(isPresented: $capturing) {
            SignaturePad(savedSignatures: $savedSignatures) { strokes, fromImage in
                imported = fromImage
                signature = strokes
                tool = .sign
            }
        }
        .alert("PDF Studio", isPresented: Binding(get: { error != nil }, set: { _ in error = nil })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
        .confirmationDialog("Discard unsaved changes?", isPresented: $discard, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive, action: close)
            Button("Keep editing", role: .cancel) {}
        }
    }

    // MARK: - Top Ribbon & Contextual Bars

    private var modeRibbonBar: some View {
        HStack(spacing: 10) {
            Button { showAllToolsDrawer.toggle() } label: {
                Image(systemName: "sidebar.left")
                    .padding(6)
                    .background(showAllToolsDrawer ? palette.blue.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
            }.buttonStyle(.plain).help("Toggle All tools sidebar")

            HStack(spacing: 2) {
                ForEach(PDFRibbonMode.allCases) { item in
                    let active = mode == item
                    Button {
                        mode = item
                        switch item {
                        case .allTools: showAllToolsDrawer = true
                        case .read: tool = .pan
                        case .edit: tool = .select
                        case .annotate: tool = .highlight
                        case .organize: break
                        case .protect: tool = .redact
                        case .eSign:
                            if signature.isEmpty { capturing = true } else { tool = .sign }
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Text(item.rawValue)
                                .font(.system(size: 12.5, weight: active ? .bold : .medium))
                                .foregroundStyle(active ? palette.textPrimary : palette.textMuted)
                                .padding(.horizontal, 9).padding(.top, 5)
                            Rectangle()
                                .fill(active ? palette.crimson : .clear)
                                .frame(height: 2.5)
                        }
                    }.buttonStyle(.plain)
                }
            }

            Spacer(minLength: 6)

            Button {
                showCommandPalette = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                    Text("Tools & commands")
                    Text("⌘K").font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(palette.cardBg, in: RoundedRectangle(cornerRadius: 4))
                }
                .font(.system(size: 11.5))
                .foregroundStyle(palette.textMuted)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(palette.cardBg, in: Capsule())
                .overlay(Capsule().strokeBorder(palette.hairline, lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .keyboardShortcut("k", modifiers: .command)

            HStack(spacing: 5) {
                Button { studio.undo(); refresh() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(!studio.canUndo).help("Undo")
                Button { studio.redo(); refresh() } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(!studio.canRedo).help("Redo")
            }.buttonStyle(.plain)

            HStack(spacing: 5) {
                Button { focusFind = true } label: { Image(systemName: "magnifyingglass") }.keyboardShortcut("f")
                TextField("Find", text: $state.query).focused($focusFind).frame(width: 92).textFieldStyle(.plain)
                    .onSubmit { find() }
                Button("Aa") { matchCase.toggle() }.foregroundStyle(matchCase ? palette.blue : palette.textMuted)
                Button { find(backward: true) } label: { Image(systemName: "chevron.up") }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                Button { find() } label: { Image(systemName: "chevron.down") }
                    .keyboardShortcut("g")
            }
            .font(.system(size: 11.5))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(palette.cardBg, in: RoundedRectangle(cornerRadius: 7))

            Button {
                guard canvas.finishText(), canvas.window?.makeFirstResponder(nil) != false else { return }
                doc.printOperation(for: nil, scalingMode: .pageScaleToFit, autoRotate: true)?.run()
            } label: { Image(systemName: "printer") }.buttonStyle(.plain).keyboardShortcut("p").disabled(!doc.allowsPrinting)

            Button("Close") {
                if studio.canUndo { discard = true } else { close() }
            }.buttonStyle(.bordered).controlSize(.small).keyboardShortcut(.cancelAction)

            Button("Save…") {
                guard canvas.finishText(), canvas.window?.makeFirstResponder(nil) != false else { return }
                saveSheet = true
            }
            .buttonStyle(.borderedProminent).tint(palette.crimson).controlSize(.small)
            .keyboardShortcut("s")
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(palette.raisedBg)
    }

    private var contextualActionBar: some View {
        HStack(spacing: 10) {
            if mode == .read {
                Picker("Layout", selection: $state.readLayout) {
                    ForEach(PDFReadLayout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).frame(width: 240)
                Picker("Tone", selection: $state.paperTone) {
                    ForEach(PDFPaperTone.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).frame(width: 190)
            } else if tool == .redact {
                Button {
                    if let sel = canvas.currentSelection, !(sel.string ?? "").isEmpty {
                        studio.markSelectionForRedaction(sel)
                        canvas.clearSelection()
                    }
                } label: {
                    Label("Mark Selected Text", systemImage: "selection.pin.in.out")
                }.disabled(canvas.currentSelection == nil)
                Button {
                    do {
                        let n = try studio.applyRedactions(fillColor: NSColor(color))
                        refresh()
                        error = n == 0 ? "Draw redaction boxes on the page first." : "Permanently redacted \(n) area\(n == 1 ? "" : "s"). Underlying text & pixels stripped."
                    } catch { self.error = error.localizedDescription }
                } label: {
                    Label("Apply Redactions (\(studio.pendingRedactionCount))", systemImage: "checkmark.shield.fill")
                }
                .buttonStyle(.borderedProminent).tint(palette.crimson)
                .disabled(studio.pendingRedactionCount == 0)
            } else if tool == .crop {
                Button("Reset Page Crop") {
                    if let page = canvas.currentPage { studio.resetCrop(page); refresh() }
                }
            } else if tool == .stamp {
                Picker("Stamp", selection: $state.stampPreset) {
                    ForEach(PDFStudio.StampPreset.allCases) { s in Text(s.rawValue).tag(s) }
                }.frame(width: 140)
                TextField("Custom stamp…", text: $state.customStampText).textFieldStyle(.roundedBorder).frame(width: 130)
            } else if tool == .text {
                Picker("Size", selection: $state.fontSize) {
                    ForEach([9, 12, 14, 15, 16, 18, 24, 32, 48], id: \.self) { Text("\($0) pt").tag(Double($0)) }
                }.labelsHidden().fixedSize()
            } else if tool == .select || tool.markupKind != nil {
                HStack(spacing: 4) {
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
                                .padding(.horizontal, 7).padding(.vertical, 4)
                                .foregroundStyle(tool == action ? palette.blue : palette.textPrimary)
                                .background(tool == action ? palette.blue.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        }.buttonStyle(.plain)
                    }
                }.disabled(!doc.allowsCommenting)
            } else if tool == .sign {
                Button("Signature Pad…") { capturing = true }
                if !savedSignatures.isEmpty {
                    Menu("Saved (\(savedSignatures.count))") {
                        ForEach(savedSignatures) { s in
                            Button(s.name) { signature = s.strokes; imported = s.imported; tool = .sign }
                        }
                    }
                }
            } else if tool == .image {
                Button("Choose Image…") { chooseImage() }
            } else if [.pen, .box, .oval, .line, .arrow].contains(tool) {
                Picker("Stroke", selection: $state.thickness) {
                    ForEach([1, 2, 3, 5, 8], id: \.self) { Text("\($0) pt").tag(Double($0)) }
                }.fixedSize()
            }

            if ![.move, .erase, .image, .region, .cell, .crop, .pan].contains(tool) && mode != .read {
                HStack(spacing: 4) {
                    ForEach([Color(nsColor: .black), .yellow, .orange, .red, .pink, .green, .cyan, .blue, .purple], id: \.self) { ink in
                        Button { color = ink } label: {
                            Circle().fill(ink).frame(width: 14, height: 14)
                                .overlay(Circle().stroke(.white.opacity(color == ink ? 1 : 0.25), lineWidth: color == ink ? 2 : 0.8))
                        }.buttonStyle(.plain)
                    }
                }
            }

            Text(tool.hint).font(.caption).foregroundStyle(palette.textMuted).lineLimit(1)
            Spacer()

            Menu("Forms") {
                Button("Add Fillable Field") { tool = .cell }.disabled(!doc.allowsCommenting)
                Divider()
                ForEach(PDFFormTemplate.allCases, id: \.self) { template in
                    Button("Insert \(template.rawValue)") {
                        do { addPages([try template.makePage()]); tool = .select }
                        catch { self.error = error.localizedDescription }
                    }.disabled(!doc.allowsDocumentAssembly)
                }
                Button("Import PDF or Word…") { insertPDF(allowWord: true) }.disabled(!doc.allowsDocumentAssembly)
            }.fixedSize()

            Menu("Pages") {
                Button("Organize Pages Grid…") { mode = .organize }
                Button("Extract Range…") { extracting = true }.disabled(!doc.allowsCopying)
                Button("Headers, Footers & Bates…") { headerFooterSheet = true }.disabled(!doc.allowsCommenting)
                Button("Scan & OCR All Pages") { recognize(all: true) }
                Divider()
                Button("Rotate Left") { changePage { studio.rotate($0, by: -90) } }
                Button("Rotate Right") { changePage { studio.rotate($0, by: 90) } }
                Button("Duplicate Page") {
                    if let copy = canvas.currentPage?.copy() as? PDFPage { addPages([copy]) }
                }
                Button("Insert PDF…") { insertPDF() }
                Button("Add Blank Page") {
                    let page = PDFPage()
                    if let sz = canvas.currentPage?.bounds(for: .mediaBox) { page.setBounds(sz, for: .mediaBox) }
                    addPages([page])
                }
                Button("Delete Page", role: .destructive) {
                    let target = pageNumber
                    studio.delete(target - 1)
                    refresh(goTo: min(target, doc.pageCount))
                }.disabled(doc.pageCount <= 1)
            }.fixedSize().disabled(!doc.allowsDocumentAssembly)
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(palette.shellBg)
    }

    private var interactiveFormBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill").foregroundStyle(palette.blue)
            Text("This document contains \(studio.interactiveFieldCount) interactive form field\(studio.interactiveFieldCount == 1 ? "" : "s").")
                .font(.system(size: 12, weight: .medium))
            Spacer()
            Button(highlightFields ? "Hide field highlight" : "Highlight fields") {
                highlightFields.toggle()
            }
            .buttonStyle(.bordered).controlSize(.mini).tint(palette.blue)
            Button { showFormBanner = false } label: {
                Image(systemName: "xmark").font(.caption)
            }.buttonStyle(.plain)
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(palette.bannerBg)
    }

    // MARK: - Left All Tools Sidebar & Right Rail

    private var allToolsSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("All tools").font(.system(size: 12.5, weight: .bold))
                Spacer()
                Button { showAllToolsDrawer = false } label: {
                    Image(systemName: "xmark").font(.caption)
                }.buttonStyle(.plain)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            Divider().overlay(palette.hairline)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 3) {
                    toolDrawerRow("Export a PDF", icon: "square.and.arrow.up", tint: .blue) { exportSheet = true }
                    toolDrawerRow("Fill & Sign", icon: "signature", tint: .indigo, active: tool == .sign) {
                        mode = .eSign
                        if signature.isEmpty { capturing = true } else { tool = .sign }
                    }
                    toolDrawerRow("Edit PDF Text", icon: "character.cursor.ibeam", tint: .teal, active: tool == .select) {
                        mode = .edit; tool = .select
                    }
                    toolDrawerRow("Move Artwork", icon: "rectangle.dashed", tint: .cyan, active: tool == .region) {
                        mode = .edit; tool = .region
                    }
                    toolDrawerRow("Add Comments", icon: "text.bubble", tint: .orange, active: tool == .note) {
                        mode = .annotate; tool = .note; rightTab = .comments
                    }
                    toolDrawerRow("Organize Pages", icon: "square.grid.2x2", tint: .green, active: mode == .organize) {
                        mode = .organize
                    }
                    toolDrawerRow("Combine / Insert", icon: "doc.on.doc", tint: .mint) { insertPDF() }
                    toolDrawerRow("Split / Extract", icon: "scissors", tint: .yellow) { extracting = true }
                    toolDrawerRow("Scan & OCR", icon: "text.viewfinder", tint: .purple) { recognize(all: true) }
                    toolDrawerRow("Redact a PDF", icon: "eye.slash.fill", tint: .red, active: tool == .redact) {
                        mode = .protect; tool = .redact
                    }
                    toolDrawerRow("Protect a PDF", icon: "lock.shield", tint: .pink) {
                        mode = .protect; protectSheet = true
                    }
                    toolDrawerRow("Crop Page", icon: "crop", tint: .brown, active: tool == .crop) {
                        mode = .edit; tool = .crop
                    }
                    toolDrawerRow("Prepare a Form", icon: "rectangle.and.pencil.and.ellipsis", tint: .blue, active: tool == .cell) {
                        mode = .edit; tool = .cell
                    }
                    toolDrawerRow("Add a Stamp", icon: "seal.fill", tint: .red, active: tool == .stamp) {
                        mode = .annotate; tool = .stamp
                    }
                    toolDrawerRow("Headers & Bates", icon: "number.square", tint: .gray) { headerFooterSheet = true }
                    toolDrawerRow("Compress & Save", icon: "arrow.down.doc", tint: .mint) { saveSheet = true }
                }.padding(8)
            }
        }
        .frame(width: 176)
        .background(palette.raisedBg)
    }

    private func toolDrawerRow(_ title: String, icon: String, tint: Color, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 22, height: 22)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                Text(title)
                    .font(.system(size: 11.5, weight: active ? .bold : .medium))
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(active ? palette.blue.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var floatingCanvasDock: some View {
        VStack(spacing: 4) {
            ForEach([PDFTool.select, .pan, .text, .note, .highlight, .pen, .box, .stamp, .redact, .sign, .erase], id: \.self) { item in
                Button {
                    if item == .sign && signature.isEmpty { capturing = true }
                    else { tool = item }
                } label: {
                    Image(systemName: item.icon)
                        .font(.system(size: 13.5, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .foregroundStyle(tool == item ? (item == .redact ? palette.crimson : palette.blue) : palette.textPrimary)
                        .background(tool == item ? palette.blue.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .help("\(item.rawValue): \(item.hint)")
                .disabled(item != .select && item != .pan && !doc.allowsCommenting)
            }
        }
        .padding(6)
        .background(palette.raisedBg.opacity(0.94), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(palette.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
    }

    private var rightIconRail: some View {
        VStack(spacing: 6) {
            ForEach(PDFRightTab.allCases, id: \.self) { tab in
                let active = rightTab == tab
                Button {
                    rightTab = active ? nil : tab
                } label: {
                    Image(systemName: tab.icon)
                        .font(.system(size: 13.5, weight: .semibold))
                        .frame(width: 32, height: 32)
                        .foregroundStyle(active ? palette.blue : palette.textMuted)
                        .background(active ? palette.blue.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain).help(tab.rawValue)
            }
            Divider().padding(.horizontal, 6)
            Button { showPagesStrip.toggle() } label: {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 13))
                    .frame(width: 32, height: 32)
                    .foregroundStyle(showPagesStrip ? palette.blue : palette.textMuted)
            }.buttonStyle(.plain).help("Toggle Page Thumbnails")
            Spacer()
        }
        .padding(.vertical, 8)
        .frame(width: 44)
        .background(palette.raisedBg)
    }

    private var bottomBar: some View {
        HStack(spacing: 14) {
            Button { canvas.goToPreviousPage(nil) } label: { Image(systemName: "chevron.left") }.disabled(pageNumber <= 1)
            HStack(spacing: 6) {
                Text("Page")
                TextField("\(pageNumber)", text: $state.goToPage)
                    .frame(width: 40).multilineTextAlignment(.center).textFieldStyle(.roundedBorder)
                    .onSubmit {
                        if let n = Int(goToPage) { refresh(goTo: n) }
                        goToPage = ""
                        canvas.window?.makeFirstResponder(canvas)
                    }
                Text("of \(doc.pageCount)")
            }.monospacedDigit()
            Button { canvas.goToNextPage(nil) } label: { Image(systemName: "chevron.right") }.disabled(pageNumber >= doc.pageCount)

            if security.isActive {
                Label("Protected", systemImage: "lock.fill")
                    .font(.caption.bold()).foregroundStyle(palette.crimson)
            }
            if studio.pendingRedactionCount > 0 {
                Label("\(studio.pendingRedactionCount) redacted pending", systemImage: "eye.slash")
                    .font(.caption.bold()).foregroundStyle(.orange)
            }

            Spacer()
            Button { canvas.zoomOut(nil) } label: { Image(systemName: "minus.magnifyingglass") }
            Menu("\(Int((zoom * 100).rounded()))%") {
                Button("Fit Page") { canvas.autoScales = true }
                Button("Fit Width") {
                    guard let page = canvas.currentPage else { return }
                    let sheet = page.bounds(for: .cropBox)
                    canvas.autoScales = false
                    canvas.scaleFactor = max(1, canvas.bounds.width - 24) / max(1, page.rotation % 180 == 0 ? sheet.width : sheet.height)
                }
                Divider()
                ForEach([50, 75, 100, 125, 150, 200, 300], id: \.self) { pct in
                    Button("\(pct)%") { canvas.autoScales = false; canvas.scaleFactor = CGFloat(pct) / 100 }
                }
            }.fixedSize()
            Button { canvas.zoomIn(nil) } label: { Image(systemName: "plus.magnifyingglass") }
        }
        .buttonStyle(.plain)
        .font(.caption)
        .padding(.horizontal, 16)
        .frame(height: 34)
        .background(palette.raisedBg)
    }

    private var commandPaletteItems: [PDFCommandItem] {
        [
            PDFCommandItem(id: "edit-text", title: "Edit PDF Text", category: "Edit", icon: "character.cursor.ibeam", enabled: doc.allowsDocumentChanges) { mode = .edit; tool = .select },
            PDFCommandItem(id: "redact", title: "Redact Sensitive Content", category: "Redact a PDF", icon: "eye.slash.fill", enabled: doc.allowsDocumentChanges) { mode = .protect; tool = .redact },
            PDFCommandItem(id: "apply-redact", title: "Apply Pending Redactions (\(studio.pendingRedactionCount))", category: "Redact a PDF", icon: "checkmark.shield.fill", enabled: studio.pendingRedactionCount > 0) {
                if let n = try? studio.applyRedactions(), n > 0 { refresh() }
            },
            PDFCommandItem(id: "protect", title: "Protect with Password & Permissions…", category: "Security", icon: "lock.shield", enabled: true) { protectSheet = true },
            PDFCommandItem(id: "organize", title: "Organize Pages Card Grid", category: "Organize pages", icon: "square.grid.2x2", enabled: doc.allowsDocumentAssembly) { mode = .organize },
            PDFCommandItem(id: "rot-cw", title: "Rotate Page Clockwise", category: "Pages", icon: "rotate.right", enabled: doc.allowsDocumentAssembly) { changePage { studio.rotate($0, by: 90) } },
            PDFCommandItem(id: "rot-ccw", title: "Rotate Page Counter-Clockwise", category: "Pages", icon: "rotate.left", enabled: doc.allowsDocumentAssembly) { changePage { studio.rotate($0, by: -90) } },
            PDFCommandItem(id: "crop", title: "Crop Current Page", category: "Organize pages", icon: "crop", enabled: doc.allowsDocumentAssembly) { mode = .edit; tool = .crop },
            PDFCommandItem(id: "extract", title: "Extract Pages…", category: "Pages", icon: "scissors", enabled: doc.allowsCopying) { extracting = true },
            PDFCommandItem(id: "insert", title: "Insert Pages from File…", category: "Pages", icon: "doc.badge.plus", enabled: doc.allowsDocumentAssembly) { insertPDF() },
            PDFCommandItem(id: "numbers", title: "Headers, Footers & Bates Numbering…", category: "Pages", icon: "number.square", enabled: doc.allowsCommenting) { headerFooterSheet = true },
            PDFCommandItem(id: "sign", title: "Sign Document", category: "E-Sign", icon: "signature", enabled: doc.allowsCommenting) { mode = .eSign; if signature.isEmpty { capturing = true } else { tool = .sign } },
            PDFCommandItem(id: "stamp", title: "Add Review Stamp", category: "Annotate", icon: "seal.fill", enabled: doc.allowsCommenting) { mode = .annotate; tool = .stamp },
            PDFCommandItem(id: "ocr", title: "Scan & OCR Document", category: "Scan & OCR", icon: "text.viewfinder", enabled: doc.allowsDocumentChanges) { recognize(all: true) },
            PDFCommandItem(id: "export", title: "Export PDF to PNG / JPG / Word / Markdown…", category: "Convert", icon: "square.and.arrow.up", enabled: true) { exportSheet = true },
            PDFCommandItem(id: "meta", title: "Edit Document Properties & Metadata…", category: "Info", icon: "info.circle", enabled: true) { metadataSheet = true },
            PDFCommandItem(id: "twoup", title: "Two-Up Read Mode", category: "Read", icon: "book", enabled: true) { mode = .read; readLayout = .twoUp },
            PDFCommandItem(id: "theme", title: darkMode ? "Switch to Light Theme" : "Switch to Dark Theme", category: "View", icon: "circle.lefthalf.filled", enabled: true) { darkMode.toggle() },
            PDFCommandItem(id: "open", title: "Open Another PDF Tab…", category: "File", icon: "plus.rectangle.on.folder", enabled: true) { openAnotherPDF() },
            PDFCommandItem(id: "save", title: "Save / Compress / Flatten…", category: "File", icon: "square.and.arrow.down", enabled: true) { saveSheet = true },
        ]
    }

    // MARK: - Helpers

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
                    "Recognized \(count) lines. Click text to edit or use Find."
            } catch is CancellationError {}
            catch { self.error = error.localizedDescription }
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

private extension View {
    @ViewBuilder func colorInvert(active: Bool) -> some View {
        if active { self.colorInvert() } else { self }
    }
}

private struct PageStrip: NSViewRepresentable {
    let canvas: PDFView
    let bgColor: NSColor
    func makeNSView(context: Context) -> PDFThumbnailView {
        let strip = PDFThumbnailView()
        strip.pdfView = canvas
        strip.thumbnailSize = CGSize(width: 84, height: 108)
        strip.backgroundColor = bgColor
        return strip
    }
    func updateNSView(_ strip: PDFThumbnailView, context: Context) {
        if strip.pdfView !== canvas { strip.pdfView = canvas }
        strip.backgroundColor = bgColor
    }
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
    let stampTitle: String
    let stampColor: NSColor
    let bgColor: NSColor
    let readLayout: PDFReadLayout
    let highlightFields: Bool
    let busy: Bool
    let message: (String) -> Void

    func makeNSView(context: Context) -> StudioPDFView {
        if canvas.document !== studio.document {
            canvas.displayMode = .singlePageContinuous
            canvas.displayBox = .cropBox
            canvas.backgroundColor = bgColor
            canvas.minScaleFactor = 0.25
            canvas.maxScaleFactor = 6.0
            canvas.document = studio.document
            canvas.autoScales = true
        }
        return canvas
    }
    func updateNSView(_ view: StudioPDFView, context: Context) {
        view.input = self
        view.backgroundColor = bgColor
        view.minScaleFactor = 0.25
        view.maxScaleFactor = 6.0
        if view.document !== studio.document {
            view.displayBox = .cropBox
            view.document = studio.document
            view.autoScales = true
        }
        let targetMode: PDFDisplayMode = switch readLayout {
        case .continuous: .singlePageContinuous
        case .single: .singlePage
        case .twoUp: .twoUpContinuous
        }
        if view.displayMode != targetMode { view.displayMode = targetMode }
        if view.highlightWidgets != highlightFields {
            view.highlightWidgets = highlightFields
            view.applyWidgetHighlighting()
        }
    }
    static func dismantleNSView(_ view: StudioPDFView, coordinator: ()) {
        view.finishText(cancel: true)
        view.input = nil
    }
}

private final class StudioPDFView: PDFView, ObservableObject, NSTextFieldDelegate, NSTextViewDelegate {
    private var clickMonitor: Any?
    private var pinchMonitor: Any?
    private var clickStart: CGPoint?
    private var field: NSTextField?
    private var commitText: ((String) -> Void)?
    var highlightWidgets = false

    func applyWidgetHighlighting() {
        guard let doc = document else { return }
        for i in 0..<doc.pageCount {
            guard let p = doc.page(at: i) else { continue }
            for ann in p.annotations where ann.type == "Widget" {
                ann.backgroundColor = highlightWidgets ? NSColor.systemBlue.withAlphaComponent(0.14) : .clear
            }
        }
        documentView?.needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor); self.clickMonitor = nil }
        if let pinchMonitor { NSEvent.removeMonitor(pinchMonitor); self.pinchMonitor = nil }
        guard window != nil else { return }
        pinchMonitor = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] event in
            guard let self, let window = self.window, event.window === window,
                  !self.isHiddenOrHasHiddenAncestor else { return event }
            let localPt = self.convert(event.locationInWindow, from: nil)
            guard self.visibleRect.contains(localPt) else { return event }
            if event.magnification != 0 {
                self.applyPinch(magnification: event.magnification, locationInWindow: event.locationInWindow)
            }
            return nil
        }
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
    private func showOutline(_ rect: CGRect, on page: PDFPage, color: NSColor = .systemBlue) {
        outline.frame = convert(rect, from: page)
        outline.wantsLayer = true
        outline.layer?.borderColor = color.cgColor
        outline.layer?.borderWidth = 1.5
        if outline.superview == nil { addSubview(outline) }
    }

    override func scrollWheel(with event: NSEvent) {
        if let scroll = documentView?.enclosingScrollView { scroll.scrollWheel(with: event) }
        else { super.scrollWheel(with: event) }
    }

    override func magnify(with event: NSEvent) {
        applyPinch(magnification: event.magnification, locationInWindow: event.locationInWindow)
    }

    private func applyPinch(magnification: CGFloat, locationInWindow: CGPoint) {
        guard magnification != 0, input?.busy != true else { return }
        let localPt = convert(locationInWindow, from: nil)
        let targetPage = page(for: localPt, nearest: true)
        let anchorPagePt = targetPage.map { convert(localPt, to: $0) }

        autoScales = false
        let low = max(0.20, minScaleFactor)
        let high = max(6.0, maxScaleFactor)
        let next = min(high, max(low, scaleFactor * exp(magnification)))
        guard abs(next - scaleFactor) > 0.0005 else { return }
        scaleFactor = next

        if let targetPage, let anchorPagePt,
           let scroll = documentView?.enclosingScrollView,
           let docView = scroll.documentView {
            layoutDocumentView()
            let clip = scroll.contentView
            let cursorInDoc = docView.convert(localPt, from: self)
            let anchorInSelf = convert(anchorPagePt, from: targetPage)
            let anchorInDoc = docView.convert(anchorInSelf, from: self)
            var origin = clip.bounds.origin
            origin.x += anchorInDoc.x - cursorInDoc.x
            origin.y += anchorInDoc.y - cursorInDoc.y
            let docRect = docView.frame
            let maxX = max(docRect.minX, docRect.maxX - clip.bounds.width)
            let maxY = max(docRect.minY, docRect.maxY - clip.bounds.height)
            origin.x = min(maxX, max(docRect.minX, origin.x))
            origin.y = min(maxY, max(docRect.minY, origin.y))
            clip.scroll(to: origin)
            scroll.reflectScrolledClipView(clip)
        }
        NotificationCenter.default.post(name: .PDFViewScaleChanged, object: self)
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
    private var panStartOrigin = CGPoint.zero
    private var panStartPoint = CGPoint.zero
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
        if input.tool == .pan {
            panStartPoint = event.locationInWindow
            panStartOrigin = documentView?.enclosingScrollView?.contentView.bounds.origin ?? .zero
            return
        }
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
        if input?.tool == .pan, let scroll = documentView?.enclosingScrollView {
            let dx = event.locationInWindow.x - panStartPoint.x
            let dy = event.locationInWindow.y - panStartPoint.y
            scroll.contentView.scroll(to: CGPoint(x: max(0, panStartOrigin.x - dx), y: max(0, panStartOrigin.y + dy)))
            scroll.reflectScrolledClipView(scroll.contentView)
            return
        }
        guard let page = drawingPage, let start = points.first, let input else {
            if input?.tool == .select { super.mouseDragged(with: event) }
            return
        }
        let p = pagePoint(event, on: page)
        if input.tool.markupKind != nil {
            setCurrentSelection(markupSelection(event, start: start, page: page), animate: false)
            return
        }
        if input.tool == .image || input.tool == .cell || input.tool == .redact || input.tool == .crop || (input.tool == .region && selectingRegion) {
            let r = CGRect(origin: start, size: .zero).union(CGRect(origin: p, size: .zero))
            showOutline(r, on: page, color: input.tool == .redact ? .systemRed : .systemBlue)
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
        if input?.tool == .pan { return }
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
        if input.tool == .image || input.tool == .cell || input.tool == .redact || input.tool == .crop || (input.tool == .region && selectingRegion) {
            let rect = CGRect(origin: start, size: .zero).union(CGRect(origin: end, size: .zero))
            outline.removeFromSuperview()
            guard rect.width > 3, rect.height > 3 else { return }
            if input.tool == .image, let image = input.image {
                do {
                    try input.studio.placeImage(image, on: page, in: rect)
                    layoutDocumentView()
                } catch { input.message(error.localizedDescription) }
            } else if input.tool == .redact {
                input.studio.markRedaction(bounds: rect, on: page)
            } else if input.tool == .crop {
                input.studio.crop(page, to: rect)
                layoutDocumentView()
            } else if input.tool == .cell {
                let field = PDFAnnotation(bounds: rect, forType: .widget, withProperties: nil)
                field.widgetFieldType = .text
                field.fieldName = UUID().uuidString
                field.font = .systemFont(ofSize: min(13, rect.height * 0.7))
                field.isMultiline = rect.height > 30
                field.backgroundColor = highlightWidgets ? NSColor.systemBlue.withAlphaComponent(0.14) : .clear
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
        case .select, .pan, .move, .erase, .highlight, .strike, .underline, .region, .cell, .image, .redact, .crop: return nil
        case .stamp:
            return PDFStudio.makeStamp(title: input.stampTitle, color: input.stampColor, at: start, on: page)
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
                note.userName = NSFullUserName()
                note.modificationDate = Date()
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
    @Binding var savedSignatures: [PDFStudio.SignaturePreset]
    let accept: ([[CGPoint]], Bool) -> Void
    @State private var importError: String?
    @Environment(\.dismiss) private var dismiss
    @State private var strokes: [[CGPoint]] = []
    @State private var current: [CGPoint] = []
    @State private var saveName = ""
    @State private var saveToVault = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Your signature").font(.title2.bold())
                Spacer()
                Button("Import Image…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.image]
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    do {
                        let lines = try PDFStudio.signatureLines(ImageEngine.decodeCGImage(at: url))
                        persistIfNeeded(lines: lines, imported: true)
                        accept(lines, true)
                        dismiss()
                    } catch { importError = error.localizedDescription }
                }
            }
            if !savedSignatures.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(savedSignatures) { preset in
                            Button(preset.name) {
                                accept(preset.strokes, preset.imported)
                                dismiss()
                            }.buttonStyle(.bordered).controlSize(.small)
                        }
                    }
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
                Toggle("Save to vault", isOn: $saveToVault)
                if saveToVault {
                    TextField("Name (e.g. Initials)", text: $saveName).textFieldStyle(.roundedBorder).frame(width: 160)
                }
            }
            HStack {
                Button("Undo stroke") { _ = strokes.popLast() }.disabled(strokes.isEmpty)
                Button("Clear") { strokes = [] }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Use signature") {
                    persistIfNeeded(lines: strokes, imported: false)
                    accept(strokes, false)
                    dismiss()
                }.disabled(strokes.isEmpty).keyboardShortcut(.defaultAction)
            }
        }.padding(24)
    }

    private func persistIfNeeded(lines: [[CGPoint]], imported: Bool) {
        guard saveToVault, !lines.isEmpty else { return }
        let label = saveName.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = label.isEmpty ? "Signature \(savedSignatures.count + 1)" : label
        savedSignatures.insert(PDFStudio.SignaturePreset(name: title, strokes: lines, imported: imported), at: 0)
        PDFStudio.saveSignaturePresets(savedSignatures)
    }
}
