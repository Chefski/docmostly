import SwiftUI

/// Calls `schedule` after every edit to the page.
///
/// It is a view of its own because reading the revision in `PageReaderView` would update the whole reader on each
/// keystroke. Give it the identity of its editor, so that showing another page does not count as an edit.
struct PageReaderAutosaveTrigger: View {
    let editorViewModel: NativeRichEditorViewModel
    let schedule: () -> Void

    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: editorViewModel.localEditRevision) {
                schedule()
            }
    }
}
