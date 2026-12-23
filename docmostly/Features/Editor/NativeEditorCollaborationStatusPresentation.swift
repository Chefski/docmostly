import Foundation

struct NativeEditorCollabStatusPresentation {
    let realtimeStatus: NativeEditorRealtimeStatus
    let canEdit: Bool
    let pendingRemoteUpdate: NativeEditorRemoteUpdate?
    var unsupportedContent: NativeEditorUnsupportedContent?

    /// Explains a page that is read-only because of what is in it.
    var message: String? {
        unsupportedContent?.message
    }

    var title: String {
        if unsupportedContent != nil, realtimeStatus != .conflict {
            return "Read-only"
        }
        switch realtimeStatus {
        case .connected:
            return canEdit ? "Live" : "Read-only"
        case .connecting:
            return "Reconnecting"
        case .conflict:
            return "Remote update"
        case .authenticationFailed:
            return "Failed auth"
        case .failed:
            return "Sync failed"
        case .disconnected:
            return canEdit ? "Offline" : "Read-only"
        }
    }

    var imageName: String {
        if unsupportedContent != nil, realtimeStatus != .conflict {
            return "lock"
        }
        return switch realtimeStatus {
        case .connected:
            canEdit ? "checkmark.circle" : "lock"
        case .connecting:
            "arrow.triangle.2.circlepath"
        case .conflict:
            "exclamationmark.triangle"
        case .authenticationFailed:
            "person.crop.circle.badge.exclamationmark"
        case .failed:
            "wifi.exclamationmark"
        case .disconnected:
            canEdit ? "wifi.slash" : "lock"
        }
    }

    var isVisible: Bool {
        if unsupportedContent != nil {
            return true
        }
        return switch realtimeStatus {
        case .disconnected:
            pendingRemoteUpdate != nil || canEdit == false
        case .connected:
            pendingRemoteUpdate != nil || canEdit == false
        case .connecting:
            false
        case .conflict, .authenticationFailed, .failed:
            true
        }
    }
}
