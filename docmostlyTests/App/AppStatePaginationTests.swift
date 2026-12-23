import Foundation
import Testing
@testable import docmostly

@MainActor
struct AppStatePaginationTests {
    /// Every list that has to be complete, with the JSON of one item.
    nonisolated enum CompleteList: CaseIterable, Sendable {
        case spaces, sidebarPages, comments, trash, spaceMembers, workspaceMembers, invitations, groups
        case groupMembers, pagePermissions

        func item(_ id: String) -> String {
            switch self {
            case .spaces:
                ScriptedHTTPResponse.space(id)
            case .sidebarPages, .trash:
                ScriptedHTTPResponse.page(id)
            case .comments:
                #"{"id":"\#(id)","creatorId":"user-1","pageId":"page-1"}"#
            case .spaceMembers:
                #"{"id":"\#(id)","name":"\#(id)","role":"reader","type":"user"}"#
            case .workspaceMembers, .groupMembers, .groups:
                #"{"id":"\#(id)","name":"\#(id)"}"#
            case .invitations:
                #"{"id":"\#(id)","role":"member","email":"\#(id)@example.com"}"#
            case .pagePermissions:
                #"{"id":"\#(id)","type":"user","name":"\#(id)","role":"reader"}"#
            }
        }

        @MainActor
        func load(from appState: AppState) async throws -> [String] {
            switch self {
            case .spaces:
                await appState.loadSpaces()
                return appState.spaces.map(\.id)
            case .sidebarPages: return try await appState.loadSidebarPages(spaceId: "space-1").map(\.id)
            case .comments: return try await appState.loadComments(pageId: "page-1").map(\.id)
            case .trash: return try await appState.loadDeletedPages(spaceId: "space-1").map(\.id)
            case .spaceMembers: return try await appState.loadSpaceMembers(spaceId: "space-1").map(\.id)
            case .workspaceMembers: return try await appState.loadWorkspaceMembers().map(\.id)
            case .invitations: return try await appState.loadWorkspaceInvitations().map(\.id)
            case .groups: return try await appState.loadGroups().map(\.id)
            case .groupMembers: return try await appState.loadGroupMembers(groupId: "group-1").map(\.id)
            case .pagePermissions: return try await appState.loadPagePermissionMembers(pageId: "page-1").map(\.id)
            }
        }
    }

    @Test(arguments: CompleteList.allCases)
    func listsLoadEveryPage(list: CompleteList) async throws {
        let harness = SessionTestHarness { request in
            switch request.parameters["cursor"] {
            case nil: .list([list.item("1")], nextCursor: "second")
            case "second": .list([list.item("2")], nextCursor: "third")
            default: .list([list.item("3")])
            }
        }
        try await harness.signIn()

        #expect(try await list.load(from: harness.appState) == ["1", "2", "3"])
    }

    @Test func repeatedCursorsEndTheList() async throws {
        let harness = SessionTestHarness { request in
            // The second page points back to a cursor that was already followed.
            switch request.parameters["cursor"] {
            case nil: .list([ScriptedHTTPResponse.page("1")], nextCursor: "a")
            case "a": .list([ScriptedHTTPResponse.page("2")], nextCursor: "b")
            default: .list([ScriptedHTTPResponse.page("3")], nextCursor: "a")
            }
        }
        try await harness.signIn()

        let pages = try await harness.appState.loadSidebarPages(spaceId: "space-1")

        #expect(pages.map(\.id) == ["1", "2", "3"])
        #expect(await harness.loader.requests.count == 3)
    }

    @Test func endlessCursorsAreBoundedAndNotPresentedAsAList() async throws {
        let harness = SessionTestHarness { _ in
            .list([ScriptedHTTPResponse.page(UUID().uuidString)], nextCursor: UUID().uuidString)
        }
        try await harness.signIn()

        await #expect(throws: APIError.responseTooLarge) {
            try await harness.appState.loadDeletedPages(spaceId: "space-1")
        }
        #expect(await harness.loader.requests.count == SessionAPIClient.maximumPages)
    }

    @Test func failedLaterPageLeavesTheCachedTreeComplete() async throws {
        let harness = SessionTestHarness { request in
            guard request.parameters["cursor"] == nil else { throw URLError(.networkConnectionLost) }
            return .list([ScriptedHTTPResponse.page("1")], nextCursor: "second")
        }
        try await harness.signIn()
        try harness.storedCache.savePageTree(
            spaceId: "space-1",
            parentPageId: nil,
            pages: harness.pages(["1", "2", "3"]),
            scope: harness.scope()
        )

        let pages = try await harness.appState.loadSidebarPages(spaceId: "space-1")
        await harness.appState.flushScheduledCacheWrites()

        #expect(Set(pages.map(\.id)) == ["1", "2", "3"])
        #expect(try harness.storedCache.loadEntirePageTree(spaceId: "space-1", scope: harness.scope()).count == 3)
    }

    @Test func failedLaterPageWithoutACacheIsAnError() async throws {
        let harness = SessionTestHarness { request in
            guard request.parameters["cursor"] == nil else { return .status(500) }
            return .list([ScriptedHTTPResponse.page("1")], nextCursor: "second")
        }
        try await harness.signIn()

        await #expect(throws: APIError.httpStatus(500, nil)) {
            try await harness.appState.loadSidebarPages(spaceId: "space-1")
        }
    }

    @Test func everyLoadedPageOfTheTreeIsCached() async throws {
        let harness = SessionTestHarness { request in
            request.parameters["cursor"] == nil
                ? .list([ScriptedHTTPResponse.page("1")], nextCursor: "second")
                : .list([ScriptedHTTPResponse.page("2")])
        }
        try await harness.signIn()

        _ = try await harness.appState.loadSidebarPages(spaceId: "space-1")
        await harness.appState.flushScheduledCacheWrites()

        let cached = try harness.storedCache.loadEntirePageTree(spaceId: "space-1", scope: harness.scope())
        #expect(Set(cached.map(\.id)) == ["1", "2"])
    }
}
