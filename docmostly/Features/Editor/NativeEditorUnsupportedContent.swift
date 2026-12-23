import Foundation

/// Content in a shared page that this version cannot edit without losing it.
nonisolated struct NativeEditorUnsupportedContent: Equatable, Sendable {
    let names: [String]
    /// An edit was turned down, rather than the page being unsupported from the start.
    var isRefusedEdit = false

    var message: String {
        "This page contains content this version of the app can't edit safely " +
            "(\(names.formatted(.list(type: .and)))). It is read-only here so nothing is lost. " +
            "You can still edit it in Docmost on the web."
    }
}
