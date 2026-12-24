import Foundation
import SwiftUI
import Testing
@testable import docmostly

@MainActor
struct NativeEditorTableEditingTests {
    @Test func acceptedEditsReportSuccess() throws {
        let viewModel = viewModel(table(rows: 2, columns: 2))
        let actions = NativeEditorTableEditingActions(viewModel: viewModel)
        let blockID = viewModel.document.blocks[0].id

        #expect(actions.updateCell(blockID, 1, 0, "Edited"))
        #expect(try currentTable(in: viewModel).rows[1].cells[0].plainText == "Edited")
        #expect(actions.updateCell(blockID, 1, 0, "Edited"), "Text that is already there needs no reset")
    }

    @Test func refusedEditsAreReportedSoTheFieldCanGoBack() throws {
        var table = table(rows: 1, columns: 2)
        table.rows[0].cells[1] = lockedCell
        let viewModel = viewModel(table)
        let actions = NativeEditorTableEditingActions(viewModel: viewModel)
        let blockID = viewModel.document.blocks[0].id

        #expect(actions.updateCell(blockID, 0, 1, "Lost list") == false)
        #expect(actions.updateCell(blockID, 5, 0, "No such row") == false)
        #expect(actions.updateCell(UUID(), 0, 0, "No such table") == false)

        viewModel.canEdit = false
        #expect(actions.updateCell(blockID, 0, 0, "Read-only page") == false)
        #expect(try currentTable(in: viewModel) == table)
    }

    /// A command must be enabled exactly when the page would carry it out.
    @Test(arguments: TableShape.allCases)
    func rowAndColumnCommandsMatchWhatThePageAccepts(shape: TableShape) throws {
        let table = table(shape)
        let commands = NativeEditorTableGridCommands(table: table)

        #expect(try changes(table) { $0.insertRowBelow($1, 0) } == commands.canInsert)
        #expect(try changes(table) { $0.insertColumnAfter($1, 0) } == commands.canInsert)
        #expect(try changes(table) { $0.deleteRow($1, 0) } == commands.canDelete(table.rows[0]))
        #expect(try changes(table) { $0.deleteColumn($1, 0) } == commands.canDeleteColumn)
    }

    @Test func tabSkipsCellsThatCannotBeEdited() {
        let locked = NativeEditorTableCellCoordinate(rowIndex: 0, columnIndex: 1)
        let destination = { (row: Int, column: Int, direction: NativeEditorTableFocusDirection) in
            NativeEditorTableFocusNavigation.destination(
                from: NativeEditorTableCellCoordinate(rowIndex: row, columnIndex: column),
                direction: direction,
                rowCount: 2,
                columnCount: 2,
                canFocus: { $0 != locked }
            )
        }

        #expect(destination(0, 0, .forward) == .cell(NativeEditorTableCellCoordinate(rowIndex: 1, columnIndex: 0)))
        #expect(destination(1, 0, .backward) == .cell(NativeEditorTableCellCoordinate(rowIndex: 0, columnIndex: 0)))
        #expect(destination(0, 0, .backward) == nil)
    }

