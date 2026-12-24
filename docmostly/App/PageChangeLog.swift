import Foundation

/// A change this app made to a page, in a form that an open page tree can apply without reloading.
nonisolated enum PageChange: Equatable, Sendable {
    case inserted(DocmostPage)
    case removed(pageID: String)
    /// The page was saved with this title, which may be the one it already had.
    case saved(pageID: String, title: String)
    case iconChanged(pageID: String, icon: String?)
    case moved(PageTreeMovePayload)
    case movedToSpace(pageID: String, spaceID: String)
}

/// The page changes of the current session, oldest first.
///
/// Every change can be applied more than once. A tree that was loading while a change happened applies it again to
/// the response, which may have left the server before the change arrived there.
nonisolated struct PageChangeLog: Sendable {
    private struct Entry {
        let revision: Int
        let change: PageChange
    }

    private(set) var revision = 0
    private var entries: [Entry] = []

    mutating func record(_ change: PageChange) {
        revision &+= 1
        if case .saved(let pageID, _) = change {
            // A page saves on every typing pause, and only its newest title matters.
            entries.removeAll { entry in
                if case .saved(pageID, _) = entry.change { true } else { false }
            }
        }
        entries.append(Entry(revision: revision, change: change))
    }

    func changes(after revision: Int) -> [PageChange] {
        entries.filter { $0.revision > revision }.map(\.change)
    }

    /// Forgets the changes when their account signs out. The revision never goes back.
    mutating func removeAll() {
        entries.removeAll()
    }
}
