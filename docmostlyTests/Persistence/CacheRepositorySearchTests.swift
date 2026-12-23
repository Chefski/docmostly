import Foundation
import SwiftData
import Testing
@testable import docmostly

@MainActor
struct CacheRepositorySearchTests {
    private let scope = CacheScope(serverBaseURL: "https://docs.example.com", userID: "user-1")

    @Test func cachedSearchAppliesSpaceAuthorAndPaginationAfterFiltering() throws {
        let repository = makeRepository()

        try repository.savePage(
            page(id: "first-match", title: "Roadmap", spaceId: "space-1", creatorId: "user-1"),
            htmlContent: "<p>planning</p>",
            scope: scope
        )
        try repository.savePage(
            page(id: "second-match", title: "Roadmap", spaceId: "space-1", creatorId: "user-1"),
            htmlContent: "<p>planning</p>",
            scope: scope
        )
        for index in 0..<110 {
            try repository.savePage(
                page(id: "other-\(index)", title: "Roadmap", spaceId: "space-2", creatorId: "user-2"),
                htmlContent: "<p>planning</p>",
                scope: scope
            )
        }

        let results = try repository.searchCachedPages(
            CachedSearchRequest(
                query: "roadmap",
                spaceId: "space-1",
                creatorId: "user-1",
                limit: 2,
                offset: 0
            ),
            scope: scope
        )

        #expect(Set(results.map(\.id)) == ["first-match", "second-match"])
        #expect(results.map(\.creatorId) == ["user-1", "user-1"])
    }

    @Test func cachedSearchClampsNegativePagination() throws {
        let repository = makeRepository()
        try repository.savePage(
            page(id: "page-1", title: "Roadmap", spaceId: "space-1", creatorId: "user-1"),
            htmlContent: "<p>planning</p>",
            scope: scope
        )

        let negativeLimitResults = try repository.searchCachedPages(
            CachedSearchRequest(query: "roadmap", spaceId: nil, creatorId: nil, limit: -1, offset: -1),
            scope: scope
        )
        let negativeOffsetResults = try repository.searchCachedPages(
            CachedSearchRequest(query: "roadmap", spaceId: nil, creatorId: nil, limit: 1, offset: -1),
            scope: scope
        )

        #expect(negativeLimitResults.isEmpty)
        #expect(negativeOffsetResults.map(\.id) == ["page-1"])
    }

    @Test func cachedSearchFindsTheBodyOfPagesOpenedInTheEditor() throws {
        let repository = makeRepository()
        let body = ProseMirrorDocument(content: [
            ProseMirrorNode(type: "bulletList", content: [
                ProseMirrorNode(type: "listItem", content: [
                    ProseMirrorNode(type: "paragraph", content: [
                        ProseMirrorNode(type: "text", text: "Tange"),
                        ProseMirrorNode(type: "text", marks: [ProseMirrorMark(type: "bold")], text: "rine"),
                        ProseMirrorNode(type: "mention", attrs: ["label": .string("Crème Brûlée")])
                    ])
                ])
            ])
        ])
        try repository.saveEditablePage(
            DocmostEditablePage(
                id: "page-1", slugId: "page-1", title: "Roadmap", content: body, icon: nil, spaceId: "space-1",
                updatedAt: nil, permissions: nil,
                creator: DocmostPagePerson(id: "user-1", name: "User", avatarUrl: nil), lastUpdatedBy: nil
            ),
            scope: scope
        )
        func results(_ query: String, creator: String? = nil) throws -> [String] {
            try repository.searchCachedPages(
                CachedSearchRequest(query: query, spaceId: nil, creatorId: creator, limit: 10, offset: 0),
                scope: scope
            ).map(\.id)
        }

        #expect(try results("tangerine") == ["page-1"])
        #expect(try results("creme brulee") == ["page-1"])
        #expect(try results("tangerine", creator: "user-1") == ["page-1"])
        #expect(try results("tangerine", creator: "user-2").isEmpty)
        #expect(try results("bulletList").isEmpty)

        _ = try repository.saveLocalEditableDraft(
            pageId: "page-1", title: "Roadmap", document: ProseMirrorDocument(content: [
                ProseMirrorNode(type: "paragraph", content: [ProseMirrorNode(type: "text", text: "Offline words")])
            ]), scope: scope
        )
        #expect(try results("offline words") == ["page-1"])
        #expect(try results("tangerine").isEmpty)
        // A save without the author keeps the one that is known.
        #expect(try results("offline", creator: "user-1") == ["page-1"])
    }

    @Test func cachedSearchPagesThroughTheMatches() throws {
        let repository = makeRepository()
        for index in 0..<5 {
            try repository.savePage(
                page(id: "page-\(index)", title: "Roadmap", spaceId: "space-1", creatorId: "user-1"),
                htmlContent: "",
                scope: scope
            )
        }

        let pages = try [0, 2, 4].map { offset in
            try repository.searchCachedPages(
                CachedSearchRequest(query: "roadmap", spaceId: nil, creatorId: nil, limit: 2, offset: offset),
                scope: scope
            ).map(\.id)
        }

        #expect(pages.map(\.count) == [2, 2, 1])
        #expect(Set(pages.joined()).count == 5)
    }

    private func makeRepository() -> CacheRepository {
        let container = DocmostlyModelContainer.make(isStoredInMemoryOnly: true)
        return CacheRepository(context: ModelContext(container))
    }

    private func page(
        id: String,
        title: String,
        spaceId: String,
        creatorId: String
    ) -> DocmostPage {
        DocmostPage(
            id: id,
            slugId: "\(id)-slug",
            title: title,
            content: nil,
            icon: nil,
            coverPhoto: nil,
            parentPageId: nil,
            creatorId: creatorId,
            spaceId: spaceId,
            workspaceId: nil,
            isLocked: nil,
            lastUpdatedById: nil,
            createdAt: nil,
            updatedAt: nil,
            deletedAt: nil,
            position: nil,
            hasChildren: nil,
            permissions: nil,
            creator: nil,
            lastUpdatedBy: nil,
            contributors: nil,
            space: DocmostPageSpace(id: spaceId, name: "Product", slug: "product", logo: nil)
        )
    }
}
