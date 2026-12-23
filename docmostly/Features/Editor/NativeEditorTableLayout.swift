import Foundation
import SwiftUI

enum NativeEditorTableLayout {
    struct CSSRGBAComponents {
        var red: Double
        var green: Double
        var blue: Double
        var opacity: Double
    }

    nonisolated static let minimumColumnWidth: CGFloat = 128
    static let defaultColumnWidth: CGFloat = 184
    static let compactColumnWidth: CGFloat = 168
    nonisolated static let maximumColumnWidth: CGFloat = 480
    nonisolated static let rowMinimumHeight: CGFloat = 48
    static let columnHandleHeight: CGFloat = 24
    static let rowHandleWidth: CGFloat = 24
    static let resizeHandleWidth: CGFloat = 14
    static let cellHorizontalPadding: CGFloat = 12
    static let cellVerticalPadding: CGFloat = 10
    static let cornerRadius: CGFloat = 10
    static let gridVerticalPadding: CGFloat = 4

    static var borderStyle: Color {
        Color.secondary.opacity(0.16)
    }

    static var outerBorderStyle: Color {
        Color.secondary.opacity(0.18)
    }

    static var surfaceBackground: Color {
        Color.clear
    }

    static var headerBackground: Color {
        Color.clear
    }

    static var bodyForeground: Color {
        Color.primary.opacity(0.92)
    }

    static var handleForeground: Color {
        Color.secondary.opacity(0.76)
    }

    static var selectionAccent: Color {
        Color(red: 0.89, green: 0.67, blue: 0.00)
    }

    static func font(for cell: NativeEditorTableCell) -> Font {
        cell.isHeader ? .callout.bold() : .callout
    }

    static func columnWidth(for table: NativeEditorTable, columnIndex: Int, isCompactWidth: Bool) -> CGFloat {
        if let storedWidth = table.columnWidth(at: columnIndex) {
            return min(max(CGFloat(storedWidth), minimumColumnWidth), maximumColumnWidth)
        }

        return isCompactWidth ? compactColumnWidth : defaultColumnWidth
    }

    /// The widths to show while a column is being resized.
    nonisolated static func columnWidths(
        _ widths: [CGFloat],
        applying resize: NativeEditorTableColumnResize?
    ) -> [CGFloat] {
        guard let resize, widths.indices.contains(resize.columnIndex) else { return widths }
        var widths = widths
        widths[resize.columnIndex] = min(max(CGFloat(resize.width), minimumColumnWidth), maximumColumnWidth)
        return widths
    }

    /// The width to store after dragging a column's edge, within the limits that the page accepts.
    nonisolated static func resizedColumnWidth(from width: CGFloat, translation: CGFloat) -> Int {
        Int(min(max(width + translation, 96), maximumColumnWidth).rounded())
    }

    static func cellBackground(for cell: NativeEditorTableCell) -> Color {
        if let backgroundColor = cell.backgroundColor,
           let cssBackground = cssBackgroundColor(from: backgroundColor) {
            return cssBackground
        }

        if let backgroundColorName = cell.backgroundColorName,
           let namedBackground = backgroundColor(for: backgroundColorName) {
            return namedBackground
        }

        return cell.isHeader ? headerBackground : Color.clear
    }

    private static func cssBackgroundColor(from value: String) -> Color? {
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let hexColor = Color(docmostlyHex: trimmedValue) {
            return hexColor
        }

        guard let components = cssRGBAComponents(from: trimmedValue) else { return nil }
        return Color(
            red: components.red / 255,
            green: components.green / 255,
            blue: components.blue / 255,
            opacity: components.opacity
        )
    }

    nonisolated static func cssRGBAComponents(from value: String) -> CSSRGBAComponents? {
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowercasedValue = trimmedValue.lowercased()
        guard lowercasedValue.hasPrefix("rgb(") || lowercasedValue.hasPrefix("rgba("),
              let openParen = trimmedValue.firstIndex(of: "("),
              let closeParen = trimmedValue.lastIndex(of: ")") else {
            return nil
        }

        let components = trimmedValue[trimmedValue.index(after: openParen)..<closeParen]
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard components.count >= 3,
              let red = cssColorComponent(from: components[0]),
              let green = cssColorComponent(from: components[1]),
              let blue = cssColorComponent(from: components[2]) else {
            return nil
        }

        let opacity = components.indices.contains(3) ? cssAlphaComponent(from: components[3]) ?? 1 : 1
        return CSSRGBAComponents(red: red, green: green, blue: blue, opacity: opacity)
    }

    nonisolated private static func cssColorComponent(from value: String) -> Double? {
        if value.hasSuffix("%") {
            let percentageText = value.dropLast().trimmingCharacters(in: .whitespacesAndNewlines)
            guard let percentage = Double(percentageText) else { return nil }
            return min(max(percentage / 100, 0), 1) * 255
        }

        guard let component = Double(value) else { return nil }
        return min(max(component, 0), 255)
    }

    nonisolated private static func cssAlphaComponent(from value: String) -> Double? {
        if value.hasSuffix("%") {
            let percentageText = value.dropLast().trimmingCharacters(in: .whitespacesAndNewlines)
            guard let percentage = Double(percentageText) else { return nil }
            return min(max(percentage / 100, 0), 1)
        }

        guard let alpha = Double(value) else { return nil }
        return min(max(alpha, 0), 1)
    }

    private static func backgroundColor(for name: String) -> Color? {
        switch name.lowercased() {
        case "blue":
            Color.blue.opacity(0.16)
        case "green":
            Color.green.opacity(0.16)
        case "yellow":
            Color.yellow.opacity(0.22)
        case "red":
            Color.red.opacity(0.16)
        case "pink":
            Color.pink.opacity(0.16)
        case "purple":
            Color.purple.opacity(0.16)
        case "gray", "grey":
            Color.secondary.opacity(0.10)
        default:
            nil
        }
    }
}
