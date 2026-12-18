import AppKit
import SwiftUI

private enum PhotoCompareMode: Equatable {
    case off, split, holdOriginal
}

public struct PhotoEditorView: View {
    @ObservedObject public var vm: OrbViewModel
    public let path: String
    public let toDownloads: Bool

    @State private var sourceImage: CGImage?
    @State private var previewNSImage: NSImage?
    @State private var originalNSImage: NSImage?
    @State private var foreground: (full: CGImage, preview: CGImage, detail: CGImage?)?
    @State private var cutoutTask: Task<Void, Never>?
    @State private var quality = 92
    @State private var exportFormat: String? = nil // nil = original format
    @State private var detailSource: CGImage?
    @State private var detailFrame: (EditorEdits, NSImage)?
    @State private var edits: EditorEdits = .identity
    @State private var undoStack: [EditorEdits] = []
    @State private var redoStack: [EditorEdits] = []
    @State private var inspectorTab: PhotoInspectorTab = .light
    @State private var showInspector = true
    @State private var compareMode: PhotoCompareMode = .off
    @State private var splitRatio: CGFloat = 0.5
    @State private var comparingOriginal = false
    @State private var histogram: PhotoHistogram = .empty
    @State private var customPresets: [EditorLook] = EditorLooks.loadCustomPresets()
    @State private var copiedEdits: EditorEdits? = nil
    @State private var selectedBand: HSLBand = .blue
    @State private var selectedPointId: UUID?
    @State private var selectivePlacementActive = false
    @State private var healModeActive = false
    @State private var healRadius: Double = 3.5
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

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(.white.opacity(0.1))
            HStack(spacing: 0) {
                ZStack {
                    Color(white: 0.055)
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
                    guard inspectorTab == .light || inspectorTab == .color || inspectorTab == .effects else { return }
                    switch direction {
                    case .up: selected = min(Self.controls.count - 1, selected + 1)
                    case .down: selected = max(0, selected - 1)
                    case .left, .right:
                        let key = Self.controls[selected].1
                        mutate { $0.adjust[keyPath: key] = min(100, max(-100, $0.adjust[keyPath: key] + (direction == .right ? 1 : -1))) }
                    default: break
                    }
                }

                if showInspector {
                    Divider().overlay(.white.opacity(0.1))
                    PhotoRightInspectorPanel(
                        tab: $inspectorTab,
                        edits: Binding(get: { edits }, set: { next in pushUndoIfDiscrete(); edits = next }),
                        selectedBand: $selectedBand,
                        selectedPointId: $selectedPointId,
                        selectivePlacementActive: $selectivePlacementActive,
                        healModeActive: $healModeActive,
                        healRadius: $healRadius,
                        sourceImage: sourceImage,
                        customPresets: customPresets,
                        histogram: histogram,
                        originalDimensions: originalSize,
                        mint: mint,
                        onCommit: { next in mutate { $0 = next } },
                        onMutate: mutate,
                        onAutoTone: applyAutoTone,
                        onSaveCustomPreset: saveCustomPreset,
                        onApplyAspect: applyAspect
                    )
                }
            }

