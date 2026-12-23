import Foundation

nonisolated struct PageTreeChildLoadResult: Sendable {
    let parentID: String
    let treeRevision: Int
    /// The newest page change when the request was sent. Later ones may be missing from `childNodes`.
    let changeRevision: Int
    let childNodes: [PageTreeNode]
}
