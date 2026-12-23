#if os(iOS)
import SwiftUI
import Testing
import UIKit
@testable import docmostly

/// Runs the trigger in a real window, because a missed update here would mean an edit that is not saved.
@MainActor
struct PageReaderAutosaveTriggerTests {
    @Test func everyEditSchedulesASaveButShowingAnotherPageDoesNot() throws {
        let recorder = Recorder()
        let first = editor(pageID: "first", revision: 3)
        let controller = UIHostingController(rootView: Reader(editorViewModel: first, recorder: recorder))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        controller.view.layoutIfNeeded()
        #expect(recorder.scheduledPageIDs.isEmpty)

        first.localEditRevision += 1
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        #expect(recorder.scheduledPageIDs == ["first"])

        let second = editor(pageID: "second", revision: 0)
        controller.rootView = Reader(editorViewModel: second, recorder: recorder)
        controller.view.layoutIfNeeded()
        #expect(recorder.scheduledPageIDs == ["first"])

        second.localEditRevision += 1
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        #expect(recorder.scheduledPageIDs == ["first", "second"])
    }

    private func editor(pageID: String, revision: UInt) -> NativeRichEditorViewModel {
        let viewModel = NativeRichEditorViewModel(pageID: pageID, initialTitle: "Page")
        viewModel.localEditRevision = revision
        return viewModel
    }

    private final class Recorder {
        var scheduledPageIDs: [String] = []
    }

    /// Attaches the trigger the way `PageReaderView` does.
    private struct Reader: View {
        let editorViewModel: NativeRichEditorViewModel
        let recorder: Recorder

        var body: some View {
            Text("Page")
                .background {
                    PageReaderAutosaveTrigger(editorViewModel: editorViewModel) {
                        recorder.scheduledPageIDs.append(editorViewModel.pageID)
                    }
                    .id(ObjectIdentifier(editorViewModel))
                }
        }
    }
}
#endif
