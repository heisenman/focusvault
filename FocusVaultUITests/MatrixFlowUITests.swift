import XCTest

/// UI flows. The app is launched with `-uiTesting`, which uses a fresh temporary store.
@MainActor
final class MatrixFlowUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-uiTesting"]
        app.launch()
    }

    func testCreateTaskInQuadrantThenMoveAndComplete() {
        // Add a task to Q2 via the quadrant's + button.
        app.buttons["addTo-2"].tap()
        let field = app.textFields["quickAddTitle"].exists ? app.textFields["quickAddTitle"] : app.textViews["quickAddTitle"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.typeText("Plan quarterly goals")
        app.buttons["quickAddSave"].tap()

        let row = app.buttons["Plan quarterly goals"]
        XCTAssertTrue(row.waitForExistence(timeout: 3))

        // Move it with the context menu (the accessible alternative to drag-and-drop).
        row.press(forDuration: 1.0)
        app.buttons["Move To"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Do First'")).firstMatch.tap()

        // It now lives in Q1's list.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Open Do First'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Plan quarterly goals"].waitForExistence(timeout: 3))

        // Complete it from the row's context menu.
        let listRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Plan quarterly goals'")).firstMatch
        XCTAssertTrue(listRow.waitForExistence(timeout: 3))
        listRow.press(forDuration: 1.0)
        app.buttons["Complete"].tap()
        // The task moves into the collapsed "Completed" section.
        let completedHeader = app.buttons.matching(NSPredicate(format: "label CONTAINS 'completed tasks'")).firstMatch
        XCTAssertTrue(completedHeader.waitForExistence(timeout: 5))
    }

    func testInboxCaptureFromQuickAdd() {
        app.buttons["quickAddButton"].tap()
        let field = app.textFields["quickAddTitle"].exists ? app.textFields["quickAddTitle"] : app.textViews["quickAddTitle"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.typeText("Look into label printer")
        app.buttons["quickAddSave"].tap()
        XCTAssertTrue(app.buttons["inboxBanner"].waitForExistence(timeout: 3))
    }
}
