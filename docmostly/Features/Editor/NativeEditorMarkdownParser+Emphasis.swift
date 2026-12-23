import Foundation

extension NativeEditorMarkdownParser {
    /// Delimiters that open or close bold, italic or strikethrough. Unmatched delimiters stay in the text.
    struct EmphasisMarker {
        var range: Range<String.Index>
        var intent: InlinePresentationIntent
        var isOpening: Bool
        /// Shared by the opening and closing marker of one span.
        var spanID: Int
        /// Where the marker at the other end of the span starts.
        var partnerStart: String.Index
    }

    private struct EmphasisRun {
        var character: Character
        var length: Int
        var canOpen: Bool
        var canClose: Bool
        /// The delimiters that are not matched yet. Closing uses them from the start and opening from the end, so spans
        /// nest.
        var remaining: Substring

        func canPair(withClosing closing: EmphasisRun) -> Bool {
            guard character == closing.character else { return false }
            // CommonMark's rule for runs that could be read either way, such as the `*` in `**a*b**`.
            let isAmbiguous = canClose || closing.canOpen
            return isAmbiguous == false || (length + closing.length).isMultiple(of: 3) == false ||
                (length.isMultiple(of: 3) && closing.length.isMultiple(of: 3))
        }
    }

    /// Matches emphasis delimiters the way CommonMark does. `atoms` are the code spans and links to step over.
    static func emphasisMarkers(in markdown: Substring, outside atoms: [Range<String.Index>]) -> [EmphasisMarker] {
        var runs = emphasisRuns(in: markdown, outside: atoms)
        var markers: [EmphasisMarker] = []
        var openRuns: [Int] = []
        // Openers below these positions are known not to fit that kind of closing run.
        var searchFloors: [String: Int] = [:]

        for closingIndex in runs.indices {
            while runs[closingIndex].canClose, runs[closingIndex].remaining.isEmpty == false {
                let closing = runs[closingIndex]
                let floorKey = "\(closing.character)\(closing.canOpen)\(closing.length % 3)"
                let floor = searchFloors[floorKey] ?? 0
                guard let openPosition = openRuns[floor...].lastIndex(where: {
                    runs[$0].canPair(withClosing: closing)
                }) else {
                    searchFloors[floorKey] = openRuns.count
                    break
                }

                let openIndex = openRuns[openPosition]
                let markerLength = min(runs[openIndex].remaining.count, closing.remaining.count, 2)
                markers += emphasisMarkerPair(
                    opening: runs[openIndex].remaining.suffix(markerLength),
                    closing: closing.remaining.prefix(markerLength),
                    spanID: markers.count
                )
                runs[openIndex].remaining.removeLast(markerLength)
                runs[closingIndex].remaining.removeFirst(markerLength)
                openRuns.removeSubrange((runs[openIndex].remaining.isEmpty ? openPosition : openPosition + 1)...)
                searchFloors = searchFloors.mapValues { min($0, openRuns.count) }
            }

            if runs[closingIndex].canOpen, runs[closingIndex].remaining.isEmpty == false {
                openRuns.append(closingIndex)
            }
        }

        return markers.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    private static func emphasisMarkerPair(
        opening: Substring,
        closing: Substring,
        spanID: Int
    ) -> [EmphasisMarker] {
        let intent: InlinePresentationIntent = if opening.first == "~" {
            .strikethrough
        } else {
            opening.count == 2 ? .stronglyEmphasized : .emphasized
        }

        return [
            EmphasisMarker(
                range: opening.startIndex..<opening.endIndex,
                intent: intent,
                isOpening: true,
                spanID: spanID,
                partnerStart: closing.startIndex
            ),
            EmphasisMarker(
                range: closing.startIndex..<closing.endIndex,
                intent: intent,
                isOpening: false,
                spanID: spanID,
                partnerStart: opening.startIndex
            )
        ]
    }

    private static func emphasisRuns(in markdown: Substring, outside atoms: [Range<String.Index>]) -> [EmphasisRun] {
        var runs: [EmphasisRun] = []
        var remainingAtoms = atoms[...]
        var index = markdown.startIndex

        while index < markdown.endIndex {
            if let atom = remainingAtoms.first, index >= atom.lowerBound {
                index = max(index, atom.upperBound)
                remainingAtoms = remainingAtoms.dropFirst()
                continue
            }

            let character = markdown[index]
            if character == "\\" {
                index = markdown.index(index, offsetBy: 2, limitedBy: markdown.endIndex) ?? markdown.endIndex
                continue
            }
            guard character == "*" || character == "_" || character == "~" else {
                index = markdown.index(after: index)
                continue
            }

            let runEnd = markdown[index...].firstIndex { $0 != character } ?? markdown.endIndex
            let run = emphasisRun(of: character, range: index..<runEnd, in: markdown)
            if character != "~" || run.length == 2 {
                runs.append(run)
            }
            index = runEnd
        }

        return runs
    }

    private static func emphasisRun(
        of character: Character,
        range: Range<String.Index>,
        in markdown: Substring
    ) -> EmphasisRun {
        let previous = range.lowerBound > markdown.startIndex
            ? markdown[markdown.index(before: range.lowerBound)] : " "
        let next = range.upperBound < markdown.endIndex ? markdown[range.upperBound] : " "
        let isAfterPunctuation = previous.isPunctuation || previous.isSymbol
        let isBeforePunctuation = next.isPunctuation || next.isSymbol
        let isLeftFlanking = next.isWhitespace == false &&
            (isBeforePunctuation == false || isAfterPunctuation || previous.isWhitespace)
        let isRightFlanking = previous.isWhitespace == false &&
            (isAfterPunctuation == false || isBeforePunctuation || next.isWhitespace)
        // `_` does not work inside a word, so names such as `snake_case` stay as they are.
        let isWordSafe = character != "_"

        return EmphasisRun(
            character: character,
            length: markdown[range].count,
            canOpen: isLeftFlanking && (isWordSafe || isRightFlanking == false || isAfterPunctuation),
            canClose: isRightFlanking && (isWordSafe || isLeftFlanking == false || isBeforePunctuation),
            remaining: markdown[range]
        )
    }
}
