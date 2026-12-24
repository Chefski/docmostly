import SwiftUI

nonisolated struct PageOpenTarget: Identifiable, Hashable, Sendable {
    let id: String
    let slugId: String
    let spaceId: String?
    let revealSpaceInSidebar: Bool
    let commentId: String?

    init(
        id: String,
        slugId: String,
        spaceId: String?,
        revealSpaceInSidebar: Bool = false,
        commentId: String? = nil
    ) {
        self.id = id
        self.slugId = slugId
        self.spaceId = spaceId
        self.revealSpaceInSidebar = revealSpaceInSidebar
        self.commentId = commentId
    }

    init(page: DocmostPage, revealSpaceInSidebar: Bool = false) {
        self.init(
            id: page.id,
            slugId: page.slugId,
            spaceId: page.spaceId,
            revealSpaceInSidebar: revealSpaceInSidebar
        )
    }

    init(item: PageBrowserItem, revealSpaceInSidebar: Bool = false) {
        self.init(
            id: item.id,
            slugId: item.slugId,
            spaceId: item.spaceId,
            revealSpaceInSidebar: revealSpaceInSidebar
        )
    }

    init(searchResult: DocmostSearchResult, revealSpaceInSidebar: Bool = false) {
        self.init(
            id: searchResult.id,
            slugId: searchResult.slugId,
            spaceId: searchResult.space.id,
            revealSpaceInSidebar: revealSpaceInSidebar
        )
    }

    init?(favorite: DocmostFavorite, revealSpaceInSidebar: Bool = false) {
        guard favorite.type == .page else { return nil }

        if let page = favorite.page {
            self.init(
                id: page.id,
                slugId: page.slugId,
                spaceId: page.spaceId,
                revealSpaceInSidebar: revealSpaceInSidebar
            )
            return
        }

        guard let pageID = favorite.pageId else { return nil }
        self.init(
            id: pageID,
            slugId: pageID,
            spaceId: favorite.spaceId,
            revealSpaceInSidebar: revealSpaceInSidebar
        )
    }

    init?(notification: DocmostNotification, revealSpaceInSidebar: Bool = false) {
        guard let page = notification.page else { return nil }

        self.init(
            id: page.id,
            slugId: page.slugId,
            spaceId: notification.spaceId ?? notification.space?.id,
            revealSpaceInSidebar: revealSpaceInSidebar,
            commentId: notification.commentId
        )
    }
}

/// Opens a page in the detail column, which covers the list when there is only room for one column.
struct PageOpenLink<Label: View>: View {
    @Environment(AppState.self) private var appState

    let target: PageOpenTarget
    let isSubpage: Bool
    let label: () -> Label

    /// - Parameter isSubpage: Whether the link is inside the page being read, so that going back returns to it.
    init(target: PageOpenTarget, isSubpage: Bool = false, @ViewBuilder label: @escaping () -> Label) {
        self.target = target
        self.isSubpage = isSubpage
        self.label = label
    }

    var body: some View {
        Button(action: open, label: label)
            .buttonStyle(.plain)
            .accessibilityIdentifier("PageOpenLink.\(target.slugId)")
    }

    private func open() {
        if isSubpage {
            appState.openSubpage(target)
        } else {
            appState.openPage(target)
        }
    }
}

extension View {
    /// Adds the chevron that a list row has when what it opens covers the list.
    @ViewBuilder
    func pageOpenIndicator() -> some View {
        #if os(iOS)
        modifier(PageOpenIndicator())
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct PageOpenIndicator: ViewModifier {
    @Environment(\.showsSingleColumn) private var showsSingleColumn

    func body(content: Content) -> some View {
        HStack {
            content
                .frame(maxWidth: .infinity, alignment: .leading)

            if showsSingleColumn {
                Image(systemName: "chevron.forward")
                    .imageScale(.small)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(.rect)
    }
}
#endif
