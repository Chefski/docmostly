import Foundation
@preconcurrency import JavaScriptCore

/// One evaluated copy of the collaboration runtime, shared by the documents a factory makes.
///
/// Documents cannot affect each other: each keeps its state on its own JavaScript object, every
/// call runs to completion on the main actor, and a thrown error is taken off the context before
/// the call returns.
@MainActor
final class NativeEditorJSCRDTRuntime {
    let context: JSContext
    private let runtime: JSValue
    private let json: JSValue

    init(source: String) throws {
        guard let context = JSContext() else {
            throw NativeEditorJSCRDTEngineError.contextUnavailable
        }
        self.context = context
        _ = context.evaluateScript(source)
        try Self.throwIfException(in: context)

        guard
            let runtime = context.objectForKeyedSubscript("docmostlyCRDT"),
            let factory = runtime.objectForKeyedSubscript("createDocument"),
            factory.isUndefined == false,
            factory.isNull == false
        else {
            throw NativeEditorJSCRDTEngineError.missingRuntimeFactory
        }
        guard let json = context.objectForKeyedSubscript("JSON") else {
            throw NativeEditorJSCRDTEngineError.contextUnavailable
        }
        self.runtime = runtime
        self.json = json
    }

    func makeDocument(seed: some Encodable) throws -> JSValue {
        let seedValue = try value(from: seed)
        guard
            let document = try invoke("createDocument", on: runtime, arguments: [seedValue]),
            document.isUndefined == false,
            document.isNull == false
        else {
            throw NativeEditorJSCRDTEngineError.documentCreationFailed
        }
        return document
    }

    func invoke(_ name: String, on object: JSValue, arguments: [Any] = []) throws -> JSValue? {
        context.exception = nil
        let result = object.invokeMethod(name, withArguments: arguments)
        try Self.throwIfException(in: context)
        return result
    }

    func value(from value: some Encodable) throws -> JSValue {
        let data = try JSONEncoder().encode(value)
        guard
            let string = String(bytes: data, encoding: .utf8),
            let result = try invoke("parse", on: json, arguments: [string])
        else {
            throw NativeEditorJSCRDTEngineError.invalidJSONResult("JSON.parse")
        }
        return result
    }

    func jsonData(from value: JSValue, function: String) throws -> Data {
        if value.isString, let string = value.toString() {
            return Data(string.utf8)
        }

        guard
            let stringified = try invoke("stringify", on: json, arguments: [value]),
            stringified.isUndefined == false,
            stringified.isNull == false,
            let string = stringified.toString()
        else {
            throw NativeEditorJSCRDTEngineError.invalidJSONResult(function)
        }
        return Data(string.utf8)
    }

    static func throwIfException(in context: JSContext) throws {
        guard let exception = context.exception, exception.isUndefined == false else { return }

        context.exception = nil
        if exception.isObject,
           let unsupportedContent = exception.objectForKeyedSubscript("unsupportedContent"),
           unsupportedContent.isArray,
           let names = unsupportedContent.toArray() as? [String] {
            throw NativeEditorJSCRDTEngineError.unsupportedContent(names)
        }
        throw NativeEditorJSCRDTEngineError.scriptEvaluationFailed(
            exception.toString() ?? "Unknown JavaScript exception."
        )
    }
}
