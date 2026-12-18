import AppKit
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

public enum ImageEngine {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    public static let maxPixels: UInt64 = 250_000_000

    public static let photoExtensions: Set<String> = [
        "jpg", "jpeg", "png", "webp", "heic", "heif", "avif", "tiff", "tif", "bmp", "gif",
        "ico", "icns", "svg", "svgz", "tga", "exr", "hdr", "qoi", "jxl", "ppm", "pbm", "pgm",
        "pnm", "pam", "dds", "ff", "psd", "jp2", "j2k", "dng", "cr2", "cr3", "nef", "arw",
        "orf", "rw2", "raf"
    ]

    public static let directImageTargets: Set<String> = [
        "jpg", "jpeg", "png", "webp", "heic", "avif", "tiff", "gif", "bmp", "ico", "icns",
        "tga", "exr", "hdr", "qoi", "jxl", "ppm", "svg"
    ]

    public static let photoToolTargets: Set<String> = [
        "nobg", "clean", "square", "gif-anim",
        "cmp-auto", "cmp-1m", "cmp-500k", "cmp-200k", "cmp-100k", "cmp-lossless",
        "rot-r", "rot-l", "rot-180", "flip-h", "flip-v", "grayscale"
    ]

    public static func isImageFile(_ url: URL) -> Bool {
        photoExtensions.contains(url.pathExtension.lowercased())
    }

    // MARK: - Decoding (sRGB upright CGImage)

