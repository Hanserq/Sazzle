import AppKit
import Foundation

public enum ResizeRule: Equatable {
    case original
    case scale(Double)
    case maxEdge(Int)
}

public struct ResizeOption: Identifiable, Equatable {
    public let id: String
    public let menuTitle: String
    public let shortLabel: String
    public let rule: ResizeRule
}

public struct QualityOption: Identifiable, Equatable {
    public let id: String
    public let menuTitle: String
    public let value: Int
}

public enum AppDefaults {
    public static let resizeOptions: [ResizeOption] = [
        ResizeOption(id: "original", menuTitle: "Original Size", shortLabel: "", rule: .original),
        ResizeOption(id: "half", menuTitle: "50%", shortLabel: "50%", rule: .scale(0.5)),
        ResizeOption(id: "4k", menuTitle: "Max 3840 px (4K)", shortLabel: "4K", rule: .maxEdge(3840)),
        ResizeOption(id: "1080p", menuTitle: "Max 1920 px (Full HD)", shortLabel: "1080p", rule: .maxEdge(1920)),
        ResizeOption(id: "720p", menuTitle: "Max 1280 px (HD)", shortLabel: "720p", rule: .maxEdge(1280)),
        ResizeOption(id: "800", menuTitle: "Max 800 px", shortLabel: "800 px", rule: .maxEdge(800)),
    ]

    public static let qualityOptions: [QualityOption] = [
        QualityOption(id: "best", menuTitle: "Best (95%)", value: 95),
        QualityOption(id: "high", menuTitle: "High (90%)", value: 90),
        QualityOption(id: "balanced", menuTitle: "Balanced (80%)", value: 80),
        QualityOption(id: "small", menuTitle: "Smaller File (65%)", value: 65),
    ]

    public static let compressQuality: Int = 65
}

public struct ConversionOptions: Equatable {
    public var resize: ResizeRule
    public var quality: Int

    public static let `default` = ConversionOptions(resize: .original, quality: 90)
}

public struct DragShortcut: Codable, Equatable {
    public var modifiers: UInt = NSEvent.ModifierFlags.control.rawValue
    public var key: UInt16?
    public init() {}

    static let flags: [(String, NSEvent.ModifierFlags)] = [
        ("⌃ Control", .control), ("⌥ Option", .option), ("⇧ Shift", .shift), ("⌘ Command", .command), ("fn", .function)
    ]
    static let keys: [(String, UInt16)] = [
        ("Tab",48), ("Space",49), (",",43), (".",47), ("[",33), ("]",30), (";",41),
        ("'",39), ("/",44), ("−",27), ("=",24), ("`",50), ("\\",42),
        ("←",123), ("→",124), ("↑",126), ("↓",125)
    ] + zip("ABCDEFGHIJKLMNOPQRSTUVWXYZ", [0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6])
        .map { (String($0.0), UInt16($0.1)) }

    func matches(_ flags: NSEvent.ModifierFlags) -> Bool {
        let required = NSEvent.ModifierFlags(rawValue: modifiers)
        guard flags.isSuperset(of: required) else { return false }
        guard let key else { return !required.isEmpty }
        return CGEventSource.keyState(.combinedSessionState, key: key)
    }
}

public struct StoredSettings: Codable, Equatable {
    public var resizeId: String
    public var qualityId: String
    public var keepOnTop: Bool
    public var showInDock: Bool
    public var keepOrbVisible: Bool
    public var summonOnDrag: Bool
    public var dragShortcut = DragShortcut()
    public var requireControlDrag = false // Existing preferences use this key to enable the shortcut.
    public var hoverHaptics = false
    public var conversionSounds = false
    public var autoCheckUpdates = true
    public var autoInstallUpdates = false
    public var look: LookSettings

    public static let `default` = StoredSettings(
        resizeId: "original",
        qualityId: "high",
        keepOnTop: true,
        showInDock: true,
        keepOrbVisible: false,
        summonOnDrag: true,
        look: .default
    )

