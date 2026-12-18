import CoreGraphics
import CoreImage
import Foundation

public struct EditorCrop: Equatable, Codable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public func rect(in size: CGSize) -> CGRect {
        CGRect(x: x * size.width, y: y * size.height, width: width * size.width, height: height * size.height)
    }

    // Resolve handles against the original frame so they never switch mid-drag.
    public func dragged(from start: CGPoint, to end: CGPoint, in size: CGSize) -> EditorCrop {
        guard size.width > 0, size.height > 0 else { return self }
        let r = rect(in: size)
        let hitX = min(12, r.width / 3), hitY = min(12, r.height / 3)
        let left = abs(start.x - r.minX) <= hitX, right = abs(start.x - r.maxX) <= hitX
        let top = abs(start.y - r.minY) <= hitY, bottom = abs(start.y - r.maxY) <= hitY
        func clamp(_ x: CGFloat, _ hi: CGFloat) -> CGFloat { max(0, min(x, hi)) }
        var box = r
        if r.insetBy(dx: -hitX, dy: -hitY).contains(start) && (left || right || top || bottom) {
            let minW = min(22, r.width), minH = min(22, r.height)
            if left { box.origin.x = clamp(end.x, r.maxX - minW); box.size.width = r.maxX - box.minX }
            if right { box.size.width = max(minW, clamp(end.x - r.minX, size.width - r.minX)) }
            if top { box.origin.y = clamp(end.y, r.maxY - minH); box.size.height = r.maxY - box.minY }
            if bottom { box.size.height = max(minH, clamp(end.y - r.minY, size.height - r.minY)) }
        } else if self != .full && r.contains(start) {
            box.origin.x = clamp(r.minX + end.x - start.x, size.width - r.width)
            box.origin.y = clamp(r.minY + end.y - start.y, size.height - r.height)
        } else {
            let x = clamp(end.x, size.width), y = clamp(end.y, size.height)
            guard abs(x - start.x) >= 12, abs(y - start.y) >= 12 else { return self }
            box = CGRect(x: min(start.x, x), y: min(start.y, y), width: abs(x - start.x), height: abs(y - start.y))
        }
        return EditorCrop(x: box.minX / size.width, y: box.minY / size.height,
                          width: box.width / size.width, height: box.height / size.height)
    }

    public func scaled(by factor: Double) -> EditorCrop {
        let k = min(1 / max(width, height), max(factor, 0.04 / min(width, height)))
        let w = width * k, h = height * k
        return EditorCrop(x: max(0, min(1 - w, x + (width - w) / 2)),
                          y: max(0, min(1 - h, y + (height - h) / 2)), width: w, height: h)
    }

    public static let full = EditorCrop(x: 0, y: 0, width: 1, height: 1)
}

public enum HSLBand: Int, CaseIterable, Codable, Identifiable {
    case red = 0, orange, yellow, green, aqua, blue, purple, magenta

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .red: return "Red"
        case .orange: return "Orange"
        case .yellow: return "Yellow"
        case .green: return "Green"
        case .aqua: return "Aqua"
        case .blue: return "Blue"
        case .purple: return "Purple"
        case .magenta: return "Magenta"
        }
    }

    /// Center hue in [0, 360)
    public var centerHue: Double {
        switch self {
        case .red: return 0
        case .orange: return 30
        case .yellow: return 60
        case .green: return 120
        case .aqua: return 180
        case .blue: return 240
        case .purple: return 280
        case .magenta: return 320
        }
    }
}

public struct HSLAdjustment: Equatable, Codable {
    public var hue: [Double]        // 8 bands, -100..100 (maps to +/- 30 deg)
    public var saturation: [Double] // 8 bands, -100..100
    public var luminance: [Double]  // 8 bands, -100..100

    public init(
        hue: [Double] = Array(repeating: 0, count: 8),
        saturation: [Double] = Array(repeating: 0, count: 8),
        luminance: [Double] = Array(repeating: 0, count: 8)
    ) {
        self.hue = hue.count == 8 ? hue : Array(repeating: 0, count: 8)
        self.saturation = saturation.count == 8 ? saturation : Array(repeating: 0, count: 8)
        self.luminance = luminance.count == 8 ? luminance : Array(repeating: 0, count: 8)
    }

    public static let none = HSLAdjustment()
    public var isIdentity: Bool { self == .none }
}

public struct ToneCurveAdjust: Equatable, Codable {
    public var blacks: Double = 0      // -50..50
    public var shadows: Double = 0     // -50..50
    public var midtones: Double = 0    // -50..50
    public var highlights: Double = 0  // -50..50
    public var whites: Double = 0      // -50..50

    public init(blacks: Double = 0, shadows: Double = 0, midtones: Double = 0, highlights: Double = 0, whites: Double = 0) {
        self.blacks = blacks
        self.shadows = shadows
        self.midtones = midtones
        self.highlights = highlights
        self.whites = whites
    }

    public static let none = ToneCurveAdjust()
    public var isIdentity: Bool { self == .none }
}

public struct SelectiveControlPoint: Identifiable, Equatable, Codable {
    public let id: UUID
    public var name: String
    public var x: Double          // normalized 0..1 from left
    public var y: Double          // normalized 0..1 from top (view space)
    public var radius: Double = 0.28 // normalized fraction of max(w, h), 0.06..0.75
    public var brightness: Double = 0 // -100..100
    public var contrast: Double = 0   // -100..100
    public var saturation: Double = 0 // -100..100
    public var structure: Double = 0  // -100..100

