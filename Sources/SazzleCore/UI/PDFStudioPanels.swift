import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct PDFSaveSheet: View {
    let studio: PDFStudio
    let toDownloads: Bool
    let saved: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var optimize = false
    @State private var data: Data?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Save PDF", systemImage: "doc.badge.arrow.up").font(.title2.bold())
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
            Text("Text stays searchable. Lossless compression runs automatically. New fonts and annotations can increase file size.")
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
        }.padding(24).frame(width: 480)
        .task(id: optimize) {
            data = nil
            problem = nil
            await Task.yield()
            guard !Task.isCancelled else { return }
            do { data = try studio.exportData(optimizeImages: optimize) }
            catch { problem = error.localizedDescription }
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

struct PDFReviewPanel: View {
    @ObservedObject var studio: PDFStudio
    let canvas: PDFView
    let ink: NSColor
    @State private var filter = ""

    private var marks: [PDFAnnotation] {
        (0..<studio.document.pageCount).compactMap { studio.document.page(at: $0) }
            .flatMap { $0.annotations }.filter { mark in
                guard let type = mark.type, ["Text", "FreeText", "Highlight", "Underline", "StrikeOut", "Square", "Circle", "Ink", "Line"].contains(type) else { return false }
                return filter.isEmpty || type.localizedCaseInsensitiveContains(filter) ||
                    (mark.contents ?? "").localizedCaseInsensitiveContains(filter)
            }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Annotations").font(.headline)
            TextField("Filter notes or type", text: $filter).textFieldStyle(.roundedBorder)
            let items = marks
            if items.isEmpty { Text("No matching annotations").foregroundStyle(.secondary) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(items, id: \.self) { mark in
                        if let page = mark.page {
                            VStack(alignment: .leading, spacing: 5) {
                                Button {
                                    canvas.go(to: mark.bounds.insetBy(dx: -12, dy: -12), on: page)
                                } label: {
                                    HStack {
                                        Circle().fill(Color(nsColor: mark.color)).frame(width: 9, height: 9)
                                        Text(mark.type ?? "Mark").bold()
                                        Spacer()
                                        Text("p. \(studio.document.index(for: page) + 1)").foregroundStyle(.secondary)
                                    }
                                }.buttonStyle(.plain)
                                if let note = mark.contents, !note.isEmpty { Text(note).lineLimit(4) }
                                HStack {
                                    Button("Apply color") {
                                        studio.recolor(mark, using: ink)
                                        canvas.documentView?.needsDisplay = true
                                    }
                                    Spacer()
                                    Button { studio.remove(mark, from: page) } label: { Image(systemName: "trash") }
                                }.controlSize(.small).disabled(!studio.document.allowsCommenting)
                            }.padding(9).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
        }.padding(12).frame(width: 222)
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
