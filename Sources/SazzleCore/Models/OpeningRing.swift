import Foundation

public enum OpeningRing {
    public static func resolve(paths: [String], workspace: WorkspaceConfig) -> RingId {
        guard workspace.mode == .rooms else { return .custom }
        // Start at a customized lobby so its shortcuts stay immediately accessible.
        guard !paths.isEmpty, !customized(.category, in: workspace) else { return .category }

        var kinds = Set<RingId>()
        for path in paths {
            kinds.insert(destination(URL(fileURLWithPath: path, isDirectory: false)))
            if kinds.count > 2 { return .files }
        }

        if kinds == [.photo, .officePdf] || (kinds == [.officePdf] && paths.count > 1) {
            return .office // PDF merge
        }
        guard kinds.count == 1, let kind = kinds.first else { return .files }

        let parent: RingId
        let child: RingId
        switch kind {
        case .photo where paths.count > 1:
            parent = .photo
            child = .photoTools
        case .officePdf, .officeData:
            parent = .office
            child = kind
        case .filesFonts:
            parent = .files
            child = kind
        case .videoTranscribe:
            parent = .video
            child = kind
        default:
            return kind
        }
        return customized(parent, in: workspace) ? parent : child
    }

    // A temporary set of shortcuts. Workshop rings remain available unchanged.
    static func batchRing(paths: [String], opening: RingId, workspace: WorkspaceConfig) -> Ring? {
        guard paths.count > 1, workspace.mode == .rooms,
              !customized(.category, in: workspace), !customized(opening, in: workspace) else { return nil }
        var items: [RingItem] = []
        switch opening {
        case .photoTools:
            items = [
                RingItem(id: "nobg", label: "Remove", sub: "BG · all"),
                RingItem(id: "cmp-auto", label: "Compress", sub: "each"),
                RingItem(id: "png", label: "PNG", sub: "each"),
                RingItem(id: "jpg", label: "JPG", sub: "each"),
                RingItem(id: "gif-anim", label: "GIF", sub: "animated"),
                RingItem(id: "pdf", label: "PDF", sub: "merge"),
                RingItem(id: "photo-tools-nav", label: "Tools", nav: .photoTools)
            ]
        case .office where paths.allSatisfy({ path in
            let url = URL(fileURLWithPath: path, isDirectory: false)
            return PDFEngine.isPDF(url) || ImageEngine.isImageFile(url)
        }):
            items = [RingItem(id: "pdf", label: "PDF", sub: "merge"),
                     RingItem(id: "cat-office", label: "Office", nav: .office)]
        case .files, .category:
            if paths.allSatisfy({ ArchiveEngine.isArchiveFile(URL(fileURLWithPath: $0, isDirectory: false)) }) {
                return nil
            }
        default:
            return nil
        }
        items += [RingItem(id: "zip", label: "ZIP", sub: "all"),
                  RingItem(id: "copy-folder", label: "Folder", sub: "copy all")]
        if opening != .photoTools {
            items += [RingItem(id: "zip-lock", label: "Lock ZIP", sub: "password"),
                      RingItem(id: "tar-gz", label: "TAR.GZ"),
                      RingItem(id: "7z", label: "7Z"),
                      RingItem(id: "files-more-nav", label: "More", nav: .filesMore)]
        }
        items.append(RingItem(id: "back", label: "Back", nav: opening == .photoTools ? .photo : .category))
        return Ring(id: .batch, items: items)
    }

    private static func customized(_ ring: RingId, in workspace: WorkspaceConfig) -> Bool {
        guard let slots = workspace.roomSlots[ring.rawValue], !slots.isEmpty else { return false }
        return !WorkshopCatalog.isDefaultLayout(ringId: ring, slots: slots, aiSupported: true)
            && !WorkshopCatalog.isDefaultLayout(ringId: ring, slots: slots, aiSupported: false)
    }

    private static func destination(_ url: URL) -> RingId {
        if ImageEngine.isImageFile(url) { return .photo }
        if MediaEngine.isVideoFile(url) { return .video }
        if MediaEngine.isAudioFile(url) { return .music }
        if PDFEngine.isPDF(url) { return .officePdf }
        if OfficeDataEngine.isTabularInput(url) { return .officeData }
        if OfficeDataEngine.isExtraInput(url) { return .office }
        if FontEngine.isFontFile(url) { return .filesFonts }
        if TranscribeSubtitleEngine.isSubtitleFile(url) { return .videoTranscribe }
        if ArchiveEngine.isArchiveFile(url) { return .files }
        return .category
    }
}
