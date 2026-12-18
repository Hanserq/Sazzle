import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct PDFStudioPalette {
    let dark: Bool

    var shellBg: Color { dark ? Color(red: 0.071, green: 0.075, blue: 0.086) : Color(red: 0.949, green: 0.945, blue: 0.933) }       // #121316 / #F2F1EE
    var raisedBg: Color { dark ? Color(red: 0.094, green: 0.098, blue: 0.114) : Color(red: 0.980, green: 0.976, blue: 0.969) }     // #18191D / #FAF9F7
    var sunkenBg: Color { dark ? Color(red: 0.039, green: 0.043, blue: 0.051) : Color(red: 0.894, green: 0.890, blue: 0.875) }     // #0A0B0D / #E4E3DF
    var cardBg: Color { dark ? Color.white.opacity(0.055) : Color.black.opacity(0.045) }
    var textPrimary: Color { dark ? Color(red: 0.949, green: 0.945, blue: 0.933) : Color(red: 0.063, green: 0.063, blue: 0.078) }
    var textMuted: Color { dark ? Color(red: 0.949, green: 0.945, blue: 0.933).opacity(0.62) : Color(red: 0.063, green: 0.063, blue: 0.078).opacity(0.60) }
    var hairline: Color { dark ? Color.white.opacity(0.11) : Color.black.opacity(0.12) }
    var canvasBg: NSColor { dark ? NSColor(calibratedRed: 0.065, green: 0.068, blue: 0.078, alpha: 1) : NSColor(calibratedRed: 0.885, green: 0.882, blue: 0.868, alpha: 1) }

    // Brand & interactive accents (PdfCraft #F23A62 crimson + #2D81FF interactive blue)
    var crimson: Color { Color(red: 0.949, green: 0.227, blue: 0.384) }
    var blue: Color { dark ? Color(red: 0.357, green: 0.608, blue: 1.0) : Color(red: 0.176, green: 0.506, blue: 1.0) }
    var bannerBg: Color { dark ? Color(red: 0.176, green: 0.506, blue: 1.0).opacity(0.18) : Color(red: 0.176, green: 0.506, blue: 1.0).opacity(0.11) }
}

enum PDFRightTab: String, CaseIterable {
    case comments = "Comments"
    case outline = "Bookmarks"
    case fields = "Forms & Sig"
    case info = "Info"

    var icon: String {
        switch self {
        case .comments: return "text.bubble"
        case .outline: return "bookmark"
        case .fields: return "rectangle.and.pencil.and.ellipsis"
        case .info: return "info.circle"
        }
    }
}

