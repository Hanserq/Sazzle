import AppKit
import Carbon
import Combine
import ObjectiveC
import SwiftUI

private extension Notification.Name {
    static let sazzleDropAccepted = Notification.Name("sazzleDropAccepted")
}

public final class OrbPanel: NSPanel {
    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    // Tell Liquid Glass (NSGlassEffectView) to keep full active luminosity even while Finder owns focus during drags
    @objc(_hasActiveAppearance)
    public var _hasActiveAppearance: Bool { true }

    @objc(_hasActiveAppearanceIgnoringKeyFocus)
    public var _hasActiveAppearanceIgnoringKeyFocus: Bool { true }
}

private final class StatusBarDropView: NSView {
    var onDragWake: ((NSPoint) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        NSEvent.pressedMouseButtons != 0 ? super.hitTest(point) : nil
    }

    override func mouseDown(with event: NSEvent) {
        superview?.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        superview?.rightMouseDown(with: event)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let screenPt = window?.convertPoint(toScreen: sender.draggingLocation) {
            Task { @MainActor in self.onDragWake?(screenPt) }
        }
        return .copy
    }
}

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    weak var vm: OrbViewModel?
    private var twoFingerStart: Date?
    private var twoFingerStartLocs: [ObjectIdentifier: NSPoint] = [:]
    private var twoFingerMovedTooFar = false
    var onIdleOrbMoved: (() -> Void)?

    required init(rootView: Content) {
        super.init(rootView: rootView)
        allowedTouchTypes = [.indirect]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let canDragIdle = MainActor.assumeIsolated { () -> Bool in
            guard let vm else { return false }
            let hasPrompt = vm.moduleManager.activePrompt != nil || vm.passwordPrompt != nil || vm.watermarkPrompt != nil
            return !vm.isRingOpen && !vm.isSidePanelOpen && !hasPrompt
        }
        guard canDragIdle, let win = window else {
            super.mouseDown(with: event)
            return
        }

        let local = convert(event.locationInWindow, from: nil)
        let dx = local.x - 160
        let dyFromTopCenter = (bounds.height - local.y) - 160
        // Leave top-right xmark close button and busy Cancel pill to SwiftUI Button
        if hypot(dx - 42, dyFromTopCenter + 42) <= 15 {
            super.mouseDown(with: event)
            return
        }
        let busyCancelHit = MainActor.assumeIsolated { () -> Bool in
            guard let vm else { return false }
            return vm.status?.tone == .busy && abs(dx) <= 38 && dyFromTopCenter >= 14 && dyFromTopCenter <= 42
        }
        if busyCancelHit {
            super.mouseDown(with: event)
            return
        }

        let startMouse = NSEvent.mouseLocation
        let startOrigin = win.frame.origin
        var moved = false

        while let next = win.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp {
                break
            }
            let nowMouse = NSEvent.mouseLocation
            let deltaX = nowMouse.x - startMouse.x
            let deltaY = nowMouse.y - startMouse.y
            if !moved && hypot(deltaX, deltaY) >= 3 {
                moved = true
            }
            if moved {
                let proposed = NSPoint(x: startOrigin.x + deltaX, y: startOrigin.y + deltaY)
                let screen = NSScreen.screens.first(where: { $0.frame.contains(nowMouse) })
                    ?? NSScreen.screens.first(where: { $0.frame.intersects(win.frame) })
                    ?? NSScreen.main
                let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
                let clamped = ScreenLayout.clampOrigin(proposed, size: win.frame.size, visibleFrame: vf, edgePadding: 16)
                win.setFrameOrigin(clamped)
            }
        }

        if moved {
            MainActor.assumeIsolated {
                onIdleOrbMoved?()
            }
        } else {
            MainActor.assumeIsolated {
                guard let vm else { return }
                if abs(dx) <= 44 && dyFromTopCenter >= 16 && dyFromTopCenter <= 42 && vm.currentCoreText.badge == "Customize" {
                    vm.toggleWorkshop(true)
                } else if let first = vm.status?.outputs.first {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: first)])
                }
            }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let handled = MainActor.assumeIsolated { () -> Bool in
            guard let vm, vm.pickingPaths != nil else { return false }
            vm.cancelPickingWheel()
            return true
        }
        if handled { return }
        super.rightMouseDown(with: event)
    }

    override func touchesBegan(with event: NSEvent) {
        if vm?.pickingPaths != nil {
            let touching = event.touches(matching: .touching, in: self)
            if touching.count == 2 {
                twoFingerStart = Date()
                twoFingerMovedTooFar = false
                var map: [ObjectIdentifier: NSPoint] = [:]
                for t in touching {
                    map[ObjectIdentifier(t.identity as AnyObject)] = t.normalizedPosition
                }
                twoFingerStartLocs = map
            } else if touching.count > 2 {
                twoFingerStart = nil
            }
        }
        super.touchesBegan(with: event)
    }

    override func touchesMoved(with event: NSEvent) {
        if let _ = twoFingerStart {
            for t in event.touches(matching: .touching, in: self) {
                if let start = twoFingerStartLocs[ObjectIdentifier(t.identity as AnyObject)] {
                    if hypot(t.normalizedPosition.x - start.x, t.normalizedPosition.y - start.y) > 0.06 {
                        twoFingerMovedTooFar = true
                    }
                }
            }
        }
        super.touchesMoved(with: event)
    }

    override func touchesEnded(with event: NSEvent) {
        if let started = twoFingerStart {
            let remaining = event.touches(matching: .touching, in: self)
            if remaining.isEmpty {
                let elapsed = Date().timeIntervalSince(started)
                let shouldCancel = !twoFingerMovedTooFar && elapsed <= 0.34
                twoFingerStart = nil
                twoFingerStartLocs.removeAll()
                if shouldCancel {
                    MainActor.assumeIsolated {
                        if let vm, vm.pickingPaths != nil {
                            vm.cancelPickingWheel()
                        }
                    }
                }
            }
        }
        super.touchesEnded(with: event)
    }
}

public final class DropHostView: NSView {
    public weak var vm: OrbViewModel?
    private var optionTimer: Timer?
    private var tracking: NSTrackingArea?

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    private func stageOriginX(in bounds: CGSize) -> CGFloat {
        guard let vm, vm.isSidePanelOpen, vm.panelPlacementSide == .leading else { return 10 }
        return max(10, bounds.width - 10 - RingGeometry.stageSize)
    }

    private func stagePoint(fromWindowLocation winPt: NSPoint) -> CGPoint {
        let local = convert(winPt, from: nil)
        // AppKit local is bottom-left; SwiftUI stage sits with 10pt top padding on left or right side
        let swiftY = bounds.height - local.y
        let originX = stageOriginX(in: bounds.size)
        return CGPoint(x: local.x - originX, y: swiftY - 10)
    }

