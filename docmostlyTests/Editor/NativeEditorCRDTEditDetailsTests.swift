import Foundation
import SwiftUI
import Testing
@testable import docmostly

@MainActor
struct NativeEditorCRDTEditDetailsTests {
    @Test func theCaretIsCountedAsTheRuntimeCounts() throws {
        var mention = AttributedString("@Alice")
        mention[NativeEditorMentionAttribute.self] = NativeEditorMention(label: "Alice", entityType: "user")
        let block = paragraph(id: "typed", text: AttributedString("a") + mention + AttributedString("\n😀b"))
        var after = block
        // Behind the emoji: "a", one mention, one line break, and two code units.
        after.selection = NativeEditorCharacterRange.attributedSelection(for: 9..<9, in: after.text)

        let details = details(from: [block], to: [after], typedBlockID: after.id)

        #expect(details.caret == .init(textBlockID: "typed", offset: 5))
        #expect(details.previousTextBlockIDs == nil)
    }

    @Test func anEditWithoutACaretListsThePreviousBlocks() {
        let first = paragraph(id: "first", text: "One")
        let unsaved = NativeEditorBlock(kind: .paragraph, text: "Two", alignment: .left)

        let details = details(from: [first, unsaved], to: [unsaved, first])

        #expect(details.caret == nil)
        #expect(details.previousTextBlockIDs == ["first", NativeEditorDocument.textBlockID(of: unsaved)])
        #expect(details.renamedTextBlockIDs.isEmpty)
    }

    @Test func aBlockSavedUnderANewIDIsReportedAsRenamed() throws {
        let before = paragraph(id: "kept", text: "Title")
        var after = before
        after.kind = .heading(level: 1)

        let details = details(from: [before], to: [after])

        let newID = try #require(NativeEditorDocument.textBlockID(of: after))
        #expect(newID != "kept")
        #expect(details.renamedTextBlockIDs == [newID: "kept"])
    }

    @Test func idsMadeFromAPlaceInATableAreReported() {
        let table = { (texts: [String]) in
            NativeEditorTable(rows: texts.map { text in
                NativeEditorTableRow(cells: [
                    NativeEditorTableCell(plainText: text, isHeader: false, backgroundColorName: nil)
                ])
            })
        }
        let id = UUID()
        let block = { (texts: [String]) in
            NativeEditorBlock(
                id: id,
                kind: .table(table(texts)),
                text: "Table",
                alignment: .left,
                rawNode: NativeEditorTableNodeFactory.node(from: table(texts))
            )
        }

        let details = details(from: [block(["A"])], to: [block(["", "A"])])

        let savedIDs = NativeEditorDocument.textBlockIDs(in: [NativeEditorDocument.node(from: block(["", "A"]))])
        #expect(Set(details.generatedTextBlockIDs) == Set(savedIDs.compactMap(\.self)))
        #expect(details.generatedTextBlockIDs.isEmpty == false)
    }

    private func paragraph(id: String, text: AttributedString) -> NativeEditorBlock {
        NativeEditorBlock(
            kind: .paragraph,
            text: text,
            alignment: .left,
            rawNode: ProseMirrorNode(type: "paragraph", attrs: ["id": .string(id)])
        )
    }

    private func details(
        from before: [NativeEditorBlock],
        to after: [NativeEditorBlock],
        typedBlockID: UUID? = nil
    ) -> NativeEditorCRDTEditDetails {
        let snapshots = [before, after].map { blocks in
            NativeEditorHistorySnapshot(
                title: "Page",
                document: NativeEditorDocument(blocks: blocks),
                isTitleFocused: false
            )
        }
        return NativeEditorCRDTEditDetails(change: NativeEditorCRDTLocalChange(
            before: snapshots[0],
            after: snapshots[1],
            typedBlockID: typedBlockID
        ))
    }
}
