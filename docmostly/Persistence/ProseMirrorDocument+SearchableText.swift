import Foundation

nonisolated extension ProseMirrorDocument {
    /// The words of this document, with every block on its own line.
    var searchableText: String {
        var text = ""
        for node in content {
            Self.appendText(of: node, to: &text)
        }
        return text
    }

    private static func appendText(of node: ProseMirrorNode, to text: inout String) {
        if let nodeText = node.text {
            text += nodeText
            return
        }
        // Mentions keep the visible name outside the text.
        if case .string(let label)? = node.attrs?["label"] {
            text += label
        }
        guard let children = node.content else { return }
        for child in children {
            appendText(of: child, to: &text)
        }
        if text.isEmpty == false, text.hasSuffix("\n") == false {
            text += "\n"
        }
    }
}
