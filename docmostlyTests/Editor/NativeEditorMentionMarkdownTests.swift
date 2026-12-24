import Foundation
import SwiftUI
import Testing
@testable import docmostly

@MainActor
struct NativeEditorMentionMarkdownTests {
    @Test func pasteMarkdownDocmostPageLinksCreatesMentionAtoms() throws {
        let intro = NativeEditorBlock(kind: .paragraph, text: AttributedString("Intro"), alignment: .left)
        let viewModel = configuredViewModel(blocks: [intro])
        viewModel.focus(blockID: intro.id)

        viewModel.pasteMarkdown(
            "Discuss [Roadmap](https://docs.example.com/s/product/p/native-roadmap-abc123#shipping) today"
        )

        let inlineNodes = viewModel.document.proseMirrorDocument.content.last?.content ?? []
        #expect(inlineNodes.map(\.type) == ["text", "mention", "text"])
        #expect(inlineNodes[0].text == "Discuss ")
        #expect(inlineNodes[2].text == " today")

        let attrs = try #require(inlineNodes[1].attrs)
        #expect(attrs["label"] == .string("Roadmap"))
        #expect(attrs["entityType"] == .string("page"))
        #expect(attrs["entityId"] == .string("abc123"))
        #expect(attrs["slugId"] == .string("abc123"))
        #expect(attrs["anchorId"] == .string("shipping"))
        #expect(attrs["id"]?.stringValue?.isEmpty == false)
    }

    @Test func pasteMarkdownBareDocmostPageURLCreatesMentionAtom() throws {
        let intro = NativeEditorBlock(kind: .paragraph, text: AttributedString("Intro"), alignment: .left)
        let viewModel = configuredViewModel(blocks: [intro])
        viewModel.focus(blockID: intro.id)

        viewModel.pasteMarkdown("https://docs.example.com/s/product/p/native-roadmap-abc123#shipping")

        let inlineNodes = viewModel.document.proseMirrorDocument.content.last?.content ?? []
        #expect(inlineNodes.map(\.type) == ["mention"])

        let attrs = try #require(inlineNodes[0].attrs)
        #expect(attrs["label"] == .string("native-roadmap"))
        #expect(attrs["entityType"] == .string("page"))
        #expect(attrs["entityId"] == .string("abc123"))
        #expect(attrs["slugId"] == .string("abc123"))
        #expect(attrs["anchorId"] == .string("shipping"))
    }

    @Test func pasteMarkdownRepeatedPageLinksUseUniqueDocmostNodeIdentifiers() {
        let intro = NativeEditorBlock(kind: .paragraph, text: AttributedString("Intro"), alignment: .left)
        let viewModel = configuredViewModel(blocks: [intro])
        viewModel.focus(blockID: intro.id)

        viewModel.pasteMarkdown(
            """
            Discuss [Roadmap](https://docs.example.com/s/product/p/native-roadmap-abc123) and \
            [Roadmap](https://docs.example.com/s/product/p/native-roadmap-abc123) today
            """
        )

        let mentionIdentifiers = viewModel.document.proseMirrorDocument.content.last?.content?
            .filter { $0.type == "mention" }
            .compactMap { $0.attrs?["id"]?.stringValue } ?? []

        #expect(mentionIdentifiers.count == 2)
        #expect(Set(mentionIdentifiers).count == 2)
        let allIdentifiersUseDocmostShape = mentionIdentifiers.allSatisfy(\.isDocmostMentionNodeIdentifier)
        #expect(allIdentifiersUseDocmostShape)
    }

