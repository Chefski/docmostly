import SwiftUI

// iPhone Duo moves bars to the side of the screen in most poses. The APIs that adapt to this need the iOS 27.1 SDK,
// so they are compiled only with Xcode 27.3 or later. Everything else builds and behaves as before.

extension EnvironmentValues {
    /// Whether the system places this view's toolbar on the side of the screen, where only symbols fit.
    @Entry var placesToolbarOnSide = false
}

extension View {
    /// Provides `placesToolbarOnSide` to the views inside.
    @ViewBuilder
    func providesToolbarPlacement() -> some View {
        #if os(iOS) && compiler(>=6.4.4)
        if #available(iOS 27.1, *) {
            modifier(ToolbarPlacementProvider())
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Places a sheet over the list when the screen has room, so the page stays readable next to it.
    @ViewBuilder
    func presentedBesidePage() -> some View {
        #if os(iOS) && compiler(>=6.4.4)
        if #available(iOS 27.0, *) {
            // As wide as the list, less the sheet's margins. By default it covers most of the page on iPhone Duo.
            frame(idealWidth: MainShellLayout.contentWidth - 16)
                .presentationSizing(.form.fitted(horizontal: true, vertical: false))
                .presentationPlacement(.leading)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if os(iOS) && compiler(>=6.4.4)
@available(iOS 27.1, *)
private struct ToolbarPlacementProvider: ViewModifier {
    @Environment(\.toolbarVerticalEdge) private var toolbarVerticalEdge

    func body(content: Content) -> some View {
        content.environment(\.placesToolbarOnSide, toolbarVerticalEdge != nil)
    }
}
#endif

extension ToolbarContent {
    /// Keeps the item out of the overflow menu for longer than its neighbors.
    @ToolbarContentBuilder
    func staysVisibleLongest() -> some ToolbarContent {
        #if os(iOS) && compiler(>=6.4.4)
        if #available(iOS 27.0, *) {
            visibilityPriority(.high)
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Lets an item that is not a plain button, such as a progress indicator, move to the side with the others.
    @ToolbarContentBuilder
    func movesToSide() -> some ToolbarContent {
        #if os(iOS) && compiler(>=6.4.4)
        if #available(iOS 27.1, *) {
            axisBehavior(.verticalPreferred)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

/// A screen's menu of further actions.
///
/// On the side of the screen it joins the system's overflow menu, so there are never two menus that look the same.
struct ScreenActionsToolbarContent<Actions: View>: ToolbarContent {
    let title: LocalizedStringKey
    let systemImage: String
    let isOnSide: Bool
    let actions: Actions

    init(
        _ title: LocalizedStringKey,
        systemImage: String = "ellipsis.circle",
        isOnSide: Bool,
        @ViewBuilder actions: () -> Actions
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isOnSide = isOnSide
        self.actions = actions()
    }

    var body: some ToolbarContent {
        #if os(iOS) && compiler(>=6.4.4)
        if #available(iOS 27.1, *), isOnSide {
            ToolbarOverflowMenu {
                actions
            }
        } else {
            menu
        }
        #else
        menu
        #endif
    }

    private var menu: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu(title, systemImage: systemImage) {
                actions
            }
        }
    }
}
