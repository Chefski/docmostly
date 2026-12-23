import SwiftUI

/// Shows the outcome of the last action. Both messages appear when a change was saved but refreshing the list failed.
struct SettingsMessagesView: View {
    let errorMessage: String?
    let statusMessage: String?

    var body: some View {
        if let statusMessage {
            SettingsStatusMessageView(message: statusMessage, isError: false)
        }
        if let errorMessage {
            SettingsStatusMessageView(message: errorMessage, isError: true)
        }
    }
}
