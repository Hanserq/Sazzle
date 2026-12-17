import Compression
import Foundation

public enum FontEngine {
    public static let fontTargets: Set<String> = ["font-desktop", "woff", "woff2", "eot"]
    public static let fontExtensions: Set<String> = ["ttf", "otf", "woff", "woff2", "eot", "ttc", "otc"]

    public static func isFontFile(_ url: URL) -> Bool {
        fontExtensions.contains(url.pathExtension.lowercased())
    }

    public enum FontKind {
        case sfnt, woff, woff2, collection, eot
    }

    public struct SFNTFont {
        public var flavor: UInt32
        public var tables: [(tag: UInt32, data: Data)]
        public var isCFF: Bool { flavor == 0x4F54544F } // "OTTO"

        public init(flavor: UInt32, tables: [(tag: UInt32, data: Data)]) {
            self.flavor = flavor
            self.tables = tables
        }
    }

    public static func detectKind(_ data: Data) -> FontKind? {
        guard data.count >= 12 else { return nil }
        if data.count >= 82 && data[34] == 0x4C && data[35] == 0x50 && Int(readLE32(data, 0)) == data.count {
            return .eot
        }
        let magic = readBE32(data, 0)
        switch magic {
        case 0x00010000, 0x4F54544F, 0x74727565: return .sfnt
        case 0x774F4646: return .woff // wOFF
        case 0x774F4632: return .woff2 // wOF2
        case 0x74746366: return .collection // ttcf
        default: return nil
        }
    }

    public static func convertFont(input: URL, target: String, outDir: URL?) throws -> ConvertedItem {
        let data = try Data(contentsOf: input)
        let name = input.lastPathComponent
        guard let kind = detectKind(data) else {
            throw NSError(domain: "FontEngine", code: 1, userInfo: [NSLocalizedDescriptionKey: "\"\(name)\" is not a recognized font file"])
        }

        if kind == .collection {
            return try convertCollection(input: input, data: data, target: target, outDir: outDir)
        }

        let font = try parseFont(data: data, kind: kind)
        let (outExt, outBytes) = try encodeFont(font, target: target)
        let already = (target == "woff" && kind == .woff)
            || (target == "woff2" && kind == .woff2)
            || (target == "eot" && kind == .eot)
            || (target == "font-desktop" && kind == .sfnt)
        if already {
            throw NSError(domain: "FontEngine", code: 2, userInfo: [NSLocalizedDescriptionKey: "\"\(name)\" is already \(outExt.uppercased())"])
        }

        let outURL = OutputPath.siblingFile(for: input, outDir: outDir, ext: outExt)
        try outBytes.write(to: outURL, options: .atomic)
        return ConvertedItem.file(input: input, output: outURL, note: "Font → \(outExt.uppercased())")
    }

    private static func convertCollection(input: URL, data: Data, target: String, outDir: URL?) throws -> ConvertedItem {
        let count = Int(readBE32(data, 8))
        guard count > 0 && count <= 1000 && data.count >= 12 + count * 4 else {
            throw NSError(domain: "FontEngine", code: 3, userInfo: [NSLocalizedDescriptionKey: "Damaged font collection"])
        }
        let dir = OutputPath.uniqueDirectory(for: input, outDir: outDir, suffix: "fonts")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var totalBytes: UInt64 = 0
        var lastExt = "ttf"
        for i in 0..<count {
            let offset = Int(readBE32(data, 12 + i * 4))
            let font = try parseSFNT(data: data, at: offset)
            let (ext, bytes) = try encodeFont(font, target: target)
            lastExt = ext
            let face = faceName(font) ?? "\(input.deletingPathExtension().lastPathComponent) \(i + 1)"
            let outURL = OutputPath.namedFile(in: dir, baseName: face, ext: ext)
            try bytes.write(to: outURL, options: .atomic)
            totalBytes += UInt64(bytes.count)
        }
        return ConvertedItem(path: dir.path, pages: count, bytesBefore: UInt64(data.count), bytesAfter: totalBytes, note: "\(count) fonts → \(lastExt.uppercased())")
    }

    // MARK: - Parsers

    public static func parseFont(data: Data, kind: FontKind) throws -> SFNTFont {
        switch kind {
        case .sfnt:
            return try parseSFNT(data: data, at: 0)
        case .woff:
            return try parseWOFF(data: data)
        case .woff2:
            return try parseWOFF2(data: data)
        case .eot:
            return try parseEOT(data: data)
        case .collection:
            return try parseSFNT(data: data, at: Int(readBE32(data, 12)))
        }
    }

