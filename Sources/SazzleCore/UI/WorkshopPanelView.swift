import SwiftUI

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
            // Header
            HStack(spacing: 8) {
                Text("Ring Workshop")
                    .font(.system(size: 14, weight: .bold))
                Spacer()
                HStack(spacing: 4) {
                    ForEach(["S", "M", "L"], id: \.self) { sz in
                        Button(sz) { vm.setPanelSizePreset(sz) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(vm.panelSizePreset == sz ? .accentColor : .secondary)
                    }
                }
                Button("Modules & Settings") {
                    vm.onOpenSettings?()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Done") {
                    vm.toggleWorkshop(false)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Workspace Picker
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("PROFILE")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("+ New Profile") {
                                newProfileName = ""
                                showingNewProfile = true
                            }
                            .buttonStyle(.borderless)
                            .font(.system(size: 11, weight: .medium))

                            if !activeWorkspace.builtin {
                                Button("Delete") {
                                    vm.settingsStore.deleteWorkspace(activeWorkspace.id)
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.red)
                                .font(.system(size: 11))
                            }
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(vm.settingsStore.workspaces.workspaces) { ws in
                                    Button(ws.name) {
                                        vm.settingsStore.selectWorkspace(ws.id)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .tint(ws.id == activeWorkspace.id ? .accentColor : .secondary)
                                }
                            }
                        }

                        if showingNewProfile {
                            HStack {
                                TextField("Profile name", text: $newProfileName)
                                    .textFieldStyle(.roundedBorder)
                                Button("Create") {
                                    vm.settingsStore.createWorkspace(name: newProfileName)
                                    showingNewProfile = false
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                Button("Cancel") { showingNewProfile = false }
                                    .controlSize(.small)
                            }
                        }
                    }

                    // Mode & Ring Selector
                    HStack(spacing: 10) {
                        Picker("Mode", selection: Binding(
                            get: { activeWorkspace.mode },
                            set: { vm.settingsStore.setWorkspaceMode($0) }
                        )) {
                            Text("All Rooms").tag(WorkspaceMode.rooms)
                            Text("Direct Ring").tag(WorkspaceMode.direct)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 210)

                        if activeWorkspace.mode == .rooms {
                            Picker("Ring", selection: $vm.workshopEditingRing) {
                                ForEach(WorkshopCatalog.editableRings, id: \.id) { item in
                                    Text(item.label).tag(item.id)
                                }
                            }
                            .frame(maxWidth: 220)
                        }
                        Spacer()
                    }

                    // Slot Workbench
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("ACTIVE SLICES (\(currentSlots.count)/\(WorkshopCatalog.maxSlots))")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if !WorkshopCatalog.isDefaultLayout(ringId: editingRing, slots: currentSlots, aiSupported: vm.summaryEngine.isAvailable) {
                                Button("Reset Ring") {
                                    vm.settingsStore.resetRing(editingRing, aiSupported: vm.summaryEngine.isAvailable)
                                }
                                .buttonStyle(.borderless)
                                .font(.system(size: 11))
                            }
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(Array(currentSlots.enumerated()), id: \.offset) { idx, id in
                                    let label = WorkshopCatalog.entryMap[id]?.label ?? RingLayout.labelOf(id) ?? id
                                    HStack(spacing: 4) {
                                        if idx > 0 {
                                            Button("‹") { moveSlot(from: idx, delta: -1) }
                                                .buttonStyle(.borderless)
                                        }
                                        Text(label)
                                            .font(.system(size: 11, weight: .semibold))
                                        if idx < currentSlots.count - 1 {
                                            Button("›") { moveSlot(from: idx, delta: 1) }
                                                .buttonStyle(.borderless)
                                        }
                                        if currentSlots.count > WorkshopCatalog.minSlots {
                                            Button("×") { removeSlot(at: idx) }
                                                .buttonStyle(.borderless)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.08)))
                                }
                            }
                        }
                    }

                    // Catalog Browser
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("CATALOG")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            TextField("Search formats & tools…", text: $searchText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 200)
                                .controlSize(.small)
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) {
                                ForEach(CatalogCategory.allCases) { cat in
                                    Button(cat.label) { selectedCategory = cat }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        .tint(selectedCategory == cat ? .accentColor : .secondary)
                                }
                            }
                        }

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 106), spacing: 6)], spacing: 6) {
                            ForEach(filteredCatalog) { entry in
                                let active = currentSlots.contains(entry.id)
                                Button {
                                    toggleSlot(entry.id)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack {
                                            Text(entry.label)
                                                .font(.system(size: 11, weight: .semibold))
                                            Spacer()
                                            if active {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.system(size: 10))
                                                    .foregroundStyle(Color.accentColor)
                                            }
                                        }
                                        Text(entry.sub ?? entry.category.label)
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8)
                                            .fill(active ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05))
                                    )
                                }
                                .buttonStyle(.plain)
                                .help(entry.title)
                            }
                        }
                    }

                    // Ring Look
                    VStack(alignment: .leading, spacing: 8) {
                        Text("RING LOOK")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)

                        let look = vm.settingsStore.stored.look
                        HStack(spacing: 8) {
                            ForEach(RingThemeCatalog.all) { theme in
                                let tokens = ThemeTokens(hues: theme.hues, frost: look.frost, darkness: look.darkness)
                                Button {
                                    var next = look
                                    next.themeId = theme.id
                                    vm.settingsStore.updateLook(next)
                                } label: {
                                    VStack(spacing: 3) {
                                        Circle()
                                            .fill(tokens.tintColor)
                                            .overlay(Circle().stroke(tokens.accentColor, lineWidth: look.themeId == theme.id ? 2.5 : 1))
                                            .frame(width: 24, height: 24)
                                        Text(theme.name)
                                            .font(.system(size: 10))
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        HStack(spacing: 16) {
                            HStack {
                                Text("Frost").font(.system(size: 11)).frame(width: 48, alignment: .leading)
                                Slider(value: Binding(
                                    get: { vm.settingsStore.stored.look.frost },
                                    set: { var n = vm.settingsStore.stored.look; n.frost = $0; vm.settingsStore.updateLook(n) }
                                ), in: 0.05...0.7)
                            }
                            HStack {
                                Text("Shade").font(.system(size: 11)).frame(width: 48, alignment: .leading)
                                Slider(value: Binding(
                                    get: { vm.settingsStore.stored.look.darkness },
                                    set: { var n = vm.settingsStore.stored.look; n.darkness = $0; vm.settingsStore.updateLook(n) }
                                ), in: 0.1...0.85)
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.18), lineWidth: 1))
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
