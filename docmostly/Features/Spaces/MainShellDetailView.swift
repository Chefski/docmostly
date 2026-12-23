import SwiftUI

struct MainShellDetailView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        NavigationStack(path: subpagePath) {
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

    private var subpagePath: Binding<[PageOpenTarget]> {
        Binding {
            appState.subpagePath
        } set: { path in
            appState.showSubpages(path)
        }
    }
}
