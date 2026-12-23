import SwiftUI

/// Decides which columns of the main window show, from what is open and how much room there is.
///
/// The window changes size while it is in use: iPhone Duo opens and closes, iPhone rotates, and iPad shares its
/// screen. Every size uses the same columns, so a change of size never replaces the page being edited.
nonisolated struct MainShellLayout: Equatable, Sendable {
    static let sidebarWidth: CGFloat = 260
    static let contentWidth: CGFloat = 340
    static let minimumDetailWidth: CGFloat = 380

    /// The width at which the sidebar, the list, and a readable page fit next to each other.
    static let threeColumnWidth = sidebarWidth + contentWidth + minimumDetailWidth

    var columnVisibility = NavigationSplitViewVisibility.all
    private var hidSidebarToFit = false

    /// Hides the sidebar when it would squeeze the page, and brings it back once there is room again. A sidebar that
    /// was hidden by hand stays hidden.
    mutating func update(fitsThreeColumns: Bool) {
        if fitsThreeColumns {
            if hidSidebarToFit, columnVisibility == .doubleColumn {
                columnVisibility = .all
            }
            hidSidebarToFit = false
        } else if columnVisibility == .all {
            columnVisibility = .doubleColumn
            hidSidebarToFit = true
        }
    }

    /// The column on top when there is only room for one.
    static func compactColumn(hasOpenPage: Bool, hasDestination: Bool) -> NavigationSplitViewColumn {
        if hasOpenPage {
            return .detail
        }
        return hasDestination ? .content : .sidebar
    }
}

extension EnvironmentValues {
    /// Whether the main window shows one column at a time. A column cannot tell from its own size class, because
    /// narrow columns are compact even when several are visible.
    @Entry var showsSingleColumn = false
}
