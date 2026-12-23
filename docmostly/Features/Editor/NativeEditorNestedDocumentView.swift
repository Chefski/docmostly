import SwiftUI

struct NativeEditorNestedDocumentView: View {
    @State private var editor = NativeEditorNestedEditor()
    @FocusState private var focusedField: NativeEditorFocus?

    let blockID: UUID
    let target: NativeEditorNestedContentTarget
    let content: [ProseMirrorNode]
    let serverURLString: String?
    var presenceProjection: NativeEditorRemotePresenceProjection?
    var presenceScope: [NativeEditorRemotePresenceScope] = []
    let update: ([ProseMirrorNode]) -> Void

    var body: some View {
        let viewModel = editor.viewModel(blockID: blockID, content: content)

        NativeEditorBodyView(
            viewModel: viewModel,
            focusedField: $focusedField,
            serverURLString: serverURLString,
            slashCommandFilter: permitsCommand,
            showsTitle: false,
            showsCollaborationStatus: false,
            presenceProjection: presenceProjection,
            presenceScope: presenceScope
        )
        .onChange(of: viewModel.document) {
            guard let editedContent = editor.editedContent(comparedTo: content) else { return }
            update(editedContent)
        }
        .onChange(of: content) { _, updatedContent in
            editor.reload(updatedContent)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Nested block content")
    }

    private func permitsCommand(_ command: NativeEditorCommand) -> Bool {
        guard target.permitsSyncedBlocks == false else { return true }
        return switch command {
        case .syncedBlock, .baseInline, .kanban:
            false
        default:
            true
        }
    }
}

struct NativeEditorNestedDocumentPreview: View {
    let content: [ProseMirrorNode]
    let pageID: String
    let spaceID: String?
    let serverURLString: String?

    var body: some View {
        let document = NativeEditorDocument(
            proseMirrorDocument: ProseMirrorDocument(content: content)
        )

        VStack(alignment: .leading, spacing: 6) {
            // Decoding gives every block a new ID, so identify them by position to keep their state.
            ForEach(document.blocks.enumerated(), id: \.offset) { _, block in
                HStack(alignment: .top, spacing: 8) {
                    if NativeEditorBlockRowPolicy.hasVisiblePrefix(kind: block.kind) {
                        NativeEditorBlockPrefix(kind: block.kind)
                            .frame(width: 24, alignment: .center)
                    }

                    NativeEditorRichBlockPreviewView(
                        block: block,
                        pageID: pageID,
                        spaceID: spaceID,
                        serverURLString: serverURLString
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, CGFloat(block.indentLevel) * 22)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
