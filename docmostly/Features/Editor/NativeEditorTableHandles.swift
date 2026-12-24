import SwiftUI

struct NativeEditorTableColumnHandleRow: View {
    let blockID: UUID
    let commands: NativeEditorTableGridCommands
    let actions: NativeEditorTableEditingActions
    @Binding var selection: NativeEditorTableSelection?
    let columnWidths: [CGFloat]

    var body: some View {
        NativeEditorTableRowLayout(
            columnWidths: [NativeEditorTableLayout.rowHandleWidth] + columnWidths,
            minimumHeight: NativeEditorTableLayout.columnHandleHeight
        ) {
            Color.clear
                .frame(
                    width: NativeEditorTableLayout.rowHandleWidth,
                    height: NativeEditorTableLayout.columnHandleHeight
                )

            ForEach(columnWidths.indices, id: \.self) { columnIndex in
                NativeEditorTableColumnHandle(
                    blockID: blockID,
                    commands: commands,
                    actions: actions,
                    columnIndex: columnIndex,
                    width: columnWidths[columnIndex],
                    isSelected: selection == .column(columnIndex),
                    selection: $selection
                )
            }
        }
    }
}

private struct NativeEditorTableColumnHandle: View {
    let blockID: UUID
    let commands: NativeEditorTableGridCommands
    let actions: NativeEditorTableEditingActions
    let columnIndex: Int
    let width: CGFloat
    let isSelected: Bool
    @Binding var selection: NativeEditorTableSelection?

    var body: some View {
        Menu {
            Button("Delete Column", systemImage: "rectangle.badge.minus") {
                selection = .column(columnIndex)
                actions.deleteColumn(blockID, columnIndex)
            }
            .disabled(commands.canDeleteColumn == false)

            Button("Add Column", systemImage: "rectangle.badge.plus") {
                selection = .column(columnIndex)
                actions.insertColumnAfter(blockID, columnIndex)
            }
            .disabled(commands.canInsert == false)
        } label: {
            Image(systemName: "ellipsis")
                .accessibilityLabel("Column \(columnIndex + 1) actions")
        }
        .buttonStyle(.plain)
        .font(.caption.bold())
        .foregroundStyle(
            isSelected ? NativeEditorTableLayout.selectionAccent : NativeEditorTableLayout.handleForeground
        )
        .frame(width: width, height: NativeEditorTableLayout.columnHandleHeight)
        .help("Column \(columnIndex + 1) actions")
    }
}

struct NativeEditorTableRowHandle: View, nonisolated Equatable {
    let blockID: UUID
    let rowIndex: Int
    let canInsert: Bool
    let canDelete: Bool
    let isSelected: Bool
    let actions: NativeEditorTableEditingActions
    let select: (NativeEditorTableSelection) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.blockID == rhs.blockID &&
            lhs.rowIndex == rhs.rowIndex &&
            lhs.canInsert == rhs.canInsert &&
            lhs.canDelete == rhs.canDelete &&
            lhs.isSelected == rhs.isSelected
    }

    var body: some View {
        Menu {
            Button("Delete Row", systemImage: "rectangle.badge.minus") {
                select(.row(rowIndex))
                actions.deleteRow(blockID, rowIndex)
            }
            .disabled(canDelete == false)

            Button("Add Row", systemImage: "rectangle.badge.plus") {
                select(.row(rowIndex))
                actions.insertRowBelow(blockID, rowIndex)
            }
            .disabled(canInsert == false)
        } label: {
            Image(systemName: "ellipsis")
                .rotationEffect(.degrees(90))
                .accessibilityLabel("Row \(rowIndex + 1) actions")
        }
        .buttonStyle(.plain)
        .font(.caption.bold())
        .foregroundStyle(
            isSelected ? NativeEditorTableLayout.selectionAccent : NativeEditorTableLayout.handleForeground
        )
        .frame(width: NativeEditorTableLayout.rowHandleWidth)
        .frame(
            minHeight: NativeEditorTableLayout.rowMinimumHeight,
            maxHeight: .infinity
        )
        .help("Row \(rowIndex + 1) actions")
    }
}

struct NativeEditorTableColumnResizeHandle: View {
    let blockID: UUID
    let columnIndex: Int
    let committedWidth: CGFloat
    let isActive: Bool
    let actions: NativeEditorTableEditingActions
    /// Shows a width while dragging. Nil when the drag has ended or was cancelled.
    let previewWidth: (Int?) -> Void

    @GestureState private var translation: CGFloat?

    var body: some View {
        Rectangle()
            .fill(isActive ? NativeEditorTableLayout.selectionAccent.opacity(0.80) : Color.clear)
            .frame(width: NativeEditorTableLayout.resizeHandleWidth)
            .contentShape(.rect)
            .gesture(
                // The handle moves with the column, so only global coordinates give a steady distance.
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .updating($translation) { value, translation, _ in
                        translation = value.translation.width
                    }
                    .onEnded { value in
                        actions.updateColumnWidth(blockID, columnIndex, width(after: value.translation.width))
                    }
            )
            .onChange(of: translation) { _, translation in
                previewWidth(translation.map(width(after:)))
            }
            .accessibilityLabel("Resize column \(columnIndex + 1)")
            .help("Resize column \(columnIndex + 1)")
    }

    private func width(after translation: CGFloat) -> Int {
        NativeEditorTableLayout.resizedColumnWidth(from: committedWidth, translation: translation)
    }
}
