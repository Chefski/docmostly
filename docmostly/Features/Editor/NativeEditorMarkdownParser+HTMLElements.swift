import Foundation

extension NativeEditorMarkdownParser {
    struct HTMLElement {
        var tagName: String
        var range: NSRange
        var attrs: [String: String]
        var body: String
    }

    private struct HTMLOpenTag {
        var name: String
        var text: String
        var range: NSRange
    }

    /// The elements with one of the tag names, separated by `|`, in document order and including nested ones. Opening
    /// and closing tags are paired by depth, so an element that contains another one of its kind stays whole.
    static func htmlElements(named tagNames: String, in html: String) -> [HTMLElement] {
        var elements: [HTMLElement] = []
        var openTags: [HTMLOpenTag] = []

        for match in htmlRegexMatches(pattern: #"</?(\#(tagNames))\b[^>]*>"#, in: html) {
            guard let text = htmlRegexString(match: match, captureIndex: 0, in: html),
                  let name = htmlRegexString(match: match, captureIndex: 1, in: html)?.lowercased() else {
                continue
            }

            guard text.hasPrefix("</") else {
                if text.hasSuffix("/>") == false {
                    openTags.append(HTMLOpenTag(name: name, text: text, range: match.range))
                }
                continue
            }

            guard let openIndex = openTags.lastIndex(where: { $0.name == name }) else { continue }
            let openTag = openTags[openIndex]
            openTags.removeSubrange(openIndex...)
            let bodyRange = NSRange(
                location: NSMaxRange(openTag.range),
                length: match.range.location - NSMaxRange(openTag.range)
            )
            guard let body = Range(bodyRange, in: html) else { continue }
            elements.append(HTMLElement(
                tagName: name,
                range: NSRange(
                    location: openTag.range.location,
                    length: NSMaxRange(match.range) - openTag.range.location
                ),
                attrs: docmostInlineHTMLAttributes(from: openTag.text),
                body: String(html[body])
            ))
        }

        return elements.sorted { $0.range.location < $1.range.location }
    }

    /// The elements that are not inside another one of them.
    static func outermostHTMLElements(named tagNames: String, in html: String) -> [HTMLElement] {
        var end = 0
        return htmlElements(named: tagNames, in: html).filter { element in
            guard element.range.location >= end else { return false }
            end = NSMaxRange(element.range)
            return true
        }
    }
}
