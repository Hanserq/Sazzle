import AppKit
import SwiftUI

enum PhotoInspectorTab: String, CaseIterable, Identifiable {
    case light = "Light"
    case color = "Color"
    case effects = "Effects"
    case selective = "Selective"
    case presets = "Presets"
    case geometry = "Crop & Geo"
    case resize = "Resize"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .light: return "sun.max"
        case .color: return "paintpalette"
        case .effects: return "sparkles"
        case .selective: return "target"
        case .presets: return "camera.filters"
        case .geometry: return "crop.rotate"
        case .resize: return "arrow.up.left.and.arrow.down.right"
        }
    }
}

struct PhotoHistogramCard: View {
    let histogram: PhotoHistogram
    let hasImage: Bool
    let onAutoTone: () -> Void
    let mint: Color

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    Circle().fill(histogram.shadowClipped ? Color.blue : Color.white.opacity(0.2))
                        .frame(width: 6, height: 6)
                        .help(histogram.shadowClipped ? "Shadows clipping" : "No shadow clipping")
                    Text("HISTOGRAM")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                    Circle().fill(histogram.highlightClipped ? Color.red : Color.white.opacity(0.2))
                        .frame(width: 6, height: 6)
                        .help(histogram.highlightClipped ? "Highlights clipping" : "No highlight clipping")
                }
                Spacer()
                Button(action: onAutoTone) {
                    Label("Auto", systemImage: "wand.and.stars")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(mint.opacity(0.16), in: Capsule())
                        .foregroundStyle(mint)
                }
                .buttonStyle(.plain)
                .disabled(!hasImage)
                .help("Lightroom-style histogram Auto Tone")
            }

            Canvas { ctx, size in
                func drawChannel(_ bins: [Double], color: Color, stroke: Bool = false) {
                    guard bins.count > 1 else { return }
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: size.height))
                    for i in bins.indices {
                        let x = CGFloat(i) / CGFloat(bins.count - 1) * size.width
                        let y = size.height - CGFloat(bins[i]) * (size.height - 4)
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                    path.addLine(to: CGPoint(x: size.width, y: size.height))
                    path.closeSubpath()
                    ctx.fill(path, with: .color(color))
                    if stroke {
                        var line = Path()
                        for i in bins.indices {
                            let x = CGFloat(i) / CGFloat(bins.count - 1) * size.width
                            let y = size.height - CGFloat(bins[i]) * (size.height - 4)
                            if i == 0 { line.move(to: CGPoint(x: x, y: y)) }
                            else { line.addLine(to: CGPoint(x: x, y: y)) }
                        }
                        ctx.stroke(line, with: .color(.white.opacity(0.55)), lineWidth: 1)
                    }
                }
                drawChannel(histogram.red, color: Color.red.opacity(0.34))
                drawChannel(histogram.green, color: Color.green.opacity(0.30))
                drawChannel(histogram.blue, color: Color.blue.opacity(0.34))
                drawChannel(histogram.luma, color: Color.white.opacity(0.16), stroke: true)
            }
            .frame(height: 66)
            .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.08)))
        }
        .padding(10)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct PhotoProSlider: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double> = -100...100
    var defaultValue: Double = 0
    let mint: Color
    var suffix: String = ""

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.86))
                Spacer()
                let rounded = Int(value.rounded())
                Text(rounded > 0 && range.lowerBound < 0 ? "+\(rounded)\(suffix)" : "\(rounded)\(suffix)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(abs(value - defaultValue) > 0.4 ? mint : .secondary)
                    .onTapGesture(count: 2) { value = defaultValue }
            }
            Slider(value: $value, in: range)
                .controlSize(.small)
                .tint(mint)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { value = defaultValue }
    }
}

