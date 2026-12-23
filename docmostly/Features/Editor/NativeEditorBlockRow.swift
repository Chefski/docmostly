import SwiftUI

struct NativeEditorBlockRow: View, nonisolated Equatable {
    let inputs: NativeEditorBlockRowInputs
    let blockAccess: NativeEditorBlockAccess
    let actions: NativeEditorBlockRowActions

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.inputs == rhs.inputs
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if showsControls {
                VStack(spacing: 4) {
                    Button(
                        "Select Block",
                        systemImage: inputs.isSelected ? "checkmark.square" : "square.dashed",
                        action: actions.select
                    )
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(inputs.isSelected ? DocmostlyTheme.primary : .secondary)
                        .frame(width: 44, height: 44)
                        .draggable(block.id.uuidString)

                    if hasVisiblePrefix {
                        NativeEditorBlockPrefix(kind: block.kind, setTaskChecked: setTaskChecked)
                            .frame(width: 24, alignment: .center)
                    }
                }
            } else if hasVisiblePrefix {
                NativeEditorBlockPrefix(kind: block.kind, setTaskChecked: setTaskChecked)
                    .frame(width: 24, alignment: .center)
            }

            if usesTextInputSurface {
                NativeEditorBlockTextSurface(kind: block.kind) {
                    NativeEditorTextInputView(
                        block: block,
                        blockAccess: blockAccess,
                        textRestorationToken: inputs.textRestorationToken,
                        isEditable: inputs.isReadOnly == false,
                        isFocused: inputs.isActive,
                        focusRequestID: inputs.focusRequestID,
                        retainsResponderDuringFocusHandoff: inputs.retainsResponderDuringFocusHandoff,
                        focusChanged: actions.textInputFocusChanged,
                        typingInlineMarks: inputs.typingInlineMarks,
                        invalidateTypingContext: actions.invalidateInlineTypingContext,
                        accessibilityLabel: block.kind.accessibilityLabel,
                        actions: NativeEditorTextInputActions(
                            handleReturn: handleReturn,
                            insertHardBreak: actions.insertHardBreak,
                            mergeBlockBackward: actions.mergeBlockBackward,
                            history: actions.history
                        ),
                        remotePresenceSegments: inputs.remotePresenceSegments
                    )
                        .frame(maxWidth: .infinity, minHeight: minimumEditorHeight, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .onChange(of: inputs.selection) { _, _ in
                            actions.selectionChanged()
                        }
                }
            } else {
                NativeEditorRichBlockPreviewView(
                    block: block,
                    tableActions: inputs.isReadOnly ? nil : actions.table,
                    richBlockActions: showsControls ? actions.richBlock : nil,
                    pageID: inputs.pageID,
                    spaceID: inputs.spaceID,
                    serverURLString: inputs.serverURLString,
                    presenceProjection: inputs.presenceProjection,
                    presenceScope: inputs.presenceScope,
                    presenceBlockIndex: inputs.blockIndex
                )
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if showsControls {
                Menu {
                    Button("Insert Below", systemImage: "plus", action: actions.insertBelow)
                    Button("Delete Block", systemImage: "trash", role: .destructive, action: actions.delete)
                } label: {
                    Label("Block Actions", systemImage: "ellipsis")
                }
                .labelStyle(.iconOnly)
                .menuStyle(.button)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, rowVerticalPadding)
        .padding(.leading, blockIndentPadding)
        .background {
            (inputs.isSelected ? DocmostlyTheme.primaryTint : Color.clear)
                .clipShape(.rect(cornerRadius: 8))
                .contentShape(.rect)
                .onLongPressGesture {
                    guard inputs.isReadOnly == false else { return }
                    actions.showControls()
                }
        }
        .dropDestination(for: String.self) { blockIDs, _ in
            guard inputs.isReadOnly == false else { return false }
            guard let rawBlockID = blockIDs.first else { return false }
            let movedBlockID = UUID(uuidString: rawBlockID)

            if let movedBlockID {
                actions.moveBefore(movedBlockID)
                return true
            }

            return actions.dropText(rawBlockID)
        }
        .contextMenu {
            if inputs.isReadOnly == false {
                Button("Select Block", systemImage: "checkmark.square", action: actions.select)
                Button("Insert Below", systemImage: "plus", action: actions.insertBelow)
                Divider()
                Button("Delete Block", systemImage: "trash", role: .destructive, action: actions.delete)
            }
        }
        #if os(macOS)
        .onDeleteCommand {
            guard inputs.isReadOnly == false, inputs.isSelected else { return }
            actions.delete()
        }
        #endif
        .accessibilityAction(named: "Show Block Actions") {
            guard inputs.isReadOnly == false else { return }
            actions.showControls()
        }
        .accessibilityAction(named: "Insert Block Below") {
            guard inputs.isReadOnly == false else { return }
            actions.insertBelow()
        }
        .accessibilityAction(named: "Delete Block") {
            guard inputs.isReadOnly == false else { return }
            actions.delete()
        }
        .onChange(of: block) { _, _ in
            actions.blockChanged()
        }
    }

    private var block: NativeEditorBlock {
        inputs.block
    }

    private var setTaskChecked: ((Bool) -> Void)? {
        guard NativeEditorBlockRowPolicy.allowsTaskToggle(isReadOnly: inputs.isReadOnly) else { return nil }
        return { isChecked in
            guard var block = blockAccess.read(), case .taskListItem = block.kind else { return }
            block.kind = .taskListItem(isChecked: isChecked)
            blockAccess.write(block)
        }
    }

    private var minimumEditorHeight: CGFloat {
        guard block.text.characters.isEmpty else {
            return 0
        }

        return switch block.kind {
        case .heading:
            44
        case .codeBlock:
            76
        default:
            28
        }
    }

    private var usesTextInputSurface: Bool {
        NativeEditorBlockRowPolicy.usesTextInputSurface(block: block)
    }

    private var showsControls: Bool {
        inputs.isReadOnly == false && (inputs.isShowingControls || inputs.isSelected)
    }

    private var hasVisiblePrefix: Bool {
        NativeEditorBlockRowPolicy.hasVisiblePrefix(kind: block.kind)
    }

    private var blockIndentPadding: CGFloat {
        CGFloat(block.indentLevel) * 22
    }

    private var rowVerticalPadding: CGFloat {
        switch block.kind {
        case .bulletListItem, .orderedListItem, .taskListItem:
            0
        case .divider:
            6
        default:
            2
        }
    }

    private func handleReturn(_ selection: Range<Int>) -> Bool {
        let block = blockAccess.read() ?? block
        return switch NativeEditorReturnKeyBehavior.resolve(
            kind: block.kind,
            text: block.text,
            selection: selection
        ) {
        case .splitBlock:
            actions.splitBlock(selection)
        case .insertHardBreak:
            actions.insertHardBreak(selection)
        }
    }
}
