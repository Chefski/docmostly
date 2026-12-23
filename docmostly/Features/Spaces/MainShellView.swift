import SwiftUI

struct MainShellView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var layout = MainShellLayout()
    #endif
    #if os(macOS)
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @Environment(MacDesktopCommandController.self) private var commandController
    @Environment(\.macMainWindowID) private var windowID
    @State private var isShowingSpaceSettings = false
    #endif
    @State private var notificationStore = NotificationStore()

    var body: some View {
        Group {
            #if os(macOS)
            NavigationSplitView(columnVisibility: $columnVisibility) {
                MacWorkspaceSidebarView()
            } detail: {
                MacMainShellDetailView()
            }
            .navigationSplitViewStyle(.balanced)
            .task(id: commandController.spaceSettingsRequest?.id) {
                guard commandController.claimSpaceSettingsRequest(for: windowID) else { return }
                guard await appState.loadSpaces() else { return }
                showSpaceSettings()
            }
            .sheet(isPresented: $isShowingSpaceSettings) {
                if let selectedSpace {
                    SpaceSettingsDialog(space: selectedSpace)
                } else {
                    ContentUnavailableView("No Space Selected", systemImage: "square.stack.3d.up")
                        .frame(minWidth: 480, minHeight: 280)
                }
            }
            #else
            NavigationSplitView(columnVisibility: $layout.columnVisibility, preferredCompactColumn: compactColumn) {
                SidebarRootView()
            } content: {
                MainShellContentView()
            } detail: {
                MainShellDetailView()
            }
            .navigationSplitViewStyle(.balanced)
            .onGeometryChange(for: Bool.self) { geometry in
                geometry.size.width >= MainShellLayout.threeColumnWidth
            } action: { fitsThreeColumns in
                layout.update(fitsThreeColumns: fitsThreeColumns)
            }
            .environment(\.showsSingleColumn, showsSingleColumn)
            .onChange(of: showsSingleColumn) {
                guard showsSingleColumn == false else { return }
                // The list has a column of its own now, so it should show a space.
                appState.isBrowsingSpaces = false
                appState.selectDefaultSpaceIfNeeded()
            }
            #endif
        }
        .environment(notificationStore)
        .task {
            await loadSpacesIfNeeded()
        }
        .task {
            await notificationStore.pollUnreadCount(appState: appState)
        }
        .task {
            await notificationStore.monitorRealtime(appState: appState)
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            Task {
                await notificationStore.refreshUnreadCount(appState: appState)
            }
        }
    }

    private func loadSpacesIfNeeded() async {
        await appState.loadSpaces()
    }

    #if os(iOS)
    private var showsSingleColumn: Bool {
        horizontalSizeClass == .compact
    }

    /// Follows what is open. The split view writes to it when the reader goes back.
    private var compactColumn: Binding<NavigationSplitViewColumn> {
        Binding {
            MainShellLayout.compactColumn(
                hasOpenPage: appState.selectedPageID != nil,
                hasDestination: appState.selectedSidebarDestination != nil
            )
        } set: { column in
            // Going back inside a column reports the column before it, although that one does not show. Subpages tell
            // the two apart here. The sidebar's list loses its selection when the reader really returns to it.
            guard showsSingleColumn, column == .content, appState.subpagePath.isEmpty else { return }
            appState.clearSelectedPage()
        }
    }
    #endif

    #if os(macOS)
    private var selectedSpace: DocmostSpace? {
        if let selectedSpaceID = appState.selectedSpaceID,
           let space = appState.spaces.first(where: { $0.id == selectedSpaceID }) {
            return space
        }

        return appState.spaces.first
    }

    private func showSpaceSettings() {
        guard selectedSpace != nil else { return }
        isShowingSpaceSettings = true
    }
    #endif
}
