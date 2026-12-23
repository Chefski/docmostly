import Foundation
import SwiftUI

extension NativeRichEditorViewModel {
    /// Applies Markdown shortcuts, automatic links, and smart typography to what the user just typed in the active
    /// block. Each rule rewrites only the range it matched.
    ///
    /// Returns whether a rule changed the block, so the caller can give the rewrite its own undo step.
    func applyInputRules(since previousDocument: NativeEditorDocument) -> Bool {
        guard
            let index = activeBlockIndex,
            let previousBlock = Self.block(document.blocks[index].id, near: index, in: previousDocument)
        else {
            return false
        }

        var block = document.blocks[index]
        let previousText = String(previousBlock.text.characters)
        guard String(block.text.characters) != previousText else { return false }

        let didRemoveStalePrefix = removeStaleShortcutPrefix(from: &block, previousText: previousText)
        guard var change = NativeEditorTextChange(
            previousText: previousText,
            updatedText: String(block.text.characters)
        ) else {
            if didRemoveStalePrefix {
                document.blocks[index] = block
            }
            return false
        }

        let didApplyBlockShortcut = applyBlockShortcut(to: &block, previousText: previousText, change: &change)
        let didApplyInlineRule = block.kind.allowsInlineInputRules && applyInlineRules(to: &block, change: &change)
        if didApplyBlockShortcut || didApplyInlineRule || didRemoveStalePrefix {
            document.blocks[index] = block
        }
        return didApplyBlockShortcut || didApplyInlineRule
    }

    private func applyBlockShortcut(
        to block: inout NativeEditorBlock,
        previousText: String,
        change: inout NativeEditorTextChange
    ) -> Bool {
        guard let outcome = NativeEditorBlockInputRules.apply(
            to: &block,
            previousText: previousText,
            change: &change
        ) else {
            return false
        }

        consumedShortcutPrefix = outcome.removedPrefix.map {
            NativeEditorConsumedShortcutPrefix(blockID: block.id, prefix: $0)
        }
        textRestorationToken &+= 1
        return true
    }

    /// A text view that takes the shortened text for an echo of its own typing keeps showing the prefix, and sends it
    /// back with the next keystroke.
    private func removeStaleShortcutPrefix(from block: inout NativeEditorBlock, previousText: String) -> Bool {
        guard let consumedShortcutPrefix else { return false }

        let prefix = consumedShortcutPrefix.prefix
        guard
            consumedShortcutPrefix.blockID == block.id,
            previousText.hasPrefix(prefix) == false,
            String(block.text.characters).hasPrefix(prefix)
        else {
            self.consumedShortcutPrefix = nil
            return false
        }
        block.replaceText([NativeEditorTextReplacement(range: 0..<prefix.count, text: "")])
        return true
    }

    private func applyInlineRules(to block: inout NativeEditorBlock, change: inout NativeEditorTextChange) -> Bool {
        var characters = NativeEditorInlineInputRules.characters(in: block.text)

        let matches = NativeEditorInlineInputRules.matches(in: characters, completedBy: change)
        if matches.isEmpty == false {
            endMarks(closedBy: matches, in: block)
            change.move(through: block.applyInlineMatches(matches))
            characters = NativeEditorInlineInputRules.characters(in: block.text)
        }

        let didAddLink = block.applyAutolinks(
            NativeEditorInlineInputRules.autolinks(in: characters, completedBy: change)
        )

        let typography = NativeEditorSmartTypography.replacements(in: characters, completedBy: change)
        block.replaceText(typography)

        return matches.isEmpty == false || didAddLink || typography.isEmpty == false
    }

    /// Keeps text typed right after a shortcut such as "**bold**" free of the mark the shortcut just added.
    private func endMarks(closedBy matches: [NativeEditorInlineMarkdownMatch], in block: NativeEditorBlock) {
        let caret = NativeEditorCharacterRange.characterRange(for: block.selection, in: block.text)?.upperBound ??
            block.text.characters.count
        guard matches.contains(where: { $0.closeDelimiter.upperBound == caret }) else { return }

        inlineTypingContext = NativeEditorInlineTypingContext(
            blockID: block.id,
            marks: NativeEditorInlineMark.activeMarks(for: block.selection, in: block.text)
        )
    }

    private static func block(
        _ blockID: UUID,
        near index: Int,
        in document: NativeEditorDocument
    ) -> NativeEditorBlock? {
        if document.blocks.indices.contains(index), document.blocks[index].id == blockID {
            return document.blocks[index]
        }
        return document.blocks.first { $0.id == blockID }
    }
}

private extension NativeEditorBlock {
    /// Formats the content of each match and removes its delimiters. Returns the removals.
    mutating func applyInlineMatches(
        _ matches: [NativeEditorInlineMarkdownMatch]
    ) -> [NativeEditorTextReplacement] {
        updateAttributes { text in
            for match in matches {
                match.applyStyle(to: &text)
            }
        }

        let escapes = Set(matches.flatMap(\.escapes)).map { $0..<($0 + 1) }
        let removals = (matches.flatMap { [$0.openDelimiter, $0.closeDelimiter] } + escapes)
            .sorted { $0.lowerBound < $1.lowerBound }
            .map { NativeEditorTextReplacement(range: $0, text: "") }
        replaceText(removals)
        return removals
    }

    mutating func applyAutolinks(_ autolinks: [NativeEditorInlineInputRules.Autolink]) -> Bool {
        let newLinks = autolinks.filter { autolink in
            let range = NativeEditorCharacterRange.attributedRange(for: autolink.range, in: text)
            return text[range].runs.allSatisfy { $0.link == nil && $0[NativeEditorLinkAttribute.self] == nil }
        }
        guard newLinks.isEmpty == false else { return false }

        updateAttributes { text in
            for autolink in newLinks {
                let range = NativeEditorCharacterRange.attributedRange(for: autolink.range, in: text)
                text[range].link = URL(string: autolink.href)
                text[range][NativeEditorLinkAttribute.self] = NativeEditorDocument.preservedLink(href: autolink.href)
            }
        }
        return true
    }
}

private extension NativeEditorInlineMarkdownMatch {
    func applyStyle(to text: inout AttributedString) {
        let range = NativeEditorCharacterRange.attributedRange(for: content, in: text)
        switch style {
        case .mark(let mark):
            for run in text[range].runs {
                var attributes = run.attributes
                mark.set(true, in: &attributes)
                text[run.range].setAttributes(attributes)
            }
        case .link(let url, let link):
            text[range].link = url
            text[range][NativeEditorLinkAttribute.self] = link
        case .math:
            // An atom is saved once per run, so its text has to be a single run.
            var attributes = text[range].runs.first?.attributes ?? AttributeContainer()
            attributes[NativeEditorMathInlineAttribute.self] = NativeEditorMathInline(
                text: String(text[range].characters)
            )
            NativeEditorInlineMark.code.set(true, in: &attributes)
            text[range].setAttributes(attributes)
        }
    }
}

private extension NativeEditorBlockKind {
    var allowsInlineInputRules: Bool {
        if case .codeBlock = self {
            return false
        }
        return isEditable
    }
}