    public static func parseSFNT(data: Data, at offset: Int) throws -> SFNTFont {
        guard offset + 12 <= data.count else {
            throw NSError(domain: "FontEngine", code: 4, userInfo: [NSLocalizedDescriptionKey: "Truncated SFNT header"])
        }
        let flavor = readBE32(data, offset)
        let numTables = Int(readBE16(data, offset + 4))
        guard offset + 12 + numTables * 16 <= data.count else {
            throw NSError(domain: "FontEngine", code: 5, userInfo: [NSLocalizedDescriptionKey: "Truncated SFNT table directory"])
        }
        var tables: [(UInt32, Data)] = []
        for i in 0..<numTables {
            let rec = offset + 12 + i * 16
            let tag = readBE32(data, rec)
            let tOff = Int(readBE32(data, rec + 8))
            let tLen = Int(readBE32(data, rec + 12))
            guard tOff >= 0 && tOff + tLen <= data.count else {
                throw NSError(domain: "FontEngine", code: 6, userInfo: [NSLocalizedDescriptionKey: "Invalid SFNT table bounds"])
            }
            tables.append((tag, Data(data[tOff..<(tOff + tLen)])))
        }
        tables.sort { $0.0 < $1.0 }
        return SFNTFont(flavor: flavor, tables: tables)
    }

    private static func parseWOFF(data: Data) throws -> SFNTFont {
        guard data.count >= 44 else {
            throw NSError(domain: "FontEngine", code: 7, userInfo: [NSLocalizedDescriptionKey: "Invalid WOFF header"])
        }
        let flavor = readBE32(data, 4)
        let numTables = Int(readBE16(data, 12))
        guard data.count >= 44 + numTables * 20 else {
            throw NSError(domain: "FontEngine", code: 8, userInfo: [NSLocalizedDescriptionKey: "Truncated WOFF directory"])
        }
        var tables: [(UInt32, Data)] = []
        for i in 0..<numTables {
            let rec = 44 + i * 20
            let tag = readBE32(data, rec)
            let off = Int(readBE32(data, rec + 4))
            let compLen = Int(readBE32(data, rec + 8))
            let origLen = Int(readBE32(data, rec + 12))
            guard off + compLen <= data.count else { continue }
            let slice = Data(data[off..<(off + compLen)])
            let raw: Data
            if compLen == origLen {
                raw = slice
            } else {
                // zlib header (2 bytes) + deflate payload
                let payload = slice.count > 2 ? Data(slice.dropFirst(2)) : slice
                raw = PureZipWriter.inflateRaw(payload, expectedSize: origLen) ?? slice
            }
            tables.append((tag, Data(raw.prefix(origLen))))
        }
        tables.sort { $0.0 < $1.0 }
        return SFNTFont(flavor: flavor, tables: tables)
    }

    private static func parseWOFF2(data: Data) throws -> SFNTFont {
        guard data.count >= 48 else {
            throw NSError(domain: "FontEngine", code: 9, userInfo: [NSLocalizedDescriptionKey: "Invalid WOFF2 header"])
        }
        let flavor = readBE32(data, 4)
        let numTables = Int(readBE16(data, 12))
        let totalCompressed = Int(readBE32(data, 20))
        var pos = 48

        struct Entry { let tag: UInt32; let origLen: Int; let transformLen: Int; let flags: UInt8 }
        var entries: [Entry] = []
        for _ in 0..<numTables {
            guard pos < data.count else { break }
            let flags = data[pos]; pos += 1
            let knownIdx = Int(flags & 0x3F)
            let tag: UInt32
            if knownIdx == 63 {
                guard pos + 4 <= data.count else { break }
                tag = readBE32(data, pos); pos += 4
            } else {
                tag = knownWoff2Tag(knownIdx)
            }
            let origLen = readUIntBase128(data, &pos)
            let transformVersion = (flags >> 6) & 0x03
            let transformLen: Int
            let isGlyfOrLoca = (tag == 0x676C7966 || tag == 0x6C6F6361)
            let hasTransform = isGlyfOrLoca ? (transformVersion != 3) : (transformVersion != 0)
            if hasTransform {
                transformLen = readUIntBase128(data, &pos)
            } else {
                transformLen = origLen
            }
            entries.append(Entry(tag: tag, origLen: origLen, transformLen: transformLen, flags: flags))
        }

        guard pos + totalCompressed <= data.count else {
            throw NSError(domain: "FontEngine", code: 10, userInfo: [NSLocalizedDescriptionKey: "Truncated WOFF2 compressed stream"])
        }
        let stream = try brotliDecompress(Data(data[pos..<(pos + totalCompressed)]))
        var sPos = 0
        var tables: [(UInt32, Data)] = []
        for e in entries {
            let len = e.transformLen
            guard sPos + len <= stream.count else { break }
            let chunk = Data(stream[sPos..<(sPos + len)])
            sPos += len
            tables.append((e.tag, chunk))
        }
        tables.sort { $0.0 < $1.0 }
        return SFNTFont(flavor: flavor, tables: tables)
    }

