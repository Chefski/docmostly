import SwiftData
import SwiftUI

#if DEBUG
struct MainShellDebugPreviewView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var appState = AppState(settingsStore: LocalSettingsStore(userDefaults: .standard))
    @State private var isPrepared = false

    let modelContainer: ModelContainer?

    init(modelContainer: ModelContainer? = nil) {
        self.modelContainer = modelContainer
    }

    var body: some View {
        MainShellView()
            .environment(appState)
            .task(prepare)
    }

    private func prepare() {
        guard isPrepared == false else { return }
        isPrepared = true

        appState.configure(modelContext: modelContext, modelContainer: modelContainer)
        appState.serverURLString = "https://docs.example.com"
        appState.currentUser = MainShellDebugPreviewFixtures.currentUser
        appState.isOffline = true
        appState.statusMessage = nil

        let cache = CacheRepository(context: modelContext)
        let scope = CacheScope(
            serverBaseURL: "https://docs.example.com",
            userID: MainShellDebugPreviewFixtures.currentUser.user.id
        )
        appState.configurePreviewCacheScope(scope)

        try? cache.clearAll()
        try? cache.saveSpaces(MainShellDebugPreviewFixtures.spaces, scope: scope)
        try? cache.savePageTree(
            spaceId: MainShellDebugPreviewFixtures.productSpaceID,
            parentPageId: nil,
            pages: MainShellDebugPreviewFixtures.productPages,
            scope: scope
        )
        try? cache.savePageTree(
            spaceId: MainShellDebugPreviewFixtures.productSpaceID,
            parentPageId: MainShellDebugPreviewFixtures.roadmapPageID,
            pages: MainShellDebugPreviewFixtures.roadmapSubpages,
            scope: scope
        )
        try? cache.savePageTree(
            spaceId: MainShellDebugPreviewFixtures.engineeringSpaceID,
            parentPageId: nil,
            pages: MainShellDebugPreviewFixtures.engineeringPages,
            scope: scope
        )

        for page in MainShellDebugPreviewFixtures.cachedPages {
            try? cache.savePage(page, htmlContent: "<p>\(page.title)</p>", scope: scope)
            try? cache.saveEditablePage(MainShellDebugPreviewFixtures.editablePage(from: page), scope: scope)
        }

        appState.spaces = MainShellDebugPreviewFixtures.spaces
        appState.resetNavigationSelection()
        if CommandLine.arguments.contains("-MainShellPreviewSettings") {
            appState.selectSidebarUtilityDestination(.settings)
        } else {
            appState.selectSpace(id: MainShellDebugPreviewFixtures.productSpaceID)
        }
    }
}

private enum MainShellDebugPreviewFixtures {
    static let productSpaceID = "space-product"
    static let engineeringSpaceID = "space-engineering"
    static let roadmapPageID = "page-roadmap"

    static let currentUser = CurrentUserResponse(
        user: DocmostUser(
            id: "user-1",
            name: "Preview Editor",
            email: "editor@example.com",
            avatarUrl: nil,
            role: "owner",
            workspaceId: "workspace-1",
            locale: nil,
            timezone: nil,
            settings: nil,
            emailVerifiedAt: nil,
            invitedById: nil,
            lastLoginAt: nil,
            lastActiveAt: nil,
            createdAt: nil,
            updatedAt: nil,
            deactivatedAt: nil,
            deletedAt: nil,
            hasGeneratedPassword: nil
        ),
        workspace: DocmostWorkspace(
            id: "workspace-1",
            name: "Syncline Preview",
            logo: nil,
            hostname: nil,
            description: nil,
            defaultSpaceId: productSpaceID,
            customDomain: nil,
            enableInvite: true,
            status: nil,
            enforceSso: nil,
            enforceMfa: nil,
            emailDomains: nil,
            settings: nil,
            memberCount: 4,
            plan: nil,
            aiSearch: nil,
            generativeAi: nil,
            disablePublicSharing: nil,
            mcpEnabled: nil,
            trashRetentionDays: nil,
            restrictApiToAdmins: nil,
            allowMemberTemplates: nil,
            isScimEnabled: nil
        )
    )

