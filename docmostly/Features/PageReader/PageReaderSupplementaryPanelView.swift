import SwiftUI

struct PageReaderSupplementaryPanelView: View {
    @Environment(AppState.self) private var appState
    @Bindable var viewModel: PageReaderViewModel

    let panel: PageReaderPanel
    let editorViewModel: NativeRichEditorViewModel
    let pageID: String
    let canEdit: Bool
    let hasPageRestriction: Bool
    let workspaceSharingDisabled: Bool
    let spaceSharingDisabled: Bool
    let publicShareURL: URL?
    let serverURLString: String
    let selectHeading: (PageReaderTableOfContentsItem) -> Void
    let focusedCommentID: String?
    let focusInlineComment: (String) -> Void
    let markInlineCommentResolved: (String, Bool) async -> Void
    let removeInlineComment: (String) async -> Void
    let loadSharingState: () async -> Void
    let setPublicSharing: (Bool) async -> Void
    let updateShareOptions: (Bool?, Bool?) async -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            #if os(macOS)
            // On iPhone and iPad the panel is a sheet with a title bar of its own.
            HStack {
                Text(panel.title)
                    .font(.headline)

                Spacer(minLength: 0)

                Button("Close", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
            }

            Divider()
            #endif

            switch panel {
            case .details:
                PageReaderDetailsPanelView(
                    viewModel: viewModel,
                    editorViewModel: editorViewModel,
                    pageID: pageID,
                    canEdit: canEdit
                )
            case .comments:
                PageReaderCommentsPanelView(
                    viewModel: viewModel,
                    pageID: pageID,
                    canComment: canComment,
                    focusedCommentID: focusedCommentID,
                    focusInlineComment: focusInlineComment,
                    markInlineCommentResolved: markInlineCommentResolved,
                    removeInlineComment: removeInlineComment
                )
            case .tableOfContents:
                PageReaderTableOfContentsPanelView(
                    editorViewModel: editorViewModel,
                    select: selectHeading
                )
            case .attachments:
                AttachmentLinksView(
                    links: viewModel.attachmentLinks,
                    serverURLString: serverURLString,
                    showsEmptyState: true
                )
            case .sharing:
                PageSharingPanelView(
                    viewModel: viewModel,
                    pageID: pageID,
                    canEdit: canEdit,
                    hasPageRestriction: hasPageRestriction,
                    workspaceSharingDisabled: workspaceSharingDisabled,
                    spaceSharingDisabled: spaceSharingDisabled,
                    publicShareURL: publicShareURL,
                    loadSharingState: loadSharingState,
                    setPublicSharing: setPublicSharing,
                    updateShareOptions: updateShareOptions
                )
            }
        }
        .padding()
        .frame(minWidth: 280, idealWidth: 340, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var canComment: Bool {
        let allowViewerComments = appState.spaces
            .first { $0.id == editorViewModel.currentSpaceID }?
            .settings?.comments?.allowViewerComments == true
        return CommentPermissionPolicy.canCreate(
            pageCanEdit: canEdit,
            allowViewerComments: allowViewerComments
        )
    }
}
