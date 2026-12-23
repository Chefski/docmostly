import Foundation

struct NativeEditorJSCRDTRuntimeSaveResult: Decodable {
    let title: String?
    let updatedAt: String?
}

struct NativeEditorJSCRDTRuntimeSnapshot: Decodable {
    let title: String?
    let document: ProseMirrorDocument
    let updatedAt: String?
    let unsupportedContent: [String]?
    let changesDocument: Bool?

    func crdtSnapshot() throws -> NativeEditorCRDTDocumentSnapshot {
        // NativeEditorDocument turns an oversized page into a blank one. Editing that blank page
        // would erase the shared document, so stop here instead.
        try document.validateNativeEditorBudget()
        return NativeEditorCRDTDocumentSnapshot(
            title: title,
            document: NativeEditorDocument(proseMirrorDocument: document),
            updatedAt: try NativeEditorJSCRDTDateParser.date(from: updatedAt),
            unsupportedContent: unsupportedContent ?? [],
            changesDocument: changesDocument ?? true
        )
    }
}

enum NativeEditorJSCRDTDateParser {
    static func date(from value: String?) throws -> Date? {
        guard let value else { return nil }

        do {
            return try Date(value, strategy: .iso8601)
        } catch {
            throw NativeEditorJSCRDTEngineError.invalidDate(value)
        }
    }
}
