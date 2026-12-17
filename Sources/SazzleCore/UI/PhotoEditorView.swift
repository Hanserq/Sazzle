import AppKit
import SwiftUI

public struct PhotoEditorView: View {
    @ObservedObject public var vm: OrbViewModel
    public let path: String
    public let toDownloads: Bool

    @State private var sourceImage: CGImage?
    @State private var previewNSImage: NSImage?
    @State private var foreground: (full: CGImage, preview: CGImage, detail: CGImage?)?
    @State private var cutoutTask: Task<Void, Never>?
    @State private var quality = 92
    @State private var detailSource: CGImage?
    @State private var detailFrame: (EditorEdits, NSImage)?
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

    @State private var viewport = PhotoViewport()
    @State private var zoomStep = 0
    @State private var choosing = false
    @State private var axisTravel = CGSize.zero
    @State private var browseTravel: CGFloat = 0
    @State private var rotationTravel: CGFloat = 0
    @State private var isSaving = false
    @State private var saveError: String?
    @State private var previewRenderer = PhotoPreviewRenderer()
    private let mint = Color(red: 0.51, green: 0.94, blue: 0.83)
    private static let tools = [("Adjust", "slider.horizontal.3"), ("Looks", "camera.filters"),
                                ("Crop & Turn", "crop.rotate"), ("Resize", "arrow.up.left.and.arrow.down.right")]

    public var body: some View {
        VStack(spacing: 0) {
            header
            ZStack {
                Color.black.opacity(0.53)
                if let previewNSImage {
                    photo(previewNSImage)
                } else if let loadError {
                    Text(loadError).foregroundStyle(.red)
                } else {
                    ProgressView("Opening photo…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .disabled(isSaving)
            .focusable()
            .focusEffectDisabled()
            .onMoveCommand { direction in
                guard activeTab == 0 else { return }
                switch direction {
                case .up: selected = min(Self.controls.count - 1, selected + 1)
                case .down: selected = max(0, selected - 1)
                case .left, .right:
                    let key = Self.controls[selected].1
                    mutate { $0.adjust[keyPath: key] = min(100, max(-100, $0.adjust[keyPath: key] + (direction == .right ? 1 : -1))) }
                default: break
                }
            }
            if activeTab != 0 {
                toolOptions.padding(.vertical, 9)
                Divider()
            }
            HStack(spacing: 6) {
                ForEach(Self.tools.indices, id: \.self) { index in
                    let (name, icon) = Self.tools[index]
                    Button { activeTab = index } label: {
                        Label(name, systemImage: icon)
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 15).padding(.vertical, 8)
                            .foregroundStyle(activeTab == index ? mint : .white.opacity(0.75))
                            .background(activeTab == index ? mint.opacity(0.13) : .clear, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .accessibilityAddTraits(activeTab == index ? .isSelected : [])
                }
                Button(action: toggleCutout) {
                    Label(cutoutTask != nil ? "Isolating…" : "Cutout", systemImage: "person.crop.rectangle")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .foregroundStyle(edits.cutout ? mint : .white.opacity(0.75))
                        .background(edits.cutout ? mint.opacity(0.13) : .clear, in: Capsule())
                }
                .accessibilityAddTraits(edits.cutout ? .isSelected : [])
                .help("Remove the background on this Mac and save as a transparent PNG")
                .disabled(sourceImage == nil || cutoutTask != nil || isSaving)
            }
            .buttonStyle(.plain).padding(.vertical, 9)
        }
        .foregroundStyle(.white)
        .background(Color(white: 0.105))
        .environment(\.colorScheme, .dark)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.14)))
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: activeTab)
        .onAppear { loadPhoto() }
        .onChange(of: path) { _, _ in loadPhoto() }
        .task(id: viewport.scale > 1 && detailSource != nil ? previewEdits : nil) {
            guard viewport.scale > 1, let detailSource = previewEdits.cutout ? foreground?.detail : detailSource else { detailFrame = nil; return }
            let request = previewEdits
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            let frame = await Task.detached(priority: .utility) {
                PhotoEditorEngine.render(detailSource, edits: request)
            }.value
            guard !Task.isCancelled else { return }
            detailFrame = (request, NSImage(cgImage: frame, size: NSSize(width: frame.width, height: frame.height)))
        }
        .onChange(of: previewEdits) { _, _ in refreshPreview() }
        .onChange(of: activeTab) { _, _ in finishGesture() }
        .onDisappear { loadTask?.cancel(); renderTask?.cancel(); cutoutTask?.cancel() }
        .alert("Photo Studio", isPresented: Binding(get: { saveError != nil }, set: { _ in saveError = nil })) {
            Button("OK") { saveError = nil }
        } message: { Text(saveError ?? "") }
    }

