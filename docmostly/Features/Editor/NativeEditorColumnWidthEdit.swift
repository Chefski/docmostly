import Foundation

/// Turns the many values of a slider into one change to the page, made when the slider is released.
nonisolated struct NativeEditorColumnWidthEdit: Equatable {
    /// The column being resized and the width it is shown at, which the page does not have yet.
    private(set) var preview: (columnIndex: Int, width: Double)?
    private var slidingColumnIndex: Int?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.slidingColumnIndex == rhs.slidingColumnIndex &&
            lhs.preview?.columnIndex == rhs.preview?.columnIndex &&
            lhs.preview?.width == rhs.preview?.width
    }

    /// Returns a width to store now. That happens when the value changes without sliding, as with VoiceOver or a key.
    mutating func change(columnIndex: Int, to width: Double) -> Double? {
        guard slidingColumnIndex == columnIndex else { return width }
        preview = (columnIndex, width)
        return nil
    }

    /// Returns the width to store when sliding ends.
    mutating func setSliding(_ isSliding: Bool, columnIndex: Int) -> Double? {
        guard isSliding == false else {
            slidingColumnIndex = columnIndex
            return nil
        }
        defer {
            slidingColumnIndex = nil
            preview = nil
        }
        guard let preview, preview.columnIndex == columnIndex else { return nil }
        return preview.width
    }

    /// The stored widths with the preview in place.
    func applied(to widths: [Double?]) -> [Double?] {
        guard let preview, widths.indices.contains(preview.columnIndex) else { return widths }
        var widths = widths
        widths[preview.columnIndex] = preview.width
        return widths
    }
}
