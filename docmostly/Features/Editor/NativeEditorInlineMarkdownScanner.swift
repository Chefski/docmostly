import Foundation

/// Reads a block's text once from left to right and collects the inline Markdown that `change` completed.
struct NativeEditorInlineMarkdownScanner {
    typealias Match = NativeEditorInlineMarkdownMatch

    private struct Opener {
        let delimiter: Character
        let range: Range<Int>
    }

    /// A matched link whose label is still being scanned.
    private struct OpenLink {
        let closeDelimiter: Range<Int>
        let enclosingOpenerCount: Int
    }

    private let characters: [Character]
    private let change: NativeEditorTextChange
    private var index = 0
    private var openers: [Opener] = []
    private var openLink: OpenLink?
    private var escapes: [Int] = []
    private var matches: [Match] = []

    init(characters: [Character], change: NativeEditorTextChange) {
        self.characters = characters
        self.change = change
    }

    mutating func scan() -> [Match] {
        while index < characters.count {
            if let openLink, index >= openLink.closeDelimiter.lowerBound {
                openers.removeSubrange(openLink.enclosingOpenerCount...)
                index = openLink.closeDelimiter.upperBound
                self.openLink = nil
                continue
            }

            switch characters[index] {
            case "\\":
                scanEscape()
            case "`":
                scanCode()
            case "$":
                scanMath()
            case "[":
                scanLink()
            case "*", "_", "~":
                scanDelimiter()
            default:
                index += 1
            }
        }

        return matches.map { match in
            guard match.style != .math, match.style != .mark(.code) else { return match }
            var match = match
            match.escapes = escapes.filter(match.content.contains)
            return match
        }
    }

    /// Syntax inside a link's label has to end inside the label.
    private var scanLimit: Int {
        openLink?.closeDelimiter.lowerBound ?? characters.count
    }

    private mutating func scanEscape() {
        let next = index + 1
        guard next < scanLimit, characters[next].isASCII, characters[next].isPunctuation || characters[next].isSymbol
        else {
            index += 1
            return
        }
        escapes.append(index)
        index += 2
    }

    private mutating func scanCode() {
        let open = run(at: index)
        var searchStart = open.upperBound
        while let close = nextRun(of: "`", from: searchStart), close.count != open.count {
            searchStart = close.upperBound
        }
        guard let close = nextRun(of: "`", from: searchStart), appendAtom(.mark(.code), open: open, close: close) else {
            index = open.upperBound
            return
        }
        index = close.upperBound
    }

    private mutating func scanMath() {
        let open = run(at: index)
        guard
            open.count == 2,
            index == 0 || characters[index - 1].isWhitespace,
            let close = nextRun(of: "$", from: open.upperBound),
            close.count == 2,
            appendAtom(.math, open: open, close: close)
        else {
            index = open.upperBound
            return
        }
        index = close.upperBound
    }

    /// Adds a match whose content is taken literally, so it cannot contain an existing atom or inline code.
    private mutating func appendAtom(_ style: Match.Style, open: Range<Int>, close: Range<Int>) -> Bool {
        let content = open.upperBound..<close.lowerBound
        guard
            change.completes(open) || change.completes(close),
            characters[content].contains(NativeEditorInlineInputRules.opaqueCharacter) == false
        else {
            return false
        }
        matches.append(Match(style: style, openDelimiter: open, content: content, closeDelimiter: close))
        return true
    }

    private mutating func scanLink() {
        let open = index..<(index + 1)
        index += 1
        guard
            openLink == nil,
            open.lowerBound == 0 || characters[open.lowerBound - 1] != "!",
            let labelEnd = labelEnd(from: open.upperBound),
            let destination = destination(from: labelEnd + 2),
            let url = URL(string: destination.source)
        else {
            return
        }

        let close = labelEnd..<destination.end
        guard
            change.completes(open) ||
                change.completes(labelEnd..<(labelEnd + 2)) ||
                change.completes((close.upperBound - 1)..<close.upperBound)
        else {
            return
        }

        let link = NativeEditorDocument.preservedLink(href: destination.source)
        matches.append(Match(
            style: .link(url, link),
            openDelimiter: open,
            content: open.upperBound..<labelEnd,
            closeDelimiter: close
        ))
        openLink = OpenLink(closeDelimiter: close, enclosingOpenerCount: openers.count)
    }

