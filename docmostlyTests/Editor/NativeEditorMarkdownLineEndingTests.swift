import Foundation
import Testing
@testable import docmostly

@MainActor
struct NativeEditorMarkdownLineEndingTests {
    @Test(arguments: ["\r\n", "\r"])
    func otherLineEndingsImportLikeLineFeeds(lineEnding: String) {
        let markdown = """
        ---
        title: Front matter
        ---

        # Title

        Para one
        still para one
        - item
          continued
        > quote
        > more

        ```swift
        let first = 1

        let second = 2
        ```

        | Name | Role |
        | --- | --- |
        | Ada | Lead |

        See [docs][ref].

        [ref]: https://example.com
        """

        let expected = NativeEditorMarkdownParser.blocks(from: markdown)
        let blocks = NativeEditorMarkdownParser.blocks(from: markdown.replacing("\n", with: lineEnding))

        #expect(expected.count == 7)
        #expect(blocks.map(\.kind) == expected.map(\.kind))
        #expect(blocks.map(\.text) == expected.map(\.text))
        #expect(blocks.map(\.indentLevel) == expected.map(\.indentLevel))
    }

    @Test func windowsLineEndingsKeepBlocksSeparate() {
        let blocks = NativeEditorMarkdownParser.blocks(from: "# Title\r\n\r\nPara one\r\n- item")

        #expect(blocks.map(\.kind) == [.heading(level: 1), .paragraph, .bulletListItem])
        #expect(blocks.map { String($0.text.characters) } == ["Title", "Para one", "item"])
    }
}
