import SwiftUI

/// Everything a block row shows, and everything its actions depend on.
///
/// SwiftUI cannot compare closures, so a row counts as unchanged when these values are equal, and then it is not
/// updated at all. Anything new that a row reads must be added here, or the row can go stale.
nonisolated struct NativeEditorBlockRowInputs: Equatable {
    /// The view model that the row's actions change.
    let editorID: ObjectIdentifier
    let block: NativeEditorBlock
    /// Compared on its own, because two blocks are equal when only their selections differ.
    let selection: AttributedTextSelection
    /// The block's position on the page, which places collaborators' carets in nested content.
    let blockIndex: Int
    let textRestorationToken: UInt
    let isActive: Bool
    let focusRequestID: UUID?
    let retainsResponderDuringFocusHandoff: Bool
    let isSelected: Bool
    let isShowingControls: Bool
    /// Whether the page is in edit mode. The row's actions check it again, even while something else blocks editing.
    let isAuthoringEnabled: Bool
    let isReadOnly: Bool
    let typingInlineMarks: Set<NativeEditorInlineMark>
    let pageID: String
    let spaceID: String?
    let serverURLString: String?
    let remotePresenceSegments: [NativeEditorRemotePresenceSegment]
    let presenceProjection: NativeEditorRemotePresenceProjection
    let presenceScope: [NativeEditorRemotePresenceScope]
}

extension NativeEditorBlockRowInputs {
    init(
        block: NativeEditorBlock,
        blockIndex: Int,
        viewModel: NativeRichEditorViewModel,
        focusRequestID: UUID?,
        isAuthoringEnabled: Bool,
        isReadOnly: Bool,
        serverURLString: String?,
        presenceProjection: NativeEditorRemotePresenceProjection,
        presenceScope: [NativeEditorRemotePresenceScope]
    ) {
        self.init(
            editorID: ObjectIdentifier(viewModel),
            block: block,
            selection: block.selection,
            blockIndex: blockIndex,
            textRestorationToken: viewModel.textRestorationToken,
            isActive: viewModel.activeBlockID == block.id,
            focusRequestID: focusRequestID,
            retainsResponderDuringFocusHandoff: viewModel.activeBlockID != nil && viewModel.activeBlockID != block.id,
            isSelected: viewModel.selectedBlockID == block.id,
            isShowingControls: viewModel.visibleBlockControlsID == block.id,
            isAuthoringEnabled: isAuthoringEnabled,
            isReadOnly: isReadOnly,
            typingInlineMarks: viewModel.typingInlineMarks(for: block.id),
            pageID: viewModel.currentPageID,
            spaceID: viewModel.currentSpaceID,
            serverURLString: serverURLString,
            remotePresenceSegments: presenceProjection.segments(scope: presenceScope, blockIndex: blockIndex),
            presenceProjection: presenceProjection,
            presenceScope: presenceScope
        )
    }
}
