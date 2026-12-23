import Foundation

/// Inline Markdown found in a block's text, in character offsets.
struct NativeEditorInlineMarkdownMatch: Equatable {
    enum Style: Equatable {
        case mark(NativeEditorInlineMark)
        case link(URL, NativeEditorLink?)
        case math
    }

    let style: Style
    let openDelimiter: Range<Int>
    let content: Range<Int>
    let closeDelimiter: Range<Int>
    /// Backslashes in the content that only escaped the character after them.
    var escapes: [Int] = []
}
