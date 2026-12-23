#if os(macOS)
import AppKit
import SwiftUI

/// How a whole block's text looks before inline marks are added.
///
/// Changing `font` or `alignment` on a text view that already has text flattens its bold, italic, and code, so a text
/// view renders its text again when this value changes instead.
@MainActor
struct NativeEditorTextStyle: Equatable {
    let font: NSFont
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
            rendered.addAttribute(.foregroundColor, value: NSColor.labelColor, range: range)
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
            let emphasizedWeight: NSFont.Weight = usesHeavyHeadingWeight ? .heavy : .regular
            var runFont: NSFont
            if intent.contains(.code) {
                runFont = NSFont.monospacedSystemFont(
                    ofSize: font.pointSize,
                    weight: emphasizedWeight
                )
            } else if usesHeavyHeadingWeight {
                runFont = NSFont.systemFont(ofSize: font.pointSize, weight: emphasizedWeight)
            } else {
                runFont = font
            }
            if hasStrongEmphasis && usesHeavyHeadingWeight == false {
                runFont = NSFontManager.shared.convert(runFont, toHaveTrait: .boldFontMask)
            }
            if intent.contains(.emphasized) {
                runFont = NSFontManager.shared.convert(runFont, toHaveTrait: .italicFontMask)
            }
            rendered.addAttribute(.font, value: runFont, range: range)
            if intent.contains(.strikethrough) {
                rendered.addAttribute(
                    .strikethroughStyle,
                    value: NSUnderlineStyle.single.rawValue,
                    range: range
                )
            }
        }
    }

    private static func font(for kind: NativeEditorBlockKind) -> NSFont {
        switch kind {
        case .heading:
            let font = NSFont.preferredFont(
                forTextStyle: kind.headingTextStyle,
                options: [:]
            )
            return NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        case .codeBlock:
            let bodyFont = NSFont.preferredFont(forTextStyle: .body, options: [:])
            return NSFont.monospacedSystemFont(ofSize: bodyFont.pointSize, weight: .regular)
        default:
            return NSFont.preferredFont(forTextStyle: .body, options: [:])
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

    var headingTextStyle: NSFont.TextStyle {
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
