//
//  docmostlyUITests.swift
//  docmostlyUITests
//
//  Created by Patryk on 17/06/2026.
//

import XCTest

final class DocmostlyUITests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

        // Configure any required initial UI state before tests run.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    @MainActor
    func testPreviewShellOpensCachedPageInReadMode() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-MainShellPreview"]
        app.launch()

        let roadmap = app.buttons["PageTreeNode.roadmap"]
        XCTAssertTrue(roadmap.waitForExistence(timeout: 5))
        roadmap.tap()

        let title = app.textFields["Page title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.value as? String, "Roadmap")

        let modePicker = app.segmentedControls["PageModePicker"]
        XCTAssertTrue(modePicker.waitForExistence(timeout: 3))

        let readMode = modePicker.buttons["Read"]
        XCTAssertTrue(readMode.waitForExistence(timeout: 3))
        XCTAssertTrue(waitForSelectedState(true, element: readMode, timeout: 3))
        XCTAssertTrue(waitForEnabledState(false, element: title, timeout: 3))
    }

    @MainActor
    func testOpenPageSurvivesAChangeOfSize() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-MainShellPreview"]
        defer { setLargeSize(false) }
        setLargeSize(false)
        app.launch()

        let roadmap = app.buttons["PageTreeNode.roadmap"]
        assertExists(roadmap, in: app)
        roadmap.tap()

        let title = app.textFields["Page title"]
        assertExists(title, in: app)

        // The panel belongs to the page's view, so it closes if another view takes over.
        // On iPhone Duo the page's actions are in the system's overflow menu.
        let pageActions = app.buttons.matching(NSPredicate(format: "label IN {'Page Actions', 'More'}")).firstMatch
        assertExists(pageActions, in: app)
        pageActions.tap()
        let showTableOfContents = app.buttons["Show Table of Contents"]
        assertExists(showTableOfContents, in: app)
        showTableOfContents.tap()
        let panel = app.navigationBars["Table of Contents"]
        assertExists(panel, in: app)

        for isLarge in [true, false] {
            setLargeSize(isLarge)
            XCTAssertFalse(panel.waitForNonExistence(timeout: 5))
        }

        panel.buttons["Done"].tap()
        assertExists(title, in: app)
        app.buttons["BackButton"].firstMatch.tap()
        assertExists(roadmap, in: app)
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))

        roadmap.tap()
        assertExists(title, in: app)
    }

    @MainActor
    func testGoingBackReturnsToThePreviousScreen() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-MainShellPreview"]
        app.launch()

        let roadmap = app.buttons["PageTreeNode.roadmap"]
        let title = app.textFields["Page title"]
        let back = app.buttons["BackButton"].firstMatch
        assertExists(roadmap, in: app)
        roadmap.tap()

        let subpage = app.buttons["PageOpenLink.milestones"]
        assertExists(subpage, in: app)
        subpage.tap()
        assertTitle(title, becomes: "Milestones", in: app)

        back.tap()
        assertTitle(title, becomes: "Roadmap", in: app)

        back.tap()
        assertExists(roadmap, in: app)

        // Opening a page from the list of spaces puts the page's own space behind it.
        back.tap()
        let architecture = app.buttons["PageOpenLink.architecture"]
        assertExists(architecture, in: app)
        architecture.tap()
        assertTitle(title, becomes: "Architecture", in: app)
        back.tap()
        assertExists(app.buttons["PageTreeNode.architecture"], in: app)
    }

    @MainActor
    func testSettingsRowsOpenTheirDestinations() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-MainShellPreview", "-MainShellPreviewSettings"]
        app.launch()

        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))

        assertSettingsDestinationOpens("account", title: "Account", app: app)
        assertSettingsDestinationOpens("workspace", title: "Workspace", app: app)
        assertSettingsDestinationOpens("members", title: "Members", app: app)
        assertSettingsDestinationOpens("spaces", title: "Spaces", app: app)
        assertSettingsDestinationOpens("groups", title: "Groups", app: app)
    }

    @MainActor
    func testSpaceSettingsEntryShowsSpaceConfiguration() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-MainShellPreview"]
        app.launch()

        let spaceActions = app.buttons["Space Actions"]
        XCTAssertTrue(spaceActions.waitForExistence(timeout: 5))
        spaceActions.tap()

        let spaceSettings = app.buttons["Space Settings"]
        XCTAssertTrue(spaceSettings.waitForExistence(timeout: 5))
        spaceSettings.tap()

        XCTAssertTrue(app.navigationBars["Product"].waitForExistence(timeout: 5))

        let settingsTab = app.buttons["Settings"]
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 5))
        XCTAssertEqual(settingsTab.value as? String, "Selected")

        let membersTab = app.buttons["Members"]
        XCTAssertTrue(membersTab.waitForExistence(timeout: 5))
        membersTab.tap()
        XCTAssertEqual(membersTab.value as? String, "Selected")
        XCTAssertTrue(app.textFields["Search members"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testLaunchPerformance() throws {
        // This measures how long it takes to launch your application.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }

    @MainActor
    private func assertSettingsDestinationOpens(_ identifier: String, title: String, app: XCUIApplication) {
        let destination = app.buttons["SettingsDestination.\(identifier)"]
        assertExists(destination, in: app)
        destination.tap()

        assertExists(app.navigationBars[title], in: app)
        app.navigationBars.buttons.firstMatch.tap()
        assertExists(app.navigationBars["Settings"], in: app)
    }

    /// Reports everything on screen on failure, because CI keeps no screenshots.
    @MainActor
    private func assertExists(
        _ element: XCUIElement,
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard element.waitForExistence(timeout: 5) == false else { return }
        XCTFail("\(element) is missing from:\n\(app.debugDescription)", file: file, line: line)
    }

    @MainActor
    private func assertTitle(_ title: XCUIElement, becomes expectedTitle: String, in app: XCUIApplication) {
        let hasTitle = expectation(for: NSPredicate(format: "value == %@", expectedTitle), evaluatedWith: title)
        guard XCTWaiter.wait(for: [hasTitle], timeout: 5) != .completed else { return }
        XCTFail("The page \(expectedTitle) is missing from:\n\(app.debugDescription)")
    }

    /// Opens or closes iPhone Duo. Other iPhones turn, which gives the largest ones room for several columns.
    @MainActor
    private func setLargeSize(_ isLarge: Bool) {
        #if compiler(>=6.4.4)
        if let hinge = XCUIDevice.shared.hinge {
            hinge.angle = isLarge ? .pi : 0
            return
        }
        #endif
        XCUIDevice.shared.orientation = isLarge ? .landscapeLeft : .portrait
    }

    private func waitForEnabledState(
        _ isEnabled: Bool,
        element: XCUIElement,
        timeout: TimeInterval
    ) -> Bool {
        let predicate = NSPredicate(format: "enabled == %@", NSNumber(value: isEnabled))
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    private func waitForSelectedState(
        _ isSelected: Bool,
        element: XCUIElement,
        timeout: TimeInterval
    ) -> Bool {
        let predicate = NSPredicate(format: "selected == %@", NSNumber(value: isSelected))
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }
}
