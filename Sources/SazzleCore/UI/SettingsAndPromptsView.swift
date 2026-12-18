import AppKit
import SwiftUI

private enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case menuBar = "Menu bar"
    case appearance = "Appearance"
    case presets = "Presets"
    case modules = "AI & Modules"
    case workspaces = "Workspaces"
    case shortcuts = "Shortcuts"
    case about = "Updates & About"

    var id: String { rawValue }

    var group: String {
        switch self {
        case .general, .menuBar, .appearance: return "Essentials"
        case .presets, .modules, .workspaces: return "Workflow & AI"
        case .shortcuts, .about: return "System"
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .menuBar: return "menubar.rectangle"
        case .appearance: return "paintbrush"
        case .presets: return "slider.horizontal.3"
        case .modules: return "arrow.down.circle"
        case .workspaces: return "circle.grid.cross"
        case .shortcuts: return "command"
        case .about: return "info.circle"
        }
    }

    var tint: Color {
        switch self {
        case .general, .modules, .shortcuts: return SazzlePalette.rosePink
        case .menuBar, .presets: return SazzlePalette.creamGold
        case .appearance, .workspaces, .about: return SazzlePalette.blush
        }
    }
}

public struct SettingsAndModulesView: View {
    @ObservedObject public var vm: OrbViewModel
    public var onOpenWorkshop: () -> Void

    @State private var selection: SettingsSection = .general
    @State private var searchText: String = ""

    public init(vm: OrbViewModel, initialModulesTab: Bool = false, onOpenWorkshop: @escaping () -> Void = {}) {
        self.vm = vm
        self.onOpenWorkshop = onOpenWorkshop
        _selection = State(initialValue: initialModulesTab ? .modules : .general)
    }

