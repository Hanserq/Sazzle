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
                if sourceImage != nil {
                    let out = dimensions(edits)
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
                            .onChanged { _ in comparingOriginal = true }
                            .onEnded { _ in comparingOriginal = false }
                    )
                Button("Save") { save(closeAfter: true) }
                    .disabled(sourceImage == nil)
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
                    photo(previewNSImage)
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
                    adjustControls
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
                    Text("Drag to crop · Move inside · Resize at edges and corners")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 5) {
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
                    .buttonStyle(.bordered)
                default:
                    HStack(spacing: 8) {
                        Button("100%") { mutate { $0.scale = 1.0 } }
                        Button("75%") { mutate { $0.scale = 0.75 } }
                        Button("50%") { mutate { $0.scale = 0.5 } }
                        Button("25%") { mutate { $0.scale = 0.25 } }
                        if sourceImage != nil {
                            Divider().frame(height: 18)
                            ForEach([3840, 1920, 1280, 1080], id: \.self) { edge in
                                Button("\(edge)px") {
                                    var unscaled = edits
                                    unscaled.scale = 1
                                    let size = dimensions(unscaled)
                                    let longest = max(size.width, size.height)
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
        .onChange(of: previewEdits) { _, _ in refreshPreview() }
        .onChange(of: activeTab) { _, _ in finishGesture() }
        .onDisappear { loadTask?.cancel(); renderTask?.cancel() }
    }

    private static let controls: [(String, WritableKeyPath<EditorAdjust, Double>)] = [
        ("Brightness", \.brightness), ("Contrast", \.contrast), ("Saturation", \.saturation),
        ("Warmth", \.warmth), ("Exposure", \.exposure), ("Highlights", \.highlights),
        ("Shadows", \.shadows), ("Vibrance", \.vibrance)
    ]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selected = 0
    @State private var gestureStart: EditorEdits?
    @State private var verticalTravel = 0.0
    @State private var originalSize = CGSize.zero
    @State private var renderTask: Task<Void, Never>?
    @State private var loadTask: Task<Void, Never>?

    private var adjustControls: some View {
        VStack(spacing: 6) {
            Text("Swipe up/down to choose · left/right to adjust")
                .font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 5) {
                ForEach(Self.controls.indices, id: \.self) { i in
                    let (label, key) = Self.controls[i]
                    HStack(spacing: 5) {
                        Button(label) { selected = i }
                            .buttonStyle(.plain).font(.system(size: 11, weight: .medium))
                            .frame(width: 65, alignment: .leading)
                            .foregroundStyle(selected == i ? Color.accentColor : .primary)
                        Slider(value: Binding(get: { edits.adjust[keyPath: key] }, set: { value in
                            selected = i
                            if gestureStart == nil { mutate { $0.adjust[keyPath: key] = value } }
                            else { edits.adjust[keyPath: key] = value }
                        }), in: -100...100, onEditingChanged: { editing in
                            if editing { gestureStart = edits; selected = i } else { finishGesture() }
                        })
                        .accessibilityLabel(label)
                        Text("\(Int(edits.adjust[keyPath: key].rounded()))")
                            .font(.system(size: 11, design: .monospaced)).frame(width: 29, alignment: .trailing)
                            .onTapGesture(count: 2) { mutate { $0.adjust[keyPath: key] = 0 } }
                    }
                    .padding(.horizontal, 5)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(selected == i ? 0.12 : 0)))
                }
            }
        }
        .padding(.horizontal, 12)
    }

    private func tune(dx: CGFloat, dy: CGFloat, width: CGFloat) {
        if gestureStart == nil { gestureStart = edits }
        if abs(dy) > abs(dx) * 1.25 {
            verticalTravel -= dy
            let steps = Int(verticalTravel / 32)
            guard steps != 0 else { return }
            verticalTravel -= Double(steps * 32)
            selected = min(Self.controls.count - 1, max(0, selected + steps))
        } else if abs(dx) > abs(dy) * 1.25 {
            verticalTravel = 0
            let key = Self.controls[selected].1
            let value = edits.adjust[keyPath: key] + dx * 200 / max(180, width)
            edits.adjust[keyPath: key] = max(-100, min(100, value))
        }
    }

    private func finishGesture() {
        if let start = gestureStart, start != edits {
            undoStack.append(start)
            redoStack.removeAll()
        }
        gestureStart = nil
        verticalTravel = 0
    }

    private func photo(_ image: NSImage) -> some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / image.size.width, proxy.size.height / image.size.height)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            ZStack {
                Image(nsImage: image).resizable()
                if activeTab == 2 && !comparingOriginal {
                    cropOverlay(size)
                } else if activeTab == 0 && !comparingOriginal {
                    TuneScrollView(change: { dx, dy in tune(dx: dx, dy: dy, width: size.width) }, end: finishGesture)
                    if gestureStart != nil {
                        let (label, key) = Self.controls[selected]
                        Text("\(label)  \(Int(edits.adjust[keyPath: key].rounded()).formatted(.number.sign(strategy: .always())))")
                            .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                            .id(selected)
                            .transition(reduceMotion ? .opacity : .push(from: .bottom))
                            .allowsHitTesting(false)
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: selected)
            .gesture(DragGesture(minimumDistance: 3).onChanged { drag in
                if activeTab == 2 {
                    if gestureStart == nil { gestureStart = edits }
                    let crop = gestureStart?.crop ?? .full
                    let changed = crop.dragged(from: drag.startLocation, to: drag.location, in: size)
                    edits.crop = changed == .full ? nil : changed
                }
            }.onEnded { _ in finishGesture() }, including: activeTab == 2 ? .all : .subviews)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .padding(12)
    }

    private func cropOverlay(_ size: CGSize) -> some View {
        Canvas { context, _ in
            let box = (edits.crop ?? .full).rect(in: size)
            var mask = Path(CGRect(origin: .zero, size: size))
            mask.addRect(box)
            context.fill(mask, with: .color(.black.opacity(0.58)), style: FillStyle(eoFill: true))
            context.stroke(Path(box), with: .color(.white), lineWidth: 2)
            var lines = Path()
            for t in [1.0 / 3, 2.0 / 3] {
                let x = box.minX + box.width * t, y = box.minY + box.height * t
                lines.move(to: CGPoint(x: x, y: box.minY))
                lines.addLine(to: CGPoint(x: x, y: box.maxY))
                lines.move(to: CGPoint(x: box.minX, y: y))
                lines.addLine(to: CGPoint(x: box.maxX, y: y))
            }
            context.stroke(lines, with: .color(.white.opacity(0.55)), lineWidth: 0.7)
            for x in [box.minX, box.midX, box.maxX] {
                for y in [box.minY, box.midY, box.maxY] where x != box.midX || y != box.midY {
                    let handle = Path(ellipseIn: CGRect(x: x - 4, y: y - 4, width: 8, height: 8))
                    context.fill(handle, with: .color(.white))
                    context.stroke(handle, with: .color(.black.opacity(0.4)), lineWidth: 1)
                }
            }
        }
    }

    private func dimensions(_ value: EditorEdits) -> (width: Int, height: Int) {
        PhotoEditorEngine.outputSize(originalWidth: Int(originalSize.width), originalHeight: Int(originalSize.height), edits: value)
    }

    private func applyAspect(_ ratio: Double) {
        guard sourceImage != nil else { return }
        let frame = PhotoEditorEngine.rotatedSize(width: Int(originalSize.width), height: Int(originalSize.height), rotation: edits.rotation)
        let r = (ratio * Double(frame.height)) / Double(frame.width)
        let w = r >= 1 ? 1.0 : r
        let h = r >= 1 ? 1.0 / r : 1.0
        mutate { $0.crop = EditorCrop(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h) }
    }

    private func mutate(_ block: (inout EditorEdits) -> Void) {
        undoStack.append(edits)
        redoStack.removeAll()
        block(&edits)
    }

    private func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(edits)
        edits = prev
    }

    private func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(edits)
        edits = next
    }

    private func loadPhoto() {
        loadTask?.cancel()
        renderTask?.cancel()
        sourceImage = nil
        previewNSImage = nil
        edits = .identity
        undoStack = []
        redoStack = []
        loadError = nil
        selected = 0
        gestureStart = nil
        let url = URL(fileURLWithPath: path)
        loadTask = Task { @MainActor in
            do {
                let (size, preview) = try await Task.detached(priority: .userInitiated) {
                    let full = try ImageEngine.decodeCGImage(at: url)
                    return (CGSize(width: full.width, height: full.height), ImageEngine.resize(full, rule: .maxEdge(1600)))
                }.value
                guard !Task.isCancelled else { return }
                originalSize = size
                sourceImage = preview
                refreshPreview()
            } catch {
                if !Task.isCancelled { loadError = error.localizedDescription }
            }
        }
    }

    private var previewEdits: EditorEdits {
        if comparingOriginal { return .identity }
        var value = edits
        if activeTab == 2 { value.crop = nil }
        value.scale = 1
        return value
    }

    private func refreshPreview() {
        guard let src = sourceImage else { return }
        renderTask?.cancel()
        let value = previewEdits
        renderTask = Task { @MainActor in
            guard let rendered = await PhotoPreviewRenderer.shared.render(src, edits: value), !Task.isCancelled else { return }
            previewNSImage = NSImage(cgImage: rendered, size: NSSize(width: rendered.width, height: rendered.height))
        }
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

private struct TuneScrollView: NSViewRepresentable {
    var change: (CGFloat, CGFloat) -> Void
    var end: () -> Void

    final class Surface: NSView {
        var input: TuneScrollView?
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {}
        override func mouseDragged(with event: NSEvent) {
            input?.change(event.deltaX, event.deltaY)
        }
        override func mouseUp(with event: NSEvent) { input?.end() }

        override func scrollWheel(with event: NSEvent) {
            guard event.momentumPhase.isEmpty else { return }
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                input?.end()
                return
            }
            let direction: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
            let factor = direction * (event.hasPreciseScrollingDeltas ? 1 : 32)
            input?.change(event.scrollingDeltaX * factor, event.scrollingDeltaY * factor)
            if event.phase.isEmpty { input?.end() }
        }
    }
    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.input = self }
}

private actor PhotoPreviewRenderer {
    static let shared = PhotoPreviewRenderer()
    func render(_ source: CGImage, edits: EditorEdits) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        return PhotoEditorEngine.render(source, edits: edits)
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