    public override func mouseMoved(with event: NSEvent) {
        MainActor.assumeIsolated {
            guard let vm, !vm.isDragging, vm.pickingPaths != nil || vm.isWorkshopOpen else {
                super.mouseMoved(with: event)
                return
            }
            let pt = stagePoint(fromWindowLocation: event.locationInWindow)
            vm.updatePointer(pointInStage: pt, isDrag: false)
        }
    }

    public override func mouseExited(with event: NSEvent) {
        MainActor.assumeIsolated {
            guard let vm, !vm.isDragging else {
                super.mouseExited(with: event)
                return
            }
            vm.clearPointerHover()
        }
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard let vm else { return super.hitTest(point) }
        if vm.isRingOpen || vm.isSidePanelOpen || NSEvent.pressedMouseButtons != 0 {
            return super.hitTest(point)
        }
        let local = convert(point, from: superview)
        let dy = bounds.height - local.y
        let centerX = stageOriginX(in: bounds.size) + RingGeometry.stageSize / 2
        return hypot(local.x - centerX, dy - 160) <= 74 ? super.hitTest(point) : nil
    }

    private func stagePoint(from draggingInfo: NSDraggingInfo) -> CGPoint {
        stagePoint(fromWindowLocation: draggingInfo.draggingLocation)
    }

    private func filePaths(from draggingInfo: NSDraggingInfo) -> [String] {
        let pb = draggingInfo.draggingPasteboard
        let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.map(\.path)
    }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard vm?.sidePanel.isEditor != true else { return [] }
        let paths = filePaths(from: sender)
        guard !paths.isEmpty else { return [] }
        let pt = stagePoint(from: sender)
        MainActor.assumeIsolated {
            self.vm?.handleDragEntered(paths: paths, pointInStage: pt)
            self.startOptionMonitor()
        }
        return .copy
    }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard vm?.sidePanel.isEditor != true else { return [] }
        let pt = stagePoint(from: sender)
        MainActor.assumeIsolated {
            self.vm?.handleDragUpdated(pointInStage: pt)
        }
        return .copy
    }

    public override func draggingExited(_ sender: NSDraggingInfo?) {
        endDragTracking()
    }

    fileprivate func endDragTracking() {
        stopOptionMonitor()
        if vm?.isDragging == true { vm?.handleDragExited() }
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        stopOptionMonitor()
        let paths = filePaths(from: sender)
        guard !paths.isEmpty else { endDragTracking(); return false }
        let pt = stagePoint(from: sender)
        let handled = MainActor.assumeIsolated { () -> Bool in
            self.vm?.handleDragDrop(paths: paths, pointInStage: pt) ?? false
        }
        if handled {
            NotificationCenter.default.post(name: .sazzleDropAccepted, object: nil)
        }
        return handled
    }

    private func startOptionMonitor() {
        optionTimer?.invalidate()
        optionTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            let down = NSEvent.modifierFlags.contains(.option)
            Task { @MainActor in
                self?.vm?.updateOptionKey(down)
            }
        }
    }

    private func stopOptionMonitor() {
        optionTimer?.invalidate()
        optionTimer = nil
    }
}

