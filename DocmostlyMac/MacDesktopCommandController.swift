import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class MacDesktopCommandController {
    var sidebarReloadRequestID = UUID()
    private(set) var spaceSettingsRequest: MacSpaceSettingsRequest?
    @ObservationIgnored private var claimedSpaceSettingsRequestID: UUID?
    @ObservationIgnored let mainWindows = MacMainWindowRegistry()

    func requestSidebarReload() {
        sidebarReloadRequestID = UUID()
    }

    /// Asks the main window in front to show the space settings, or the next one to open when there is none.
    func requestSpaceSettingsPresentation() {
        requestSpaceSettingsPresentation(in: mainWindows.frontWindowID)
    }

    func requestSpaceSettingsPresentation(in windowID: UUID?) {
        spaceSettingsRequest = MacSpaceSettingsRequest(windowID: windowID)
    }

    /// Returns true once for each request, in the window that should show the settings.
    func claimSpaceSettingsRequest(for windowID: UUID?) -> Bool {
        guard let request = spaceSettingsRequest,
              request.id != claimedSpaceSettingsRequestID,
              request.windowID == nil || request.windowID == windowID else { return false }
        claimedSpaceSettingsRequestID = request.id
        return true
    }

    /// Brings a main window forward, or opens one when none is open.
    func showMainWindow(openWindow: OpenWindowAction) {
        guard mainWindows.bringFrontWindowForward() == false else { return }
        openWindow(id: "main")
    }
}

struct MacSpaceSettingsRequest: Equatable {
    let id = UUID()
    /// The main window that should show the settings. Any window may when this is nil.
    let windowID: UUID?
}

struct MacDesktopCommandActions {
    let canCreatePage: () -> Bool
    let selectedPageRoute: () -> MacPageWindowRoute?
    let presentCommandPalette: () -> Void
    let presentPageCreation: () -> Void
    let presentSpaceSettings: () -> Void
    let selectSidebarDestination: (SidebarDestination) -> Void
    let openSelectedPageInNewWindow: () -> Void
}

private struct MacDesktopCommandActionsKey: FocusedValueKey {
    typealias Value = MacDesktopCommandActions
}

private struct MacFocusedPageRouteKey: FocusedValueKey {
    typealias Value = MacPageWindowRoute
}

extension FocusedValues {
    var macDesktopCommandActions: MacDesktopCommandActions? {
        get { self[MacDesktopCommandActionsKey.self] }
        set { self[MacDesktopCommandActionsKey.self] = newValue }
    }

    var macFocusedPageRoute: MacPageWindowRoute? {
        get { self[MacFocusedPageRouteKey.self] }
        set { self[MacFocusedPageRouteKey.self] = newValue }
    }
}
