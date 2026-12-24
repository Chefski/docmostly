import AppKit
import SwiftUI

/// Keeps track of the open main windows, because SwiftUI can open another one but not bring one forward.
@MainActor
final class MacMainWindowRegistry {
    private struct Entry {
        let id: UUID
        weak var window: NSWindow?
    }

    private var entries: [Entry] = []

    func register(_ window: NSWindow, id: UUID) {
        entries.removeAll { $0.id == id || $0.window == nil }
        entries.append(Entry(id: id, window: window))
    }

    /// The main window that is in front of the others, if one is open.
    var frontWindowID: UUID? {
        frontEntry?.id
    }

    /// Returns false when no main window is open.
    func bringFrontWindowForward() -> Bool {
        guard let window = frontEntry?.window else { return false }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
        return true
    }

    private var frontEntry: Entry? {
        for window in NSApp.orderedWindows {
            if let entry = entries.first(where: { $0.window === window }) {
                return entry
            }
        }
        return entries.last { $0.window.map(Self.isOpen) ?? false }
    }

    /// Minimized windows and tabs in the background are open but not in the window order.
    private static func isOpen(_ window: NSWindow) -> Bool {
        window.isVisible
            || window.isMiniaturized
            || window.tabGroup?.windows.contains { $0.isVisible || $0.isMiniaturized } == true
    }
}

/// Reports the window that a view is placed in.
struct MacWindowReader: NSViewRepresentable {
    let windowChanged: (NSWindow) -> Void

    func makeNSView(context: Context) -> ReaderView {
        ReaderView(windowChanged: windowChanged)
    }

    func updateNSView(_ nsView: ReaderView, context: Context) { }

    final class ReaderView: NSView {
        private let windowChanged: (NSWindow) -> Void

        init(windowChanged: @escaping (NSWindow) -> Void) {
            self.windowChanged = windowChanged
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            windowChanged(window)
        }
    }
}

extension EnvironmentValues {
    /// Identifies the main window that a view is in. Nil outside a main window.
    @Entry var macMainWindowID: UUID?
}
