import SwiftUI

/// Tackpad/Vorssaint-inspired obsidian & rose-gold Ring Workshop for customizing workspaces, radial slices, and wheel looks.
public struct WorkshopPanelView: View {
    @ObservedObject public var vm: OrbViewModel
    @State private var selectedCategory: CatalogCategory = .all
    @State private var searchText: String = ""
    @State private var newProfileName: String = ""
    @State private var showingNewProfile = false

    public init(vm: OrbViewModel) {
        self.vm = vm
    }

    private var activeWorkspace: WorkspaceConfig {
        vm.settingsStore.activeWorkspace
    }

    private var editingRing: RingId {
        activeWorkspace.mode == .direct ? .custom : vm.workshopEditingRing
    }

    private var currentSlots: [String] {
        WorkshopCatalog.slots(for: activeWorkspace, ringId: editingRing, aiSupported: vm.summaryEngine.isAvailable)
    }

    private var filteredCatalog: [CatalogEntry] {
        WorkshopCatalog.entries.filter { entry in
            let catMatch = selectedCategory == .all || entry.category == selectedCategory
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let txtMatch = q.isEmpty || entry.label.lowercased().contains(q) || entry.title.lowercased().contains(q) || entry.id.lowercased().contains(q)
            return catMatch && txtMatch
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().background(Color.white.opacity(0.08))

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    profileAndModeCard
                    activeSlicesCard
                    catalogBrowserCard
                    ringLookCard
                }
                .padding(16)
            }
        }
        .background(
            ZStack {
                SazzlePalette.obsidianBg
                RadialGradient(
                    colors: [SazzlePalette.rosePink.opacity(0.11), SazzlePalette.creamGold.opacity(0.05), .clear],
                    center: .topTrailing,
                    startRadius: 10,
                    endRadius: 360
                )
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [SazzlePalette.blush.opacity(0.35), Color.white.opacity(0.08), SazzlePalette.creamGold.opacity(0.24)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .preferredColorScheme(.dark)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            VorssaintIconTile("circle.grid.cross.fill", tint: SazzlePalette.rosePink)

            VStack(alignment: .leading, spacing: 1) {
                Text("Ring Workshop")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(SazzlePalette.textPrimary)
                Text("Customize slices, profiles & radial glass theme")
                    .font(.system(size: 10.5))
                    .foregroundStyle(SazzlePalette.textSecondary)
            }

            Spacer()

            HStack(spacing: 3) {
                ForEach(["S", "M", "L"], id: \.self) { sz in
                    let on = vm.panelSizePreset == sz
                    Button(sz) { vm.setPanelSizePreset(sz) }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(on ? .white : SazzlePalette.textSecondary)
                        .frame(width: 24, height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(on ? AnyShapeStyle(SazzlePalette.activeGradient) : AnyShapeStyle(Color.clear))
                        )
                }
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06)))

            Button {
                vm.onOpenSettings?()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "gearshape")
                    Text("Settings")
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(SazzlePalette.blush)
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(SazzlePalette.cardBg)
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SazzlePalette.cardBorder, lineWidth: 1))
                )
            }
            .buttonStyle(.plain)

            Button("Done") {
                vm.toggleWorkshop(false)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 5.5)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(SazzlePalette.activeGradient))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(SazzlePalette.sidebarBg.opacity(0.95))
    }

    // MARK: - Profile & Mode Card

    private var profileAndModeCard: some View {
        VorssaintSectionCard {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text("WORKSPACE PROFILES")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(SazzlePalette.textSecondary)
                    Spacer()
                    Button {
                        newProfileName = ""
                        showingNewProfile.toggle()
                    } label: {
                        Text("+ New Profile")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(SazzlePalette.creamGold)
                    }
                    .buttonStyle(.plain)

                    if !activeWorkspace.builtin {
                        Button("Delete") {
                            vm.settingsStore.deleteWorkspace(activeWorkspace.id)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(SazzlePalette.rosePink)
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.leading, 8)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(vm.settingsStore.workspaces.workspaces) { ws in
                            let on = ws.id == activeWorkspace.id
                            Button {
                                vm.settingsStore.selectWorkspace(ws.id)
                            } label: {
                                Text(ws.name)
                                    .font(.system(size: 11.5, weight: on ? .bold : .medium))
                                    .foregroundStyle(on ? .white : SazzlePalette.textSecondary)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5.5)
                                    .background(
                                        Capsule()
                                            .fill(on ? AnyShapeStyle(SazzlePalette.activeGradient) : AnyShapeStyle(Color.white.opacity(0.06)))
                                            .overlay(Capsule().strokeBorder(on ? Color.clear : Color.white.opacity(0.08), lineWidth: 1))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if showingNewProfile {
                    HStack(spacing: 8) {
                        TextField("Profile name (e.g. Design, Archive)", text: $newProfileName)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .foregroundStyle(SazzlePalette.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.07)))
                        Button("Create") {
                            vm.settingsStore.createWorkspace(name: newProfileName)
                            showingNewProfile = false
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(SazzlePalette.activeGradient))
                        Button("Cancel") { showingNewProfile = false }
                            .buttonStyle(.plain)
                            .font(.system(size: 11))
                            .foregroundStyle(SazzlePalette.textSecondary)
                    }
                }

                Divider().background(Color.white.opacity(0.07))

                HStack(spacing: 10) {
                    HStack(spacing: 3) {
                        modeChip("All Rooms", active: activeWorkspace.mode == .rooms) {
                            vm.settingsStore.setWorkspaceMode(.rooms)
                        }
                        modeChip("Direct 1-Click Ring", active: activeWorkspace.mode == .direct) {
                            vm.settingsStore.setWorkspaceMode(.direct)
                        }
                    }
                    .padding(3)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.06)))

                    Spacer()

                    if activeWorkspace.mode == .rooms {
                        Picker("Editing Ring", selection: $vm.workshopEditingRing) {
                            ForEach(WorkshopCatalog.editableRings, id: \.id) { item in
                                Text(item.label).tag(item.id)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 190)
                    }
                }
            }
            .padding(13)
        }
    }

    // MARK: - Active Slices Card

    private var activeSlicesCard: some View {
        VorssaintSectionCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("ACTIVE RADIAL SLICES (\(currentSlots.count)/\(WorkshopCatalog.maxSlots))")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(SazzlePalette.textSecondary)
                    Spacer()
                    if !WorkshopCatalog.isDefaultLayout(ringId: editingRing, slots: currentSlots, aiSupported: vm.summaryEngine.isAvailable) {
                        Button("Reset Default") {
                            vm.settingsStore.resetRing(editingRing, aiSupported: vm.summaryEngine.isAvailable)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(SazzlePalette.creamGold)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(currentSlots.enumerated()), id: \.offset) { idx, id in
                            let label = WorkshopCatalog.entryMap[id]?.label ?? RingLayout.labelOf(id) ?? id
                            HStack(spacing: 5) {
                                Text("\(idx + 1)")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(SazzlePalette.creamGold)
                                    .frame(width: 15, height: 15)
                                    .background(Circle().fill(SazzlePalette.creamGold.opacity(0.14)))
                                if idx > 0 {
                                    Button("‹") { moveSlot(from: idx, delta: -1) }
                                        .buttonStyle(.plain)
                                        .foregroundStyle(SazzlePalette.textSecondary)
                                }
                                Text(label)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(SazzlePalette.textPrimary)
                                if idx < currentSlots.count - 1 {
                                    Button("›") { moveSlot(from: idx, delta: 1) }
                                        .buttonStyle(.plain)
                                        .foregroundStyle(SazzlePalette.textSecondary)
                                }
                                if currentSlots.count > WorkshopCatalog.minSlots {
                                    Button("×") { removeSlot(at: idx) }
                                        .buttonStyle(.plain)
                                        .foregroundStyle(SazzlePalette.blush)
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5.5)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.white.opacity(0.06))
                                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SazzlePalette.cardBorder, lineWidth: 1))
                            )
                        }
                    }
                }
            }
            .padding(13)
        }
    }

    // MARK: - Catalog Browser Card

    private var catalogBrowserCard: some View {
        VorssaintSectionCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("FORMAT & TOOL CATALOG (\(filteredCatalog.count))")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(SazzlePalette.textSecondary)
                    Spacer()
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(SazzlePalette.textSecondary)
                        TextField("Search formats & tools…", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                            .foregroundStyle(SazzlePalette.textPrimary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .frame(width: 210)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.07))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.09), lineWidth: 1))
                    )
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(CatalogCategory.allCases) { cat in
                            let on = selectedCategory == cat
                            Button(cat.label) { selectedCategory = cat }
                                .buttonStyle(.plain)
                                .font(.system(size: 10.5, weight: on ? .bold : .medium))
                                .foregroundStyle(on ? .white : SazzlePalette.textSecondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4.5)
                                .background(
                                    Capsule()
                                        .fill(on ? AnyShapeStyle(SazzlePalette.activeGradient) : AnyShapeStyle(Color.white.opacity(0.06)))
                                )
                        }
                    }
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), spacing: 7)], spacing: 7) {
                    ForEach(filteredCatalog) { entry in
                        let active = currentSlots.contains(entry.id)
                        Button {
                            toggleSlot(entry.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 2.5) {
                                HStack {
                                    Text(entry.label)
                                        .font(.system(size: 11.5, weight: .bold))
                                        .foregroundStyle(active ? SazzlePalette.blush : SazzlePalette.textPrimary)
                                    Spacer()
                                    if active {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 11))
                                            .foregroundStyle(SazzlePalette.rosePink)
                                    }
                                }
                                Text(entry.sub ?? entry.title)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(SazzlePalette.textSecondary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(active ? SazzlePalette.blushFill : Color.white.opacity(0.04))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .strokeBorder(active ? SazzlePalette.rosePink.opacity(0.55) : Color.white.opacity(0.07), lineWidth: 1)
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                        .help(entry.title)
                    }
                }
            }
            .padding(13)
        }
    }

    // MARK: - Ring Look Card

    private var ringLookCard: some View {
        VorssaintSectionCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("RING GLASS & ACCENT LOOK")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(SazzlePalette.textSecondary)

                let look = vm.settingsStore.stored.look
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(RingThemeCatalog.all) { theme in
                            let tokens = ThemeTokens(hues: theme.hues, frost: look.frost, darkness: look.darkness)
                            let selected = look.themeId == theme.id
                            Button {
                                var next = look
                                next.themeId = theme.id
                                vm.settingsStore.updateLook(next)
                            } label: {
                                VStack(spacing: 4) {
                                    Circle()
                                        .fill(tokens.tintColor)
                                        .overlay(Circle().stroke(tokens.accentColor, lineWidth: selected ? 2.5 : 1))
                                        .frame(width: 28, height: 28)
                                    Text(theme.name)
                                        .font(.system(size: 10, weight: selected ? .bold : .regular))
                                        .foregroundStyle(selected ? SazzlePalette.rosePink : SazzlePalette.textSecondary)
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(selected ? Color.white.opacity(0.07) : .clear)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                HStack(spacing: 16) {
                    HStack {
                        Text("Frost").font(.system(size: 11, weight: .semibold)).foregroundStyle(SazzlePalette.textSecondary).frame(width: 44, alignment: .leading)
                        Slider(value: Binding(
                            get: { vm.settingsStore.stored.look.frost },
                            set: { var n = vm.settingsStore.stored.look; n.frost = $0; vm.settingsStore.updateLook(n) }
                        ), in: 0.05...0.7)
                        .tint(SazzlePalette.rosePink)
                    }
                    HStack {
                        Text("Shade").font(.system(size: 11, weight: .semibold)).foregroundStyle(SazzlePalette.textSecondary).frame(width: 44, alignment: .leading)
                        Slider(value: Binding(
                            get: { vm.settingsStore.stored.look.darkness },
                            set: { var n = vm.settingsStore.stored.look; n.darkness = $0; vm.settingsStore.updateLook(n) }
                        ), in: 0.1...0.85)
                        .tint(SazzlePalette.creamGold)
                    }
                }
            }
            .padding(13)
        }
    }

    private func modeChip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: active ? .bold : .medium))
            .foregroundStyle(active ? .white : SazzlePalette.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(active ? AnyShapeStyle(SazzlePalette.activeGradient) : AnyShapeStyle(Color.clear))
            )
    }

    private func toggleSlot(_ id: String) {
        var slots = currentSlots
        if let idx = slots.firstIndex(of: id) {
            guard slots.count > WorkshopCatalog.minSlots else { return }
            slots.remove(at: idx)
        } else {
            guard slots.count < WorkshopCatalog.maxSlots else { return }
            slots.append(id)
        }
        vm.settingsStore.updateSlots(ringId: editingRing, slots: slots)
    }

    private func removeSlot(at index: Int) {
        var slots = currentSlots
        guard slots.count > WorkshopCatalog.minSlots, slots.indices.contains(index) else { return }
        slots.remove(at: index)
        vm.settingsStore.updateSlots(ringId: editingRing, slots: slots)
    }

    private func moveSlot(from index: Int, delta: Int) {
        var slots = currentSlots
        let dest = index + delta
        guard slots.indices.contains(index), slots.indices.contains(dest) else { return }
        slots.swapAt(index, dest)
        vm.settingsStore.updateSlots(ringId: editingRing, slots: slots)
    }
}
