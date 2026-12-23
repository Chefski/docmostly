#if os(iOS)
import SwiftUI
import Testing
import UIKit
@testable import docmostly

/// Counts real SwiftUI updates, because equal inputs alone do not prove that SwiftUI skips a view.
@MainActor
struct NativeEditorUnchangedViewTests {
    @Test func onlyRowsThatChangeAreUpdated() throws {
        let recorder = UpdateRecorder()
        let controller = UIHostingController(rootView: RowList(texts: ["A", "B", "C"], recorder: recorder))
        // SwiftUI only updates views that are in a window.
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        controller.view.layoutIfNeeded()
        #expect(recorder.texts.sorted() == ["A", "B", "C"])

        recorder.texts = []
        controller.rootView = RowList(texts: ["A", "B!", "C"], recorder: recorder)
        controller.view.layoutIfNeeded()

        #expect(recorder.texts == ["B!"])
    }

    @Test func theShownViewIsReplacedOnlyByADifferentOne() {
        let recorder = UpdateRecorder()
        let cache = NativeEditorShownViewCache<Row>()

        let first = cache.shownView(for: Row(text: "A", action: { recorder.texts.append("first") }))
        let equal = cache.shownView(for: Row(text: "A", action: { recorder.texts.append("second") }))
        let changed = cache.shownView(for: Row(text: "B", action: {}))

        #expect(equal === first)
        #expect(changed !== first)
        #expect(changed.content.text == "B")
    }

    private final class UpdateRecorder {
        var texts: [String] = []
    }

    private struct RowList: View {
        let texts: [String]
        let recorder: UpdateRecorder

        var body: some View {
            VStack {
                ForEach(texts.enumerated(), id: \.offset) { index, text in
                    // Captures a value that is new in every update, like the actions of a block row.
                    Row(
                        text: text,
                        action: { recorder.texts.append("\(index) of \(texts.count)") },
                        updated: { recorder.texts.append(text) }
                    )
                    .skippingEqualUpdates()
                }
            }
        }
    }

    private struct Row: View, nonisolated Equatable {
        let text: String
        let action: () -> Void
        var updated: () -> Void = {}

        nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.text == rhs.text
        }

        var body: some View {
            updated()
            return Button(text, action: action)
        }
    }
}
#endif
