import SwiftUI
import Testing
@testable import docmostly

struct MainShellLayoutTests {
    @Test func showsWhatIsOpenWhenOnlyOneColumnFits() {
        #expect(MainShellLayout.compactColumn(hasOpenPage: false, hasDestination: false) == .sidebar)
        #expect(MainShellLayout.compactColumn(hasOpenPage: false, hasDestination: true) == .content)
        #expect(MainShellLayout.compactColumn(hasOpenPage: true, hasDestination: true) == .detail)
    }

    @Test func sidebarMakesRoomForThePageAndComesBack() {
        var layout = MainShellLayout()

        layout.update(fitsThreeColumns: false)
        #expect(layout.columnVisibility == .doubleColumn)

        layout.update(fitsThreeColumns: true)
        #expect(layout.columnVisibility == .all)
    }

    @Test func columnsHiddenByHandStayHidden() {
        var layout = MainShellLayout()
        layout.columnVisibility = .doubleColumn

        layout.update(fitsThreeColumns: false)
        layout.update(fitsThreeColumns: true)
        #expect(layout.columnVisibility == .doubleColumn)

        layout.columnVisibility = .detailOnly
        layout.update(fitsThreeColumns: false)
        #expect(layout.columnVisibility == .detailOnly)
    }

    @Test(arguments: [
        (width: 951, fits: false), // iPhone Duo, open in landscape
        (width: 956, fits: false), // iPhone 17 Pro Max in landscape
        (width: 1_024, fits: true) // 13-inch iPad in portrait
    ])
    func threeColumnsNeedRoomForAReadablePage(width: CGFloat, fits: Bool) {
        #expect((width >= MainShellLayout.threeColumnWidth) == fits)
    }
}
