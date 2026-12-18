import AppKit
import Combine
import Foundation
import SwiftUI

public enum ActiveSidePanel: Equatable {
    case none
    case workshop
    case editor(path: String, toDownloads: Bool)
    case pdfEditor(path: String, toDownloads: Bool)
    case pages(path: String)
    case summary

    var isEditor: Bool {
        if case .editor = self { return true }
        if case .pdfEditor = self { return true }
        return false
    }
}

public struct PasswordPromptState: Identifiable {
    public let id = UUID()
    public let paths: [String]
    public let target: String
    public let toDownloads: Bool
    public let preset: String?
    public let isUnlocking: Bool
    public let errorMessage: String?
}

public struct WatermarkPromptState: Identifiable {
    public let id = UUID()
    public let paths: [String]
    public let toDownloads: Bool
    public let preset: String?
}

@MainActor
public final class OrbViewModel: ObservableObject {
    public let settingsStore: AppSettingsStore
    public let historyStore: HistoryStore
    public let grantStore: GrantStore
    public let moduleManager: ModuleManager
    public let summaryEngine: AISummaryEngine
    public let updateChecker: UpdateChecker

    @Published public var isDragging: Bool = false
    @Published public var draggedPaths: [String] = []
    @Published public var pickingPaths: [String]? = nil
    @Published public var pickingToDownloads: Bool = false

    @Published public var ringId: RingId = .category
    @Published public var hoveredId: String? = nil {
        didSet {
            guard hoveredId != nil, hoveredId != oldValue, !isWorkshopOpen else { return }
            guard settingsStore.stored.hoverHaptics else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastFeedback >= 0.035 else { return }
            lastFeedback = now
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        }
    }
    private var lastFeedback: TimeInterval = 0
    private lazy var completionCue: NSSound? = {
        guard let url = Bundle.main.url(forResource: "Complete", withExtension: "wav"),
              let sound = NSSound(contentsOf: url, byReference: false) else { return nil }
        sound.volume = 0.45
        return sound
    }()
    @Published public var activePreset: String? = nil
    @Published public var optionKeyDown: Bool = false
    @Published public var estimates: [String: CompressEstimate] = [:]

    @Published public var sidePanel: ActiveSidePanel = .none
    @Published public var panelPlacementSide: PanelPlacementSide = .trailing
    @Published public var workshopEditingRing: RingId = .photo
    @Published public var panelSizePreset: String = "M"
    @Published public var isEditorFullscreen: Bool = false
    @Published public var pendingPDFPaths: [String] = []

    @Published public var status: CoreStatus? = nil
    @Published public var passwordPrompt: PasswordPromptState? = nil
    @Published public var watermarkPrompt: WatermarkPromptState? = nil

    public var onToast: ((ToastPayload) -> Void)?
    public var onPanelLayoutUpdate: ((ActiveSidePanel, String) -> Void)?
    public var onOpenSettings: (() -> Void)?
    public var onRefreshMenu: (() -> Void)?
    public var onHideOrb: (() -> Void)?
    public var onWheelCancelled: (() -> Void)?
    public var onConversionFinished: ((Bool) -> Void)?
    public var orbMiniaturize: (() -> Void)?
    public var orbToggleFullscreen: (() -> Void)?

    public static let navDwellInterval: TimeInterval = 0.20

    private struct NavLatch: Equatable {
        let ringId: RingId
        let index: Int
    }

    private struct PendingNav {
        let ringId: RingId
        let index: Int
        let target: RingId
        let startedAt: Date
        let pointInStage: CGPoint
    }

    private var savedRingBeforeOption: RingId? = nil
    private var lastHoverSwitchAt: Date = .distantPast
    private var lastValidHovered: (id: String, at: Date)? = nil
    private var navLatch: NavLatch? = nil
    private var pendingNav: PendingNav? = nil
    private var navDwellTask: Task<Void, Never>? = nil
    private var lastStagePoint: CGPoint? = nil
    private var lastConsumedSelection: [String]? = nil
    private var lastSeenSelection: [String] = []
    private var pickingFromPaste: Bool = false
    private var clearStatusWorkItem: DispatchWorkItem? = nil
    private var activeConversionTask: Task<Void, Never>? = nil
    private var activeCancelToken: ConversionCancelToken? = nil
    private var estimateTask: Task<Void, Never>? = nil
    private var cancellables = Set<AnyCancellable>()

