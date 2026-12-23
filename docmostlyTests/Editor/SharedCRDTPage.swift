import Foundation
@preconcurrency import JavaScriptCore
@testable import docmostly

/// Plays the server and everyone else on a page, on the runtime the app ships.
@MainActor
final class SharedCRDTPage {
    private let runtime: NativeEditorJSCRDTRuntime
    private let document: JSValue

    init(paragraphs: [String]) throws {
        runtime = try NativeEditorJSCRDTRuntime(source: NativeEditorJSCRDTRuntimeSource.bundled())
        document = try runtime.makeDocument(seed: ["title": "Page"])
        let content = paragraphs.enumerated().map { index, text in
            ProseMirrorNode(
                type: "paragraph",
                attrs: ["id": .string("block-\(index)"), "indent": .int(0)],
                content: [ProseMirrorNode(type: "text", text: text)]
            )
        }
        _ = try runtime.invoke("integrateLocalChange", on: document, arguments: [
            runtime.value(from: ["after": ["document": ProseMirrorDocument(content: content)]])
        ])
    }

    var state: Data {
        get throws { try data("encodeStateAsUpdate", "AA==") }
    }

    var content: [ProseMirrorNode] {
        get throws {
            let value = try runtime.invoke("currentSnapshot", on: document)?.objectForKeyedSubscript("document")
            let json = try runtime.jsonData(from: value ?? JSValue(), function: "currentSnapshot")
            return try JSONDecoder().decode(ProseMirrorDocument.self, from: json).content
        }
    }

    var texts: [String] {
        get throws { try content.map { NativeEditorDocument.plainText(in: $0.content ?? []) } }
    }

    var blockCount: Int {
        Int(document.objectForKeyedSubscript("fragment").objectForKeyedSubscript("length").toInt32())
    }

    /// Runs `body` with `fragment`, `Element` and `Text` in scope, and returns the resulting update.
    func change(_ body: String) throws -> Data {
        let stateVector = try data("encodeStateVector").base64EncodedString()
        let function = runtime.context.evaluateScript("""
        (function(document) {
          const fragment = document.fragment;
          const paragraph = fragment.toArray().find((node) => node.nodeName === "paragraph");
          const Element = paragraph.constructor;
          const Text = paragraph.get(0).constructor;
          document.ydoc.transact(() => { \(body) });
        })
        """)
        _ = function?.call(withArguments: [document])
        try NativeEditorJSCRDTRuntime.throwIfException(in: runtime.context)
        return try data("encodeStateAsUpdate", stateVector)
    }

    func apply(_ updates: [Data]) throws {
        for update in updates {
            _ = try runtime.invoke("applyRemoteUpdate", on: document, arguments: [update.base64EncodedString()])
        }
    }

    private func data(_ function: String, _ arguments: String...) throws -> Data {
        let value = try runtime.invoke(function, on: document, arguments: arguments)
        return Data(base64Encoded: value?.toString() ?? "") ?? Data()
    }
}