    static let spaces = [
        space(id: productSpaceID, name: "Product", slug: "product"),
        space(id: engineeringSpaceID, name: "Engineering", slug: "engineering"),
        space(id: "space-operations", name: "Operations", slug: "operations")
    ]

    static let productPages = [
        page(
            id: roadmapPageID,
            slugId: "roadmap",
            title: "Roadmap",
            spaceId: productSpaceID,
            position: "a0",
            hasChildren: true
        ),
        page(
            id: "page-release-notes",
            slugId: "release-notes",
            title: "Release notes",
            spaceId: productSpaceID,
            position: "a1"
        ),
        page(
            id: "page-customer-research",
            slugId: "customer-research",
            title: "Customer research",
            spaceId: productSpaceID,
            position: "a2"
        )
    ]

    static let roadmapSubpages = [
        page(
            id: "page-milestones",
            slugId: "milestones",
            title: "Milestones",
            spaceId: productSpaceID,
            position: "a0",
            parentPageId: roadmapPageID
        )
    ]

    static let engineeringPages = [
        page(
            id: "page-architecture",
            slugId: "architecture",
            title: "Architecture",
            spaceId: engineeringSpaceID,
            position: "a0"
        ),
        page(
            id: "page-api-contracts",
            slugId: "api-contracts",
            title: "API contracts",
            spaceId: engineeringSpaceID,
            position: "a1"
        )
    ]

    static var cachedPages: [DocmostPage] {
        productPages + roadmapSubpages + engineeringPages
    }

    private static func space(id: String, name: String, slug: String) -> DocmostSpace {
        DocmostSpace(
            id: id,
            name: name,
            description: nil,
            logo: nil,
            slug: slug,
            hostname: nil,
            creatorId: "user-1",
            createdAt: nil,
            updatedAt: nil,
            memberCount: 4,
            membership: nil,
            settings: nil
        )
    }

    private static func page(
        id: String,
        slugId: String,
        title: String,
        spaceId: String,
        position: String,
        parentPageId: String? = nil,
        hasChildren: Bool = false
    ) -> DocmostPage {
        DocmostPage(
            id: id,
            slugId: slugId,
            title: title,
            content: nil,
            icon: nil,
            coverPhoto: nil,
            parentPageId: parentPageId,
            creatorId: "user-1",
            spaceId: spaceId,
            workspaceId: "workspace-1",
            isLocked: false,
            lastUpdatedById: "user-1",
            createdAt: nil,
            updatedAt: Date.now,
            deletedAt: nil,
            position: position,
            hasChildren: hasChildren,
            permissions: DocmostPagePermissions(canEdit: true, hasRestriction: false),
            creator: nil,
            lastUpdatedBy: nil,
            contributors: nil,
            space: DocmostPageSpace(id: spaceId, name: nil, slug: spaceId, logo: nil)
        )
    }

    static func editablePage(from page: DocmostPage) -> DocmostEditablePage {
        DocmostEditablePage(
            id: page.id,
            slugId: page.slugId,
            title: page.title,
            content: document(title: page.title, listsSubpages: page.hasChildren == true),
            icon: page.icon,
            spaceId: page.spaceId,
            updatedAt: page.updatedAt,
            permissions: page.permissions,
            lastUpdatedBy: nil
        )
    }

    private static func document(title: String, listsSubpages: Bool) -> ProseMirrorDocument {
        let text = ProseMirrorNode(
            type: "paragraph",
            content: [ProseMirrorNode(type: "text", text: "\(title) native preview content")]
        )
        return ProseMirrorDocument(content: listsSubpages ? [text, ProseMirrorNode(type: "subpages")] : [text])
    }
}
#endif
