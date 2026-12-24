import SwiftUI

struct NativeEditorTableReadOnlyGrid: View {
    let table: NativeEditorTable
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    var body: some View {
        let columnCount = table.columnCount
        if table.rows.isEmpty || columnCount == 0 {
            NativeEditorEmptyTableView()
        } else {
            let columnWidths = (0..<columnCount).map { columnWidth(for: $0) }

            ScrollView(.horizontal) {
                VStack(spacing: 0) {
                    ForEach(table.rows.indices, id: \.self) { rowIndex in
                        NativeEditorTableRowLayout(columnWidths: columnWidths) {
                            ForEach(0..<columnCount, id: \.self) { columnIndex in
                                NativeEditorTableReadOnlyCell(
                                    cell: cell(rowIndex: rowIndex, columnIndex: columnIndex),
                                    rowIndex: rowIndex,
                                    columnIndex: columnIndex,
                                    width: columnWidths[columnIndex]
                                )
                            }
                        }
                    }
                }
                .padding(.vertical, NativeEditorTableLayout.gridVerticalPadding)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func cell(rowIndex: Int, columnIndex: Int) -> NativeEditorTableCell? {
        guard table.rows.indices.contains(rowIndex),
              table.rows[rowIndex].cells.indices.contains(columnIndex) else {
            return nil
        }

        return table.rows[rowIndex].cells[columnIndex]
    }

    private func columnWidth(for columnIndex: Int) -> CGFloat {
        NativeEditorTableLayout.columnWidth(
            for: table,
            columnIndex: columnIndex,
            isCompactWidth: isCompactWidth
        )
    }

    private var isCompactWidth: Bool {
        #if os(iOS)
        horizontalSizeClass == .compact
        #else
        false
        #endif
    }
}

struct NativeEditorTableEditableGrid: View {
    let blockID: UUID
    let table: NativeEditorTable
    let actions: NativeEditorTableEditingActions
    @Binding var selection: NativeEditorTableSelection?
    let focusedCell: FocusState<NativeEditorTableCellCoordinate?>.Binding
    let isCompactWidth: Bool
    let moveFocus: (NativeEditorTableCellCoordinate, NativeEditorTableFocusDirection) -> Void

    /// The column being dragged. The table itself changes once, when the drag ends.
    @State private var resize: NativeEditorTableColumnResize?

    var body: some View {
        let columnCount = table.columnCount
        if table.rows.isEmpty || columnCount == 0 {
            NativeEditorEditableEmptyTableView(blockID: blockID, actions: actions)
        } else {
            let committedWidths = (0..<columnCount).map { columnIndex in
                NativeEditorTableLayout.columnWidth(
                    for: table,
                    columnIndex: columnIndex,
                    isCompactWidth: isCompactWidth
                )
            }
            let columnWidths = NativeEditorTableLayout.columnWidths(committedWidths, applying: resize)
            let commands = NativeEditorTableGridCommands(table: table)

            ScrollView(.horizontal) {
                VStack(spacing: 0) {
                    NativeEditorTableColumnHandleRow(
                        blockID: blockID,
                        commands: commands,
                        actions: actions,
                        selection: $selection,
                        columnWidths: columnWidths
                    )

                    ForEach(table.rows.indices, id: \.self) { rowIndex in
                        let row = table.rows[rowIndex]

                        NativeEditorTableRowLayout(
                            columnWidths: [NativeEditorTableLayout.rowHandleWidth] + columnWidths
                        ) {
                            NativeEditorTableRowHandle(
                                blockID: blockID,
                                rowIndex: rowIndex,
                                canInsert: commands.canInsert,
                                canDelete: commands.canDelete(row),
                                isSelected: selection == .row(rowIndex),
                                actions: actions,
                                select: select
                            )
                            .skippingEqualUpdates()

                            ForEach(0..<columnCount, id: \.self) { columnIndex in
                                if row.cells.indices.contains(columnIndex) {
                                    NativeEditorTableEditableCell(
                                        blockID: blockID,
                                        cell: row.cells[columnIndex],
                                        coordinate: NativeEditorTableCellCoordinate(
                                            rowIndex: rowIndex,
                                            columnIndex: columnIndex
                                        ),
                                        rowCount: table.rows.count,
                                        columnCount: columnCount,
                                        width: columnWidths[columnIndex],
                                        committedWidth: committedWidths[columnIndex],
                                        selection: selection(containing: rowIndex, columnIndex),
                                        actions: actions,
                                        focusedCell: focusedCell,
                                        moveFocus: moveFocus,
                                        previewWidth: { width in
                                            resize = width.map {
                                                NativeEditorTableColumnResize(columnIndex: columnIndex, width: $0)
                                            }
                                        }
                                    )
                                    .skippingEqualUpdates()
                                } else {
                                    NativeEditorTableMissingCell(
                                        rowIndex: rowIndex,
                                        columnIndex: columnIndex,
                                        width: columnWidths[columnIndex]
                                    )
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, NativeEditorTableLayout.gridVerticalPadding)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func select(_ selection: NativeEditorTableSelection) {
        self.selection = selection
    }

    /// The selection if it covers a cell. Other cells get nil, so moving the selection leaves them unchanged.
    private func selection(containing rowIndex: Int, _ columnIndex: Int) -> NativeEditorTableSelection? {
        guard let selection, selection.contains(rowIndex: rowIndex, columnIndex: columnIndex) else { return nil }
        return selection
    }
}
