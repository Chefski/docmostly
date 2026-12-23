import Foundation
import SwiftUI
import Testing
@testable import docmostly

struct NativeEditorBlockPresentationTests {
    @Test func cardLabelsIncludeTheNameAndDetails() {
        #expect(
            NativeEditorBlockCardLabel.text(kind: "File attachment", title: "report.pdf", subtitle: "2 MB")
                == "File attachment, report.pdf, 2 MB"
        )
        #expect(NativeEditorBlockCardLabel.text(kind: "Video", title: "Video", subtitle: "Demo") == "Video, Demo")
        #expect(NativeEditorBlockCardLabel.text(kind: "Subpages", title: "Subpages", subtitle: nil) == "Subpages")
        #expect(NativeEditorBlockCardLabel.text(kind: "PDF", title: "PDF", subtitle: "") == "PDF")
    }
}