    public init(
        settingsStore: AppSettingsStore? = nil,
        historyStore: HistoryStore? = nil,
        grantStore: GrantStore? = nil,
        moduleManager: ModuleManager? = nil,
        summaryEngine: AISummaryEngine? = nil,
        updateChecker: UpdateChecker? = nil
    ) {
        self.settingsStore = settingsStore ?? AppSettingsStore()
        self.historyStore = historyStore ?? HistoryStore()
        self.grantStore = grantStore ?? GrantStore()
        self.moduleManager = moduleManager ?? ModuleManager()
        self.summaryEngine = summaryEngine ?? AISummaryEngine()
        self.updateChecker = updateChecker ?? UpdateChecker()

        self.settingsStore.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        self.moduleManager.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        self.summaryEngine.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        self.updateChecker.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
    }

    public var isWorkshopOpen: Bool {
        if case .workshop = sidePanel { return true }
        return false
    }

    public var isSidePanelOpen: Bool {
        sidePanel != .none
    }

    public var isRingOpen: Bool {
        isDragging || pickingPaths != nil || isWorkshopOpen
    }

    public var builtRings: [RingId: Ring] {
        let count = isDragging ? draggedPaths.count : (pickingPaths?.count ?? 0)
        var rings = WorkshopCatalog.buildRings(for: settingsStore.activeWorkspace, aiSupported: summaryEngine.isAvailable,
                                                includeFolder: count > 1 && !isWorkshopOpen)
        rings[.batch] = batchRing
        return rings
    }

    public var currentRing: Ring {
        if isWorkshopOpen {
            let target = settingsStore.activeWorkspace.mode == .direct ? .custom : workshopEditingRing
            return builtRings[target] ?? RingLayout.baseRings[.photo]!
        }
        return builtRings[ringId] ?? RingLayout.baseRings[.category]!
    }

    public var defaultOpenRing: RingId {
        settingsStore.activeWorkspace.mode == .direct ? .custom : .category
    }

    public var currentCoreText: CoreText {
        let editingName: String?
        switch sidePanel {
        case .editor(let path, _), .pdfEditor(let path, _), .pages(let path):
            editingName = URL(fileURLWithPath: path).lastPathComponent
        default:
            editingName = nil
        }

        let activePaths = pickingPaths ?? draggedPaths
        let mergeable = activePaths.count > 1 && activePaths.allSatisfy { ImageEngine.isImageFile(URL(fileURLWithPath: $0)) || PDFEngine.isPDF(URL(fileURLWithPath: $0)) }

        return CoreTextEngine.compute(
            open: isRingOpen,
            dragging: isDragging,
            picking: pickingPaths != nil,
            workshopOpen: isWorkshopOpen,
            ringId: isWorkshopOpen ? (settingsStore.activeWorkspace.mode == .direct ? .custom : workshopEditingRing) : ringId,
            rings: builtRings,
            hovered: hoveredId,
            preset: activePreset,
            estimates: estimates,
            fileCount: activePaths.count,
            mergeable: mergeable,
            settingsSummary: settingsStore.summaryLabel,
            activeWorkspace: settingsStore.activeWorkspace,
            status: status,
            editingName: editingName
        )
    }

    // MARK: - Drag & Pointer Tracking

    private var batchRing: Ring?
    private var manuallyNavigated = false

    private func routeSelection(_ paths: [String]) {
        let workspace = settingsStore.activeWorkspace
        let base = OpeningRing.resolve(paths: paths, workspace: workspace)
        batchRing = OpeningRing.batchRing(paths: paths, opening: base, workspace: workspace)
        let opening: RingId = batchRing == nil ? base : .batch
        cancelPendingNav()
        navLatch = nil
        lastValidHovered = nil
        hoveredId = nil
        if optionKeyDown {
            savedRingBeforeOption = opening
        } else {
            ringId = opening
        }
    }

