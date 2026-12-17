import SwiftUI

public struct MainStageRootView: View {
    @ObservedObject public var vm: OrbViewModel

    public init(vm: OrbViewModel) {
        self.vm = vm
    }

    public var body: some View {
        let stageAlignment: Alignment = vm.isSidePanelOpen
            ? (vm.panelPlacementSide == .leading ? .topTrailing : .topLeading)
            : .center

        ZStack(alignment: .center) {
            if vm.sidePanel.isEditor {
                sidePanelView
                    .transition(.identity)
            } else {
                HStack(alignment: .top, spacing: 14) {
                    if vm.isSidePanelOpen && vm.panelPlacementSide == .leading {
                        sidePanelView
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    }

                    OrbStageView(vm: vm)
                        .frame(width: RingGeometry.stageSize, height: RingGeometry.stageSize)

                    if vm.isSidePanelOpen && vm.panelPlacementSide == .trailing {
                        sidePanelView
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: stageAlignment)
            }

            // Centered modal overlays without hard-edged square scrim over desktop wallpaper
            if let prompt = vm.moduleManager.activePrompt {
                ModulePromptSheet(moduleManager: vm.moduleManager, prompt: prompt)
                    .padding(14)
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
            } else if let pwd = vm.passwordPrompt {
                PasswordPromptSheet(
                    state: pwd,
                    onSubmit: { password in
                        vm.passwordPrompt = nil
                        vm.execute(paths: pwd.paths, target: pwd.target, toDownloads: pwd.toDownloads, preset: pwd.preset, password: password)
                    },
                    onCancel: {
                        vm.passwordPrompt = nil
                    }
                )
                .padding(14)
                .transition(.scale(scale: 0.94).combined(with: .opacity))
            } else if let wm = vm.watermarkPrompt {
                WatermarkPromptSheet(
                    onSubmit: { text in
                        vm.watermarkPrompt = nil
                        vm.execute(paths: wm.paths, target: "pdf-watermark", toDownloads: wm.toDownloads, preset: wm.preset, watermark: text)
                    },
                    onCancel: {
                        vm.watermarkPrompt = nil
                    }
                )
                .padding(14)
                .transition(.scale(scale: 0.94).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: vm.sidePanel)
        .animation(nil, value: vm.sidePanel.isEditor)
    }

    @ViewBuilder
    private var sidePanelView: some View {
        switch vm.sidePanel {
        case .none:
            EmptyView()
        case .workshop:
            WorkshopPanelView(vm: vm)
        case .editor(let path, let toDownloads):
            PhotoEditorView(vm: vm, path: path, toDownloads: toDownloads)
        case .pdfEditor(let path, let toDownloads):
            PDFStudioView(vm: vm, path: path, toDownloads: toDownloads).id(path)
        case .pages(let path):
            PDFPagesView(vm: vm, path: path)
        case .summary:
            SummaryPanelView(vm: vm)
        }
    }
}
