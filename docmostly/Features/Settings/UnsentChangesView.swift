import SwiftUI

/// Shows a row in the settings while there are changes the server did not take. It opens the list of them.
struct UnsentChangesSettingsRow: View {
    @Environment(AppState.self) private var appState
    @State private var isShowingChanges = false

    var body: some View {
        if appState.unsentOfflineChanges.isEmpty == false || isShowingChanges {
            Button(action: showChanges) {
                LabeledContent {
                    Text(appState.unsentOfflineChanges.count, format: .number)
                } label: {
                    Label("Changes Not Sent", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                }
            }
            .accessibilityHint("Shows changes that the server did not accept")
            .accessibilityIdentifier("UnsentChangesRow")
            .sheet(isPresented: $isShowingChanges) {
                UnsentChangesView()
            }
        }
    }

    private func showChanges() {
        isShowingChanges = true
    }
}

/// Lists the changes the server did not take, with a way to send each one again or to give it up.
struct UnsentChangesView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var changeToDiscard: UnsentOfflineChange?
    @State private var isConfirmingDiscard = false
    @State private var busyChangeIDs: Set<String> = []
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage {
                    SettingsStatusMessageView(message: errorMessage, isError: true)
                }

                ForEach(appState.unsentOfflineChanges) { change in
                    UnsentChangeRowView(
                        change: change,
                        isBusy: busyChangeIDs.contains(change.id),
                        retry: { retry(change) },
                        discard: { confirmDiscard(change) }
                    )
                }

                if appState.unsentOfflineChanges.isEmpty == false, let waitingText = summary.waitingText {
                    Text(waitingText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .overlay {
                if appState.unsentOfflineChanges.isEmpty {
                    ContentUnavailableView(
                        summary.titleWithoutFailures,
                        systemImage: summary.waitingCount > 0 ? "clock.arrow.circlepath" : "checkmark.circle",
                        description: Text(summary.descriptionWithoutFailures)
                    )
                }
            }
            .navigationTitle("Changes Not Sent")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: close)
                }
            }
            .confirmationDialog(
                "Discard this change?",
                isPresented: $isConfirmingDiscard,
                titleVisibility: .visible,
                presenting: changeToDiscard
            ) { change in
                Button("Discard", role: .destructive) { discard(change) }
                Button("Cancel", role: .cancel) {}
            } message: { change in
                if change.isPageEdit {
                    Text("""
                    Your edits to this page are removed from this device. If you opened the page since starting the \
                    app, that happens the next time it starts. Opening the page before then may still send them.
                    """)
                } else {
                    Text("It is removed from this device and never sent. This cannot be undone.")
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 360)
        #endif
    }

    private var summary: OfflineQueueSummary {
        appState.offlineQueueSummary
    }

    private func close() {
        dismiss()
    }

    private func confirmDiscard(_ change: UnsentOfflineChange) {
        changeToDiscard = change
        isConfirmingDiscard = true
    }

    private func retry(_ change: UnsentOfflineChange) {
        perform(on: change) { try await appState.retryUnsentChange(id: change.id) }
    }

    private func discard(_ change: UnsentOfflineChange) {
        perform(on: change) { try await appState.discardUnsentChange(id: change.id) }
    }

    private func perform(on change: UnsentOfflineChange, _ action: @escaping () async throws -> Void) {
        errorMessage = nil
        busyChangeIDs.insert(change.id)
        Task {
            defer { busyChangeIDs.remove(change.id) }
            do {
                try await action()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct UnsentChangeRowView: View {
    let change: UnsentOfflineChange
    let isBusy: Bool
    let retry: () -> Void
    let discard: () -> Void

    private var waitingChangesText: String {
        change.waitingChangeCount == 1
            ? "1 later change to this page is waiting for it."
            : "\(change.waitingChangeCount) later changes to this page are waiting for it."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(change.title)
                    .font(.headline)

                if let authoredText = change.authoredText {
                    Text(authoredText)
                        .lineLimit(4)
                        .textSelection(.enabled)
                }

                if let errorMessage = change.errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(DocmostlyTheme.destructive)
                }

                if change.waitingChangeCount > 0 {
                    Text(waitingChangesText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Text(change.queuedAt, format: .dateTime.day().month().hour().minute())
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 16) {
                if change.canRetry {
                    Button("Retry", action: retry)
                }
                Button("Discard", role: .destructive, action: discard)

                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Working")
                }
            }
            .buttonStyle(.borderless)
            .disabled(isBusy)
        }
        .padding(.vertical, 4)
    }
}