    private static func parseEOT(data: Data) throws -> SFNTFont {
        let fontDataSize = Int(readLE32(data, 4))
        guard fontDataSize > 12 && data.count >= 82 + fontDataSize else {
            throw NSError(domain: "FontEngine", code: 11, userInfo: [NSLocalizedDescriptionKey: "Invalid EOT font"])
        }
        let flags = readLE32(data, 8)
        if (flags & 1) != 0 {
            throw NSError(domain: "FontEngine", code: 12, userInfo: [NSLocalizedDescriptionKey: "Compressed EOT (MicroType Express) is not supported"])
        }
        let fontStart = data.count - fontDataSize
        return try parseSFNT(data: Data(data[fontStart...]), at: 0)
    }

    // MARK: - Encoders

    public static func encodeFont(_ font: SFNTFont, target: String) throws -> (String, Data) {
        switch target {
        case "woff":
            return ("woff", writeWOFF(font))
        case "woff2":
            return ("woff2", try writeWOFF2(font))
        case "eot":
            guard !font.isCFF else {
                throw NSError(domain: "FontEngine", code: 13, userInfo: [NSLocalizedDescriptionKey: "EOT supports TrueType (.ttf) fonts only"])
            }
            return ("eot", writeEOT(font))
        default:
            return (font.isCFF ? "otf" : "ttf", writeSFNT(font))
        }
    }

    public static func writeSFNT(_ font: SFNTFont) -> Data {
        let tables = font.tables.sorted { $0.tag < $1.tag }
        let n = tables.count
        var entrySelector = 0
        var searchRange = 16
        while searchRange * 2 <= n * 16 {
            searchRange *= 2
            entrySelector += 1
        }
        let rangeShift = n * 16 - searchRange

        var out = Data()
        appendBE32(&out, font.flavor)
        appendBE16(&out, UInt16(n))
        appendBE16(&out, UInt16(searchRange))
        appendBE16(&out, UInt16(entrySelector))
        appendBE16(&out, UInt16(rangeShift))

        var offset = 12 + n * 16
        var body = Data()
        for (tag, tblData) in tables {
            let sum = tableChecksum(tblData)
            appendBE32(&out, tag)
            appendBE32(&out, sum)
            appendBE32(&out, UInt32(offset))
            appendBE32(&out, UInt32(tblData.count))
            body.append(tblData)
            let pad = (4 - (tblData.count % 4)) % 4
            if pad > 0 { body.append(Data(repeating: 0, count: pad)) }
            offset += tblData.count + pad
        }
        out.append(body)
        return out
    }

    public static func writeWOFF(_ font: SFNTFont) -> Data {
        let tables = font.tables.sorted { $0.tag < $1.tag }
        let sfntSize = writeSFNT(font).count
        var dir = Data()
        var body = Data()
        var offset = 44 + tables.count * 20

        for (tag, raw) in tables {
            let compressed = PureZipWriter.deflateRaw(raw)
            // Wrap raw deflate with zlib header + adler32 for valid WOFF zlib table
            var zData = Data([0x78, 0x9C])
            zData.append(compressed)
            appendBE32(&zData, adler32(raw))

            let useZlib = zData.count < raw.count
            let stored = useZlib ? zData : raw

            appendBE32(&dir, tag)
            appendBE32(&dir, UInt32(offset))
            appendBE32(&dir, UInt32(stored.count))
            appendBE32(&dir, UInt32(raw.count))
            appendBE32(&dir, tableChecksum(raw))

            body.append(stored)
            let pad = (4 - (stored.count % 4)) % 4
            if pad > 0 { body.append(Data(repeating: 0, count: pad)) }
            offset += stored.count + pad
        }

        var out = Data("wOFF".utf8)
        appendBE32(&out, font.flavor)
        appendBE32(&out, UInt32(offset))
        appendBE16(&out, UInt16(tables.count))
        appendBE16(&out, 0)
        appendBE32(&out, UInt32(sfntSize))
        appendBE16(&out, 1); appendBE16(&out, 0) // major/minor version
        appendBE32(&out, 0); appendBE32(&out, 0); appendBE32(&out, 0) // meta
        appendBE32(&out, 0); appendBE32(&out, 0) // priv
        out.append(dir)
        out.append(body)
        return out
    }