struct PDFSaveSheet: View {
    let studio: PDFStudio
    let toDownloads: Bool
    @Binding var security: PDFStudio.SecurityOptions
    let saved: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var optimize = false
    @State private var flatten = false
    @State private var protectEnabled = false
    @State private var data: Data?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Save PDF", systemImage: "doc.badge.arrow.up").font(.title2.bold())
                Spacer()
                if studio.pendingRedactionCount > 0 {
                    Label("\(studio.pendingRedactionCount) unapplied redactions", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.bold())
                        .foregroundStyle(.orange)
                }
            }
            Text(studio.source.path).lineLimit(2).truncationMode(.middle).foregroundStyle(.secondary)
            HStack {
                Text("Original").foregroundStyle(.secondary)
                Text(size(studio.originalSize))
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                if let data { Text(size(data.count)).bold() }
                else { ProgressView().controlSize(.small) }
            }.monospacedDigit()
            Divider()
            Toggle("Reduce image quality for screens", isOn: $optimize)
            Toggle("Flatten annotations & form fields into pages", isOn: $flatten)
            Toggle("Protect output with password", isOn: $protectEnabled)
                .onChange(of: protectEnabled) { _, on in
                    if !on {
                        security.userPassword = ""
                        security.ownerPassword = ""
                    }
                }
            if protectEnabled {
                VStack(alignment: .leading, spacing: 8) {
                    SecureField("Open password (required to view)", text: $security.userPassword)
                        .textFieldStyle(.roundedBorder)
                    SecureField("Permissions password (optional)", text: $security.ownerPassword)
                        .textFieldStyle(.roundedBorder)
                    HStack(spacing: 14) {
                        Toggle("Allow print", isOn: $security.allowPrinting)
                        Toggle("Allow copy", isOn: $security.allowCopying)
                        Toggle("Allow edit", isOn: $security.allowEditing)
                    }.controlSize(.small)
                }
                .padding(10)
                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            }
            Text("Text stays searchable. Lossless stream compression runs automatically.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let problem { Text(problem).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save to Original") {
                    guard let data else { return }
                    do {
                        try studio.saveOriginal(data)
                        saved(studio.source)
                    } catch { problem = error.localizedDescription }
                }.disabled(data == nil).help("Replace the original PDF with this version")
                Button("Save as New File…") { saveAs() }
                    .disabled(data == nil).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 500)
        .onAppear { protectEnabled = security.isActive }
        .task(id: "\(optimize)-\(flatten)-\(protectEnabled)-\(security.userPassword)-\(security.ownerPassword)-\(security.allowPrinting)-\(security.allowCopying)-\(security.allowEditing)") {
            data = nil
            problem = nil
            await Task.yield()
            guard !Task.isCancelled else { return }
            do {
                let sec = (protectEnabled && security.isActive) ? security : nil
                data = try studio.exportData(optimizeImages: optimize, flattenAnnotations: flatten, security: sec)
            } catch { problem = error.localizedDescription }
        }
    }

    private func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private func saveAs() {
        guard let data else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.directoryURL = toDownloads ? AppPaths.downloadsDir : studio.source.deletingLastPathComponent()
        panel.nameFieldStringValue = studio.source.deletingPathExtension().lastPathComponent + " edited.pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard url.resolvingSymlinksInPath().standardizedFileURL != studio.source.resolvingSymlinksInPath().standardizedFileURL else {
            problem = "Pick a new filename or choose Save to Original."
            return
        }
        do {
            try data.write(to: url, options: .withoutOverwriting)
            saved(url)
        } catch { problem = error.localizedDescription }
    }
}

struct PDFProtectSheet: View {
    @Binding var security: PDFStudio.SecurityOptions
    let onApply: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Protect PDF", systemImage: "lock.shield").font(.title2.bold())
            Text("Encryption applies when saving this document via Save…")
                .font(.callout).foregroundStyle(.secondary)
            SecureField("Document open password (optional)", text: $security.userPassword)
                .textFieldStyle(.roundedBorder)
            SecureField("Permissions owner password (required if restricting)", text: $security.ownerPassword)
                .textFieldStyle(.roundedBorder)
            Divider()
            Toggle("Allow printing", isOn: $security.allowPrinting)
            Toggle("Allow copying text & images", isOn: $security.allowCopying)
            Toggle("Allow editing & annotations", isOn: $security.allowEditing)
            HStack {
                if security.isActive {
                    Button("Clear Protection", role: .destructive) {
                        security = PDFStudio.SecurityOptions()
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Protection") {
                    onApply()
                    dismiss()
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 440)
    }
}

struct PDFHeaderFooterSheet: View {
    let pageCount: Int
    let onApply: (_ left: String, _ center: String, _ right: String, _ batesPrefix: String, _ start: Int, _ isHeader: Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var isHeader = false
    @State private var left = ""
    @State private var center = "Page {page} of {total}"
    @State private var right = ""
    @State private var batesPrefix = ""
    @State private var startNumber = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Headers, Footers & Bates", systemImage: "number.square").font(.title2.bold())
            Picker("Placement", selection: $isHeader) {
                Text("Footer").tag(false)
                Text("Header").tag(true)
            }.pickerStyle(.segmented)
            HStack {
                TextField("Left", text: $left).textFieldStyle(.roundedBorder)
                TextField("Center", text: $center).textFieldStyle(.roundedBorder)
                TextField("Right", text: $right).textFieldStyle(.roundedBorder)
            }
            HStack {
                TextField("Bates prefix (e.g. DOC-)", text: $batesPrefix).textFieldStyle(.roundedBorder)
                TextField("Start #", value: $startNumber, format: .number).textFieldStyle(.roundedBorder).frame(width: 80)
            }
            Text("Tokens: {page}, {total}, {bates} across \(pageCount) pages.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply to All Pages") {
                    onApply(left, center, right, batesPrefix, startNumber, isHeader)
                    dismiss()
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 460)
    }
}

struct PDFMetadataSheet: View {
    @ObservedObject var studio: PDFStudio
    @Environment(\.dismiss) private var dismiss
    @State private var meta = PDFStudio.DocumentMetadata(title: "", author: "", subject: "", keywords: "")

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Document Properties", systemImage: "info.circle").font(.title2.bold())
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow { Text("Title").foregroundStyle(.secondary); TextField("Title", text: $meta.title).textFieldStyle(.roundedBorder) }
                GridRow { Text("Author").foregroundStyle(.secondary); TextField("Author", text: $meta.author).textFieldStyle(.roundedBorder) }
                GridRow { Text("Subject").foregroundStyle(.secondary); TextField("Subject", text: $meta.subject).textFieldStyle(.roundedBorder) }
                GridRow { Text("Keywords").foregroundStyle(.secondary); TextField("comma-separated", text: $meta.keywords).textFieldStyle(.roundedBorder) }
            }
            Divider()
            HStack(spacing: 16) {
                Text("Pages: \(studio.document.pageCount)")
                Text("Print: \(studio.document.allowsPrinting ? "Yes" : "No")")
                Text("Copy: \(studio.document.allowsCopying ? "Yes" : "No")")
                Text("Edit: \(studio.document.allowsDocumentChanges ? "Yes" : "No")")
            }.font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    studio.updateMetadata(meta)
                    dismiss()
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 450)
        .onAppear { meta = studio.metadata }
    }
}

