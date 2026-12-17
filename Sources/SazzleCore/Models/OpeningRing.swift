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
