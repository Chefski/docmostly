import Foundation
import SwiftUI
import Testing
@testable import docmostly

@MainActor
struct NativeEditorTableContentSafetyTests {
    private static let rowCap = NativeEditorTable.maximumRowCount
    private static let columnCap = NativeEditorTable.maximumColumnCount

    @Test func editingACellKeepsUndisplayedRowsAndColumns() throws {
        let viewModel = viewModel(rows: Self.rowCap + 3, columns: Self.columnCap + 2)
        let before = try savedCells(in: viewModel)

        updateCell(in: viewModel, row: 0, column: 0, text: "Edited")

        var expected = before
        expected[0][0] = "Edited"
        #expect(try savedCells(in: viewModel) == expected)
    }

    @Test func repeatedEditsAndUndoKeepUndisplayedContent() throws {
        let viewModel = viewModel(rows: Self.rowCap + 3, columns: 2)
        let before = try savedCells(in: viewModel)

        updateCell(in: viewModel, row: 0, column: 0, text: "A")
        updateCell(in: viewModel, row: 1, column: 1, text: "B")
        #expect(try savedCells(in: viewModel).suffix(3) == before.suffix(3))

        viewModel.undo()
        viewModel.undo()
        #expect(try savedCells(in: viewModel) == before)
    }

    @Test func resizingAColumnKeepsUndisplayedContent() throws {
        let viewModel = viewModel(rows: Self.rowCap + 1, columns: Self.columnCap + 1)
        let before = try savedCells(in: viewModel)

        viewModel.updateTableColumnWidth(blockID: blockID(in: viewModel), columnIndex: 0, width: 200)

        #expect(try savedCells(in: viewModel) == before)
    }

    @Test func insertingARowKeepsUndisplayedColumnsAligned() throws {
        let viewModel = viewModel(rows: 3, columns: Self.columnCap + 2)
        let before = try savedCells(in: viewModel)

        viewModel.insertTableRowBelow(blockID: blockID(in: viewModel), rowIndex: 0)

        var expected = before
        expected.insert(Array(repeating: "", count: Self.columnCap + 2), at: 1)
        #expect(try savedCells(in: viewModel) == expected)
    }

    @Test func insertingAColumnKeepsUndisplayedRowsAligned() throws {
        let viewModel = viewModel(rows: Self.rowCap + 2, columns: 3)
        let before = try savedCells(in: viewModel)

        viewModel.insertTableColumnAfter(blockID: blockID(in: viewModel), columnIndex: 0)

        let expected = before.map { row in
            var row = row
            row.insert("", at: 1)
            return row
        }
        #expect(try savedCells(in: viewModel) == expected)
    }

    @Test func deletingARowKeepsUndisplayedRows() throws {
        let viewModel = viewModel(rows: Self.rowCap + 2, columns: 2)
        let before = try savedCells(in: viewModel)

        viewModel.deleteTableRow(blockID: blockID(in: viewModel), rowIndex: 1)

        var expected = before
        expected.remove(at: 1)
        #expect(try savedCells(in: viewModel) == expected)
    }

    @Test func deletionsThatWouldRemoveUnseenCellsAreRefused() throws {
        let tall = viewModel(rows: Self.rowCap + 1, columns: 3)
        let tallCells = try savedCells(in: tall)
        tall.deleteTableColumn(blockID: blockID(in: tall), columnIndex: 0)
        #expect(try savedCells(in: tall) == tallCells)
        #expect(tall.canUndo == false)

        let wide = viewModel(rows: 3, columns: Self.columnCap + 1)
        let wideCells = try savedCells(in: wide)
        wide.deleteTableRow(blockID: blockID(in: wide), rowIndex: 0)
        #expect(try savedCells(in: wide) == wideCells)
        #expect(wide.canUndo == false)
    }

    @Test func gridChangesAreRefusedWhenATruncatedTableHasMergedCells() throws {
        var rows = tableRows(rows: Self.rowCap + 2, columns: 3)
        rows[Self.rowCap + 1].content?[0].attrs = ["colspan": .int(2)]
        let viewModel = viewModel(rows: rows)
        let before = try savedCells(in: viewModel)
        let blockID = blockID(in: viewModel)

        viewModel.insertTableRowAbove(blockID: blockID, rowIndex: 0)
        viewModel.insertTableColumnBefore(blockID: blockID, columnIndex: 0)
        viewModel.deleteTableRow(blockID: blockID, rowIndex: 0)
        viewModel.deleteTableColumn(blockID: blockID, columnIndex: 0)
        #expect(try savedCells(in: viewModel) == before)
        #expect(viewModel.canUndo == false)

        updateCell(in: viewModel, row: 0, column: 0, text: "Edited")
        #expect(try savedCells(in: viewModel).count == before.count)
        #expect(try savedCells(in: viewModel).last == before.last)
    }