    public init(
        id: UUID = UUID(),
        name: String = "Point",
        x: Double,
        y: Double,
        radius: Double = 0.28,
        brightness: Double = 0,
        contrast: Double = 0,
        saturation: Double = 0,
        structure: Double = 0
    ) {
        self.id = id
        self.name = name
        self.x = x
        self.y = y
        self.radius = radius
        self.brightness = brightness
        self.contrast = contrast
        self.saturation = saturation
        self.structure = structure
    }
}

public struct HealSpot: Identifiable, Equatable, Codable {
    public let id: UUID
    public var x: Double      // target center x (0..1 from left)
    public var y: Double      // target center y (0..1 from top)
    public var sourceX: Double
    public var sourceY: Double
    public var radius: Double // normalized fraction of min(w, h), 0.01..0.15

    public init(
        id: UUID = UUID(),
        x: Double,
        y: Double,
        sourceX: Double,
        sourceY: Double,
        radius: Double = 0.035
    ) {
        self.id = id
        self.x = x
        self.y = y
        self.sourceX = sourceX
        self.sourceY = sourceY
        self.radius = radius
    }
}

public struct EditorAdjust: Equatable, Codable {
    public var brightness: Double // -100..100
    public var contrast: Double   // -100..100
    public var saturation: Double // -100..100
    public var warmth: Double     // -100..100

    public var exposure = 0.0
    public var highlights = 0.0
    public var shadows = 0.0
    public var whites = 0.0
    public var blacks = 0.0
    public var vibrance = 0.0
    public var tint = 0.0
    public var texture = 0.0
    public var clarity = 0.0
    public var ambiance = 0.0
    public var dehaze = 0.0
    public var fade = 0.0
    public var sharpness = 0.0
    public var noiseReduction = 0.0
    public var vignette = 0.0
    public var vignetteMidpoint = 50.0
    public var grain = 0.0

    // Lightroom Color Grading & Split Toning
    public var shadowHue = 0.0      // 0..360
    public var shadowSat = 0.0      // 0..100
    public var highlightHue = 0.0   // 0..360
    public var highlightSat = 0.0   // 0..100
    public var colorBalance = 0.0   // -100..100

    public var curve = ToneCurveAdjust.none
    public var hsl = HSLAdjustment.none

    public init(
        brightness: Double = 0,
        contrast: Double = 0,
        saturation: Double = 0,
        warmth: Double = 0,
        exposure: Double = 0,
        highlights: Double = 0,
        shadows: Double = 0,
        whites: Double = 0,
        blacks: Double = 0,
        vibrance: Double = 0,
        tint: Double = 0,
        texture: Double = 0,
        clarity: Double = 0,
        ambiance: Double = 0,
        dehaze: Double = 0,
        fade: Double = 0,
        sharpness: Double = 0,
        noiseReduction: Double = 0,
        vignette: Double = 0,
        vignetteMidpoint: Double = 50.0,
        grain: Double = 0,
        shadowHue: Double = 0,
        shadowSat: Double = 0,
        highlightHue: Double = 0,
        highlightSat: Double = 0,
        colorBalance: Double = 0,
        curve: ToneCurveAdjust = .none,
        hsl: HSLAdjustment = .none
    ) {
        self.brightness = brightness
        self.contrast = contrast
        self.saturation = saturation
        self.warmth = warmth
        self.exposure = exposure
        self.highlights = highlights
        self.shadows = shadows
        self.whites = whites
        self.blacks = blacks
        self.vibrance = vibrance
        self.tint = tint
        self.texture = texture
        self.clarity = clarity
        self.ambiance = ambiance
        self.dehaze = dehaze
        self.fade = fade
        self.sharpness = sharpness
        self.noiseReduction = noiseReduction
        self.vignette = vignette
        self.vignetteMidpoint = vignetteMidpoint
        self.grain = grain
        self.shadowHue = shadowHue
        self.shadowSat = shadowSat
        self.highlightHue = highlightHue
        self.highlightSat = highlightSat
        self.colorBalance = colorBalance
        self.curve = curve
        self.hsl = hsl
    }

    public static let none = EditorAdjust(brightness: 0, contrast: 0, saturation: 0, warmth: 0)
}

public struct EditorEdits: Equatable, Codable {
    public var rotation: Int // 0, 90, 180, 270 clockwise
    public var flipH: Bool
    public var flipV: Bool
    public var crop: EditorCrop?
    public var straighten: Double = 0 // -45..45 degrees
    public var perspectiveV: Double = 0 // -45..45 vertical keystone
    public var perspectiveH: Double = 0 // -45..45 horizontal keystone
    public var scale: Double // 0.01..1.0
    public var cutout = false
    public var adjust: EditorAdjust
    public var selectivePoints: [SelectiveControlPoint] = []
    public var healSpots: [HealSpot] = []

    public init(
        rotation: Int = 0,
        flipH: Bool = false,
        flipV: Bool = false,
        crop: EditorCrop? = nil,
        straighten: Double = 0,
        perspectiveV: Double = 0,
        perspectiveH: Double = 0,
        scale: Double = 1.0,
        cutout: Bool = false,
        adjust: EditorAdjust = .none,
        selectivePoints: [SelectiveControlPoint] = [],
        healSpots: [HealSpot] = []
    ) {
        self.rotation = rotation
        self.flipH = flipH
        self.flipV = flipV
        self.crop = crop
        self.straighten = straighten
        self.perspectiveV = perspectiveV
        self.perspectiveH = perspectiveH
        self.scale = scale
        self.cutout = cutout
        self.adjust = adjust
        self.selectivePoints = selectivePoints
        self.healSpots = healSpots
    }

    public static let identity = EditorEdits(rotation: 0, flipH: false, flipV: false, crop: nil, scale: 1.0, adjust: .none)
}

