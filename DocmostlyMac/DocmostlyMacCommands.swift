import SwiftData
import SwiftUI

@MainActor
struct DocmostlyMacCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.macDesktopCommandActions) private var focusedActions
    @FocusedValue(\.macFocusedPageRoute) private var focusedPageRoute

    let appState: AppState
    let commandController: MacDesktopCommandController
    let modelContainer: ModelContainer

    var body: some Commands {
        SidebarCommands()

        CommandGroup(replacing: .newItem) {
            Button("New Page", systemImage: "doc.badge.plus", action: presentPageCreation)
                .keyboardShortcut("n", modifiers: .command)
                .disabled(canCreatePage == false)

            Button("New Window", systemImage: "macwindow") {
                openWindow(id: "main")
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .appSettings) {
            Button("Settings...", systemImage: "gearshape", action: showSettings)
                .keyboardShortcut(",", modifiers: .command)
        }

        CommandMenu("Navigate") {
            Button("Command Palette", systemImage: "command", action: presentCommandPalette)
                .keyboardShortcut("k", modifiers: .command)

            Divider()

            Button("Favorites", systemImage: "star") {
                select(.favorites)
            }
            .keyboardShortcut("1", modifiers: .command)
            .disabled(appState.phase != .authenticated)

            Button("Notifications", systemImage: "bell") {
                select(.notifications)
            }
            .keyboardShortcut("2", modifiers: .command)
            .disabled(appState.phase != .authenticated)

            Button("Search Workspace", systemImage: "magnifyingglass") {
                select(.search)
            }
            .keyboardShortcut("3", modifiers: .command)
            .disabled(appState.phase != .authenticated)

            Button("Space Settings", systemImage: "gearshape") {
                presentSpaceSettings()
            }
            .keyboardShortcut("4", modifiers: .command)
            .disabled(appState.phase != .authenticated)
        }

        CommandMenu("Page") {
            Button(
                "Open Page in New Window",
                systemImage: "macwindow.on.rectangle",
                action: openSelectedPageInNewWindow
            )
                .keyboardShortcut("o", modifiers: [.command, .option])
                .disabled(selectedPageRoute == nil)
        }

        CommandMenu("Workspace") {
            Button("Refresh Spaces", systemImage: "arrow.clockwise", action: refreshSpaces)
                .keyboardShortcut("r", modifiers: .command)
                .disabled(appState.phase != .authenticated)
        }
    }

    private var canCreatePage: Bool {
        focusedActions?.canCreatePage() ?? defaultCanCreatePage
    }

    private var selectedPageRoute: MacPageWindowRoute? {
        focusedPageRoute ?? focusedActions?.selectedPageRoute() ?? MacPageWindowRoute.selectedPageRoute(from: appState)
    }

    private var defaultCanCreatePage: Bool {
        appState.phase == .authenticated && appState.isOffline == false && selectedSpace != nil
    }

    private var selectedSpace: DocmostSpace? {
        if let selectedSpaceID = appState.selectedSpaceID,
           let space = appState.spaces.first(where: { $0.id == selectedSpaceID }) {
            return space
        }

        return appState.spaces.first
    }

    private func presentCommandPalette() {
        if let focusedActions {
            focusedActions.presentCommandPalette()
            return
        }

        commandController.showMainWindow(openWindow: openWindow)
    }

    private func presentPageCreation() {
        if let focusedActions {
            focusedActions.presentPageCreation()
            return
        }

        commandController.showMainWindow(openWindow: openWindow)
    }

    private func presentSpaceSettings() {
        if let focusedActions {
            focusedActions.presentSpaceSettings()
            return
        }

        commandController.requestSpaceSettingsPresentation()
        commandController.showMainWindow(openWindow: openWindow)
    }

    private func showSettings() {
        MacSettingsWindowController.show(
            appState: appState,
            modelContainer: modelContainer
        )
    }

    private func refreshSpaces() {
        Task {
            await appState.loadSpaces()
            commandController.requestSidebarReload()
        }
    }

    private func select(_ destination: SidebarDestination) {
        if let focusedActions {
            focusedActions.selectSidebarDestination(destination)
            return
        }

        appState.selectSidebarUtilityDestination(destination)
        commandController.showMainWindow(openWindow: openWindow)
    }

    private func openSelectedPageInNewWindow() {
        guard let selectedPageRoute else { return }
        openWindow(value: selectedPageRoute)
    }
}
