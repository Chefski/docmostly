import Foundation
import Testing
@testable import docmostly

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct NativeEditorCollaborationConnectionTests {
    private let documentName = "page.page-1"

    @Test func aConnectionThatWasReplacedDoesNotCloseTheNewOne() async throws {
        let server = try LoopbackCollaborationServer()
        let url = try await server.start()
        let client = NativeEditorCollaborationPresenceClient()
        var first = await client.events(url: url, token: "token", documentName: documentName, user: nil)
            .makeAsyncIterator()
        #expect(try await first.next() == .authenticated(.readWrite))

        var second = await client.events(url: url, token: "token", documentName: documentName, user: nil)
            .makeAsyncIterator()
        #expect(try await second.next() == .authenticated(.readWrite))
        // The first stream ends here, and its teardown must leave the second connection alone.
        while let event = try? await first.next() {
            _ = event
        }
        await server.sendSyncStatus(to: 1, documentName: documentName)

        #expect(try await second.next() == .syncStatus(true))
        await client.disconnect()
        await server.stop()
    }

    @Test func reconciliationSendsStoredEditsWithoutAnnouncingTheUser() async throws {
        let server = try LoopbackCollaborationServer()
        let url = try await server.start()
        let peer = DocumentLocalPersistencePeer(
            modelContainer: DocmostlyModelContainer.make(isStoredInMemoryOnly: true)
        )
        let key = DocumentStoreKey(
            serverBaseURL: "https://docs.example.com", userID: "user-1", workspaceID: "workspace-1", pageID: "page-1"
        )
        let update = Data("offline".utf8)
        _ = try await peer.append(update, origin: .local, key: key)
        let session = try await DocumentSessionRegistry(
            localPeer: peer,
            engineFactory: SessionTestDocumentEngineFactory()
        ).session(for: key, title: "Page", document: NativeEditorDocument())
        let user = try JSONDecoder().decode(DocmostUser.self, from: Data(#"{"id":"user-1","name":"User"}"#.utf8))

        try await NativeEditorOfflineCRDTSynchronizer().synchronize(
            pageID: "page-1", session: session, url: url, token: "token", user: user
        )
        await server.stop()

        var messages: [NativeEditorHocuspocusMessage] = []
        for await received in server.received {
            messages.append(received.message)
        }
        #expect(messages.contains(.sync(.update(update))))
        #expect(messages.contains { if case .awareness = $0 { true } else { false } } == false)
        #expect(try await session.pendingLocalUpdatePayloads().isEmpty)
    }
}
