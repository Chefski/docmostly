import Foundation
import SwiftUI

extension NativeRichEditorViewModel {
    func refreshSearchMatches() {
        let matches = NativeEditorSearch.findMatches(in: document.blocks, query: searchQuery)
        if searchMatches != matches {
            searchMatches = matches
        }

        guard currentSearchMatchIndex >= searchMatches.count else { return }
        currentSearchMatchIndex = searchMatches.isEmpty ? 0 : searchMatches.count - 1
    }

    var searchMatchSummary: String {
        let count = searchMatches.count
        guard count > 0 else { return "0" }
        return "\(min(currentSearchMatchIndex + 1, count)) of \(count)"
    }

    func selectNextSearchMatch() {
        selectSearchMatch(offset: 1)
    }

    func selectPreviousSearchMatch() {
        selectSearchMatch(offset: -1)
    }

    func replaceCurrentSearchMatch() {
        let matches = searchMatches
        guard matches.isEmpty == false else { return }
        let match = matches[min(currentSearchMatchIndex, matches.count - 1)]

        performUndoableEdit {
            replace([match], with: replacementText)
        }
    }

    func replaceAllSearchMatches() {
        let matches = searchMatches
        guard matches.isEmpty == false else { return }

        performUndoableEdit {
            replace(matches, with: replacementText)
            currentSearchMatchIndex = 0
        }
    }

    private func selectSearchMatch(offset: Int) {
        let matches = searchMatches
        guard matches.isEmpty == false else { return }

        currentSearchMatchIndex = (currentSearchMatchIndex + offset + matches.count) % matches.count
        let match = matches[currentSearchMatchIndex]
        activeBlockID = match.blockID
        selectedBlockID = nil
        visibleBlockControlsID = nil
        isTitleFocused = false
        selectText(for: match)
        notifyLocalAwarenessChanged()
    }

    /// Replaces matches in place, keeping the formatting around and at the start of each one.
    ///
    /// Skips matches in blocks whose text is only a preview of other content, and matches that touch a mention,
    /// status, or formula. Saving ignores the visible text of all of those, so a replacement there would be lost.
    private func replace(_ matches: [NativeEditorSearchMatch], with replacement: String) {
        var blocks = document.blocks
        for (blockIndex, blockMatches) in Dictionary(grouping: matches, by: \.blockIndex) {
            guard blocks.indices.contains(blockIndex) else { continue }

            let block = blocks[blockIndex]
            guard block.isEditable else { continue }

            let replacements = blockMatches
                .filter { $0.blockID == block.id }
                .map(\.characterRange)
                .filter { NativeEditorAtomicTextRange.overlapsAtom($0, in: block.text) == false }
                .sorted { $0.lowerBound < $1.lowerBound }
                .map { NativeEditorTextReplacement(range: $0, text: replacement) }
            blocks[blockIndex].replaceText(replacements)
        }
        document.blocks = blocks
    }

    private func selectText(for match: NativeEditorSearchMatch) {
        var blocks = document.blocks
        for index in blocks.indices {
            blocks[index].selection = AttributedTextSelection()
        }

        if blocks.indices.contains(match.blockIndex) {
            blocks[match.blockIndex].selection = NativeEditorCharacterRange.attributedSelection(
                for: match.characterRange,
                in: blocks[match.blockIndex].text
            )
        }
        // Assigning an equal `document` would not notify the text views, and equality ignores selections.
        document.blocks = blocks
    }
}

private extension NativeEditorSearchMatch {
    var characterRange: Range<Int> {
        lowerBound..<upperBound
    }
}

private extension NativeEditorAtomicTextRange {
    static func overlapsAtom(_ range: Range<Int>, in text: AttributedString) -> Bool {
        let attributedRange = NativeEditorCharacterRange.attributedRange(for: range, in: text)
        return text[attributedRange].runs.contains { $0.attributes.hasNativeEditorAtomicInlineAttribute }
    }
}

enum NativeEditorSearch {
    static func findMatches(in blocks: [NativeEditorBlock], query: String) -> [NativeEditorSearchMatch] {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalizedQuery.isEmpty == false else { return [] }

        return blocks.enumerated().flatMap { index, block in
            matches(in: block, blockIndex: index, query: normalizedQuery)
        }
    }

    private static func matches(
        in block: NativeEditorBlock,
        blockIndex: Int,
        query: String
    ) -> [NativeEditorSearchMatch] {
        let text = String(block.text.characters)
        guard text.localizedStandardContains(query) else { return [] }

        var matches: [NativeEditorSearchMatch] = []
        var searchRange = text.startIndex..<text.endIndex

        while let range = text.range(
            of: query,
            options: [.caseInsensitive, .diacriticInsensitive],
            range: searchRange
        ) {
            matches.append(match(block: block, blockIndex: blockIndex, text: text, range: range))
            searchRange = range.upperBound..<text.endIndex
        }

        return matches
    }

    private static func match(
        block: NativeEditorBlock,
        blockIndex: Int,
        text: String,
        range: Range<String.Index>
    ) -> NativeEditorSearchMatch {
        NativeEditorSearchMatch(
            blockID: block.id,
            blockIndex: blockIndex,
            lowerBound: text.distance(from: text.startIndex, to: range.lowerBound),
            upperBound: text.distance(from: text.startIndex, to: range.upperBound)
        )
    }
}
