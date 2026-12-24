import Foundation

nonisolated extension NativeEditorDocument {
    /// Puts the current nested lists where the preserved content of the last item has lists, and drops preserved lists
    /// that have no blocks left. Everything else in the item stays.
    static func setNestedLists(
        _ nestedLists: [ProseMirrorNode],
        inLastItemOf itemNodes: inout [ProseMirrorNode]
    ) {
        guard let itemIndex = itemNodes.indices.last else { return }

        let content = itemNodes[itemIndex].content ?? []
        var slots = content.indices.filter { content[$0].isListContainer }[...]
        // With fewer lists than before, the kind tells which ones were deleted.
        let matchesKind = nestedLists.count < slots.count
        var listsBySlot: [Int: ProseMirrorNode] = [:]
        var additionalLists: [ProseMirrorNode] = []

        for nestedList in nestedLists {
            let sameKindSlot = matchesKind ? slots.first { content[$0].type == nestedList.type } : nil
            guard let slot = sameKindSlot ?? slots.first else {
                additionalLists.append(nestedList)
                continue
            }
            listsBySlot[slot] = nestedList
            slots = slots.drop { $0 <= slot }
        }

        itemNodes[itemIndex].content = content.indices.compactMap { index in
            content[index].isListContainer ? listsBySlot[index] : content[index]
        } + additionalLists
    }
}
