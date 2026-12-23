import Foundation
import Testing
@testable import docmostly

@MainActor
struct NativeEditorJSCRDTRuntimeTests {
    @Test func aFactoryEvaluatesTheRuntimeOnce() async throws {
        let factory = NativeEditorJSCRDTEngineFactory(runtimeSource: try NativeEditorJSCRDTRuntimeSource.bundled())

        let first = try await engine(from: factory)
        let second = try await engine(from: factory)

        #expect(first.runtime === second.runtime)
    }

    @Test func aFailureInOneDocumentLeavesAnotherOnTheSameRuntimeIntact() async throws {
        let factory = NativeEditorJSCRDTEngineFactory(runtimeSource: try NativeEditorJSCRDTRuntimeSource.bundled())
        let failing = try await engine(from: factory)
        let healthy = try await engine(from: factory)
        let shared = try SharedCRDTPage(paragraphs: ["Shared"])
        try await healthy.applyRemoteUpdate(shared.state)
        _ = try shared.change("fragment.insert(0, [new Element('futureBlock')]);")
        try await failing.applyRemoteUpdate(shared.state)
        let healthyState = try await healthy.encodeDocumentState()

        await #expect(throws: NativeEditorJSCRDTEngineError.self) {
            try await failing.applyRemoteUpdate(Data([1, 2, 3, 4]))
        }
        await #expect(throws: NativeEditorJSCRDTEngineError.self) {
            _ = try await failing.flushPendingLocalChangesForCommit(title: "Page", document: document("Changed"))
        }

        #expect(try await healthy.encodeDocumentState() == healthyState)
        #expect(try await healthy.integrateLocalChangeForCommit(change("Changed")).count == 1)
        #expect(try await healthy.currentDocumentSnapshot()?.document.blocks.count == 1)
    }

    @Test func attributeValuesKeepTheirTypes() throws {
        let json = #"{"a":"true","b":"12","c":true,"d":12,"e":1.5,"f":null,"g":["x",1],"h":{"i":"null"}}"#

        let values = try JSONDecoder().decode([String: ProseMirrorJSONValue].self, from: Data(json.utf8))

        #expect(values == [
            "a": .string("true"), "b": .string("12"), "c": .bool(true), "d": .int(12), "e": .double(1.5),
            "f": .null, "g": .array([.string("x"), .int(1)]), "h": .object(["i": .string("null")])
        ])
    }

    private func engine(
        from factory: NativeEditorJSCRDTEngineFactory
    ) async throws -> NativeEditorJSCRDTDocumentEngine {
        let engine = try await factory.makeDocumentEngine(
            pageID: "page-1",
            title: "Page",
            document: NativeEditorDocument()
        )
        return try #require(engine as? NativeEditorJSCRDTDocumentEngine)
    }

    private func document(_ text: String) -> NativeEditorDocument {
        NativeEditorDocument(blocks: [
            NativeEditorBlock(kind: .paragraph, text: AttributedString(text), alignment: .left)
        ])
    }

    private func change(_ text: String) -> NativeEditorCRDTLocalChange {
        let snapshot = NativeEditorHistorySnapshot(title: "Page", document: document(text), isTitleFocused: false)
        return NativeEditorCRDTLocalChange(before: snapshot, after: snapshot)
    }
}
