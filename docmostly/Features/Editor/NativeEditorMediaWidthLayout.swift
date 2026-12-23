import SwiftUI

/// Gives its content the width a media block asks for, measured against the space the block is offered.
struct NativeEditorMediaWidthLayout: Layout {
    /// The block's stored width: a percentage such as "50%", a number of pixels, or nil for the full width.
    let width: String?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        guard let availableWidth = proposal.width, availableWidth.isFinite else {
            return subview.sizeThatFits(proposal)
        }
        let resolvedWidth = Self.resolvedWidth(width, availableWidth: availableWidth)
        return CGSize(
            width: resolvedWidth,
            height: subview.sizeThatFits(.init(width: resolvedWidth, height: nil)).height
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: .init(bounds.size))
    }

    nonisolated static func resolvedWidth(_ width: String?, availableWidth: CGFloat) -> CGFloat {
        guard let width = width?.trimmingCharacters(in: .whitespacesAndNewlines), width.isEmpty == false else {
            return availableWidth
        }
        if width.hasSuffix("%"), let percentage = Double(width.dropLast()) {
            return availableWidth * CGFloat(min(max(percentage, 1), 100) / 100)
        }
        if let pixels = Double(width) {
            return min(availableWidth, CGFloat(max(pixels, 44)))
        }
        return availableWidth
    }
}
