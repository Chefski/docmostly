import Foundation

nonisolated struct MacPageWindowRoute: Codable, Hashable, Identifiable, Sendable {
    let pageID: String
    let spaceID: String?
    let title: String?

    var id: String {
        pageID
    }

    /// Routes to the same page are equal whatever else they know about it, so that a page has one window.
    static func == (lhs: MacPageWindowRoute, rhs: MacPageWindowRoute) -> Bool {
        lhs.pageID == rhs.pageID
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(pageID)
    }

    var displayTitle: String {
        guard let title, title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            return "Page"
        }

        return title
    }

    @MainActor
    static func selectedPageRoute(from appState: AppState) -> MacPageWindowRoute? {
        guard let selectedPageID = appState.selectedPageID else { return nil }
        guard let selectedSpaceID = appState.selectedSpaceID else { return nil }

        return MacPageWindowRoute(
            pageID: selectedPageID,
            spaceID: selectedSpaceID,
            title: nil
        )
    }
}