            Divider().overlay(.white.opacity(0.1))
            bottomToolBar
        }
        .foregroundStyle(.white)
        .background(Color(white: 0.09))
        .environment(\.colorScheme, .dark)
        .clipShape(RoundedRectangle(cornerRadius: vm.isEditorFullscreen ? 0 : 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: vm.isEditorFullscreen ? 0 : 18)
                .strokeBorder(.white.opacity(0.14))
        )
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: inspectorTab)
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
        .onChange(of: inspectorTab) { _, _ in
            finishGesture()
            if inspectorTab != .selective {
                selectivePlacementActive = false
                healModeActive = false
            }
        }
        .onDisappear { loadTask?.cancel(); renderTask?.cancel(); cutoutTask?.cancel() }
        .alert("Photo Studio", isPresented: Binding(get: { saveError != nil }, set: { _ in saveError = nil })) {
            Button("OK") { saveError = nil }
        } message: { Text(saveError ?? "") }
    }

    private func pushUndoIfDiscrete() {
        if gestureStart == nil { gestureStart = edits }
    }

    private var header: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Button { vm.closeSidePanel() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color.red.opacity(0.88))
                }.buttonStyle(.plain).help("Close Photo Studio")
                Button { vm.orbMiniaturize?() } label: {
                    Image(systemName: "minus.circle.fill").foregroundStyle(Color.yellow.opacity(0.88))
                }.buttonStyle(.plain).help("Minimize")
                Button { vm.orbToggleFullscreen?() } label: {
                    Image(systemName: vm.isEditorFullscreen ? "arrow.down.right.and.arrow.up.left.circle.fill" : "plus.circle.fill")
                        .foregroundStyle(Color.green.opacity(0.88))
                }
                .buttonStyle(.plain)
                .keyboardShortcut("f", modifiers: [.control, .command])
                .help(vm.isEditorFullscreen ? "Exit Fullscreen (⌃⌘F)" : "Fullscreen (⌃⌘F)")
            }

            HStack(spacing: 8) {
                Text(fileName).font(.headline).lineLimit(1).truncationMode(.middle)
                if sourceImage != nil {
                    let out = dimensions(edits)
                    Text("\(out.width) × \(out.height)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
            }
            .frame(height: 44)
            .overlay(EditorDragRegion(onDoubleClick: { vm.orbToggleFullscreen?() }))

            Group {
                Button { applyAutoTone() } label: {
                    Label("Auto", systemImage: "wand.and.stars")
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.white.opacity(0.08), in: Capsule())
                }.disabled(sourceImage == nil).help("Auto Tone (Lightroom Histogram Balance)")

                Button { copiedEdits = edits } label: {
                    Image(systemName: "doc.on.doc")
                }.disabled(edits == .identity).help("Copy Edits")

                if let copied = copiedEdits {
                    Button { mutate { $0.adjust = copied.adjust } } label: {
                        Image(systemName: "doc.on.clipboard")
                    }.help("Paste Tone/Color Adjustments")
                }

                Button { zoomStep -= 1 } label: { Image(systemName: "minus.magnifyingglass") }
                    .disabled(viewport.scale <= 1).help("Zoom out")
                Button { zoomStep += 1 } label: { Image(systemName: "plus.magnifyingglass") }
                    .disabled(viewport.scale >= 8).help("Zoom in · pinch or drag to pan")
                if viewport.scale > 1 {
                    Button { viewport = PhotoViewport() } label: {
                        Label("\(Int(viewport.scale * 100))%", systemImage: "arrow.down.right.and.arrow.up.left")
                            .monospacedDigit().foregroundStyle(mint)
                    }.help("Reset zoom to Fit")
                }
            }

            Divider().frame(height: 16)

            Group {
                Button { undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(undoStack.isEmpty).help("Undo").keyboardShortcut("z")
                Button { redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(redoStack.isEmpty).help("Redo").keyboardShortcut("z", modifiers: [.command, .shift])
                Button {
                    mutate { $0 = .identity }
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }.disabled(edits == .identity).help("Reset All Adjustments")
            }

            Divider().frame(height: 16)

            Button {
                compareMode = (compareMode == .split ? .off : .split)
            } label: {
                Label("Split", systemImage: "rectangle.split.2x1")
                    .foregroundStyle(compareMode == .split ? mint : .white)
            }.help("Before/After Split Compare Slider")

            Label("Original", systemImage: "eye")
                .foregroundStyle(comparingOriginal ? mint : .white.opacity(0.85))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in comparingOriginal = true }
                    .onEnded { _ in comparingOriginal = false })
                .help("Hold to view Original")

            Button { showInspector.toggle() } label: {
                Image(systemName: "sidebar.right")
                    .foregroundStyle(showInspector ? mint : .white.opacity(0.75))
            }.help("Toggle Lightroom/Snapseed Inspector")

            let activeFmt = exportFormat ?? (edits.cutout ? "png" : ImageEngine.ownWritableExt(URL(fileURLWithPath: path)))
            Menu(activeFmt.uppercased()) {
                Button("Original (\(ImageEngine.ownWritableExt(URL(fileURLWithPath: path)).uppercased()))") { exportFormat = nil }
                Divider()
                ForEach(["jpg", "png", "heic", "webp", "avif"], id: \.self) { fmt in
                    Button(fmt.uppercased()) { exportFormat = fmt }
                }
            }.fixedSize().help("Export format")

            if ["jpg", "jpeg", "heic", "webp", "avif"].contains(activeFmt) {
                Menu("\(quality)%") {
                    Picker("Export quality", selection: $quality) {
                        ForEach([100, 92, 85, 75, 60, 40], id: \.self) { Text("\($0)%").tag($0) }
                    }
                }.fixedSize().help("Export quality")
            }

            Button(isSaving ? "Saving…" : "Save") { save(closeAfter: true) }
                .keyboardShortcut("s")
                .buttonStyle(.borderedProminent).tint(mint).foregroundStyle(.black)
                .disabled(sourceImage == nil || isSaving || cutoutTask != nil)
        }
        .buttonStyle(.plain).font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 14)
        .background(Color(white: 0.07))
    }

    private var bottomToolBar: some View {
        HStack(spacing: 6) {
            ForEach(PhotoInspectorTab.allCases) { tab in
                let active = inspectorTab == tab && showInspector
                Button {
                    if inspectorTab == tab && showInspector {
                        showInspector = false
                    } else {
                        inspectorTab = tab
                        showInspector = true
                    }
                } label: {
                    Label(tab.rawValue, systemImage: tab.icon)
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .foregroundStyle(active ? mint : .white.opacity(0.75))
                        .background(active ? mint.opacity(0.14) : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .accessibilityAddTraits(active ? .isSelected : [])
            }
            Divider().frame(height: 16).padding(.horizontal, 4)
            Button(action: toggleCutout) {
                Label(cutoutTask != nil ? "Isolating…" : "Cutout", systemImage: "person.crop.rectangle")
                    .font(.system(size: 11.5, weight: .semibold))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .foregroundStyle(edits.cutout ? mint : .white.opacity(0.75))
                    .background(edits.cutout ? mint.opacity(0.14) : .clear, in: Capsule())
            }
            .accessibilityAddTraits(edits.cutout ? .isSelected : [])
            .help("Remove background and save transparent PNG")
            .disabled(sourceImage == nil || cutoutTask != nil || isSaving)
        }
        .buttonStyle(.plain).padding(.vertical, 7).padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .background(Color(white: 0.075))
    }

    private static let controls: [(String, WritableKeyPath<EditorAdjust, Double>)] = [
        ("Exposure", \.exposure), ("Contrast", \.contrast), ("Highlights", \.highlights),
        ("Shadows", \.shadows), ("Whites", \.whites), ("Blacks", \.blacks),
        ("Ambiance", \.ambiance), ("Texture", \.texture), ("Clarity", \.clarity),
        ("Dehaze", \.dehaze), ("Saturation", \.saturation), ("Vibrance", \.vibrance),
        ("Warmth", \.warmth), ("Tint", \.tint), ("Brightness", \.brightness),
        ("Sharpness", \.sharpness), ("Vignette", \.vignette), ("Grain", \.grain)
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
        switch inspectorTab {
        case .light, .color, .effects, .selective:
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
        case .presets:
            browseTravel += abs(dx) >= abs(dy) ? dx : -dy
            let step = Int(browseTravel / 46)
            if step != 0 {
                browseTravel -= CGFloat(step * 46)
                let looks = customPresets + EditorLooks.all
                let current = looks.firstIndex { $0.adjust == edits.adjust } ?? 0
                edits.adjust = looks[min(looks.count - 1, max(0, current + step))].adjust
            }
        case .resize:
            edits.scale = max(0.01, min(1, edits.scale + dx / max(240, min(width, 720))))
        case .geometry:
            break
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
        guard inspectorTab == .geometry || inspectorTab == .resize else { return }
        if gestureStart == nil { gestureStart = edits }
        if inspectorTab == .resize {
            edits.scale = min(1, max(0.01, edits.scale * (1 + delta)))
        } else {
            let crop = (edits.crop ?? .full).scaled(by: 1 / max(0.1, 1 + delta))
            edits.crop = crop == .full ? nil : crop
        }
    }

    private func turn(_ degrees: CGFloat) {
        guard inspectorTab == .geometry else { return }
        if gestureStart == nil { gestureStart = edits }
        rotationTravel += degrees
        if abs(rotationTravel) >= 55 {
            edits = PhotoEditorEngine.turn(edits, clockwise: rotationTravel < 0)
            rotationTravel += rotationTravel < 0 ? 90 : -90
        }
    }

    private func handleCanvasTap(_ point: CGPoint, in size: CGSize) {
        guard size.width > 0, size.height > 0, inspectorTab == .selective else { return }
        let nx = Double(max(0, min(1, point.x / size.width)))
        let ny = Double(max(0, min(1, point.y / size.height)))
        if healModeActive {
            let srcX = nx + 0.06 <= 0.96 ? nx + 0.06 : max(0.04, nx - 0.06)
            let spot = HealSpot(x: nx, y: ny, sourceX: srcX, sourceY: ny, radius: healRadius / 100.0)
            mutate { $0.healSpots.append(spot) }
        } else if selectivePlacementActive {
            let pt = SelectiveControlPoint(name: "Pin \(edits.selectivePoints.count + 1)", x: nx, y: ny, brightness: 12, contrast: 14, saturation: 12, structure: 18)
            mutate { $0.selectivePoints.append(pt) }
            selectedPointId = pt.id
            selectivePlacementActive = false
        } else {
            // Select nearest control point if clicked close to one
            for pt in edits.selectivePoints {
                if hypot(pt.x - nx, pt.y - ny) < 0.06 {
                    selectedPointId = pt.id
                    return
                }
            }
        }
    }

    private func photo(_ image: NSImage) -> some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / image.size.width, proxy.size.height / image.size.height)
            let fitted = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let size = CGSize(width: fitted.width * viewport.scale, height: fitted.height * viewport.scale)
            let displayed = (detailFrame?.0 == previewEdits ? detailFrame?.1 : nil) ?? image

            ZStack {
                Image(nsImage: displayed).resizable().interpolation(.high)

                // Split-screen Before/After compare overlay
                if compareMode == .split && !comparingOriginal, let orig = originalNSImage {
                    Image(nsImage: orig).resizable().interpolation(.high)
                        .mask(alignment: .leading) {
                            Rectangle().frame(width: size.width * splitRatio)
                        }
                    SplitDividerOverlay(ratio: $splitRatio, size: size, mint: mint)
                }

                if inspectorTab == .geometry && !comparingOriginal { cropOverlay(size) }

                // Selective Control Point & Heal overlays
                if inspectorTab == .selective && !comparingOriginal {
                    selectiveAndHealOverlay(size)
                }

                TuneScrollView(
                    change: { dx, dy in tune(dx: dx, dy: dy, width: fitted.width) },
                    crop: { start, point in
                        guard inspectorTab == .geometry else { return }
                        if gestureStart == nil { gestureStart = edits }
                        let crop = gestureStart?.crop ?? .full
                        let changed = crop.dragged(from: start, to: point, in: size)
                        edits.crop = changed == .full ? nil : changed
                    },
                    tap: { pt in handleCanvasTap(pt, in: size) },
                    magnify: { delta, point, option in
                        if (inspectorTab != .geometry && inspectorTab != .resize) || option {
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
                        if inspectorTab == .light || inspectorTab == .color || inspectorTab == .effects {
                            mutate { $0.adjust[keyPath: Self.controls[selected].1] = 0 }
                        }
                    },
                    end: finishGesture
                )
            }
            .frame(width: size.width, height: size.height)
            .position(x: proxy.size.width / 2 + viewport.offset.width, y: proxy.size.height / 2 + viewport.offset.height)
            .onChange(of: zoomStep) { old, next in
                viewport.zoom(by: next > old ? 1.5 : 1 / 1.5, at: CGPoint(x: size.width / 2, y: size.height / 2),
                              fitted: fitted, canvas: proxy.size)
            }
            .onChange(of: fitted) { _, fit in viewport.pan(by: .zero, fitted: fit, canvas: proxy.size) }
            .overlay(alignment: .bottom) {
                Group {
                    if comparingOriginal {
                        Text("Original").studioBadge()
                    } else if compareMode == .split {
                        Text("Before  |  After").studioBadge()
                    } else if healModeActive {
                        Text("Click blemish to heal").studioBadge()
                    } else if selectivePlacementActive {
                        Text("Tap anywhere to drop Selective Control Point").studioBadge()
                    } else if inspectorTab == .light || inspectorTab == .effects {
                        adjustmentHUD
                    } else if inspectorTab == .presets {
                        Text((customPresets + EditorLooks.all).first { $0.adjust == edits.adjust }?.label ?? "Custom Look").studioBadge()
                    } else if inspectorTab == .resize {
                        let out = dimensions(edits)
                        Text("\(Int((edits.scale * 100).rounded()))%   ·   \(out.width) × \(out.height)").studioBadge()
                    }
                }
                .padding(.bottom, 18).allowsHitTesting(false)
            }
        }
        .padding(inspectorTab == .geometry ? 10 : 0)
    }

    private func selectiveAndHealOverlay(_ size: CGSize) -> some View {
        ZStack {
            ForEach(Array(edits.selectivePoints.enumerated()), id: \.element.id) { idx, pt in
                let isSel = selectedPointId == pt.id
                let cx = pt.x * size.width
                let cy = pt.y * size.height
                let ringDiameter = max(28, pt.radius * max(size.width, size.height) * 0.45)
                ZStack {
                    Circle()
                        .strokeBorder((isSel ? mint : Color.white).opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .frame(width: ringDiameter, height: ringDiameter)
                    Text("\(idx + 1)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(isSel ? .black : .white)
                        .frame(width: 22, height: 22)
                        .background(isSel ? mint : Color.black.opacity(0.72), in: Circle())
                        .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                }
                .position(x: cx, y: cy)
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { val in
                            selectedPointId = pt.id
                            if gestureStart == nil { gestureStart = edits }
                            if let i = edits.selectivePoints.firstIndex(where: { $0.id == pt.id }) {
                                edits.selectivePoints[i].x = max(0, min(1, Double(val.location.x / max(size.width, 1))))
                                edits.selectivePoints[i].y = max(0, min(1, Double(val.location.y / max(size.height, 1))))
                            }
                        }
                        .onEnded { _ in finishGesture() }
                )
            }
            ForEach(edits.healSpots) { spot in
                let rad = max(8, spot.radius * min(size.width, size.height))
                Circle()
                    .strokeBorder(Color.yellow.opacity(0.85), lineWidth: 1.5)
                    .frame(width: rad * 2, height: rad * 2)
                    .position(x: spot.x * size.width, y: spot.y * size.height)
                    .allowsHitTesting(false)
            }
        }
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

    private func applyAutoTone() {
        guard let src = sourceImage else { return }
        let auto = PhotoEditorEngine.autoTone(for: src, preservingGeometryFrom: edits.adjust)
        mutate { $0.adjust = auto }
    }

    private func saveCustomPreset(_ name: String) {
        let look = EditorLook(id: "custom-\(UUID().uuidString)", label: name, adjust: edits.adjust)
        customPresets.insert(look, at: 0)
        EditorLooks.saveCustomPresets(customPresets)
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
        exportFormat = nil
        loadTask?.cancel()
        renderTask?.cancel()
        renderTask = nil
        inspectorTab = .light
        sourceImage = nil
        detailSource = nil
        detailFrame = nil
        previewNSImage = nil
        originalNSImage = nil
        histogram = .empty
        edits = .identity
        undoStack = []
        redoStack = []
        loadError = nil
        selected = 0
        viewport = PhotoViewport()
        gestureStart = nil
        selectedPointId = nil
        selectivePlacementActive = false
        healModeActive = false
        let url = URL(fileURLWithPath: path)
        loadTask = Task { @MainActor in
            do {
                let (size, preview, detail, origHist) = try await Task.detached(priority: .userInitiated) {
                    let full = try ImageEngine.decodeCGImage(at: url)
                    let detail = max(full.width, full.height) > 1600 ? ImageEngine.resize(full, rule: .maxEdge(4096)) : nil
                    let prev = ImageEngine.resize(full, rule: .maxEdge(1600))
                    let hist = PhotoEditorEngine.histogram(for: prev)
                    return (CGSize(width: full.width, height: full.height), prev, detail, hist)
                }.value
                guard !Task.isCancelled else { return }
                originalSize = size
                sourceImage = preview
                detailSource = detail
                originalNSImage = NSImage(cgImage: preview, size: NSSize(width: preview.width, height: preview.height))
                histogram = origHist
                refreshPreview()
            } catch {
                if !Task.isCancelled { loadError = error.localizedDescription }
            }
        }
    }

    private var previewEdits: EditorEdits {
        if comparingOriginal { return .identity }
        var value = edits
        if inspectorTab == .geometry { value.crop = nil }
        value.scale = 1
        return value
    }

    private func refreshPreview() {
        guard let src = sourceImage, renderTask == nil else { return }
        renderTask = Task { @MainActor in
            while !Task.isCancelled {
                let value = previewEdits
                let input = value.cutout ? (foreground?.preview ?? src) : src
                guard let pair = await previewRenderer.render(input, edits: value),
                      !Task.isCancelled else { return }
                previewNSImage = NSImage(cgImage: pair.rendered, size: NSSize(width: pair.rendered.width, height: pair.rendered.height))
                originalNSImage = NSImage(cgImage: pair.base, size: NSSize(width: pair.base.width, height: pair.base.height))
                let hist = await Task.detached(priority: .utility) { PhotoEditorEngine.histogram(for: pair.rendered) }.value
                if !Task.isCancelled { histogram = hist }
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
        let fmt = exportFormat
        let subject = edits.cutout ? foreground?.full : nil
        let outDir = toDownloads ? AppPaths.downloadsDir : nil
        let oxi = vm.moduleManager.binaryPath(for: .oxipngOptimizer)
        Task.detached {
            do {
                let saved = try PhotoEditorEngine.saveEdited(input: url, edits: currentEdits, outDir: outDir, quality: exportQuality, oxipngPath: oxi, foreground: subject, format: fmt)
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

private struct SplitDividerOverlay: View {
    @Binding var ratio: CGFloat
    let size: CGSize
    let mint: Color

    var body: some View {
        let x = size.width * ratio
        ZStack {
            Rectangle().fill(.white.opacity(0.9)).frame(width: 2, height: size.height)
            Circle()
                .fill(mint)
                .frame(width: 26, height: 26)
                .overlay(
                    Image(systemName: "arrow.left.and.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.black)
                )
                .shadow(radius: 4)
        }
        .position(x: x, y: size.height / 2)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { val in
                    ratio = max(0.05, min(0.95, val.location.x / max(size.width, 1)))
                }
        )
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
    var onDoubleClick: (() -> Void)? = nil
    final class Handle: NSView {
        var onDoubleClick: (() -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2, let onDoubleClick {
                onDoubleClick()
                return
            }
            window?.performDrag(with: event)
        }
    }
    func makeNSView(context: Context) -> Handle {
        let handle = Handle()
        handle.onDoubleClick = onDoubleClick
        return handle
    }
    func updateNSView(_ view: Handle, context: Context) {
        view.onDoubleClick = onDoubleClick
    }
}

private struct TuneScrollView: NSViewRepresentable {
    var change: (CGFloat, CGFloat) -> Void
    var crop: (CGPoint, CGPoint) -> Void
    var tap: (CGPoint) -> Void
    var magnify: (CGFloat, CGPoint, Bool) -> Void
    var pan: (CGSize) -> Bool
    var turn: (CGFloat) -> Void
    var reset: () -> Void
    var end: () -> Void

    final class Surface: NSView {
        var input: TuneScrollView?
        private var start = CGPoint.zero
        private var didDrag = false
        private var wheelEnd: DispatchWorkItem?
        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            wheelEnd?.cancel()
            input?.end()
            didDrag = false
            start = convert(event.locationInWindow, from: nil)
            if event.clickCount == 2 { input?.reset() }
        }
        override func mouseDragged(with event: NSEvent) {
            didDrag = true
            if !event.modifierFlags.contains(.shift),
               input?.pan(CGSize(width: event.deltaX, height: event.deltaY)) == true { return }
            input?.change(event.deltaX, event.deltaY)
            input?.crop(start, convert(event.locationInWindow, from: nil))
        }
        override func mouseUp(with event: NSEvent) {
            let endPt = convert(event.locationInWindow, from: nil)
            if !didDrag && hypot(endPt.x - start.x, endPt.y - start.y) < 4 {
                input?.tap(endPt)
            }
            input?.end()
        }
        private var pinchMonitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let pinchMonitor { NSEvent.removeMonitor(pinchMonitor); self.pinchMonitor = nil }
            guard window != nil else { return }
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

    func render(_ source: CGImage, edits: EditorEdits) -> (rendered: CGImage, base: CGImage)? {
        guard !Task.isCancelled else { return nil }
        var transform = edits
        transform.adjust = .none
        transform.selectivePoints = []
        transform.healSpots = []
        if input !== source || geometry != transform {
            input = source
            geometry = transform
            base = PhotoEditorEngine.render(source, edits: transform)
        }
        guard let base else { return nil }
        var color = EditorEdits.identity
        color.adjust = edits.adjust
        color.selectivePoints = edits.selectivePoints
        color.healSpots = edits.healSpots
        return (PhotoEditorEngine.render(base, edits: color), base)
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