    private var header: some View {
        HStack(spacing: 14) {
            HStack(spacing: 10) {
                Text(fileName).font(.headline).lineLimit(1).truncationMode(.middle)
                if sourceImage != nil {
                    let out = dimensions(edits)
                    Text("\(out.width) × \(out.height)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
            }
            .frame(height: 48)
            .overlay(EditorDragRegion())
            Button { zoomStep -= 1 } label: { Image(systemName: "minus.magnifyingglass") }
                .disabled(viewport.scale <= 1).help("Zoom out")
            Button { zoomStep += 1 } label: { Image(systemName: "plus.magnifyingglass") }
                .disabled(viewport.scale >= 8).help("Zoom in · drag to pan")
            if viewport.scale > 1 {
                Button { viewport = PhotoViewport() } label: {
                    Label("Fit · \(Int(viewport.scale * 100))%", systemImage: "arrow.down.right.and.arrow.up.left")
                        .monospacedDigit().foregroundStyle(mint)
                }.help("Reset preview zoom")
            }
            Button { undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(undoStack.isEmpty).help("Undo").keyboardShortcut("z")
            Button { redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(redoStack.isEmpty).help("Redo").keyboardShortcut("z", modifiers: [.command, .shift])
            Divider().frame(height: 16)
            Label("Compare", systemImage: "rectangle.split.2x1")
                .foregroundStyle(comparingOriginal ? mint : .white)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in comparingOriginal = true }
                    .onEnded { _ in comparingOriginal = false })
                .help("Hold to see the original")
            Button("Cancel") { vm.closeSidePanel() }.disabled(isSaving)
            if edits.cutout {
                Text("PNG").font(.caption).foregroundStyle(mint)
            } else if ["jpg", "jpeg", "heic", "webp", "avif"].contains(ImageEngine.ownWritableExt(URL(fileURLWithPath: path))) {
                Menu("\(quality)%") {
                    Picker("Export quality", selection: $quality) {
                        ForEach([100, 92, 85, 75, 60, 40], id: \.self) { Text("\($0)%").tag($0) }
                    }
                }.fixedSize().help("Export quality · lower values usually produce smaller files")
            }
            Button(isSaving ? "Saving…" : "Save") { save(closeAfter: true) }
                .keyboardShortcut("s")
                .buttonStyle(.borderedProminent).tint(mint).foregroundStyle(.black)
                .disabled(sourceImage == nil || isSaving || cutoutTask != nil)
        }
        .buttonStyle(.plain).font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 18)
    }

    @ViewBuilder private var toolOptions: some View {
        switch activeTab {
        case 1:
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(EditorLooks.all) { look in
                            Button { mutate { $0.adjust = look.adjust } } label: {
                                VStack(spacing: 4) {
                                    LookThumbnail(source: sourceImage, look: look)
                                        .frame(width: 72, height: 44).clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: 7))
                                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(edits.adjust == look.adjust ? mint : .clear, lineWidth: 2))
                                    Text(look.label).font(.caption).foregroundStyle(edits.adjust == look.adjust ? mint : .white)
                                }
                            }.id(look.id)
                        }
                    }.padding(.horizontal, 16)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .frame(maxWidth: 776)
                .buttonStyle(.plain)
                .onChange(of: edits.adjust) { _, value in
                    if let look = EditorLooks.all.first(where: { $0.adjust == value }) {
                        reader.scrollTo(look.id, anchor: .center)
                    }
                }
            }
        case 2:
            HStack(spacing: 14) {
                Button { mutate { $0 = PhotoEditorEngine.turn($0, clockwise: false) } } label: { Image(systemName: "rotate.left") }.help("Turn left")
                Button { mutate { $0 = PhotoEditorEngine.turn($0, clockwise: true) } } label: { Image(systemName: "rotate.right") }.help("Turn right")
                Button { mutate { $0 = PhotoEditorEngine.flip($0, horizontal: true) } } label: { Image(systemName: "arrow.left.and.right") }.help("Flip horizontally")
                Button { mutate { $0 = PhotoEditorEngine.flip($0, horizontal: false) } } label: { Image(systemName: "arrow.up.and.down") }.help("Flip vertically")
                Divider().frame(height: 18)
                Button("1:1") { applyAspect(1) }
                Button("4:5") { applyAspect(0.8) }
                Button("3:2") { applyAspect(1.5) }
                Button("16:9") { applyAspect(16.0 / 9) }
                Button("Reset Crop") { mutate { $0.crop = nil } }.foregroundStyle(mint)
            }
            .buttonStyle(.plain).padding(.vertical, 5)
        case 3:
            HStack(spacing: 12) {
                ForEach([100, 75, 50, 25], id: \.self) { percent in
                    Button("\(percent)%") { mutate { $0.scale = Double(percent) / 100 } }
                        .foregroundStyle(Int((edits.scale * 100).rounded()) == percent ? mint : .white)
                }
                Divider().frame(height: 18)
                ForEach([3840, 1920, 1280, 1080], id: \.self) { edge in
                    Button("\(edge)px") {
                        var unscaled = edits
                        unscaled.scale = 1
                        let size = dimensions(unscaled)
                        mutate { $0.scale = min(1, Double(edge) / Double(max(size.width, size.height))) }
                    }
                }
            }
            .buttonStyle(.plain).padding(.vertical, 5)
        default: EmptyView()
        }
    }

    private static let controls: [(String, WritableKeyPath<EditorAdjust, Double>)] = [
        ("Brightness", \.brightness), ("Contrast", \.contrast), ("Saturation", \.saturation),
        ("Warmth", \.warmth), ("Exposure", \.exposure), ("Highlights", \.highlights),
        ("Shadows", \.shadows), ("Vibrance", \.vibrance),
        ("Tint", \.tint), ("Sharpness", \.sharpness), ("Vignette", \.vignette)
    ]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selected = 0
    @State private var gestureStart: EditorEdits?
    @State private var verticalTravel = 0.0
    @State private var originalSize = CGSize.zero
    @State private var renderTask: Task<Void, Never>?
    @State private var loadTask: Task<Void, Never>?

    private var adjustmentHUD: some View {
        let position = CGFloat(selected) + (reduceMotion ? 0 : verticalTravel / 36)
        let value = edits.adjust[keyPath: Self.controls[selected].1]
        return ZStack {
            RoundedRectangle(cornerRadius: 10).fill(mint.opacity(choosing ? 0.14 : 0))
                .frame(height: 34).padding(.horizontal, 5)
            ForEach(Self.controls.indices, id: \.self) { index in
                let (name, key) = Self.controls[index]
                let amount = Int(edits.adjust[keyPath: key].rounded())
                let distance = CGFloat(index) - position
                let focus = max(0, 1 - abs(distance))
                HStack {
                    Text(name)
                    Spacer()
                    Text(amount > 0 ? "+\(amount)" : "\(amount)").monospacedDigit()
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(index == selected ? mint : .white)
                .padding(.horizontal, 18)
                .scaleEffect(0.91 + 0.09 * focus)
                .opacity(choosing ? max(0, 1 - abs(distance) * 0.32) : (index == selected ? 1 : 0))
                .offset(y: distance * 36)
                .accessibilityHidden(index != selected)
            }
            ZStack {
                Capsule().fill(.white.opacity(0.25))
                Capsule().fill(mint).frame(width: abs(value) * 0.8).offset(x: value * 0.4)
                Circle().fill(.white).frame(width: 4, height: 4)
            }.frame(width: 160, height: 2).offset(y: 15).opacity(choosing ? 0 : 1)
        }
        .frame(width: 204, height: choosing ? 180 : 48)
        .mask(LinearGradient(colors: [.clear, .white, .white, .clear], startPoint: .top, endPoint: .bottom)
            .scaleEffect(x: 1, y: choosing ? 1.15 : 1.8))
        .background(.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(0.14)))
        .shadow(color: .black.opacity(0.22), radius: 10, y: 3)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: choosing)
    }

    private func tune(dx: CGFloat, dy: CGFloat, width: CGFloat) {
        guard !comparingOriginal, dx != 0 || dy != 0 else { return }
        if gestureStart == nil { gestureStart = edits }
        switch activeTab {
        case 0:
            // Accumulate a short change of direction so trackpad jitter cannot change tools.
            if abs(dy) > abs(dx) * 1.35 {
                axisTravel.width = 0
                axisTravel.height += dy
                guard choosing || abs(axisTravel.height) >= 5 else { return }
                choosing = true
                let raw = CGFloat(selected) * 36 + verticalTravel - axisTravel.height
                let position = min(CGFloat(Self.controls.count - 1) * 36, max(0, raw))
                axisTravel.height = 0
                selected = Int((position / 36).rounded())
                verticalTravel = position - CGFloat(selected) * 36
            } else if abs(dx) > abs(dy) * 1.35 {
                axisTravel.height = 0
                axisTravel.width += dx
                guard !choosing || abs(axisTravel.width) >= 6 else { return }
                verticalTravel = 0
                choosing = false
                let key = Self.controls[selected].1
                let change = axisTravel.width * 200 / max(240, min(width, 660))
                axisTravel.width = 0
                edits.adjust[keyPath: key] = max(-100, min(100, edits.adjust[keyPath: key] + change))
            }
        case 1:
            browseTravel += abs(dx) >= abs(dy) ? dx : -dy
            let step = Int(browseTravel / 46)
            if step != 0 {
                browseTravel -= CGFloat(step * 46)
                let looks = EditorLooks.all
                let current = looks.firstIndex { $0.adjust == edits.adjust } ?? 0
                edits.adjust = looks[min(looks.count - 1, max(0, current + step))].adjust
            }
        case 3:
            edits.scale = max(0.01, min(1, edits.scale + dx / max(240, min(width, 720))))
        default: break
        }
    }

    private func finishGesture() {
        if let start = gestureStart, start != edits {
            undoStack.append(start)
            redoStack.removeAll()
        }
        gestureStart = nil
        choosing = false
        axisTravel = .zero
        verticalTravel = 0
        browseTravel = 0
        rotationTravel = 0
    }

    private func magnify(_ delta: CGFloat) {
        guard activeTab == 2 || activeTab == 3 else { return }
        if gestureStart == nil { gestureStart = edits }
        if activeTab == 3 {
            edits.scale = min(1, max(0.01, edits.scale * (1 + delta)))
        } else {
            let crop = (edits.crop ?? .full).scaled(by: 1 / max(0.1, 1 + delta))
            edits.crop = crop == .full ? nil : crop
        }
    }

    private func turn(_ degrees: CGFloat) {
        guard activeTab == 2 else { return }
        if gestureStart == nil { gestureStart = edits }
        rotationTravel += degrees
        if abs(rotationTravel) >= 55 {
            edits = PhotoEditorEngine.turn(edits, clockwise: rotationTravel < 0)
            rotationTravel += rotationTravel < 0 ? 90 : -90
        }
    }

    private func photo(_ image: NSImage) -> some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / image.size.width, proxy.size.height / image.size.height)
            let fitted = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let size = CGSize(width: fitted.width * viewport.scale, height: fitted.height * viewport.scale)
            ZStack {
                Image(nsImage: detailFrame?.0 == previewEdits ? (detailFrame?.1 ?? image) : image).resizable().interpolation(.high)
                if activeTab == 2 && !comparingOriginal { cropOverlay(size) }
                TuneScrollView(
                    change: { dx, dy in tune(dx: dx, dy: dy, width: fitted.width) },
                    crop: { start, point in
                        guard activeTab == 2 else { return }
                        if gestureStart == nil { gestureStart = edits }
                        let crop = gestureStart?.crop ?? .full
                        let changed = crop.dragged(from: start, to: point, in: size)
                        edits.crop = changed == .full ? nil : changed
                    },
                    magnify: { delta, point, option in
                        if activeTab < 2 || option {
                            viewport.zoom(by: 1 + delta, at: point, fitted: fitted, canvas: proxy.size)
                        } else { magnify(delta) }
                    },
                    pan: { delta in
                        guard viewport.scale > 1 else { return false }
                        viewport.pan(by: delta, fitted: fitted, canvas: proxy.size)
                        return true
                    },
                    turn: turn,
                    reset: {
                        if activeTab == 0 { mutate { $0.adjust[keyPath: Self.controls[selected].1] = 0 } }
                    },
                    end: finishGesture)
            }
            .frame(width: size.width, height: size.height)
            .position(x: proxy.size.width / 2 + viewport.offset.width, y: proxy.size.height / 2 + viewport.offset.height)
            .onChange(of: zoomStep) { old, next in
                viewport.zoom(by: next > old ? 1.5 : 1 / 1.5, at: CGPoint(x: size.width/2, y: size.height/2),
                              fitted: fitted, canvas: proxy.size)
            }
            .onChange(of: fitted) { _, fit in viewport.pan(by: .zero, fitted: fit, canvas: proxy.size) }
            .overlay(alignment: .bottom) {
                Group {
                    if comparingOriginal {
                        Text("Original").studioBadge()
                    } else if activeTab == 0 {
                        adjustmentHUD
                    } else if activeTab == 1 {
                        Text(EditorLooks.all.first { $0.adjust == edits.adjust }?.label ?? "Custom").studioBadge()
                    } else if activeTab == 3 {
                        let size = dimensions(edits)
                        Text("\(Int((edits.scale * 100).rounded()))%   ·   \(size.width) × \(size.height)").studioBadge()
                    }
                }
                .padding(.bottom, 18).allowsHitTesting(false)
            }
        }
        .padding(activeTab == 2 ? 10 : 0)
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
        var next = edits
        block(&next)
        guard next != edits else { return }
        undoStack.append(edits)
        redoStack.removeAll()
        edits = next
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

    private func toggleCutout() {
        if foreground != nil {
            mutate { $0.cutout.toggle() }
            return
        }
        let url = URL(fileURLWithPath: path)
        cutoutTask = Task { @MainActor in
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    let full = try ImageEngine.removeBackground(ImageEngine.decodeCGImage(at: url))
                    let detail = max(full.width, full.height) > 1600 ? ImageEngine.resize(full, rule: .maxEdge(4096)) : nil
                    return (full, ImageEngine.resize(full, rule: .maxEdge(1600)), detail)
                }.value
                guard !Task.isCancelled else { return }
                foreground = result
                finishGesture()
                mutate { $0.cutout = true }
            } catch {
                guard !Task.isCancelled else { return }
                saveError = error.localizedDescription
            }
            cutoutTask = nil
        }
    }

    private func loadPhoto() {
        cutoutTask?.cancel()
        cutoutTask = nil
        foreground = nil
        quality = 92
        loadTask?.cancel()
        renderTask?.cancel()
        renderTask = nil
        activeTab = 0
        sourceImage = nil
        detailSource = nil
        detailFrame = nil
        previewNSImage = nil
        edits = .identity
        undoStack = []
        redoStack = []
        loadError = nil
        selected = 0
        viewport = PhotoViewport()
        gestureStart = nil
        let url = URL(fileURLWithPath: path)
        loadTask = Task { @MainActor in
            do {
                let (size, preview, detail) = try await Task.detached(priority: .userInitiated) {
                    let full = try ImageEngine.decodeCGImage(at: url)
                    let detail = max(full.width, full.height) > 1600 ? ImageEngine.resize(full, rule: .maxEdge(4096)) : nil
                    return (CGSize(width: full.width, height: full.height), ImageEngine.resize(full, rule: .maxEdge(1600)), detail)
                }.value
                guard !Task.isCancelled else { return }
                originalSize = size
                sourceImage = preview
                detailSource = detail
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
        // Keep presenting finished frames while coalescing input to the latest edits.
        guard let src = sourceImage, renderTask == nil else { return }
        renderTask = Task { @MainActor in
            while !Task.isCancelled {
                let value = previewEdits
                let input = value.cutout ? (foreground?.preview ?? src) : src
                guard let rendered = await previewRenderer.render(input, edits: value),
                      !Task.isCancelled else { return }
                previewNSImage = NSImage(cgImage: rendered, size: NSSize(width: rendered.width, height: rendered.height))
                if previewEdits == value { break }
            }
            renderTask = nil
        }
    }

    private func save(closeAfter: Bool) {
        guard !isSaving else { return }
        isSaving = true
        let url = URL(fileURLWithPath: path)
        let currentEdits = edits
        let exportQuality = quality
        let subject = edits.cutout ? foreground?.full : nil
        let outDir = toDownloads ? AppPaths.downloadsDir : nil
        let oxi = vm.moduleManager.binaryPath(for: .oxipngOptimizer)
        Task.detached {
            do {
                let saved = try PhotoEditorEngine.saveEdited(input: url, edits: currentEdits, outDir: outDir, quality: exportQuality, oxipngPath: oxi, foreground: subject)
                await MainActor.run {
                    vm.historyStore.record([saved.path])
                    vm.onRefreshMenu?()
                    vm.setStatus(CoreStatus(title: "Saved", hint: saved.lastPathComponent, tone: .ok, outputs: [saved.path]), clearAfter: 5)
                    isSaving = false
                    if closeAfter && vm.sidePanel == .editor(path: url.path, toDownloads: toDownloads) { vm.closeSidePanel() }
                }
            } catch {
                await MainActor.run {
                    isSaving = false
                    saveError = error.localizedDescription
                    vm.setStatus(CoreStatus(title: "Save failed", hint: error.localizedDescription, tone: .error), clearAfter: 5)
                }
            }
        }
    }
}

private extension Text {
    func studioBadge() -> some View {
        font(.system(size: 13, weight: .semibold)).monospacedDigit()
            .padding(.horizontal, 15).padding(.vertical, 8)
            .background(.black.opacity(0.7), in: Capsule())
    }
}

struct EditorDragRegion: NSViewRepresentable {
    final class Handle: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}
}

