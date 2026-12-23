import Foundation

/// The Markdown prefix that a block shortcut most recently removed from a block.
nonisolated struct NativeEditorConsumedShortcutPrefix: Equatable, Sendable {
    let blockID: UUID
    let prefix: String
}
