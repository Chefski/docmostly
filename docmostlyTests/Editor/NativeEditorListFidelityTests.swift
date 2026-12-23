import Foundation
import Testing
@testable import docmostly

struct NativeEditorListFidelityTests {
    @Test func editingListItemPreservesAdditionalDocmostListItemContent() throws {
        let original = try JSONDecoder().decode(
            ProseMirrorDocument.self,
            from: Data("""
            {
              "type": "doc",
              "content": [
                {
                  "type": "bulletList",
                  "content": [
                    {
                      "type": "listItem",
                      "content": [
                        {
                          "type": "paragraph",
                          "attrs": { "id": "launchlistid" },
                          "content": [{ "type": "text", "text": "Launch checklist" }]
                        },
                        {
                          "type": "paragraph",
                          "attrs": { "id": "rolloutnotes" },
                          "content": [{ "type": "text", "text": "Keep rollout notes attached" }]
                        }
                      ]
                    }
                  ]
                }
              ]
            }
            """.utf8)
        )
        var document = NativeEditorDocument(proseMirrorDocument: original)

        #expect(document.blocks.count == 1)
        #expect(document.proseMirrorDocument == original)

        document.blocks[0].text = AttributedString("Release checklist")

        let listItem = try #require(document.proseMirrorDocument.content.first?.content?.first)
        let paragraphs = try #require(listItem.content)
        #expect(paragraphs.count == 2)
        #expect(paragraphs[0].content?.first?.text == "Release checklist")
        #expect(paragraphs[1].content?.first?.text == "Keep rollout notes attached")
    }

    @Test(arguments: [false, true])
    func itemKeepsEveryNestedList(hasAdditionalContent: Bool) {
        func paragraph(_ text: String) -> ProseMirrorNode {
            ProseMirrorNode(type: "paragraph", content: [ProseMirrorNode(type: "text", text: text)])
        }
        let bullets = ProseMirrorNode(type: "bulletList", content: [
            ProseMirrorNode(type: "listItem", content: [paragraph("Nested bullet")])
        ])
        let numbers = ProseMirrorNode(type: "orderedList", content: [
            ProseMirrorNode(type: "listItem", content: [paragraph("Nested number")])
        ])
        let additionalContent = hasAdditionalContent ? [paragraph("Between")] : []
        let source = ProseMirrorDocument(content: [ProseMirrorNode(type: "bulletList", content: [
            ProseMirrorNode(type: "listItem", content: [paragraph("Parent"), bullets] + additionalContent + [numbers])
        ])])

        let saved = NativeEditorDocument(proseMirrorDocument: source).proseMirrorDocument

        let item = saved.content.first?.content?.first
        #expect(item?.content?.map(\.type) == ["paragraph", "bulletList"] +
            (hasAdditionalContent ? ["paragraph"] : []) + ["orderedList"])
        #expect(NativeEditorDocument.plainText(in: saved.content) ==
            "ParentNested bullet" + (hasAdditionalContent ? "Between" : "") + "Nested number")
    }

    @Test func editingListItemPreservesAdditionalContentAndNestedLists() throws {
        let original = try JSONDecoder().decode(
            ProseMirrorDocument.self,
            from: Data("""
            {
              "type": "doc",
              "content": [
                {
                  "type": "bulletList",
                  "content": [
                    {
                      "type": "listItem",
                      "content": [
                        {
                          "type": "paragraph",
                          "content": [{ "type": "text", "text": "Parent" }]
                        },
                        {
                          "type": "paragraph",
                          "content": [{ "type": "text", "text": "Context" }]
                        },
                        {
                          "type": "taskList",
                          "content": [
                            {
                              "type": "taskItem",
                              "attrs": { "checked": true },
                              "content": [
                                {
                                  "type": "paragraph",
                                  "content": [{ "type": "text", "text": "Child task" }]
                                }
                              ]
                            }
                          ]
                        }
                      ]
                    }
                  ]
                }
              ]
            }
            """.utf8)
        )
        var document = NativeEditorDocument(proseMirrorDocument: original)

        #expect(document.blocks.count == 2)
        document.blocks[0].text = AttributedString("Updated parent")
        document.blocks[1].text = AttributedString("Updated child task")

        let listItem = try #require(document.proseMirrorDocument.content.first?.content?.first)
        let content = try #require(listItem.content)
        #expect(content.count == 3)
        #expect(content[0].content?.first?.text == "Updated parent")
        #expect(content[1].content?.first?.text == "Context")
        #expect(content[2].type == "taskList")
        #expect(content[2].content?.first?.content?.first?.content?.first?.text == "Updated child task")
    }
}