private struct LookThumbnail: View {
    let source: CGImage?
    let look: EditorLook
    @State private var thumbnail: CGImage?

    var body: some View {
        Color(white: 0.16)
            .overlay {
                if let thumbnail {
                    Image(decorative: thumbnail, scale: 1).resizable().scaledToFill()
                }
            }
            .task {
                guard let source else { return }
                let adjustment = look.adjust
                let result = await Task.detached(priority: .utility) {
                    var edits = EditorEdits.identity
                    edits.adjust = adjustment
                    return PhotoEditorEngine.render(ImageEngine.resize(source, rule: .maxEdge(180)), edits: edits)
                }.value
                if !Task.isCancelled { thumbnail = result }
            }
    }
}

private struct TuneScrollView: NSViewRepresentable {
    var change: (CGFloat, CGFloat) -> Void
    var crop: (CGPoint, CGPoint) -> Void
    var magnify: (CGFloat, CGPoint, Bool) -> Void
    var pan: (CGSize) -> Bool
    var turn: (CGFloat) -> Void
    var reset: () -> Void
    var end: () -> Void

    final class Surface: NSView {
        var input: TuneScrollView?
        private var start = CGPoint.zero
        private var wheelEnd: DispatchWorkItem?
        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            wheelEnd?.cancel()
            input?.end()
            start = convert(event.locationInWindow, from: nil)
            if event.clickCount == 2 { input?.reset() }
        }
        override func mouseDragged(with event: NSEvent) {
            if !event.modifierFlags.contains(.shift),
               input?.pan(CGSize(width: event.deltaX, height: event.deltaY)) == true { return }
            input?.change(event.deltaX, event.deltaY)
            input?.crop(start, convert(event.locationInWindow, from: nil))
        }
        override func mouseUp(with event: NSEvent) { input?.end() }
        private var pinchMonitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let pinchMonitor { NSEvent.removeMonitor(pinchMonitor); self.pinchMonitor = nil }
            guard window != nil else { return }
            // SwiftUI's hosting view can become the gesture responder instead of this surface.
            pinchMonitor = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      !self.isHiddenOrHasHiddenAncestor else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                guard self.visibleRect.contains(point) else { return event }
                if event.magnification != 0 {
                    self.input?.magnify(event.magnification, point, event.modifierFlags.contains(.option))
                }
                if event.phase.contains(.ended) || event.phase.contains(.cancelled) { self.input?.end() }
                return nil
            }
        }
        override func rotate(with event: NSEvent) {
            input?.turn(CGFloat(event.rotation))
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) { input?.end() }
        }
        override func scrollWheel(with event: NSEvent) {
            guard event.momentumPhase.isEmpty else { return }
            wheelEnd?.cancel()
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                input?.end()
                return
            }
            let direction: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
            let factor = direction * (event.hasPreciseScrollingDeltas ? 1 : 32)
            let dx = event.scrollingDeltaX * factor, dy = event.scrollingDeltaY * factor
            if event.modifierFlags.contains(.shift), input?.pan(CGSize(width: dx, height: dy)) == true { return }
            input?.change(dx, dy)
            if event.phase.isEmpty {
                let end = DispatchWorkItem { [weak self] in self?.input?.end() }
                wheelEnd = end
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: end)
            }
        }
    }
    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.input = self }
}

private actor PhotoPreviewRenderer {
    private var input: CGImage?
    private var geometry: EditorEdits?
    private var base: CGImage?

    func render(_ source: CGImage, edits: EditorEdits) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        var transform = edits
        transform.adjust = .none
        if input !== source || geometry != transform {
            input = source
            geometry = transform
            base = PhotoEditorEngine.render(source, edits: transform)
        }
        guard let base else { return nil }
        var color = EditorEdits.identity
        color.adjust = edits.adjust
        return PhotoEditorEngine.render(base, edits: color)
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
