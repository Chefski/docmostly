import Foundation
import Synchronization

nonisolated protocol HTTPDataLoading: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
    func data(for request: URLRequest, maximumBytes: Int) async throws -> (Data, URLResponse)
    func upload(for request: URLRequest, fromFile fileURL: URL) async throws -> (Data, URLResponse)
}

nonisolated enum DocmostResponseSizeLimit {
    static let maximumBytes = 10_000_000
    static let maximumExportBytes = 250_000_000
}

/// How long a request may go without receiving data before it fails.
nonisolated enum DocmostRequestTimeout {
    static let standard: TimeInterval = 15
    static let logout: TimeInterval = 5
    /// Uploads, exports, and other requests where the server works for a while before it answers.
    static let transfer: TimeInterval = 60
}

nonisolated extension HTTPDataLoading {
    func data(for request: URLRequest, maximumBytes: Int) async throws -> (Data, URLResponse) {
        try await data(for: request)
    }
}

nonisolated enum DocmostURLSessionFactory {
    static func makeAPIURLSession() -> any HTTPDataLoading {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        return DocmostRedirectGuardedSession(configuration: configuration)
    }

    static func isRedirectAllowed(from originalURL: URL, to redirectURL: URL) -> Bool {
        guard
            let originalScheme = originalURL.scheme?.lowercased(),
            let redirectScheme = redirectURL.scheme?.lowercased(),
            let originalHost = originalURL.host?.lowercased(),
            let redirectHost = redirectURL.host?.lowercased()
        else {
            return false
        }

        return originalScheme == redirectScheme &&
            originalHost == redirectHost &&
            normalizedPort(for: originalURL) == normalizedPort(for: redirectURL)
    }

    private static func normalizedPort(for url: URL) -> Int? {
        if let port = url.port {
            return port
        }

        switch url.scheme?.lowercased() {
        case "https":
            return 443
        case "http":
            return 80
        default:
            return nil
        }
    }
}

nonisolated private final class DocmostRedirectGuardedSession: HTTPDataLoading {
    private let session: URLSession

    init(configuration: URLSessionConfiguration) {
        session = URLSession(configuration: configuration, delegate: nil, delegateQueue: nil)
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await data(for: request, maximumBytes: DocmostResponseSizeLimit.maximumBytes)
    }

    func data(for request: URLRequest, maximumBytes: Int) async throws -> (Data, URLResponse) {
        try await DocmostResponseCollector(maximumBytes: maximumBytes).response(to: session.dataTask(with: request))
    }

    func upload(for request: URLRequest, fromFile fileURL: URL) async throws -> (Data, URLResponse) {
        try await DocmostResponseCollector(maximumBytes: DocmostResponseSizeLimit.maximumBytes)
            .response(to: session.uploadTask(with: request, fromFile: fileURL))
    }
}

/// Collects one response body in the chunks URLSession delivers, on the session's delegate queue.
nonisolated private final class DocmostResponseCollector: NSObject, URLSessionDataDelegate {
    private struct State {
        var continuation: CheckedContinuation<(Data, URLResponse), any Error>?
        var body = Data()
        var isTooLarge = false
        var result: Result<(Data, URLResponse), any Error>?
    }

    private let maximumBytes: Int
    private let state = Mutex(State())

    init(maximumBytes: Int) {
        self.maximumBytes = maximumBytes
    }

    func response(to task: URLSessionDataTask) async throws -> (Data, URLResponse) {
        task.delegate = self
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                // Cancelling before this point can already have completed the task.
                let result = state.withLock { state in
                    if state.result == nil {
                        state.continuation = continuation
                    }
                    return state.result
                }
                if let result {
                    continuation.resume(with: result)
                } else {
                    task.resume()
                }
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard
            let originalURL = task.originalRequest?.url,
            let redirectURL = request.url,
            DocmostURLSessionFactory.isRedirectAllowed(from: originalURL, to: redirectURL)
        else {
            completionHandler(nil)
            return
        }

        completionHandler(request)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let expectedBytes = response.expectedContentLength
        let isTooLarge = expectedBytes > Int64(maximumBytes)
        state.withLock { state in
            state.isTooLarge = isTooLarge
            if isTooLarge == false, expectedBytes > 0 {
                state.body.reserveCapacity(Int(expectedBytes))
            }
        }
        completionHandler(isTooLarge ? .cancel : .allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let isTooLarge = state.withLock { state in
            guard state.isTooLarge == false else { return true }
            guard state.body.count + data.count <= maximumBytes else {
                state.isTooLarge = true
                state.body = Data()
                return true
            }
            state.body.append(data)
            return false
        }
        if isTooLarge {
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let (continuation, result) = state.withLock { state in
            let result: Result<(Data, URLResponse), any Error> = if state.isTooLarge {
                .failure(APIError.responseTooLarge)
            } else if let error {
                .failure(error)
            } else if let response = task.response {
                .success((state.body, response))
            } else {
                .failure(APIError.invalidResponse)
            }
            state.result = result
            state.body = Data()
            defer { state.continuation = nil }
            return (state.continuation, result)
        }
        continuation?.resume(with: result)
    }
}
