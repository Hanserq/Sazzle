import SwiftUI

public struct OrbStageView: View {
    @ObservedObject public var vm: OrbViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isCoreHovered = false

    public init(vm: OrbViewModel) {
        self.vm = vm
    }

    public var body: some View {
        let tokens = vm.settingsStore.stored.look.tokens
        let open = vm.isRingOpen
        let ring = vm.currentRing
        let coreText = vm.currentCoreText
        let busy = !open && vm.status?.tone == .busy
        let stageCenter = CGPoint(x: RingGeometry.stageSize / 2, y: RingGeometry.stageSize / 2)

        ZStack {
            // Radial Slice Ring (strictly centered at stageCenter)
            if open {
                ZStack {
                    ForEach(Array(ring.items.enumerated()), id: \.element.id) { index, item in
                        let hovered = vm.hoveredId == item.id
                        let back = item.id == "back"
                        let accent = back ? Color.mint : tokens.accentColor
                        let isPreset = vm.activePreset == item.id
                        let pop = hovered ? RingGeometry.hoverPop : 0
                        let mid = ring.angle(at: index)
                        let tx = CGFloat(cos(mid)) * pop
                        let ty = CGFloat(sin(mid)) * pop
                        let subText = subLabel(for: item)
                        let sliceShape = RingLayout.segmentPath(ring: ring, index: index, center: stageCenter)

                        ZStack {
                            sliceShape
                                .fill(sliceFill(back: back, hovered: hovered, preset: isPreset, disabled: item.disabled, tokens: tokens))

                            if !hovered && !item.disabled {
                                sliceShape
                                    .fill(
                                        RadialGradient(
                                            gradient: Gradient(stops: [
                                                .init(color: Color.black.opacity(0.05), location: 0.0),
                                                .init(color: Color.black.opacity(0.34), location: 0.50),
                                                .init(color: Color.black.opacity(0.08), location: 1.0),
                                            ]),
                                            center: .center,
                                            startRadius: RingGeometry.ringInner,
                                            endRadius: RingGeometry.ringOuter
                                        )
                                    )
                            }

                            sliceShape
                                .stroke(
                                    hovered ? accent : (back ? .mint.opacity(0.8) : Color.white.opacity(item.disabled ? 0.12 : 0.30)),
                                    lineWidth: hovered ? 1.5 : 0.9
                                )
                                .shadow(color: hovered ? (back ? .mint.opacity(0.5) : tokens.accentGlowColor) : .clear, radius: hovered ? 8 : 0)

                            VStack(spacing: 1) {
                                if back {
                                    Image(systemName: "arrow.uturn.backward")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(hovered ? Color.black : Color.mint)
                                        .accessibilityHidden(true)
                                }
                                Text(item.label)
                                    .font(.system(size: item.label.count > 7 ? 9.5 : 11, weight: .semibold))
                                    .foregroundStyle(hovered ? (back ? Color.black : tokens.accentTextColor) : Color.white.opacity(item.disabled ? 0.35 : 0.96))
                                    .lineLimit(1)
                                    .shadow(color: hovered ? .clear : Color.black.opacity(0.45), radius: 2, y: 1)
                                if !back, let subText {
                                    Text(subText)
                                        .font(.system(size: 8.5, weight: .medium))
                                        .foregroundStyle(hovered ? tokens.accentTextColor.opacity(0.85) : Color.white.opacity(item.disabled ? 0.25 : 0.78))
                                        .lineLimit(1)
                                        .shadow(color: hovered ? .clear : Color.black.opacity(0.4), radius: 1.5, y: 0.5)
                                }
                            }
                            .position(
                                x: stageCenter.x + CGFloat(cos(mid)) * RingGeometry.labelRadius,
                                y: stageCenter.y + CGFloat(sin(mid)) * RingGeometry.labelRadius
                            )
                        }
                        .frame(width: RingGeometry.stageSize, height: RingGeometry.stageSize)
                        .offset(x: tx, y: ty)
                        .animation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.78), value: hovered)
                    }
                }
                .frame(width: RingGeometry.stageSize, height: RingGeometry.stageSize)
                .transition(.scale(scale: 0.72, anchor: .center).combined(with: .opacity))
            }