    private var filteredSections: [SettingsSection] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return SettingsSection.allCases }
        return SettingsSection.allCases.filter {
            $0.rawValue.lowercased().contains(q) || $0.group.lowercased().contains(q)
        }
    }

    public var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().background(Color.white.opacity(0.08))
            detailPane
        }
        .frame(minWidth: 680, minHeight: 480)
        .frame(width: 790, height: 560)
        .background(SazzlePalette.obsidianBg)
        .preferredColorScheme(.dark)
        .onAppear { vm.moduleManager.refreshAll() }
    }

    // MARK: - Sidebar (Vorssaint Style)

    private var sidebar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(SazzlePalette.textSecondary)
                TextField("Search settings", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(SazzlePalette.textPrimary)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(SazzlePalette.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                Capsule()
                    .fill(Color.white.opacity(0.07))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.09), lineWidth: 1))
            )
            .padding(.horizontal, 12)
            .padding(.top, 12)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(["Essentials", "Workflow & AI", "System"], id: \.self) { group in
                        let items = filteredSections.filter { $0.group == group }
                        if !items.isEmpty {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(group)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(SazzlePalette.textSecondary.opacity(0.8))
                                    .padding(.horizontal, 10)
                                    .padding(.bottom, 2)

                                ForEach(items) { item in
                                    let active = selection == item
                                    Button {
                                        selection = item
                                    } label: {
                                        HStack(spacing: 9) {
                                            Image(systemName: item.icon)
                                                .font(.system(size: 13.5, weight: .semibold))
                                                .foregroundStyle(active ? .white : item.tint)
                                                .frame(width: 18)
                                            Text(item.rawValue)
                                                .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                                                .foregroundStyle(active ? .white : SazzlePalette.textPrimary)
                                            Spacer()
                                            if item == .modules {
                                                let bytes = vm.moduleManager.totalDownloadedBytes
                                                if bytes > 0 {
                                                    Text(ByteFormatter.format(UInt64(bytes)))
                                                        .font(.system(size: 9.5, weight: .semibold))
                                                        .foregroundStyle(active ? .white.opacity(0.9) : SazzlePalette.creamGold)
                                                }
                                            }
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(active ? AnyShapeStyle(SazzlePalette.activeGradient) : AnyShapeStyle(Color.clear))
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }

            Divider().background(Color.white.opacity(0.06))

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(vm.updateChecker.availableRelease != nil ? SazzlePalette.rosePink : SazzlePalette.creamGold)
                        .frame(width: 6, height: 6)
                    Text("v\(vm.updateChecker.currentVersion)")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(SazzlePalette.textPrimary)
                    Spacer()
                    if let rel = vm.updateChecker.availableRelease {
                        Text("v\(rel.version)")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(SazzlePalette.activeGradient))
                    }
                }
                Button {
                    selection = .about
                    vm.updateChecker.checkNow(manual: true)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(vm.updateChecker.availableRelease != nil ? "Update Available" : "Check for Updates")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(SazzlePalette.blush)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(SazzlePalette.blushFill)
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SazzlePalette.blushBorder, lineWidth: 1))
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(12)
        }
        .frame(width: 224)
        .background(SazzlePalette.sidebarBg)
    }

    // MARK: - Detail Pane

    private var detailPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(selection.rawValue)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(SazzlePalette.textPrimary)
                    Spacer()
                    if let rel = vm.updateChecker.availableRelease {
                        Button {
                            selection = .about
                        } label: {
                            Text("Update v\(rel.version)")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(SazzlePalette.activeGradient))
                        }
                        .buttonStyle(.plain)
                    }
                    Text("Apple Silicon · arm64")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(SazzlePalette.creamGold)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(SazzlePalette.creamGold.opacity(0.12)))
                }
                .padding(.bottom, 2)

                switch selection {
                case .general: generalPane
                case .menuBar: menuBarPane
                case .appearance: appearancePane
                case .presets: presetsPane
                case .modules: modulesPane
                case .workspaces: workspacesPane
                case .shortcuts: shortcutsPane
                case .about: aboutPane
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(
            LinearGradient(
                colors: [SazzlePalette.rosePink.opacity(0.05), Color.clear, SazzlePalette.creamGold.opacity(0.03)],
                startPoint: .topTrailing,
                endPoint: .bottomLeading
            )
        )
    }

    // MARK: - Sections

    private func preference(_ key: WritableKeyPath<StoredSettings, Bool>) -> Binding<Bool> {
        Binding(get: { vm.settingsStore.stored[keyPath: key] }, set: { value in
            vm.settingsStore.stored[keyPath: key] = value
            vm.settingsStore.saveSettings()
        })
    }

    private var dragShortcutControls: some View {
        let store = vm.settingsStore
        let shortcut = store.stored.dragShortcut
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                ForEach(DragShortcut.flags, id: \.0) { title, flag in
                    Toggle(title, isOn: Binding(get: { shortcut.modifiers & flag.rawValue != 0 }, set: { on in
                        var value = store.stored.dragShortcut
                        if on { value.modifiers |= flag.rawValue } else { value.modifiers &= ~flag.rawValue }
                        if value.modifiers == 0 && value.key != 48 { return }
                        store.stored.dragShortcut = value
                        store.saveSettings()
                    }))
                    .toggleStyle(.button)
                }
            }
            Picker("Additional key", selection: Binding(get: { shortcut.key }, set: { key in
                if shortcut.modifiers == 0 && key != 48 {
                    store.stored.dragShortcut.modifiers = NSEvent.ModifierFlags.control.rawValue
                }
                store.stored.dragShortcut.key = key
                store.saveSettings()
            })) {
                Text("None").tag(UInt16?.none)
                ForEach(DragShortcut.keys, id: \.1) { name, code in
                    Text(name).tag(Optional(code))
                }
            }
            .fixedSize()
            Text("Combine modifiers with a key. For { or }, use Shift with [ or ]. Finder shortcuts may also run.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .controlSize(.small).padding(.bottom, 10)
    }

    private var generalPane: some View {
        VStack(spacing: 14) {
            VorssaintSectionCard {
                VStack(spacing: 0) {
                    toggleRow(
                        icon: "hand.draw",
                        tint: SazzlePalette.rosePink,
                        title: "Summon orb when dragging files",
                        subtitle: "Automatically reveals Sazzle next to dragged Finder/Desktop items and hides cleanly after.",
                        isOn: Binding(
                            get: { vm.settingsStore.stored.summonOnDrag },
                            set: { vm.settingsStore.setSummonOnDrag($0); vm.onRefreshMenu?() }
                        )
                    )
                    if vm.settingsStore.stored.summonOnDrag {
                        rowDivider
                        toggleRow(icon: "control", tint: SazzlePalette.creamGold,
                                  title: "Require a drag shortcut",
                                  subtitle: "Hold the shortcut while dragging, then release when the orb appears.",
                                  isOn: preference(\.requireControlDrag))
                        if vm.settingsStore.stored.requireControlDrag { dragShortcutControls }
                    }
                    rowDivider
                    toggleRow(icon: "hand.tap", tint: SazzlePalette.rosePink, title: "Hover haptics",
                              subtitle: "Feel a distinct step as you change tiles on a supported trackpad.", isOn: preference(\.hoverHaptics))
                    rowDivider
                    toggleRow(icon: "bell", tint: SazzlePalette.creamGold, title: "Completion sound",
                              subtitle: "Play a brief chime after a successful conversion or batch.", isOn: preference(\.conversionSounds))
                    rowDivider
                    toggleRow(
                        icon: "pin",
                        tint: SazzlePalette.creamGold,
                        title: "Always keep orb on screen",
                        subtitle: "Leave the orb pinned above your desktop instead of hiding into the menu bar.",
                        isOn: Binding(
                            get: { vm.settingsStore.stored.keepOrbVisible },
                            set: { vm.settingsStore.setKeepOrbVisible($0); vm.onRefreshMenu?() }
                        )
                    )
                    rowDivider
                    toggleRow(
                        icon: "macwindow.on.rectangle",
                        tint: SazzlePalette.blush,
                        title: "Keep orb above other windows",
                        subtitle: "Floats Sazzle above open apps while summoned so drops are never blocked.",
                        isOn: Binding(
                            get: { vm.settingsStore.stored.keepOnTop },
                            set: { vm.settingsStore.setKeepOnTop($0); vm.onRefreshMenu?() }
                        )
                    )
                    rowDivider
                    toggleRow(
                        icon: "dock.rectangle",
                        tint: SazzlePalette.creamGold,
                        title: "Show icon in Dock",
                        subtitle: "Turn off to run Sazzle cleanly from the Menu Bar and global shortcut only.",
                        isOn: Binding(
                            get: { vm.settingsStore.stored.showInDock },
                            set: { vm.settingsStore.setShowInDock($0); vm.onRefreshMenu?() }
                        )
                    )
                }
            }

            VorssaintSectionCard {
                HStack(spacing: 12) {
                    VorssaintIconTile("command", tint: SazzlePalette.rosePink)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Global hotkey for hands-free wheel")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(SazzlePalette.textPrimary)
                        Text("Select files in Finder, press ⌘⇧K, hover submenus, click to convert or two-finger tap to cancel.")
                            .font(.system(size: 11))
                            .foregroundStyle(SazzlePalette.textSecondary)
                    }
                    Spacer()
                    keycapPill("⌘ ⇧ K")
                }
                .padding(14)
            }

            VorssaintSectionCard {
                HStack(spacing: 12) {
                    VorssaintIconTile("clock.arrow.circlepath", tint: SazzlePalette.creamGold)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Conversion history (\(vm.historyStore.recent.count) items)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(SazzlePalette.textPrimary)
                        Text("Recent files can be revealed in Finder or undone to Trash.")
                            .font(.system(size: 11))
                            .foregroundStyle(SazzlePalette.textSecondary)
                    }
                    Spacer()
                    Button("Clear History") {
                        vm.historyStore.clear()
                        vm.onRefreshMenu?()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(SazzlePalette.blush)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)))
                    .disabled(vm.historyStore.recent.isEmpty)
                }
                .padding(14)
            }
        }
    }

    private var menuBarPane: some View {
        VStack(spacing: 14) {
            VorssaintSectionCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        VorssaintIconTile("menubar.rectangle", tint: SazzlePalette.creamGold)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Menu Bar Control Center")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(SazzlePalette.textPrimary)
                            Text("Click the Sazzle icon in your menu bar for instant Quality/Resize sliders, Module manager, Recent files, or drag files straight onto the popover.")
                                .font(.system(size: 11))
                                .foregroundStyle(SazzlePalette.textSecondary)
                        }
                    }
                    Divider().background(Color.white.opacity(0.07))
                    HStack {
                        Text("Right-click Menu Bar icon")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(SazzlePalette.textPrimary)
                        Spacer()
                        Text("Opens compact classic menu")
                            .font(.system(size: 11))
                            .foregroundStyle(SazzlePalette.textSecondary)
                    }
                }
                .padding(14)
            }
        }
    }

    private var appearancePane: some View {
        VStack(spacing: 14) {
            VorssaintSectionCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Orb Theme & Accent")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(SazzlePalette.textPrimary)

                    let cols = [GridItem(.adaptive(minimum: 118), spacing: 10)]
                    LazyVGrid(columns: cols, spacing: 10) {
                        themePreviewCard(
                            id: "rose-gold",
                            title: "Rose Gold",
                            bg: LinearGradient(colors: [Color(red: 0.16, green: 0.08, blue: 0.12), Color(red: 0.09, green: 0.07, blue: 0.10)], startPoint: .topLeading, endPoint: .bottomTrailing),
                            accent: SazzlePalette.rosePink,
                            secondary: SazzlePalette.creamGold
                        )
                        themePreviewCard(
                            id: "rose",
                            title: "Crimson Gold",
                            bg: LinearGradient(colors: [Color(red: 0.20, green: 0.08, blue: 0.11), Color(red: 0.14, green: 0.10, blue: 0.08)], startPoint: .topLeading, endPoint: .bottomTrailing),
                            accent: SazzlePalette.creamGold,
                            secondary: SazzlePalette.rosePink
                        )
                        themePreviewCard(
                            id: "midnight",
                            title: "Midnight Glass",
                            bg: LinearGradient(colors: [Color(red: 0.12, green: 0.13, blue: 0.17), Color(red: 0.07, green: 0.08, blue: 0.10)], startPoint: .topLeading, endPoint: .bottomTrailing),
                            accent: .white,
                            secondary: Color.white.opacity(0.6)
                        )
                        themePreviewCard(
                            id: "ocean",
                            title: "Ocean Glass",
                            bg: LinearGradient(colors: [Color(red: 0.07, green: 0.14, blue: 0.22), Color(red: 0.05, green: 0.09, blue: 0.15)], startPoint: .topLeading, endPoint: .bottomTrailing),
                            accent: Color(red: 0.36, green: 0.78, blue: 0.98),
                            secondary: Color.white.opacity(0.75)
                        )
                        themePreviewCard(
                            id: "violet",
                            title: "Royal Violet",
                            bg: LinearGradient(colors: [Color(red: 0.16, green: 0.10, blue: 0.24), Color(red: 0.09, green: 0.06, blue: 0.15)], startPoint: .topLeading, endPoint: .bottomTrailing),
                            accent: Color(red: 0.76, green: 0.56, blue: 1.0),
                            secondary: SazzlePalette.blush
                        )
                        themePreviewCard(
                            id: "sunset",
                            title: "Warm Sunset",
                            bg: LinearGradient(colors: [Color(red: 0.22, green: 0.11, blue: 0.07), Color(red: 0.13, green: 0.07, blue: 0.08)], startPoint: .topLeading, endPoint: .bottomTrailing),
                            accent: Color(red: 1.0, green: 0.58, blue: 0.32),
                            secondary: SazzlePalette.creamGold
                        )
                        themePreviewCard(
                            id: "forest",
                            title: "Emerald Mint",
                            bg: LinearGradient(colors: [Color(red: 0.07, green: 0.17, blue: 0.12), Color(red: 0.05, green: 0.10, blue: 0.08)], startPoint: .topLeading, endPoint: .bottomTrailing),
                            accent: Color(red: 0.45, green: 0.92, blue: 0.68),
                            secondary: .white.opacity(0.75)
                        )
                    }

                    Text("Customize hues further or open Ring Workshop for slice-by-slice configuration.")
                        .font(.system(size: 11))
                        .foregroundStyle(SazzlePalette.textSecondary)
                }
                .padding(14)
            }

            VorssaintSectionCard {
                VStack(spacing: 12) {
                    HStack(spacing: 12) {
                        VorssaintIconTile("drop.halffull", tint: SazzlePalette.blush)
                        Text("Slice Frost Opacity")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(SazzlePalette.textPrimary)
                        Slider(value: Binding(
                            get: { vm.settingsStore.stored.look.frost },
                            set: { var look = vm.settingsStore.stored.look; look.frost = $0; vm.settingsStore.updateLook(look) }
                        ), in: 0.08...0.65)
                        .tint(SazzlePalette.rosePink)
                        Text("\(Int(vm.settingsStore.stored.look.frost * 100))%")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(SazzlePalette.creamGold)
                            .frame(width: 36, alignment: .trailing)
                    }
                    rowDivider
                    HStack(spacing: 12) {
                        VorssaintIconTile("circle.lefthalf.filled", tint: SazzlePalette.creamGold)
                        Text("Core Tint Darkness")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(SazzlePalette.textPrimary)
                        Slider(value: Binding(
                            get: { vm.settingsStore.stored.look.darkness },
                            set: { var look = vm.settingsStore.stored.look; look.darkness = $0; vm.settingsStore.updateLook(look) }
                        ), in: 0.12...0.80)
                        .tint(SazzlePalette.creamGold)
                        Text("\(Int(vm.settingsStore.stored.look.darkness * 100))%")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(SazzlePalette.creamGold)
                            .frame(width: 36, alignment: .trailing)
                    }
                }
                .padding(14)
            }
        }
    }

    private var presetsPane: some View {
        VStack(spacing: 14) {
            VorssaintSectionCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        VorssaintIconTile("photo.on.rectangle.angled", tint: SazzlePalette.rosePink)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Default Quality (JPG, AVIF, PDF)")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(SazzlePalette.textPrimary)
                            Text("Applied automatically unless overridden by holding Option (⌥) while picking.")
                                .font(.system(size: 11))
                                .foregroundStyle(SazzlePalette.textSecondary)
                        }
                    }
                    HStack(spacing: 8) {
                        ForEach(AppDefaults.qualityOptions) { opt in
                            let on = vm.settingsStore.stored.qualityId == opt.id
                            Button {
                                vm.settingsStore.setQuality(opt.id)
                                vm.onRefreshMenu?()
                            } label: {
                                VStack(spacing: 2) {
                                    Text("\(opt.value)%").font(.system(size: 13, weight: .bold))
                                    Text(opt.menuTitle.replacingOccurrences(of: " (\(opt.value)%)", with: "")).font(.system(size: 10))
                                }
                                .foregroundStyle(on ? .white : SazzlePalette.textSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(on ? AnyShapeStyle(SazzlePalette.activeGradient) : AnyShapeStyle(Color.white.opacity(0.06)))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(14)
            }

            VorssaintSectionCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        VorssaintIconTile("arrow.up.left.and.arrow.down.right", tint: SazzlePalette.creamGold)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Default Resize Rule")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(SazzlePalette.textPrimary)
                            Text("Downscale oversized images automatically or preserve original pixels.")
                                .font(.system(size: 11))
                                .foregroundStyle(SazzlePalette.textSecondary)
                        }
                    }
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach(AppDefaults.resizeOptions) { opt in
                            let on = vm.settingsStore.stored.resizeId == opt.id
                            Button(opt.menuTitle) {
                                vm.settingsStore.setResize(opt.id)
                                vm.onRefreshMenu?()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(on ? SazzlePalette.obsidianBg : SazzlePalette.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(on ? SazzlePalette.creamGold : Color.white.opacity(0.06))
                            )
                        }
                    }
                }
                .padding(14)
            }
        }
    }

    private var modulesPane: some View {
        VStack(spacing: 12) {
            VorssaintSectionCard {
                HStack(spacing: 12) {
                    VorssaintIconTile("externaldrive.badge.checkmark", tint: SazzlePalette.creamGold)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("On-Demand Storage Policy")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(SazzlePalette.textPrimary)
                        Text("Zero weights shipped in .app (~3.4 MB). Download SHA-256 verified models or remove anytime.")
                            .font(.system(size: 11))
                            .foregroundStyle(SazzlePalette.textSecondary)
                    }
                    Spacer()
                    let total = vm.moduleManager.totalDownloadedBytes
                    Text(ByteFormatter.format(UInt64(max(0, total))))
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(SazzlePalette.creamGold)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(SazzlePalette.creamGold.opacity(0.14)))
                }
                .padding(14)
            }

            ForEach(ModuleCatalog.all) { spec in
                let state = vm.moduleManager.states[spec.id] ?? .notInstalled
                VorssaintSectionCard {
                    HStack(spacing: 12) {
                        VorssaintIconTile("cpu", tint: spec.supportsBuiltInFallback ? SazzlePalette.blush : SazzlePalette.rosePink)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(spec.name)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(SazzlePalette.textPrimary)
                                statusBadge(state: state, estimatedMB: spec.estimatedMB)
                            }
                            Text(spec.subtitle)
                                .font(.system(size: 11))
                                .foregroundStyle(SazzlePalette.textSecondary)
                            if case .error(let msg) = state {
                                Text(msg).font(.system(size: 10.5)).foregroundStyle(SazzlePalette.rosePink)
                            }
                        }
                        Spacer()
                        switch state {
                        case .notInstalled, .error:
                            Button("Download (~\(spec.estimatedMB) MB)") {
                                Task { _ = await vm.moduleManager.download(spec.id) }
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(SazzlePalette.activeGradient))

                        case .downloading(let progress, let label):
                            VStack(alignment: .trailing, spacing: 3) {
                                ProgressView(value: progress).tint(SazzlePalette.rosePink).frame(width: 110)
                                Text(label).font(.system(size: 10)).foregroundStyle(SazzlePalette.textSecondary)
                            }

                        case .systemInstalled:
                            Text("System (0 MB)")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(SazzlePalette.creamGold)

                        case .downloaded:
                            Button("Remove") {
                                vm.moduleManager.remove(spec.id)
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(SazzlePalette.blush)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(SazzlePalette.blushFill))
                        }
                    }
                    .padding(12)
                }
            }

            HStack {
                Button("Open Storage Folder") {
                    AppPaths.ensureDirectories()
                    NSWorkspace.shared.open(AppPaths.appSupportDir)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(SazzlePalette.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(SazzlePalette.cardBg))

                Spacer()

                Button("Refresh") { vm.moduleManager.refreshAll() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(SazzlePalette.creamGold)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(SazzlePalette.cardBg))
            }
        }
    }

    private var workspacesPane: some View {
        VStack(spacing: 14) {
            VorssaintSectionCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        VorssaintIconTile("circle.grid.cross", tint: SazzlePalette.rosePink)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Active Ring Workspace")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(SazzlePalette.textPrimary)
                            Text("Switch between multi-room wheels or 1-click direct format wheels.")
                                .font(.system(size: 11))
                                .foregroundStyle(SazzlePalette.textSecondary)
                        }
                        Spacer()
                        Button("Open Ring Workshop") {
                            onOpenWorkshop()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(SazzlePalette.activeGradient))
                    }
                    rowDivider
                    ForEach(vm.settingsStore.workspaces.workspaces) { ws in
                        let on = ws.id == vm.settingsStore.workspaces.activeId
                        Button {
                            vm.settingsStore.selectWorkspace(ws.id)
                        } label: {
                            HStack {
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(on ? SazzlePalette.rosePink : SazzlePalette.textSecondary)
                                Text(ws.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(SazzlePalette.textPrimary)
                                Spacer()
                                Text(ws.mode == .direct ? "Direct Ring" : "All Rooms")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(SazzlePalette.creamGold)
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(14)
            }
        }
    }

    private var shortcutsPane: some View {
        VorssaintSectionCard {
            VStack(spacing: 0) {
                shortcutRow(icon: "sparkles", tint: SazzlePalette.rosePink, title: "Show / Hide Hands-Free Wheel", subtitle: "Captures selected Finder files and opens radial wheel under cursor.", keys: "⌘ ⇧ K")
                rowDivider
                shortcutRow(icon: "option", tint: SazzlePalette.creamGold, title: "Live Size & Compress Levels", subtitle: "Hold Option while aiming any file to inspect Light/Balanced/Strong/Extreme savings.", keys: "Hold ⌥")
                rowDivider
                shortcutRow(icon: "hand.tap", tint: SazzlePalette.blush, title: "Cancel Wheel Without Firing", subtitle: "Two-finger trackpad tap (or secondary click) dismisses wheel without selecting.", keys: "2-Finger Tap")
                rowDivider
                shortcutRow(icon: "doc.on.clipboard", tint: SazzlePalette.creamGold, title: "Convert Copied Image or File", subtitle: "When orb is active, paste clipboard items straight onto the wheel.", keys: "⌘ V")
                rowDivider
                shortcutRow(icon: "escape", tint: SazzlePalette.rosePink, title: "Close Panel or Hide Orb", subtitle: "Steps out of open panels cleanly or tucks orb away.", keys: "Esc")
            }
        }
    }

    private var aboutPane: some View {
        VStack(spacing: 14) {
            VorssaintSectionCard {
                HStack(spacing: 12) {
                    VorssaintIconTile("circle.hexagongrid.fill", tint: SazzlePalette.rosePink)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sazzle v\(vm.updateChecker.currentVersion) (Apple Silicon · arm64)")
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(SazzlePalette.textPrimary)
                        Text("100% local SwiftUI + AppKit conversion orb & studios · MIT License")
                            .font(.system(size: 11.5))
                            .foregroundStyle(SazzlePalette.creamGold)
                    }
                    Spacer()
                }
                .padding(14)
            }

            VorssaintSectionCard {
                VStack(spacing: 0) {
                    toggleRow(
                        icon: "arrow.triangle.2.circlepath",
                        tint: SazzlePalette.rosePink,
                        title: "Check for updates automatically",
                        subtitle: "Checks GitHub Releases weekly; Off = only when you click Check Now.",
                        isOn: preference(\.autoCheckUpdates)
                    )
                    rowDivider
                    toggleRow(
                        icon: "sparkles.rectangle.stack",
                        tint: SazzlePalette.creamGold,
                        title: "Auto-install & relaunch when idle",
                        subtitle: "Automatically downloads verified .zip releases, swaps Sazzle.app, and relaunches.",
                        isOn: preference(\.autoInstallUpdates)
                    )
                    rowDivider
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Text(updateStatusText)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(vm.updateChecker.availableRelease != nil ? SazzlePalette.blush : SazzlePalette.textSecondary)
                            Spacer()
                            if vm.updateChecker.availableRelease != nil {
                                Button(installButtonLabel) {
                                    vm.updateChecker.installAvailableUpdate()
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 8).fill(SazzlePalette.activeGradient))
                            }
                            Button("Check Now") {
                                vm.updateChecker.checkNow(manual: true)
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(SazzlePalette.blush)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)))
                        }
                        if case .downloading(let progress) = vm.updateChecker.installState {
                            ProgressView(value: progress)
                                .tint(SazzlePalette.rosePink)
                        }
                    }
                    .padding(14)
                }
            }

            VorssaintSectionCard {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        VorssaintIconTile("app.badge.checkmark", tint: SazzlePalette.blush)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("App Bundle & Lifecycle")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(SazzlePalette.textPrimary)
                            Text("Reveal Sazzle.app in Finder or trigger a clean relaunch anytime.")
                                .font(.system(size: 11))
                                .foregroundStyle(SazzlePalette.textSecondary)
                        }
                        Spacer()
                        Button("Reveal") {
                            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(SazzlePalette.textPrimary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)))

                        Button("Relaunch") {
                            UpdateChecker.relaunchCurrentApp()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(SazzlePalette.activeGradient))
                    }
                    .padding(14)
                    rowDivider
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Why Native Swift is ~5 MB on Apple Silicon")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(SazzlePalette.creamGold)
                        Text("Built directly with AppKit, SwiftUI, CoreImage, PDFKit, AVFoundation & Vision without bundled Chromium overhead; optional FFmpeg/Whisper/7zz download on first use with SHA-256 verification.")
                            .font(.system(size: 11))
                            .foregroundStyle(SazzlePalette.textSecondary)
                    }
                    .padding(14)
                }
            }
        }
    }

    private var installButtonLabel: String {
        switch vm.updateChecker.installState {
        case .idle:
            return "Update & Relaunch"
        case .downloading(let p):
            return "Downloading \(Int((p * 100).rounded()))%…"
        case .installing:
            return "Installing…"
        case .failed:
            return "Retry Update"
        }
    }

    private var updateStatusText: String {
        if case .failed(let msg) = vm.updateChecker.installState {
            return "Update error: \(msg)"
        }
        switch vm.updateChecker.status {
        case .idle:
            if let last = vm.updateChecker.lastCheckDate {
                let fmt = RelativeDateTimeFormatter()
                fmt.unitsStyle = .short
                return "Last checked \(fmt.localizedString(for: last, relativeTo: Date()))"
            }
            return "Checks GitHub Releases (v\(vm.updateChecker.currentVersion))"
        case .checking:
            return "Checking GitHub Releases…"
        case .upToDate(let v):
            return "You're up to date (v\(v))"
        case .updateAvailable(let rel):
            return "New version v\(rel.version) available"
        case .failed(let msg):
            return "Check failed: \(msg)"
        }
    }

    // MARK: - Helper Rows

    private func toggleRow(icon: String, tint: Color, title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VorssaintIconTile(icon, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(SazzlePalette.textPrimary)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(SazzlePalette.textSecondary)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .toggleStyle(SazzleSwitchStyle())
                .labelsHidden()
        }
        .padding(14)
    }

    private func shortcutRow(icon: String, tint: Color, title: String, subtitle: String, keys: String) -> some View {
        HStack(spacing: 12) {
            VorssaintIconTile(icon, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(SazzlePalette.textPrimary)
                Text(subtitle).font(.system(size: 11)).foregroundStyle(SazzlePalette.textSecondary)
            }
            Spacer()
            keycapPill(keys)
        }
        .padding(14)
    }

    private func themePreviewCard(id: String, title: String, bg: LinearGradient, accent: Color, secondary: Color) -> some View {
        let selected = vm.settingsStore.stored.look.themeId == id
        return Button {
            var look = vm.settingsStore.stored.look
            look.themeId = id
            vm.settingsStore.updateLook(look)
        } label: {
            VStack(spacing: 7) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(bg)
                        .frame(height: 68)
                    HStack(spacing: 8) {
                        Circle().strokeBorder(accent, lineWidth: 2.5).frame(width: 24, height: 24)
                        VStack(alignment: .leading, spacing: 4) {
                            Capsule().fill(accent).frame(width: 34, height: 5)
                            Capsule().fill(secondary.opacity(0.85)).frame(width: 24, height: 4)
                            Capsule().fill(Color.white.opacity(0.25)).frame(width: 28, height: 4)
                        }
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(selected ? SazzlePalette.rosePink : Color.white.opacity(0.12), lineWidth: selected ? 2 : 1)
                )
                Text(title)
                    .font(.system(size: 11.5, weight: selected ? .bold : .medium))
                    .foregroundStyle(selected ? SazzlePalette.rosePink : SazzlePalette.textPrimary)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    private func keycapPill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(SazzlePalette.creamGold)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75))
            )
    }

    private var rowDivider: some View {
        Divider().background(Color.white.opacity(0.07)).padding(.horizontal, 14)
    }

    @ViewBuilder
    private func statusBadge(state: ModuleInstallState, estimatedMB: Int) -> some View {
        switch state {
        case .downloaded(let bytes):
            Text(ByteFormatter.format(UInt64(bytes)))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(SazzlePalette.creamGold)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(SazzlePalette.creamGold.opacity(0.15)))
        case .systemInstalled:
            Text("System (0 MB)")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(SazzlePalette.blush)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(SazzlePalette.blushFill))
        case .notInstalled:
            Text("~\(estimatedMB) MB")
                .font(.system(size: 10))
                .foregroundStyle(SazzlePalette.textSecondary)
        default:
            EmptyView()
        }
    }
}

