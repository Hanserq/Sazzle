import AppKit
import SwiftUI

public struct PhotoEditorView: View {
    @ObservedObject public var vm: OrbViewModel
    public let path: String
    public let toDownloads: Bool

    @State private var sourceImage: CGImage?
    @State private var previewNSImage: NSImage?
    @State private var edits: EditorEdits = .identity
    @State private var undoStack: [EditorEdits] = []
    @State private var redoStack: [EditorEdits] = []
    @State private var activeTab: Int = 0 // 0 Adjust, 1 Looks, 2 Crop, 3 Resize
    @State private var comparingOriginal = false
    @State private var loadError: String?

    public init(vm: OrbViewModel, path: String, toDownloads: Bool) {
        self.vm = vm
        self.path = path
        self.toDownloads = toDownloads
    }

    private var fileName: String {
        URL(fileURLWithPath: path).lastPathComponent
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Text(fileName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                if let src = sourceImage {
                    let out = PhotoEditorEngine.outputSize(originalWidth: src.width, originalHeight: src.height, edits: edits)
                    Text("\(out.width) × \(out.height)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Undo") { undo() }.disabled(undoStack.isEmpty).controlSize(.small)
                Button("Redo") { redo() }.disabled(redoStack.isEmpty).controlSize(.small)
                Button("Compare") {}
                    .controlSize(.small)
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in comparingOriginal = true; refreshPreview() }
                            .onEnded { _ in comparingOriginal = false; refreshPreview() }
                    )
                Button("Save") { save(closeAfter: true) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button("Cancel") { vm.closeSidePanel() }
                    .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            // Canvas
            ZStack {
                Color.black.opacity(0.2)
                if let previewNSImage {
                    Image(nsImage: previewNSImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(12)
                } else if let loadError {
                    Text(loadError).foregroundStyle(.red)
                } else {
                    ProgressView("Opening photo…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            // Tool Tabs & Controls
            VStack(spacing: 10) {
                Picker("Tool", selection: $activeTab) {
                    Text("Adjust").tag(0)
                    Text("Looks").tag(1)
                    Text("Crop & Turn").tag(2)
                    Text("Resize").tag(3)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)

                switch activeTab {
                case 0:
                    VStack(spacing: 6) {
                        adjustSlider("Brightness", value: Binding(get: { edits.adjust.brightness }, set: { v in mutate { $0.adjust.brightness = v } }))
                        adjustSlider("Contrast", value: Binding(get: { edits.adjust.contrast }, set: { v in mutate { $0.adjust.contrast = v } }))
                        adjustSlider("Saturation", value: Binding(get: { edits.adjust.saturation }, set: { v in mutate { $0.adjust.saturation = v } }))
                        adjustSlider("Warmth", value: Binding(get: { edits.adjust.warmth }, set: { v in mutate { $0.adjust.warmth = v } }))
                    }
                    .padding(.horizontal, 16)
                case 1:
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(EditorLooks.all) { look in
                                Button(look.label) {
                                    mutate { $0.adjust = look.adjust }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .tint(edits.adjust == look.adjust ? .accentColor : .secondary)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                case 2:
                    HStack(spacing: 8) {
                        Button("⟲ 90°") { mutate { $0 = PhotoEditorEngine.turn($0, clockwise: false) } }
                        Button("⟳ 90°") { mutate { $0 = PhotoEditorEngine.turn($0, clockwise: true) } }
                        Button("Flip H") { mutate { $0 = PhotoEditorEngine.flip($0, horizontal: true) } }
                        Button("Flip V") { mutate { $0 = PhotoEditorEngine.flip($0, horizontal: false) } }
                        Divider().frame(height: 18)
                        Button("1:1") { applyAspect(1.0) }
                        Button("4:5") { applyAspect(0.8) }
                        Button("16:9") { applyAspect(16.0 / 9.0) }
                        Button("Reset Crop") { mutate { $0.crop = nil } }
                    }
                    .controlSize(.small)
                default:
                    HStack(spacing: 8) {
                        Button("100%") { mutate { $0.scale = 1.0 } }
                        Button("75%") { mutate { $0.scale = 0.75 } }
                        Button("50%") { mutate { $0.scale = 0.5 } }
                        Button("25%") { mutate { $0.scale = 0.25 } }
                        if let src = sourceImage {
                            Divider().frame(height: 18)
                            ForEach([3840, 1920, 1280, 1080], id: \.self) { edge in
                                Button("\(edge)px") {
                                    let longest = max(src.width, src.height)
                                    mutate { $0.scale = longest > edge ? Double(edge) / Double(longest) : 1.0 }
                                }
                            }
                        }
                    }
                    .controlSize(.small)
                }
            }
            .padding(.vertical, 10)
        }
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.18), lineWidth: 1))
        .onAppear { loadPhoto() }
        .onChange(of: path) { _, _ in loadPhoto() }
    }

    private func adjustSlider(_ label: String, value: Binding<Double>) -> some View {
        HStack {
            Text(label).font(.system(size: 11)).frame(width: 72, alignment: .leading)
            Slider(value: value, in: -100...100)
            Text("\(Int(value.wrappedValue))")
                .font(.system(size: 11, design: .monospaced))
                .frame(width: 34, alignment: .trailing)
                .onTapGesture(count: 2) { value.wrappedValue = 0 }
        }
    }

    private func applyAspect(_ ratio: Double) {
        guard let src = sourceImage else { return }
        let frame = PhotoEditorEngine.rotatedSize(width: src.width, height: src.height, rotation: edits.rotation)
        let r = (ratio * Double(frame.height)) / Double(frame.width)
        let w = r >= 1 ? 1.0 : r
        let h = r >= 1 ? 1.0 / r : 1.0
        mutate { $0.crop = EditorCrop(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h) }
    }

    private func mutate(_ block: (inout EditorEdits) -> Void) {
        undoStack.append(edits)
        redoStack.removeAll()
        block(&edits)
        refreshPreview()
    }

    private func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(edits)
        edits = prev
        refreshPreview()
    }

    private func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(edits)
        edits = next
        refreshPreview()
    }

    private func loadPhoto() {
        edits = .identity
        undoStack = []
        redoStack = []
        loadError = nil
        let url = URL(fileURLWithPath: path)
        Task.detached {
            do {
                let full = try ImageEngine.decodeCGImage(at: url)
                let preview = ImageEngine.resize(full, rule: .maxEdge(1600))
                await MainActor.run {
                    self.sourceImage = preview
                    self.refreshPreview()
                }
            } catch {
                await MainActor.run { self.loadError = error.localizedDescription }
            }
        }
    }

    private func refreshPreview() {
        guard let src = sourceImage else { return }
        let rendered = comparingOriginal ? src : PhotoEditorEngine.render(src, edits: edits)
        previewNSImage = NSImage(cgImage: rendered, size: NSSize(width: rendered.width, height: rendered.height))
    }

    private func save(closeAfter: Bool) {
        let url = URL(fileURLWithPath: path)
        let currentEdits = edits
        let outDir = toDownloads ? AppPaths.downloadsDir : nil
        let oxi = vm.moduleManager.binaryPath(for: .oxipngOptimizer)
        Task.detached {
            do {
                let saved = try PhotoEditorEngine.saveEdited(input: url, edits: currentEdits, outDir: outDir, oxipngPath: oxi)
                await MainActor.run {
                    vm.historyStore.record([saved.path])
                    vm.onRefreshMenu?()
                    vm.setStatus(CoreStatus(title: "Saved", hint: saved.lastPathComponent, tone: .ok, outputs: [saved.path]), clearAfter: 5)
                    if closeAfter { vm.closeSidePanel() }
                }
            } catch {
                await MainActor.run {
                    vm.setStatus(CoreStatus(title: "Save failed", hint: error.localizedDescription, tone: .error), clearAfter: 5)
                }
            }
        }
    }
}

public struct PDFPagesView: View {
    @ObservedObject public var vm: OrbViewModel
    public let path: String

