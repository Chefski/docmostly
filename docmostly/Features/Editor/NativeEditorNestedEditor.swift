import Foundation

/// Owns the view model of a nested editor, and creates it the first time the editor is shown.
///
/// SwiftUI builds a view's initial state every time the parent updates and keeps only the first, so decoding the
/// content there would repeat on every keystroke.
@MainActor
final class NativeEditorNestedEditor {
    private var viewModel: NativeRichEditorViewModel?
    /// The document as it was loaded from the page, until it is edited here.
    private var loadedDocument: NativeEditorDocument?

    func viewModel(blockID: UUID, content: [ProseMirrorNode]) -> NativeRichEditorViewModel {
        if let viewModel {
            return viewModel
        }

        let viewModel = NativeRichEditorViewModel(pageID: "nested-\(blockID.uuidString)")
        load(content, into: viewModel)
        self.viewModel = viewModel
        return viewModel
    }

    /// Shows content that did not come from this editor, such as a collaborator's edit or undo on the page.
    func reload(_ content: [ProseMirrorNode]) {
        guard let viewModel, viewModel.document.proseMirrorDocument.content != content else { return }
        load(content, into: viewModel)
    }

    /// The content to store in the page, or nil if the page has it already.
    ///
    /// Loading can add missing node IDs. Storing those as an edit would put back what undo on the page just removed.
    func editedContent(comparedTo content: [ProseMirrorNode]) -> [ProseMirrorNode]? {
        guard let viewModel, viewModel.document != loadedDocument else { return nil }
        loadedDocument = nil
        let editedContent = viewModel.document.proseMirrorDocument.content
        return editedContent == content ? nil : editedContent
    }

    /// Undo starts over, because stepping back past this point would overwrite the new content with the old.
    private func load(_ content: [ProseMirrorNode], into viewModel: NativeRichEditorViewModel) {
        let document = NativeEditorDocument(proseMirrorDocument: ProseMirrorDocument(content: content))
        loadedDocument = document
        viewModel.document = document
        viewModel.lastSavedDocument = document
        viewModel.resetEditingHistory()
    }
}