// MARK: - On-Demand Module Prompt Overlay

public struct ModulePromptSheet: View {
    @ObservedObject public var moduleManager: ModuleManager
    public let prompt: PendingModulePrompt

    public init(moduleManager: ModuleManager, prompt: PendingModulePrompt) {
        self.moduleManager = moduleManager
        self.prompt = prompt
    }

    public var body: some View {
        let spec = ModuleCatalog.spec(prompt.moduleId)
        let state = moduleManager.states[prompt.moduleId] ?? .notInstalled

        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 10) {
                VorssaintIconTile("arrow.down.circle.fill", tint: SazzlePalette.rosePink)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(prompt.actionLabel) requires \(spec.name)")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(SazzlePalette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Download ~\(spec.estimatedMB) MB once? You can remove it anytime in Settings.")
                        .font(.system(size: 11))
                        .foregroundStyle(SazzlePalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Text(spec.subtitle)
                .font(.system(size: 11))
                .foregroundStyle(SazzlePalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if case .downloading(let progress, let label) = state {
                VStack(alignment: .leading, spacing: 5) {
                    ProgressView(value: progress).tint(SazzlePalette.rosePink)
                    Text(label)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(SazzlePalette.creamGold)
                }
            } else if case .error(let msg) = state {
                Text(msg)
                    .font(.system(size: 11))
                    .foregroundStyle(SazzlePalette.rosePink)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Button("Cancel") {
                    prompt.completion(false)
                }
                .controlSize(.small)

                Spacer()

                Button("Download & Run") {
                    Task {
                        let ok = await moduleManager.download(prompt.moduleId)
                        if ok {
                            prompt.completion(true)
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(SazzlePalette.rosePink)
                .controlSize(.small)
                .disabled({
                    if case .downloading = state { return true }
                    return false
                }())
            }

            if prompt.allowFallback, let note = spec.fallbackNote {
                Button {
                    moduleManager.activePrompt?.didChooseFallback = true
                    prompt.completion(true)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 10))
                        Text(note)
                            .lineLimit(1)
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(SazzlePalette.creamGold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(SazzlePalette.creamGold.opacity(0.28), lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .frame(width: 408)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(SazzlePalette.obsidianBg.opacity(0.97))
        )
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(SazzlePalette.blushBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.42), radius: 14, y: 5)
        .preferredColorScheme(.dark)
    }
}

// MARK: - Password & Watermark Prompts

public struct PasswordPromptSheet: View {
    public let state: PasswordPromptState
    public let onSubmit: (String) -> Void
    public let onCancel: () -> Void

    @State private var pwd: String = ""
    @State private var confirm: String = ""

    public init(state: PasswordPromptState, onSubmit: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.state = state
        self.onSubmit = onSubmit
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(state.isUnlocking ? "Archive Password" : "Lock Archive (AES-256)")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(SazzlePalette.textPrimary)
            if let err = state.errorMessage {
                Text(err).font(.system(size: 11)).foregroundStyle(SazzlePalette.rosePink)
            }
            SecureField("Password (min 4 chars)", text: $pwd)
                .textFieldStyle(.roundedBorder)
            if !state.isUnlocking {
                SecureField("Confirm password", text: $confirm)
                    .textFieldStyle(.roundedBorder)
            }
            HStack {
                Button("Cancel", action: onCancel).controlSize(.small)
                Spacer()
                Button(state.isUnlocking ? "Unlock" : "Lock") {
                    onSubmit(pwd)
                }
                .buttonStyle(.borderedProminent)
                .tint(SazzlePalette.rosePink)
                .controlSize(.small)
                .disabled(pwd.count < 4 || (!state.isUnlocking && pwd != confirm))
            }
        }
        .padding(16)
        .frame(width: 280)
        .background(SazzlePalette.obsidianBg.opacity(0.95))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(SazzlePalette.blushBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 14)
        .preferredColorScheme(.dark)
    }
}

public struct WatermarkPromptSheet: View {
    public let onSubmit: (String) -> Void
    public let onCancel: () -> Void

    @State private var text: String = "CONFIDENTIAL"

    public init(onSubmit: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.onSubmit = onSubmit
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PDF Watermark Text")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(SazzlePalette.textPrimary)
            TextField("CONFIDENTIAL, DRAFT…", text: $text)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Cancel", action: onCancel).controlSize(.small)
                Spacer()
                Button("Apply") { onSubmit(text) }
                    .buttonStyle(.borderedProminent)
                    .tint(SazzlePalette.rosePink)
                    .controlSize(.small)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 280)
        .background(SazzlePalette.obsidianBg.opacity(0.95))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(SazzlePalette.blushBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 14)
        .preferredColorScheme(.dark)
    }
}

// MARK: - Toast Bubble View

public struct ToastBubbleView: View {
    public let payload: ToastPayload
    public let onReveal: (String) -> Void
    public let onClose: () -> Void

    public init(payload: ToastPayload, onReveal: @escaping (String) -> Void, onClose: @escaping () -> Void) {
        self.payload = payload
        self.onReveal = onReveal
        self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(payload.tone == .error ? SazzlePalette.rosePink : SazzlePalette.creamGold)
                    .frame(width: 8, height: 8)
                Text(payload.title)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(SazzlePalette.textPrimary)
                Spacer()
                Button("×", action: onClose)
                    .buttonStyle(.borderless)
                    .foregroundStyle(SazzlePalette.textSecondary)
                    .font(.system(size: 14, weight: .semibold))
            }

            if let headline = payload.headline {
                HStack {
                    Text(headline)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(SazzlePalette.textPrimary)
                    if let stat = payload.stat {
                        Text(stat)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(SazzlePalette.creamGold)
                    }
                }
            }

            if !payload.lines.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(payload.lines) { line in
                        Text((line.label.map { "\($0): " } ?? "") + line.text)
                            .font(.system(size: 11))
                            .foregroundStyle(SazzlePalette.textSecondary)
                    }
                    if payload.moreCount > 0 {
                        Text("+\(payload.moreCount) more").font(.system(size: 10.5)).foregroundStyle(SazzlePalette.textSecondary)
                    }
                }
            }

