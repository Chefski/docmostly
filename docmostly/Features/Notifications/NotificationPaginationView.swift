import SwiftUI

struct NotificationPaginationView: View {
    let isLoading: Bool
    let isListLoading: Bool
    let loadsAutomatically: Bool
    let errorMessage: String?
    let loadNextPage: () -> Void
    let loadOlder: () -> Void

    var body: some View {
        VStack {
            if isLoading {
                ProgressView("Loading more")
            } else if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(DocmostlyTheme.destructive)
                Button("Try Again", systemImage: "arrow.clockwise", action: loadNextPage)
            } else if loadsAutomatically {
                ProgressView()
                    .accessibilityLabel("Loading more notifications")
                    .task(id: isListLoading) {
                        guard isListLoading == false else { return }
                        loadNextPage()
                    }
            } else {
                Button("Load Older", systemImage: "arrow.down", action: loadOlder)
                    .disabled(isListLoading)
            }
        }
        .frame(maxWidth: .infinity)
    }
}
