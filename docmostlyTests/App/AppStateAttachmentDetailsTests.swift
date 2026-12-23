import Foundation
import Testing
@testable import docmostly

@MainActor
struct AppStateAttachmentDetailsTests {
    @Test func attachmentsOfAJustOpenedPageAreAvailableBeforeTheCacheIsWritten() async throws {
        let harness = SessionTestHarness { _ in
            .json("""
            {"id":"page-1","slugId":"slug-1","title":"Page","spaceId":"space-1",
             "content":{"type":"doc","content":[
               {"type":"attachment","attrs":{"attachmentId":"file-1","url":"/api/files/file-1/Plan.pdf",
                                             "name":"Plan.pdf"}}
             ]}}
            """)
        }
        try await harness.signIn()

        let page = try await harness.appState.loadEditablePage(idOrSlugId: "slug-1")
        let links = await harness.appState.attachmentLinks(pageId: page.id)

        #expect(links.map(\.id) == ["file-1"])
    }

    @Test func onlyMissingDetailsAreFetchedAndTheOrderIsKept() async throws {
        let harness = SessionTestHarness { request in
            let id = request.parameters["attachmentId"] ?? ""
            guard id != "unavailable" else { return .status(404) }
            return .json(#"{"id":"\#(id)","fileName":"\#(id)","createdAt":"2026-01-01T00:00:00.000Z"}"#)
        }
        try await harness.signIn()
        let known = link("known", createdAt: .now)

        let links = await harness.appState.loadAttachmentDetails(
            pageId: "page-1",
            fallbackLinks: [link("b"), known, link("unavailable"), link("a")]
        )

        #expect(links.map(\.id) == ["b", "known", "unavailable", "a"])
        #expect(links.map { $0.createdAt != nil } == [true, true, false, true])
        #expect(links[1] == known)
        #expect(await harness.loader.requests.compactMap { $0.parameters["attachmentId"] }.contains("known") == false)
    }

    @Test func detailsAreFetchedSixAtATime() async throws {
        let gate = RequestGate()
        let harness = SessionTestHarness { request in
            await gate.pass()
            let id = request.parameters["attachmentId"] ?? ""
            return .json(#"{"id":"\#(id)","fileName":"\#(id)","createdAt":"2026-01-01T00:00:00.000Z"}"#)
        }
        try await harness.signIn()
        let ids = (0..<20).map { "file-\($0)" }

        let load = Task {
            await harness.appState.loadAttachmentDetails(pageId: "page-1", fallbackLinks: ids.map { link($0) })
        }
        await gate.waitForArrivals(6)
        for _ in 0..<100 {
            await Task.yield()
        }
        #expect(await gate.arrivals == 6)

        await gate.open()
        #expect(await load.value.map(\.id) == ids)
    }

    private func link(_ id: String, createdAt: Date? = nil) -> DocmostAttachmentLink {
        DocmostAttachmentLink(id: id, fileName: id, path: "/api/files/\(id)/\(id)", createdAt: createdAt)
    }
}
