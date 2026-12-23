import Foundation
import SwiftUI

extension NativeEditorMarkdownParser {
    struct InlineMarkdownMatch {
        var range: Range<String.Index>
        /// Builds the text to show for the match.
        var makeText: () -> AttributedString
    }

    /// Reads the code spans, links, emphasis and bare web URLs of one text in a single pass from left to right.
    struct InlineMarkdownScanner {
        private let markdown: Substring
        private let autolinksBareWebURLs: Bool
        private let autolinksBareDomains: Bool
        private let atoms: [InlineMarkdownMatch]
        private let markers: [EmphasisMarker]

        private var output = AttributedString("")
        private var index: String.Index
        private var openMarkers: [(marker: EmphasisMarker, outerIntent: InlinePresentationIntent)] = []
        private var intent: InlinePresentationIntent = []
        private var ignoredSpanIDs: Set<Int> = []

        init(_ markdown: Substring, autolinksBareWebURLs: Bool, autolinksBareDomains: Bool) {
            self.markdown = markdown
            self.autolinksBareWebURLs = autolinksBareWebURLs
            self.autolinksBareDomains = autolinksBareDomains
            atoms = inlineMarkdownAtoms(in: markdown)
            markers = emphasisMarkers(in: markdown, outside: atoms.map(\.range))
            index = markdown.startIndex
        }

        mutating func attributedText() -> AttributedString {
            var atomIndex = atoms.startIndex
            var markerIndex = markers.startIndex

            while atomIndex < atoms.endIndex || markerIndex < markers.endIndex {
                let atomStart = atomIndex < atoms.endIndex ? atoms[atomIndex].range.lowerBound : markdown.endIndex
                if markerIndex < markers.endIndex, markers[markerIndex].range.lowerBound < atomStart {
                    consume(markers[markerIndex])
                    markerIndex += 1
                } else {
                    consume(atoms[atomIndex])
                    atomIndex += 1
                }
            }

            appendText(before: markdown.endIndex)
            return output
        }

        private mutating func consume(_ atom: InlineMarkdownMatch) {
            appendText(before: atom.range.lowerBound)
            // A bare URL that started earlier may already have taken this text.
            guard atom.range.lowerBound >= index else { return }

            append(atom.makeText())
            index = atom.range.upperBound
        }

        private mutating func consume(_ marker: EmphasisMarker) {
            appendText(before: marker.range.lowerBound)
            guard marker.range.lowerBound >= index, ignoredSpanIDs.contains(marker.spanID) == false else {
                ignoredSpanIDs.insert(marker.spanID)
                return
            }

            if marker.isOpening {
                openMarkers.append((marker, intent))
                intent.formUnion(marker.intent)
            } else if let opening = openMarkers.popLast() {
                intent = opening.outerIntent
            }
            index = marker.range.upperBound
        }

        /// Appends the text up to `end`. Only a bare URL may reach past it, but never past the emphasis it is in.
        private mutating func appendText(before end: String.Index) {
            let emphasisEnd = openMarkers.last?.marker.partnerStart ?? markdown.endIndex

            while autolinksBareWebURLs, index < end,
                  let match = bareWebURLInlineMarkdownMatch(
                      in: markdown[index..<emphasisEnd],
                      before: end,
                      allowsBareDomains: autolinksBareDomains
                  ) {
                appendPlainText(before: match.range.lowerBound)
                append(match.makeText())
                index = match.range.upperBound
            }

            appendPlainText(before: end)
        }

        private mutating func appendPlainText(before end: String.Index) {
            guard index < end else { return }
            append(AttributedString(unescapedMarkdownPlainText(String(markdown[index..<end]))))
            index = end
        }

        private mutating func append(_ text: AttributedString) {
            guard intent.isEmpty == false else {
                output += text
                return
            }

            var text = text
            insertInlineIntent(intent, into: &text)
            output += text
        }
    }

