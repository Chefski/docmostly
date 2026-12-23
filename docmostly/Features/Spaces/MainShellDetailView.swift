import SwiftUI

struct MainShellDetailView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var appState = appState

        NavigationStack(path: $appState.subpagePath) {
            Group {
                if let selectedPageID = appState.selectedPageID {
                    PageReaderView(pageID: selectedPageID)
                } else {
                    RecentPagesView()
                }
            }
            .navigationDestination(for: PageOpenTarget.self) { target in
                PageReaderView(pageID: target.slugId, initialCommentID: target.commentId)
            }
        }
        .providesToolbarPlacement()
        .navigationSplitViewColumnWidth(min: MainShellLayout.minimumDetailWidth, ideal: 720)
    }
}
