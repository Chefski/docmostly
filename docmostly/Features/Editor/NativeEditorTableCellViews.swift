import SwiftUI

/// A cell of an editable table. Typing in one cell leaves the others unchanged, so SwiftUI skips them.
struct NativeEditorTableEditableCell: View, nonisolated Equatable {
    let blockID: UUID
    let cell: NativeEditorTableCell
    let coordinate: NativeEditorTableCellCoordinate
    let rowCount: Int
    let columnCount: Int
    let width: CGFloat
    /// The width without the drag in progress.
    let committedWidth: CGFloat
    /// Nil unless the selection covers this cell.
    let selection: NativeEditorTableSelection?
    let actions: NativeEditorTableEditingActions
    let focusedCell: FocusState<NativeEditorTableCellCoordinate?>.Binding
    let moveFocus: (NativeEditorTableCellCoordinate, NativeEditorTableFocusDirection) -> Void
    let previewWidth: (Int?) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.blockID == rhs.blockID &&
            lhs.cell == rhs.cell &&
            lhs.coordinate == rhs.coordinate &&
            lhs.rowCount == rhs.rowCount &&
            lhs.columnCount == rhs.columnCount &&
            lhs.width == rhs.width &&
            lhs.committedWidth == rhs.committedWidth &&
            lhs.selection == rhs.selection
    }

    var body: some View {
        content
            .font(NativeEditorTableLayout.font(for: cell))
            .padding(.horizontal, NativeEditorTableLayout.cellHorizontalPadding)
            .padding(.vertical, NativeEditorTableLayout.cellVerticalPadding)
            .frame(
                minWidth: width,
                maxWidth: width,
                minHeight: NativeEditorTableLayout.rowMinimumHeight,
                maxHeight: .infinity,
                alignment: .topLeading
            )
            .background(NativeEditorTableLayout.cellBackground(for: cell))
            .overlay {
                NativeEditorTableSelectionFill(
                    selection: selection,
                    rowIndex: coordinate.rowIndex,
                    columnIndex: coordinate.columnIndex
                )
            }
            .overlay {
                NativeEditorTableSelectionStroke(
                    selection: selection,
                    rowIndex: coordinate.rowIndex,
                    columnIndex: coordinate.columnIndex,
                    rowCount: rowCount,
                    columnCount: columnCount
                )
            }
            .overlay(alignment: .top) {
                NativeEditorTableCellBorder(edge: .top, isVisible: coordinate.rowIndex == 0)
            }
            .overlay(alignment: .leading) {
                NativeEditorTableCellBorder(edge: .leading, isVisible: coordinate.columnIndex == 0)
            }
            .overlay(alignment: .trailing) {
                ZStack(alignment: .trailing) {
                    NativeEditorTableCellBorder(edge: .trailing, isVisible: true)
                    NativeEditorTableColumnResizeHandle(
                        blockID: blockID,
                        columnIndex: coordinate.columnIndex,
                        committedWidth: committedWidth,
                        isActive: selection != nil,
                        actions: actions,
                        previewWidth: previewWidth
                    )
                }
            }
            .overlay(alignment: .bottom) {
                NativeEditorTableCellBorder(edge: .bottom, isVisible: true)
            }
    }

    @ViewBuilder
    private var content: some View {
        if cell.allowsTextEditing {
            NativeEditorTableCellField(text: cell.plainText) { text in
                actions.updateCell(blockID, coordinate.rowIndex, coordinate.columnIndex, text)
            }
            .foregroundStyle(cell.isHeader ? .primary : NativeEditorTableLayout.bodyForeground)
            .focused(focusedCell, equals: coordinate)
            .onKeyPress(.tab, phases: .down) { keyPress in
                moveFocus(coordinate, keyPress.modifiers.contains(.shift) ? .backward : .forward)
                return .handled
            }
        } else {
            NativeEditorTableLockedCellText(text: cell.plainText)
        }
    }
}

/// A cell's text field. When the page refuses an edit, the field goes back to the text the page has.
struct NativeEditorTableCellField: View {
    let text: String
    /// Returns whether the page now has the new text.
    let update: (String) -> Bool

    @State private var refusedText: String?

    var body: some View {
        TextField("Cell", text: editedText, axis: .vertical)
            .textFieldStyle(.plain)
            .lineLimit(1...)
            .onChange(of: refusedText) {
                // The field has shown the refused text for one update, so this counts as a change and resets it.
                refusedText = nil
            }
    }

    private var editedText: Binding<String> {
        Binding {
            refusedText ?? text
        } set: { newText in
            refusedText = update(newText) ? nil : newText
        }
    }
}

/// The text of a cell that holds a list, an image, or another block that a text field would destroy.
private struct NativeEditorTableLockedCellText: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text)
                .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "lock")
                .imageScale(.small)
                .accessibilityHidden(true)
        }
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .help("Read-only cell")
        .accessibilityElement(children: .combine)
        .accessibilityHint("Read-only cell")
    }
}

struct NativeEditorTableReadOnlyCell: View {
    let cell: NativeEditorTableCell?
    let rowIndex: Int
    let columnIndex: Int
    let width: CGFloat

