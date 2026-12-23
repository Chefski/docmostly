import SwiftUI

struct NotificationListRow: View {
    @Environment(AppState.self) private var appState

    let notification: DocmostNotification
    let isUnread: Bool
    let markRead: () -> Void

    var body: some View {
        Group {
            if let target = PageOpenTarget(notification: notification) {
                Button {
                    appState.openPage(target)
                    if isUnread {
                        markRead()
                    }
                } label: {
                    NotificationRowView(notification: notification, isUnread: isUnread)
                        .pageOpenIndicator()
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("PageOpenLink.\(target.slugId)")
            } else {
                NotificationRowView(notification: notification, isUnread: isUnread)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if isUnread {
                Button("Mark as Read", systemImage: "checkmark", action: markRead)
                    .tint(.green)
            }
        }
        .contextMenu {
            if isUnread {
                Button("Mark as Read", systemImage: "checkmark", action: markRead)
            }
        }
    }
}