struct PDFExportSheet: View {
    let studio: PDFStudio
    let toDownloads: Bool
    let onExported: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var format = "png"
    @State private var busy = false
    @State private var problem: String?

    private let formats: [(id: String, title: String, sub: String)] = [
        ("png", "PNG Images", "Render every page as crisp PNG"),
        ("jpg", "JPG Images", "Render every page as compact JPG"),
        ("docx", "Word Document (.docx)", "Extract text blocks into editable Word"),
        ("txt", "Plain Text (.txt)", "Export full document text"),
        ("md", "Markdown (.md)", "Export structured Markdown"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Export PDF As…", systemImage: "square.and.arrow.up").font(.title2.bold())
            ForEach(formats, id: \.id) { item in
                Button {
                    format = item.id
                } label: {
                    HStack {
                        Image(systemName: format == item.id ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(format == item.id ? Color.accentColor : .secondary)
                        VStack(alignment: .leading) {
                            Text(item.title).fontWeight(.semibold)
                            Text(item.sub).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }.padding(10).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain)
            }
            if let problem { Text(problem).foregroundStyle(.orange).font(.callout) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(busy ? "Exporting…" : "Export…") { runExport() }
                    .buttonStyle(.borderedProminent).disabled(busy)
            }
        }.padding(24).frame(width: 420)
    }

    private func runExport() {
        busy = true
        problem = nil
        Task {
            do {
                let data = try studio.exportData()
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
                try data.write(to: tmp, options: .atomic)
                defer { try? FileManager.default.removeItem(at: tmp) }
                let folder = toDownloads ? AppPaths.downloadsDir : studio.source.deletingLastPathComponent()
                let item: ConvertedItem
                if format == "png" || format == "jpg" {
                    item = try PDFEngine.pdfToImages(input: tmp, targetExt: format, outDir: folder, options: .default) { _, _ in }
                } else {
                    item = try OfficeDataEngine.convert(input: tmp, target: format, outDir: folder, options: .default, typstPath: nil) { _, _ in }
                }
                let outURL = URL(fileURLWithPath: item.path)
                await MainActor.run {
                    busy = false
                    onExported(outURL)
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    busy = false
                    problem = error.localizedDescription
                }
            }
        }
    }
}

struct PDFCommandItem: Identifiable {
    let id: String
    let title: String
    let category: String
    let icon: String
    let enabled: Bool
    let action: () -> Void
}

struct PDFCommandPalette: View {
    let items: [PDFCommandItem]
    let palette: PDFStudioPalette
    @Binding var isPresented: Bool
    @State private var query = ""
    @FocusState private var focused: Bool

    private var filtered: [PDFCommandItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return items }
        return items.filter { $0.title.lowercased().contains(q) || $0.category.lowercased().contains(q) }
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .contentShape(Rectangle())
                .onTapGesture { isPresented = false }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(palette.textMuted)
                    TextField("Find tools and commands…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .focused($focused)
                        .onSubmit {
                            if let first = filtered.first(where: \.enabled) {
                                isPresented = false
                                first.action()
                            }
                        }
                    Button("Esc") { isPresented = false }
                        .buttonStyle(.plain)
                        .font(.caption.monospaced())
                        .foregroundStyle(palette.textMuted)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                Divider().overlay(palette.hairline)
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(filtered) { item in
                            Button {
                                guard item.enabled else { return }
                                isPresented = false
                                item.action()
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: item.icon)
                                        .frame(width: 20)
                                        .foregroundStyle(item.enabled ? palette.blue : palette.textMuted)
                                    Text(item.title)
                                        .foregroundStyle(item.enabled ? palette.textPrimary : palette.textMuted)
                                    Spacer()
                                    Text(item.category)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(palette.textMuted)
                                }
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(!item.enabled)
                        }
                    }.padding(6)
                }.frame(maxHeight: 340)
            }
            .frame(width: 520)
            .background(palette.raisedBg, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(palette.hairline, lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
        }
        .onAppear { focused = true }
        .onExitCommand { isPresented = false }
    }
}