    public init(
        resizeId: String,
        qualityId: String,
        keepOnTop: Bool,
        showInDock: Bool,
        keepOrbVisible: Bool = false,
        summonOnDrag: Bool = true,
        look: LookSettings
    ) {
        self.resizeId = resizeId
        self.qualityId = qualityId
        self.keepOnTop = keepOnTop
        self.showInDock = showInDock
        self.keepOrbVisible = keepOrbVisible
        self.summonOnDrag = summonOnDrag
        self.look = look
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        resizeId = try c.decodeIfPresent(String.self, forKey: .resizeId) ?? "original"
        qualityId = try c.decodeIfPresent(String.self, forKey: .qualityId) ?? "high"
        keepOnTop = try c.decodeIfPresent(Bool.self, forKey: .keepOnTop) ?? true
        showInDock = try c.decodeIfPresent(Bool.self, forKey: .showInDock) ?? true
        keepOrbVisible = try c.decodeIfPresent(Bool.self, forKey: .keepOrbVisible) ?? false
        summonOnDrag = try c.decodeIfPresent(Bool.self, forKey: .summonOnDrag) ?? true
        conversionSounds = try c.decodeIfPresent(Bool.self, forKey: .conversionSounds) ?? false
        hoverHaptics = try c.decodeIfPresent(Bool.self, forKey: .hoverHaptics) ?? false
        autoCheckUpdates = try c.decodeIfPresent(Bool.self, forKey: .autoCheckUpdates) ?? true
        autoInstallUpdates = try c.decodeIfPresent(Bool.self, forKey: .autoInstallUpdates) ?? false
        dragShortcut = try c.decodeIfPresent(DragShortcut.self, forKey: .dragShortcut) ?? DragShortcut()
        requireControlDrag = try c.decodeIfPresent(Bool.self, forKey: .requireControlDrag) ?? false
        look = try c.decodeIfPresent(LookSettings.self, forKey: .look) ?? .default
    }
}

public enum AppPaths {
    public static var appSupportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Sazzle", isDirectory: true)
    }

    public static var modelsDir: URL {
        appSupportDir.appendingPathComponent("models", isDirectory: true)
    }

    public static var toolsDir: URL {
        appSupportDir.appendingPathComponent("tools", isDirectory: true)
    }

    public static var cacheDir: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("Sazzle", isDirectory: true)
    }

    public static var downloadsDir: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads")
    }

    public static func ensureDirectories() {
        try? FileManager.default.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: modelsDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: toolsDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    }
}

@MainActor
public final class AppSettingsStore: ObservableObject {
    @Published public var stored: StoredSettings
    @Published public var workspaces: WorkspacesState

    private let settingsFile: URL
    private let workspacesFile: URL

    public init(directory: URL = AppPaths.appSupportDir) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.settingsFile = directory.appendingPathComponent("settings.json")
        self.workspacesFile = directory.appendingPathComponent("workspaces.json")

        if let data = try? Data(contentsOf: settingsFile),
           let decoded = try? JSONDecoder().decode(StoredSettings.self, from: data) {
            self.stored = decoded
        } else {
            self.stored = .default
        }

        if let data = try? Data(contentsOf: workspacesFile),
           let decoded = try? JSONDecoder().decode(WorkspacesState.self, from: data),
           !decoded.workspaces.isEmpty {
            var state = decoded
            if !state.workspaces.contains(where: { $0.id == state.activeId }) {
                state.activeId = state.workspaces[0].id
            }
            self.workspaces = state
        } else {
            self.workspaces = WorkspacesState(activeId: "all-rooms", workspaces: WorkshopCatalog.defaultWorkspaces)
        }
    }

    public var activeWorkspace: WorkspaceConfig {
        workspaces.workspaces.first(where: { $0.id == workspaces.activeId }) ?? workspaces.workspaces[0]
    }

    public var resizeOption: ResizeOption {
        AppDefaults.resizeOptions.first(where: { $0.id == stored.resizeId }) ?? AppDefaults.resizeOptions[0]
    }

    public var qualityOption: QualityOption {
        AppDefaults.qualityOptions.first(where: { $0.id == stored.qualityId }) ?? AppDefaults.qualityOptions[1]
    }

    public var summaryLabel: String? {
        var parts: [String] = []
        if !resizeOption.shortLabel.isEmpty { parts.append(resizeOption.shortLabel) }
        if stored.qualityId != "high" { parts.append("\(qualityOption.value)%") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    public func conversionOptions(preset: String?) -> ConversionOptions {
        var opts = ConversionOptions(resize: resizeOption.rule, quality: qualityOption.value)
        if preset == "compress" {
            opts.quality = min(AppDefaults.compressQuality, opts.quality)
        } else if let preset, let match = AppDefaults.resizeOptions.first(where: { $0.id == preset }) {
            opts.resize = match.rule
        }
        return opts
    }

    public func setResize(_ id: String) {
        guard AppDefaults.resizeOptions.contains(where: { $0.id == id }) else { return }
        stored.resizeId = id
        saveSettings()
    }

    public func setQuality(_ id: String) {
        guard AppDefaults.qualityOptions.contains(where: { $0.id == id }) else { return }
        stored.qualityId = id
        saveSettings()
    }

    public func setKeepOnTop(_ on: Bool) {
        stored.keepOnTop = on
        saveSettings()
    }

    public func setShowInDock(_ on: Bool) {
        stored.showInDock = on
        saveSettings()
    }

    public func setKeepOrbVisible(_ on: Bool) {
        stored.keepOrbVisible = on
        saveSettings()
    }

    public func setSummonOnDrag(_ on: Bool) {
        stored.summonOnDrag = on
        saveSettings()
    }

    public func updateLook(_ look: LookSettings) {
        stored.look = look
        saveSettings()
    }

    public func selectWorkspace(_ id: String) {
        guard workspaces.workspaces.contains(where: { $0.id == id }) else { return }
        workspaces.activeId = id
        saveWorkspaces()
    }

    public func createWorkspace(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let id = "custom-\(Int(Date().timeIntervalSince1970))"
        let ws = WorkspaceConfig(
            id: id,
            name: trimmed,
            mode: .direct,
            customSlots: activeWorkspace.customSlots,
            roomSlots: [:],
            builtin: false
        )
        workspaces.workspaces.append(ws)
        workspaces.activeId = id
        saveWorkspaces()
    }

    public func deleteWorkspace(_ id: String) {
        guard let idx = workspaces.workspaces.firstIndex(where: { $0.id == id && !$0.builtin }) else { return }
        workspaces.workspaces.remove(at: idx)
        if workspaces.activeId == id {
            workspaces.activeId = workspaces.workspaces[0].id
        }
        saveWorkspaces()
    }

    public func setWorkspaceMode(_ mode: WorkspaceMode) {
        guard let idx = workspaces.workspaces.firstIndex(where: { $0.id == workspaces.activeId }) else { return }
        workspaces.workspaces[idx].mode = mode
        saveWorkspaces()
    }

    public func updateSlots(ringId: RingId, slots: [String]) {
        guard let idx = workspaces.workspaces.firstIndex(where: { $0.id == workspaces.activeId }) else { return }
        if ringId == .custom {
            workspaces.workspaces[idx].customSlots = slots
        } else {
            workspaces.workspaces[idx].roomSlots[ringId.rawValue] = slots
        }
        saveWorkspaces()
    }

    public func resetRing(_ ringId: RingId, aiSupported: Bool) {
        guard let idx = workspaces.workspaces.firstIndex(where: { $0.id == workspaces.activeId }) else { return }
        if ringId == .custom {
            workspaces.workspaces[idx].customSlots = WorkshopCatalog.defaultSlots(for: .custom, aiSupported: aiSupported)
        } else {
            workspaces.workspaces[idx].roomSlots.removeValue(forKey: ringId.rawValue)
        }
        saveWorkspaces()
    }

    public func saveSettings() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(stored) {
            try? data.write(to: settingsFile, options: .atomic)
        }
    }

    public func saveWorkspaces() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(workspaces) {
            try? data.write(to: workspacesFile, options: .atomic)
        }
    }
}

