import Foundation

extension NativeEditorMarkdownParser {
    private static let maximumContainerDepth = 24
    private static var containerDepth = 0

    /// Runs `parse` for the content of a container, or returns `nil` when containers are nested too deeply. Pasted text
    /// could otherwise nest them until the main thread runs out of stack.
    static func parsingContainerContent<Content>(_ parse: () -> Content?) -> Content? {
        guard containerDepth < maximumContainerDepth else { return nil }

        containerDepth += 1
        defer { containerDepth -= 1 }
        return parse()
    }
}
