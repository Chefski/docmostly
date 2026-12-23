import Foundation
import Testing
@testable import docmostly

@MainActor
struct NativeEditorTableMarkdownImportTests {
    @Test func markdownTableImportPreservesPipesInsideCodeSpans() throws {
        let blocks = NativeEditorMarkdownParser.blocks(from: """
        | Expression | Result |
        | --- | --- |
        | `a | b` | Ready |
        """)

        let block = try #require(blocks.first)
        guard case .table(let table) = block.kind else {
            Issue.record("Expected markdown table")
            return
        }

        #expect(table.rows.count == 2)
        #expect(table.rows[1].cells[0].plainText == "a | b")
        #expect(table.rows[1].cells[1].plainText == "Ready")
        #expect(table.rows[1].cells[0].inlineContent == [
            .text("a | b", marks: [.code])
        ])
    }

    @Test(arguments: ["|:-:|-|", "| - | -- |", ":-- | -:"])
    func separatorsWithFewerThanThreeDashesImportAsTables(_ separator: String) throws {
        let table = try #require(tables(in: "| a | b |\n\(separator)\n| 1 | 2 |").first)

        #expect(plainRows(of: table) == [["a", "b"], ["1", "2"]])
    }

    @Test func pipesAndBackslashesSurviveInsideAndOutsideCode() throws {
        let markdown = #"""
        | Code | Text |
        | --- | --- |
        | `a\|b` | c\|d |
        | `C:\dir\` | C:\\dir |
        | `x\\y` | plain |
        """#
        let table = try #require(tables(in: markdown).first)

        #expect(plainRows(of: table) == [
            ["Code", "Text"], ["a|b", "c|d"], [#"C:\dir\"#, #"C:\dir"#], [#"x\\y"#, "plain"]
        ])
        #expect(table.rows[1].cells[0].inlineContent == [.text("a|b", marks: [.code])])
        #expect(NativeEditorMarkdownParser.tableMarkdown(from: table) == markdown)
    }

    @Test func literalSyntaxInCellsRoundTrips() throws {
        let texts = ["*star* snake_case_name", "`tick", "[label](url)", #"a\|b"#, "~~x~~ | y", "C:\\"]
        let source = NativeEditorTable(rows: texts.map { text in
            NativeEditorTableRow(cells: [
                NativeEditorTableCell(plainText: text, isHeader: false, backgroundColorName: nil),
                NativeEditorTableCell(plainText: "next", isHeader: false, backgroundColorName: nil)
            ])
        })
        let table = try #require(tables(in: NativeEditorMarkdownParser.tableMarkdown(from: source)).first)

        #expect(plainRows(of: table) == texts.map { [$0, "next"] })
        #expect(table.rows.allSatisfy { row in row.cells.allSatisfy { $0.inlineContent == nil } })
    }

    @Test func emptyRowsAndDashCellsStayInTheTable() throws {
        let markdown = """
        |  |  |
        | --- | --- |
        | 1 |  |
        |  |  |
        | - | --- |
        | last | row |
        """
        let blocks = NativeEditorMarkdownParser.blocks(from: markdown)
        let table = try #require(tables(in: markdown).first)

        #expect(blocks.count == 1)
        #expect(plainRows(of: table) == [["", ""], ["1", ""], ["", ""], ["-", "---"], ["last", "row"]])
    }

    @Test func rowsPastTheLimitContinueInASecondTable() throws {
        let limit = NativeEditorTable.maximumRowCount
        let rows = (1...(limit + 5)).map { "| \($0) |" }
        let markdown = (["| Row |", "| --- |"] + rows + ["", "After"]).joined(separator: "\n")
        let blocks = NativeEditorMarkdownParser.blocks(from: markdown)
        let tables = tables(in: markdown)

        #expect(blocks.count == 3)
        #expect(tables.map(\.rows.count) == [limit, 6])
        #expect(tables.flatMap(plainRows).flatMap { $0 } == ["Row"] + (1...(limit + 5)).map(String.init))
        #expect(blocks.last.map { String($0.text.characters) } == "After")

        let copied = NativeEditorMarkdownParser.markdown(from: blocks)
        #expect(self.tables(in: copied).map(\.rows.count) == [limit, 6])
    }

    private func tables(in markdown: String) -> [NativeEditorTable] {
        NativeEditorMarkdownParser.blocks(from: markdown).compactMap { block in
            guard case .table(let table) = block.kind else { return nil }
            return table
        }
    }

    private func plainRows(of table: NativeEditorTable) -> [[String]] {
        table.rows.map { $0.cells.map(\.plainText) }
    }
}
