import Foundation
import zlib

/// Losslessly repack simple Flate streams in a fresh PDFKit export. Only
/// handle Quartz's single classic xref table. Keep every other object verbatim.
enum PDFCompact {
    static func repack(_ data: Data) -> Data? {
        guard data.count < 128 * 1024 * 1024,
              let marker = data.range(of: Data("\nstartxref\n".utf8), options: .backwards),
              let xref = Int(String(decoding: data[marker.upperBound...].prefix(while: { $0 != 10 }), as: UTF8.self)),
              xref > 0, xref < marker.lowerBound,
              let trailer = data.range(of: Data("trailer\n".utf8), in: xref..<marker.lowerBound) else { return nil }
        let suffix = data[trailer.lowerBound..<marker.upperBound]
        guard !["/Encrypt", "/Prev", "/XRefStm"].contains(where: { suffix.range(of: Data($0.utf8)) != nil }) else { return nil }
        let rows = String(decoding: data[xref..<trailer.lowerBound], as: UTF8.self).split(separator: "\n")
        guard rows.count > 3, rows[0] == "xref", rows[1] == "0 \(rows.count - 2)",
              rows[2].hasSuffix("65535 f ") else { return nil }
        var objects = [(id: Int, offset: Int)]()
        for (i, row) in rows.dropFirst(3).enumerated() {
            if row == "0000000000 00000 n " { continue } // Unused Quartz object number
            guard row.hasSuffix(" 00000 n "), let offset = Int(row.prefix(10)), offset > 0, offset < xref,
                  data[offset...].starts(with: "\(i+1) 0 obj\n".utf8) else { return nil }
            objects.append((i + 1, offset))
        }
        guard !objects.isEmpty else { return nil }
        objects.sort { $0.offset < $1.offset }
        var output = Data(data.prefix(objects[0].offset))
        var offsets = [Int](repeating: 0, count: rows.count - 2)
        for (i, object) in objects.enumerated() {
            let end = i + 1 < objects.count ? objects[i + 1].offset : xref
            guard end > object.offset else { return nil }
            offsets[object.id] = output.count
            let bytes = data[object.offset..<end]
            let prefix = "\(object.id) 0 obj\n<< /Length "
            let stream = " /Filter /FlateDecode >>\nstream\n"
            let tail = "\nendstream\nendobj\n"
            if bytes.starts(with: prefix.utf8),
               let length = Int(String(decoding: bytes.dropFirst(prefix.utf8.count).prefix(10).prefix(while: { (48...57).contains($0) }), as: UTF8.self)),
               length > 64, length < 2_000_000,
               bytes.starts(with: (prefix + String(length) + stream).utf8),
               bytes.suffix(tail.utf8.count).elementsEqual(tail.utf8),
               bytes.count == prefix.utf8.count + String(length).count + stream.utf8.count + length + tail.utf8.count,
               let packed = deflate(Data(bytes.dropLast(tail.utf8.count).suffix(length))) {
                output.append(contentsOf: (prefix + String(packed.count) + stream).utf8)
                output.append(packed)
                output.append(contentsOf: tail.utf8)
            } else {
                output.append(bytes)
            }
        }
        guard output.count < xref else { return nil }
        let newXref = output.count
        output.append(contentsOf: "xref\n0 \(offsets.count)\n0000000000 65535 f \n".utf8)
        for offset in offsets.dropFirst() {
            output.append(contentsOf: String(format: "%010ld 00000 n \n", offset).utf8)
        }
        output.append(suffix)
        output.append(contentsOf: "\(newXref)\n%%EOF\n".utf8)
        return output.count < data.count ? output : nil
    }

    private static func deflate(_ bytes: Data) -> Data? {
        var size = uLong(min(8_388_608, bytes.count * 64))
        var raw = [UInt8](repeating: 0, count: Int(size))
        var consumed = uLong(bytes.count)
        let status = bytes.withUnsafeBytes {
            uncompress2(&raw, &size, $0.bindMemory(to: UInt8.self).baseAddress, &consumed)
        }
        guard status == Z_OK, consumed == bytes.count else { return nil }
        var length = uLong(bytes.count)
        var packed = [UInt8](repeating: 0, count: bytes.count)
        guard compress2(&packed, &length, raw, size, Z_BEST_COMPRESSION) == Z_OK,
              length < bytes.count else { return nil }
        return Data(packed.prefix(Int(length)))
    }
}
