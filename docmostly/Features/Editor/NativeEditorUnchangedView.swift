import SwiftUI

extension View where Self: Equatable {
    /// Leaves the view alone while it is equal to the one already shown.
    ///
    /// `equatable()` promises the same, but on iOS 26.4 SwiftUI never calls `==` on a view that stores a closure made
    /// for this update, so every row of a page was updated on each keystroke.
    func skippingEqualUpdates() -> some View {
        NativeEditorUnchangedView(content: self)
    }
}

private struct NativeEditorUnchangedView<Content: View & Equatable>: View {
    let content: Content
    @State private var cache = NativeEditorShownViewCache<Content>()

    var body: some View {
        NativeEditorShownContent(shown: cache.shownView(for: content))
    }
}

/// Holds nothing but a reference, so every version of SwiftUI can tell that it has not changed.
private struct NativeEditorShownContent<Content: View & Equatable>: View {
    let shown: NativeEditorShownView<Content>

    var body: some View {
        shown.content
    }
}

@MainActor
final class NativeEditorShownView<Content: View & Equatable> {
    let content: Content

    init(content: Content) {
        self.content = content
    }
}

@MainActor
final class NativeEditorShownViewCache<Content: View & Equatable> {
    private var shownView: NativeEditorShownView<Content>?

    /// Returns the same object until `content` differs from what it holds.
    func shownView(for content: Content) -> NativeEditorShownView<Content> {
        if let shownView, shownView.content == content {
            return shownView
        }
        let shownView = NativeEditorShownView(content: content)
        self.shownView = shownView
        return shownView
    }
}