struct PDFRightInspectorPanel: View {
    @ObservedObject var studio: PDFStudio
    let canvas: PDFView
    let ink: NSColor
    let palette: PDFStudioPalette
    @Binding var tab: PDFRightTab
    let currentPageIndex: Int
    let savedSignatures: [PDFStudio.SignaturePreset]
    let onSelectSignature: (PDFStudio.SignaturePreset) -> Void
    let onDeleteSignature: (UUID) -> Void
    let onNewSignature: () -> Void
    let onOpenMetadata: () -> Void
    let onOpenProtect: () -> Void
    let onClose: () -> Void

    @State private var filter = ""
    @State private var statusFilter: PDFStudio.ReviewStatus? = nil
    @State private var editingMark: PDFAnnotation?
    @State private var editingText = ""
    @State private var editingStatus: PDFStudio.ReviewStatus = .none
    @State private var bookmarkTitle = ""

    private var marks: [PDFAnnotation] {
        (0..<studio.document.pageCount).compactMap { studio.document.page(at: $0) }
            .flatMap { $0.annotations }.filter { mark in
                guard let type = mark.type,
                      ["Text", "FreeText", "Highlight", "Underline", "StrikeOut", "Square", "Circle", "Ink", "Line"].contains(type) else { return false }
                let statusMatch = statusFilter == nil || PDFStudio.reviewStatus(of: mark) == statusFilter
                let textMatch = filter.isEmpty || type.localizedCaseInsensitiveContains(filter)
                    || (mark.contents ?? "").localizedCaseInsensitiveContains(filter)
                return statusMatch && textMatch
            }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(tab.rawValue).font(.system(size: 13, weight: .bold))
                if tab == .comments && !marks.isEmpty {
                    Text("\(marks.count)").font(.caption.monospacedDigit())
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(palette.blue.opacity(0.2), in: Capsule())
                }
                Spacer()
                Button { onClose() } label: { Image(systemName: "xmark").font(.caption) }.buttonStyle(.plain)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            Divider().overlay(palette.hairline)

            switch tab {
            case .comments:
                commentsBody
            case .outline:
                outlineBody
            case .fields:
                fieldsAndSigsBody
            case .info:
                infoBody
            }
        }
        .frame(width: 248)
        .background(palette.raisedBg)
    }

    private var commentsBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Filter notes or type", text: $filter).textFieldStyle(.roundedBorder)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    filterChip(title: "All", active: statusFilter == nil) { statusFilter = nil }
                    ForEach(PDFStudio.ReviewStatus.allCases.filter { $0 != .none }, id: \.self) { st in
                        filterChip(title: st.rawValue, active: statusFilter == st) { statusFilter = st }
                    }
                }
            }
            let items = marks
            if items.isEmpty {
                Text("No matching annotations").font(.callout).foregroundStyle(palette.textMuted)
                    .frame(maxWidth: .infinity, alignment: .center).padding(.top, 24)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(items, id: \.self) { mark in
                        if let page = mark.page {
                            let isRedact = mark.contents == PDFStudio.redactionTag
                            let status = PDFStudio.reviewStatus(of: mark)
                            VStack(alignment: .leading, spacing: 6) {
                                Button {
                                    canvas.go(to: mark.bounds.insetBy(dx: -16, dy: -16), on: page)
                                } label: {
                                    HStack {
                                        Circle().fill(Color(nsColor: mark.color)).frame(width: 9, height: 9)
                                        Text(isRedact ? "Redaction" : (mark.userName ?? mark.type ?? "Mark")).bold().font(.caption)
                                        Spacer()
                                        if status != .none {
                                            Text(status.rawValue).font(.system(size: 9, weight: .bold))
                                                .padding(.horizontal, 5).padding(.vertical, 1)
                                                .background(palette.blue.opacity(0.22), in: Capsule())
                                        }
                                        Text("p.\(studio.document.index(for: page) + 1)").font(.caption).foregroundStyle(palette.textMuted)
                                    }
                                }.buttonStyle(.plain)

                                if editingMark === mark {
                                    TextField("Note", text: $editingText).textFieldStyle(.roundedBorder)
                                    Picker("Status", selection: $editingStatus) {
                                        ForEach(PDFStudio.ReviewStatus.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                                    }.labelsHidden().controlSize(.mini)
                                    HStack {
                                        Button("Cancel") { editingMark = nil }
                                        Spacer()
                                        Button("Save") {
                                            studio.updateAnnotation(mark, contents: editingText, status: editingStatus)
                                            editingMark = nil
                                        }.buttonStyle(.borderedProminent)
                                    }.controlSize(.mini)
                                } else if let note = mark.contents, !note.isEmpty, !isRedact {
                                    Text(note).font(.caption).lineLimit(4)
                                }

                                HStack(spacing: 8) {
                                    if !isRedact {
                                        Button("Reply/Edit") {
                                            editingMark = mark
                                            editingStatus = status
                                            editingText = (mark.contents ?? "").replacingOccurrences(of: #"^\[(Accepted|Rejected|Resolved)\]\s*"#, with: "", options: .regularExpression)
                                        }
                                        Button("Color") {
                                            studio.recolor(mark, using: ink)
                                            canvas.documentView?.needsDisplay = true
                                        }
                                    }
                                    Spacer()
                                    Button { studio.remove(mark, from: page) } label: { Image(systemName: "trash") }
                                }.font(.caption2).buttonStyle(.bordered).controlSize(.mini).disabled(!studio.document.allowsCommenting)
                            }
                            .padding(9)
                            .background(palette.cardBg, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(palette.hairline, lineWidth: 0.7))
                        }
                    }
                }
            }
        }.padding(10)
    }

    private func filterChip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(active ? palette.blue.opacity(0.24) : palette.cardBg, in: Capsule())
                .foregroundStyle(active ? palette.blue : palette.textMuted)
        }.buttonStyle(.plain)
    }

    private var outlineBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                TextField("Bookmark page \(currentPageIndex + 1)", text: $bookmarkTitle).textFieldStyle(.roundedBorder)
                Button("Add") {
                    studio.addBookmark(title: bookmarkTitle.isEmpty ? "Page \(currentPageIndex + 1)" : bookmarkTitle, pageIndex: currentPageIndex)
                    bookmarkTitle = ""
                }.controlSize(.small)
            }
            let items = studio.outlineItems()
            if items.isEmpty {
                Text("No bookmarks in this PDF").font(.callout).foregroundStyle(palette.textMuted)
                    .frame(maxWidth: .infinity, alignment: .center).padding(.top, 24)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(items) { item in
                            Button {
                                if let dest = item.destination { canvas.go(to: dest) }
                                else if let p = studio.document.page(at: item.pageIndex) { canvas.go(to: p) }
                            } label: {
                                HStack {
                                    Text(item.title).lineLimit(1).padding(.leading, CGFloat(min(item.level, 4) * 10))
                                    Spacer()
                                    Text("p.\(item.pageIndex + 1)").font(.caption).foregroundStyle(palette.textMuted)
                                }.padding(.horizontal, 8).padding(.vertical, 6)
                                .background(palette.cardBg, in: RoundedRectangle(cornerRadius: 6))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }.padding(10)
    }

    private var fieldsAndSigsBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("SAVED SIGNATURES").font(.system(size: 10, weight: .bold)).foregroundStyle(palette.textMuted)
                    Spacer()
                    Button("+ New") { onNewSignature() }.controlSize(.mini)
                }
                if savedSignatures.isEmpty {
                    Text("Draw or import a signature once to save it here.").font(.caption).foregroundStyle(palette.textMuted)
                } else {
                    ForEach(savedSignatures) { preset in
                        HStack {
                            Button(preset.name) { onSelectSignature(preset) }.buttonStyle(.plain).font(.caption.bold())
                            Spacer()
                            Button { onDeleteSignature(preset.id) } label: { Image(systemName: "trash").font(.caption) }.buttonStyle(.plain)
                        }.padding(8).background(palette.cardBg, in: RoundedRectangle(cornerRadius: 7))
                    }
                }
                Divider().overlay(palette.hairline)
                Text("FORM FIELDS (\(studio.interactiveFieldCount))").font(.system(size: 10, weight: .bold)).foregroundStyle(palette.textMuted)
                ForEach(0..<studio.document.pageCount, id: \.self) { idx in
                    if let page = studio.document.page(at: idx) {
                        let widgets = page.annotations.filter { $0.type == "Widget" }
                        ForEach(widgets, id: \.self) { w in
                            Button {
                                canvas.go(to: w.bounds.insetBy(dx: -24, dy: -24), on: page)
                            } label: {
                                HStack {
                                    Image(systemName: "rectangle.and.pencil.and.ellipsis").foregroundStyle(palette.blue)
                                    Text((w.widgetStringValue ?? "").isEmpty ? "Empty field" : (w.widgetStringValue ?? ""))
                                        .font(.caption).lineLimit(1)
                                    Spacer()
                                    Text("p.\(idx + 1)").font(.caption2).foregroundStyle(palette.textMuted)
                                }.padding(7).background(palette.cardBg, in: RoundedRectangle(cornerRadius: 7))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.padding(10)
        }
    }

    private var infoBody: some View {
        let m = studio.metadata
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                infoRow("File", studio.source.lastPathComponent)
                infoRow("Pages", "\(studio.document.pageCount)")
                infoRow("Original Size", ByteCountFormatter.string(fromByteCount: Int64(studio.originalSize), countStyle: .file))
                infoRow("Title", m.title.isEmpty ? "—" : m.title)
                infoRow("Author", m.author.isEmpty ? "—" : m.author)
                infoRow("Subject", m.subject.isEmpty ? "—" : m.subject)
                Divider().overlay(palette.hairline)
                Button("Edit Metadata…") { onOpenMetadata() }.buttonStyle(.bordered).frame(maxWidth: .infinity)
                Button("Protect with Password…") { onOpenProtect() }.buttonStyle(.bordered).frame(maxWidth: .infinity)
            }.padding(12)
        }
    }

    private func infoRow(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(k.uppercased()).font(.system(size: 9.5, weight: .bold)).foregroundStyle(palette.textMuted)
            Text(v).font(.caption).textSelection(.enabled)
        }
    }
}

