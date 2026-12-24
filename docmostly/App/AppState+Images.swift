import Foundation

extension AppState {
    func loadAuthenticatedImageData(from url: URL) async throws -> Data {
        guard let apiClient = sessionClient else {
            throw APIError.connectionFailed("Images require a network connection.")
        }
        // Pages can show images from other servers.
        let isOnThisServer = self.apiClient.map { client in
            DocmostURLSessionFactory.isRedirectAllowed(from: client.baseURL, to: url)
        } ?? false
        return try await apiClient.perform(isSessionRequest: isOnThisServer) {
            try await $0.loadImageData(from: url)
        }
    }
}