struct NativeEditorNestedListDeletionTests {
    @Test func deletedNestedItemsStayDeleted() {
        var document = document(itemContent: [
            paragraph("Parent"), paragraph("Second paragraph"), bullets("One", "Two"), code("let a = 1")
        ])
        #expect(texts(in: document) == ["Parent", "One", "Two"])

        document.blocks.removeAll { ["One", "Two"].contains(String($0.text.characters)) }

        #expect(savedItemContent(in: document) == [
            "paragraph: Parent", "paragraph: Second paragraph", "codeBlock: let a = 1"
        ])
    }

    @Test func deletingOneNestedItemKeepsTheOthers() {
        var document = document(itemContent: [
            paragraph("Parent"), bullets("One", "Two"), paragraph("Second paragraph")
        ])

        document.blocks.remove(at: 1)

        #expect(savedItemContent(in: document) == [
            "paragraph: Parent", "bulletList: Two", "paragraph: Second paragraph"
        ])
    }

    @Test func deletingTheFirstNestedListLeavesTheSecondInPlace() {
        var document = document(itemContent: [
            paragraph("Parent"), bullets("One"), paragraph("Between"), numbers("First")
        ])

        document.blocks.remove(at: 1)

        #expect(savedItemContent(in: document) == [
            "paragraph: Parent", "paragraph: Between", "orderedList: First"
        ])
    }

    @Test func movingANestedItemOutDoesNotDuplicateIt() {
        var document = document(itemContent: [paragraph("Parent"), paragraph("Second paragraph"), bullets("One")])

        document.blocks[1].indentLevel = 0

        #expect(NativeEditorDocument.plainText(in: document.proseMirrorDocument.content) ==
            "ParentSecond paragraphOne")
    }

    @Test func savingAnItemWithTwoListsOfTheSameKindDoesNotDuplicateItems() {
        let document = document(itemContent: [
            paragraph("Parent"), bullets("One"), paragraph("Between"), bullets("Two")
        ])

        let saved = NativeEditorDocument(proseMirrorDocument: document.proseMirrorDocument)

        #expect(texts(in: saved) == ["Parent", "One", "Two"])
        #expect(NativeEditorDocument.plainText(in: document.proseMirrorDocument.content).contains("Between"))
    }

    @Test func deletingNestedTasksKeepsTheOtherContentOfATask() {
        let task = ProseMirrorNode(type: "taskItem", attrs: ["checked": .bool(true)], content: [
            paragraph("Parent"),
            ProseMirrorNode(type: "taskList", content: [
                ProseMirrorNode(type: "taskItem", attrs: ["checked": .bool(false)], content: [paragraph("Child")])
            ]),
            code("let a = 1")
        ])
        var document = NativeEditorDocument(proseMirrorDocument: ProseMirrorDocument(content: [
            ProseMirrorNode(type: "taskList", content: [task])
        ]))

        document.blocks.remove(at: 1)

        #expect(savedItemContent(in: document) == ["paragraph: Parent", "codeBlock: let a = 1"])
        #expect(document.proseMirrorDocument.content.first?.content?.first?.attrs?["checked"] == .bool(true))
    }

    private func document(itemContent: [ProseMirrorNode]) -> NativeEditorDocument {
        NativeEditorDocument(proseMirrorDocument: ProseMirrorDocument(content: [
            ProseMirrorNode(type: "bulletList", content: [ProseMirrorNode(type: "listItem", content: itemContent)])
        ]))
    }

    private func paragraph(_ text: String) -> ProseMirrorNode {
        ProseMirrorNode(type: "paragraph", content: [ProseMirrorNode(type: "text", text: text)])
    }

    private func code(_ text: String) -> ProseMirrorNode {
        ProseMirrorNode(type: "codeBlock", content: [ProseMirrorNode(type: "text", text: text)])
    }

    private func bullets(_ items: String...) -> ProseMirrorNode {
        list("bulletList", items)
    }

    private func numbers(_ items: String...) -> ProseMirrorNode {
        list("orderedList", items)
    }

    private func list(_ type: String, _ items: [String]) -> ProseMirrorNode {
        ProseMirrorNode(type: type, content: items.map {
            ProseMirrorNode(type: "listItem", content: [paragraph($0)])
        })
    }

    private func texts(in document: NativeEditorDocument) -> [String] {
        document.blocks.map { String($0.text.characters) }
    }

    private func savedItemContent(in document: NativeEditorDocument) -> [String] {
        (document.proseMirrorDocument.content.first?.content?.first?.content ?? []).map {
            "\($0.type): \(NativeEditorDocument.plainText(in: $0.content ?? []))"
        }
    }
}