public struct EditorLook: Identifiable, Equatable, Codable {
    public let id: String
    public let label: String
    public let adjust: EditorAdjust

    public init(id: String, label: String, adjust: EditorAdjust) {
        self.id = id
        self.label = label
        self.adjust = adjust
    }
}

public enum EditorLooks {
    public static let all: [EditorLook] = [
        EditorLook(id: "original", label: "Original", adjust: .none),
        EditorLook(id: "vivid", label: "Vivid", adjust: EditorAdjust(brightness: 0, contrast: 15, saturation: 35, warmth: 0)),
        EditorLook(id: "bright", label: "Bright", adjust: EditorAdjust(brightness: 25, contrast: -5, saturation: 0, warmth: 0)),
        EditorLook(id: "warm", label: "Warm", adjust: EditorAdjust(brightness: 0, contrast: 0, saturation: 10, warmth: 40)),
        EditorLook(id: "cool", label: "Cool", adjust: EditorAdjust(brightness: 0, contrast: 0, saturation: 5, warmth: -40)),
        EditorLook(id: "dramatic", label: "Dramatic", adjust: EditorAdjust(brightness: -10, contrast: 45, saturation: -20, warmth: 0)),
        EditorLook(id: "fade", label: "Fade", adjust: EditorAdjust(brightness: 10, contrast: -30, saturation: -25, warmth: 0)),
        EditorLook(id: "mono", label: "Mono", adjust: EditorAdjust(brightness: 0, contrast: 15, saturation: -100, warmth: 0)),
        EditorLook(id: "noir", label: "Noir", adjust: EditorAdjust(brightness: -10, contrast: 50, saturation: -100, warmth: 0)),
        EditorLook(
            id: "portra", label: "Portra 400",
            adjust: EditorAdjust(
                contrast: 8, saturation: 10, warmth: 14, exposure: 10,
                highlights: -25, shadows: 22, whites: 12, vibrance: 18,
                tint: 6, ambiance: 18, fade: 14, grain: 16,
                shadowHue: 185, shadowSat: 10, highlightHue: 42, highlightSat: 18
            )
        ),
        EditorLook(
            id: "cinematic", label: "Teal & Orange",
            adjust: EditorAdjust(
                contrast: 22, saturation: -6, warmth: -4,
                highlights: -32, shadows: 20, blacks: -12, vibrance: 24,
                clarity: 16, dehaze: 12, vignette: 24,
                shadowHue: 196, shadowSat: 38, highlightHue: 34, highlightSat: 34
            )
        ),
        EditorLook(
            id: "moody", label: "Moody Dark",
            adjust: EditorAdjust(
                contrast: 24, saturation: -22, exposure: -16,
                highlights: -35, shadows: -12, blacks: -18,
                clarity: 28, dehaze: 18, fade: 18, vignette: 42
            )
        ),
        EditorLook(
            id: "golden", label: "Golden Hour",
            adjust: EditorAdjust(
                contrast: 10, saturation: 14, warmth: 38,
                highlights: -22, shadows: 26, vibrance: 26,
                ambiance: 24, fade: 8,
                highlightHue: 45, highlightSat: 28
            )
        ),
        EditorLook(
            id: "crisp", label: "Snapseed Pop",
            adjust: EditorAdjust(
                contrast: 16, highlights: -24, shadows: 28, whites: 16,
                vibrance: 22, texture: 28, clarity: 34, ambiance: 38,
                dehaze: 14, sharpness: 24
            )
        ),
        EditorLook(
            id: "highkey-bw", label: "High Key B&W",
            adjust: EditorAdjust(
                contrast: 34, saturation: -100, exposure: 18,
                highlights: 16, whites: 28, blacks: -20, clarity: 24, grain: 14
            )
        ),
    ]

    public static func loadCustomPresets(in dir: URL = AppPaths.appSupportDir) -> [EditorLook] {
        let url = dir.appendingPathComponent("photo-presets.json")
        guard let data = try? Data(contentsOf: url),
              let items = try? JSONDecoder().decode([EditorLook].self, from: data) else { return [] }
        return items
    }

    public static func saveCustomPresets(_ presets: [EditorLook], in dir: URL = AppPaths.appSupportDir) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("photo-presets.json")
        if let data = try? JSONEncoder().encode(presets) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

public struct PhotoHistogram {
    public let red: [Double]   // 64 bins normalized 0...1
    public let green: [Double]
    public let blue: [Double]
    public let luma: [Double]
    public let shadowClipped: Bool
    public let highlightClipped: Bool

    public static let empty = PhotoHistogram(
        red: Array(repeating: 0, count: 64),
        green: Array(repeating: 0, count: 64),
        blue: Array(repeating: 0, count: 64),
        luma: Array(repeating: 0, count: 64),
        shadowClipped: false,
        highlightClipped: false
    )
}

public enum PhotoEditorEngine {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    public static func rotatedSize(width: Int, height: Int, rotation: Int) -> (width: Int, height: Int) {
        (rotation == 90 || rotation == 270) ? (height, width) : (width, height)
    }

    public static func outputSize(originalWidth: Int, originalHeight: Int, edits: EditorEdits) -> (width: Int, height: Int) {
        let frame = rotatedSize(width: originalWidth, height: originalHeight, rotation: edits.rotation)
        let cw: Int
        let ch: Int
        if let crop = edits.crop {
            cw = max(1, min(frame.width, Int((crop.width * Double(frame.width)).rounded())))
            ch = max(1, min(frame.height, Int((crop.height * Double(frame.height)).rounded())))
        } else {
            cw = frame.width
            ch = frame.height
        }
        let s = min(max(edits.scale, 0.01), 1.0)
        return (max(1, Int((Double(cw) * s).rounded())), max(1, Int((Double(ch) * s).rounded())))
    }

