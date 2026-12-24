import SwiftUI

struct RecentPagesRailView: View {
    @Environment(\.placesToolbarOnSide) private var placesToolbarOnSide
    @Environment(\.showsSingleColumn) private var showsSingleColumn

    let items: [PageBrowserItem]
    let isLoading: Bool
    let errorMessage: String?
    let isOffline: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: PageBrowserMetrics.railSectionSpacing) {
            Text("Recently updated")
                .font(.headline)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PageBrowserMetrics.railHorizontalPadding)

            if isLoading && items.isEmpty {
                ProgressView("Loading recent pages")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, PageBrowserMetrics.railHorizontalPadding)
            } else if items.isEmpty {
                ContentUnavailableView("No Recently Updated Pages", systemImage: "clock")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, PageBrowserMetrics.railHorizontalPadding)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: PageBrowserMetrics.railCardSpacing) {
                        ForEach(items) { item in
                            PageOpenLink(target: PageOpenTarget(item: item)) {
                                RecentPageCardView(item: item)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, PageBrowserMetrics.railHorizontalPadding)
                    .padding(.vertical, PageBrowserMetrics.railCardVerticalOverflowPadding)
                    .scrollTargetLayout()
                }
                .mask(edgeFade)
                .padding(.vertical, -PageBrowserMetrics.railCardVerticalOverflowPadding)
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(DocmostlyTheme.destructive)
                    .padding(.horizontal, PageBrowserMetrics.railHorizontalPadding)
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// Fades the cards and their shadows at the sides, unless the rail reaches both edges of the screen.
    private var edgeFade: some View {
        let reachesScreenEdges = showsSingleColumn && placesToolbarOnSide == false
        let width = reachesScreenEdges ? 0 : PageBrowserMetrics.railHorizontalPadding

        return HStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: width)
            Rectangle()
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: width)
        }
    }
}

private struct RecentPageCardView: View {
    let item: PageBrowserItem

    var body: some View {
        DocmostlyGlassPanel(
            cornerRadius: PageBrowserMetrics.railCardCornerRadius,
            isInteractive: true
        ) {
            VStack(alignment: .leading, spacing: PageBrowserMetrics.railCardContentSpacing) {
                PageBrowserItemIcon(icon: item.icon)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Spacer(minLength: 0)

                Text(item.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if let updatedAt = item.updatedAt {
                    Text(updatedAt.formatted(.relative(presentation: .named)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(PageBrowserMetrics.railCardPadding)
            .frame(
                width: PageBrowserMetrics.railCardWidth,
                height: PageBrowserMetrics.railCardHeight,
                alignment: .leading
            )
        }
        .contentShape(.rect(cornerRadius: PageBrowserMetrics.railCardCornerRadius))
        .accessibilityLabel(item.title)
    }
}
