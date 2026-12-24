//
//  RecordingsListUITests.swift
//  StrayScannerUITests
//

import XCTest

/// Taps through the recordings list. The app makes the recordings itself, see SampleRecordings.
class RecordingsListUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(recordings: Int) {
        app = XCUIApplication()
        app.launchArguments = ["-sampleRecordings", "\(recordings)", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Recordings"].waitForExistence(timeout: 30))
        waitForRows(recordings)
    }

    private var rows: XCUIElementQuery {
        // The titles of the days are cells too.
        return app.cells.containing(.any, identifier: "recording")
    }

    private func waitForRows(_ count: Int, line: UInt = #line) {
        let expectation = expectation(for: NSPredicate(format: "count == %d", count), evaluatedWith: rows)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 15), .completed, "There are \(rows.count) rows", line: line)
    }

    private func tap(_ element: XCUIElement, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 15), "\(element) is missing", line: line)
        element.tap()
    }

    func testEmptyList() {
        launch(recordings: 0)
        XCTAssertTrue(app.staticTexts["No Recordings"].exists)
        XCTAssertFalse(app.buttons["Select"].exists)
    }

    func testSwipeToDelete() {
        launch(recordings: 2)
        rows.firstMatch.swipeLeft()
        tap(app.buttons["Delete"])
        let alert = app.alerts["Delete this recording?"]
        tap(alert.buttons["Cancel"])
        waitForRows(2)

        // The row can still be open.
        if !app.buttons["Delete"].exists { rows.firstMatch.swipeLeft() }
        tap(app.buttons["Delete"])
        tap(alert.buttons["Delete"])
        waitForRows(1)
    }

    func testDeleteSelected() {
        launch(recordings: 3)
        tap(app.buttons["Select"])
        rows.element(boundBy: 0).tap()
        rows.element(boundBy: 1).tap()
        XCTAssertTrue(app.navigationBars["2 Selected"].waitForExistence(timeout: 15))
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete 2'")).firstMatch)
        tap(app.alerts["Delete 2 recordings?"].buttons["Delete"])
        waitForRows(1)
        XCTAssertTrue(app.navigationBars["Recordings"].waitForExistence(timeout: 15))
    }

    func testDeleteOnRecordingPage() {
        launch(recordings: 2)
        rows.firstMatch.tap()
        tap(app.buttons["Delete recording"])
        tap(app.alerts["Delete this recording?"].buttons["Delete"])
        XCTAssertTrue(app.navigationBars["Recordings"].waitForExistence(timeout: 15))
        waitForRows(1)
    }

    func testShare() {
        launch(recordings: 1)
        rows.firstMatch.tap()
        tap(app.buttons["Share"])
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 60))
        XCTAssertFalse(app.alerts["Export Failed"].exists)
    }
}