    public static func writeWOFF2(_ font: SFNTFont) throws -> Data {
        let tables = font.tables.sorted { $0.tag < $1.tag }
        let sfntSize = writeSFNT(font).count
        var dir = Data()
        var rawStream = Data()

        for (tag, raw) in tables {
            let isGlyfOrLoca = (tag == 0x676C7966 || tag == 0x6C6F6361)
            // Version 3 on glyf/loca means "null transform" (untransformed raw stream), valid per WOFF2 spec!
            let flags: UInt8 = (isGlyfOrLoca ? (3 << 6) : 0) | UInt8(63)
            dir.append(flags)
            appendBE32(&dir, tag)
            appendUIntBase128(&dir, raw.count)
            rawStream.append(raw)
        }

        let compressed = try brotliCompress(rawStream)
        let totalLen = 48 + dir.count + compressed.count

        var out = Data("wOF2".utf8)
        appendBE32(&out, font.flavor)
        appendBE32(&out, UInt32(totalLen))
        appendBE16(&out, UInt16(tables.count))
        appendBE16(&out, 0)
        appendBE32(&out, UInt32(sfntSize))
        appendBE32(&out, UInt32(compressed.count))
        appendBE16(&out, 1); appendBE16(&out, 0)
        appendBE32(&out, 0); appendBE32(&out, 0); appendBE32(&out, 0)
        appendBE32(&out, 0); appendBE32(&out, 0)
        out.append(dir)
        out.append(compressed)
        return out
    }

    public static func writeEOT(_ font: SFNTFont) -> Data {
        let sfnt = writeSFNT(font)
        var header = Data(repeating: 0, count: 82)
        let total = 82 + sfnt.count
        writeLE32(&header, 0, UInt32(total))
        writeLE32(&header, 4, UInt32(sfnt.count))
        writeLE32(&header, 12, 0x00020001) // Version
        header[34] = 0x4C; header[35] = 0x50 // Magic LP
        var out = header
        out.append(sfnt)
        return out
    }

    // MARK: - Brotli (via /opt/homebrew/bin/brotli or Apple Compression fallback)

    private static func brotliCompress(_ data: Data) throws -> Data {
        if let brotli = ImageEngine.findSystemTool("brotli") {
            return try runBrotli(bin: brotli, args: ["-q", "11", "-c"], input: data)
        }
        throw NSError(domain: "FontEngine", code: 20, userInfo: [NSLocalizedDescriptionKey: "WOFF2 encoding requires `brotli` (`brew install brotli`)"])
    }

    private static func brotliDecompress(_ data: Data) throws -> Data {
        if let brotli = ImageEngine.findSystemTool("brotli") {
            return try runBrotli(bin: brotli, args: ["-d", "-c"], input: data)
        }
        throw NSError(domain: "FontEngine", code: 21, userInfo: [NSLocalizedDescriptionKey: "WOFF2 decoding requires `brotli` (`brew install brotli`)"])
    }

