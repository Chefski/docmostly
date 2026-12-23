import Foundation
import Network
import Synchronization

/// A real HTTP server on the loopback interface that answers every connection from a script.
nonisolated final class LoopbackHTTPServer: Sendable {
    nonisolated enum Step: Sendable {
        case send(Data)
        /// Leaves the connection open without sending anything more.
        case stall
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "LoopbackHTTPServer")
    private let state = Mutex(State())

    private struct State {
        var requestedPaths: [String] = []
        var connections: [NWConnection] = []
        var stallWaiters: [CheckedContinuation<Void, Never>] = []
        var hasStalled = false
    }

    /// `script` receives the request path and returns what to do with the connection.
    init(script: @escaping @Sendable (_ path: String) -> [Step]) async throws {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            self?.serve(connection, script: script)
        }
        let isReady = AsyncStream<Bool> { [listener] continuation in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: continuation.yield(true)
                case .failed, .cancelled: continuation.yield(false)
                default: break
                }
            }
        }
        listener.start(queue: queue)
        for await ready in isReady {
            guard ready else { throw URLError(.cannotConnectToHost) }
            break
        }
    }

    deinit {
        listener.cancel()
        state.withLock { $0.connections.forEach { $0.cancel() } }
    }

    var requestedPaths: [String] {
        state.withLock { $0.requestedPaths }
    }

    func url(_ path: String, host: String = "127.0.0.1") throws -> URL {
        guard let port = listener.port?.rawValue, let url = URL(string: "http://\(host):\(port)\(path)") else {
            throw URLError(.badURL)
        }
        return url
    }

    func waitUntilStalled() async {
        await withCheckedContinuation { continuation in
            let hasStalled = state.withLock { state in
                if state.hasStalled == false {
                    state.stallWaiters.append(continuation)
                }
                return state.hasStalled
            }
            if hasStalled {
                continuation.resume()
            }
        }
    }

    static func head(_ status: String = "200 OK", headers: [String] = []) -> Step {
        // Without a content type, URLSession holds the response back until it has enough of the body to guess one.
        let lines = ["HTTP/1.1 \(status)", "Connection: close", "Content-Type: application/json"] + headers
        return .send(Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8))
    }

    private func serve(_ connection: NWConnection, script: @escaping @Sendable (String) -> [Step]) {
        state.withLock { $0.connections.append(connection) }
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, _ in
            guard
                let self,
                let requestLine = data.flatMap({ String(data: $0, encoding: .utf8) })?.split(separator: "\r\n").first,
                let path = requestLine.split(separator: " ").dropFirst().first.map(String.init)
            else {
                return
            }
            state.withLock { $0.requestedPaths.append(path) }
            run(script(path)[...], on: connection)
        }
    }

    private func run(_ steps: ArraySlice<Step>, on connection: NWConnection) {
        switch steps.first {
        case .send(let data):
            connection.send(content: data, completion: .contentProcessed { [weak self] error in
                guard error == nil else { return }
                self?.run(steps.dropFirst(), on: connection)
            })
        case .stall:
            let waiters = state.withLock { state in
                state.hasStalled = true
                defer { state.stallWaiters = [] }
                return state.stallWaiters
            }
            waiters.forEach { $0.resume() }
        case nil:
            connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .idempotent)
        }
    }
}
