#if os(macOS)
import AppKit

/// The automatic text changes a text view makes while typing, so they can be turned off for code and restored after.
@MainActor
struct NativeEditorProseInputTraits: Equatable {
    var quoteSubstitution = false
    var dashSubstitution = false
    var spellingCorrection = false
    var textReplacement = false
    var smartInsertDelete = false
    var inlinePredictionType = NSTextInputTraitType.no

    /// Leaves everything as typed.
    static let literal = NativeEditorProseInputTraits()

    private init() {}

    init(_ textView: NSTextView) {
        quoteSubstitution = textView.isAutomaticQuoteSubstitutionEnabled
        dashSubstitution = textView.isAutomaticDashSubstitutionEnabled
        spellingCorrection = textView.isAutomaticSpellingCorrectionEnabled
        textReplacement = textView.isAutomaticTextReplacementEnabled
        smartInsertDelete = textView.smartInsertDeleteEnabled
        inlinePredictionType = textView.inlinePredictionType
    }

    func apply(to textView: NSTextView) {
        textView.isAutomaticQuoteSubstitutionEnabled = quoteSubstitution
        textView.isAutomaticDashSubstitutionEnabled = dashSubstitution
        textView.isAutomaticSpellingCorrectionEnabled = spellingCorrection
        textView.isAutomaticTextReplacementEnabled = textReplacement
        textView.smartInsertDeleteEnabled = smartInsertDelete
        textView.inlinePredictionType = inlinePredictionType
    }
}
#endif
