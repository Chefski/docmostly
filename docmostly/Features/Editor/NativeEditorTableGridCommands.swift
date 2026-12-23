import Foundation

/// Which row and column commands the page accepts for a table. It ignores the others, so they are disabled.
nonisolated struct NativeEditorTableGridCommands: Equatable {
    let canInsert: Bool
    let canDeleteColumn: Bool
    private let canDeleteRow: Bool

    init(table: NativeEditorTable) {
        canInsert = table.allowsGridChanges
        canDeleteColumn = canInsert && table.columnCount > 1 && table.undisplayedRows.isEmpty
        canDeleteRow = canInsert && table.rows.count > 1
    }

    func canDelete(_ row: NativeEditorTableRow) -> Bool {
        canDeleteRow && row.undisplayedCells.isEmpty
    }
}

/// A column width that is being dragged and is not stored in the table yet.
nonisolated struct NativeEditorTableColumnResize: Equatable {
    let columnIndex: Int
    let width: Int
}