    @State private var pages: [PDFPageItem] = []
    @State private var loadError: String?

    public init(vm: OrbViewModel, path: String) {
        self.vm = vm
        self.path = path
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Arrange Pages · \(URL(fileURLWithPath: path).lastPathComponent)")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                Button("Save PDF") { saveArranged() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(pages.filter(\.included).isEmpty)
                Button("Cancel") { vm.closeSidePanel() }
                    .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            if let loadError {
                Text(loadError).foregroundStyle(.red).padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if pages.isEmpty {
                ProgressView("Loading PDF pages…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 12) {
                        ForEach(Array(pages.enumerated()), id: \.element.id) { idx, page in
                            VStack(spacing: 6) {
                                if let nsImg = NSImage(data: page.thumbnailPNG) {
                                    Image(nsImage: nsImg)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                        .frame(height: 130)
                                        .rotationEffect(.degrees(Double(page.rotationDegrees)))
                                        .opacity(page.included ? 1.0 : 0.35)
                                }
                                Text("Page \(page.originalIndex + 1)")
                                    .font(.system(size: 11, weight: .medium))
                                HStack(spacing: 4) {
                                    Button("‹") { if idx > 0 { pages.swapAt(idx, idx - 1) } }
                                        .disabled(idx == 0)
                                    Button("›") { if idx + 1 < pages.count { pages.swapAt(idx, idx + 1) } }
                                        .disabled(idx + 1 >= pages.count)
                                    Button("↻") { pages[idx].rotationDegrees = (pages[idx].rotationDegrees + 90) % 360 }
                                    Button(page.included ? "Hide" : "Keep") { pages[idx].included.toggle() }
                                }
                                .controlSize(.mini)
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.06)))
                        }
                    }
                    .padding(14)
                }
            }
        }
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.18), lineWidth: 1))
        .onAppear { loadPages() }
    }

    private func loadPages() {
        let url = URL(fileURLWithPath: path)
        Task.detached {
            do {
                let loaded = try PDFEngine.loadArrangeItems(input: url)
                await MainActor.run { self.pages = loaded }
            } catch {
                await MainActor.run { self.loadError = error.localizedDescription }
            }
        }
    }

    private func saveArranged() {
        let url = URL(fileURLWithPath: path)
        let current = pages
        Task.detached {
            do {
                let saved = try PDFEngine.saveArrangedPages(input: url, items: current, outDir: nil)
                await MainActor.run {
                    vm.historyStore.record([saved.path])
                    vm.onRefreshMenu?()
                    vm.setStatus(CoreStatus(title: "Saved", hint: saved.lastPathComponent, tone: .ok, outputs: [saved.path]), clearAfter: 5)
                    vm.closeSidePanel()
                }
            } catch {
                await MainActor.run {
                    vm.setStatus(CoreStatus(title: "Failed", hint: error.localizedDescription, tone: .error), clearAfter: 5)
                }
            }
        }
    }
}
