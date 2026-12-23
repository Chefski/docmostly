import Foundation

/// What is needed to tell whether a comment reached the server when its answer never arrived.
///
/// It lists the matching comments that existed before the comment was sent. A match that is not listed is the
/// comment itself, so sending it again would post it twice.
nonisolated struct CommentDeliveryCheck: Codable, Equatable, Sendable {
    /// Allows for a device clock that differs from the server's.
    private static let clockTolerance: TimeInterval = 10 * 60

    let knownCommentIDs: Set<String>
    /// Set when `knownCommentIDs` may be incomplete. Older comments are then not taken for the one that was sent.
    let sentAt: Date?

    init(knownCommentIDs: Set<String>, sentAt: Date? = nil) {
        self.knownCommentIDs = knownCommentIDs
        self.sentAt = sentAt
    }

    /// The comment that was sent, if the server has it.
    func deliveredComment(matching signature: CommentSignature, in comments: [DocmostComment]) -> DocmostComment? {
        comments.first { comment in
            guard signature.matches(comment), knownCommentIDs.contains(comment.id) == false else { return false }
            guard let sentAt, let createdAt = comment.createdAt else { return true }
            return createdAt >= sentAt.addingTimeInterval(-Self.clockTolerance)
        }
    }
}

/// Identifies a comment by what its author wrote, before the server has given it an ID.
nonisolated struct CommentSignature: Hashable, Sendable {
    let creatorID: String
    let pageID: String
    let parentCommentID: String?
    let text: String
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
        text = Self.normalized(body.plainText)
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
              comment.type == nil || comment.type == type.rawValue else {
            return false
        }
        return Self.normalized(comment.body?.plainText ?? comment.content ?? "") == text &&
            matchesSelection(of: comment)
    }

    /// The server shortens long selections, so the start is enough.
    private func matchesSelection(of comment: DocmostComment) -> Bool {
        let storedSelection = comment.selection ?? ""
        guard storedSelection.isEmpty == false else { return selection.isEmpty }
        return selection.utf16.starts(with: storedSelection.utf16)
    }

    private static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
