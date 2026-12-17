import CoreGraphics
import CoreML
import Foundation
import Vision

public enum UpscaleColorizeEngine {
    public static let tileSize = 256
    public static let faceTileSize = 128
    public static let margin = 16
    public static let scale = 4
    public static let colorizeSide = 512

    public static let upscaleTargets: Set<String> = [
        "up-2x", "up-4x", "up-text-2x", "up-text-4x", "up-plain-2x", "up-plain-4x", "colorize"
    ]

    public static func requiredModule(for target: String) -> ModuleId {
        switch target {
        case "up-plain-2x", "up-plain-4x":
            return .upscaleFastFaces
        default:
            return .upscaleProColorize
        }
    }

    public static func modelCandidates(for target: String) -> [String] {
        if target.hasPrefix("up-text-") {
            return ["upscale-text.mlmodelc", "upscale-photo.mlmodelc", "upscale.mlmodelc"]
        }
        if target.hasPrefix("up-plain-") {
            return ["upscale.mlmodelc", "upscale-photo.mlmodelc"]
        }
        if target == "colorize" {
            return ["colorize.mlmodelc"]
        }
        return ["upscale-photo.mlmodelc", "upscale.mlmodelc"]
    }

    public static func resolveUpscaleModelURL(target: String, modelsDir: URL = AppPaths.modelsDir) -> URL? {
        for candidate in modelCandidates(for: target) {
            let url = modelsDir.appendingPathComponent(candidate)
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("coremldata.bin").path) {
                return url
            }
        }
        return nil
    }

    public static func run(
        input: URL,
        target: String,
        outDir: URL?,
        moduleManager: ModuleManager,
        onProgress: (Int, Int) -> Void
    ) throws -> ConvertedItem {
        let cg = try ImageEngine.decodeCGImage(at: input)

        if target == "colorize" {
            guard let modelURL = resolveUpscaleModelURL(target: "colorize", modelsDir: moduleManager.modelsDir) else {
                throw NSError(domain: "UpscaleColorize", code: 1, userInfo: [NSLocalizedDescriptionKey: "Colorize AI model not installed"])
            }
            let outCG = try runColorize(image: cg, modelURL: modelURL)
            let ext = ImageEngine.ownWritableExt(input)
            let (data, finalExt) = try ImageEngine.encodeData(outCG, format: ext, quality: 92)
            let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "colorized", ext: finalExt)
            try data.write(to: outURL, options: .atomic)
            onProgress(1, 1)
            return .file(input: input, output: outURL, note: "Colorized (DDColor)")
        }

        let is2x = target.hasSuffix("-2x")
        let isText = target.hasPrefix("up-text-")
        let factor = is2x ? 2 : 4

        let outPixels = UInt64(cg.width * factor) * UInt64(cg.height * factor)
        guard outPixels <= 200_000_000 else {
            throw NSError(domain: "UpscaleColorize", code: 2, userInfo: [NSLocalizedDescriptionKey: "Output exceeds 200 MP limit"])
        }

        guard let modelURL = resolveUpscaleModelURL(target: target, modelsDir: moduleManager.modelsDir) else {
            throw NSError(domain: "UpscaleColorize", code: 3, userInfo: [NSLocalizedDescriptionKey: "Upscale AI model missing"])
        }

        var working = cg
        if isText, let dejpegURL = awaitModelURL(name: "dejpeg.mlmodelc", manager: moduleManager) {
            working = try runTiled(image: working, modelURL: dejpegURL, inputName: "image", outputName: "cleaned", outScale: 1) { d, t in
                onProgress(d, t * 2)
            }
        }

        var upscaled4x = try runTiled(image: working, modelURL: modelURL, inputName: "image", outputName: "upscaled", outScale: 4) { d, t in
            onProgress(isText ? t + d : d, isText ? t * 2 : t)
        }

        if is2x {
            upscaled4x = ImageEngine.resizeExact(upscaled4x, width: cg.width * 2, height: cg.height * 2)
        }

        let ext = ImageEngine.ownWritableExt(input)
        let (data, finalExt) = try ImageEngine.encodeData(upscaled4x, format: ext, quality: 92)
        let suffix = "\(factor)x"
        let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: suffix, ext: finalExt)
        try data.write(to: outURL, options: .atomic)
        return .file(input: input, output: outURL, note: "\(cg.width)x\(cg.height) → \(upscaled4x.width)x\(upscaled4x.height)")
    }

    private static func awaitModelURL(name: String, manager: ModuleManager) -> URL? {
        let url = manager.modelsDir.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.appendingPathComponent("coremldata.bin").path) ? url : nil
    }

    // MARK: - CoreML Tiled Inference (with 16px overlap margin)

    private static func runTiled(
        image: CGImage,
        modelURL: URL,
        inputName: String,
        outputName: String,
        outScale: Int,
        onStep: (Int, Int) -> Void
    ) throws -> CGImage {
        let config = MLModelConfiguration()
        config.computeUnits = .all
        let model = try MLModel(contentsOf: modelURL, configuration: config)

        guard let (w, h, rgba) = ImageEngine.extractRGBA8(image) else {
            throw NSError(domain: "UpscaleColorize", code: 4, userInfo: [NSLocalizedDescriptionKey: "Pixel extraction failed"])
        }

        let outW = w * outScale
        let outH = h * outScale
        var outRGBA = [UInt8](repeating: 255, count: outW * outH * 4)

        // Preserve alpha cleanly via Lanczos if transparent
        let hasAlpha = (0..<(w * h)).contains { rgba[$0 * 4 + 3] < 255 }
        if hasAlpha {
            let scaledAlphaImg = ImageEngine.resizeExact(image, width: outW, height: outH)
            if let (_, _, alphaBytes) = ImageEngine.extractRGBA8(scaledAlphaImg) {
                for p in 0..<(outW * outH) {
                    outRGBA[p * 4 + 3] = alphaBytes[p * 4 + 3]
                }
            }
        }

        let step = tileSize - 2 * margin
        let nx = (w + step - 1) / step
        let ny = (h + step - 1) / step
        let totalTiles = nx * ny
        var doneTiles = 0

        for ty in 0..<ny {
            for tx in 0..<nx {
                let x0 = tx * step
                let y0 = ty * step
                let x1 = min(w, x0 + step)
                let y1 = min(h, y0 + step)
                let srcX = x0 - margin
                let srcY = y0 - margin

                let multi = try MLMultiArray(shape: [1, 3, NSNumber(value: tileSize), NSNumber(value: tileSize)], dataType: .float32)
                let ptr = multi.dataPointer.assumingMemoryBound(to: Float32.self)
                let planeSize = tileSize * tileSize

                for py in 0..<tileSize {
                    let sy = min(max(srcY + py, 0), h - 1)
                    for px in 0..<tileSize {
                        let sx = min(max(srcX + px, 0), w - 1)
                        let sIdx = (sy * w + sx) * 4
                        let dIdx = py * tileSize + px
                        ptr[dIdx] = Float32(rgba[sIdx]) / 255.0
                        ptr[planeSize + dIdx] = Float32(rgba[sIdx + 1]) / 255.0
                        ptr[2 * planeSize + dIdx] = Float32(rgba[sIdx + 2]) / 255.0
                    }
                }

                let provider = try MLDictionaryFeatureProvider(dictionary: [inputName: MLFeatureValue(multiArray: multi)])
                let prediction = try model.prediction(from: provider)
                guard let outArr = prediction.featureValue(for: outputName)?.multiArrayValue
                        ?? prediction.featureNames.compactMap({ prediction.featureValue(for: $0)?.multiArrayValue }).first else {
                    throw NSError(domain: "UpscaleColorize", code: 5, userInfo: [NSLocalizedDescriptionKey: "CoreML model produced no image output"])
                }

                let outPtr = outArr.dataPointer.assumingMemoryBound(to: Float32.self)
                let outTile = tileSize * outScale
                let outPlane = outTile * outTile

                for oy in (y0 * outScale)..<(y1 * outScale) {
                    let tyLocal = oy - (srcY * outScale)
                    for ox in (x0 * outScale)..<(x1 * outScale) {
                        let txLocal = ox - (srcX * outScale)
                        let sIdx = tyLocal * outTile + txLocal
                        let dIdx = (oy * outW + ox) * 4
                        outRGBA[dIdx]     = UInt8((min(max(outPtr[sIdx], 0), 1) * 255.0).rounded())
                        outRGBA[dIdx + 1] = UInt8((min(max(outPtr[outPlane + sIdx], 0), 1) * 255.0).rounded())
                        outRGBA[dIdx + 2] = UInt8((min(max(outPtr[2 * outPlane + sIdx], 0), 1) * 255.0).rounded())
                    }
                }
                doneTiles += 1
                onStep(doneTiles, totalTiles)
            }
        }

        guard let result = ImageEngine.makeCGImage(rgba: outRGBA, width: outW, height: outH) else {
            throw NSError(domain: "UpscaleColorize", code: 6, userInfo: [NSLocalizedDescriptionKey: "Failed to composite upscaled tiles"])
        }
        return result
    }

    // MARK: - DDColor Colorize (CIE Lab L preserved, model supplies a/b)

    private static func runColorize(image: CGImage, modelURL: URL) throws -> CGImage {
        let config = MLModelConfiguration()
        config.computeUnits = .all
        let model = try MLModel(contentsOf: modelURL, configuration: config)

        let small = ImageEngine.resizeExact(image, width: colorizeSide, height: colorizeSide)
        guard let (_, _, smallRGBA) = ImageEngine.extractRGBA8(small),
              let (w, h, fullRGBA) = ImageEngine.extractRGBA8(image) else {
            throw NSError(domain: "UpscaleColorize", code: 7, userInfo: [NSLocalizedDescriptionKey: "Colorize pixel extract failed"])
        }

        let multi = try MLMultiArray(shape: [1, 3, NSNumber(value: colorizeSide), NSNumber(value: colorizeSide)], dataType: .float32)
        let ptr = multi.dataPointer.assumingMemoryBound(to: Float32.self)
        let plane = colorizeSide * colorizeSide
        for i in 0..<plane {
            let idx = i * 4
            let (l, _, _) = rgbToLab(r: Float(smallRGBA[idx]) / 255, g: Float(smallRGBA[idx + 1]) / 255, b: Float(smallRGBA[idx + 2]) / 255)
            let (grey, _, _) = labToRGB(l: l, a: 0, b: 0)
            ptr[i] = grey
            ptr[plane + i] = grey
            ptr[2 * plane + i] = grey
        }

        let provider = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(multiArray: multi)])
        let pred = try model.prediction(from: provider)
        guard let abArr = pred.featureValue(for: "ab")?.multiArrayValue
                ?? pred.featureNames.compactMap({ pred.featureValue(for: $0)?.multiArrayValue }).first else {
            throw NSError(domain: "UpscaleColorize", code: 8, userInfo: [NSLocalizedDescriptionKey: "Colorize model failed"])
        }
        let ab = abArr.dataPointer.assumingMemoryBound(to: Float32.self)

        var outRGBA = fullRGBA
        for y in 0..<h {
            let fy = min(max((Float(y) + 0.5) * Float(colorizeSide) / Float(h) - 0.5, 0), Float(colorizeSide - 1))
            let y1 = Int(fy), y2 = min(y1 + 1, colorizeSide - 1), ty = fy - Float(y1)
            for x in 0..<w {
                let fx = min(max((Float(x) + 0.5) * Float(colorizeSide) / Float(w) - 0.5, 0), Float(colorizeSide - 1))
                let x1 = Int(fx), x2 = min(x1 + 1, colorizeSide - 1), tx = fx - Float(x1)
                func sample(_ ch: Int) -> Float {
                    let base = ch * plane
                    let v11 = ab[base + y1 * colorizeSide + x1]
                    let v21 = ab[base + y1 * colorizeSide + x2]
                    let v12 = ab[base + y2 * colorizeSide + x1]
                    let v22 = ab[base + y2 * colorizeSide + x2]
                    return (v11 * (1 - tx) + v21 * tx) * (1 - ty) + (v12 * (1 - tx) + v22 * tx) * ty
                }
                let p = (y * w + x) * 4
                let (l, _, _) = rgbToLab(r: Float(fullRGBA[p]) / 255, g: Float(fullRGBA[p + 1]) / 255, b: Float(fullRGBA[p + 2]) / 255)
                let (r, g, b) = labToRGB(l: l, a: sample(0), b: sample(1))
                outRGBA[p]     = UInt8((min(max(r, 0), 1) * 255.0).rounded())
                outRGBA[p + 1] = UInt8((min(max(g, 0), 1) * 255.0).rounded())
                outRGBA[p + 2] = UInt8((min(max(b, 0), 1) * 255.0).rounded())
            }
        }
        guard let result = ImageEngine.makeCGImage(rgba: outRGBA, width: w, height: h) else {
            throw NSError(domain: "UpscaleColorize", code: 9, userInfo: [NSLocalizedDescriptionKey: "Colorized image build failed"])
        }
        return result
    }

    private static func rgbToLab(r: Float, g: Float, b: Float) -> (Float, Float, Float) {
        func lin(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let lr = lin(r), lg = lin(g), lb = lin(b)
        let x = (0.4124564 * lr + 0.3575761 * lg + 0.1804375 * lb) / 0.95047
        let y = 0.2126729 * lr + 0.7151522 * lg + 0.0721750 * lb
        let z = (0.0193339 * lr + 0.1191920 * lg + 0.9503041 * lb) / 1.08883
        func f(_ t: Float) -> Float { t > 0.008856 ? cbrt(t) : 7.787 * t + 16.0 / 116.0 }
        let fx = f(x), fy = f(y), fz = f(z)
        return (116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }

    private static func labToRGB(l: Float, a: Float, b: Float) -> (Float, Float, Float) {
        let fy = (l + 16) / 116
        let fx = fy + a / 500
        let fz = fy - b / 200
        func inv(_ t: Float) -> Float { t > 0.206893 ? t * t * t : (t - 16.0 / 116.0) / 7.787 }
        let x = inv(fx) * 0.95047, y = inv(fy), z = inv(fz) * 1.08883
        let r = 3.2404542 * x - 1.5371385 * y - 0.4985314 * z
        let g = -0.9692660 * x + 1.8760108 * y + 0.0415560 * z
        let bl = 0.0556434 * x - 0.2040259 * y + 1.0572252 * z
        func gam(_ c: Float) -> Float {
            let cl = min(max(c, 0), 1)
            return cl <= 0.0031308 ? 12.92 * cl : 1.055 * pow(cl, 1.0 / 2.4) - 0.055
        }
        return (gam(r), gam(g), gam(bl))
    }
}
