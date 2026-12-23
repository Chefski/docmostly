import Foundation
import SwiftUI

/// Finds the inline Markdown that one edit completed.
///
/// Only syntax the edit added counts. Asterisks, underscores, and links that were already in the text stay as they are.
enum NativeEditorInlineInputRules {
    struct Autolink: Equatable {
        let range: Range<Int>
        let href: String
    }

    /// Stands in for characters that rules must not read as syntax, such as inline code and mentions.
    static let opaqueCharacter: Character = "\u{FFFC}"

    private static let syntaxCharacters: Set<Character> = ["*", "_", "~", "`", "$", "[", "]", "(", ")"]

    /// The text of a block with inline code and atoms masked out.
    static func characters(in text: AttributedString) -> [Character] {
        // Count offsets in the whole text. A run on its own can split a character from its combining accent.
        var characters = Array(text.characters)
        var index = text.startIndex
        var offset = 0

        for run in text.runs where isOpaque(run) {
            let start = offset + text.characters.distance(from: index, to: run.range.lowerBound)
            let end = start + text.characters.distance(from: run.range.lowerBound, to: run.range.upperBound)
            for maskedOffset in start..<max(start, end) where maskedOffset < characters.count {
                characters[maskedOffset] = opaqueCharacter
            }
            index = run.range.upperBound
            offset = end
        }
        return characters
    }

    static func matches(
        in characters: [Character],
        completedBy change: NativeEditorTextChange
    ) -> [NativeEditorInlineMarkdownMatch] {
        guard mayCompleteSyntax(change, in: characters) else { return [] }
        var scanner = NativeEditorInlineMarkdownScanner(characters: characters, change: change)
        return scanner.scan()
    }

    /// Bare web addresses that the edit ended by adding whitespace after them.
    static func autolinks(in characters: [Character], completedBy change: NativeEditorTextChange) -> [Autolink] {
        change.insertedRange.compactMap { index in
            guard characters.indices.contains(index), characters[index].isWhitespace else { return nil }
            return autolink(in: characters, endingAt: index)
        }
    }

    private static func isOpaque(_ run: AttributedString.Runs.Run) -> Bool {
        run.inlinePresentationIntent?.contains(.code) == true || run.attributes.hasNativeEditorAtomicInlineAttribute
    }

    /// Ordinary typing completes no syntax, so it can skip scanning the block.
    private static func mayCompleteSyntax(_ change: NativeEditorTextChange, in characters: [Character]) -> Bool {
        let range = change.insertedRange
        guard range.isEmpty else {
            return characters[range].contains(where: syntaxCharacters.contains)
        }
        guard range.lowerBound > 0, range.lowerBound < characters.count else { return false }
        return syntaxCharacters.contains(characters[range.lowerBound - 1]) &&
            syntaxCharacters.contains(characters[range.lowerBound])
    }
}

private extension NativeEditorInlineInputRules {
    /// Country codes that people type far more often as a file extension.
    static let fileExtensionCountryCodes: Set<String> = ["cc", "md", "ml", "mm", "ps", "py", "rs", "sh", "so", "tf"]

    /// Top-level domains that turn an address without a scheme into a link. "Node.js" and "config.yaml" are not links.
    static let topLevelDomains: Set<String> = {
        let genericDomains: Set<String> = [
            "app", "biz", "blog", "cloud", "club", "com", "design", "dev", "digital", "edu", "email", "eu", "gov",
            "info", "int", "live", "media", "mil", "museum", "name", "net", "network", "news", "online", "org",
            "page", "pro", "shop", "site", "software", "space", "store", "systems", "tech", "today", "travel", "uk",
            "wiki", "world", "xyz"
        ]
        let countryCodes = Locale.Region.isoRegions.map { $0.identifier.lowercased() }.filter { $0.count == 2 }
        return genericDomains.union(countryCodes).subtracting(fileExtensionCountryCodes)
    }()

    static func autolink(in characters: [Character], endingAt end: Int) -> Autolink? {
        var tokenStart = end
        while tokenStart > 0, characters[tokenStart - 1].isWhitespace == false {
            tokenStart -= 1
        }

        for start in tokenStart..<end where isAddressStart(start, tokenStart: tokenStart, in: characters) {
            let rawEnd = characters[start..<end].firstIndex(where: "<>\"".contains) ?? end
            let addressEnd = trimmingTrailingPunctuation(in: characters, range: start..<rawEnd)
            // Parsing a URL is slow, so skip ordinary words when a long text arrives at once.
            guard characters[start..<addressEnd].contains(where: ".:".contains) else { continue }

            let address = String(characters[start..<addressEnd])
            guard
                let link = NativeEditorDocument.normalizedSafeWebLink(from: address),
                link.href == address || hasRecognizedDomain(address)
            else {
                continue
            }
            return Autolink(range: start..<addressEnd, href: link.href)
        }
        return nil
    }

    static func isAddressStart(_ index: Int, tokenStart: Int, in characters: [Character]) -> Bool {
        guard characters[index].isLetter || characters[index].isNumber else { return false }
        return index == tokenStart || "([{\"'<".contains(characters[index - 1])
    }

    static func hasRecognizedDomain(_ address: String) -> Bool {
        let host = address.prefix { "/?#".contains($0) == false }.lowercased()
        guard host.hasPrefix("www.") == false else { return true }
        guard let topLevelDomain = host.split(separator: ".").last else { return false }
        return topLevelDomains.contains(String(topLevelDomain))
    }

    static func trimmingTrailingPunctuation(in characters: [Character], range: Range<Int>) -> Int {
        let openingDelimiters: [Character: Character] = [")": "(", "]": "[", "}": "{"]
        var end = range.upperBound

        while end > range.lowerBound {
            let last = characters[end - 1]
            if let opening = openingDelimiters[last] {
                let address = characters[range.lowerBound..<end]
                let openingCount = address.count { $0 == opening }
                guard address.count(where: { $0 == last }) > openingCount else { break }
            } else if ".,;:!?".contains(last) == false {
                break
            }
            end -= 1
        }
        return end
    }
}