    @Test func resolvingACommentKeepsAndUpdatesUndisplayedRows() throws {
        var rows = tableRows(rows: Self.rowCap + 2, columns: 1)
        let comment = ProseMirrorMark(type: "comment", attrs: [
            "commentId": .string("comment-1"),
            "resolved": .bool(false)
        ])
        for row in [0, Self.rowCap + 1] {
            rows[row].content?[0].content?[0].content?[0].marks = [comment]
        }
        let viewModel = viewModel(rows: rows)
        let before = try savedCells(in: viewModel)

        viewModel.setInlineCommentResolved(commentID: "comment-1", isResolved: true)

        #expect(try savedCells(in: viewModel) == before)
        let saved = try #require(viewModel.document.proseMirrorDocument.content.first?.content)
        for row in [0, Self.rowCap + 1] {
            let text = saved[row].content?.first?.content?.first?.content?.first
            #expect(text?.marks?.first?.attrs?["resolved"] == .bool(true))
        }

        viewModel.removeInlineComment(commentID: "comment-1")
        #expect(try savedCells(in: viewModel) == before)
    }

    @Test(arguments: ["bulletList", "image", "codeBlock"])
    func typingInACellNeverFlattensOtherBlocks(type: String) throws {
        let paragraph = ProseMirrorNode(type: "paragraph", content: [ProseMirrorNode(type: "text", text: "Intro")])
        let block = switch type {
        case "bulletList":
            ProseMirrorNode(type: type, content: [ProseMirrorNode(type: "listItem", content: [paragraph])])
        case "codeBlock":
            ProseMirrorNode(type: type, content: [ProseMirrorNode(type: "text", text: "let x = 1")])
        default:
            ProseMirrorNode(type: type, attrs: ["src": .string("/files/a.png")])
        }
        let viewModel = viewModel(rows: [ProseMirrorNode(type: "tableRow", content: [
            ProseMirrorNode(type: "tableCell", content: [paragraph, block])
        ])])

        updateCell(in: viewModel, row: 0, column: 0, text: "x")

        let cell = viewModel.document.proseMirrorDocument.content.first?.content?.first?.content?.first
        #expect(cell?.content?.map(\.type) == ["paragraph", type])
        #expect(viewModel.isDirty == false)
        #expect(viewModel.canUndo == false)
    }

    @Test func unchangedCellTextKeepsItsFormatting() {
        let viewModel = viewModel(rows: [boldRow()])

        updateCell(in: viewModel, row: 0, column: 0, text: "Bold")

        let cell = viewModel.document.proseMirrorDocument.content.first?.content?.first?.content?.first
        #expect(cell?.content?.first?.content?.first?.marks == [ProseMirrorMark(type: "bold")])
        #expect(viewModel.canUndo == false)
    }

    @Test func cellsWithOrdinaryMarksStayEditable() throws {
        let viewModel = viewModel(rows: [boldRow()])

        updateCell(in: viewModel, row: 0, column: 0, text: "Bolder")

        #expect(try savedCells(in: viewModel) == [["Bolder"]])
    }

    private func boldRow() -> ProseMirrorNode {
        ProseMirrorNode(type: "tableRow", content: [
            ProseMirrorNode(type: "tableCell", content: [
                ProseMirrorNode(type: "paragraph", content: [
                    ProseMirrorNode(type: "text", marks: [ProseMirrorMark(type: "bold")], text: "Bold")
                ])
            ])
        ])
    }

    private func tableRows(rows: Int, columns: Int) -> [ProseMirrorNode] {
        (0..<rows).map { row in
            ProseMirrorNode(type: "tableRow", content: (0..<columns).map { column in
                ProseMirrorNode(type: "tableCell", content: [
                    ProseMirrorNode(type: "paragraph", content: [
                        ProseMirrorNode(type: "text", text: "r\(row)c\(column)")
                    ])
                ])
            })
        }
    }

    private func viewModel(rows: Int, columns: Int) -> NativeRichEditorViewModel {
        viewModel(rows: tableRows(rows: rows, columns: columns))
    }

    private func viewModel(rows: [ProseMirrorNode]) -> NativeRichEditorViewModel {
        let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        viewModel.document = NativeEditorDocument(proseMirrorDocument: ProseMirrorDocument(content: [
            ProseMirrorNode(type: "table", content: rows)
        ]))
        viewModel.lastSavedDocument = viewModel.document
        viewModel.resetEditingHistory()
        return viewModel
    }

    private func blockID(in viewModel: NativeRichEditorViewModel) -> UUID {
        viewModel.document.blocks[0].id
    }

    private func updateCell(in viewModel: NativeRichEditorViewModel, row: Int, column: Int, text: String) {
        viewModel.updateTableCell(blockID: blockID(in: viewModel), rowIndex: row, columnIndex: column, text: text)
    }

    /// The text of every cell as it would be saved.
    private func savedCells(in viewModel: NativeRichEditorViewModel) throws -> [[String]] {
        let table = try #require(viewModel.document.proseMirrorDocument.content.first)
        return (table.content ?? []).map { row in
            (row.content ?? []).map { NativeEditorDocument.plainText(in: $0.content ?? []) }
        }
    }
}
