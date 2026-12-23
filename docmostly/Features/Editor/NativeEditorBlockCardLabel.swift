import Foundation

/// What VoiceOver reads for a block that is shown as a card with a title, such as a file.
nonisolated enum NativeEditorBlockCardLabel {
    static func text(kind: String, title: String, subtitle: String?) -> String {
        [kind, title, subtitle ?? ""].reduce(into: [String]()) { parts, part in
            guard part.isEmpty == false, parts.contains(part) == false else { return }
            parts.append(part)
        }
        .joined(separator: ", ")
    }
}
