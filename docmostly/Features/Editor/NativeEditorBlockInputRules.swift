import Foundation
import SwiftUI

/// Turns a paragraph into another kind of block when an edit completes a Markdown prefix such as "# " or "---".
enum NativeEditorBlockInputRules {
    struct Outcome {
        /// The prefix that was removed from text the block keeps.
        var removedPrefix: String?
    }

    private static let checkboxPrefixes = ["[ ] ", "[x] ", "[X] "]

    /// Fires only when the previous text was not a shortcut already, so editing code, headings, or text that happens to
    /// start with "1. " never changes the block.
    static func apply(
        to block: inout NativeEditorBlock,
        previousText: String,
        change: inout NativeEditorTextChange
    ) -> Outcome? {
        let text = String(block.text.characters)
        guard
            let rule = rule(for: block.kind, text: text),
            NativeEditorMarkdownParser.inputRule(from: previousText) == nil
        else {
            return nil
        }

        switch rule.kind {
        case .codeBlock:
            guard containsAtoms(block.text) == false else { return nil }
            applyCodeFence(to: &block, text: text, change: &change)
            return Outcome()
        case _ where rule.kind.isEditable:
            let prefix = String(text.dropLast(rule.text.count))
            block.kind = rule.kind
            if case .taskListItem = rule.kind, block.rawNode?.type == "listItem" {
                // The item's other paragraphs and blocks are saved from this node, but only if its type matches.
                block.rawNode?.type = "taskItem"
            }
            removePrefix(ofCount: prefix.count, from: &block, change: &change)
            return Outcome(removedPrefix: prefix)
        default:
            guard
                containsAtoms(block.text) == false,
                replacesOnlyShortcutText(rule.kind, keptText: change.keptText)
            else {
                return nil
            }
            block.kind = rule.kind
            block.text = AttributedString(rule.text)
            block.selection = AttributedTextSelection()
            // These blocks are saved from `rawNode` when they have one, which would still be the old paragraph.
            block.rawNode = nil
            block.inlineContent = nil
            return Outcome()
        }
    }

    /// A paragraph accepts every shortcut. A bullet accepts only a checkbox, because "- [ ] " is already a bullet by
    /// the time the checkbox is typed.
    private static func rule(for kind: NativeEditorBlockKind, text: String) -> NativeEditorMarkdownInputRule? {
        switch kind {
        case .paragraph:
            NativeEditorMarkdownParser.inputRule(from: text)
        case .bulletListItem where checkboxPrefixes.contains(where: text.hasPrefix):
            NativeEditorMarkdownParser.inputRule(from: text)
        default:
            nil
        }
    }

    static func removePrefix(
        ofCount count: Int,
        from block: inout NativeEditorBlock,
        change: inout NativeEditorTextChange
    ) {
        let replacements = [NativeEditorTextReplacement(range: 0..<count, text: "")]
        block.replaceText(replacements)
        change.move(through: replacements)
    }

    /// Text after the fence names the language only when it arrived with the fence. Text that was there before, or
    /// that cannot be a language name, becomes the code.
    private static func applyCodeFence(
        to block: inout NativeEditorBlock,
        text: String,
        change: inout NativeEditorTextChange
    ) {
        let marker = text.first
        let fence = text.prefix { $0 == marker }
        let info = text.dropFirst(fence.count).trimmingCharacters(in: .whitespacesAndNewlines)
        let fenceArrivedAlone = change.keptText.allSatisfy { $0 == marker || $0.isWhitespace }

        if fenceArrivedAlone, info.contains(where: \.isWhitespace) == false {
            block.kind = .codeBlock(language: info.isEmpty ? nil : info)
            removePrefix(ofCount: text.count, from: &block, change: &change)
        } else {
            block.kind = .codeBlock(language: nil)
            removePrefix(ofCount: fence.count, from: &block, change: &change)
        }

        // Code has no inline formatting.
        block.updateAttributes { text in
            text = AttributedString(String(text.characters))
        }
    }

    /// Callouts and toggles start with placeholder text, so a word that was already in the paragraph would be lost.
    private static func replacesOnlyShortcutText(_ kind: NativeEditorBlockKind, keptText: String) -> Bool {
        switch kind {
        case .callout, .details:
            keptText.hasPrefix(":::") || keptText.allSatisfy(\.isWhitespace)
        default:
            true
        }
    }

    private static func containsAtoms(_ text: AttributedString) -> Bool {
        text.runs.contains { $0.attributes.hasNativeEditorAtomicInlineAttribute }
    }
}