    public static func turn(_ edits: EditorEdits, clockwise: Bool) -> EditorEdits {
        var next = edits
        next.rotation = (edits.rotation + (clockwise ? 90 : 270)) % 360
        next.flipH = edits.flipV
        next.flipV = edits.flipH
        if let c = edits.crop {
            next.crop = clockwise
                ? EditorCrop(x: 1 - c.y - c.height, y: c.x, width: c.height, height: c.width)
                : EditorCrop(x: c.y, y: 1 - c.x - c.width, width: c.height, height: c.width)
        }
        next.selectivePoints = next.selectivePoints.map { pt in
            var copy = pt
            if clockwise { copy.x = 1 - pt.y; copy.y = pt.x }
            else { copy.x = pt.y; copy.y = 1 - pt.x }
            return copy
        }
        next.healSpots = next.healSpots.map { spot in
            var copy = spot
            if clockwise {
                copy.x = 1 - spot.y; copy.y = spot.x
                copy.sourceX = 1 - spot.sourceY; copy.sourceY = spot.sourceX
            } else {
                copy.x = spot.y; copy.y = 1 - spot.x
                copy.sourceX = spot.sourceY; copy.sourceY = 1 - spot.sourceX
            }
            return copy
        }
        return next
    }

    public static func flip(_ edits: EditorEdits, horizontal: Bool) -> EditorEdits {
        var next = edits
        if horizontal {
            next.flipH.toggle()
            if var c = next.crop {
                c.x = 1 - c.x - c.width
                next.crop = c
            }
            next.selectivePoints = next.selectivePoints.map { var p = $0; p.x = 1 - p.x; return p }
            next.healSpots = next.healSpots.map { var s = $0; s.x = 1 - s.x; s.sourceX = 1 - s.sourceX; return s }
        } else {
            next.flipV.toggle()
            if var c = next.crop {
                c.y = 1 - c.y - c.height
                next.crop = c
            }
            next.selectivePoints = next.selectivePoints.map { var p = $0; p.y = 1 - p.y; return p }
            next.healSpots = next.healSpots.map { var s = $0; s.y = 1 - s.y; s.sourceY = 1 - s.sourceY; return s }
        }
        return next
    }

    public static func histogram(for image: CGImage) -> PhotoHistogram {
        let thumb = ImageEngine.resize(image, rule: .maxEdge(256))
        guard let (_, _, rgba) = ImageEngine.extractRGBA8(thumb), !rgba.isEmpty else { return .empty }
        var rBins = [Int](repeating: 0, count: 64)
        var gBins = [Int](repeating: 0, count: 64)
        var bBins = [Int](repeating: 0, count: 64)
        var yBins = [Int](repeating: 0, count: 64)
        var clipLow = 0, clipHigh = 0, total = 0
        for i in stride(from: 0, to: rgba.count, by: 4) where rgba[i + 3] > 16 {
            let r = Int(rgba[i]), g = Int(rgba[i + 1]), b = Int(rgba[i + 2])
            let luma = (77 * r + 150 * g + 29 * b) >> 8
            rBins[r >> 2] += 1
            gBins[g >> 2] += 1
            bBins[b >> 2] += 1
            yBins[min(63, luma >> 2)] += 1
            if r <= 2 && g <= 2 && b <= 2 { clipLow += 1 }
            if r >= 253 && g >= 253 && b >= 253 { clipHigh += 1 }
            total += 1
        }
        guard total > 0 else { return .empty }
        let peak = max(1, max(rBins.dropFirst().dropLast().max() ?? 1,
                              max(gBins.dropFirst().dropLast().max() ?? 1,
                                  bBins.dropFirst().dropLast().max() ?? 1)))
        func norm(_ bins: [Int]) -> [Double] {
            bins.map { min(1.0, Double($0) / Double(peak)) }
        }
        let clipThreshold = max(8, total / 80)
        return PhotoHistogram(
            red: norm(rBins), green: norm(gBins), blue: norm(bBins), luma: norm(yBins),
            shadowClipped: clipLow > clipThreshold,
            highlightClipped: clipHigh > clipThreshold
        )
    }

    public static func autoTone(for image: CGImage, preservingGeometryFrom current: EditorAdjust = .none) -> EditorAdjust {
        let thumb = ImageEngine.resize(image, rule: .maxEdge(256))
        guard let (_, _, rgba) = ImageEngine.extractRGBA8(thumb) else { return current }
        var lumas: [Int] = []
        lumas.reserveCapacity(rgba.count / 4)
        var satSum = 0.0
        for i in stride(from: 0, to: rgba.count, by: 4) where rgba[i + 3] > 16 {
            let r = Int(rgba[i]), g = Int(rgba[i + 1]), b = Int(rgba[i + 2])
            let luma = (77 * r + 150 * g + 29 * b) >> 8
            lumas.append(luma)
            let mx = Double(max(r, max(g, b))), mn = Double(min(r, min(g, b)))
            satSum += (mx > 0 ? (mx - mn) / mx : 0)
        }
        guard lumas.count > 16 else { return current }
        lumas.sort()
        let n = lumas.count
        let p02 = Double(lumas[max(0, n * 2 / 100)]) / 255.0
        let p25 = Double(lumas[max(0, n * 25 / 100)]) / 255.0
        let p50 = Double(lumas[n / 2]) / 255.0
        let p98 = Double(lumas[min(n - 1, n * 98 / 100)]) / 255.0
        let avgSat = satSum / Double(n)

        var next = current
        // Bring median exposure close to neutral ~0.46 EV target gently
        next.exposure = max(-45, min(45, ((0.46 - p50) * 110).rounded()))
        next.shadows = max(0, min(60, ((0.22 - p25) * 160).rounded()))
        next.highlights = max(-65, min(0, ((0.84 - p98) * 130).rounded()))
        next.blacks = p02 > 0.06 ? max(-35, (-p02 * 140).rounded()) : (p02 < 0.01 ? 12 : 0)
        next.whites = p98 < 0.90 ? min(35, ((0.95 - p98) * 160).rounded()) : 0
        next.contrast = (p98 - p02) < 0.65 ? 18 : 10
        next.clarity = 12
        next.vibrance = avgSat < 0.35 ? 24 : 12
        return next
    }

