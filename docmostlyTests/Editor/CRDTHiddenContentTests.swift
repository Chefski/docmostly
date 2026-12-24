import Foundation
import SwiftUI
import Testing
@testable import docmostly

/// Links the editor cannot show stay on their own text, through edits made the way the app makes them.
@MainActor
struct CRDTHiddenContentTests {
    @Test func movedListItemsKeepTheirOwnLinks() async throws {
        let page = try CRDTPageFixture(paragraphs: ["Intro"])
        try page.shared.apply([page.shared.change("""
        const item = (id, number) => {
          const text = new Text();
          text.applyDelta([{ insert: "Call", attributes: { link: { href: `tel:${number}`, target: null } } }]);
          const paragraph = new Element("paragraph");
          paragraph.setAttribute("id", id);
          paragraph.insert(0, [text]);
          const item = new Element("listItem");
          item.insert(0, [paragraph]);
          return item;
        };
        const list = new Element("bulletList");
        list.insert(0, [item("first", 123), item("second", 456)]);
        fragment.insert(1, [list]);
        """)])
        let editor = try await page.openEditor()
        let items = try #require(try page.shared.content[1].content)

        editor.moveBlock(editor.document.blocks[2].id, before: editor.document.blocks[1].id)
        try await editor.waitForPendingCRDTLocalChange()
        try await page.sendPendingUpdates()

        #expect(editor.canEdit)
        #expect(try page.shared.content[1].content?.map(Self.links) == items.reversed().map(Self.links))
    }

    @Test(arguments: [(0, []), (3, ["tel:123"])])
    func deletingOneOfTwoEqualWordsLeavesTheLinkOnItsWord(caret: Int, links: [String]) async throws {
        let page = try CRDTPageFixture(paragraphs: ["foofoo"])
        try page.shared.apply([page.shared.change(Self.linking(from: 0, count: 3))])
        let editor = try await page.openEditor()

        editor.type("foo", caret: caret, inBlock: 0)
        try await editor.waitForPendingCRDTLocalChange()
        try await page.sendPendingUpdates()

        #expect(try page.shared.texts == ["foo"])
        #expect(try page.shared.content.flatMap(Self.links) == links)
    }

    @Test func splittingRightBeforeALinkMovesItToTheNewParagraph() async throws {
        let page = try CRDTPageFixture(paragraphs: ["see Call", "Call"])
        try page.shared.apply([page.shared.change(Self.linking(from: 4, count: 4))])
        let editor = try await page.openEditor()

        editor.splitBlock(editor.document.blocks[0].id, at: 4)
        try await editor.waitForPendingCRDTLocalChange()
        try await page.sendPendingUpdates()

        #expect(try page.shared.texts == ["see ", "Call", "Call"])
        #expect(try page.shared.content.map(Self.links) == [[], ["tel:123"], []])
    }

    @Test func aParagraphKeepsItsLinkWhenItBecomesAHeading() async throws {
        let page = try CRDTPageFixture(paragraphs: ["Call", "Call"])
        try page.shared.apply([page.shared.change(Self.linking(from: 0, count: 4))])
        let editor = try await page.openEditor()

        editor.focus(blockID: editor.document.blocks[0].id)
        editor.setActiveBlockKind(.heading(level: 2))
        try await editor.waitForPendingCRDTLocalChange()
        try await page.sendPendingUpdates()

        #expect(try page.shared.content.map(\.type) == ["heading", "paragraph"])
        #expect(try page.shared.content.map(Self.links) == [["tel:123"], []])
    }

    private static func linking(from start: Int, count: Int) -> String {
        "paragraph.get(0).format(\(start), \(count), { link: { href: 'tel:123', target: null } });"
    }

    private static func links(in node: ProseMirrorNode) -> [String] {
        (node.marks ?? []).compactMap { $0.attrs?["href"]?.stringValue } + (node.content ?? []).flatMap(links)
    }
}
