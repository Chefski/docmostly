import Foundation

/// What is needed to tell whether a comment reached the server when its answer never arrived.
///
/// Only a comment that cannot be another one counts as delivered. In doubt the comment is sent again, because a
/// duplicate can be deleted and a lost comment cannot be brought back.
nonisolated struct CommentDeliveryCheck: Codable, Equatable, Sendable {
    /// How far the server's clock may be behind this device's.
    private static let clockTolerance: TimeInterval = 5
    /// How long after the app gave up the server may still have finished the request.
    private static let lateness: TimeInterval = 30

    /// Comments that are not this one: they existed before it was sent, or another queued comment became them.
    private(set) var knownCommentIDs: Set<String>
    let sentAt: Date
    /// When the app gave up waiting. Nil while it waits, or when it was closed before that.
    private(set) var lostAt: Date?

    init(knownCommentIDs: Set<String>, sentAt: Date) {
        self.knownCommentIDs = knownCommentIDs
        self.sentAt = sentAt
    }

    func excluding(_ commentID: String) -> CommentDeliveryCheck {
        var check = self
        check.knownCommentIDs.insert(commentID)
        return check
    }

    func lost(at date: Date) -> CommentDeliveryCheck {
        var check = self
        check.lostAt = date
        return check
    }

    /// The comment that was sent, if the server has it. An inline comment also needs its place on the page checked,
    /// see `CommentSignature.hasOnePlace(in:)`.
    func deliveredComment(matching signature: CommentSignature, in comments: [DocmostComment]) -> DocmostComment? {
        let earliest = sentAt.addingTimeInterval(-Self.clockTolerance)
        let latest = (lostAt ?? sentAt.addingTimeInterval(DocmostRequestTimeout.standard))
            .addingTimeInterval(Self.lateness)
        return comments.first { comment in
            guard signature.matches(comment), knownCommentIDs.contains(comment.id) == false,
                  let createdAt = comment.createdAt else { return false }
            return earliest <= createdAt && createdAt <= latest
        }
    }
}

/// Identifies a comment by what its author wrote, before the server has given it an ID.
nonisolated struct CommentSignature: Hashable, Sendable {
    /// The server keeps this much of the selected text.
    private static let maximumSelectionLength = 250

    let creatorID: String
    let pageID: String
    let parentCommentID: String?
    let content: [ProseMirrorNode]
    let type: DocmostCommentType
    let selection: String

    init(
        creatorID: String,
        pageID: String,
        parentCommentID: String? = nil,
        body: CommentBody,
        type: DocmostCommentType,
        selection: String? = nil
    ) {
        self.creatorID = creatorID
        self.pageID = pageID
        self.parentCommentID = parentCommentID
        content = Self.normalized(body.document.content)
        self.type = type
        self.selection = selection ?? ""
    }

    func matchingIDs(in comments: [DocmostComment]) -> Set<String> {
        Set(comments.filter(matches).map(\.id))
    }

    func matches(_ comment: DocmostComment) -> Bool {
        guard comment.isLocallyQueued == false,
              comment.creatorId == creatorID,
              comment.pageId == pageID,
              comment.parentCommentId == parentCommentID,
              comment.type == nil || comment.type == type.rawValue,
              matchesSelection(comment.selection ?? ""),
              let body = comment.body else {
            return false
        }
        return Self.normalized(body.document.content) == content
    }

    /// Whether the selected words appear exactly once. The server does not say which words a comment belongs to, so
    /// with several copies a match could be a comment on another one.
    func hasOnePlace(in document: ProseMirrorDocument) -> Bool {
        guard selection.isEmpty == false else { return false }
        let text = document.searchableText
        guard let first = text.range(of: selection), first.isEmpty == false else { return false }
        return text[text.index(after: first.lowerBound)...].contains(selection) == false
    }

    private func matchesSelection(_ storedSelection: String) -> Bool {
        if storedSelection == selection {
            return true
        }
        return storedSelection.utf16.count >= Self.maximumSelectionLength &&
            selection.utf16.starts(with: storedSelection.utf16)
    }

    /// Leaves out what can differ between two spellings of the same content: empty attributes and lists, the order of
    /// marks, and where a run of text is split.
    private static func normalized(_ nodes: [ProseMirrorNode]) -> [ProseMirrorNode] {
        var result: [ProseMirrorNode] = []
        for node in nodes {
            var node = node
            node.attrs = normalized(node.attrs)
            node.marks = node.marks.map { marks in
                marks.map { ProseMirrorMark(type: $0.type, attrs: normalized($0.attrs)) }.sorted { $0.type < $1.type }
            }
            if node.marks?.isEmpty == true {
                node.marks = nil
            }
            node.content = node.content.map(normalized)
            if node.content?.isEmpty == true {
                node.content = nil
            }
            if let text = node.text, let last = result.last, let lastText = last.text,
               last.marks == node.marks, last.attrs == node.attrs {
                result[result.count - 1].text = lastText + text
            } else {
                result.append(node)
            }
        }
        return result
    }

    private static func normalized(_ attributes: [String: ProseMirrorJSONValue]?) -> [String: ProseMirrorJSONValue]? {
        let attributes = attributes?.filter { $0.value != .null }
        return attributes?.isEmpty == true ? nil : attributes
    }
}