@MainActor
public final class SazzleAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    public let vm = OrbViewModel()

    private var orbPanel: OrbPanel!
    private var glassBackingView: NSView?
    private var isLiquidGlass = false
    private var dropHost: DropHostView!
    private var statusItem: NSStatusItem!
    private var menuPanel: OrbPanel?
    private var menuAnimator: MenuPopoverAnimator?
    private var isMenuTargetOpen = false
    private var menuCloseToken = UUID()
    private var prePromptOrbFrame: NSRect?
    private var menuOutsideMonitor: Any?
    private var menuLocalMonitor: Any?
    private var trayMenu: NSMenu?
    private var toastPanel: NSPanel?
    private var toastTimer: Timer?
    private var settingsWindow: NSWindow?
    private var hotKeyRef: EventHotKeyRef?
    private var keyMonitor: Any?
    private var localFlagsMonitor: Any?
    private var globalFlagsMonitor: Any?
    private var dragMonitor: Any?
    private var workspaceObserver: NSObjectProtocol?
    private var isReadingSelection = false
    private var selectionWorkItem: DispatchWorkItem?
    private var cancellables = Set<AnyCancellable>()
    private var autoHideWorkItem: DispatchWorkItem?
    private var presentationID = 0
    private var isDismissing = false
    private var isOrbPresented: Bool { orbPanel.isVisible && !isDismissing }
    private var dragReleaseTask: Task<Void, Never>?
    private var summonedByDrag = false {
        didSet {
            if !summonedByDrag {
                dragReleaseTask?.cancel()
                dragReleaseTask = nil
            }
        }
    }
    private var dragTrackChangeCount: Int = -1
    private var dragTrackOrigin: NSPoint?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        AppPaths.ensureDirectories()
        setupOrbWindow()
        setupMenuBar()
        setupGlobalHotkey()
        setupKeyboardMonitor()
        setupGlobalDragMonitor()
        setupEventDrivenSelectionWatcher()
        observeOrbState()
        applyWindowBehavior()

        vm.onToast = { [weak self] payload in
            self?.showToast(payload)
        }
        vm.onPanelLayoutUpdate = { [weak self] panel, preset in
            self?.resizeOrbWindow(for: panel, preset: preset)
        }
        vm.onOpenSettings = { [weak self] in
            self?.openSettingsWindow()
        }
        vm.onRefreshMenu = { [weak self] in
            self?.applyWindowBehavior()
            self?.rebuildTrayMenu()
        }
        vm.onHideOrb = { [weak self] in
            self?.hideOrb()
        }
        vm.onWheelCancelled = { [weak self] in
            guard let self else { return }
            if !self.vm.settingsStore.stored.keepOrbVisible {
                self.hideOrb()
            }
        }
        vm.orbMiniaturize = { [weak self] in
            self?.orbPanel.miniaturize(nil)
        }
        vm.orbToggleFullscreen = { [weak self] in
            self?.toggleEditorFullscreen()
        }
        vm.onConversionFinished = { [weak self] _ in
            guard let self else { return }
            if !self.vm.settingsStore.stored.keepOrbVisible {
                self.scheduleAutoHide(delay: 1.5)
            }
        }

        if vm.settingsStore.stored.keepOrbVisible {
            showOrb(activate: true)
        } else {
            orbPanel.orderOut(nil)
            showReadyHint()
        }

        vm.updateChecker.startPeriodicChecks(
            isAutoCheckEnabled: { [weak self] in
                self?.vm.settingsStore.stored.autoCheckUpdates ?? true
            },
            isAutoInstallEnabled: { [weak self] in
                self?.vm.settingsStore.stored.autoInstallUpdates ?? false
            },
            canAutoInstallNow: { [weak self] in
                guard let self else { return false }
                return self.vm.status?.tone != .busy && !self.vm.isSidePanelOpen
            },
            onNewReleaseFound: { [weak self] release in
                self?.presentUpdatePrompt(release)
            }
        )
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showOrb(nearCursor: !isOrbPresented, activate: true)
        return true
    }

    private func setupOrbWindow() {
        let initialSize = NSSize(width: 320, height: 320)
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = NSPoint(
            x: screenFrame.midX - initialSize.width / 2,
            y: screenFrame.midY - initialSize.height / 2
        )

        orbPanel = OrbPanel(
            contentRect: NSRect(origin: origin, size: initialSize),
            styleMask: [.borderless, .nonactivatingPanel, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        orbPanel.isOpaque = false
        orbPanel.backgroundColor = .clear
        orbPanel.hasShadow = false
        orbPanel.hidesOnDeactivate = false
        orbPanel.sharingType = .readOnly
        orbPanel.isMovableByWindowBackground = true
        orbPanel.collectionBehavior = [.managed, .fullScreenAuxiliary]

        let root = DropHostView(frame: NSRect(origin: .zero, size: initialSize))
        root.autoresizingMask = [.width, .height]
        root.vm = vm
        dropHost = root

        // Real Liquid Glass (Clear style on macOS 26+) / HUD Vibrancy behind orb
        let backing = createGlassView(frame: NSRect(x: 100, y: 100, width: 120, height: 120), cornerRadius: 60)
        glassBackingView = backing
        root.addSubview(backing)

        let hosting = FirstMouseHostingView(rootView: MainStageRootView(vm: vm))
        hosting.vm = vm
        hosting.onIdleOrbMoved = { [weak self] in
            self?.summonedByDrag = false
            self?.autoHideWorkItem?.cancel()
        }
        hosting.frame = root.bounds
        hosting.autoresizingMask = [.width, .height]
        root.addSubview(hosting)

        orbPanel.contentView = root
        orbPanel.isMovableByWindowBackground = false
        updateGlassFrame(animated: false)
    }

    private func createGlassView(frame: NSRect, cornerRadius: CGFloat) -> NSView {
        if let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let v = glassClass.init(frame: frame)
            isLiquidGlass = true
            setGlassStyle(v, clear: true)
            setGlassCornerRadius(v, radius: cornerRadius)
            v.wantsLayer = true
            return v
        }
        isLiquidGlass = false
        let ve = NSVisualEffectView(frame: frame)
        ve.material = .hudWindow
        ve.blendingMode = .behindWindow
        ve.state = .active
        ve.wantsLayer = true
        ve.layer?.cornerRadius = cornerRadius
        ve.layer?.masksToBounds = true
        return ve
    }

    private func setGlassStyle(_ view: NSView, clear: Bool) {
        let sel = NSSelectorFromString("setStyle:")
        guard let cls = object_getClass(view), let m = class_getInstanceMethod(cls, sel) else { return }
        typealias SetStyleFn = @convention(c) (AnyObject, Selector, Int) -> Void
        let fn = unsafeBitCast(method_getImplementation(m), to: SetStyleFn.self)
        fn(view, sel, clear ? 1 : 0)
    }

    private func setGlassCornerRadius(_ view: NSView, radius: CGFloat) {
        if isLiquidGlass {
            let sel = NSSelectorFromString("setCornerRadius:")
            if let cls = object_getClass(view), let m = class_getInstanceMethod(cls, sel) {
                typealias SetRadiusFn = @convention(c) (AnyObject, Selector, CGFloat) -> Void
                let fn = unsafeBitCast(method_getImplementation(m), to: SetRadiusFn.self)
                fn(view, sel, radius)
                return
            }
        }
        view.layer?.cornerRadius = radius
    }

    private func observeOrbState() {
        vm.$isDragging
            .combineLatest(vm.$pickingPaths, vm.$sidePanel)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _ in
                guard let self else { return }
                self.orbPanel.isMovableByWindowBackground = false
                if self.isOrbPresented { self.updateGlassFrame(animated: true) }
                if self.vm.isRingOpen || self.vm.isSidePanelOpen {
                    self.autoHideWorkItem?.cancel()
                }
            }
            .store(in: &cancellables)

        vm.moduleManager.$activePrompt
            .map { $0 != nil }
            .combineLatest(
                vm.$passwordPrompt.map { $0 != nil },
                vm.$watermarkPrompt.map { $0 != nil }
            )
            .removeDuplicates { $0 == $1 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] hasModule, hasPassword, hasWatermark in
                self?.syncOrbPromptWindowSize(hasModule: hasModule, hasPassword: hasPassword, hasWatermark: hasWatermark)
            }
            .store(in: &cancellables)

        vm.$status
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                self?.updateMenuBarProgressIndicator(status: status)
            }
            .store(in: &cancellables)
    }

    private var progressPanel: NSPanel?

    private func updateMenuBarProgressIndicator(status: CoreStatus?) {
        if let status, status.tone == .busy, let screen = orbPanel.screen ?? NSScreen.main,
           let left = screen.auxiliaryTopLeftArea, left.width > 120 {
            let target = NSRect(x: left.maxX - 106, y: left.midY - 10, width: 82, height: 20)
            if progressPanel == nil {
                let start = NSRect(x: orbPanel.frame.midX - 41, y: orbPanel.frame.midY, width: 82, height: 20)
                let panel = NSPanel(contentRect: start, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
                panel.isOpaque = false
                panel.backgroundColor = .clear
                panel.ignoresMouseEvents = true
                panel.hidesOnDeactivate = false
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
                panel.level = .statusBar
                panel.orderFrontRegardless()
                progressPanel = panel
                NSAnimationContext.runAnimationGroup { animation in
                    animation.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.38
                    animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    panel.animator().setFrame(target, display: true)
                }
            }
            let value = min(1, max(0, status.progress ?? 0))
            progressPanel?.contentView = NSHostingView(rootView:
                HStack(spacing: 5) {
                    ProgressView(value: value).frame(width: 38).tint(.mint)
                    Text("\(Int(value * 100))%").font(.system(size: 10, weight: .semibold).monospacedDigit())
                }.foregroundStyle(.white).frame(width: 82, height: 20).background(.black, in: Capsule()))
            return
        }
        progressPanel?.orderOut(nil)
        progressPanel = nil
        guard let btn = statusItem?.button else { return }
        if let status, status.tone == .busy {
            let pct = Int(((status.progress ?? 0) * 100).rounded())
            statusItem.length = NSStatusItem.variableLength
            btn.imagePosition = .imageLeading
            btn.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
            btn.title = " \(pct)%"
        } else if !btn.title.isEmpty {
            btn.title = ""
            btn.imagePosition = .imageOnly
            statusItem.length = NSStatusItem.squareLength
        }
    }

    private func syncOrbPromptWindowSize(hasModule: Bool, hasPassword: Bool, hasWatermark: Bool) {
        guard !vm.isSidePanelOpen else { return }
        let hasAny = hasModule || hasPassword || hasWatermark
        let vf = activeVisibleFrame()
        if hasAny {
            autoHideWorkItem?.cancel()
            if prePromptOrbFrame == nil {
                prePromptOrbFrame = orbPanel.frame
            }
            let base = prePromptOrbFrame ?? orbPanel.frame
            let promptSize = hasModule ? NSSize(width: 452, height: 320) : NSSize(width: 344, height: 320)
            let target = ScreenLayout.clampedPromptOrbFrame(currentFrame: base, promptSize: promptSize, visibleFrame: vf, edgePadding: 16)
            orbPanel.setFrame(target, display: true, animate: false)
            updateGlassFrame(animated: false)
            if hasPassword || hasWatermark {
                orbPanel.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        } else if let restore = prePromptOrbFrame {
            prePromptOrbFrame = nil
            let clamped = ScreenLayout.clampOrigin(restore.origin, size: restore.size, visibleFrame: vf, edgePadding: 16)
            orbPanel.setFrame(NSRect(origin: clamped, size: restore.size), display: true, animate: false)
            updateGlassFrame(animated: false)
        }
    }

    private func updateGlassFrame(animated: Bool) {
        guard let glass = glassBackingView, let content = orbPanel.contentView else { return }
        if vm.isSidePanelOpen {
            glass.isHidden = true
            return
        }
        glass.isHidden = false
        let openDiameter = (RingGeometry.ringOuter + RingGeometry.hoverPop) * 2
        let diameter: CGFloat = vm.isRingOpen ? openDiameter : RingGeometry.coreSize
        let cx: CGFloat = content.bounds.midX
        let cy: CGFloat = content.bounds.midY
        let targetFrame = NSRect(x: cx - diameter / 2, y: cy - diameter / 2, width: diameter, height: diameter)
        let targetRadius = diameter / 2

        if animated && isOrbPresented && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = vm.isRingOpen ? 0.24 : 0.20
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                ctx.allowsImplicitAnimation = true
                glass.animator().frame = targetFrame
                self.setGlassCornerRadius(glass, radius: targetRadius)
            }
        } else {
            glass.frame = targetFrame
            setGlassCornerRadius(glass, radius: targetRadius)
        }
    }

    private func activeVisibleFrame(around frame: NSRect? = nil) -> NSRect {
        let targetFrame = frame ?? orbPanel.frame
        let center = NSPoint(x: targetFrame.midX, y: targetFrame.midY)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(center) })
            ?? NSScreen.screens.first(where: { $0.frame.intersects(targetFrame) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        return screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    private var preEditorOrbFrame: NSRect?
    private var preFullscreenEditorFrame: NSRect?

    private func toggleEditorFullscreen() {
        guard vm.sidePanel.isEditor else { return }
        let vf = activeVisibleFrame()
        if let saved = preFullscreenEditorFrame {
            preFullscreenEditorFrame = nil
            vm.isEditorFullscreen = false
            let clamped = ScreenLayout.clampOrigin(saved.origin, size: saved.size, visibleFrame: vf, edgePadding: 0)
            orbPanel.setFrame(NSRect(origin: clamped, size: saved.size), display: true, animate: true)
        } else {
            preFullscreenEditorFrame = orbPanel.frame
            vm.isEditorFullscreen = true
            orbPanel.setFrame(vf, display: true, animate: true)
        }
        orbPanel.makeKey()
    }

    private func resizeOrbWindow(for panel: ActiveSidePanel, preset: String) {
        if !panel.isEditor {
            preFullscreenEditorFrame = nil
            vm.isEditorFullscreen = false
            orbPanel.styleMask.remove(.resizable)
            orbPanel.minSize = .zero
        }
        if !panel.isEditor, let saved = preEditorOrbFrame {
            preEditorOrbFrame = nil
            let origin = ScreenLayout.clampOrigin(saved.origin, size: saved.size, visibleFrame: activeVisibleFrame(around: saved))
            orbPanel.setFrame(NSRect(origin: origin, size: saved.size), display: false)
            if panel == .none {
                updateGlassFrame(animated: false)
                return
            }
        }
        let vf = activeVisibleFrame()
        let nextFrame: NSRect
        switch panel {
        case .none:
            nextFrame = ScreenLayout.orbReturnFrame(
                panelFrame: orbPanel.frame,
                side: vm.panelPlacementSide,
                orbSize: NSSize(width: 320, height: 320),
                visibleFrame: vf,
                edgePadding: 16
            )
            vm.panelPlacementSide = .trailing
        case .editor, .pdfEditor:
            guard preEditorOrbFrame == nil else {
                orbPanel.makeKey()
                return
            }
            preEditorOrbFrame = orbPanel.frame
            orbPanel.styleMask.insert(.resizable)
            orbPanel.minSize = NSSize(width: 900, height: 600)
            nextFrame = ScreenLayout.editorFrame(in: vf)
            orbPanel.makeKey()
        case .workshop, .pages, .summary:
            let desiredSize: NSSize
            switch preset {
            case "S": desiredSize = NSSize(width: 820, height: 540)
            case "L": desiredSize = NSSize(width: 1120, height: 720)
            default:  desiredSize = NSSize(width: 960, height: 630)
            }
            let result = ScreenLayout.sidePanelFrameAndSide(
                orbFrame: orbPanel.frame,
                desiredSize: desiredSize,
                visibleFrame: vf,
                edgePadding: 16
            )
            vm.panelPlacementSide = result.side
            nextFrame = result.frame
        }
        orbPanel.setFrame(nextFrame, display: true, animate: false)
        updateGlassFrame(animated: false)
    }

    private func applyWindowBehavior() {
        let onTop = vm.settingsStore.stored.keepOnTop
        orbPanel.level = onTop ? .floating : .normal
        let policy: NSApplication.ActivationPolicy = vm.settingsStore.stored.showInDock ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
        }
        if vm.settingsStore.stored.keepOrbVisible && !isOrbPresented {
            showOrb(activate: false)
        }
    }

    // MARK: - Menu Bar

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = statusItem.button {
            if let imgPath = Bundle.main.path(forResource: "tray-template", ofType: "png"),
               let img = NSImage(contentsOfFile: imgPath) {
                img.isTemplate = true
                img.size = NSSize(width: 18, height: 18)
                btn.image = img
            } else {
                btn.image = NSImage(systemSymbolName: "circle.circle", accessibilityDescription: "Sazzle")
            }
            btn.target = self
            btn.action = #selector(handleStatusBarClick(_:))
            btn.sendAction(on: [.leftMouseDown, .rightMouseDown])
            let wakeView = StatusBarDropView(frame: btn.bounds)
            wakeView.autoresizingMask = [.width, .height]
            wakeView.onDragWake = { [weak self] screenPt in
                self?.summonOrbNextTo(screenPoint: screenPt)
            }
            btn.addSubview(wakeView)
        }
        rebuildTrayMenu()
    }

    @objc private func handleStatusBarClick(_ sender: Any?) {
        if NSApp.currentEvent?.type == .rightMouseDown, let btn = statusItem.button, let menu = trayMenu {
            closeMenuPanel(animated: false)
            rebuildTrayMenu()
            statusItem.menu = menu
            btn.performClick(nil)
            statusItem.menu = nil
            return
        }
        toggleMenuPopover()
    }

    private func removeMenuMonitors() {
        if let mon = menuOutsideMonitor {
            NSEvent.removeMonitor(mon)
            menuOutsideMonitor = nil
        }
        if let localMon = menuLocalMonitor {
            NSEvent.removeMonitor(localMon)
            menuLocalMonitor = nil
        }
    }

    private func installMenuMonitors(for panel: OrbPanel) {
        removeMenuMonitors()
        menuOutsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isMenuTargetOpen else { return }
                if let btn = self.statusItem.button, let btnWin = btn.window {
                    let btnScreenRect = btnWin.convertToScreen(btn.convert(btn.bounds, to: nil))
                    if btnScreenRect.contains(NSEvent.mouseLocation) {
                        return
                    }
                }
                self.closeMenuPanel(animated: true)
            }
        }
        menuLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            if let self, self.isMenuTargetOpen, let currentPanel = self.menuPanel,
               event.window != currentPanel,
               event.window != self.statusItem.button?.window {
                Task { @MainActor in self.closeMenuPanel(animated: true) }
            }
            return event
        }
    }

    private func closeMenuPanel(animated: Bool = true) {
        removeMenuMonitors()
        isMenuTargetOpen = false
        let token = UUID()
        menuCloseToken = token
        DispatchQueue.main.async { [weak self] in
            self?.statusItem.button?.highlight(false)
        }

        guard let panel = menuPanel else { return }
        if !animated {
            menuAnimator?.isPresented = false
            panel.orderOut(nil)
            menuPanel = nil
            menuAnimator = nil
            return
        }

        menuAnimator?.isPresented = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.17) { [weak self] in
            guard let self, self.menuCloseToken == token, !self.isMenuTargetOpen else { return }
            self.menuPanel?.orderOut(nil)
            self.menuPanel = nil
            self.menuAnimator = nil
        }
    }

    private func toggleMenuPopover() {
        if isMenuTargetOpen {
            closeMenuPanel(animated: true)
            return
        }

        // If user re-tapped mid-collapse animation, unfurl right back out seamlessly
        if let existingPanel = menuPanel, let existingAnimator = menuAnimator {
            menuCloseToken = UUID()
            isMenuTargetOpen = true
            existingPanel.orderFrontRegardless()
            installMenuMonitors(for: existingPanel)
            DispatchQueue.main.async { [weak self] in
                self?.statusItem.button?.highlight(true)
                existingAnimator.isPresented = true
            }
            return
        }

        guard let btn = statusItem.button, let btnWin = btn.window else { return }
        let btnRectInWin = btn.convert(btn.bounds, to: nil)
        let anchorRect = btnWin.convertToScreen(btnRectInWin)
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchorRect) }) ?? NSScreen.main
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let animator = MenuPopoverAnimator()
        let content = SazzleMenuPopoverView(
            vm: vm,
            isOrbVisible: isOrbPresented,
            onToggleOrb: { [weak self] in
                self?.closeMenuPanel(animated: true)
                self?.toggleOrb()
            },
            onShowOrb: { [weak self] in
                self?.showOrb(nearCursor: true, activate: false)
            },
            onPickFiles: { [weak self] in
                self?.openFilePicker()
            },
            onGrabSelection: { [weak self] in
                self?.grabFinderSelectionAndShowOrb()
            },
            onOpenWorkshop: { [weak self] in self?.openWorkshop() },
            onOpenSettings: { [weak self] in self?.openSettingsWindow() },
            onPastePick: { [weak self] in
                self?.showOrb(nearCursor: true, activate: true)
                self?.handlePaste()
            },
            onDropFiles: { [weak self] paths in
                self?.showOrb(nearCursor: true, activate: false)
                self?.vm.startPicking(paths: paths, toDownloads: false, fromPaste: true)
            },
            onUndoLast: { [weak self] in self?.undoLast() },
            onClosePopover: { [weak self] in self?.closeMenuPanel(animated: true) },
            onQuit: { [weak self] in self?.quitApp() }
        )

        let cardMeasure = NSHostingView(rootView: content).fittingSize
        let cardFrame = ScreenLayout.clampedPopoverFrame(anchorRect: anchorRect, size: cardMeasure, visibleFrame: vf, edgePadding: 12)
        let anchorUnitX = min(max((anchorRect.midX - cardFrame.minX) / max(cardFrame.width, 1), 0.08), 0.92)

        // Include transparent shadow + spring headroom padding (horizontal: 18, top: 5, bottom: 22)
        let windowFrame = NSRect(
            x: cardFrame.minX - 18,
            y: cardFrame.minY - 22,
            width: cardFrame.width + 36,
            height: cardFrame.height + 27
        )

        let shell = MenuPopoverAnimatedShell(animator: animator, anchorUnitX: anchorUnitX, content: content)
        let host = NSHostingView(rootView: shell)

        let panel = OrbPanel(
            contentRect: windowFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.sharingType = .readOnly
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = host

        menuCloseToken = UUID()
        menuAnimator = animator
        menuPanel = panel
        isMenuTargetOpen = true
        panel.orderFrontRegardless()
        installMenuMonitors(for: panel)

        DispatchQueue.main.async { [weak self] in
            self?.statusItem.button?.highlight(true)
            animator.isPresented = true
        }
    }

    private func openFilePicker() {
        let openPanel = NSOpenPanel()
        openPanel.canChooseFiles = true
        openPanel.canChooseDirectories = true
        openPanel.allowsMultipleSelection = true
        openPanel.prompt = "Load into Sazzle"
        openPanel.level = .floating
        NSApp.activate(ignoringOtherApps: true)
        if openPanel.runModal() == .OK {
            let paths = openPanel.urls.map(\.path)
            if !paths.isEmpty {
                showOrb(nearCursor: true, activate: true)
                vm.startPicking(paths: paths, toDownloads: false, fromPaste: true)
            }
        }
    }

    private func grabFinderSelectionAndShowOrb() {
        let opening = !isOrbPresented
        if opening { showOrb(nearCursor: true, activate: false) }
        let id = presentationID
        Task { @MainActor in
            let selection = await FinderSelectionReader.readSelectionAsync()
            guard id == self.presentationID, self.isOrbPresented, !self.vm.isDragging,
                  !self.vm.isSidePanelOpen, !opening || self.vm.pickingPaths == nil else { return }
            self.vm.beginHotkeySession(selection: selection)
            if !opening { self.showOrb(nearCursor: true, activate: false) }
        }
    }

    private func rebuildTrayMenu() {
        let menu = NSMenu()
        menu.delegate = self

        if let st = vm.status, st.tone == .busy {
            let pct = Int(((st.progress ?? 0) * 100).rounded())
            menu.addItem(NSMenuItem(title: "Cancel Active Task (\(pct)%)", action: #selector(cancelActiveTask), keyEquivalent: ""))
            menu.addItem(.separator())
        }

        let toggleTitle = isOrbPresented ? "Hide Sazzle Orb" : "Show Sazzle Orb"
        let toggle = NSMenuItem(title: toggleTitle, action: #selector(toggleOrb), keyEquivalent: "k")
        toggle.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(toggle)

        let keepVisible = NSMenuItem(title: "Keep Orb on Screen", action: #selector(toggleKeepOrbVisible), keyEquivalent: "")
        keepVisible.state = vm.settingsStore.stored.keepOrbVisible ? .on : .off
        menu.addItem(keepVisible)

        let dragWake = NSMenuItem(title: "Summon When Dragging Files", action: #selector(toggleSummonOnDrag), keyEquivalent: "")
        dragWake.state = vm.settingsStore.stored.summonOnDrag ? .on : .off
        menu.addItem(dragWake)

        let onTop = NSMenuItem(title: "Keep on Top", action: #selector(toggleKeepOnTop), keyEquivalent: "")
        onTop.state = vm.settingsStore.stored.keepOnTop ? .on : .off
        menu.addItem(onTop)

        let dock = NSMenuItem(title: "Show in Dock", action: #selector(toggleShowInDock), keyEquivalent: "")
        dock.state = vm.settingsStore.stored.showInDock ? .on : .off
        menu.addItem(dock)

        menu.addItem(.separator())

        let ws = NSMenuItem(title: "Ring Workshop…", action: #selector(openWorkshop), keyEquivalent: ",")
        menu.addItem(ws)

        let mod = NSMenuItem(title: "Settings & Modules…", action: #selector(openSettingsWindow), keyEquivalent: "")
        menu.addItem(mod)

        menu.addItem(.separator())

        // Recent conversions
        let recentMenu = NSMenu()
        let recent = Array(vm.historyStore.recent.prefix(10))
        if recent.isEmpty {
            let empty = NSMenuItem(title: "No conversions yet", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            recentMenu.addItem(empty)
        } else {
            for path in recent {
                let item = NSMenuItem(title: URL(fileURLWithPath: path).lastPathComponent, action: #selector(revealRecent(_:)), keyEquivalent: "")
                item.representedObject = path
                recentMenu.addItem(item)
            }
            recentMenu.addItem(.separator())
            recentMenu.addItem(NSMenuItem(title: "Clear History", action: #selector(clearHistory), keyEquivalent: ""))
        }
        let recentParent = NSMenuItem(title: "Recent Conversions", action: nil, keyEquivalent: "")
        recentParent.submenu = recentMenu
        menu.addItem(recentParent)

        let undoCount = vm.historyStore.lastBatch.count
        let undoTitle = undoCount == 0 ? "Undo Last Conversion" : "Undo Last Conversion (\(undoCount))"
        let undoItem = NSMenuItem(title: undoTitle, action: undoCount > 0 ? #selector(undoLast) : nil, keyEquivalent: "")
        menu.addItem(undoItem)

        menu.addItem(.separator())

        // Resize & Quality
        let resizeMenu = NSMenu()
        for opt in AppDefaults.resizeOptions {
            let item = NSMenuItem(title: opt.menuTitle, action: #selector(selectResize(_:)), keyEquivalent: "")
            item.representedObject = opt.id
            item.state = vm.settingsStore.stored.resizeId == opt.id ? .on : .off
            resizeMenu.addItem(item)
        }
        let resizeParent = NSMenuItem(title: "Resize", action: nil, keyEquivalent: "")
        resizeParent.submenu = resizeMenu
        menu.addItem(resizeParent)

        let qualMenu = NSMenu()
        for opt in AppDefaults.qualityOptions {
            let item = NSMenuItem(title: opt.menuTitle, action: #selector(selectQuality(_:)), keyEquivalent: "")
            item.representedObject = opt.id
            item.state = vm.settingsStore.stored.qualityId == opt.id ? .on : .off
            qualMenu.addItem(item)
        }
        let qualParent = NSMenuItem(title: "Quality", action: nil, keyEquivalent: "")
        qualParent.submenu = qualMenu
        menu.addItem(qualParent)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Relaunch Sazzle", action: #selector(relaunchApp), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Sazzle", action: #selector(quitApp), keyEquivalent: "q"))

        trayMenu = menu
    }

    public func menuWillOpen(_ menu: NSMenu) {
        rebuildTrayMenu()
    }

    @objc private func toggleOrb() {
        if orbPanel.isMiniaturized { orbPanel.deminiaturize(nil); return }
        if isOrbPresented {
            hideOrb()
        } else {
            grabFinderSelectionAndShowOrb()
        }
    }

    private func showOrb(nearCursor: Bool = false, activate: Bool) {
        summonedByDrag = false
        if nearCursor && !vm.sidePanel.isEditor {
            positionOrbNear(point: NSEvent.mouseLocation, offsetAside: false)
        }
        presentOrb(activate: activate)
        // Nonactivating panels can receive Escape without activating Sazzle over Finder.
        if !activate { orbPanel.makeKey() }
    }

    private func summonOrbNextTo(screenPoint: NSPoint) {
        autoHideWorkItem?.cancel()
        guard !isOrbPresented else { return }
        summonedByDrag = true
        positionOrbNear(point: screenPoint, offsetAside: true)
        presentOrb(activate: false)
        // Finder can consume mouse-up during a cancelled drag. Watch only this wake.
        dragReleaseTask = Task { [weak self] in
            repeat {
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            } while NSEvent.pressedMouseButtons & 1 != 0
            self?.finishDragWake()
        }
    }

    private func finishDragWake() {
        guard summonedByDrag else { return }
        summonedByDrag = false
        dragTrackOrigin = nil
        if !vm.settingsStore.stored.keepOrbVisible {
            scheduleAutoHide(delay: 0.45)
        }
    }

    private func presentOrb(activate: Bool) {
        autoHideWorkItem?.cancel()
        presentationID += 1
        let entering = !isOrbPresented
        isDismissing = false
        orbPanel.ignoresMouseEvents = false
        let fade = entering && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !orbPanel.isVisible { orbPanel.alphaValue = fade ? 0 : 1 }
        updateGlassFrame(animated: false)
        if activate {
            orbPanel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            orbPanel.orderFrontRegardless()
        }
        if fade {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                orbPanel.animator().alphaValue = 1
            }
        } else {
            orbPanel.alphaValue = 1
        }
        rebuildTrayMenu()
    }

    private func hideOrb() {
        guard isOrbPresented else { return }
        if case .pdfEditor = vm.sidePanel {
            NotificationCenter.default.post(name: .requestPDFClose, object: vm)
            return
        }
        autoHideWorkItem?.cancel()
        selectionWorkItem?.cancel()
        summonedByDrag = false
        presentationID += 1
        let id = presentationID
        isDismissing = true
        orbPanel.ignoresMouseEvents = true
        dropHost?.endDragTracking()
        let fade = !vm.isSidePanelOpen && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if vm.pickingPaths != nil { vm.closePicking() }
        if vm.isSidePanelOpen { vm.closeSidePanel() }
        rebuildTrayMenu()
        guard fade else {
            orbPanel.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            orbPanel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.presentationID == id else { return }
                self.orbPanel.orderOut(nil)
            }
        }
    }

    private func positionOrbNear(point: NSPoint, offsetAside: Bool) {
        let size = orbPanel.frame.size
        let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = ScreenLayout.clampedOrbOrigin(
            around: point,
            orbSize: size,
            offsetAside: offsetAside,
            visibleFrame: vf,
            edgePadding: 16
        )
        orbPanel.setFrameOrigin(origin)
    }

    private func scheduleAutoHide(delay: TimeInterval) {
        autoHideWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard !self.vm.settingsStore.stored.keepOrbVisible,
                  !self.vm.isRingOpen,
                  !self.vm.isSidePanelOpen,
                  self.vm.status?.tone != .busy,
                  self.vm.moduleManager.activePrompt == nil,
                  self.vm.passwordPrompt == nil,
                  self.vm.watermarkPrompt == nil,
                  self.isOrbPresented else { return }
            self.hideOrb()
        }
        autoHideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    @objc private func toggleKeepOrbVisible() {
        let next = !vm.settingsStore.stored.keepOrbVisible
        vm.settingsStore.setKeepOrbVisible(next)
        if next {
            showOrb(activate: false)
        }
        rebuildTrayMenu()
    }

    @objc private func toggleSummonOnDrag() {
        vm.settingsStore.setSummonOnDrag(!vm.settingsStore.stored.summonOnDrag)
        rebuildTrayMenu()
    }

    @objc private func toggleKeepOnTop() {
        vm.settingsStore.setKeepOnTop(!vm.settingsStore.stored.keepOnTop)
        applyWindowBehavior()
        rebuildTrayMenu()
    }

    @objc private func toggleShowInDock() {
        vm.settingsStore.setShowInDock(!vm.settingsStore.stored.showInDock)
        applyWindowBehavior()
        rebuildTrayMenu()
    }

    @objc private func openWorkshop() {
        if case .pdfEditor = vm.sidePanel { hideOrb(); return }
        showOrb(nearCursor: !isOrbPresented, activate: true)
        vm.toggleWorkshop(true)
    }

    @objc private func openSettingsWindow() {
        if settingsWindow == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 790, height: 560),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            win.title = "Sazzle Settings"
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
            win.appearance = NSAppearance(named: .darkAqua)
            win.backgroundColor = NSColor(red: 0.082, green: 0.072, blue: 0.088, alpha: 1.0)
            win.minSize = NSSize(width: 680, height: 480)
            win.center()
            win.isReleasedWhenClosed = false
            win.contentView = NSHostingView(rootView: SettingsAndModulesView(vm: vm) { [weak self] in
                self?.openWorkshop()
            })
            settingsWindow = win
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func revealRecent(_ sender: NSMenuItem) {
        if let path = sender.representedObject as? String {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
    }

    @objc private func clearHistory() {
        vm.historyStore.clear()
        rebuildTrayMenu()
    }

    @objc private func cancelActiveTask() {
        vm.cancelActiveConversion()
        rebuildTrayMenu()
    }

    @objc private func undoLast() {
        let (count, err) = vm.historyStore.undoLastBatch()
        if let err {
            vm.setStatus(CoreStatus(title: "Undo failed", hint: err, tone: .error), clearAfter: 4)
        } else if count > 0 {
            vm.setStatus(CoreStatus(title: "Undone", hint: "Moved \(count) file\(count == 1 ? "" : "s") to Trash", tone: .ok), clearAfter: 4)
        }
        rebuildTrayMenu()
    }

    @objc private func selectResize(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String {
            vm.settingsStore.setResize(id)
            rebuildTrayMenu()
        }
    }

    @objc private func selectQuality(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String {
            vm.settingsStore.setQuality(id)
            rebuildTrayMenu()
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    @objc private func checkForUpdates() {
        vm.updateChecker.checkNow(manual: true) { [weak self] release in
            self?.presentUpdatePrompt(release)
        }
        openSettingsWindow()
    }

    @objc private func relaunchApp() {
        UpdateChecker.relaunchCurrentApp()
    }

    private func presentUpdatePrompt(_ release: SazzleReleaseInfo) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Sazzle v\(release.version) is available"
        let snippet = release.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        alert.informativeText = snippet.isEmpty
            ? "You're running v\(vm.updateChecker.currentVersion). Download, verify, and relaunch automatically?"
            : "Current: v\(vm.updateChecker.currentVersion)\n\n" + String(snippet.prefix(260))
        if release.downloadURL != nil {
            alert.addButton(withTitle: "Update & Relaunch")
            alert.addButton(withTitle: "View Release")
            alert.addButton(withTitle: "Later")
            let res = alert.runModal()
            if res == .alertFirstButtonReturn {
                vm.updateChecker.installAvailableUpdate()
            } else if res == .alertSecondButtonReturn {
                vm.updateChecker.openReleaseDownload()
            }
        } else {
            alert.addButton(withTitle: "Download on GitHub")
            alert.addButton(withTitle: "Later")
            if alert.runModal() == .alertFirstButtonReturn {
                vm.updateChecker.openReleaseDownload()
            }
        }
    }

    // MARK: - Global Drag Wake & Keyboard Shortcuts

    private func setupGlobalDragMonitor() {
        NotificationCenter.default.addObserver(forName: .sazzleDropAccepted, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.summonedByDrag = false
                self.autoHideWorkItem?.cancel()
                if self.isOrbPresented && self.vm.pickingPaths != nil { self.orbPanel.makeKey() }
            }
        }
        dragMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            Task { @MainActor in
                guard let self else { return }
                if event.type == .leftMouseUp {
                    self.dragTrackOrigin = nil
                    if self.summonedByDrag {
                        self.finishDragWake()
                    } else if self.isOrbPresented && !self.vm.isDragging && !self.vm.isSidePanelOpen {
                        self.scheduleFinderSelectionRefresh(delay: 0.09)
                    }
                    return
                }
                guard self.vm.settingsStore.stored.summonOnDrag else { return }
                if self.isOrbPresented {
                    // Move only across displays, never chase the pointer on the same display.
                    if self.summonedByDrag && !self.vm.isDragging,
                       let screen = self.orbPanel.screen, !screen.frame.contains(NSEvent.mouseLocation) {
                        self.positionOrbNear(point: NSEvent.mouseLocation, offsetAside: true)
                    }
                    return
                }
                if self.vm.settingsStore.stored.requireControlDrag && !self.vm.settingsStore.stored.dragShortcut.matches(event.modifierFlags) {
                    self.dragTrackOrigin = nil
                    return
                }
                let pb = NSPasteboard(name: .drag)
                let types = pb.types ?? []
                let looksLikeFiles = types.contains(where: {
                    $0 == .fileURL || $0.rawValue == "NSFilenamesPboardType" || $0.rawValue == "public.file-url" || $0.rawValue == "com.apple.finder.node"
                })
                guard looksLikeFiles else { return }
                let nowLoc = NSEvent.mouseLocation
                if pb.changeCount != self.dragTrackChangeCount {
                    self.dragTrackChangeCount = pb.changeCount
                    self.dragTrackOrigin = nowLoc
                }
                guard let origin = self.dragTrackOrigin else {
                    self.dragTrackOrigin = nowLoc
                    return
                }
                if hypot(nowLoc.x - origin.x, nowLoc.y - origin.y) >= 18 {
                    self.summonOrbNextTo(screenPoint: nowLoc)
                }
            }
        }
    }

    private func setupEventDrivenSelectionWatcher() {
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.scheduleFinderSelectionRefresh(delay: 0.09)
            }
        }
    }

    private func scheduleFinderSelectionRefresh(delay: TimeInterval) {
        guard isOrbPresented,
              !vm.isDragging,
              !vm.isSidePanelOpen,
              NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" else { return }
        selectionWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self,
                      self.isOrbPresented,
                      !self.vm.isDragging,
                      !self.vm.isSidePanelOpen,
                      !self.isReadingSelection,
                      NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" else { return }
                let id = self.presentationID
                self.isReadingSelection = true
                let selected = await FinderSelectionReader.readSelectionAsync(timeout: 0.45)
                self.isReadingSelection = false
                guard self.presentationID == id, self.isOrbPresented, !self.vm.isDragging, !self.vm.isSidePanelOpen else { return }
                self.vm.applyLiveSelection(selected)
            }
        }
        selectionWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func setupKeyboardMonitor() {
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            if let self, self.vm.isRingOpen, !self.vm.isSidePanelOpen {
                let down = event.modifierFlags.contains(.option)
                Task { @MainActor in self.vm.updateOptionKey(down) }
            }
            return event
        }
        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            Task { @MainActor in
                guard let self, self.isOrbPresented, self.vm.isRingOpen, !self.vm.isSidePanelOpen else { return }
                self.vm.updateOptionKey(event.modifierFlags.contains(.option))
            }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

            if self.vm.sidePanel.isEditor, event.window === self.orbPanel {
                // Let PDFKit, Photo Editor fields, and editor shortcuts work naturally.
                return event
            }
            if flags == .command && chars == "," {
                self.vm.toggleWorkshop()
                return nil
            }
            if flags == .command && chars == "v" {
                self.handlePaste()
                return nil
            }
            if flags == .command && chars == "q" {
                NSApp.terminate(nil)
                return nil
            }
            if event.keyCode == 53 { // Esc
                if self.isMenuTargetOpen {
                    self.closeMenuPanel(animated: true)
                    return nil
                }
                if self.vm.pickingPaths != nil {
                    self.vm.cancelPickingWheel()
                    return nil
                }
                if self.vm.isSidePanelOpen {
                    self.vm.closeSidePanel()
                    return nil
                }
                if self.isOrbPresented {
                    self.hideOrb()
                    return nil
                }
            }
            return event
        }
    }

    private func handlePaste() {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            vm.startPicking(paths: urls.map(\.path), toDownloads: false)
            return
        }
        if let img = NSImage(pasteboard: pb),
           let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
            let tmp = AppPaths.cacheDir.appendingPathComponent("Clipboard \(df.string(from: Date())).png")
            try? FileManager.default.createDirectory(at: AppPaths.cacheDir, withIntermediateDirectories: true)
            if (try? png.write(to: tmp)) != nil {
                vm.startPicking(paths: [tmp.path], toDownloads: true)
            }
        }
    }

    // MARK: - Global Hotkey (⌘⇧K)

    private func setupGlobalHotkey() {
        let hotKeyID = EventHotKeyID(signature: 0x53415A5A, id: 1) // 'SAZZ'
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData -> OSStatus in
            guard let userData else { return noErr }
            let delegate = Unmanaged<SazzleAppDelegate>.fromOpaque(userData).takeUnretainedValue()
            Task { @MainActor in delegate.toggleOrb() }
            return noErr
        }, 1, &spec, selfPtr, nil)
        RegisterEventHotKey(UInt32(kVK_ANSI_K), UInt32(cmdKey | shiftKey), hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    // MARK: - Floating Toast & Startup Hint

    private func showReadyHint() {
        let payload = ToastPayload(
            tone: .info,
            title: "Sazzle is ready",
            headline: "Drag a file, press ⌘⇧K, or click Menu Bar",
            stat: nil,
            lines: [],
            moreCount: 0,
            gains: [],
            risks: [],
            footer: "Esc hides orb · Menu Bar → Quit to exit",
            outputs: []
        )
        presentToast(payload, duration: 4.5)
    }

    private func showToast(_ payload: ToastPayload) {
        presentToast(payload, duration: payload.tone == .error ? 9.0 : 7.0)
    }

    private func presentToast(_ payload: ToastPayload, duration: TimeInterval) {
        toastTimer?.invalidate()
        toastPanel?.orderOut(nil)

        let view = ToastBubbleView(
            payload: payload,
            onReveal: { path in
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            },
            onClose: { [weak self] in
                self?.toastPanel?.orderOut(nil)
            }
        )
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let vf = activeVisibleFrame()
        let origin = ScreenLayout.clampedToastOrigin(
            orbFrame: isOrbPresented ? orbPanel.frame : nil,
            toastSize: size,
            visibleFrame: vf,
            edgePadding: 16
        )

        let panel = NSPanel(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.sharingType = .readOnly
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = host
        panel.orderFront(nil)
        toastPanel = panel

        toastTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak panel] _ in
            Task { @MainActor in panel?.orderOut(nil) }
        }
    }
}