struct PDFOrganizeGridView: View {
    @ObservedObject var studio: PDFStudio
    let palette: PDFStudioPalette
    let onSelectPageAndClose: (Int) -> Void
    let onInsertPDF: () -> Void
    let onExtract: () -> Void

    @State private var selected = Set<Int>()

    private var selectedSorted: [Int] { selected.sorted() }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("\(selected.count) selected").font(.caption.bold())
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(palette.blue.opacity(0.18), in: Capsule())
                Button("All") { selected = Set(0..<studio.document.pageCount) }
                Button("None") { selected.removeAll() }
                Divider().frame(height: 16)
                Button {
                    let targets = selected.isEmpty ? Array(0..<studio.document.pageCount) : selectedSorted
                    studio.rotatePages(at: targets, by: -90)
                } label: { Label("Rotate Left", systemImage: "rotate.left") }
                Button {
                    let targets = selected.isEmpty ? Array(0..<studio.document.pageCount) : selectedSorted
                    studio.rotatePages(at: targets, by: 90)
                } label: { Label("Rotate Right", systemImage: "rotate.right") }
                Button {
                    guard !selectedSorted.isEmpty else { return }
                    studio.duplicatePages(at: selectedSorted)
                    selected.removeAll()
                } label: { Label("Duplicate", systemImage: "plus.square.on.square") }.disabled(selected.isEmpty)
                Button {
                    if let first = selectedSorted.first, first > 0 {
                        studio.movePage(first, to: first - 1)
                        selected = [first - 1]
                    }
                } label: { Image(systemName: "chevron.left") }.disabled(selectedSorted.count != 1 || selectedSorted[0] <= 0)
                Button {
                    if let first = selectedSorted.first, first + 1 < studio.document.pageCount {
                        studio.movePage(first, to: first + 1)
                        selected = [first + 1]
                    }
                } label: { Image(systemName: "chevron.right") }.disabled(selectedSorted.count != 1 || selectedSorted[0] >= studio.document.pageCount - 1)
                Button {
                    let page = PDFPage()
                    if let sz = studio.document.page(at: 0)?.bounds(for: .mediaBox) { page.setBounds(sz, for: .mediaBox) }
                    studio.insert([page], at: (selectedSorted.last ?? studio.document.pageCount - 1) + 1)
                } label: { Label("Blank", systemImage: "doc.badge.plus") }
                Button("Insert PDF…") { onInsertPDF() }
                Button("Extract…") { onExtract() }
                Button(role: .destructive) {
                    studio.deletePages(at: selectedSorted)
                    selected.removeAll()
                } label: { Label("Delete", systemImage: "trash") }
                .disabled(selected.isEmpty || studio.document.pageCount - selected.count < 1)
                Spacer()
                Button("Close Organizer") { onSelectPageAndClose(selectedSorted.first ?? 0) }
                    .buttonStyle(.borderedProminent)
            }
            .buttonStyle(.bordered).controlSize(.small)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(palette.raisedBg)
            Divider().overlay(palette.hairline)

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 155, maximum: 190), spacing: 18)], spacing: 18) {
                    ForEach(0..<studio.document.pageCount, id: \.self) { index in
                        let isSel = selected.contains(index)
                        if let page = studio.document.page(at: index) {
                            VStack(spacing: 8) {
                                Image(nsImage: page.thumbnail(of: NSSize(width: 240, height: 310), for: .cropBox))
                                    .resizable().aspectRatio(contentMode: .fit)
                                    .frame(height: 195)
                                    .background(Color.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .shadow(color: .black.opacity(0.28), radius: 6, y: 3)
                                HStack {
                                    Text("Page \(index + 1)").font(.caption.bold().monospacedDigit())
                                    Spacer()
                                    if page.rotation != 0 {
                                        Text("\(page.rotation)°").font(.caption2).foregroundStyle(palette.textMuted)
                                    }
                                    Image(systemName: isSel ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(isSel ? palette.blue : palette.textMuted)
                                }
                            }
                            .padding(10)
                            .background(isSel ? palette.blue.opacity(0.16) : palette.cardBg, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(isSel ? palette.blue : palette.hairline, lineWidth: isSel ? 2 : 1))
                            .onTapGesture(count: 2) { onSelectPageAndClose(index) }
                            .onTapGesture {
                                if isSel { selected.remove(index) } else { selected.insert(index) }
                            }
                        }
                    }
                }.padding(22)
            }
        }.background(palette.sunkenBg)
    }
}

struct PDFExtractSheet: View {
    let studio: PDFStudio
    @State var first: Int
    @State var last: Int
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Extract pages").font(.title2.bold())
            HStack {
                Text("From")
                TextField("First", value: $first, format: .number).frame(width: 65)
                Text("through")
                TextField("Last", value: $last, format: .number).frame(width: 65)
                Text("of \(studio.document.pageCount)")
            }
            Text("Save this range as a separate PDF. All pages stay in the current document.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let problem { Text(problem).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Extract…") {
                    guard first > 0, last >= first, last <= studio.document.pageCount else {
                        problem = "Enter a valid page range."
                        return
                    }
                    let panel = NSSavePanel()
                    panel.allowedContentTypes = [.pdf]
                    panel.nameFieldStringValue = studio.source.deletingPathExtension().lastPathComponent + " \(first)-\(last).pdf"
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    do {
                        try studio.extract(first...last).write(to: url, options: .withoutOverwriting)
                        dismiss()
                    } catch { problem = error.localizedDescription }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 380)
    }
}
