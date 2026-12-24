import Foundation

struct NativeEditorTableEditingActions {
    /// The table as the page has it now, or nil if the block is no longer a table.
    let currentTable: (UUID) -> NativeEditorTable?
    /// Returns whether the page now has the new text. The page refuses an edit that would lose other content.
    let updateCell: (UUID, Int, Int, String) -> Bool
    let insertRowBelow: (UUID, Int) -> Void
    let deleteRow: (UUID, Int) -> Void
    let insertColumnAfter: (UUID, Int) -> Void
    let deleteColumn: (UUID, Int) -> Void
    let updateColumnWidth: (UUID, Int, Int) -> Void
}

extension NativeEditorTableEditingActions {
    init(viewModel: NativeRichEditorViewModel) {
        let currentTable: (UUID) -> NativeEditorTable? = { blockID in
            guard case .table(let table) = viewModel.document.blocks.first(where: { $0.id == blockID })?.kind else {
                return nil
            }
            return table
        }
        self.init(
            currentTable: currentTable,
            updateCell: { blockID, rowIndex, columnIndex, text in
                viewModel.updateTableCell(
                    blockID: blockID,
                    rowIndex: rowIndex,
                    columnIndex: columnIndex,
                    text: text
                )
                guard
                    let table = currentTable(blockID),
                    table.rows.indices.contains(rowIndex),
                    table.rows[rowIndex].cells.indices.contains(columnIndex)
                else {
                    return false
                }
                return table.rows[rowIndex].cells[columnIndex].plainText == text
            },
            insertRowBelow: viewModel.insertTableRowBelow,
            deleteRow: viewModel.deleteTableRow,
            insertColumnAfter: viewModel.insertTableColumnAfter,
            deleteColumn: viewModel.deleteTableColumn,
            updateColumnWidth: viewModel.updateTableColumnWidth
        )
    }
}
