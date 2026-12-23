import SwiftUI

extension PageReaderView {
    @ToolbarContentBuilder
    var pageReaderToolbar: some ToolbarContent {
        if let editorViewModel, editorViewModel.errorMessage == nil {
            #if os(iOS)
            if placesToolbarOnSide {
                // The picker needs a bar across the top, which would take height from the page.
                ToolbarItem(placement: .primaryAction) {
                    pageModeButton(editorViewModel: editorViewModel)
                }
                .staysVisibleLongest()
            } else {
                ToolbarItem(placement: .principal) {
                    pageModePicker(editorViewModel: editorViewModel)
                }
            }
            #else
            ToolbarItem(placement: .primaryAction) {
                pageModePicker(editorViewModel: editorViewModel)
            }
            #endif

            ScreenActionsToolbarContent("Page Actions", isOnSide: placesToolbarOnSide) {
                pageActions(editorViewModel: editorViewModel)
            }
        }
    }

    private func pageModePicker(editorViewModel: NativeRichEditorViewModel) -> some View {
        Picker("Page Mode", selection: $readerMode) {
            ForEach(PageReaderMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .controlSize(.small)
        .disabled(editorViewModel.canEdit == false)
        .accessibilityIdentifier("PageModePicker")
    }

    private func pageModeButton(editorViewModel: NativeRichEditorViewModel) -> some View {
        Button(readerMode.other.title, systemImage: readerMode.other.systemImage) {
            readerMode = readerMode.other
        }
        .disabled(editorViewModel.canEdit == false)
        .accessibilityIdentifier("PageModeButton")
    }

    private func pageActions(editorViewModel: NativeRichEditorViewModel) -> some View {
        PageReaderPageActions(
            pageShareURL: pageShareURL,
            activePanel: activePanel,
            usesFullWidth: $usesFullWidth,
            isFavoritePage: viewModel.isFavoritePage,
            isTogglingFavorite: viewModel.isTogglingFavorite,
            isWatchingPage: viewModel.isWatchingPage,
            isTogglingWatch: viewModel.isTogglingWatch,
            canEdit: editorViewModel.canEdit,
            canMoveToSpace: editorViewModel.currentSpaceID != nil,
            canImport: editorViewModel.canEdit && editorViewModel.currentSpaceID != nil,
            showDetails: showDetails,
            showComments: showComments,
            showTableOfContents: showTableOfContents,
            showAttachments: showAttachments,
            showSharing: showSharing,
            showPageHistory: showPageHistory,
            showPageExport: showPageExport,
            showPageImport: showPageImport,
            copyPageLink: copyPageLink,
            copyPageMarkdown: copyPageMarkdown,
            toggleFavorite: toggleFavorite,
            toggleWatch: toggleWatch,
            showLabelEditor: showLabelEditor,
            showMoveToSpace: showMoveToSpace,
            duplicateCurrentPage: duplicateCurrentPage,
            confirmTrash: { isConfirmingPageTrash = true },
            openCurrentPageInNewWindow: openCurrentPageInNewWindowAction
        )
    }

    private var openCurrentPageInNewWindowAction: (() -> Void)? {
        #if os(macOS)
        openCurrentPageInNewWindow
        #else
        nil
        #endif
    }
}