    /// The index of the "]" that ends a non-empty label and has a destination right after it.
    private func labelEnd(from start: Int) -> Int? {
        var end = start
        while end < characters.count, characters[end] != "]" {
            guard characters[end] != "[" else { return nil }
            end += characters[end] == "\\" ? 2 : 1
        }
        guard end > start, end + 1 < characters.count, characters[end + 1] == "(" else { return nil }
        return end
    }

    private func destination(from start: Int) -> (source: String, end: Int)? {
        let remainder = String(characters[start...])
        guard let closeIndex = NativeEditorMarkdownParser.closingMarkdownLinkDestinationIndex(
            in: remainder[...],
            startingAt: remainder.startIndex
        ) else {
            return nil
        }
        let destination = remainder[..<closeIndex]
        guard destination.contains(NativeEditorInlineInputRules.opaqueCharacter) == false else { return nil }
        return (NativeEditorMarkdownParser.markdownLinkSource(from: String(destination)), start + destination.count + 1)
    }

    private mutating func scanDelimiter() {
        let range = run(at: index)
        let delimiter = characters[index]
        index = range.upperBound
        guard let mark = mark(for: delimiter, count: range.count) else { return }

        let opener = Opener(delimiter: delimiter, range: range)
        if canClose(opener), let openerIndex = matchingOpenerIndex(for: opener) {
            let open = openers[openerIndex].range
            openers.removeSubrange(openerIndex...)
            if change.completes(open) || change.completes(range) {
                matches.append(Match(
                    style: .mark(mark),
                    openDelimiter: open,
                    content: open.upperBound..<range.lowerBound,
                    closeDelimiter: range
                ))
                return
            }
        }
        if canOpen(opener) {
            openers.append(opener)
        }
    }

    private func mark(for delimiter: Character, count: Int) -> NativeEditorInlineMark? {
        switch (delimiter, count) {
        case ("~", 2):
            .strikethrough
        case ("*", 2), ("_", 2):
            .bold
        case ("*", 1), ("_", 1):
            .italic
        default:
            nil
        }
    }

    /// The first "*" of a closing "**" must not pair with an older "*" while the "**" before it is still open.
    private func matchingOpenerIndex(for closer: Opener) -> Int? {
        let firstIndex = openLink?.enclosingOpenerCount ?? 0
        guard
            let openerIndex = openers[firstIndex...].lastIndex(where: { $0.delimiter == closer.delimiter }),
            openers[openerIndex].range.count == closer.range.count
        else {
            return nil
        }
        return openerIndex
    }

    /// "2 * 3", "5*3", and "snake_case" are not emphasis: an opener needs a word after it and none before it.
    private func canOpen(_ opener: Opener) -> Bool {
        guard opener.range.upperBound < scanLimit, characters[opener.range.upperBound].isWhitespace == false else {
            return false
        }
        return opener.range.lowerBound == 0 || isWordCharacter(characters[opener.range.lowerBound - 1]) == false
    }

    private func canClose(_ closer: Opener) -> Bool {
        guard closer.range.lowerBound > 0, characters[closer.range.lowerBound - 1].isWhitespace == false else {
            return false
        }
        guard closer.delimiter == "_", closer.range.upperBound < characters.count else { return true }
        return isWordCharacter(characters[closer.range.upperBound]) == false
    }

    private func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    private func run(at start: Int) -> Range<Int> {
        let end = characters[start..<scanLimit].firstIndex { $0 != characters[start] } ?? scanLimit
        return start..<end
    }

    private func nextRun(of character: Character, from start: Int) -> Range<Int>? {
        guard start < scanLimit else { return nil }
        return characters[start..<scanLimit].firstIndex(of: character).map(run)
    }
}
