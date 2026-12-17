import Foundation

public enum FinderSelectionReader {
    private static let queue = DispatchQueue(label: "com.sazzle.finder-selection", qos: .userInitiated)

    private static let recordSep = "\u{001E}"

    private static let scriptSource = """
    tell application "Finder"
        set sep to character id 30
        set out to ""
        repeat with f in (get selection)
            try
                set p to POSIX path of (f as alias)
                if out is "" then
                    set out to p
                else
                    set out to out & sep & p
                end if
            end try
        end repeat
        return out
    end tell
    """

    /// Reads selected Finder/Desktop file paths asynchronously with a hard timeout so UI never freezes.
    public static func readSelectionAsync(timeout: TimeInterval = 0.45) async -> [String] {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: readSelectionSync(timeout: timeout))
            }
        }
    }

    public static func readSelectionSync(timeout: TimeInterval = 0.45) -> [String] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", scriptSource]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()

        let done = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in done.signal() }

        do {
            try proc.run()
        } catch {
            return []
        }

        if done.wait(timeout: .now() + timeout) == .timedOut {
            proc.terminate()
            _ = done.wait(timeout: .now() + 0.1)
            return []
        }
        guard proc.terminationStatus == 0 else { return [] }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        guard let raw = String(data: data, encoding: .utf8), !raw.isEmpty else {
            return []
        }
        return parseSelectionOutput(raw)
    }

    /// Parses record-separated (or newline-separated) POSIX paths, de-duplicating and verifying disk existence.
    public static func parseSelectionOutput(_ raw: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        let fm = FileManager.default
        let parts = raw.contains(recordSep)
            ? raw.components(separatedBy: recordSep)
            : raw.components(separatedBy: .newlines)
        for line in parts {
            let cleaned = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            // Finder returns trailing "/" on folders; normalize cleanly unless root "/"
            let normalized = cleaned.count > 1 && cleaned.hasSuffix("/") ? String(cleaned.dropLast()) : cleaned
            guard fm.fileExists(atPath: normalized), seen.insert(normalized).inserted else { continue }
            result.append(normalized)
        }
        return result
    }
}