    @Test func tabInTheLastCellStaysWhenRowsCannotBeAdded() {
        #expect(NativeEditorTableFocusNavigation.destination(
            from: NativeEditorTableCellCoordinate(rowIndex: 1, columnIndex: 1),
            direction: .forward,
            rowCount: 2,
            columnCount: 2,
            canAppendRow: false
        ) == nil)
    }

    @Test func aDraggedColumnStaysWithinTheWidthsThePageAccepts() {
        #expect(NativeEditorTableLayout.resizedColumnWidth(from: 200, translation: 36.4) == 236)
        #expect(NativeEditorTableLayout.resizedColumnWidth(from: 200, translation: -500) == 96)
        #expect(NativeEditorTableLayout.resizedColumnWidth(from: 200, translation: 500) == 480)
    }

    @Test func draggingPreviewsOneColumn() {
        let widths: [CGFloat] = [184, 200, 184]

        #expect(NativeEditorTableLayout.columnWidths(widths, applying: nil) == widths)
        #expect(NativeEditorTableLayout.columnWidths(
            widths,
            applying: NativeEditorTableColumnResize(columnIndex: 1, width: 300)
        ) == [184, 300, 184])
        #expect(NativeEditorTableLayout.columnWidths(
            widths,
            applying: NativeEditorTableColumnResize(columnIndex: 1, width: 96)
        ) == [184, NativeEditorTableLayout.minimumColumnWidth, 184])
        #expect(NativeEditorTableLayout.columnWidths(
            widths,
            applying: NativeEditorTableColumnResize(columnIndex: 7, width: 300)
        ) == widths)
    }

    @Test func slidingAColumnWidthStoresOneValue() {
        var edit = NativeEditorColumnWidthEdit()
        var stored: [Double] = []

        stored += [edit.setSliding(true, columnIndex: 1)].compactMap(\.self)
        for width in [1.1, 1.4, 1.75] {
            stored += [edit.change(columnIndex: 1, to: width)].compactMap(\.self)
            #expect(edit.applied(to: [nil, 1, nil]) == [nil, width, nil])
        }
        #expect(stored.isEmpty)

        stored += [edit.setSliding(false, columnIndex: 1)].compactMap(\.self)
        #expect(stored == [1.75])
        #expect(edit == NativeEditorColumnWidthEdit())
        #expect(edit.applied(to: [nil, 1, nil]) == [nil, 1, nil])
    }

    @Test func aColumnWidthChangedWithoutSlidingIsStoredAtOnce() {
        var edit = NativeEditorColumnWidthEdit()

        #expect(edit.change(columnIndex: 0, to: 1.05) == 1.05)
        #expect(edit.preview == nil)
    }

    @Test func releasingASliderThatDidNotMoveStoresNothing() {
        var edit = NativeEditorColumnWidthEdit()

        #expect(edit.setSliding(true, columnIndex: 0) == nil)
        #expect(edit.setSliding(false, columnIndex: 0) == nil)
    }
}

extension NativeEditorTableEditingTests {
    nonisolated enum TableShape: CaseIterable, Sendable {
        case plain, singleCell, hiddenRows, hiddenColumns, mergedCells, mergedCellsAndHiddenRows
    }

    private var lockedCell: NativeEditorTableCell {
        NativeEditorTableCell(
            plainText: "Item",
            preservedContent: [ProseMirrorNode(type: "bulletList")],
            isHeader: false,
            backgroundColorName: nil
        )
    }

    private func table(rows: Int, columns: Int) -> NativeEditorTable {
        NativeEditorTable(rows: (0..<rows).map { row in
            NativeEditorTableRow(cells: (0..<columns).map { column in
                NativeEditorTableCell(plainText: "\(row) \(column)", isHeader: false, backgroundColorName: nil)
            })
        })
    }

    private func table(_ shape: TableShape) -> NativeEditorTable {
        var table = shape == .singleCell ? table(rows: 1, columns: 1) : table(rows: 3, columns: 3)
        let hiddenCell = NativeEditorTableNodeFactory.cellNode(from: table.rows[0].cells[0])
        if shape == .hiddenRows || shape == .mergedCellsAndHiddenRows {
            table.undisplayedRows = [
                ProseMirrorNode(type: "tableRow", content: Array(repeating: hiddenCell, count: 3))
            ]
        }
        if shape == .hiddenColumns {
            for index in table.rows.indices {
                table.rows[index].undisplayedCells = [hiddenCell]
            }
        }
        if shape == .mergedCells || shape == .mergedCellsAndHiddenRows {
            table.rows[1].cells[0].rowSpan = 2
        }
        return table
    }

    private func viewModel(_ table: NativeEditorTable) -> NativeRichEditorViewModel {
        let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        viewModel.document = NativeEditorDocument(blocks: [
            NativeEditorBlock(
                kind: .table(table),
                text: AttributedString("Table"),
                alignment: .left,
                rawNode: NativeEditorTableNodeFactory.node(from: table)
            )
        ])
        viewModel.resetEditingHistory()
        return viewModel
    }

    private func currentTable(in viewModel: NativeRichEditorViewModel) throws -> NativeEditorTable {
        let actions = NativeEditorTableEditingActions(viewModel: viewModel)
        return try #require(actions.currentTable(viewModel.document.blocks[0].id))
    }

    private func changes(
        _ table: NativeEditorTable,
        when command: (NativeEditorTableEditingActions, UUID) -> Void
    ) throws -> Bool {
        let viewModel = viewModel(table)
        command(NativeEditorTableEditingActions(viewModel: viewModel), viewModel.document.blocks[0].id)
        return try currentTable(in: viewModel) != table
    }
}