    static func applyInlineMark(_ mark: NativeEditorTextMark, to text: inout AttributedString) {
        switch mark {
        case .bold:
            insertInlineIntent(.stronglyEmphasized, into: &text)
        case .italic:
            insertInlineIntent(.emphasized, into: &text)
        case .strikethrough:
            insertInlineIntent(.strikethrough, into: &text)
        case .code:
            insertInlineIntent(.code, into: &text)
        default:
            NativeEditorDocument.apply([mark], to: &text)
        }
    }

    /// Adds the intent to every run, keeping the ones that are already there.
    static func insertInlineIntent(_ intent: InlinePresentationIntent, into text: inout AttributedString) {
        for range in text.runs.map(\.range) {
            text[range].inlinePresentationIntent = (text[range].inlinePresentationIntent ?? []).union(intent)
        }
    }

    // MARK: - Code spans and links

    private static func inlineMarkdownAtoms(in markdown: Substring) -> [InlineMarkdownMatch] {
        var atoms: [InlineMarkdownMatch] = []
        let labels = MarkdownLinkLabels(in: markdown)
        var index = markdown.startIndex

        while index < markdown.endIndex {
            let nextIndex = markdown.index(after: index)
            switch markdown[index] {
            case "\\":
                index = nextIndex < markdown.endIndex ? markdown.index(after: nextIndex) : nextIndex
            case "!" where nextIndex < markdown.endIndex && markdown[nextIndex] == "[":
                index = markdown.index(after: nextIndex)
            case "`":
                let run = backtickRun(in: markdown, startingAt: index)
                let codeSpan = markdownCodeSpan(in: markdown, openingRun: run)
                if let codeSpan {
                    atoms.append(InlineMarkdownMatch(range: codeSpan) {
                        inlineCodeText(in: markdown[codeSpan], delimiterLength: markdown[run].count)
                    })
                }
                index = codeSpan?.upperBound ?? run.upperBound
            case "[":
                if let labelEnd = labels.end(ofLabelStartingAt: index),
                   let link = inlineMarkdownLink(in: markdown, labelStart: index, labelEnd: labelEnd) {
                    atoms.append(link)
                    index = link.range.upperBound
                } else {
                    index = nextIndex
                }
            default:
                index = nextIndex
            }
        }

        return atoms
    }

    private static func inlineMarkdownLink(
        in markdown: Substring,
        labelStart: String.Index,
        labelEnd: String.Index
    ) -> InlineMarkdownMatch? {
        let parenthesisIndex = markdown.index(after: labelEnd)
        guard
            let destinationEnd = closingMarkdownLinkDestinationIndex(
                in: markdown,
                startingAt: markdown.index(after: parenthesisIndex)
            )
        else {
            return nil
        }

        let labelRange = markdown.index(after: labelStart)..<labelEnd
        let destination = markdownLinkSource(
            from: String(markdown[markdown.index(after: parenthesisIndex)..<destinationEnd])
        )
        guard labelRange.isEmpty == false, let url = URL(string: destination) else { return nil }

        return InlineMarkdownMatch(range: labelStart..<markdown.index(after: destinationEnd)) {
            var text = attributedInlineMarkdown(from: String(markdown[labelRange]), autolinksBareWebURLs: false)
            text.link = url
            if let link = NativeEditorDocument.preservedLink(href: destination) {
                text[NativeEditorLinkAttribute.self] = link
            }
            return text
        }
    }

    private static func inlineCodeText(in span: Substring, delimiterLength: Int) -> AttributedString {
        var content = span.dropFirst(delimiterLength).dropLast(delimiterLength)
        // One space on each side separates the delimiters from code that starts or ends with a backtick.
        if content.first == " ", content.last == " ", content.contains(where: { $0 != " " }) {
            content = content.dropFirst().dropLast()
        }

        var text = AttributedString(String(content))
        text.inlinePresentationIntent = .code
        return text
    }
}
