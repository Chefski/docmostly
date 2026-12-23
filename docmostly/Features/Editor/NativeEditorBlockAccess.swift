import Foundation

/// Reads and writes one block of a page when an event needs the latest version.
///
/// A row shows a copy of its block instead of a `Binding`. Reading the page while SwiftUI updates the row would make
/// every keystroke in any block update that row too, so use this only from event handlers.
struct NativeEditorBlockAccess {
    /// Nil once the block has been deleted.
    let read: () -> NativeEditorBlock?
    let write: (NativeEditorBlock) -> Void
}

extension NativeEditorBlockAccess {
    /// Finds the block by its ID, so an insertion or deletion above it can never redirect an edit to another block.
    init(blockID: UUID, in viewModel: NativeRichEditorViewModel) {
        read = {
            viewModel.document.blocks.first { $0.id == blockID }
        }
        write = { block in
            guard let index = viewModel.document.blocks.firstIndex(where: { $0.id == blockID }) else { return }
            viewModel.document.blocks[index] = block
        }
    }
}
