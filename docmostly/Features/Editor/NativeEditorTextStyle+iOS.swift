#if os(iOS)
import SwiftUI
import UIKit

/// How a whole block's text looks before inline marks are added.
///
/// Changing `font` or `textAlignment` on a text view that already has text flattens its bold, italic, and code, so a
/// text view renders its text again when this value changes instead.
@MainActor
struct NativeEditorTextStyle: Equatable {
    let font: UIFont
    let alignment: NSTextAlignment
    private let isHeading: Bool

    init(kind: NativeEditorBlockKind, alignment: NativeEditorTextAlignment) {
        font = Self.font(for: kind)
        isHeading = kind.isHeading
        self.alignment = switch alignment {
        case .left: .natural
        case .center: .center
        case .right: .right
        case .justify: .justified
        }
    }

    var paragraphStyle: NSParagraphStyle {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = alignment
        return paragraphStyle
    }

    func render(_ text: AttributedString) -> NSAttributedString {
        let rendered = NSMutableAttributedString(
            attributedString: NSAttributedString(text.nativeEditorPlatformRenderableText)
        )
        let fullRange = NSRange(location: 0, length: rendered.length)

        rendered.addAttribute(.font, value: font, range: fullRange)
        applyInlinePresentationFonts(from: text, to: rendered)
        var rangesMissingForegroundColor: [NSRange] = []
        rendered.enumerateAttribute(.foregroundColor, in: fullRange) { value, range, _ in
            if value == nil {
                rangesMissingForegroundColor.append(range)
            }
        }
        for range in rangesMissingForegroundColor {
            rendered.addAttribute(.foregroundColor, value: UIColor.label, range: range)
        }
        rendered.addAttribute(.paragraphStyle, value: paragraphStyle, range: fullRange)
        return rendered
    }

    private func applyInlinePresentationFonts(
        from text: AttributedString,
        to rendered: NSMutableAttributedString
    ) {
        let plainText = String(text.characters)
        for run in text.runs {
            guard let intent = run.inlinePresentationIntent else { continue }
            let lowerBound = text.characters.distance(from: text.startIndex, to: run.range.lowerBound)
            let upperBound = text.characters.distance(from: text.startIndex, to: run.range.upperBound)
            let characterRange = lowerBound..<upperBound
            let range = NativeEditorCharacterRange.nsRange(for: characterRange, in: plainText)
            let hasStrongEmphasis = intent.contains(.stronglyEmphasized)
            let usesHeavyHeadingWeight = hasStrongEmphasis && isHeading
            var descriptor = usesHeavyHeadingWeight
                ? UIFont.systemFont(ofSize: font.pointSize, weight: .heavy).fontDescriptor
                : font.fontDescriptor
            if intent.contains(.code), let monospacedDescriptor = descriptor.withDesign(.monospaced) {
                descriptor = monospacedDescriptor
            }
            var traits = descriptor.symbolicTraits
            if hasStrongEmphasis && usesHeavyHeadingWeight == false {
                traits.insert(.traitBold)
            }
            if intent.contains(.emphasized) {
                traits.insert(.traitItalic)
            }
            if let styledDescriptor = descriptor.withSymbolicTraits(traits) {
                rendered.addAttribute(
                    .font,
                    value: UIFont(descriptor: styledDescriptor, size: font.pointSize),
                    range: range
                )
            }
            if intent.contains(.strikethrough) {
                rendered.addAttribute(
                    .strikethroughStyle,
                    value: NSUnderlineStyle.single.rawValue,
                    range: range
                )
            }
        }
    }

    private static func font(for kind: NativeEditorBlockKind) -> UIFont {
        switch kind {
        case .heading:
            let font = UIFont.preferredFont(forTextStyle: kind.headingTextStyle)
            var traits = font.fontDescriptor.symbolicTraits
            traits.insert(.traitBold)
            guard let descriptor = font.fontDescriptor.withSymbolicTraits(traits) else {
                return font
            }
            return UIFont(descriptor: descriptor, size: font.pointSize)
        case .codeBlock:
            let bodyFont = UIFont.preferredFont(forTextStyle: .body)
            let baseFont = UIFont.monospacedSystemFont(ofSize: bodyFont.pointSize, weight: .regular)
            return UIFontMetrics(forTextStyle: .body).scaledFont(for: baseFont)
        default:
            return UIFont.preferredFont(forTextStyle: .body)
        }
    }
}

private extension NativeEditorBlockKind {
    var isHeading: Bool {
        if case .heading = self {
            return true
        }
        return false
    }

    var headingTextStyle: UIFont.TextStyle {
        guard case .heading(let level) = self else { return .body }
        return switch level {
        case 1: .title1
        case 2: .title2
        case 3: .title3
        case 4: .headline
        case 5: .subheadline
        default: .footnote
        }
    }
}
#endif