    public static func decodeCGImage(at url: URL) throws -> CGImage {
        let ext = url.pathExtension.lowercased()
        let name = url.lastPathComponent

        if ext == "qoi", let cg = try? decodeQOI(data: Data(contentsOf: url)) {
            return cg
        }
        if ext == "hdr", let cg = try? decodeRadianceHDR(data: Data(contentsOf: url)) {
            return cg
        }
        if ["ppm", "pgm", "pbm", "pnm", "pam"].contains(ext), let cg = try? decodeNetpbm(data: Data(contentsOf: url)) {
            return cg
        }
        if ext == "ff", let cg = try? decodeFarbfeld(data: Data(contentsOf: url)) {
            return cg
        }
        if ext == "svg" || ext == "svgz" {
            if let cg = decodeSVG(url: url) { return cg }
        }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw NSError(domain: "ImageEngine", code: 1, userInfo: [NSLocalizedDescriptionKey: "\"\(name)\" could not be opened as an image"])
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let rawCG = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw NSError(domain: "ImageEngine", code: 2, userInfo: [NSLocalizedDescriptionKey: "macOS could not decode \"\(name)\""])
        }
        let pixels = UInt64(rawCG.width) * UInt64(rawCG.height)
        if pixels > maxPixels {
            throw NSError(domain: "ImageEngine", code: 3, userInfo: [NSLocalizedDescriptionKey: "Image is too large (\(rawCG.width) × \(rawCG.height) px)"])
        }
        return try normalizeToSRGB(rawCG)
    }

    public static func normalizeToSRGB(_ cgImage: CGImage) throws -> CGImage {
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0 && h > 0 else {
            throw NSError(domain: "ImageEngine", code: 4, userInfo: [NSLocalizedDescriptionKey: "Empty image"])
        }
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return cgImage }
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: srgb, bitmapInfo: bitmapInfo) else {
            return cgImage
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? cgImage
    }

    public static func extractRGBA8(_ cgImage: CGImage) -> (width: Int, height: Int, rgba: [UInt8])? {
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0, h > 0 else { return nil }
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: srgb, bitmapInfo: info) else {
            return nil
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        // Un-premultiply straight alpha
        for i in stride(from: 0, to: buf.count, by: 4) {
            let a = Int(buf[i + 3])
            if a > 0 && a < 255 {
                buf[i]     = UInt8(min(255, (Int(buf[i]) * 255 + a / 2) / a))
                buf[i + 1] = UInt8(min(255, (Int(buf[i + 1]) * 255 + a / 2) / a))
                buf[i + 2] = UInt8(min(255, (Int(buf[i + 2]) * 255 + a / 2) / a))
            }
        }
        return (w, h, buf)
    }

    public static func makeCGImage(rgba: [UInt8], width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, rgba.count == width * height * 4 else { return nil }
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var premul = rgba
        for i in stride(from: 0, to: premul.count, by: 4) {
            let a = Int(premul[i + 3])
            if a < 255 {
                premul[i]     = UInt8((Int(premul[i]) * a + 127) / 255)
                premul[i + 1] = UInt8((Int(premul[i + 1]) * a + 127) / 255)
                premul[i + 2] = UInt8((Int(premul[i + 2]) * a + 127) / 255)
            }
        }
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(data: &premul, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: srgb, bitmapInfo: info) else {
            return nil
        }
        return ctx.makeImage()
    }

    // MARK: - Resizing

    public static func resize(_ image: CGImage, rule: ResizeRule) -> CGImage {
        let w = image.width
        let h = image.height
        let target: (Int, Int)
        switch rule {
        case .original:
            return image
        case .scale(let factor):
            let f = min(max(factor, 0.01), 1.0)
            target = (max(1, Int((Double(w) * f).rounded())), max(1, Int((Double(h) * f).rounded())))
        case .maxEdge(let maxSide):
            let longest = max(w, h)
            guard longest > maxSide else { return image }
            let scale = Double(maxSide) / Double(longest)
            target = (max(1, Int((Double(w) * scale).rounded())), max(1, Int((Double(h) * scale).rounded())))
        }
        return resizeExact(image, width: target.0, height: target.1)
    }

    public static func resizeExact(_ image: CGImage, width: Int, height: Int) -> CGImage {
        if image.width == width && image.height == height { return image }
        let ci = CIImage(cgImage: image)
        let scaleX = CGFloat(width) / CGFloat(image.width)
        let scaleY = CGFloat(height) / CGFloat(image.height)
        guard let filter = CIFilter(name: "CILanczosScaleTransform") else { return image }
        filter.setValue(ci, forKey: kCIInputImageKey)
        filter.setValue(scaleY, forKey: kCIInputScaleKey)
        filter.setValue(scaleX / scaleY, forKey: kCIInputAspectRatioKey)
        guard let out = filter.outputImage,
              let cg = ciContext.createCGImage(out, from: CGRect(x: 0, y: 0, width: width, height: height)) else {
            return image
        }
        return cg
    }

    // MARK: - Encoding

    public static func encodeData(
        _ image: CGImage,
        format: String,
        quality: Int,
        oxipngPath: String? = nil
    ) throws -> (data: Data, ext: String) {
        let fmt = format.lowercased()
        let q = Double(min(max(quality, 1), 100)) / 100.0

        switch fmt {
        case "jpg", "jpeg":
            let flattened = flattenOnWhiteIfOpaqueNeeded(image)
            let data = try encodeImageIO(flattened, typeIdentifier: UTType.jpeg.identifier, quality: q)
            return (data, fmt)
        case "png":
            let data = try encodeImageIO(image, typeIdentifier: UTType.png.identifier, quality: 1.0)
            let oxi = oxipngPath ?? findSystemTool("oxipng")
            var best = data
            if let indexed = tryLosslessIndexedPNG(image, oxipngPath: oxi), indexed.count < best.count {
                best = indexed
            }
            if let oxi, let squeezed = tryOptimizePNG(data: best, oxipngPath: oxi), squeezed.count < best.count {
                best = squeezed
            }
            return (best, "png")
        case "heic":
            let data = try encodeImageIO(image, typeIdentifier: "public.heic", quality: q)
            return (data, "heic")
        case "avif":
            let data = try encodeImageIO(image, typeIdentifier: "public.avif", quality: q)
            return (data, "avif")
        case "tiff", "tif":
            let data = try encodeImageIO(image, typeIdentifier: UTType.tiff.identifier, quality: 1.0)
            return (data, "tiff")
        case "bmp":
            let flattened = flattenOnWhiteIfOpaqueNeeded(image)
            let data = try encodeImageIO(flattened, typeIdentifier: UTType.bmp.identifier, quality: 1.0)
            return (data, "bmp")
        case "gif":
            let data = try encodeImageIO(image, typeIdentifier: UTType.gif.identifier, quality: 1.0)
            return (data, "gif")
        case "tga":
            let data = try encodeImageIO(image, typeIdentifier: "com.truevision.tga-image", quality: 1.0)
            return (data, "tga")
        case "exr":
            let data = try encodeImageIO(image, typeIdentifier: "com.ilm.openexr-image", quality: 1.0)
            return (data, "exr")
        case "ico":
            return (try encodeICO(image), "ico")
        case "icns":
            return (try encodeICNS(image), "icns")
        case "qoi":
            return (try encodeQOI(image), "qoi")
        case "hdr":
            return (try encodeRadianceHDR(image), "hdr")
        case "ppm":
            return (try encodePPM(image), "ppm")
        case "svg":
            let png = try encodeImageIO(image, typeIdentifier: UTType.png.identifier, quality: 1.0)
            let b64 = png.base64EncodedString()
            let svg = """
            <svg xmlns="http://www.w3.org/2000/svg" width="\(image.width)" height="\(image.height)" viewBox="0 0 \(image.width) \(image.height)">
              <image width="\(image.width)" height="\(image.height)" href="data:image/png;base64,\(b64)"/>
            </svg>
            """
            return (Data(svg.utf8), "svg")
        case "webp":
            if let cwebp = findSystemTool("cwebp") {
                let args: (URL, URL) -> [String] = { src, dst in
                    quality >= 100
                        ? ["-lossless", "-z", "9", src.path, "-o", dst.path]
                        : ["-q", "\(max(1, min(100, quality)))", "-m", "6", "-mt", src.path, "-o", dst.path]
                }
                if let webp = try? encodeViaCLI(image: image, ext: "webp", toolPath: cwebp, argsBuilder: args), !webp.isEmpty {
                    return (webp, "webp")
                }
            }
            return (try encodeWebPLossless(image), "webp")
        case "jxl":
            if let cjxl = findSystemTool("cjxl") {
                return (try encodeViaCLI(image: image, ext: "jxl", toolPath: cjxl, argsBuilder: { src, dst in [src.path, dst.path, "-d", "0"] }), "jxl")
            }
            throw NSError(domain: "ImageEngine", code: 20, userInfo: [NSLocalizedDescriptionKey: "Writing JPEG XL (.jxl) requires `cjxl` (install via `brew install jpeg-xl`). Reading .jxl is supported."])
        default:
            throw NSError(domain: "ImageEngine", code: 21, userInfo: [NSLocalizedDescriptionKey: "Unsupported image format: \(format)"])
        }
    }

    private static func encodeImageIO(_ image: CGImage, typeIdentifier: String, quality: Double) throws -> Data {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, typeIdentifier as CFString, 1, nil) else {
            throw NSError(domain: "ImageEngine", code: 10, userInfo: [NSLocalizedDescriptionKey: "macOS cannot encode \(typeIdentifier)"])
        }
        var props: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality,
            kCGImageDestinationEmbedThumbnail: false
        ]
        if typeIdentifier == UTType.tiff.identifier {
            props[kCGImagePropertyTIFFCompression] = 5 // LZW lossless
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "ImageEngine", code: 11, userInfo: [NSLocalizedDescriptionKey: "Failed to encode \(typeIdentifier)"])
        }
        return out as Data
    }

    // MARK: - Direct Conversion & Tools

    public static func convertImage(
        input: URL,
        target: String,
        outDir: URL?,
        options: ConversionOptions,
        suffix: String = "converted",
        oxipngPath: String? = nil
    ) throws -> ConvertedItem {
        let decoded = try decodeCGImage(at: input)
        let resized = resize(decoded, rule: options.resize)

        if target == "same" {
            let ext = input.pathExtension.lowercased()
            let encodeExt = ["jpg", "jpeg", "png", "webp", "heic", "avif", "tiff", "gif", "bmp", "tga", "exr", "qoi", "ppm"].contains(ext) ? ext : "jpg"
            let (data, finalExt) = try encodeData(resized, format: encodeExt, quality: options.quality, oxipngPath: oxipngPath)
            let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: suffix, ext: finalExt)
            try data.write(to: outURL, options: .atomic)
            return .file(input: input, output: outURL)
        }

        if directImageTargets.contains(target) {
            let (data, ext) = try encodeData(resized, format: target, quality: options.quality, oxipngPath: oxipngPath)
            let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: suffix, ext: ext)
            try data.write(to: outURL, options: .atomic)
            return .file(input: input, output: outURL)
        }

        return try runPhotoTool(input: input, image: decoded, resized: resized, tool: target, outDir: outDir, options: options, oxipngPath: oxipngPath)
    }

    private static func runPhotoTool(
        input: URL,
        image: CGImage,
        resized: CGImage,
        tool: String,
        outDir: URL?,
        options: ConversionOptions,
        oxipngPath: String?
    ) throws -> ConvertedItem {
        switch tool {
        case "nobg":
            let cutout = try removeBackground(image)
            let (data, _) = try encodeData(cutout, format: "png", quality: 100, oxipngPath: oxipngPath)
            let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "nobg", ext: "png")
            try data.write(to: outURL, options: .atomic)
            return .file(input: input, output: outURL, note: "Background removed")

        case "clean":
            let outURL = try stripMetadata(input: input, fallbackImage: image, outDir: outDir)
            return .file(input: input, output: outURL, note: "EXIF & GPS stripped")

        case "square":
            let ext = ownWritableExt(input)
            let whiteBg = (ext == "jpg" || ext == "jpeg" || ext == "bmp")
            let squared = padSquare(resized, whiteBackground: whiteBg)
            let (data, finalExt) = try encodeData(squared, format: ext, quality: options.quality, oxipngPath: oxipngPath)
            let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "square", ext: finalExt)
            try data.write(to: outURL, options: .atomic)
            return .file(input: input, output: outURL)

        case "rot-r", "rot-l", "rot-180", "flip-h", "flip-v", "grayscale":
            let transformed = transform(resized, mode: tool)
            let ext = ownWritableExt(input)
            let (data, finalExt) = try encodeData(transformed, format: ext, quality: options.quality, oxipngPath: oxipngPath)
            let sfx = tool == "grayscale" ? "grayscale" : (tool.hasPrefix("flip") ? "flipped" : "rotated")
            let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: sfx, ext: finalExt)
            try data.write(to: outURL, options: .atomic)
            return .file(input: input, output: outURL)

        case "cmp-auto", "cmp-1m", "cmp-500k", "cmp-200k", "cmp-100k", "cmp-lossless":
            return try targetCompress(input: input, image: resized, mode: tool, outDir: outDir, oxipngPath: oxipngPath)

        default:
            throw NSError(domain: "ImageEngine", code: 22, userInfo: [NSLocalizedDescriptionKey: "Unknown photo tool: \(tool)"])
        }
    }

    public static func mergeToAnimatedGIF(inputs: [URL], outDir: URL?, options: ConversionOptions) throws -> ConvertedItem {
        guard let first = inputs.first else {
            throw NSError(domain: "ImageEngine", code: 23, userInfo: [NSLocalizedDescriptionKey: "No images to animate"])
        }
        var frames: [CGImage] = []
        for url in inputs {
            let img = resize(try decodeCGImage(at: url), rule: options.resize)
            frames.append(img)
        }
        let maxW = frames.map(\.width).max() ?? 1
        let maxH = frames.map(\.height).max() ?? 1

        let outURL = OutputPath.uniqueFile(for: first, outDir: outDir, suffix: "animated", ext: "gif")
        let gifProps: [CFString: Any] = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]]
        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.gif.identifier as CFString, frames.count, gifProps as CFDictionary) else {
            throw NSError(domain: "ImageEngine", code: 24, userInfo: [NSLocalizedDescriptionKey: "Could not create animated GIF"])
        }
        let frameProps: [CFString: Any] = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.45]]
        for f in frames {
            let canvas = padToSize(f, width: maxW, height: maxH)
            CGImageDestinationAddImage(dest, canvas, frameProps as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "ImageEngine", code: 25, userInfo: [NSLocalizedDescriptionKey: "Failed to finalize animated GIF"])
        }
        return ConvertedItem(path: outURL.path, pages: frames.count, bytesBefore: nil, bytesAfter: nil, note: "\(frames.count) frames")
    }

    // MARK: - Remove Background (macOS Vision)

    public static func removeBackground(_ image: CGImage) throws -> CGImage {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let request = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([request])
        guard let obs = request.results?.first, !obs.allInstances.isEmpty else {
            throw NSError(domain: "ImageEngine", code: 30, userInfo: [NSLocalizedDescriptionKey: "No clear subject found to keep"])
        }
        let maskBuffer = try obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler)
        return try applyMask(image: image, maskBuffer: maskBuffer)
    }

    private static func applyMask(image: CGImage, maskBuffer: CVPixelBuffer) throws -> CGImage {
        guard let (w, h, mut) = extractRGBA8(image) else {
            throw NSError(domain: "ImageEngine", code: 31, userInfo: [NSLocalizedDescriptionKey: "Pixel extraction failed"])
        }
        var rgba = mut
        CVPixelBufferLockBaseAddress(maskBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(maskBuffer, .readOnly) }

        let mw = CVPixelBufferGetWidth(maskBuffer)
        let mh = CVPixelBufferGetHeight(maskBuffer)
        let bpr = CVPixelBufferGetBytesPerRow(maskBuffer)
        let fmt = CVPixelBufferGetPixelFormatType(maskBuffer)
        guard let base = CVPixelBufferGetBaseAddress(maskBuffer) else {
            throw NSError(domain: "ImageEngine", code: 32, userInfo: [NSLocalizedDescriptionKey: "Empty Vision mask"])
        }

        for y in 0..<h {
            let my = min(mh - 1, y * mh / h)
            for x in 0..<w {
                let mx = min(mw - 1, x * mw / w)
                let maskVal: UInt8
                if fmt == kCVPixelFormatType_OneComponent8 {
                    maskVal = base.advanced(by: my * bpr + mx).load(as: UInt8.self)
                } else {
                    let f = base.advanced(by: my * bpr + mx * 4).loadUnaligned(as: Float32.self)
                    maskVal = UInt8((min(max(f, 0), 1) * 255.0).rounded())
                }
                let idx = (y * w + x) * 4 + 3
                rgba[idx] = UInt8((Int(rgba[idx]) * Int(maskVal) + 127) / 255)
            }
        }
        guard let result = makeCGImage(rgba: rgba, width: w, height: h) else {
            throw NSError(domain: "ImageEngine", code: 33, userInfo: [NSLocalizedDescriptionKey: "Mask compositing failed"])
        }
        return result
    }

    // MARK: - Metadata Strip (Clean EXIF)

    private static func stripMetadata(input: URL, fallbackImage: CGImage, outDir: URL?) throws -> URL {
        let ext = ownWritableExt(input)
        let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "clean", ext: ext)
        guard let src = CGImageSourceCreateWithURL(input as CFURL, nil),
              let uti = CGImageSourceGetType(src),
              let raw = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            let (data, _) = try encodeData(fallbackImage, format: ext, quality: 92)
            try data.write(to: outURL, options: .atomic)
            return outURL
        }
        let orientation = (CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])?[kCGImagePropertyOrientation]
        var cleanProps: [CFString: Any] = [:]
        if let orientation { cleanProps[kCGImagePropertyOrientation] = orientation }
        if let dest = CGImageDestinationCreateWithURL(outURL as CFURL, uti, 1, nil) {
            CGImageDestinationAddImage(dest, raw, cleanProps as CFDictionary)
            if CGImageDestinationFinalize(dest) { return outURL }
        }
        let (data, _) = try encodeData(fallbackImage, format: ext, quality: 92)
        try data.write(to: outURL, options: .atomic)
        return outURL
    }

    private static func tryLosslessIndexedPNG(_ image: CGImage, oxipngPath: String?) -> Data? {
        guard image.width * image.height <= 4_000_000, let (_, _, rgba) = extractRGBA8(image) else { return nil }
        // Quick exact-palette check (<= 256 colors) -> posterized 8-bit PNG reduces deflate size significantly
        var seen = Set<UInt32>()
        seen.reserveCapacity(260)
        for i in stride(from: 0, to: rgba.count, by: 4) {
            let key = (UInt32(rgba[i]) << 24) | (UInt32(rgba[i + 1]) << 16) | (UInt32(rgba[i + 2]) << 8) | UInt32(rgba[i + 3])
            seen.insert(key)
            if seen.count > 256 { return nil }
        }
        guard let cg = makeCGImage(rgba: rgba, width: image.width, height: image.height),
              let data = try? encodeImageIO(cg, typeIdentifier: UTType.png.identifier, quality: 1.0) else { return nil }
        if let oxi = oxipngPath, let squeezed = tryOptimizePNG(data: data, oxipngPath: oxi) {
            return squeezed
        }
        return data
    }

    private static func posterizeRGBA(_ image: CGImage, levelsPerChannel: Int) -> CGImage {
        guard levelsPerChannel >= 2 && levelsPerChannel < 255,
              let (w, h, mut) = extractRGBA8(image) else { return image }
        var rgba = mut
        let step = 255.0 / Double(levelsPerChannel - 1)
        for i in stride(from: 0, to: rgba.count, by: 4) {
            for c in 0..<3 {
                let q = (Double(rgba[i + c]) / step).rounded() * step
                rgba[i + c] = UInt8(max(0, min(255, Int(q))))
            }
        }
        return makeCGImage(rgba: rgba, width: w, height: h) ?? image
    }

    // MARK: - Target-Size & Lossless Compress

    private static func targetCompress(
        input: URL,
        image: CGImage,
        mode: String,
        outDir: URL?,
        oxipngPath: String?
    ) throws -> ConvertedItem {
        let inputSize = (try? FileManager.default.attributesOfItem(atPath: input.path)[.size] as? Int) ?? 0
        let oxi = oxipngPath ?? findSystemTool("oxipng")
        if mode == "cmp-lossless" {
            let ext = ownWritableExt(input)
            let losslessExt = (ext == "jpg" || ext == "jpeg") ? "png" : ext
            let (data, finalExt) = try encodeData(image, format: losslessExt, quality: 100, oxipngPath: oxi)
            let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "lossless", ext: finalExt)
            try data.write(to: outURL, options: .atomic)
            return .file(input: input, output: outURL, note: "Lossless optimized")
        }

        let budget: Int? = switch mode {
        case "cmp-1m": 1_000_000
        case "cmp-500k": 500_000
        case "cmp-200k": 200_000
        case "cmp-100k": 100_000
        default: nil
        }

        let alpha = hasAlpha(image)
        let hasCwebp = findSystemTool("cwebp") != nil

        if budget == nil {
            var bestData: Data?
            var bestExt = alpha ? "png" : "jpg"
            let candidates: [(String, Int)] = alpha
                ? (hasCwebp ? [("webp", 82), ("heic", 82), ("png", 100)] : [("heic", 82), ("png", 100)])
                : [("jpg", 80), ("heic", 80)]
            for (fmt, q) in candidates {
                if let d = try? encodeData(image, format: fmt, quality: q, oxipngPath: oxi).data,
                   bestData == nil || d.count < bestData!.count {
                    bestData = d
                    bestExt = fmt
                }
            }
            let chosen = try bestData ?? encodeData(image, format: alpha ? "png" : "jpg", quality: 80, oxipngPath: oxi).data
            let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "compressed", ext: bestExt)
            if chosen.count >= inputSize && inputSize > 0 {
                let passthrough = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: "compressed", ext: ownWritableExt(input))
                try FileManager.default.copyItem(at: input, to: passthrough)
                return .file(input: input, output: passthrough, note: "Already compact")
            }
            try chosen.write(to: outURL, options: .atomic)
            return .file(input: input, output: outURL)
        }

        let targetBudget = budget!
        // Binary search quality across best codecs, then downscale if still over budget
        var bestData: Data?
        var bestExt = alpha ? (hasCwebp ? "webp" : "heic") : "jpg"
        var currentImg = image
        for scaleAttempt in 0..<6 {
            if scaleAttempt > 0 {
                let nw = max(64, Int(Double(currentImg.width) * 0.78))
                let nh = max(64, Int(Double(currentImg.height) * 0.78))
                currentImg = resizeExact(currentImg, width: nw, height: nh)
            }
            if !alpha {
                for fmt in ["jpg", "heic"] {
                    var lo = 15, hi = 92
                    var found: Data?
                    while lo <= hi {
                        let mid = (lo + hi) / 2
                        guard let candidate = try? encodeData(currentImg, format: fmt, quality: mid).data else { break }
                        if candidate.count <= targetBudget {
                            found = candidate
                            lo = mid + 1
                        } else {
                            hi = mid - 1
                        }
                    }
                    if let found {
                        bestData = found
                        bestExt = fmt
                        break
                    }
                }
                if bestData != nil { break }
            } else {
                let alphaFormats = hasCwebp ? ["webp", "heic"] : ["heic"]
                for fmt in alphaFormats {
                    var lo = 15, hi = 90
                    var found: Data?
                    while lo <= hi {
                        let mid = (lo + hi) / 2
                        guard let candidate = try? encodeData(currentImg, format: fmt, quality: mid).data else { break }
                        if candidate.count <= targetBudget {
                            found = candidate
                            lo = mid + 1
                        } else {
                            hi = mid - 1
                        }
                    }
                    if let found {
                        bestData = found
                        bestExt = fmt
                        break
                    }
                }
                if bestData != nil { break }
                if let png = try? encodeData(currentImg, format: "png", quality: 100, oxipngPath: oxi).data,
                   png.count <= targetBudget {
                    bestData = png
                    bestExt = "png"
                    break
                }
                let qImg = posterizeRGBA(currentImg, levelsPerChannel: scaleAttempt >= 2 ? 12 : 24)
                if let qPng = try? encodeData(qImg, format: "png", quality: 100, oxipngPath: oxi).data,
                   qPng.count <= targetBudget {
                    bestData = qPng
                    bestExt = "png"
                    break
                }
            }
        }
        let finalData: Data
        if let bestData {
            finalData = bestData
        } else if alpha {
            if let heic = try? encodeData(currentImg, format: "heic", quality: 20).data {
                finalData = heic
                bestExt = "heic"
            } else {
                finalData = try encodeData(posterizeRGBA(currentImg, levelsPerChannel: 10), format: "png", quality: 100, oxipngPath: oxi).data
                bestExt = "png"
            }
        } else {
            finalData = try encodeData(currentImg, format: "jpg", quality: 20).data
            bestExt = "jpg"
        }
        let suffix = mode.replacingOccurrences(of: "cmp-", with: "")
        let outURL = OutputPath.uniqueFile(for: input, outDir: outDir, suffix: suffix, ext: bestExt)
        try finalData.write(to: outURL, options: .atomic)
        return .file(input: input, output: outURL)
    }

    // MARK: - Pixel Transforms

    public static func transform(_ image: CGImage, mode: String) -> CGImage {
        let w = image.width
        let h = image.height
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return image }
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        switch mode {
        case "grayscale":
            let ci = CIImage(cgImage: image)
            let filter = CIFilter(name: "CIColorControls")
            filter?.setValue(ci, forKey: kCIInputImageKey)
            filter?.setValue(0.0, forKey: kCIInputSaturationKey)
            if let out = filter?.outputImage, let cg = ciContext.createCGImage(out, from: ci.extent) {
                return cg
            }
            return image

        case "rot-r", "rot-l":
            guard let ctx = CGContext(data: nil, width: h, height: w, bitsPerComponent: 8, bytesPerRow: h * 4, space: srgb, bitmapInfo: info) else { return image }
            if mode == "rot-r" {
                ctx.translateBy(x: CGFloat(h), y: 0)
                ctx.rotate(by: .pi / 2)
                // CGContext origin is bottom-left: clockwise visual 90° is -pi/2!
                ctx.translateBy(x: 0, y: CGFloat(-w))
            }
            let rotCtx = CGContext(data: nil, width: h, height: w, bitsPerComponent: 8, bytesPerRow: h * 4, space: srgb, bitmapInfo: info)!
            if mode == "rot-r" {
                rotCtx.translateBy(x: 0, y: CGFloat(w))
                rotCtx.rotate(by: -.pi / 2)
            } else {
                rotCtx.translateBy(x: CGFloat(h), y: 0)
                rotCtx.rotate(by: .pi / 2)
            }
            rotCtx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return rotCtx.makeImage() ?? image

        case "rot-180":
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: srgb, bitmapInfo: info) else { return image }
            ctx.translateBy(x: CGFloat(w), y: CGFloat(h))
            ctx.rotate(by: .pi)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return ctx.makeImage() ?? image

        case "flip-h":
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: srgb, bitmapInfo: info) else { return image }
            ctx.translateBy(x: CGFloat(w), y: 0)
            ctx.scaleBy(x: -1, y: 1)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return ctx.makeImage() ?? image

        case "flip-v":
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: srgb, bitmapInfo: info) else { return image }
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return ctx.makeImage() ?? image

        default:
            return image
        }
    }

    public static func padSquare(_ image: CGImage, whiteBackground: Bool) -> CGImage {
        let side = max(image.width, image.height)
        return padToSize(image, width: side, height: side, whiteBackground: whiteBackground)
    }

    public static func padToSize(_ image: CGImage, width: Int, height: Int, whiteBackground: Bool = false) -> CGImage {
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return image }
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: srgb, bitmapInfo: info) else {
            return image
        }
        if whiteBackground {
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        let ox = (width - image.width) / 2
        let oy = (height - image.height) / 2
        ctx.draw(image, in: CGRect(x: ox, y: oy, width: image.width, height: image.height))
        return ctx.makeImage() ?? image
    }

    public static func hasAlpha(_ image: CGImage) -> Bool {
        guard let (_, _, rgba) = extractRGBA8(image) else { return false }
        for i in stride(from: 3, to: rgba.count, by: 4) where rgba[i] < 255 {
            return true
        }
        return false
    }

    public static func flattenOnWhiteIfOpaqueNeeded(_ image: CGImage) -> CGImage {
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return image }
        let info = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: srgb, bitmapInfo: info) else {
            return image
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage() ?? image
    }

    public static func ownWritableExt(_ url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg", "png", "webp", "heic", "avif", "tiff", "tif", "gif", "bmp", "tga":
            return ext == "tif" ? "tiff" : ext
        case "heif":
            return "heic"
        default:
            return "jpg"
        }
    }

    // MARK: - Pure Swift Format Encoders & Decoders

    private static func encodeICO(_ image: CGImage) throws -> Data {
        let base = padSquare(image, whiteBackground: false)
        let maxSide = min(base.width, 256)
        var sizes = [16, 32, 48, 64, 128, 256].filter { $0 < maxSide }
        sizes.append(maxSide)

        var pngs: [(Int, Data)] = []
        for s in sizes {
            let scaled = resizeExact(base, width: s, height: s)
            let png = try encodeImageIO(scaled, typeIdentifier: UTType.png.identifier, quality: 1.0)
            pngs.append((s, png))
        }

        var out = Data()
        appendLE16(&out, 0) // reserved
        appendLE16(&out, 1) // type = icon
        appendLE16(&out, UInt16(pngs.count))

        var offset = 6 + 16 * pngs.count
        for (s, png) in pngs {
            out.append(s >= 256 ? 0 : UInt8(s))
            out.append(s >= 256 ? 0 : UInt8(s))
            out.append(0) // palette
            out.append(0) // reserved
            appendLE16(&out, 1) // color planes
            appendLE16(&out, 32) // bpp
            appendLE32(&out, UInt32(png.count))
            appendLE32(&out, UInt32(offset))
            offset += png.count
        }
        for (_, png) in pngs { out.append(png) }
        return out
    }

    private static func encodeICNS(_ image: CGImage) throws -> Data {
        let base = padSquare(resizeExact(image, width: 1024, height: 1024), whiteBackground: false)
        let entries: [(String, Int)] = [
            ("icp4", 16), ("icp5", 32), ("icp6", 64), ("ic07", 128), ("ic08", 256), ("ic09", 512), ("ic10", 1024)
        ]
        var chunks = Data()
        for (tag, size) in entries {
            let scaled = resizeExact(base, width: size, height: size)
            let png = try encodeImageIO(scaled, typeIdentifier: UTType.png.identifier, quality: 1.0)
            chunks.append(contentsOf: tag.utf8)
            appendBE32(&chunks, UInt32(8 + png.count))
            chunks.append(png)
        }
        var out = Data("icns".utf8)
        appendBE32(&out, UInt32(8 + chunks.count))
        out.append(chunks)
        return out
    }

    private static func encodePPM(_ image: CGImage) throws -> Data {
        guard let (w, h, rgba) = extractRGBA8(image) else {
            throw NSError(domain: "ImageEngine", code: 40, userInfo: [NSLocalizedDescriptionKey: "Could not read pixels for PPM"])
        }
        var out = Data("P6\n\(w) \(h)\n255\n".utf8)
        out.reserveCapacity(out.count + w * h * 3)
        for i in stride(from: 0, to: rgba.count, by: 4) {
            out.append(rgba[i])
            out.append(rgba[i + 1])
            out.append(rgba[i + 2])
        }
        return out
    }

    private static func decodeNetpbm(data: Data) throws -> CGImage {
        guard let str = String(data: data.prefix(512), encoding: .ascii),
              str.hasPrefix("P6") else {
            throw NSError(domain: "ImageEngine", code: 41, userInfo: [NSLocalizedDescriptionKey: "Only binary P6 PPM supported directly"])
        }
        var idx = 2
        func nextToken() -> String? {
            while idx < data.count {
                let c = data[idx]
                if c == UInt8(ascii: "#") {
                    while idx < data.count && data[idx] != 10 { idx += 1 }
                } else if c <= 32 {
                    idx += 1
                } else { break }
            }
            let start = idx
            while idx < data.count && data[idx] > 32 { idx += 1 }
            return start < idx ? String(data: data[start..<idx], encoding: .ascii) : nil
        }
        guard let ws = nextToken(), let hs = nextToken(), let ms = nextToken(),
              let w = Int(ws), let h = Int(hs), let maxV = Int(ms), maxV == 255, w > 0, h > 0 else {
            throw NSError(domain: "ImageEngine", code: 42, userInfo: [NSLocalizedDescriptionKey: "Invalid PPM header"])
        }
        idx += 1 // single whitespace byte after maxval
        let expected = w * h * 3
        guard idx + expected <= data.count else {
            throw NSError(domain: "ImageEngine", code: 43, userInfo: [NSLocalizedDescriptionKey: "Truncated PPM payload"])
        }
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        for p in 0..<(w * h) {
            rgba[p * 4]     = data[idx + p * 3]
            rgba[p * 4 + 1] = data[idx + p * 3 + 1]
            rgba[p * 4 + 2] = data[idx + p * 3 + 2]
        }
        guard let cg = makeCGImage(rgba: rgba, width: w, height: h) else {
            throw NSError(domain: "ImageEngine", code: 44, userInfo: [NSLocalizedDescriptionKey: "PPM image failed"])
        }
        return cg
    }

    private static func decodeFarbfeld(data: Data) throws -> CGImage {
        guard data.count >= 16, String(data: data[0..<8], encoding: .ascii) == "farbfeld" else {
            throw NSError(domain: "ImageEngine", code: 45, userInfo: [NSLocalizedDescriptionKey: "Invalid Farbfeld header"])
        }
        let w = Int(readBE32(data, 8))
        let h = Int(readBE32(data, 12))
        guard w > 0, h > 0, data.count >= 16 + w * h * 8 else {
            throw NSError(domain: "ImageEngine", code: 46, userInfo: [NSLocalizedDescriptionKey: "Truncated Farbfeld"])
        }
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        for p in 0..<(w * h) {
            let off = 16 + p * 8
            rgba[p * 4]     = data[off]
            rgba[p * 4 + 1] = data[off + 2]
            rgba[p * 4 + 2] = data[off + 4]
            rgba[p * 4 + 3] = data[off + 6]
        }
        guard let cg = makeCGImage(rgba: rgba, width: w, height: h) else {
            throw NSError(domain: "ImageEngine", code: 47, userInfo: [NSLocalizedDescriptionKey: "Farbfeld failed"])
        }
        return cg
    }

    // QOI codec
    private static func encodeQOI(_ image: CGImage) throws -> Data {
        guard let (w, h, rgba) = extractRGBA8(image) else {
            throw NSError(domain: "ImageEngine", code: 50, userInfo: [NSLocalizedDescriptionKey: "QOI pixel extract failed"])
        }
        var out = Data("qoif".utf8)
        appendBE32(&out, UInt32(w))
        appendBE32(&out, UInt32(h))
        out.append(4) // channels
        out.append(0) // sRGB

        var index = [(UInt8, UInt8, UInt8, UInt8)](repeating: (0, 0, 0, 0), count: 64)
        var prev: (UInt8, UInt8, UInt8, UInt8) = (0, 0, 0, 255)
        var run = 0
        let pxCount = w * h

        for i in 0..<pxCount {
            let off = i * 4
            let px = (rgba[off], rgba[off + 1], rgba[off + 2], rgba[off + 3])
            if px == prev {
                run += 1
                if run == 62 || i == pxCount - 1 {
                    out.append(UInt8(0xC0 | (run - 1)))
                    run = 0
                }
            } else {
                if run > 0 {
                    out.append(UInt8(0xC0 | (run - 1)))
                    run = 0
                }
                let hash = (Int(px.0) * 3 + Int(px.1) * 5 + Int(px.2) * 7 + Int(px.3) * 11) % 64
                if index[hash] == px {
                    out.append(UInt8(hash))
                } else {
                    index[hash] = px
                    if px.3 == prev.3 {
                        let dr = Int8(truncatingIfNeeded: Int(px.0) - Int(prev.0))
                        let dg = Int8(truncatingIfNeeded: Int(px.1) - Int(prev.1))
                        let db = Int8(truncatingIfNeeded: Int(px.2) - Int(prev.2))
                        let drg = Int(dr) - Int(dg)
                        let dbg = Int(db) - Int(dg)
                        if dr >= -2 && dr <= 1 && dg >= -2 && dg <= 1 && db >= -2 && db <= 1 {
                            let rBits = (Int(dr) + 2) << 4
                            let gBits = (Int(dg) + 2) << 2
                            let bBits = Int(db) + 2
                            out.append(UInt8(0x40 | rBits | gBits | bBits))
                        } else if dg >= -32 && dg <= 31 && drg >= -8 && drg <= 7 && dbg >= -8 && dbg <= 7 {
                            out.append(UInt8(0x80 | (Int(dg) + 32)))
                            let rgBits = (drg + 8) << 4
                            let bgBits = dbg + 8
                            out.append(UInt8(rgBits | bgBits))
                        } else {
                            out.append(0xFE)
                            out.append(px.0); out.append(px.1); out.append(px.2)
                        }
                    } else {
                        out.append(0xFF)
                        out.append(px.0); out.append(px.1); out.append(px.2); out.append(px.3)
                    }
                }
                prev = px
            }
        }
        out.append(contentsOf: [0, 0, 0, 0, 0, 0, 0, 1])
        return out
    }

    private static func decodeQOI(data: Data) throws -> CGImage {
        guard data.count >= 22, String(data: data[0..<4], encoding: .ascii) == "qoif" else {
            throw NSError(domain: "ImageEngine", code: 51, userInfo: [NSLocalizedDescriptionKey: "Invalid QOI"])
        }
        let w = Int(readBE32(data, 4))
        let h = Int(readBE32(data, 8))
        guard w > 0, h > 0 else {
            throw NSError(domain: "ImageEngine", code: 52, userInfo: [NSLocalizedDescriptionKey: "Invalid QOI dimensions"])
        }
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        var index = [(UInt8, UInt8, UInt8, UInt8)](repeating: (0, 0, 0, 0), count: 64)
        var px: (UInt8, UInt8, UInt8, UInt8) = (0, 0, 0, 255)
        var run = 0
        var p = 14
        let end = data.count - 8

        for i in 0..<(w * h) {
            if run > 0 {
                run -= 1
            } else if p < end {
                let b1 = data[p]; p += 1
                if b1 == 0xFE, p + 3 <= end {
                    px = (data[p], data[p + 1], data[p + 2], px.3); p += 3
                } else if b1 == 0xFF, p + 4 <= end {
                    px = (data[p], data[p + 1], data[p + 2], data[p + 3]); p += 4
                } else if (b1 & 0xC0) == 0x00 {
                    px = index[Int(b1)]
                } else if (b1 & 0xC0) == 0x40 {
                    px.0 = px.0 &+ UInt8(Int((b1 >> 4) & 0x03) - 2)
                    px.1 = px.1 &+ UInt8(Int((b1 >> 2) & 0x03) - 2)
                    px.2 = px.2 &+ UInt8(Int(b1 & 0x03) - 2)
                } else if (b1 & 0xC0) == 0x80, p < end {
                    let b2 = data[p]; p += 1
                    let vg = Int(b1 & 0x3F) - 32
                    px.0 = px.0 &+ UInt8(vg + Int((b2 >> 4) & 0x0F) - 8)
                    px.1 = px.1 &+ UInt8(vg)
                    px.2 = px.2 &+ UInt8(vg + Int(b2 & 0x0F) - 8)
                } else if (b1 & 0xC0) == 0xC0 {
                    run = Int(b1 & 0x3F)
                }
                let hash = (Int(px.0) * 3 + Int(px.1) * 5 + Int(px.2) * 7 + Int(px.3) * 11) % 64
                index[hash] = px
            }
            let off = i * 4
            rgba[off] = px.0; rgba[off + 1] = px.1; rgba[off + 2] = px.2; rgba[off + 3] = px.3
        }
        guard let cg = makeCGImage(rgba: rgba, width: w, height: h) else {
            throw NSError(domain: "ImageEngine", code: 53, userInfo: [NSLocalizedDescriptionKey: "Failed to build QOI image"])
        }
        return cg
    }

    // Radiance HDR (.hdr) uncompressed RGBE encoder/decoder
    private static func encodeRadianceHDR(_ image: CGImage) throws -> Data {
        guard let (w, h, rgba) = extractRGBA8(image) else {
            throw NSError(domain: "ImageEngine", code: 60, userInfo: [NSLocalizedDescriptionKey: "HDR pixel extract failed"])
        }
        var out = Data("#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y \(h) +X \(w)\n".utf8)
        out.reserveCapacity(out.count + w * h * 4)
        for i in stride(from: 0, to: rgba.count, by: 4) {
            let r = Double(rgba[i]) / 255.0
            let g = Double(rgba[i + 1]) / 255.0
            let b = Double(rgba[i + 2]) / 255.0
            let v = max(r, max(g, b))
            if v < 1e-32 {
                out.append(contentsOf: [0, 0, 0, 0])
            } else {
                let (m, e) = frexp(v)
                let scale = m * 256.0 / v
                out.append(UInt8(min(255, max(0, Int(r * scale)))))
                out.append(UInt8(min(255, max(0, Int(g * scale)))))
                out.append(UInt8(min(255, max(0, Int(b * scale)))))
                out.append(UInt8(e + 128))
            }
        }
        return out
    }

    private static func decodeRadianceHDR(data: Data) throws -> CGImage {
        guard let textEnd = data.range(of: Data("\n\n".utf8))?.upperBound,
              let headerStr = String(data: data[..<textEnd], encoding: .ascii),
              headerStr.contains("RADIANCE") else {
            throw NSError(domain: "ImageEngine", code: 61, userInfo: [NSLocalizedDescriptionKey: "Invalid HDR header"])
        }
        guard let nl = data[textEnd...].firstIndex(of: 10),
              let dimLine = String(data: data[textEnd..<nl], encoding: .ascii) else {
            throw NSError(domain: "ImageEngine", code: 62, userInfo: [NSLocalizedDescriptionKey: "Missing HDR dimensions"])
        }
        let parts = dimLine.split(separator: " ")
        guard parts.count == 4, let h = Int(parts[1]), let w = Int(parts[3]), w > 0, h > 0 else {
            throw NSError(domain: "ImageEngine", code: 63, userInfo: [NSLocalizedDescriptionKey: "Bad HDR dimensions"])
        }
        var p = nl + 1
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            var scan = [UInt8](repeating: 0, count: w * 4)
            if p + 4 <= data.count && data[p] == 2 && data[p + 1] == 2 && ((Int(data[p + 2]) << 8) | Int(data[p + 3])) == w {
                p += 4
                for ch in 0..<4 {
                    var x = 0
                    while x < w && p < data.count {
                        let code = Int(data[p]); p += 1
                        if code > 128 {
                            let count = code - 128
                            guard p < data.count else { break }
                            let val = data[p]; p += 1
                            for _ in 0..<count where x < w { scan[x * 4 + ch] = val; x += 1 }
                        } else {
                            let count = code
                            for _ in 0..<count where x < w && p < data.count { scan[x * 4 + ch] = data[p]; p += 1; x += 1 }
                        }
                    }
                }
            } else if p + w * 4 <= data.count {
                scan = Array(data[p..<(p + w * 4)])
                p += w * 4
            }
            for x in 0..<w {
                let e = Int(scan[x * 4 + 3])
                let idx = (y * w + x) * 4
                if e == 0 {
                    rgba[idx] = 0; rgba[idx + 1] = 0; rgba[idx + 2] = 0
                } else {
                    let f = scalbn(1.0, e - (128 + 8))
                    rgba[idx]     = UInt8(min(255, max(0, Int(pow(Double(scan[x * 4]) * f, 1.0 / 2.2) * 255.0))))
                    rgba[idx + 1] = UInt8(min(255, max(0, Int(pow(Double(scan[x * 4 + 1]) * f, 1.0 / 2.2) * 255.0))))
                    rgba[idx + 2] = UInt8(min(255, max(0, Int(pow(Double(scan[x * 4 + 2]) * f, 1.0 / 2.2) * 255.0))))
                }
            }
        }
        guard let cg = makeCGImage(rgba: rgba, width: w, height: h) else {
            throw NSError(domain: "ImageEngine", code: 64, userInfo: [NSLocalizedDescriptionKey: "Failed to build HDR image"])
        }
        return cg
    }

    private static func decodeSVG(url: URL) -> CGImage? {
        guard let nsImg = NSImage(contentsOf: url) else { return nil }
        var size = nsImg.size
        if size.width < 128 && size.height < 128 && size.width > 0 && size.height > 0 {
            let scale = 1024.0 / max(size.width, size.height)
            size = NSSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        } else if size.width <= 0 || size.height <= 0 {
            size = NSSize(width: 1024, height: 1024)
        }
        var rect = NSRect(origin: .zero, size: size)
        return nsImg.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    // Pure Swift Lossless WebP (VP8L) writer — guaranteed offline support with zero external deps!
    public static func encodeWebPLossless(_ image: CGImage) throws -> Data {
        guard let (w, h, rgba) = extractRGBA8(image) else {
            throw NSError(domain: "ImageEngine", code: 70, userInfo: [NSLocalizedDescriptionKey: "WebP pixel extract failed"])
        }
        guard w <= 16383 && h <= 16383 else {
            throw NSError(domain: "ImageEngine", code: 71, userInfo: [NSLocalizedDescriptionKey: "WebP max side is 16383 px"])
        }

        // Build VP8L bitstream: 0x2F signature, 14-bit w-1, 14-bit h-1, 1-bit alpha, 3-bit version(0)
        var writer = LSBitsWriter()
        writer.writeBits(0x2F, count: 8)
        writer.writeBits(UInt32(w - 1), count: 14)
        writer.writeBits(UInt32(h - 1), count: 14)
        writer.writeBits(1, count: 1) // alpha_is_used
        writer.writeBits(0, count: 3) // version

        // No transforms (0), no color cache (0), single meta-prefix (0)
        writer.writeBits(0, count: 1) // transforms_present = 0
        writer.writeBits(0, count: 1) // use_color_cache = 0
        writer.writeBits(0, count: 1) // use_meta_huffman = 0

        // 5 prefix code groups: Green+Len (280 symbols), Red (256), Blue (256), Alpha (256), Dist (40)
        // Use simple 256-symbol fixed 8-bit prefix code (normal Huffman code with all lengths = 8)
        // Wait: in VP8L, writing a simple code only allows 1 or 2 symbols; for full 256 bytes we write
        // a normal code length header with CL code lengths = 4-bit each for symbols [0..18] where code length 8 is encoded directly!
        func writeFixed8BitAlphabet(alphabetSize: Int) {
            writer.writeBits(0, count: 1) // normal prefix code (not simple)
            // kCodeLengthCodeOrder has 19 entries; we only need symbol 8 (code length = 8) to have length 1!
            // Order: [17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]
            // Symbol 8 is at index 11 -> num_code_lengths = 12 (encoded as 12 - 4 = 8)
            writer.writeBits(8, count: 4) // num_code_lengths = 8 + 4 = 12
            for i in 0..<12 {
                // Only symbol 8 (index 11) gets length 1; wait a valid prefix tree of 1 symbol has length 1?
                // In VP8L, a single code-length symbol of length 1 (code '0') needs 1 more dummy symbol of length 1 (say symbol 0 at index 2) so tree is complete!
                if i == 2 || i == 11 {
                    writer.writeBits(1, count: 3)
                } else {
                    writer.writeBits(0, count: 3)
                }
            }
            // Now symbol 0 -> bit '0' (0), symbol 8 -> bit '1' (1)
            writer.writeBits(0, count: 1) // max_symbol_flag = 0 (encode full alphabetSize)
            for sym in 0..<alphabetSize {
                if sym < 256 {
                    writer.writeBits(1, count: 1) // symbol 8 -> code length 8
                } else {
                    writer.writeBits(0, count: 1) // symbol 0 -> code length 0 (unused)
                }
            }
        }

        // Write 5 prefix trees: Green(280), Red(256), Blue(256), Alpha(256), Distance(40)
        writeFixed8BitAlphabet(alphabetSize: 280) // 256 literals + 24 length codes
        writeFixed8BitAlphabet(alphabetSize: 256)
        writeFixed8BitAlphabet(alphabetSize: 256)
        writeFixed8BitAlphabet(alphabetSize: 256)
        // Distance: simple 1-symbol code (symbol 0)
        writer.writeBits(1, count: 1) // simple
        writer.writeBits(0, count: 1) // 1 symbol
        writer.writeBits(0, count: 1) // 1-bit symbol
        writer.writeBits(0, count: 1) // symbol = 0

        // Write ARGB pixels in G, R, B, A order, with 8-bit bit-reversed Huffman codes!
        // Note: When all 256 symbols have code length 8, canonical Huffman codes equal 0..255, and VP8L reads Huffman bits MSB-first within each LSB bit stream!
        var rev8 = [UInt32](repeating: 0, count: 256)
        for v in 0..<256 {
            var r: UInt32 = 0
            for b in 0..<8 { if (v & (1 << b)) != 0 { r |= UInt32(1 << (7 - b)) } }
            rev8[v] = r
        }

        for i in stride(from: 0, to: rgba.count, by: 4) {
            writer.writeBits(rev8[Int(rgba[i + 1])], count: 8) // G
            writer.writeBits(rev8[Int(rgba[i])], count: 8)     // R
            writer.writeBits(rev8[Int(rgba[i + 2])], count: 8) // B
            writer.writeBits(rev8[Int(rgba[i + 3])], count: 8) // A
        }
        var vp8l = writer.finish()
        if vp8l.count % 2 == 1 { vp8l.append(0) }
        let vp8lUnpaddedLen = writer.byteCount

        var riff = Data("RIFF".utf8)
        appendLE32(&riff, UInt32(4 + 8 + vp8l.count))
        riff.append(contentsOf: "WEBP".utf8)
        riff.append(contentsOf: "VP8L".utf8)
        appendLE32(&riff, UInt32(vp8lUnpaddedLen))
        riff.append(vp8l)
        return riff
    }

    private struct LSBitsWriter {
        private var bytes: [UInt8] = []
        private var current: UInt64 = 0
        private var bitCount: Int = 0

        var byteCount: Int { bytes.count + (bitCount > 0 ? 1 : 0) }

        mutating func writeBits(_ value: UInt32, count: Int) {
            let masked = UInt64(value) & ((1 << count) - 1)
            current |= (masked << bitCount)
            bitCount += count
            while bitCount >= 8 {
                bytes.append(UInt8(current & 0xFF))
                current >>= 8
                bitCount -= 8
            }
        }

        mutating func finish() -> Data {
            if bitCount > 0 {
                bytes.append(UInt8(current & 0xFF))
                current = 0
                bitCount = 0
            }
            return Data(bytes)
        }
    }

    // MARK: - Helpers

    private static func tryOptimizePNG(data: Data, oxipngPath: String) -> Data? {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("sazzle-oxi-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard (try? data.write(to: tmp)) != nil else { return nil }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: oxipngPath)
        proc.arguments = ["-o", "2", "--strip", "safe", tmp.path]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        guard (try? proc.run()) != nil else { return nil }
        proc.waitUntilExit()
        guard proc.terminationStatus == 0, let out = try? Data(contentsOf: tmp), out.count < data.count else { return nil }
        return out
    }

    private static func encodeViaCLI(image: CGImage, ext: String, toolPath: String, argsBuilder: (URL, URL) -> [String]) throws -> Data {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("sazzle-cli-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let src = work.appendingPathComponent("in.png")
        let dst = work.appendingPathComponent("out.\(ext)")
        try encodeImageIO(image, typeIdentifier: UTType.png.identifier, quality: 1.0).write(to: src)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: toolPath)
        proc.arguments = argsBuilder(src, dst)
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            throw NSError(domain: "ImageEngine", code: 80, userInfo: [NSLocalizedDescriptionKey: "Encoder exited with status \(proc.terminationStatus)"])
        }
        return try Data(contentsOf: dst)
    }

    public static func findSystemTool(_ name: String) -> String? {
        for dir in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"] {
            let p = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    private static func appendLE16(_ d: inout Data, _ v: UInt16) {
        var le = v.littleEndian; d.append(Data(bytes: &le, count: 2))
    }
    private static func appendLE32(_ d: inout Data, _ v: UInt32) {
        var le = v.littleEndian; d.append(Data(bytes: &le, count: 4))
    }
    private static func appendBE32(_ d: inout Data, _ v: UInt32) {
        var be = v.bigEndian; d.append(Data(bytes: &be, count: 4))
    }
    private static func readBE32(_ d: Data, _ offset: Int) -> UInt32 {
        (UInt32(d[offset]) << 24) | (UInt32(d[offset + 1]) << 16) | (UInt32(d[offset + 2]) << 8) | UInt32(d[offset + 3])
    }
}
