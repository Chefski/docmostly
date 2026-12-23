#if os(iOS)
import Testing
import UIKit
@testable import docmostly

/// SwiftUI takes the page out of the window and puts it back when the window changes between one and several columns.
@MainActor
struct NativeEditorUITextViewTests {
    @Test func editingContinuesWhenTheTextViewComesStraightBack() throws {
        let (window, textView) = try makeEditor()
        defer { window.isHidden = true }
        let container = try #require(textView.superview)
        #expect(textView.becomeFirstResponder())
        textView.selectedRange = NSRange(location: 2, length: 0)

        textView.removeFromSuperview()
        #expect(textView.isFirstResponder == false)
        container.addSubview(textView)

        #expect(textView.isFirstResponder)
        #expect(textView.selectedRange == NSRange(location: 2, length: 0))
    }

    @Test func aTextViewThatWasNotBeingEditedDoesNotOpenTheKeyboard() async throws {
        let (window, textView) = try makeEditor()
        defer { window.isHidden = true }
        let container = try #require(textView.superview)
        #expect(textView.becomeFirstResponder())
        #expect(textView.resignFirstResponder())
        await Task.yield()

        textView.removeFromSuperview()
        container.addSubview(textView)

        #expect(textView.isFirstResponder == false)
    }

    private func makeEditor() throws -> (UIWindow, NativeEditorUITextView) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        window.rootViewController = controller
        window.makeKeyAndVisible()
        let textView = NativeEditorUITextView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        textView.text = "Text"
        controller.view.addSubview(textView)
        return (window, textView)
    }
}
#endif
