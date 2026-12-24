import SwiftUI

private struct NativeEditorTableToolbarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.caption)
            .foregroundStyle(.primary)
            .padding(.horizontal, 8)
            .frame(minHeight: 28)
            .background(backgroundColor(isPressed: configuration.isPressed), in: .capsule)
    }

    private func backgroundColor(isPressed: Bool) -> Color {
        isPressed ? DocmostlyTheme.primaryTint : Color.secondary.opacity(0.08)
    }
}

struct NativeEditorEmptyTableView: View {
    var body: some View {
        Label("Empty table", systemImage: "tablecells")
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .overlay {
                Rectangle()
                    .stroke(NativeEditorTableLayout.outerBorderStyle, lineWidth: 1)
            }
    }
}

struct NativeEditorEditableEmptyTableView: View {
    let blockID: UUID
    let actions: NativeEditorTableEditingActions

    var body: some View {
        HStack(spacing: 8) {
            Label("Empty table", systemImage: "tablecells")
                .font(.callout)
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)

            Button("Add row", systemImage: "arrow.down.to.line") {
                actions.insertRowBelow(blockID, 0)
            }

            Button("Add column", systemImage: "arrow.right.to.line") {
                actions.insertColumnAfter(blockID, 0)
            }
        }
        .buttonStyle(NativeEditorTableToolbarButtonStyle())
        .padding()
        .overlay {
            Rectangle()
                .stroke(NativeEditorTableLayout.outerBorderStyle, lineWidth: 1)
        }
    }
}
