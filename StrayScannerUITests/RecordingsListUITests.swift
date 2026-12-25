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

    func testAboutShowsTheVersion() {
        launch(recordings: 0)
        tap(app.buttons["About"])
        let version = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", #"Version \d+\.\d+\.\d+ \(\d+\)"#)).firstMatch
        XCTAssertTrue(version.waitForExistence(timeout: 15))
        tap(app.buttons["Done"])
        XCTAssertTrue(app.navigationBars["Recordings"].waitForExistence(timeout: 15))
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
        tap(app.buttons["Delete selected"])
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

    func testRename() {
        launch(recordings: 2)
        XCTAssertFalse(app.staticTexts["Living room"].exists)
        rows.firstMatch.tap()

        rename(to: "Attic", button: "Cancel")
        rename(to: "Living room", button: "Save")
        let name = app.buttons["recordingName"]
        XCTAssertTrue(name.label.hasPrefix("Living room"), name.label)

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Living room"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Attic"].exists)

        // The name is still there after a restart, which must not make new recordings.
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        waitForRows(2)
        XCTAssertTrue(app.staticTexts["Living room"].exists)
    }

    private func rename(to newName: String, button: String, line: UInt = #line) {
        tap(app.buttons["recordingName"], line: line)
        let alert = app.alerts["Rename recording"]
        let field = alert.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15), line: line)
        let oldName = field.value as? String ?? ""
        // The cursor is at the end.
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: oldName.count) + newName)
        alert.buttons[button].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 15), line: line)
    }

    func testShareSelected() {
        launch(recordings: 3)
        tap(app.buttons["Select"])
        XCTAssertFalse(app.buttons["Share"].isEnabled)
        XCTAssertFalse(app.buttons["Delete selected"].isEnabled)
        rows.element(boundBy: 0).tap()
        rows.element(boundBy: 1).tap()

        let share = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Share 2'")).firstMatch
        let sheet = app.otherElements["ActivityListView"]
        tap(share)
        XCTAssertTrue(sheet.waitForExistence(timeout: 60))
        // The title of the share sheet.
        let title = app.descendants(matching: .any)["2 Documents"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        XCTAssertFalse(app.alerts["Export Failed"].exists)

        // Swiping the sheet down keeps the selection. It only opens again once the app has removed the first ZIP files.
        let top = title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        top.press(forDuration: 0.1, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 700)))
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 15))
        tap(share)
        XCTAssertTrue(sheet.waitForExistence(timeout: 60))
    }

    func testShare() {
        launch(recordings: 1)
        rows.firstMatch.tap()
        tap(app.buttons["Share"])
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 60))
        XCTAssertFalse(app.alerts["Export Failed"].exists)
    }
}
