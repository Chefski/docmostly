import Foundation

extension NativeEditorMarkdownParser {
    /// Swift treats `\r\n` as a single character, so splitting on `\n` never finds Windows line endings.
    static func normalizingLineEndings(in markdown: String) -> String {
        guard markdown.utf8.contains(UInt8(ascii: "\r")) else { return markdown }
        return markdown
            .replacing("\r\n", with: "\n")
            .replacing("\r", with: "\n")
    }
}