            // Center Core Disc (transparent tint + specular rim matching native NSGlassEffectView underneath)
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            gradient: Gradient(colors: [
                                Color.white.opacity(0.10),
                                Color.clear,
                                Color.white.opacity(0.06),
                            ]),
                            center: UnitPoint(x: 0.32, y: 0.16),
                            startRadius: 4,
                            endRadius: RingGeometry.coreSize / 2
                        )
                    )
                    .background(
                        Circle().fill(tokens.tintColor.opacity(open ? 0.45 : 0.28))
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                coreRim(tokens: tokens, busy: busy),
                                lineWidth: 1.25
                            )
                    )

                if busy, let progress = vm.status?.progress {
                    Circle()
                        .trim(from: 0, to: CGFloat(min(max(progress, 0.04), 1.0)))
                        .stroke(tokens.accentColor, style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(5)
                        .animation(.linear(duration: 0.15), value: progress)
                }

                VStack(spacing: 3) {
                    Text(coreText.title)
                        .font(.system(size: coreText.title.count > 12 ? 12 : 14, weight: .bold))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .shadow(color: Color.black.opacity(0.35), radius: 2, y: 1)

                    Text(coreText.hint)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.82))
                        .lineLimit(2)
                        .minimumScaleFactor(0.82)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 92)
                        .shadow(color: Color.black.opacity(0.3), radius: 1.5, y: 0.5)

                    if busy {
                        Button {
                            vm.cancelActiveConversion()
                        } label: {
                            Text("Cancel")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.white.opacity(0.18)))
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                    } else if let badge = coreText.badge {
                        if !open && badge == "Customize" {
                            Button {
                                vm.toggleWorkshop(true)
                            } label: {
                                Text(badge)
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(tokens.accentColor)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.white.opacity(0.14)))
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)
                        } else {
                            Text(badge)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(tokens.accentColor)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.white.opacity(0.12)))
                                .lineLimit(1)
                        }
                    }
                }
                .padding(.horizontal, 8)
            }
            .frame(width: RingGeometry.coreSize, height: RingGeometry.coreSize)
            .scaleEffect(open ? RingGeometry.coreOpenScale : 1.0, anchor: .center)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78), value: open)
            .overlay(alignment: .center) {
                if !open && !vm.isSidePanelOpen && isCoreHovered {
                    Button {
                        vm.onHideOrb?()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(width: 20, height: 20)
                            .background(
                                Circle()
                                    .fill(Color.black.opacity(0.55))
                                    .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.75))
                            )
                    }
                    .buttonStyle(.plain)
                    .help("Hide Orb (Esc)")
                    .offset(x: 42, y: -42)
                    .transition(.opacity)
                }
            }
            .onHover { hovering in
                withAnimation(.easeInOut(duration: 0.14)) {
                    isCoreHovered = hovering
                }
            }
            .onTapGesture {
                if !open && !vm.isSidePanelOpen {
                    if let first = vm.status?.outputs.first {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: first)])
                    }
                }
            }
            .contextMenu {
                Button("Hide Orb (Esc)") { vm.onHideOrb?() }
                Button(vm.settingsStore.stored.keepOrbVisible ? "Auto-Hide When Idle" : "Keep Orb on Screen") {
                    vm.settingsStore.setKeepOrbVisible(!vm.settingsStore.stored.keepOrbVisible)
                    vm.onRefreshMenu?()
                }
                Divider()
                Button("Ring Workshop…") { vm.toggleWorkshop(true) }
                Button("Settings & Modules…") { vm.onOpenSettings?() }
                if let first = vm.status?.outputs.first {
                    Button("Show Last Output in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: first)])
                    }
                }
                Divider()
                Button("Quit Sazzle") { NSApp.terminate(nil) }
            }
        }
        .frame(width: RingGeometry.stageSize, height: RingGeometry.stageSize)
        .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.80), value: open)
        .simultaneousGesture(
            SpatialTapGesture()
                .onEnded { value in
                    if vm.pickingPaths != nil {
                        vm.handleStageClick(at: value.location)
                    }
                }
        )
    }

    private func subLabel(for item: RingItem) -> String? {
        if RingLayout.compressLevels.contains(item.id), let est = vm.estimates[item.id], let after = est.after {
            let prefix = est.approximate ? "≈ " : ""
            return "\(prefix)\(ByteFormatter.format(after))"
        }
        return item.sub
    }

    private func sliceFill(back: Bool, hovered: Bool, preset: Bool, disabled: Bool, tokens: ThemeTokens) -> Color {
        if disabled { return Color.white.opacity(0.04) }
        if back { return hovered ? .mint : Color(red: 0.02, green: 0.40, blue: 0.40).opacity(0.94) }
        if hovered { return tokens.accentColor }
        if preset { return tokens.accentSecondaryColor.opacity(0.45) }
        return tokens.frostColor.opacity(0.65)
    }

    private func coreRim(tokens: ThemeTokens, busy: Bool) -> AnyShapeStyle {
        if busy { return AnyShapeStyle(tokens.accentColor.opacity(0.65)) }
        switch vm.status?.tone {
        case .ok: return AnyShapeStyle(Color.green.opacity(0.8))
        case .error: return AnyShapeStyle(Color.red.opacity(0.85))
        default:
            return AnyShapeStyle(
                AngularGradient(
                    gradient: Gradient(stops: [
                        .init(color: Color.white.opacity(0.75), location: 0.0),
                        .init(color: Color.white.opacity(0.16), location: 0.25),
                        .init(color: Color.white.opacity(0.45), location: 0.5),
                        .init(color: Color.white.opacity(0.16), location: 0.75),
                        .init(color: Color.white.opacity(0.75), location: 1.0),
                    ]),
                    center: .center,
                    angle: .degrees(-135)
                )
            )
        }
    }
}