    public func handleDragEntered(paths: [String], pointInStage: CGPoint, now: Date = Date()) {
        grantStore.setHover(paths)
        draggedPaths = paths
        isDragging = true
        pickingFromPaste = false
        manuallyNavigated = false
        routeSelection(paths)
        activePreset = nil
        estimates = [:]
        updatePointer(pointInStage: pointInStage, isDrag: true, now: now)
    }

    public func handleDragUpdated(pointInStage: CGPoint, now: Date = Date()) {
        updatePointer(pointInStage: pointInStage, isDrag: true, now: now)
    }

    public func handleDragExited() {
        cancelPendingNav()
        navLatch = nil
        lastStagePoint = nil
        isDragging = false
        draggedPaths = []
        hoveredId = nil
        activePreset = nil
        optionKeyDown = false
        savedRingBeforeOption = nil
        estimateTask?.cancel()
        ringId = defaultOpenRing
    }

    public func handleDragDrop(paths: [String], pointInStage: CGPoint, now: Date = Date()) -> Bool {
        grantStore.grant(paths)
        updatePointer(pointInStage: pointInStage, isDrag: true, now: now)
        var pickedId = hoveredId
        if pickedId == nil, let recent = lastValidHovered, now.timeIntervalSince(recent.at) <= 0.18 {
            // Only fall back to recent hovered if pointer is actually outside center core
            let center = CGPoint(x: RingGeometry.stageSize / 2, y: RingGeometry.stageSize / 2)
            let detail = RingLayout.zoneAt(point: pointInStage, center: center, ring: currentRing)
            if case .item = detail.zone {
                pickedId = recent.id
            }
        }
        let preset = activePreset
        let activeDropRing = currentRing
        let returnRingAfterCenter = optionKeyDown ? (savedRingBeforeOption ?? defaultOpenRing) : ringId
        cancelPendingNav()
        navLatch = nil
        lastStagePoint = nil
        isDragging = false
        draggedPaths = []
        hoveredId = nil
        activePreset = nil
        optionKeyDown = false
        savedRingBeforeOption = nil
        estimateTask?.cancel()

        // Drop in center core OR on a submenu nav slice: grab files into hands-free wheel mode!
        guard let pickedId, let item = activeDropRing.items.first(where: { $0.id == pickedId }), !item.disabled else {
            startPicking(paths: paths, toDownloads: false, fromPaste: true)
            ringId = returnRingAfterCenter
            activePreset = preset
            return true
        }
        if let navTarget = item.nav {
            startPicking(paths: paths, toDownloads: false, fromPaste: true)
            performNavSwitch(to: navTarget, at: pointInStage, now: now)
            activePreset = preset
            return true
        }
        let target = item.preset ? "same" : item.id
        let effectivePreset = item.preset ? item.id : preset
        ringId = defaultOpenRing
        execute(paths: paths, target: target, toDownloads: false, preset: effectivePreset)
        return true
    }

    public func updateOptionKey(_ down: Bool) {
        guard isRingOpen && !isWorkshopOpen else { return }
        guard down != optionKeyDown else { return }
        optionKeyDown = down
        cancelPendingNav()
        if down {
            savedRingBeforeOption = ringId
            ringId = .size
            navLatch = nil
            hoveredId = nil
            startLiveEstimates()
        } else if let prev = savedRingBeforeOption {
            ringId = prev
            savedRingBeforeOption = nil
            hoveredId = nil
            estimateTask?.cancel()
            latchNavAtLastPointIfNeeded()
        }
    }

