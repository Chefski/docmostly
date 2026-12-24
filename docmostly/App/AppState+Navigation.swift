import Foundation

extension AppState {
    func selectSidebarDestination(_ destination: SidebarDestination?) {
        selectedSidebarDestination = destination

        if case .space(let spaceID) = destination {
            selectSpace(id: spaceID)
        }
    }

    func selectSidebarUtilityDestination(_ destination: SidebarDestination) {
        if case .space(let spaceID) = destination {
            selectSpace(id: spaceID)
            return
        }

        selectedSidebarDestination = destination
        selectedPageID = nil
        selectedCommentID = nil
    }

    func selectSpace(id spaceID: String, clearsPage: Bool = true) {
        selectedSpaceID = spaceID
        selectedSidebarDestination = .space(spaceID)
        rememberSelectedSpace(id: spaceID)

        if clearsPage {
            selectedPageID = nil
            selectedCommentID = nil
        }
    }

    func selectPage(
        id pageID: String,
        spaceID: String? = nil,
        revealSpaceInSidebar: Bool = false,
        commentID: String? = nil
    ) {
        if let spaceID {
            selectedSpaceID = spaceID
            rememberSelectedSpace(id: spaceID)

            // Without a destination there would be no list to go back to.
            if revealSpaceInSidebar || selectedSidebarDestination == nil {
                selectedSidebarDestination = .space(spaceID)
            }
        }

        selectedPageID = pageID
        selectedCommentID = commentID
    }

    func openPage(_ target: PageOpenTarget) {
        selectPage(
            id: target.slugId,
            spaceID: target.spaceId,
            revealSpaceInSidebar: target.revealSpaceInSidebar,
            commentID: target.commentId
        )
    }

    /// Opens a page from a link inside the page being read, so that going back returns to that page.
    func openSubpage(_ target: PageOpenTarget) {
        #if os(macOS)
        openPage(target)
        #else
        subpagePath.append(target)
        #endif
    }

    /// Follows the navigation stack when the reader goes back through subpages.
    func showSubpages(_ path: [PageOpenTarget]) {
        if path.count < subpagePath.count {
            isClosingSubpage = true
            Task {
                isClosingSubpage = false
            }
        }
        subpagePath = path
    }

    /// Closes the selected page after the reader went back to the list, but not when they only closed a subpage.
    func returnToList() {
        guard subpagePath.isEmpty, isClosingSubpage == false else { return }
        clearSelectedPage()
    }

    /// The page on screen, which is the last subpage opened or else the selected page.
    var visiblePageID: String? {
        subpagePath.last?.slugId ?? selectedPageID
    }

    /// Goes back to the list of spaces in a window that shows one column at a time.
    func returnToSpaces() {
        clearSelectedPage()
        selectSidebarDestination(nil)
        isBrowsingSpaces = true
    }

    /// Closes a page that was deleted, along with the subpages opened from it.
    func closePage(_ pageID: String) {
        if let index = subpagePath.firstIndex(where: { $0.slugId == pageID || $0.id == pageID }) {
            subpagePath.removeSubrange(index...)
        }
        clearSelectedPage(ifMatching: pageID)
    }

    func clearSelectedPage() {
        selectedPageID = nil
        selectedCommentID = nil
    }

    func clearSelectedPage(ifMatching pageID: String) {
        guard selectedPageID == pageID else { return }
        clearSelectedPage()
    }

    func resetNavigationSelection() {
        isBrowsingSpaces = false
        selectedSidebarDestination = nil
        selectedSpaceID = nil
        selectedPageID = nil
        selectedCommentID = nil
    }

    func selectDefaultSpaceIfNeeded() {
        if let selectedSpaceID, spaces.contains(where: { $0.id == selectedSpaceID }) {
            if selectedSidebarDestination == nil, isBrowsingSpaces == false {
                selectedSidebarDestination = .space(selectedSpaceID)
            }
            return
        }

        let rememberedSpaceID = cacheScope
            .flatMap(settingsStore.loadLastSelectedSpaceID(for:))
            .flatMap { rememberedSpaceID in
                spaces.contains(where: { $0.id == rememberedSpaceID }) ? rememberedSpaceID : nil
            }

        let shouldRevealDefaultSpace = switch selectedSidebarDestination {
        case nil, .space:
            true
        case .favorites, .notifications, .search, .settings:
            false
        }

        selectedSpaceID = nil
        selectedPageID = nil
        selectedCommentID = nil

        guard let defaultSpaceID = rememberedSpaceID ?? spaces.first?.id else {
            if shouldRevealDefaultSpace {
                selectedSidebarDestination = nil
            }
            return
        }

        selectedSpaceID = defaultSpaceID
        rememberSelectedSpace(id: defaultSpaceID)

        if shouldRevealDefaultSpace {
            selectedSidebarDestination = .space(defaultSpaceID)
        }
    }

    private func rememberSelectedSpace(id spaceID: String) {
        guard let cacheScope else { return }
        settingsStore.saveLastSelectedSpaceID(spaceID, for: cacheScope)
    }
}
