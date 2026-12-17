import CoreGraphics
import CoreImage
import Foundation

public struct EditorCrop: Equatable, Codable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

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

public struct EditorAdjust: Equatable, Codable {
    public var brightness: Double // -100..100
    public var contrast: Double   // -100..100
    public var saturation: Double // -100..100
    public var warmth: Double     // -100..100

    public var exposure = 0.0
    public var highlights = 0.0
    public var shadows = 0.0
    public var vibrance = 0.0
    public var tint = 0.0
    public var sharpness = 0.0
    public var vignette = 0.0

    public static let none = EditorAdjust(brightness: 0, contrast: 0, saturation: 0, warmth: 0)
}

public struct EditorEdits: Equatable, Codable {
    public var rotation: Int // 0, 90, 180, 270 clockwise
    public var flipH: Bool
    public var flipV: Bool
    public var crop: EditorCrop?
    public var scale: Double // 0.01..1.0
    public var cutout = false
    public var adjust: EditorAdjust

    public static let identity = EditorEdits(rotation: 0, flipH: false, flipV: false, crop: nil, scale: 1.0, adjust: .none)
}

public struct EditorLook: Identifiable, Equatable {
    public let id: String
    public let label: String
    public let adjust: EditorAdjust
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
    ]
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
        } else {
            next.flipV.toggle()
            if var c = next.crop {
                c.y = 1 - c.y - c.height
                next.crop = c
            }
        }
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
        if a == .none { return img }

        var ci = CIImage(cgImage: img)

        if a.exposure != 0 {
            ci = ci.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: a.exposure / 50])
        }
        if a.highlights != 0 || a.shadows != 0 {
            ci = ci.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputHighlightAmount": 1 + a.highlights / 100,
                "inputShadowAmount": a.shadows / 100
            ])
        }
        if a.vibrance != 0 {
            ci = ci.applyingFilter("CIVibrance", parameters: ["inputAmount": a.vibrance / 100])
        }

        // Brightness, Contrast, Saturation
        if let color = CIFilter(name: "CIColorControls") {
            color.setValue(ci, forKey: kCIInputImageKey)
            color.setValue(a.brightness / 250.0, forKey: kCIInputBrightnessKey)
            color.setValue(1.0 + a.contrast / 130.0, forKey: kCIInputContrastKey)
            color.setValue(max(0.0, 1.0 + a.saturation / 100.0), forKey: kCIInputSaturationKey)
            if let out = color.outputImage { ci = out }
        }

        // Warmth (temperature shift around 6500K)
        if abs(a.warmth) > 0.5 || abs(a.tint) > 0.5, let temp = CIFilter(name: "CITemperatureAndTint") {
            temp.setValue(ci, forKey: kCIInputImageKey)
            temp.setValue(CIVector(x: 6500, y: 0), forKey: "inputNeutral")
            let shifted = 6500.0 - a.warmth * 20.0
            temp.setValue(CIVector(x: shifted, y: -a.tint), forKey: "inputTargetNeutral")
            if let out = temp.outputImage { ci = out }
        }

        let bounds = ci.extent
        if a.sharpness > 0 {
            ci = ci.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: a.sharpness / 65])
        } else if a.sharpness < 0 {
            let radius = -a.sharpness * min(bounds.width, bounds.height) / 25_000
            ci = ci.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: bounds)
        }
        if a.vignette != 0 {
            ci = ci.applyingFilter("CIVignette", parameters: [
                kCIInputIntensityKey: a.vignette / 50, kCIInputRadiusKey: 1.2
            ])
        }
        return ciContext.createCGImage(ci, from: bounds) ?? img
    }

    public static func saveEdited(
        input: URL,
        edits: EditorEdits,
        outDir: URL?,
        quality: Int = 92,
        oxipngPath: String? = nil,
        foreground: CGImage? = nil
    ) throws -> URL {
        let source: CGImage
        if edits.cutout {
            source = try foreground ?? ImageEngine.removeBackground(ImageEngine.decodeCGImage(at: input))
        } else {
            source = try ImageEngine.decodeCGImage(at: input)
        }
        let edited = render(source, edits: edits)
        let ext = edits.cutout ? "png" : ImageEngine.ownWritableExt(input)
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