            if !payload.gains.isEmpty || !payload.risks.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    if !payload.gains.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("GAINS").font(.system(size: 9.5, weight: .bold)).foregroundStyle(SazzlePalette.creamGold)
                            ForEach(payload.gains, id: \.self) { g in
                                Text(g).font(.system(size: 10.5)).foregroundStyle(SazzlePalette.textPrimary)
                            }
                        }
                    }
                    if !payload.risks.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("NOTES").font(.system(size: 9.5, weight: .bold)).foregroundStyle(SazzlePalette.textSecondary)
                            ForEach(payload.risks, id: \.self) { r in
                                Text(r).font(.system(size: 10.5)).foregroundStyle(SazzlePalette.textSecondary)
                            }
                        }
                    }
                }
            }

            if payload.footer != nil || !payload.outputs.isEmpty {
                HStack {
                    if let footer = payload.footer {
                        Text(footer).font(.system(size: 10.5)).foregroundStyle(SazzlePalette.textSecondary)
                    }
                    Spacer()
                    if let first = payload.outputs.first {
                        Button("Show in Finder") { onReveal(first) }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(SazzlePalette.activeGradient))
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 288)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(SazzlePalette.obsidianBg.opacity(0.95))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(payload.tone == .error ? SazzlePalette.rosePink.opacity(0.55) : SazzlePalette.blushBorder, lineWidth: 1)
                )
        )
        .shadow(color: .black.opacity(0.36), radius: 14, y: 4)
        .preferredColorScheme(.dark)
    }
}
