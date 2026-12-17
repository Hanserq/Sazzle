import Foundation

public enum OutputPath {
    private static let lock = NSLock()
    private static var reserved: Set<String> = []

    public static func beginBatch() {
        lock.lock()
        reserved.removeAll()
        lock.unlock()
    }

    public static func endBatch() {
        lock.lock()
        reserved.removeAll()
        lock.unlock()
    }

    public static func uniqueFile(
        for input: URL,
        outDir: URL?,
        suffix: String,
        ext: String
    ) -> URL {
        let dir = outDir ?? input.deletingLastPathComponent()
        let stem = input.deletingPathExtension().lastPathComponent
        let baseName = suffix.isEmpty ? stem : "\(stem)_\(suffix)"
        return claimUniqueFile(in: dir, baseName: baseName, ext: ext)
    }

    public static func siblingFile(
        for input: URL,
        outDir: URL?,
        ext: String
    ) -> URL {
        let dir = outDir ?? input.deletingLastPathComponent()
        let stem = input.deletingPathExtension().lastPathComponent
        return claimUniqueFile(in: dir, baseName: stem, ext: ext)
    }

    public static func namedFile(in dir: URL, baseName: String, ext: String?) -> URL {
        claimUniqueFile(in: dir, baseName: baseName, ext: ext)
    }

    public static func uniqueDirectory(for input: URL, outDir: URL?, suffix: String) -> URL {
        let dir = outDir ?? input.deletingLastPathComponent()
        let stem = input.deletingPathExtension().lastPathComponent
        let baseName = suffix.isEmpty ? stem : "\(stem)_\(suffix)"
        return claimUniqueDir(in: dir, baseName: baseName)
    }

    public static func namedDirectory(in dir: URL, baseName: String) -> URL {
        claimUniqueDir(in: dir, baseName: baseName)
    }

    private static func claimUniqueFile(in dir: URL, baseName: String, ext: String?) -> URL {
        let cleanExt = (ext ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "."))
        lock.lock()
        defer { lock.unlock() }
        var index = 1
        while true {
            let namePart = index == 1 ? baseName : "\(baseName)_\(index)"
            let filename = cleanExt.isEmpty ? namePart : "\(namePart).\(cleanExt)"
            let candidate = dir.appendingPathComponent(filename)
            let path = candidate.path
            if !reserved.contains(path) && !FileManager.default.fileExists(atPath: path) {
                reserved.insert(path)
                return candidate
            }
            index += 1
        }
    }

    private static func claimUniqueDir(in dir: URL, baseName: String) -> URL {
        lock.lock()
        defer { lock.unlock() }
        var index = 1
        while true {
            let filename = index == 1 ? baseName : "\(baseName)_\(index)"
            let candidate = dir.appendingPathComponent(filename, isDirectory: true)
            let path = candidate.path
            if !reserved.contains(path) && !FileManager.default.fileExists(atPath: path) {
                reserved.insert(path)
                return candidate
            }
            index += 1
        }
    }
}
