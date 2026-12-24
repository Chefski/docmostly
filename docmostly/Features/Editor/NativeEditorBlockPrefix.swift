import SwiftUI

struct NativeEditorBlockPrefix: View {
    let kind: NativeEditorBlockKind
    /// Nil when the task cannot be changed.
    var setTaskChecked: ((Bool) -> Void)?

    var body: some View {
        Group {
            switch kind {
            case .bulletListItem:
                Text("•")
            case .orderedListItem(let ordinal):
                Text("\(ordinal.formatted()).")
                    .monospacedDigit()
            case .taskListItem(let isChecked):
                taskListPrefix(isChecked: isChecked)
            case .unsupported:
                Image(systemName: "lock")
                    .accessibilityHidden(true)
            default:
                Text("")
            }
        }
        .font(.body)
        .foregroundStyle(.secondary)
        .frame(width: 28, alignment: .center)
    }

    @ViewBuilder
    private func taskListPrefix(isChecked: Bool) -> some View {
        let title = isChecked ? "Mark Incomplete" : "Mark Complete"
        let systemImage = isChecked ? "checkmark.circle.fill" : "circle"

        if let setTaskChecked {
            Button(title, systemImage: systemImage) {
                setTaskChecked(isChecked == false)
            }
            .labelStyle(.iconOnly)
            .foregroundStyle(isChecked ? DocmostlyTheme.primary : .secondary)
            .buttonStyle(.plain)
            .frame(width: 44, height: 44)
            .contentShape(.interaction, .rect)
        } else {
            Image(systemName: systemImage)
                .foregroundStyle(isChecked ? DocmostlyTheme.primary : .secondary)
                .accessibilityLabel(isChecked ? "Complete task" : "Incomplete task")
        }
    }
}