    private func startLiveEstimates() {
        let paths = (pickingPaths ?? draggedPaths).map { URL(fileURLWithPath: $0) }
        guard !paths.isEmpty else { return }
        let ffmpegReady = moduleManager.isReady(.ffmpegMedia)
        estimateTask?.cancel()
        estimateTask = Task {
            let result = await Task.detached {
                CompressEngine.estimateAllLevels(paths: paths, ffmpegAvailable: ffmpegReady)
            }.value
            if !Task.isCancelled {
                self.estimates = result
            }
        }
    }

    private func cancelPendingNav() {
        navDwellTask?.cancel()
        navDwellTask = nil
        pendingNav = nil
    }

    private func latchNavAtLastPointIfNeeded() {
        guard let pt = lastStagePoint else {
            navLatch = nil
            return
        }
        let center = CGPoint(x: RingGeometry.stageSize / 2, y: RingGeometry.stageSize / 2)
        let detail = RingLayout.zoneAt(point: pt, center: center, ring: currentRing)
        if case .item(let idx, let landedItem) = detail.zone, landedItem.nav != nil {
            navLatch = NavLatch(ringId: currentRing.id, index: idx)
            hoveredId = nil
        } else {
            navLatch = nil
        }
    }

    private func performNavSwitch(to target: RingId, at pointInStage: CGPoint, now: Date) {
        cancelPendingNav()
        manuallyNavigated = true
        ringId = target
        lastHoverSwitchAt = now
        let center = CGPoint(x: RingGeometry.stageSize / 2, y: RingGeometry.stageSize / 2)
        let detail = RingLayout.zoneAt(point: pointInStage, center: center, ring: currentRing)
        if case .item(let idx, let landedItem) = detail.zone, landedItem.nav != nil {
            navLatch = NavLatch(ringId: currentRing.id, index: idx)
            hoveredId = nil
        } else {
            navLatch = nil
            if case .item(_, let landedItem) = detail.zone, !landedItem.disabled {
                hoveredId = landedItem.id
                lastValidHovered = (landedItem.id, now)
            } else {
                hoveredId = nil
            }
        }
    }

    public func clearPointerHover() {
        cancelPendingNav()
        hoveredId = nil
    }

    public func updatePointer(pointInStage: CGPoint, isDrag: Bool, now: Date = Date()) {
        guard isRingOpen else { return }
        lastStagePoint = pointInStage
        let ring = currentRing
        let center = CGPoint(x: RingGeometry.stageSize / 2, y: RingGeometry.stageSize / 2)
        let detail = RingLayout.zoneAt(point: pointInStage, center: center, ring: ring)

        switch detail.zone {
        case .core:
            navLatch = nil
            cancelPendingNav()
            hoveredId = nil

        case .item(let index, let item):
            // Keep navigation locked while pointer stays on the entry nav slice (e.g. Back after opening More).
            // Only visiting .core or a different slice index clears this latch.
            if let latch = navLatch {
                if latch.ringId == ring.id && latch.index == index {
                    cancelPendingNav()
                    hoveredId = nil
                    return
                }
                navLatch = nil
            }

            guard !item.disabled else {
                cancelPendingNav()
                hoveredId = nil
                return
            }

            if (isDrag || pickingPaths != nil), let navTarget = item.nav, !isWorkshopOpen {
                hoveredId = item.id
                if let p = pendingNav, p.ringId == ring.id, p.index == index, p.target == navTarget {
                    pendingNav = PendingNav(ringId: p.ringId, index: p.index, target: p.target, startedAt: p.startedAt, pointInStage: pointInStage)
                    if now.timeIntervalSince(p.startedAt) >= Self.navDwellInterval {
                        performNavSwitch(to: navTarget, at: pointInStage, now: now)
                    }
                } else {
                    cancelPendingNav()
                    let currentRingId = ring.id
                    pendingNav = PendingNav(ringId: currentRingId, index: index, target: navTarget, startedAt: now, pointInStage: pointInStage)
                    let ns = UInt64(Self.navDwellInterval * 1_000_000_000)
                    navDwellTask = Task { [weak self] in
                        try? await Task.sleep(nanoseconds: ns)
                        guard !Task.isCancelled, let self else { return }
                        guard let p = self.pendingNav, p.ringId == currentRingId, p.index == index else { return }
                        self.performNavSwitch(to: p.target, at: p.pointInStage, now: Date())
                    }
                }
                return
            }

            cancelPendingNav()
            if (isDrag || pickingPaths != nil) && item.preset {
                activePreset = item.id
            }
            hoveredId = item.id
            lastValidHovered = (item.id, now)
        }
    }

