import AppKit
import SwiftUI
import UniformTypeIdentifiers

public enum MenuCommandTab: String, CaseIterable {
    case studio = "Studio"
    case outputs = "Outputs"
    case engines = "Engines"

    var icon: String {
        switch self {
        case .studio: return "circle.hexagongrid.fill"
        case .outputs: return "tray.full.fill"
        case .engines: return "cpu.fill"
        }
    }
}

@MainActor
public final class MenuPopoverAnimator: ObservableObject {
    @Published public var isPresented: Bool = false

    public init() {}
}

/// Hosts `SazzleMenuPopoverView` with a smooth icon-anchored unfurl & collapse animation.
public struct MenuPopoverAnimatedShell: View {
    @ObservedObject public var animator: MenuPopoverAnimator
    public let anchorUnitX: CGFloat
    public let content: SazzleMenuPopoverView

    public init(animator: MenuPopoverAnimator, anchorUnitX: CGFloat, content: SazzleMenuPopoverView) {
        self.animator = animator
        self.anchorUnitX = anchorUnitX
        self.content = content
    }

    public var body: some View {
        content
            .shadow(color: Color.black.opacity(0.46), radius: 14, x: 0, y: 7)
            .scaleEffect(
                animator.isPresented ? 1.0 : 0.80,
                anchor: UnitPoint(x: anchorUnitX, y: 0.0)
            )
            .offset(y: animator.isPresented ? 0 : -14)
            .opacity(animator.isPresented ? 1.0 : 0.0)
            .animation(
                animator.isPresented
                    ? .spring(response: 0.24, dampingFraction: 0.84)
                    : .easeIn(duration: 0.16),
                value: animator.isPresented
            )
            .padding(.horizontal, 18)
            .padding(.top, 5)
            .padding(.bottom, 22)
    }
}

/// Original Sazzle Menu Bar Command Center built around file conversion, drop/pick staging, and on-demand engines.
public struct SazzleMenuPopoverView: View {
    @ObservedObject public var vm: OrbViewModel
    public let isOrbVisible: Bool
    public let onToggleOrb: () -> Void
    public let onShowOrb: () -> Void
    public let onPickFiles: () -> Void
    public let onGrabSelection: () -> Void
    public let onOpenWorkshop: () -> Void
    public let onOpenSettings: () -> Void
    public let onPastePick: () -> Void
    public let onDropFiles: ([String]) -> Void
    public let onUndoLast: () -> Void
    public let onClosePopover: () -> Void
    public let onQuit: () -> Void

    @State private var activeTab: MenuCommandTab = .studio
    @State private var isDropTargeted = false

    public init(
        vm: OrbViewModel,
        isOrbVisible: Bool,
        onToggleOrb: @escaping () -> Void,
        onShowOrb: @escaping () -> Void,
        onPickFiles: @escaping () -> Void,
        onGrabSelection: @escaping () -> Void,
        onOpenWorkshop: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onPastePick: @escaping () -> Void,
        onDropFiles: @escaping ([String]) -> Void,
        onUndoLast: @escaping () -> Void,
        onClosePopover: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.vm = vm
        self.isOrbVisible = isOrbVisible
        self.onToggleOrb = onToggleOrb
        self.onShowOrb = onShowOrb
        self.onPickFiles = onPickFiles
        self.onGrabSelection = onGrabSelection
        self.onOpenWorkshop = onOpenWorkshop
        self.onOpenSettings = onOpenSettings
        self.onPastePick = onPastePick
        self.onDropFiles = onDropFiles
        self.onUndoLast = onUndoLast
        self.onClosePopover = onClosePopover
        self.onQuit = onQuit
    }

    public var body: some View {
        let isBusy = vm.status?.tone == .busy
        VStack(spacing: 12) {
            heroHeader

            if let rel = vm.updateChecker.availableRelease {
                updateAvailableBanner(release: rel)
            }

            if let st = vm.status, st.tone == .busy {
                activeJobBanner(status: st)
            }

            modeSwitcher

            Group {
                switch activeTab {
                case .studio:
                    ScrollView(showsIndicators: false) { studioView }
                case .outputs:
                    outputsView
                case .engines:
                    enginesView
                }
            }
            .frame(height: isBusy ? 226 : 292, alignment: .top)

            footerBar
        }
        .padding(14)
        .frame(width: 374)
        .background(shellBackground)
        .preferredColorScheme(.dark)
        .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
    }

