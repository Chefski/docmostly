import Foundation
import Network
@testable import docmostly

/// Accepts collaboration connections on this machine. It grants write access, confirms each update
/// and reports what it receives.
actor LoopbackCollaborationServer {
    struct Received: Sendable {
        let connection: Int
        let message: NativeEditorHocuspocusMessage
    }

    nonisolated let received: AsyncStream<Received>
    private nonisolated let continuation: AsyncStream<Received>.Continuation
    private let listener: NWListener
    private let queue = DispatchQueue(label: "LoopbackCollaborationServer")
    private var connections: [NWConnection] = []

    init() throws {
        (received, continuation) = AsyncStream.makeStream(of: Received.self)
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> URL {
        listener.newConnectionHandler = { [weak self] connection in
            Task { await self?.accept(connection) }
        }
        let states = AsyncStream.makeStream(of: NWListener.State.self)
        listener.stateUpdateHandler = { states.continuation.yield($0) }
        listener.start(queue: queue)
        for await state in states.stream {
            if case .ready = state, let port = listener.port, let url = URL(string: "ws://127.0.0.1:\(port)/collab") {
                return url
            }
            if case .failed(let error) = state {
                throw error
            }
        }
        throw CancellationError()
    }

    func stop() {
        listener.cancel()
        for connection in connections {
            connection.cancel()
        }
        continuation.finish()
    }

    func sendSyncStatus(to connection: Int, documentName: String) {
        send(Self.frame(documentName, .syncStatus) { $0.writeVarUint(1) }, to: connection)
    }

    private func accept(_ connection: NWConnection) {
        connections.append(connection)
        connection.start(queue: queue)
        receive(from: connections.count - 1)
    }

    private func receive(from index: Int) {
        connections[index].receiveMessage { [weak self] data, _, _, error in
            guard let data, data.isEmpty == false, error == nil else { return }
            Task { await self?.handle(data, from: index) }
        }
    }

    private func handle(_ data: Data, from index: Int) {
        receive(from: index)
        guard let frame = try? NativeEditorHocuspocusFrame.parse(data) else { return }
        if case .authTokenRequested = frame.message {
            send(Self.frame(frame.documentName, .auth) { encoder in
                encoder.writeVarUint(NativeEditorHocuspocusAuthMessageType.authenticated.rawValue)
                encoder.writeVarString(NativeEditorCollaborationScope.readWrite.rawValue)
            }, to: index)
        }
        if case .sync = frame.message {
            sendSyncStatus(to: index, documentName: frame.documentName)
        }
        continuation.yield(Received(connection: index, message: frame.message))
    }

    private func send(_ data: Data, to index: Int) {
        let context = NWConnection.ContentContext(
            identifier: "frame",
            metadata: [NWProtocolWebSocket.Metadata(opcode: .binary)]
        )
        connections[index].send(content: data, contentContext: context, completion: .idempotent)
    }

    private static func frame(
        _ documentName: String,
        _ type: NativeEditorHocuspocusMessageType,
        body: (inout NativeEditorLib0Encoder) -> Void
    ) -> Data {
        var encoder = NativeEditorLib0Encoder()
        encoder.writeVarString(documentName)
        encoder.writeVarUint(type.rawValue)
        body(&encoder)
        return encoder.data
    }
}