    public static func render(_ source: CGImage, edits: EditorEdits) -> CGImage {
        var img = source
        switch edits.rotation {
        case 90: img = ImageEngine.transform(img, mode: "rot-r")
        case 180: img = ImageEngine.transform(img, mode: "rot-180")
        case 270: img = ImageEngine.transform(img, mode: "rot-l")
        default: break
        }
        if edits.flipH { img = ImageEngine.transform(img, mode: "flip-h") }
        if edits.flipV { img = ImageEngine.transform(img, mode: "flip-v") }

        if let c = edits.crop {
            let x = max(0, min(img.width - 1, Int((c.x * Double(img.width)).rounded())))
            let y = max(0, min(img.height - 1, Int((c.y * Double(img.height)).rounded())))
            let w = max(1, min(img.width - x, Int((c.width * Double(img.width)).rounded())))
            let h = max(1, min(img.height - y, Int((c.height * Double(img.height)).rounded())))
            if let cropped = img.cropping(to: CGRect(x: x, y: y, width: w, height: h)) {
                img = cropped
            }
        }

        if edits.scale < 0.999 {
            let tw = max(1, Int((Double(img.width) * edits.scale).rounded()))
            let th = max(1, Int((Double(img.height) * edits.scale).rounded()))
            img = ImageEngine.resizeExact(img, width: tw, height: th)
        }

        let a = edits.adjust
        let hasGeo = abs(edits.straighten) > 0.05 || abs(edits.perspectiveV) > 0.25 || abs(edits.perspectiveH) > 0.25
        if !hasGeo && a == .none && edits.selectivePoints.isEmpty && edits.healSpots.isEmpty {
            return img
        }

        var ci = CIImage(cgImage: img)
        let bounds = ci.extent

        // 0. Snapseed Geometry (Straighten & Perspective Keystone within original aspect frame)
        if abs(edits.straighten) > 0.05 {
            let rad = -edits.straighten * .pi / 180.0
            let absSin = abs(sin(rad)), absCos = abs(cos(rad))
            let w = bounds.width, h = bounds.height
            let zoomX = (w * absCos + h * absSin) / max(w, 1)
            let zoomY = (h * absCos + w * absSin) / max(h, 1)
            let fitScale = max(zoomX, zoomY)
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            var t = CGAffineTransform(translationX: center.x, y: center.y)
            t = t.scaledBy(x: fitScale, y: fitScale)
            t = t.rotated(by: rad)
            t = t.translatedBy(x: -center.x, y: -center.y)
            ci = ci.clampedToExtent().transformed(by: t).cropped(to: bounds)
        }
        if abs(edits.perspectiveV) > 0.25 || abs(edits.perspectiveH) > 0.25 {
            if let persp = CIFilter(name: "CIPerspectiveTransform") {
                let dxV = bounds.width * 0.28 * (edits.perspectiveV / 45.0)
                let dyH = bounds.height * 0.28 * (edits.perspectiveH / 45.0)
                let tl = CGPoint(x: bounds.minX + max(0, dxV), y: bounds.maxY - max(0, dyH))
                let tr = CGPoint(x: bounds.maxX - max(0, dxV), y: bounds.maxY - max(0, -dyH))
                let br = CGPoint(x: bounds.maxX - max(0, -dxV), y: bounds.minY + max(0, -dyH))
                let bl = CGPoint(x: bounds.minX + max(0, -dxV), y: bounds.minY + max(0, dyH))
                persp.setValue(ci.clampedToExtent(), forKey: kCIInputImageKey)
                persp.setValue(CIVector(cgPoint: tl), forKey: "inputTopLeft")
                persp.setValue(CIVector(cgPoint: tr), forKey: "inputTopRight")
                persp.setValue(CIVector(cgPoint: br), forKey: "inputBottomRight")
                persp.setValue(CIVector(cgPoint: bl), forKey: "inputBottomLeft")
                if let out = persp.outputImage {
                    ci = out.cropped(to: bounds)
                }
            }
        }

        // 1. Snapseed Spot Healing (feathered patch clone in normalized view coords -> CI y-up coords)
        for spot in edits.healSpots {
            let tx = bounds.minX + spot.x * bounds.width
            let ty = bounds.maxY - spot.y * bounds.height
            let sx = bounds.minX + spot.sourceX * bounds.width
            let sy = bounds.maxY - spot.sourceY * bounds.height
            let rad = max(4.0, spot.radius * min(bounds.width, bounds.height))
            let shifted = ci.transformed(by: CGAffineTransform(translationX: tx - sx, y: ty - sy))
            if let grad = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: tx, y: ty),
                "inputRadius0": rad * 0.45,
                "inputRadius1": rad,
                "inputColor0": CIColor.white,
                "inputColor1": CIColor.clear
            ])?.outputImage?.cropped(to: bounds),
               let blend = CIFilter(name: "CIBlendWithMask", parameters: [
                kCIInputImageKey: shifted,
                kCIInputBackgroundImageKey: ci,
                kCIInputMaskImageKey: grad
               ])?.outputImage {
                ci = blend.cropped(to: bounds)
            }
        }

        // 2. Noise Reduction first on base pixels before sharpening/clarity
        if a.noiseReduction > 0.5, let nr = CIFilter(name: "CINoiseReduction") {
            nr.setValue(ci, forKey: kCIInputImageKey)
            nr.setValue(a.noiseReduction / 2500.0, forKey: "inputNoiseLevel")
            nr.setValue(0.35 + a.noiseReduction / 250.0, forKey: "inputSharpness")
            if let out = nr.outputImage { ci = out }
        }

        // 3. Light: Exposure, Highlights/Shadows, Ambiance (Snapseed shadow/local fill)
        if a.exposure != 0 {
            ci = ci.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: a.exposure / 45.0])
        }
        let effHighlights = max(-100, min(100, a.highlights - a.ambiance * 0.25))
        let effShadows = max(-100, min(100, a.shadows + a.ambiance * 0.45))
        if effHighlights != 0 || effShadows != 0 {
            ci = ci.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputHighlightAmount": 1.0 + effHighlights / 100.0,
                "inputShadowAmount": effShadows / 100.0
            ])
        }

        // 4. Parametric Tone Curve + Whites / Blacks / Fade
        if !a.curve.isIdentity || abs(a.whites) > 0.5 || abs(a.blacks) > 0.5 || a.fade > 0.5 || abs(a.dehaze) > 0.5 {
            func clampY(_ v: Double) -> CGFloat { CGFloat(max(0, min(1, v))) }
            let blackY = max(0, a.fade / 450.0) + max(0, a.blacks / 400.0) - max(0, -a.blacks / 500.0) * 0.2
            let blackLift = max(0, a.blacks / 400.0) + a.fade / 450.0
            let shadowShift = (a.curve.shadows / 250.0) + (a.blacks < 0 ? a.blacks / 350.0 : 0) - max(0, a.dehaze) / 600.0
            let midShift = (a.curve.midtones / 250.0)
            let highShift = (a.curve.highlights / 250.0) + (a.whites / 320.0)
            let whitePtY = 1.0 - max(0, -a.whites / 400.0) - (a.fade / 900.0)
            let blackX = a.blacks < 0 ? min(0.14, -a.blacks / 700.0) : 0.0
            let whiteX = a.whites > 0 ? max(0.86, 1.0 - a.whites / 700.0) : 1.0

            if let tc = CIFilter(name: "CIToneCurve") {
                tc.setValue(ci, forKey: kCIInputImageKey)
                tc.setValue(CIVector(x: CGFloat(blackX), y: clampY(blackLift + a.curve.blacks / 350.0)), forKey: "inputPoint0")
                tc.setValue(CIVector(x: 0.25, y: clampY(0.25 + shadowShift + blackY * 0.15)), forKey: "inputPoint1")
                tc.setValue(CIVector(x: 0.50, y: clampY(0.50 + midShift)), forKey: "inputPoint2")
                tc.setValue(CIVector(x: 0.75, y: clampY(0.75 + highShift)), forKey: "inputPoint3")
                tc.setValue(CIVector(x: CGFloat(whiteX), y: clampY(whitePtY + a.curve.whites / 350.0)), forKey: "inputPoint4")
                if let out = tc.outputImage { ci = out }
            }
        }

        // 5. Color Controls + Dehaze + Ambiance Saturation + Vibrance + Temp/Tint
        let effContrast = a.contrast + max(0, a.dehaze) * 0.35 - (a.fade * 0.18)
        let effSat = a.saturation + a.ambiance * 0.18 + max(0, a.dehaze) * 0.15
        if let color = CIFilter(name: "CIColorControls") {
            color.setValue(ci, forKey: kCIInputImageKey)
            color.setValue(a.brightness / 250.0, forKey: kCIInputBrightnessKey)
            color.setValue(max(0.2, 1.0 + effContrast / 130.0), forKey: kCIInputContrastKey)
            color.setValue(max(0.0, 1.0 + effSat / 100.0), forKey: kCIInputSaturationKey)
            if let out = color.outputImage { ci = out }
        }
        if a.vibrance != 0 {
            ci = ci.applyingFilter("CIVibrance", parameters: ["inputAmount": a.vibrance / 100.0])
        }
        if abs(a.warmth) > 0.5 || abs(a.tint) > 0.5, let temp = CIFilter(name: "CITemperatureAndTint") {
            temp.setValue(ci, forKey: kCIInputImageKey)
            temp.setValue(CIVector(x: 6500, y: 0), forKey: "inputNeutral")
            let shifted = 6500.0 - a.warmth * 20.0
            temp.setValue(CIVector(x: shifted, y: -a.tint), forKey: "inputTargetNeutral")
            if let out = temp.outputImage { ci = out }
        }

        // 6. 8-Band HSL Color Mixer + 3-Way Color Grading in single 3D LUT pass (only if active!)
        let hasSplitTone = a.shadowSat > 0.5 || a.highlightSat > 0.5
        if !a.hsl.isIdentity || hasSplitTone {
            if let lut = buildColorGradingCube(hsl: a.hsl, adjust: a),
               let cube = CIFilter(name: "CIColorCube") {
                cube.setValue(ci, forKey: kCIInputImageKey)
                cube.setValue(24, forKey: "inputCubeDimension")
                cube.setValue(lut, forKey: "inputCubeData")
                if let out = cube.outputImage { ci = out }
            }
        }

        // 7. Presence: Texture (fine micro-contrast) + Clarity / Ambiance local punch + Sharpening
        let totalClarity = a.clarity + a.ambiance * 0.45 + max(0, a.dehaze) * 0.25
        if totalClarity > 0.5 {
            ci = ci.clampedToExtent()
                .applyingFilter("CIUnsharpMask", parameters: [
                    kCIInputRadiusKey: max(12.0, min(bounds.width, bounds.height) * 0.035),
                    kCIInputIntensityKey: min(1.5, totalClarity / 140.0)
                ])
                .cropped(to: bounds)
        } else if totalClarity < -0.5 {
            let sigma = (-totalClarity / 100.0) * min(bounds.width, bounds.height) * 0.012
            if let blurred = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputImageKey: ci.clampedToExtent(), kCIInputRadiusKey: sigma])?.outputImage?.cropped(to: bounds),
               let mix = CIFilter(name: "CIAdditionCompositing") {
                _ = mix
                ci = blurred.applyingFilter("CIDissolveTransition", parameters: [
                    kCIInputTargetImageKey: ci,
                    kCIInputTimeKey: max(0.35, 1.0 + totalClarity / 180.0)
                ]).cropped(to: bounds)
            }
        }

        if a.texture > 0.5 {
            ci = ci.clampedToExtent()
                .applyingFilter("CIUnsharpMask", parameters: [
                    kCIInputRadiusKey: 2.2,
                    kCIInputIntensityKey: min(1.2, a.texture / 110.0)
                ])
                .cropped(to: bounds)
        } else if a.texture < -0.5 {
            ci = ci.clampedToExtent()
                .applyingFilter("CINoiseReduction", parameters: [
                    "inputNoiseLevel": (-a.texture) / 2500.0,
                    "inputSharpness": 0.1
                ])
                .cropped(to: bounds)
        }

        if a.sharpness > 0 {
            ci = ci.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: a.sharpness / 65.0])
        } else if a.sharpness < 0 {
            let radius = -a.sharpness * min(bounds.width, bounds.height) / 25_000.0
            ci = ci.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: bounds)
        }

        // 8. Snapseed Selective Control Points (radial mask local Brightness/Contrast/Saturation/Structure)
        for pt in edits.selectivePoints where pt.brightness != 0 || pt.contrast != 0 || pt.saturation != 0 || pt.structure != 0 {
            let cx = bounds.minX + pt.x * bounds.width
            let cy = bounds.maxY - pt.y * bounds.height
            let rPx = max(24.0, pt.radius * max(bounds.width, bounds.height))
            var local = ci
            if pt.brightness != 0 || pt.contrast != 0 || pt.saturation != 0 {
                local = local.applyingFilter("CIColorControls", parameters: [
                    kCIInputBrightnessKey: pt.brightness / 240.0,
                    kCIInputContrastKey: max(0.25, 1.0 + pt.contrast / 130.0),
                    kCIInputSaturationKey: max(0.0, 1.0 + pt.saturation / 100.0)
                ])
            }
            if pt.structure > 0.5 {
                local = local.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [
                    kCIInputRadiusKey: 6.0,
                    kCIInputIntensityKey: min(1.3, pt.structure / 95.0)
                ]).cropped(to: bounds)
            }
            if let mask = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: cx, y: cy),
                "inputRadius0": rPx * 0.25,
                "inputRadius1": rPx,
                "inputColor0": CIColor.white,
                "inputColor1": CIColor.clear
            ])?.outputImage?.cropped(to: bounds),
               let blended = CIFilter(name: "CIBlendWithMask", parameters: [
                kCIInputImageKey: local,
                kCIInputBackgroundImageKey: ci,
                kCIInputMaskImageKey: mask
               ])?.outputImage {
                ci = blended.cropped(to: bounds)
            }
        }

        // 9. Vignette & Organic Film Grain
        if a.vignette != 0 {
            let radius = 0.6 + (a.vignetteMidpoint / 100.0) * 1.3
            ci = ci.applyingFilter("CIVignette", parameters: [
                kCIInputIntensityKey: a.vignette / 48.0,
                kCIInputRadiusKey: radius
            ])
        }
        if a.grain > 0.5, let noise = CIFilter(name: "CIRandomGenerator")?.outputImage {
            let monoNoise = noise
                .cropped(to: bounds)
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.0, kCIInputContrastKey: 0.8])
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: 1, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(a.grain / 520.0))
                ])
            if let overlaid = CIFilter(name: "CISoftLightBlendMode", parameters: [
                kCIInputImageKey: monoNoise,
                kCIInputBackgroundImageKey: ci
            ])?.outputImage {
                ci = overlaid.cropped(to: bounds)
            }
        }

        return ciContext.createCGImage(ci, from: bounds) ?? img
    }

    private static func buildColorGradingCube(hsl: HSLAdjustment, adjust: EditorAdjust) -> Data? {
        let dim = 24
        var floats = [Float](repeating: 0, count: dim * dim * dim * 4)
        let sAngle = adjust.shadowHue * .pi / 180.0
        let sStrength = adjust.shadowSat / 380.0
        let hAngle = adjust.highlightHue * .pi / 180.0
        let hStrength = adjust.highlightSat / 380.0
        let balShift = adjust.colorBalance / 250.0

        func rgbToHSV(_ r: Double, _ g: Double, _ b: Double) -> (h: Double, s: Double, v: Double) {
            let mx = max(r, max(g, b)), mn = min(r, min(g, b)), d = mx - mn
            var h = 0.0
            if d > 1e-6 {
                if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6.0) }
                else if mx == g { h = (b - r) / d + 2.0 }
                else { h = (r - g) / d + 4.0 }
                h *= 60.0
                if h < 0 { h += 360.0 }
            }
            return (h, mx > 1e-6 ? d / mx : 0.0, mx)
        }

        func hsvToRGB(_ h: Double, _ s: Double, _ v: Double) -> (Double, Double, Double) {
            let hn = ((h.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0) / 60.0
            let c = v * s
            let x = c * (1.0 - abs(hn.truncatingRemainder(dividingBy: 2.0) - 1.0))
            let m = v - c
            let (r1, g1, b1): (Double, Double, Double) = switch Int(hn) {
            case 0: (c, x, 0)
            case 1: (x, c, 0)
            case 2: (0, c, x)
            case 3: (0, x, c)
            case 4: (x, 0, c)
            default: (c, 0, x)
            }
            return (r1 + m, g1 + m, b1 + m)
        }

        func hueTintVector(_ angle: Double) -> (Double, Double, Double) {
            let r = 0.5 + 0.5 * cos(angle)
            let g = 0.5 + 0.5 * cos(angle - 2.0943951)
            let b = 0.5 + 0.5 * cos(angle + 2.0943951)
            return (r - 0.5, g - 0.5, b - 0.5)
        }

        let sVec = hueTintVector(sAngle)
        let hVec = hueTintVector(hAngle)
        let hasHSL = !hsl.isIdentity
        let hasSplit = adjust.shadowSat > 0.5 || adjust.highlightSat > 0.5

        var idx = 0
        for bIdx in 0..<dim {
            let b0 = Double(bIdx) / Double(dim - 1)
            for gIdx in 0..<dim {
                let g0 = Double(gIdx) / Double(dim - 1)
                for rIdx in 0..<dim {
                    var r = Double(rIdx) / Double(dim - 1)
                    var g = g0
                    var b = b0

                    if hasHSL {
                        let (h, s, v) = rgbToHSV(r, g, b)
                        if s > 0.02 {
                            var dH = 0.0, dS = 0.0, dL = 0.0
                            for band in HSLBand.allCases {
                                var dist = abs(h - band.centerHue)
                                if dist > 180 { dist = 360 - dist }
                                let width = (band == .orange || band == .red) ? 34.0 : 48.0
                                if dist < width {
                                    let w = 0.5 * (1.0 + cos(.pi * dist / width)) * min(1.0, s * 2.5)
                                    let k = band.rawValue
                                    dH += w * (hsl.hue[k] / 100.0) * 32.0
                                    dS += w * (hsl.saturation[k] / 100.0)
                                    dL += w * (hsl.luminance[k] / 100.0) * 0.25
                                }
                            }
                            let ns = max(0.0, min(1.0, s * (1.0 + dS)))
                            let nv = max(0.0, min(1.0, v + dL))
                            (r, g, b) = hsvToRGB(h + dH, ns, nv)
                        }
                    }

                    if hasSplit {
                        let lum = max(0, min(1, 0.299 * r + 0.587 * g + 0.114 * b))
                        let split = max(0.05, min(0.95, 0.5 + balShift))
                        let sw = lum < split ? (1.0 - lum / split) : 0.0
                        let hw = lum > split ? ((lum - split) / (1.0 - split)) : 0.0
                        r += sVec.0 * sStrength * sw + hVec.0 * hStrength * hw
                        g += sVec.1 * sStrength * sw + hVec.1 * hStrength * hw
                        b += sVec.2 * sStrength * sw + hVec.2 * hStrength * hw
                    }

                    floats[idx] = Float(max(0, min(1, r)))
                    floats[idx + 1] = Float(max(0, min(1, g)))
                    floats[idx + 2] = Float(max(0, min(1, b)))
                    floats[idx + 3] = 1.0
                    idx += 4
                }
            }
        }
        return floats.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    public static func saveEdited(
        input: URL,
        edits: EditorEdits,
        outDir: URL?,
        quality: Int = 92,
        oxipngPath: String? = nil,
        foreground: CGImage? = nil,
        format: String? = nil
    ) throws -> URL {
        let source: CGImage
        if edits.cutout {
            source = try foreground ?? ImageEngine.removeBackground(ImageEngine.decodeCGImage(at: input))
        } else {
            source = try ImageEngine.decodeCGImage(at: input)
        }
        let edited = render(source, edits: edits)
        let ext = format ?? (edits.cutout ? "png" : ImageEngine.ownWritableExt(input))
        let (data, finalExt) = try ImageEngine.encodeData(edited, format: ext, quality: quality, oxipngPath: oxipngPath)
        let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "edited", ext: finalExt)
        try data.write(to: outURL, options: .atomic)
        return outURL
    }
}

/// View-only transform. Never applied to export or undo history.
public struct PhotoViewport {
    public private(set) var scale: CGFloat = 1
    public private(set) var offset: CGSize = .zero
    public init() {}

    public mutating func zoom(by factor: CGFloat, at point: CGPoint, fitted: CGSize, canvas: CGSize) {
        let old = scale
        scale = min(8, max(1, scale * factor))
        pan(by: CGSize(width: (point.x - old * fitted.width / 2) * (1 - scale / old),
                       height: (point.y - old * fitted.height / 2) * (1 - scale / old)),
            fitted: fitted, canvas: canvas)
    }

    public mutating func pan(by delta: CGSize, fitted: CGSize, canvas: CGSize) {
        let x = max(0, (fitted.width * scale - canvas.width) / 2)
        let y = max(0, (fitted.height * scale - canvas.height) / 2)
        offset.width = max(-x, min(x, offset.width + delta.width))
        offset.height = max(-y, min(y, offset.height + delta.height))
    }
}