    @Test func pasteMarkdownPageMentionsPreservesSurroundingInlineMarks() {
        let intro = NativeEditorBlock(kind: .paragraph, text: AttributedString("Intro"), alignment: .left)
        let viewModel = configuredViewModel(blocks: [intro])
        viewModel.focus(blockID: intro.id)

        viewModel.pasteMarkdown(
            """
            Discuss **urgent** [spec](https://example.com/spec) before \
            [Roadmap](https://docs.example.com/s/product/p/native-roadmap-abc123) now
            """
        )

        let inlineNodes = viewModel.document.proseMirrorDocument.content.last?.content ?? []
        #expect(inlineNodes.map(\.type) == ["text", "text", "text", "text", "text", "mention", "text"])
        #expect(inlineNodes[1].text == "urgent")
        #expect(inlineNodes[1].marks?.contains(ProseMirrorMark(type: "bold")) == true)
        #expect(inlineNodes[3].text == "spec")
        #expect(
            inlineNodes[3].marks?.contains(
                ProseMirrorMark(type: "link", attrs: ["href": .string("https://example.com/spec")])
            ) == true
        )
    }

    @Test func documentMarkdownConversionPreservesMentionAtomsAsDocmostLinks() {
        var text = AttributedString("Discuss ")
        var mentionText = AttributedString("Roadmap")
        mentionText[NativeEditorMentionAttribute.self] = NativeEditorMention(
            identifier: "mention-1",
            label: "Roadmap",
            entityType: "page",
            entityID: "page-1",
            slugID: "abc123",
            anchorID: "shipping"
        )
        text += mentionText
        text += AttributedString(" today")

        let block = NativeEditorBlock(kind: .paragraph, text: text, alignment: .left)
        let viewModel = configuredViewModel(blocks: [block])

        #expect(viewModel.markdownForDocument() == "Discuss [Roadmap](/p/abc123#shipping) today")
    }

    @Test func documentMarkdownConversionPreservesUserMentionAtomsAsDocmostHTML() {
        var text = AttributedString("Discuss ")
        var mentionText = AttributedString("@Taylor")
        mentionText[NativeEditorMentionAttribute.self] = NativeEditorMention(
            identifier: "mention-1",
            label: "Taylor",
            entityType: "user",
            entityID: "user-1",
            creatorID: "creator-1"
        )
        text += mentionText
        text += AttributedString(" today")

        let block = NativeEditorBlock(kind: .paragraph, text: text, alignment: .left)
        let viewModel = configuredViewModel(blocks: [block])
        let mentionHTML = userMentionHTML()

        #expect(viewModel.markdownForDocument() == "Discuss \(mentionHTML) today")
    }

    @Test func pasteMarkdownDocmostUserMentionHTMLCreatesMentionAtom() throws {
        let intro = NativeEditorBlock(kind: .paragraph, text: AttributedString("Intro"), alignment: .left)
        let viewModel = configuredViewModel(blocks: [intro])
        viewModel.focus(blockID: intro.id)
        let mentionHTML = userMentionHTML()

        viewModel.pasteMarkdown("Discuss \(mentionHTML) today")

        let inlineNodes = viewModel.document.proseMirrorDocument.content.last?.content ?? []
        #expect(inlineNodes.map(\.type) == ["text", "mention", "text"])
        #expect(inlineNodes[0].text == "Discuss ")
        #expect(inlineNodes[2].text == " today")

        let attrs = try #require(inlineNodes[1].attrs)
        #expect(attrs["id"] == .string("mention-1"))
        #expect(attrs["label"] == .string("Taylor"))
        #expect(attrs["entityType"] == .string("user"))
        #expect(attrs["entityId"] == .string("user-1"))
        #expect(attrs["creatorId"] == .string("creator-1"))
    }

    @Test func pasteMarkdownDocmostUserMentionHTMLAllowsLiteralSpanTextBeforeClosingSpan() throws {
        let intro = NativeEditorBlock(kind: .paragraph, text: AttributedString("Intro"), alignment: .left)
        let viewModel = configuredViewModel(blocks: [intro])
        viewModel.focus(blockID: intro.id)
        let mentionHTML = #"<span data-type="mention" data-id="mention-1" data-label="Taylor" "# +
            #"data-entity-type="user" data-entity-id="user-1">"# +
            "@Taylor `<span>`</span>"

        viewModel.pasteMarkdown("Discuss \(mentionHTML) today")

        let inlineNodes = viewModel.document.proseMirrorDocument.content.last?.content ?? []
        #expect(inlineNodes.map(\.type) == ["text", "mention", "text"])
        #expect(inlineNodes[0].text == "Discuss ")
        #expect(inlineNodes[2].text == " today")

        let attrs = try #require(inlineNodes[1].attrs)
        #expect(attrs["id"] == .string("mention-1"))
        #expect(attrs["label"] == .string("Taylor"))
        #expect(attrs["entityType"] == .string("user"))
        #expect(attrs["entityId"] == .string("user-1"))
    }

    @Test(arguments: [
        "The p/e ratio is high",
        "Read docs/p/readme.md first",
        "https://www.instagram.com/p/Cabc123/",
        "See https://example.com/p/some-post for more"
    ])
    func textThatOnlyLooksLikeAPageRouteStaysText(_ markdown: String) throws {
        let block = try #require(NativeEditorMarkdownParser.blocks(from: markdown).first)

        #expect(String(block.text.characters) == markdown)
        #expect(block.text.runs.allSatisfy { $0[NativeEditorMentionAttribute.self] == nil })
    }

    @Test func linkToAnotherSiteKeepsItsAddress() throws {
        let block = try #require(NativeEditorMarkdownParser.blocks(
            from: "[photo](https://www.instagram.com/p/Cabc123/)"
        ).first)
        let run = try #require(block.text.runs.first)

        #expect(String(block.text.characters) == "photo")
        #expect(run[NativeEditorMentionAttribute.self] == nil)
        #expect(run.link?.absoluteString == "https://www.instagram.com/p/Cabc123/")
    }

    @Test(arguments: [
        "/p/roadmap-abc123",
        "/s/product/p/roadmap-abc123",
        "https://docs.example.com/s/product/p/roadmap-abc123",
        "https://example.com/docs/s/product/p/roadmap-abc123",
        "[Roadmap](/p/roadmap-abc123)"
    ])
    func docmostPageRoutesBecomeMentions(_ markdown: String) throws {
        let block = try #require(NativeEditorMarkdownParser.blocks(from: markdown).first)
        let mention = try #require(block.text.runs.first?[NativeEditorMentionAttribute.self])

        #expect(mention.slugID == "abc123")
    }

    @Test(arguments: [
        #"<a href="https://example.com">x</a>"#,
        #"<span data-comment-id="c1">x</span>"#,
        #"<span data-type="status" data-color="green">x</span>"#,
        #"<span data-type="mention" data-entity-type="user" data-id="1">x</span>"#,
        "[Roadmap](/p/roadmap-abc123)",
        "open /p/roadmap-abc123 now"
    ])
    func docmostSyntaxInsideInlineCodeStaysCode(_ code: String) throws {
        let markdown = "Write `\(code)` here"
        let block = try #require(NativeEditorMarkdownParser.blocks(from: markdown).first)
        let codeRun = try #require(block.text.runs.first { $0.inlinePresentationIntent == .code })

        #expect(String(block.text.characters) == "Write \(code) here")
        #expect(String(block.text[codeRun.range].characters) == code)
        #expect(NativeEditorMarkdownParser.markdown(from: [block]) == markdown)
    }

    @Test func literalBacktickDoesNotHideLaterTags() throws {
        let block = try #require(NativeEditorMarkdownParser.blocks(from: "One \\` tick, <u>under</u>").first)

        #expect(String(block.text.characters) == "One ` tick, under")
        #expect(block.text.runs.contains { $0.underlineStyle != nil })
    }

    private func userMentionHTML() -> String {
        #"<span data-type="mention" data-id="mention-1" data-label="Taylor" "# +
            #"data-entity-type="user" data-entity-id="user-1" data-creator-id="creator-1">"# +
            "@Taylor</span>"
    }

    private func configuredViewModel(blocks: [NativeEditorBlock]) -> NativeRichEditorViewModel {
        let viewModel = NativeRichEditorViewModel(pageID: "page-1", initialTitle: "Page")
        viewModel.document = NativeEditorDocument(blocks: blocks)
        viewModel.resetEditingHistory()
        return viewModel
    }
}

private extension String {
    var isDocmostMentionNodeIdentifier: Bool {
        UUID(uuidString: self) != nil && dropFirst(14).first == "7"
    }
}