    var body: some View {
        Text(displayText)
            .font(cell.map(NativeEditorTableLayout.font) ?? .callout)
            .foregroundStyle(cell?.isHeader == true ? .primary : NativeEditorTableLayout.bodyForeground)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, NativeEditorTableLayout.cellHorizontalPadding)
            .padding(.vertical, NativeEditorTableLayout.cellVerticalPadding)
            .frame(
                minWidth: width,
                maxWidth: width,
                minHeight: NativeEditorTableLayout.rowMinimumHeight,
                maxHeight: .infinity,
                alignment: .topLeading
            )
            .background(cell.map(NativeEditorTableLayout.cellBackground) ?? Color.clear)
            .overlay(alignment: .top) {
                NativeEditorTableCellBorder(edge: .top, isVisible: rowIndex == 0)
            }
            .overlay(alignment: .leading) {
                NativeEditorTableCellBorder(edge: .leading, isVisible: columnIndex == 0)
            }
            .overlay(alignment: .trailing) {
                NativeEditorTableCellBorder(edge: .trailing, isVisible: true)
            }
            .overlay(alignment: .bottom) {
                NativeEditorTableCellBorder(edge: .bottom, isVisible: true)
            }
    }

    private var displayText: String {
        guard let text = cell?.plainText, text.isEmpty == false else {
            return " "
        }

        return text
    }
}

struct NativeEditorTableMissingCell: View {
    let rowIndex: Int
    let columnIndex: Int
    let width: CGFloat

    var body: some View {
        Color.secondary.opacity(0.04)
            .frame(
                minWidth: width,
                maxWidth: width,
                minHeight: NativeEditorTableLayout.rowMinimumHeight,
                maxHeight: .infinity
            )
            .overlay(alignment: .top) {
                NativeEditorTableCellBorder(edge: .top, isVisible: rowIndex == 0)
            }
            .overlay(alignment: .leading) {
                NativeEditorTableCellBorder(edge: .leading, isVisible: columnIndex == 0)
            }
            .overlay(alignment: .trailing) {
                NativeEditorTableCellBorder(edge: .trailing, isVisible: true)
            }
            .overlay(alignment: .bottom) {
                NativeEditorTableCellBorder(edge: .bottom, isVisible: true)
            }
    }
}

private enum NativeEditorTableCellBorderEdge {
    case top
    case leading
    case trailing
    case bottom
}

private struct NativeEditorTableCellBorder: View {
    let edge: NativeEditorTableCellBorderEdge
    let isVisible: Bool

    var body: some View {
        if isVisible {
            Rectangle()
                .fill(NativeEditorTableLayout.borderStyle)
                .frame(width: isVertical ? 1 : nil, height: isVertical ? nil : 1)
        }
    }

    private var isVertical: Bool {
        edge == .leading || edge == .trailing
    }
}

private struct NativeEditorTableSelectionStroke: View {
    let selection: NativeEditorTableSelection?
    let rowIndex: Int
    let columnIndex: Int
    let rowCount: Int
    let columnCount: Int

    var body: some View {
        if selection?.contains(rowIndex: rowIndex, columnIndex: columnIndex) == true {
            ZStack {
                if showsFullCellStroke {
                    Rectangle()
                        .stroke(NativeEditorTableLayout.selectionAccent, lineWidth: 2)
                }

                if showsTopEdge {
                    NativeEditorTableSelectionEdge(edge: .top)
                }

                if showsLeadingEdge {
                    NativeEditorTableSelectionEdge(edge: .leading)
                }

                if showsTrailingEdge {
                    NativeEditorTableSelectionEdge(edge: .trailing)
                }

                if showsBottomEdge {
                    NativeEditorTableSelectionEdge(edge: .bottom)
                }
            }
            .foregroundStyle(NativeEditorTableLayout.selectionAccent)
            .allowsHitTesting(false)
        }
    }

    private var showsFullCellStroke: Bool {
        selection?.kind == .cell
    }

    private var showsTopEdge: Bool {
        switch selection?.kind {
        case .row:
            true
        case .column:
            rowIndex == 0
        case .cell, nil:
            false
        }
    }

    private var showsLeadingEdge: Bool {
        switch selection?.kind {
        case .row:
            columnIndex == 0
        case .column:
            true
        case .cell, nil:
            false
        }
    }

    private var showsTrailingEdge: Bool {
        switch selection?.kind {
        case .row:
            columnIndex == columnCount - 1
        case .column:
            true
        case .cell, nil:
            false
        }
    }

    private var showsBottomEdge: Bool {
        switch selection?.kind {
        case .row:
            true
        case .column:
            rowIndex == rowCount - 1
        case .cell, nil:
            false
        }
    }
}

private struct NativeEditorTableSelectionEdge: View {
    let edge: NativeEditorTableCellBorderEdge

    var body: some View {
        Rectangle()
            .fill(NativeEditorTableLayout.selectionAccent)
            .frame(width: isVertical ? 2 : nil, height: isVertical ? nil : 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
    }

    private var isVertical: Bool {
        edge == .leading || edge == .trailing
    }

    private var alignment: Alignment {
        switch edge {
        case .top:
            .top
        case .leading:
            .leading
        case .trailing:
            .trailing
        case .bottom:
            .bottom
        }
    }
}