struct ToneCurveGraph: View {
    @Binding var curve: ToneCurveAdjust
    let mint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("TONE CURVE")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !curve.isIdentity {
                    Button("Reset") { curve = .none }
                        .buttonStyle(.borderless)
                        .font(.system(size: 10.5))
                        .foregroundStyle(mint)
                }
            }
            Canvas { ctx, size in
                // Grid + Diagonal reference
                var grid = Path()
                for t in [0.25, 0.5, 0.75] {
                    grid.move(to: CGPoint(x: size.width * t, y: 0))
                    grid.addLine(to: CGPoint(x: size.width * t, y: size.height))
                    grid.move(to: CGPoint(x: 0, y: size.height * t))
                    grid.addLine(to: CGPoint(x: size.width, y: size.height * t))
                }
                ctx.stroke(grid, with: .color(.white.opacity(0.08)), lineWidth: 0.75)
                var diag = Path()
                diag.move(to: CGPoint(x: 0, y: size.height))
                diag.addLine(to: CGPoint(x: size.width, y: 0))
                ctx.stroke(diag, with: .color(.white.opacity(0.18)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                let pts: [CGPoint] = [
                    CGPoint(x: 0, y: size.height * (1 - max(0, min(1, curve.blacks / 350.0)))),
                    CGPoint(x: size.width * 0.25, y: size.height * (1 - max(0, min(1, 0.25 + curve.shadows / 250.0)))),
                    CGPoint(x: size.width * 0.50, y: size.height * (1 - max(0, min(1, 0.50 + curve.midtones / 250.0)))),
                    CGPoint(x: size.width * 0.75, y: size.height * (1 - max(0, min(1, 0.75 + curve.highlights / 250.0)))),
                    CGPoint(x: size.width, y: size.height * (1 - max(0, min(1, 1.0 + curve.whites / 350.0))))
                ]
                var line = Path()
                line.move(to: pts[0])
                for p in pts.dropFirst() { line.addLine(to: p) }
                ctx.stroke(line, with: .color(mint), lineWidth: 2)
                for p in pts {
                    let dot = Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7))
                    ctx.fill(dot, with: .color(.white))
                }
            }
            .frame(height: 82)
            .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.08)))

            PhotoProSlider(title: "Highlights", value: $curve.highlights, range: -50...50, mint: mint)
            PhotoProSlider(title: "Midtones", value: $curve.midtones, range: -50...50, mint: mint)
            PhotoProSlider(title: "Shadows", value: $curve.shadows, range: -50...50, mint: mint)
            PhotoProSlider(title: "Blacks Lift", value: $curve.blacks, range: -50...50, mint: mint)
        }
        .padding(10)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct PhotoRightInspectorPanel: View {
    @Binding var tab: PhotoInspectorTab
    @Binding var edits: EditorEdits
    @Binding var selectedBand: HSLBand
    @Binding var selectedPointId: UUID?
    @Binding var selectivePlacementActive: Bool
    @Binding var healModeActive: Bool
    @Binding var healRadius: Double

    let sourceImage: CGImage?
    let customPresets: [EditorLook]
    let histogram: PhotoHistogram
    let originalDimensions: CGSize
    let mint: Color
    let onCommit: (EditorEdits) -> Void
    let onMutate: ((inout EditorEdits) -> Void) -> Void
    let onAutoTone: () -> Void
    let onSaveCustomPreset: (String) -> Void
    let onApplyAspect: (Double) -> Void

    @State private var presetName = ""
    @State private var savingPreset = false

    private var activeBandIndex: Int { selectedBand.rawValue }

    private func sliderBinding(_ keyPath: WritableKeyPath<EditorAdjust, Double>) -> Binding<Double> {
        Binding(
            get: { edits.adjust[keyPath: keyPath] },
            set: { next in
                var copy = edits
                copy.adjust[keyPath: keyPath] = next
                edits = copy
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    PhotoHistogramCard(
                        histogram: histogram,
                        hasImage: sourceImage != nil,
                        onAutoTone: onAutoTone,
                        mint: mint
                    )

                    switch tab {
                    case .light:
                        lightSection
                    case .color:
                        colorSection
                    case .effects:
                        effectsSection
                    case .selective:
                        selectiveSection
                    case .presets:
                        presetsSection
                    case .geometry:
                        geometrySection
                    case .resize:
                        resizeSection
                    }
                }
                .padding(12)
            }
        }
        .frame(width: 288)
        .background(Color(white: 0.085))
    }

    private var lightSection: some View {
        VStack(spacing: 12) {
            VStack(spacing: 8) {
                sectionHeader("EXPOSURE & TONE") {
                    onMutate {
                        $0.adjust.exposure = 0
                        $0.adjust.contrast = 0
                        $0.adjust.brightness = 0
                        $0.adjust.highlights = 0
                        $0.adjust.shadows = 0
                        $0.adjust.whites = 0
                        $0.adjust.blacks = 0
                    }
                }
                PhotoProSlider(title: "Exposure", value: sliderBinding(\.exposure), mint: mint)
                PhotoProSlider(title: "Contrast", value: sliderBinding(\.contrast), mint: mint)
                PhotoProSlider(title: "Highlights", value: sliderBinding(\.highlights), mint: mint)
                PhotoProSlider(title: "Shadows", value: sliderBinding(\.shadows), mint: mint)
                PhotoProSlider(title: "Whites", value: sliderBinding(\.whites), mint: mint)
                PhotoProSlider(title: "Blacks", value: sliderBinding(\.blacks), mint: mint)
                PhotoProSlider(title: "Brightness", value: sliderBinding(\.brightness), mint: mint)
            }
            .padding(10)
            .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))

            ToneCurveGraph(
                curve: Binding(
                    get: { edits.adjust.curve },
                    set: { next in
                        var copy = edits
                        copy.adjust.curve = next
                        edits = copy
                    }
                ),
                mint: mint
            )
        }
    }

    private var colorSection: some View {
        VStack(spacing: 12) {
            VStack(spacing: 8) {
                sectionHeader("WHITE BALANCE & COLOR") {
                    onMutate {
                        $0.adjust.warmth = 0
                        $0.adjust.tint = 0
                        $0.adjust.vibrance = 0
                        $0.adjust.saturation = 0
                    }
                }
                PhotoProSlider(title: "Temp", value: sliderBinding(\.warmth), mint: mint)
                PhotoProSlider(title: "Tint", value: sliderBinding(\.tint), mint: mint)
                PhotoProSlider(title: "Vibrance", value: sliderBinding(\.vibrance), mint: mint)
                PhotoProSlider(title: "Saturation", value: sliderBinding(\.saturation), mint: mint)
            }
            .padding(10)
            .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 8) {
                sectionHeader("COLOR MIXER (HSL)") {
                    onMutate { $0.adjust.hsl = .none }
                }
                HStack(spacing: 6) {
                    ForEach(HSLBand.allCases) { band in
                        let c = bandColor(band)
                        Button {
                            selectedBand = band
                        } label: {
                            Circle()
                                .fill(c)
                                .frame(width: 20, height: 20)
                                .overlay(
                                    Circle().strokeBorder(.white, lineWidth: selectedBand == band ? 2 : 0)
                                )
                                .overlay {
                                    if hslBandModified(band) {
                                        Circle().fill(.white).frame(width: 4, height: 4)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .help(band.label)
                    }
                }
                Text(selectedBand.label)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(bandColor(selectedBand))
                PhotoProSlider(
                    title: "Hue",
                    value: Binding(
                        get: { edits.adjust.hsl.hue[activeBandIndex] },
                        set: { v in var c = edits; c.adjust.hsl.hue[activeBandIndex] = v; edits = c }
                    ),
                    mint: mint
                )
                PhotoProSlider(
                    title: "Saturation",
                    value: Binding(
                        get: { edits.adjust.hsl.saturation[activeBandIndex] },
                        set: { v in var c = edits; c.adjust.hsl.saturation[activeBandIndex] = v; edits = c }
                    ),
                    mint: mint
                )
                PhotoProSlider(
                    title: "Luminance",
                    value: Binding(
                        get: { edits.adjust.hsl.luminance[activeBandIndex] },
                        set: { v in var c = edits; c.adjust.hsl.luminance[activeBandIndex] = v; edits = c }
                    ),
                    mint: mint
                )
            }
            .padding(10)
            .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))

            VStack(spacing: 8) {
                sectionHeader("COLOR GRADING (SPLIT TONE)") {
                    onMutate {
                        $0.adjust.shadowSat = 0
                        $0.adjust.highlightSat = 0
                        $0.adjust.colorBalance = 0
                    }
                }
                PhotoProSlider(title: "Shadows Hue", value: sliderBinding(\.shadowHue), range: 0...360, mint: mint, suffix: "°")
                PhotoProSlider(title: "Shadows Tint", value: sliderBinding(\.shadowSat), range: 0...100, mint: mint)
                PhotoProSlider(title: "Highlights Hue", value: sliderBinding(\.highlightHue), range: 0...360, mint: mint, suffix: "°")
                PhotoProSlider(title: "Highlights Tint", value: sliderBinding(\.highlightSat), range: 0...100, mint: mint)
                PhotoProSlider(title: "Balance", value: sliderBinding(\.colorBalance), mint: mint)
            }
            .padding(10)
            .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var effectsSection: some View {
        VStack(spacing: 12) {
            VStack(spacing: 8) {
                sectionHeader("PRESENCE & SNAPSEED AMBIANCE") {
                    onMutate {
                        $0.adjust.ambiance = 0
                        $0.adjust.texture = 0
                        $0.adjust.clarity = 0
                        $0.adjust.dehaze = 0
                        $0.adjust.fade = 0
                    }
                }
                PhotoProSlider(title: "Ambiance", value: sliderBinding(\.ambiance), mint: mint)
                PhotoProSlider(title: "Texture", value: sliderBinding(\.texture), mint: mint)
                PhotoProSlider(title: "Clarity", value: sliderBinding(\.clarity), mint: mint)
                PhotoProSlider(title: "Dehaze", value: sliderBinding(\.dehaze), mint: mint)
                PhotoProSlider(title: "Fade Matte", value: sliderBinding(\.fade), range: 0...100, mint: mint)
            }
            .padding(10)
            .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))

            VStack(spacing: 8) {
                sectionHeader("DETAIL, VIGNETTE & GRAIN") {
                    onMutate {
                        $0.adjust.sharpness = 0
                        $0.adjust.noiseReduction = 0
                        $0.adjust.vignette = 0
                        $0.adjust.vignetteMidpoint = 50
                        $0.adjust.grain = 0
                    }
                }
                PhotoProSlider(title: "Sharpness", value: sliderBinding(\.sharpness), mint: mint)
                PhotoProSlider(title: "Noise Reduction", value: sliderBinding(\.noiseReduction), range: 0...100, mint: mint)
                PhotoProSlider(title: "Vignette", value: sliderBinding(\.vignette), mint: mint)
                PhotoProSlider(title: "Vignette Midpoint", value: sliderBinding(\.vignetteMidpoint), range: 0...100, defaultValue: 50, mint: mint)
                PhotoProSlider(title: "Film Grain", value: sliderBinding(\.grain), range: 0...100, mint: mint)
            }
            .padding(10)
            .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var selectiveSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("SNAPSEED SELECTIVE PINS")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button {
                        healModeActive = false
                        selectivePlacementActive.toggle()
                    } label: {
                        Label(selectivePlacementActive ? "Tap Photo to Pin…" : "Add Control Point", systemImage: "plus.viewfinder")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(selectivePlacementActive ? mint : Color.white.opacity(0.18))
                    .foregroundStyle(selectivePlacementActive ? .black : .white)
                    .controlSize(.small)
                }

                if !edits.selectivePoints.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(edits.selectivePoints.enumerated()), id: \.element.id) { idx, pt in
                                Button("Pin \(idx + 1)") { selectedPointId = pt.id }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                    .tint(selectedPointId == pt.id ? mint : .secondary)
                            }
                        }
                    }
                }

                if let activeId = selectedPointId,
                   let idx = edits.selectivePoints.firstIndex(where: { $0.id == activeId }) {
                    VStack(spacing: 7) {
                        HStack {
                            Text("Control Point \(idx + 1)").font(.caption.bold()).foregroundStyle(mint)
                            Spacer()
                            Button("Delete") {
                                onMutate { $0.selectivePoints.removeAll { $0.id == activeId } }
                                selectedPointId = edits.selectivePoints.first?.id
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.red)
                            .font(.caption)
                        }
                        PhotoProSlider(
                            title: "Radius",
                            value: Binding(
                                get: { edits.selectivePoints[idx].radius * 100 },
                                set: { v in var c = edits; c.selectivePoints[idx].radius = v / 100; edits = c }
                            ),
                            range: 6...75, defaultValue: 28, mint: mint, suffix: "%"
                        )
                        PhotoProSlider(
                            title: "Brightness",
                            value: Binding(
                                get: { edits.selectivePoints[idx].brightness },
                                set: { v in var c = edits; c.selectivePoints[idx].brightness = v; edits = c }
                            ),
                            mint: mint
                        )
                        PhotoProSlider(
                            title: "Contrast",
                            value: Binding(
                                get: { edits.selectivePoints[idx].contrast },
                                set: { v in var c = edits; c.selectivePoints[idx].contrast = v; edits = c }
                            ),
                            mint: mint
                        )
                        PhotoProSlider(
                            title: "Saturation",
                            value: Binding(
                                get: { edits.selectivePoints[idx].saturation },
                                set: { v in var c = edits; c.selectivePoints[idx].saturation = v; edits = c }
                            ),
                            mint: mint
                        )
                        PhotoProSlider(
                            title: "Structure",
                            value: Binding(
                                get: { edits.selectivePoints[idx].structure },
                                set: { v in var c = edits; c.selectivePoints[idx].structure = v; edits = c }
                            ),
                            mint: mint
                        )
                    }
                    .padding(.top, 4)
                } else {
                    Text("Click \"Add Control Point\", then tap anywhere on the photo to boost sky, face, or shadow detail locally.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(10)
            .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 8) {
                Text("SPOT HEALING BRUSH")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                Button {
                    selectivePlacementActive = false
                    healModeActive.toggle()
                } label: {
                    Label(healModeActive ? "Click Blemishes on Photo…" : "Enable Spot Heal", systemImage: "bandage")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(healModeActive ? mint : Color.white.opacity(0.18))
                .foregroundStyle(healModeActive ? .black : .white)
                .controlSize(.small)

                PhotoProSlider(title: "Brush Size", value: $healRadius, range: 1...12, defaultValue: 3.5, mint: mint, suffix: "%")

                HStack {
                    Text("\(edits.healSpots.count) healed spot\(edits.healSpots.count == 1 ? "" : "s")")
                        .font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    if !edits.healSpots.isEmpty {
                        Button("Undo Spot") { onMutate { _ = $0.healSpots.popLast() } }
                            .font(.caption).buttonStyle(.borderless)
                        Button("Clear") { onMutate { $0.healSpots.removeAll() } }
                            .font(.caption).buttonStyle(.borderless).foregroundStyle(.red)
                    }
                }
            }
            .padding(10)
            .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var presetsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("LIGHTROOM & SNAPSEED LOOKS")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("+ Save") { savingPreset.toggle() }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(mint)
            }
            if savingPreset {
                HStack {
                    TextField("Preset name", text: $presetName).textFieldStyle(.roundedBorder).controlSize(.small)
                    Button("Save") {
                        let clean = presetName.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !clean.isEmpty {
                            onSaveCustomPreset(clean)
                            presetName = ""
                            savingPreset = false
                        }
                    }.buttonStyle(.borderedProminent).tint(mint).foregroundStyle(.black).controlSize(.small)
                }
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(customPresets + EditorLooks.all) { look in
                    let active = edits.adjust == look.adjust
                    Button {
                        onMutate { $0.adjust = look.adjust }
                    } label: {
                        VStack(spacing: 4) {
                            PresetThumbPreview(source: sourceImage, look: look)
                                .frame(height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(active ? mint : .white.opacity(0.1), lineWidth: active ? 2 : 0.8))
                            Text(look.label)
                                .font(.system(size: 10.5, weight: active ? .bold : .medium))
                                .foregroundStyle(active ? mint : .white)
                                .lineLimit(1)
                        }
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private var geometrySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 10) {
                Text("ROTATE & FLIP")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 10) {
                    Button { onMutate { $0 = PhotoEditorEngine.turn($0, clockwise: false) } } label: { Image(systemName: "rotate.left") }
                    Button { onMutate { $0 = PhotoEditorEngine.turn($0, clockwise: true) } } label: { Image(systemName: "rotate.right") }
                    Button { onMutate { $0 = PhotoEditorEngine.flip($0, horizontal: true) } } label: { Image(systemName: "arrow.left.and.right") }
                    Button { onMutate { $0 = PhotoEditorEngine.flip($0, horizontal: false) } } label: { Image(systemName: "arrow.up.and.down") }
                }
                .buttonStyle(.bordered).controlSize(.small)

                Divider()
                Text("ASPECT RATIO")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    Button("1:1") { onApplyAspect(1) }
                    Button("4:5") { onApplyAspect(0.8) }
                    Button("3:2") { onApplyAspect(1.5) }
                    Button("16:9") { onApplyAspect(16.0 / 9) }
                    Button("9:16") { onApplyAspect(9.0 / 16) }
                    Button("Reset") { onMutate { $0.crop = nil } }.foregroundStyle(mint)
                }
                .buttonStyle(.bordered).controlSize(.mini)
            }
            .padding(10)
            .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))

            VStack(spacing: 8) {
                sectionHeader("STRAIGHTEN & PERSPECTIVE") {
                    onMutate {
                        $0.straighten = 0
                        $0.perspectiveV = 0
                        $0.perspectiveH = 0
                    }
                }
                PhotoProSlider(
                    title: "Straighten",
                    value: Binding(get: { edits.straighten }, set: { var c = edits; c.straighten = $0; edits = c }),
                    range: -45...45, mint: mint, suffix: "°"
                )
                PhotoProSlider(
                    title: "Vertical Keystone",
                    value: Binding(get: { edits.perspectiveV }, set: { var c = edits; c.perspectiveV = $0; edits = c }),
                    range: -45...45, mint: mint, suffix: "°"
                )
                PhotoProSlider(
                    title: "Horizontal Keystone",
                    value: Binding(get: { edits.perspectiveH }, set: { var c = edits; c.perspectiveH = $0; edits = c }),
                    range: -45...45, mint: mint, suffix: "°"
                )
            }
            .padding(10)
            .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var resizeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("EXPORT DIMENSIONS")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach([100, 75, 50, 25], id: \.self) { percent in
                    Button("\(percent)%") { onMutate { $0.scale = Double(percent) / 100 } }
                        .buttonStyle(.bordered).controlSize(.small)
                        .tint(Int((edits.scale * 100).rounded()) == percent ? mint : .secondary)
                }
            }
            Text("MAX EDGE")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach([3840, 2560, 1920, 1280, 1080, 800], id: \.self) { edge in
                    Button("\(edge) px") {
                        var unscaled = edits
                        unscaled.scale = 1
                        let size = PhotoEditorEngine.outputSize(
                            originalWidth: Int(originalDimensions.width),
                            originalHeight: Int(originalDimensions.height),
                            edits: unscaled
                        )
                        onMutate { $0.scale = min(1, Double(edge) / Double(max(size.width, size.height))) }
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                }
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
    }

    private func sectionHeader(_ title: String, reset: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
            Spacer()
            Button("Reset", action: reset).buttonStyle(.borderless).font(.system(size: 10.5)).foregroundStyle(mint)
        }
    }

    private func hslBandModified(_ band: HSLBand) -> Bool {
        let i = band.rawValue
        return abs(edits.adjust.hsl.hue[i]) > 0.5 || abs(edits.adjust.hsl.saturation[i]) > 0.5 || abs(edits.adjust.hsl.luminance[i]) > 0.5
    }

    private func bandColor(_ band: HSLBand) -> Color {
        switch band {
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .aqua: return .cyan
        case .blue: return .blue
        case .purple: return .purple
        case .magenta: return .pink
        }
    }
}

private struct PresetThumbPreview: View {
    let source: CGImage?
    let look: EditorLook
    @State private var thumb: CGImage?

    var body: some View {
        Color(white: 0.16)
            .overlay {
                if let thumb {
                    Image(decorative: thumb, scale: 1).resizable().scaledToFill()
                }
            }
            .task(id: look.id) {
                guard let source else { return }
                let adj = look.adjust
                let img = await Task.detached(priority: .utility) {
                    var edits = EditorEdits.identity
                    edits.adjust = adj
                    return PhotoEditorEngine.render(ImageEngine.resize(source, rule: .maxEdge(180)), edits: edits)
                }.value
                if !Task.isCancelled { thumb = img }
            }
    }
}