    private var shellBackground: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(SazzlePalette.obsidianBg.opacity(0.97))
            .overlay(
                RadialGradient(
                    colors: [SazzlePalette.rosePink.opacity(0.16), SazzlePalette.creamGold.opacity(0.06), Color.clear],
                    center: .topTrailing,
                    startRadius: 10,
                    endRadius: 280
                )
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [SazzlePalette.blush.opacity(0.32), Color.white.opacity(0.10), SazzlePalette.creamGold.opacity(0.22)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
    }

    // MARK: - Header

    private func activeJobBanner(status: CoreStatus) -> some View {
        let pct = Int(((status.progress ?? 0) * 100).rounded())
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Circle()
                    .fill(SazzlePalette.rosePink)
                    .frame(width: 7, height: 7)
                Text(status.hint)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(SazzlePalette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(pct)%")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(SazzlePalette.creamGold)

                if !isOrbVisible {
                    Button("Show Orb") {
                        onClosePopover()
                        onShowOrb()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(SazzlePalette.blush)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                }

                Button("Cancel") {
                    vm.cancelActiveConversion()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(SazzlePalette.activeGradient))
            }

            ProgressView(value: min(max(status.progress ?? 0.02, 0.02), 1.0))
                .tint(SazzlePalette.rosePink)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(SazzlePalette.rosePink.opacity(0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(SazzlePalette.rosePink.opacity(0.55), lineWidth: 1)
                )
        )
    }

    private var heroHeader: some View {
        HStack(spacing: 11) {
            sazzleWheelEmblem
                .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Sazzle")
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(SazzlePalette.textPrimary)

                    Text("v\(vm.updateChecker.currentVersion)")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(SazzlePalette.creamGold)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(SazzlePalette.creamGold.opacity(0.14)))
                }
                HStack(spacing: 5) {
                    Circle()
                        .fill(isOrbVisible ? SazzlePalette.rosePink : SazzlePalette.creamGold)
                        .frame(width: 6, height: 6)
                    Text(isOrbVisible ? "Wheel active · Esc to dismiss" : "Standby · ⌘⇧K to summon")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(SazzlePalette.textSecondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            Button {
                onToggleOrb()
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(isOrbVisible ? Color.white : SazzlePalette.rosePink)
                        .frame(width: 6, height: 6)
                    Text(isOrbVisible ? "Hide Orb" : "Show Orb")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(isOrbVisible ? Color.white : SazzlePalette.blush)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(isOrbVisible ? AnyShapeStyle(SazzlePalette.activeGradient) : AnyShapeStyle(SazzlePalette.blushFill))
                        .overlay(
                            Capsule()
                                .strokeBorder(isOrbVisible ? Color.clear : SazzlePalette.blushBorder, lineWidth: 1)
                        )
                )
            }
            .buttonStyle(.plain)
        }
    }

    private var sazzleWheelEmblem: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [SazzlePalette.rosePink.opacity(0.26), SazzlePalette.obsidianBg],
                        center: .center,
                        startRadius: 2,
                        endRadius: 18
                    )
                )
            ForEach(0..<6, id: \.self) { idx in
                RoundedRectangle(cornerRadius: 2)
                    .fill(idx % 2 == 0 ? SazzlePalette.rosePink : SazzlePalette.creamGold.opacity(0.85))
                    .frame(width: 4.5, height: 7)
                    .offset(y: -12.5)
                    .rotationEffect(.degrees(Double(idx) * 60))
            }
            Circle()
                .fill(LinearGradient(colors: [SazzlePalette.rosePink, SazzlePalette.blush], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 11, height: 11)
        }
        .overlay(Circle().strokeBorder(SazzlePalette.blush.opacity(0.32), lineWidth: 1))
    }

    // MARK: - Mode Switcher

    private var modeSwitcher: some View {
        HStack(spacing: 4) {
            ForEach(MenuCommandTab.allCases, id: \.rawValue) { tab in
                let isSelected = activeTab == tab
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        activeTab = tab
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(tab.rawValue)
                            .font(.system(size: 11.5, weight: .semibold))
                        if tab == .engines && isAnyModuleDownloading {
                            Circle()
                                .fill(SazzlePalette.creamGold)
                                .frame(width: 5, height: 5)
                        }
                    }
                    .foregroundStyle(isSelected ? Color.white : SazzlePalette.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isSelected ? AnyShapeStyle(SazzlePalette.activeGradient) : AnyShapeStyle(Color.clear))
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(SazzlePalette.cardBg)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(SazzlePalette.cardBorder, lineWidth: 1))
        )
    }

    // MARK: - Studio View (Drop Deck + Export Pipeline + Wheel Controls)

    private var studioView: some View {
        VStack(spacing: 10) {
            dropDeckCard
            pipelineConfigCard
            behaviorChipRow
        }
    }

    private var dropDeckCard: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(isDropTargeted ? SazzlePalette.rosePink.opacity(0.28) : SazzlePalette.blushFill)
                        .frame(width: 34, height: 34)
                    Image(systemName: isDropTargeted ? "arrow.down.circle.fill" : "plus.circle.dashed")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(isDropTargeted ? SazzlePalette.creamGold : SazzlePalette.rosePink)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(isDropTargeted ? "Release to load into Sazzle Wheel" : "Stage files for conversion")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(SazzlePalette.textPrimary)
                    Text("Drag files here, pick from disk, or grab Finder selection")
                        .font(.system(size: 10))
                        .foregroundStyle(SazzlePalette.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                deckActionPill(icon: "folder.badge.plus", title: "Pick Files…", accent: true) {
                    onClosePopover()
                    onPickFiles()
                }
                deckActionPill(icon: "doc.on.clipboard", title: "Paste ⌘V", accent: false) {
                    onClosePopover()
                    onPastePick()
                }
                deckActionPill(icon: "cursorarrow.click.2", title: "Finder Item", accent: false) {
                    onClosePopover()
                    onGrabSelection()
                }
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isDropTargeted ? SazzlePalette.rosePink.opacity(0.18) : SazzlePalette.cardBg)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            isDropTargeted ? SazzlePalette.creamGold : SazzlePalette.blushBorder.opacity(0.6),
                            style: StrokeStyle(lineWidth: 1, dash: isDropTargeted ? [] : [5, 4])
                        )
                )
        )
    }

    private var pipelineConfigCard: some View {
        VorssaintSectionCard {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Text("QUALITY")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(SazzlePalette.creamGold.opacity(0.88))
                    Spacer()
                    HStack(spacing: 5) {
                        ForEach(AppDefaults.qualityOptions) { opt in
                            let on = vm.settingsStore.stored.qualityId == opt.id
                            Button("\(opt.value)%") {
                                vm.settingsStore.setQuality(opt.id)
                                vm.onRefreshMenu?()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(on ? Color.white : SazzlePalette.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(on ? AnyShapeStyle(SazzlePalette.activeGradient) : AnyShapeStyle(Color.white.opacity(0.06)))
                            )
                        }
                    }
                }

                Divider().background(Color.white.opacity(0.06))

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("MAX BOUNDS")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(0.5)
                            .foregroundStyle(SazzlePalette.creamGold.opacity(0.88))
                        Spacer()
                        Text(vm.settingsStore.resizeOption.shortLabel.isEmpty ? "Original Size" : vm.settingsStore.resizeOption.shortLabel)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(SazzlePalette.blush)
                    }

                    HStack(spacing: 5) {
                        ForEach(AppDefaults.resizeOptions.prefix(5)) { opt in
                            let on = vm.settingsStore.stored.resizeId == opt.id
                            Button(opt.shortLabel.isEmpty ? "Orig" : opt.shortLabel) {
                                vm.settingsStore.setResize(opt.id)
                                vm.onRefreshMenu?()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(on ? SazzlePalette.obsidianBg : SazzlePalette.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(on ? SazzlePalette.creamGold : Color.white.opacity(0.06))
                            )
                        }
                    }
                }
            }
            .padding(11)
        }
    }

    private var behaviorChipRow: some View {
        HStack(spacing: 6) {
            behaviorChip(
                icon: "hand.draw.fill",
                title: "Drag Wake",
                active: vm.settingsStore.stored.summonOnDrag,
                tint: SazzlePalette.rosePink
            ) {
                vm.settingsStore.setSummonOnDrag(!vm.settingsStore.stored.summonOnDrag)
                vm.onRefreshMenu?()
            }

            behaviorChip(
                icon: "pin.fill",
                title: "Pin Orb",
                active: vm.settingsStore.stored.keepOrbVisible,
                tint: SazzlePalette.creamGold
            ) {
                vm.settingsStore.setKeepOrbVisible(!vm.settingsStore.stored.keepOrbVisible)
                vm.onRefreshMenu?()
            }

            behaviorChip(
                icon: "slider.horizontal.2.square",
                title: "Workshop",
                active: vm.isWorkshopOpen,
                tint: SazzlePalette.blush
            ) {
                onClosePopover()
                onOpenWorkshop()
            }
        }
    }

    // MARK: - Outputs View

    private var outputsView: some View {
        VStack(spacing: 10) {
            VorssaintSectionCard {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("DESTINATION & UNDO")
                            .font(.system(size: 9.5, weight: .bold))
                            .tracking(0.5)
                            .foregroundStyle(SazzlePalette.creamGold.opacity(0.88))
                        Text("Workspace: \(vm.settingsStore.activeWorkspace.name)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(SazzlePalette.textPrimary)
                    }
                    Spacer()
                    if !vm.historyStore.lastBatch.isEmpty {
                        Button("Undo (\(vm.historyStore.lastBatch.count))") {
                            onUndoLast()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(SazzlePalette.obsidianBg)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(SazzlePalette.creamGold))
                    }
                }
                .padding(11)
            }

            ScrollView(showsIndicators: false) {
                VorssaintSectionCard {
                    VStack(spacing: 8) {
                        let items = Array(vm.historyStore.recent.prefix(8))
                        if items.isEmpty {
                            VStack(spacing: 6) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 18))
                                    .foregroundStyle(SazzlePalette.rosePink.opacity(0.8))
                                Text("No conversions yet.\nDrop a file or press ⌘⇧K to open the wheel.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(SazzlePalette.textSecondary)
                                    .multilineTextAlignment(.center)
                            }
                            .padding(.vertical, 34)
                            .frame(maxWidth: .infinity)
                        } else {
                            ForEach(items, id: \.self) { path in
                                Button {
                                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "doc.badge.arrow.up.fill")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(SazzlePalette.creamGold)
                                        Text(URL(fileURLWithPath: path).lastPathComponent)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(SazzlePalette.textPrimary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text("Reveal")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(SazzlePalette.blush)
                                    }
                                }
                                .buttonStyle(.plain)
                                if path != items.last {
                                    Divider().background(Color.white.opacity(0.06))
                                }
                            }

                            Divider().background(Color.white.opacity(0.08))
                            HStack {
                                Button("Clear History") {
                                    vm.historyStore.clear()
                                    vm.onRefreshMenu?()
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(SazzlePalette.blush)
                                Spacer()
                            }
                        }
                    }
                    .padding(11)
                }
            }
        }
    }

    // MARK: - Engines View (On-Demand Downloads)

    private var enginesView: some View {
        VStack(spacing: 8) {
            HStack {
                Text("ON-DEMAND ENGINES")
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(SazzlePalette.creamGold.opacity(0.9))
                Spacer()
                let total = vm.moduleManager.totalDownloadedBytes
                Text(total > 0 ? "Cache: \(ByteFormatter.format(UInt64(total)))" : "0 MB cached")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(SazzlePalette.blush)
            }
            .padding(.horizontal, 2)

            ScrollView(showsIndicators: false) {
                VorssaintSectionCard {
                    VStack(spacing: 8) {
                        ForEach(ModuleCatalog.all) { spec in
                            let st = vm.moduleManager.states[spec.id] ?? .notInstalled
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(spec.name)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(SazzlePalette.textPrimary)
                                        .lineLimit(1)
                                    Text(moduleSubtitle(state: st, estMB: spec.estimatedMB))
                                        .font(.system(size: 10))
                                        .foregroundStyle({
                                            if case .error = st { return SazzlePalette.rosePink }
                                            if case .downloading = st { return SazzlePalette.creamGold }
                                            return SazzlePalette.textSecondary
                                        }())
                                        .lineLimit(1)
                                }
                                Spacer()
                                moduleControl(for: spec, state: st)
                            }
                            if spec.id != ModuleCatalog.all.last?.id {
                                Divider().background(Color.white.opacity(0.06))
                            }
                        }
                    }
                    .padding(11)
                }
            }
        }
    }

    @ViewBuilder
    private func moduleControl(for spec: ServiceModuleSpec, state: ModuleInstallState) -> some View {
        switch state {
        case .notInstalled:
            actionCapsuleButton("Get", gradient: true) {
                Task { _ = await vm.moduleManager.download(spec.id) }
            }
        case .error:
            actionCapsuleButton("Retry", gradient: true) {
                Task { _ = await vm.moduleManager.download(spec.id) }
            }
        case .downloading(let p, _):
            ProgressView(value: p)
                .tint(SazzlePalette.rosePink)
                .frame(width: 58)
        case .systemInstalled:
            Text("System")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(SazzlePalette.creamGold)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(SazzlePalette.creamGold.opacity(0.14)))
        case .downloaded:
            Button("Remove") {
                vm.moduleManager.remove(spec.id)
            }
            .buttonStyle(.plain)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(SazzlePalette.blush)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.white.opacity(0.08)))
        }
    }

    private func updateAvailableBanner(release: SazzleReleaseInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(SazzlePalette.creamGold)
                Text("Sazzle v\(release.version) Ready")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(SazzlePalette.textPrimary)
                Spacer()
                Button(popoverUpdateButtonTitle) {
                    vm.updateChecker.installAvailableUpdate()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(SazzlePalette.activeGradient))
            }
            if case .downloading(let progress) = vm.updateChecker.installState {
                ProgressView(value: progress).tint(SazzlePalette.creamGold)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(SazzlePalette.creamGold.opacity(0.12))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(SazzlePalette.creamGold.opacity(0.4), lineWidth: 1))
        )
    }

    private var popoverUpdateButtonTitle: String {
        switch vm.updateChecker.installState {
        case .idle: return "Update & Relaunch"
        case .downloading(let p): return "\(Int((p * 100).rounded()))%"
        case .installing: return "Installing…"
        case .failed: return "Retry"
        }
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 8) {
            Button {
                onClosePopover()
                onOpenSettings()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "gearshape.fill")
                    Text("Settings")
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(SazzlePalette.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(SazzlePalette.cardBg)
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(SazzlePalette.cardBorder, lineWidth: 1))
                )
            }
            .buttonStyle(.plain)

            Button {
                vm.updateChecker.checkNow(manual: true) { release in
                    vm.onToast?(ToastPayload(
                        tone: .info,
                        title: "Update v\(release.version) available",
                        headline: "Open Settings → Updates & About to install",
                        stat: "v\(release.version)",
                        lines: [],
                        moreCount: 0,
                        gains: [],
                        risks: [],
                        footer: nil,
                        outputs: []
                    ))
                }
                onClosePopover()
                onOpenSettings()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                    Text("Updates")
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(SazzlePalette.creamGold)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(SazzlePalette.cardBg)
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(SazzlePalette.creamGold.opacity(0.28), lineWidth: 1))
                )
            }
            .buttonStyle(.plain)

            Button {
                onQuit()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "power")
                    Text("Quit")
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(SazzlePalette.blush)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(SazzlePalette.blushFill)
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(SazzlePalette.blushBorder, lineWidth: 1))
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Helpers

    private var isAnyModuleDownloading: Bool {
        vm.moduleManager.states.values.contains {
            if case .downloading = $0 { return true }
            return false
        }
    }

    private func deckActionPill(icon: String, title: String, accent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.5, weight: .bold))
                    .lineLimit(1)
            }
            .foregroundStyle(accent ? Color.white : SazzlePalette.textPrimary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(accent ? AnyShapeStyle(SazzlePalette.activeGradient) : AnyShapeStyle(Color.white.opacity(0.08)))
            )
        }
        .buttonStyle(.plain)
    }

    private func behaviorChip(icon: String, title: String, active: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(active ? tint : SazzlePalette.textSecondary)
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(active ? SazzlePalette.textPrimary : SazzlePalette.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(active ? tint.opacity(0.16) : SazzlePalette.cardBg)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(active ? tint.opacity(0.45) : SazzlePalette.cardBorder, lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func actionCapsuleButton(_ title: String, gradient: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(SazzlePalette.activeGradient))
    }

    private func moduleSubtitle(state: ModuleInstallState, estMB: Int) -> String {
        switch state {
        case .downloaded(let b): return "Installed · \(ByteFormatter.format(UInt64(b)))"
        case .systemInstalled: return "System binary installed (0 MB)"
        case .downloading(_, let lbl): return lbl
        case .error(let msg): return msg
        case .notInstalled: return "Not downloaded · ~\(estMB) MB"
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let group = DispatchGroup()
        var urls: [URL] = []
        let lock = NSLock()
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data, let u = URL(dataRepresentation: data, relativeTo: nil) {
                    lock.lock(); urls.append(u); lock.unlock()
                } else if let u = item as? URL {
                    lock.lock(); urls.append(u); lock.unlock()
                }
            }
        }
        group.notify(queue: .main) {
            let paths = urls.map(\.path)
            if !paths.isEmpty {
                onClosePopover()
                onDropFiles(paths)
            }
        }
        return !providers.isEmpty
    }
}