public struct HistoryData: Codable {
    public var recent: [String]
    public var lastBatch: [String]
}

@MainActor
public final class HistoryStore: ObservableObject {
    @Published public private(set) var recent: [String] = []
    @Published public private(set) var lastBatch: [String] = []

    private let file: URL
    private let limit = 50

    public init(directory: URL = AppPaths.appSupportDir) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.file = directory.appendingPathComponent("history.json")
        if let data = try? Data(contentsOf: file),
           let decoded = try? JSONDecoder().decode(HistoryData.self, from: data) {
            self.recent = decoded.recent
            self.lastBatch = decoded.lastBatch
        }
    }

    public func record(_ outputs: [String]) {
        guard !outputs.isEmpty else { return }
        lastBatch = outputs
        var next = outputs + recent.filter { !outputs.contains($0) }
        if next.count > limit { next = Array(next.prefix(limit)) }
        recent = next
        save()
    }

    public func clear() {
        recent = []
        lastBatch = []
        save()
    }

    public func undoLastBatch() -> (count: Int, error: String?) {
        let targets = lastBatch
        guard !targets.isEmpty else { return (0, nil) }
        var trashed = 0
        for path in targets {
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: path) else { continue }
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                trashed += 1
            } catch {
                return (trashed, error.localizedDescription)
            }
        }
        recent.removeAll { targets.contains($0) }
        lastBatch = []
        save()
        return (trashed, nil)
    }

    private func save() {
        let dataObj = HistoryData(recent: recent, lastBatch: lastBatch)
        if let data = try? JSONEncoder().encode(dataObj) {
            try? data.write(to: file, options: .atomic)
        }
    }
}

public final class GrantStore {
    private let lock = NSLock()
    private var hovered: Set<String> = []
    private var dropped: Set<String> = []

    public init() {}

    public func setHover(_ paths: [String]) {
        lock.lock()
        hovered = Set(paths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        lock.unlock()
    }

    public func grant(_ paths: [String]) {
        lock.lock()
        for p in paths {
            dropped.insert(URL(fileURLWithPath: p).standardizedFileURL.path)
        }
        lock.unlock()
    }

    public func isGranted(_ path: String, allowHover: Bool = false) -> Bool {
        let norm = URL(fileURLWithPath: path).standardizedFileURL.path
        lock.lock()
        defer { lock.unlock() }
        if dropped.contains(norm) { return true }
        return allowHover && hovered.contains(norm)
    }
}
