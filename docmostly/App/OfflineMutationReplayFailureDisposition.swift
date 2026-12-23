import Foundation

nonisolated enum OfflineMutationReplayFailureDisposition: Equatable {
    /// The failure says nothing about this change: replay was cancelled, the session ended, or the device is offline.
    case stopWithoutMutation
    case dropRecord
    case retainForRetry

    init(error: any Error, payload: OfflineMutationPayload? = nil) {
        if AppState.isCancellation(error) || RequestDelivery.neverLeftTheDevice(error) {
            self = .stopWithoutMutation
            return
        }

        guard let apiError = error as? APIError else {
            self = .retainForRetry
            return
        }

        switch apiError {
        case .httpStatus(401, _):
            self = .stopWithoutMutation
        case .httpStatus(let status, _)
            where status >= 400 && status < 500 && status != 403 && status != 408 && status != 429:
            self = payload?.canDropAfterPermanentClientFailure == true ? .dropRecord : .retainForRetry
        case .connectionFailed,
                .invalidResponse,
                .httpStatus,
                .missingData,
                .decodingFailed,
                .responseTooLarge:
            self = .retainForRetry
        }
    }

    /// Whether the server is in trouble, so the changes queued behind this one would only fail too.
    static func stopsReplay(after error: any Error) -> Bool {
        if let urlError = error as? URLError {
            return urlError.code == .timedOut || urlError.code == .networkConnectionLost
        }
        guard let apiError = error as? APIError else { return false }
        return switch apiError {
        case .connectionFailed: true
        case .httpStatus(let status, _): status == 408 || status == 429 || status >= 500
        case .invalidResponse, .missingData, .decodingFailed, .responseTooLarge: false
        }
    }
}

/// What a failed request says about whether the server acted on it.
nonisolated enum RequestDelivery {
    static func neverLeftTheDevice(_ error: any Error) -> Bool {
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
             .internationalRoamingOff, .dataNotAllowed:
            true
        default:
            false
        }
    }

    /// True unless the request never got out or the server turned it down.
    static func mayHaveReachedServer(_ error: any Error) -> Bool {
        if neverLeftTheDevice(error) {
            return false
        }
        if case APIError.httpStatus(let status, _) = error {
            return status == 408 || status >= 500
        }
        return true
    }
}

/// Why a queued page change could not be sent although the server answered.
nonisolated enum OfflinePageReplayError: LocalizedError, Equatable {
    case documentStorageUnavailable
    case collaborationTokenMissing
    case draftCannotBeMerged

    var errorDescription: String? {
        switch self {
        case .documentStorageUnavailable:
            "This page's offline copy could not be opened."
        case .collaborationTokenMissing:
            "The server did not allow editing this page together with others."
        case .draftCannotBeMerged:
            "This page has content the app does not support, so your edits cannot be added without losing it."
        }
    }
}
