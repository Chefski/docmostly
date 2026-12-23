import AppKit
import SwiftData
import SwiftUI

@MainActor
final class MacSettingsWindowController: NSWindowController, NSWindowDelegate {
    private static let frameName = "DocmostlySettingsWindow"
    private static let defaultSize = CGSize(width: 720, height: 540)
    private static var shared: MacSettingsWindowController?

    static func show(
        appState: AppState,
        modelContainer: ModelContainer
    ) {
        if shared == nil {
            shared = MacSettingsWindowController(
                appState: appState,
                modelContainer: modelContainer
            )
        }

        shared?.showWindow(nil)
    }

    private init(appState: AppState, modelContainer: ModelContainer) {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [
                .titled,
                .closable,
                .resizable,
                .miniaturizable,
                .fullSizeContentView
            ],
            backing: .buffered,
            defer: false
        )

        super.init(window: window)
        configureWindow(appState: appState, modelContainer: modelContainer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        Self.shared = nil
    }

    private func configureWindow(appState: AppState, modelContainer: ModelContainer) {
        guard let window else { return }

        window.title = "Settings"
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = false
        window.toolbarStyle = .automatic
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 640, height: 460)
        window.delegate = self
        window.contentViewController = NSHostingController(
            rootView: MacSettingsView()
                .environment(appState)
                .modelContainer(modelContainer)
        )

        // Setting the content resizes the window, so the frame comes last.
        shouldCascadeWindows = false
        if window.setFrameUsingName(Self.frameName) == false {
            window.setContentSize(Self.defaultSize)
            window.center()
        }
        window.setFrameAutosaveName(Self.frameName)
    }
}
