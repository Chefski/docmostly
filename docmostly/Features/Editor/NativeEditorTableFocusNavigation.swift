import Foundation

nonisolated enum NativeEditorTableFocusDirection: Sendable {
    case forward
    case backward
}

nonisolated enum NativeEditorTableFocusDestination: Equatable, Sendable {
    case cell(NativeEditorTableCellCoordinate)
    case appendRowAndFocus(NativeEditorTableCellCoordinate)
}

nonisolated enum NativeEditorTableFocusNavigation {
    /// The next cell that can be edited. Tab after the last one adds a row, if the table allows it.
    static func destination(
        from coordinate: NativeEditorTableCellCoordinate,
        direction: NativeEditorTableFocusDirection,
        rowCount: Int,
        columnCount: Int,
        canAppendRow: Bool = true,
        canFocus: (NativeEditorTableCellCoordinate) -> Bool = { _ in true }
    ) -> NativeEditorTableFocusDestination? {
        guard rowCount > 0, columnCount > 0 else { return nil }
        let cellCount = rowCount * columnCount
        let step = direction == .forward ? 1 : -1
        var index = coordinate.rowIndex * columnCount + coordinate.columnIndex + step

        while index >= 0, index < cellCount {
            let candidate = NativeEditorTableCellCoordinate(
                rowIndex: index / columnCount,
                columnIndex: index % columnCount
            )
            if canFocus(candidate) {
                return .cell(candidate)
            }
            index += step
        }

        guard direction == .forward, canAppendRow else { return nil }
        return .appendRowAndFocus(NativeEditorTableCellCoordinate(rowIndex: rowCount, columnIndex: 0))
    }
}