    public func handleStageClick(at pointInStage: CGPoint) {
        if let picking = pickingPaths {
            let center = CGPoint(x: RingGeometry.stageSize / 2, y: RingGeometry.stageSize / 2)
            let detail = RingLayout.zoneAt(point: pointInStage, center: center, ring: currentRing)
            switch detail.zone {
            case .core:
                cancelPickingWheel()
            case .item(_, let item):
                guard !item.disabled else { return }
                if let nav = item.nav {
                    performNavSwitch(to: nav, at: pointInStage, now: Date())
                } else {
                    let target = item.preset ? "same" : item.id
                    let preset = item.preset ? item.id : activePreset
                    let toDownloads = pickingToDownloads
                    closePicking(markConsumed: true)
                    execute(paths: picking, target: target, toDownloads: toDownloads, preset: preset)
                }
            }
            return
        }

        if !isRingOpen {
            if case .summary = sidePanel { return }
            if let first = status?.outputs.first {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: first)])
            }
        }
    }

    // MARK: - Paste, Selection Sync & Side Panels

    public func startPicking(paths: [String], toDownloads: Bool, fromPaste: Bool = true) {
        grantStore.grant(paths)
        pickingPaths = paths
        pickingToDownloads = toDownloads
        pickingFromPaste = fromPaste
        manuallyNavigated = false
        routeSelection(paths)
        activePreset = nil
        lastConsumedSelection = nil
    }

    public func beginHotkeySession(selection: [String]) {
        lastConsumedSelection = nil
        lastSeenSelection = selection
        if !selection.isEmpty {
            startPicking(paths: selection, toDownloads: false, fromPaste: false)
        }
    }

    public func applyLiveSelection(_ selected: [String]) {
        guard !isDragging && !isSidePanelOpen && !pickingFromPaste else { return }
        lastSeenSelection = selected
        if selected.isEmpty {
            lastConsumedSelection = nil
            return
        }
        if let consumed = lastConsumedSelection, consumed == selected {
            return
        }
        lastConsumedSelection = nil
        if pickingPaths == nil {
            startPicking(paths: selected, toDownloads: false, fromPaste: false)
        } else if pickingPaths != selected {
            grantStore.grant(selected)
            pickingPaths = selected
            if !manuallyNavigated { routeSelection(selected) }
            if optionKeyDown {
                startLiveEstimates()
            }
        }
    }

    public func cancelPickingWheel() {
        closePicking(markConsumed: true)
        onWheelCancelled?()
    }

    public func closePicking(markConsumed: Bool = true) {
        cancelPendingNav()
        navLatch = nil
        if markConsumed {
            lastConsumedSelection = pickingPaths ?? (lastSeenSelection.isEmpty ? nil : lastSeenSelection)
        } else {
            lastConsumedSelection = nil
        }
        pickingPaths = nil
        pickingToDownloads = false
        pickingFromPaste = false
        hoveredId = nil
        activePreset = nil
        optionKeyDown = false
        savedRingBeforeOption = nil
        estimateTask?.cancel()
        ringId = defaultOpenRing
    }

    public func toggleWorkshop(_ force: Bool? = nil) {
        let open = force ?? !isWorkshopOpen
        if open {
            sidePanel = .workshop
        } else if isWorkshopOpen {
            sidePanel = .none
        }
        onPanelLayoutUpdate?(sidePanel, panelSizePreset)
    }

    public func openEditor(path: String, toDownloads: Bool) {
        sidePanel = .editor(path: path, toDownloads: toDownloads)
        onPanelLayoutUpdate?(sidePanel, panelSizePreset)
    }

    public func openPDFs(paths: [String], toDownloads: Bool) {
        let pdfs = paths.filter { PDFEngine.isPDF(URL(fileURLWithPath: $0)) }
        guard let first = pdfs.first else {
            setStatus(CoreStatus(title: "Edit PDF", hint: "Choose at least one PDF", tone: .error), clearAfter: 4)
            return
        }
        if case .pdfEditor = sidePanel {
            pendingPDFPaths.append(contentsOf: pdfs)
        } else {
            pendingPDFPaths = Array(pdfs.dropFirst())
            sidePanel = .pdfEditor(path: first, toDownloads: toDownloads)
        }
        onPanelLayoutUpdate?(sidePanel, panelSizePreset)
    }

    public func consumePendingPDFPaths() -> [String] {
        guard !pendingPDFPaths.isEmpty else { return [] }
        let items = pendingPDFPaths
        pendingPDFPaths.removeAll()
        return items
    }

    public func openPages(path: String) {
        sidePanel = .pages(path: path)
        onPanelLayoutUpdate?(sidePanel, panelSizePreset)
    }

    public func openSummary(paths: [String]) {
        sidePanel = .summary
        onPanelLayoutUpdate?(sidePanel, panelSizePreset)
        if let first = paths.first {
            summaryEngine.startJob(for: URL(fileURLWithPath: first))
        }
    }

    public func closeSidePanel() {
        sidePanel = .none
        onPanelLayoutUpdate?(.none, panelSizePreset)
    }

    public func setPanelSizePreset(_ preset: String) {
        panelSizePreset = preset
        onPanelLayoutUpdate?(sidePanel, preset)
    }

    // MARK: - Execution

    public func execute(paths: [String], target: String, toDownloads: Bool, preset: String?, password: String? = nil, watermark: String? = nil) {
        guard !paths.isEmpty else { return }

        if target == WorkshopCatalog.photoEditorId {
            openEditor(path: paths[0], toDownloads: toDownloads)
            return
        }
        if target == WorkshopCatalog.pdfEditorId {
            openPDFs(paths: paths, toDownloads: toDownloads)
            return
        }
        if target == WorkshopCatalog.pdfPagesId {
            openPages(path: paths[0])
            return
        }
        if target == WorkshopCatalog.aiSummaryId {
            openSummary(paths: paths)
            return
        }
        if (target == "zip-lock" || target == "7z-lock") && password == nil {
            passwordPrompt = PasswordPromptState(paths: paths, target: target, toDownloads: toDownloads, preset: preset, isUnlocking: false, errorMessage: nil)
            return
        }
        if target == "pdf-watermark" && watermark == nil {
            watermarkPrompt = WatermarkPromptState(paths: paths, toDownloads: toDownloads, preset: preset)
            return
        }

        cancelActiveConversion(silent: true)
        let cancelToken = ConversionCancelToken()
        activeCancelToken = cancelToken
        setStatus(CoreStatus(title: "Working", hint: paths.count == 1 ? URL(fileURLWithPath: paths[0]).lastPathComponent : "\(paths.count) files", tone: .busy, progress: 0.02))

        activeConversionTask = Task {
            let urls = paths.map { URL(fileURLWithPath: $0) }
            var usedFallback = false
            if let neededModule = await ConversionPipeline.requiredModule(for: target, inputs: urls, moduleManager: moduleManager) {
                let spec = ModuleCatalog.spec(neededModule)
                let (ready, fallback) = await moduleManager.ensureModuleOrPrompt(
                    neededModule,
                    actionLabel: RingLayout.labelOf(target) ?? target.uppercased(),
                    allowFallback: spec.supportsBuiltInFallback
                )
                guard activeCancelToken === cancelToken else { return }
                if !ready || cancelToken.isCancelled || Task.isCancelled {
                    setStatus(nil)
                    return
                }
                usedFallback = fallback
            }

            guard !cancelToken.isCancelled, !Task.isCancelled else { return }
            let opts = settingsStore.conversionOptions(preset: preset)
            let isVideoUpscale = VideoUpscaleEngine.videoUpscaleTargets.contains(target)
            setStatus(CoreStatus(title: "Working", hint: isVideoUpscale ? "Preparing video…" : (paths.count == 1 ? URL(fileURLWithPath: paths[0]).lastPathComponent : "\(paths.count) files"), tone: .busy, progress: 0.04))

            let result = await ConversionPipeline.convertBatch(
                paths: paths,
                target: target,
                toDownloads: toDownloads,
                preset: preset,
                password: password,
                watermarkText: watermark,
                options: opts,
                moduleManager: moduleManager,
                useFallbackForModule: usedFallback,
                cancelToken: cancelToken
            ) { prog in
                Task { @MainActor in
                    guard !cancelToken.isCancelled, self.activeCancelToken === cancelToken else { return }
                    let pct = Int((prog.fraction * 100).rounded())
                    let hint: String
                    if isVideoUpscale && prog.total > 1 {
                        hint = "Frame \(prog.done)/\(prog.total)"
                    } else if prog.unit == "file" {
                        hint = "\(prog.done)/\(prog.total) files"
                    } else {
                        hint = "Converting…"
                    }
                    self.status = CoreStatus(
                        title: "\(pct)%",
                        hint: hint,
                        tone: .busy,
                        progress: prog.fraction
                    )
                }
            }

            if let current = activeCancelToken, current !== cancelToken { return }
            activeCancelToken = nil
            activeConversionTask = nil
            if cancelToken.isCancelled || Task.isCancelled {
                setStatus(CoreStatus(title: "Cancelled", hint: "Stopped", tone: .ok, outputs: []), clearAfter: 2.2)
                onConversionFinished?(false)
                return
            }

            // Detect password-protected archive failure to prompt user automatically
            if result.outputs.isEmpty,
               let firstErr = result.errors.first,
               (firstErr.contains("password-protected") || firstErr.contains("wrong password")) {
                self.status = nil
                self.passwordPrompt = PasswordPromptState(
                    paths: paths,
                    target: target,
                    toDownloads: toDownloads,
                    preset: preset,
                    isUnlocking: true,
                    errorMessage: firstErr.contains("wrong password") ? "Wrong password. Try again." : nil
                )
                return
            }

            if !result.outputs.isEmpty {
                historyStore.record(result.outputs)
                onRefreshMenu?()
            }

            if settingsStore.stored.conversionSounds && result.errors.isEmpty && !result.outputs.isEmpty {
                completionCue?.play()
            }
            if !result.errors.isEmpty && result.outputs.isEmpty {
                setStatus(CoreStatus(title: "Failed", hint: result.errors[0], tone: .error, outputs: []), clearAfter: 5.0)
            } else {
                let name = result.outputs.first.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Done"
                setStatus(CoreStatus(title: result.errors.isEmpty ? "Done" : "\(result.errors.count) failed", hint: result.outputs.count == 1 ? name : "\(result.outputs.count) files · click to show", tone: .ok, outputs: result.outputs), clearAfter: 6.0)
            }

            if let toast = ConversionPipeline.buildToast(result: result, target: target, preset: preset) {
                onToast?(toast)
            }
            onConversionFinished?(result.errors.isEmpty)
        }
    }

    public func cancelActiveConversion(silent: Bool = false) {
        activeCancelToken?.cancel()
        activeConversionTask?.cancel()
        activeCancelToken = nil
        activeConversionTask = nil
        if !silent && status?.tone == .busy {
            setStatus(CoreStatus(title: "Cancelling", hint: "Stopping…", tone: .busy), clearAfter: 2.0)
        }
    }

    public func setStatus(_ next: CoreStatus?, clearAfter seconds: TimeInterval? = nil) {
        clearStatusWorkItem?.cancel()
        status = next
        if let seconds {
            let item = DispatchWorkItem { [weak self] in
                if self?.status?.tone != .busy {
                    self?.status = nil
                }
            }
            clearStatusWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
        }
    }
}
