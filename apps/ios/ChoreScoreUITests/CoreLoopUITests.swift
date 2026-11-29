import XCTest

/// Smoke test of the P0 loop through the real UI using demo data.
final class CoreLoopUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testAdminCanApprovePendingTask() {
        let app = XCUIApplication()
        app.launchArguments = ["-useDemoData"]
        app.launch()

        app.buttons["Sign in as Alex, Owner"].tap()
        XCTAssertTrue(app.staticTexts["AVAILABLE SCOREPOINTS"].waitForExistence(timeout: 5))

        // Riley's demo submission is waiting in the review queue.
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Do the dishes")).firstMatch.tap()
        let approve = app.buttons["Approve +30"]
        XCTAssertTrue(approve.waitForExistence(timeout: 5))
        approve.tap()
        XCTAssertTrue(app.staticTexts["Approved. Points posted."].waitForExistence(timeout: 5))
    }

    func testChildSeesNoAdminControls() {
        let app = XCUIApplication()
        app.launchArguments = ["-useDemoData"]
        app.launch()
        app.buttons["Sign in as Sam, Child"].tap()
        XCTAssertTrue(app.staticTexts["AVAILABLE SCOREPOINTS"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Tasks"].tap()
        XCTAssertFalse(app.buttons["New task"].exists)
        app.tabBars.buttons["Rewards"].tap()
        XCTAssertFalse(app.staticTexts["Weekend getaway"].exists, "Adult rewards are hidden from children")
    }
}