    private static func runBrotli(bin: String, args: [String], input: Data) throws -> Data {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: bin)
        proc.arguments = args
        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        try proc.run()
        inPipe.fileHandleForWriting.write(input)
        try? inPipe.fileHandleForWriting.close()
        let out = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            throw NSError(domain: "FontEngine", code: 22, userInfo: [NSLocalizedDescriptionKey: "Brotli failed"])
        }
        return out
    }

    // MARK: - Helpers

    private static func faceName(_ font: SFNTFont) -> String? {
        guard let nameData = font.tables.first(where: { $0.tag == 0x6E616D65 })?.data, nameData.count >= 6 else { return nil }
        let count = Int(readBE16(nameData, 2))
        let storageOff = Int(readBE16(nameData, 4))
        for i in 0..<count {
            let rec = 6 + i * 12
            guard rec + 12 <= nameData.count else { break }
            let plat = readBE16(nameData, rec)
            let nameId = readBE16(nameData, rec + 6)
            let len = Int(readBE16(nameData, rec + 8))
            let off = storageOff + Int(readBE16(nameData, rec + 10))
            if nameId == 4 && off + len <= nameData.count {
                let slice = Data(nameData[off..<(off + len)])
                if plat == 3 || plat == 0 {
                    return String(data: slice, encoding: .utf16BigEndian)
                } else if plat == 1 {
                    return String(data: slice, encoding: .macOSRoman)
                }
            }
        }
        return nil
    }

    private static func knownWoff2Tag(_ idx: Int) -> UInt32 {
        let tags = [
            "cmap","head","hhea","hmtx","maxp","name","OS/2","post","cvt ","fpgm","glyf","loca","prep",
            "CFF ","VORG","EBDT","EBLC","gasp","hdmx","kern","LTSH","PCLT","VDMX","vhea","vmtx","BASE",
            "GDEF","GPOS","GSUB","EBSC","JSTF","MATH","CBDT","CBLC","COLR","CPAL","SVG ","sbix","acnt",
            "avar","bdat","bloc","bsln","cvar","fdsc","feat","fmtx","fvar","gvar","hsty","just","lcar",
            "mort","morx","opbd","prop","trak","Zapf","Silf","Glat","Gloc","Feat","Sill"
        ]
        guard idx >= 0 && idx < tags.count else { return 0x3F3F3F3F }
        let bytes = Array(tags[idx].utf8)
        return (UInt32(bytes[0]) << 24) | (UInt32(bytes[1]) << 16) | (UInt32(bytes[2]) << 8) | UInt32(bytes[3])
    }

    private static func readUIntBase128(_ data: Data, _ pos: inout Int) -> Int {
        var accum = 0
        for _ in 0..<5 {
            guard pos < data.count else { break }
            let b = data[pos]; pos += 1
            accum = (accum << 7) | Int(b & 0x7F)
            if (b & 0x80) == 0 { break }
        }
        return accum
    }

    private static func appendUIntBase128(_ out: inout Data, _ value: Int) {
        if value == 0 { out.append(0); return }
        var parts: [UInt8] = []
        var v = value
        while v > 0 {
            parts.append(UInt8(v & 0x7F))
            v >>= 7
        }
        for i in stride(from: parts.count - 1, through: 0, by: -1) {
            out.append(i > 0 ? (parts[i] | 0x80) : parts[i])
        }
    }

    private static func tableChecksum(_ data: Data) -> UInt32 {
        var sum: UInt32 = 0
        var i = 0
        while i + 4 <= data.count {
            sum = sum &+ readBE32(data, i)
            i += 4
        }
        if i < data.count {
            var tail: UInt32 = 0
            for j in 0..<(data.count - i) {
                tail |= UInt32(data[i + j]) << (24 - j * 8)
            }
            sum = sum &+ tail
        }
        return sum
    }

    private static func adler32(_ data: Data) -> UInt32 {
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in data {
            a = (a + UInt32(byte)) % 65521
            b = (b + a) % 65521
        }
        return (b << 16) | a
    }

    private static func appendBE16(_ d: inout Data, _ v: UInt16) {
        var be = v.bigEndian; d.append(Data(bytes: &be, count: 2))
    }
    private static func appendBE32(_ d: inout Data, _ v: UInt32) {
        var be = v.bigEndian; d.append(Data(bytes: &be, count: 4))
    }
    private static func writeLE32(_ d: inout Data, _ offset: Int, _ v: UInt32) {
        d[offset] = UInt8(v & 0xFF)
        d[offset + 1] = UInt8((v >> 8) & 0xFF)
        d[offset + 2] = UInt8((v >> 16) & 0xFF)
        d[offset + 3] = UInt8((v >> 24) & 0xFF)
    }
    private static func readBE16(_ d: Data, _ o: Int) -> UInt16 {
        (UInt16(d[o]) << 8) | UInt16(d[o + 1])
    }
    private static func readBE32(_ d: Data, _ o: Int) -> UInt32 {
        (UInt32(d[o]) << 24) | (UInt32(d[o + 1]) << 16) | (UInt32(d[o + 2]) << 8) | UInt32(d[o + 3])
    }
    private static func readLE32(_ d: Data, _ o: Int) -> UInt32 {
        UInt32(d[o]) | (UInt32(d[o + 1]) << 8) | (UInt32(d[o + 2]) << 16) | (UInt32(d[o + 3]) << 24)
    }
}
