import XCTest

final class JournalInkInputUITests: XCTestCase {
    @MainActor func testFingerWritingAndReadSafety() throws {
        let app = XCUIApplication(); app.launch()
        let status = app.staticTexts["ink-test-status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        XCTAssertTrue(wait(status, contains: "finite=true"), status.label)
        app.buttons["journal-mode-write"].tap()
        XCTAssertTrue(wait(status, contains: "enabled=true gesture=true hit=true"), status.label)
        draw(in: app)
        XCTAssertTrue(wait(status, contains: "bound=1 canvas=1"), status.label)
        XCTAssertFalse(status.label.contains("saves=0"), status.label)
        app.buttons["journal-mode-read"].tap()
        XCTAssertTrue(wait(status, contains: "enabled=false"), status.label)
        draw(in: app)
        // Observe several fixture timer ticks to catch delayed drawing callbacks.
        let unchanged = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "bound=1 canvas=1"), object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [unchanged], timeout: 2), .completed)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertTrue(status.label.contains("bound=1 canvas=1"), status.label)
        app.buttons["journal-mode-write"].tap()
        draw(in: app, y: 0.5)
        XCTAssertTrue(wait(status, contains: "bound=2 canvas=2"), status.label)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.lifetime = .keepAlways; add(shot)
    }
    @MainActor func testWriteRecoversDisabledNativeDrawing() throws {
        let app = XCUIApplication(); app.launchArguments = ["--stale-picker"]; app.launch()
        let status = app.staticTexts["ink-test-status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        guard wait(status, contains: "injected=true") else { throw XCTSkip("Native drawingEnabled injection requires iOS 18+") }
        let identity = status.label.components(separatedBy: " id=").last!
        app.buttons["journal-mode-write"].tap()
        XCTAssertTrue(wait(status, contains: "enabled=true gesture=true hit=true"), status.label)
        XCTAssertTrue(status.label.hasSuffix("id=\(identity)"), "Recover the same mounted canvas")
        draw(in: app)
        XCTAssertTrue(wait(status, contains: "bound=1 canvas=1"), status.label)
    }
    @MainActor func testUndoAndIndependentPageCapture() {
        let app = XCUIApplication(); app.launch()
        let status = app.staticTexts["ink-test-status"]; XCTAssertTrue(status.waitForExistence(timeout: 10))
        app.buttons["journal-mode-write"].tap(); draw(in: app)
        XCTAssertTrue(wait(status, contains: "bound=1 canvas=1"), status.label)
        if !app.buttons["Undo Ink Change"].exists { app.buttons["More Page Actions"].tap() }
        app.buttons["Undo Ink Change"].tap()
        XCTAssertTrue(wait(status, contains: "bound=0 canvas=0"), status.label)
        draw(in: app)
        XCTAssertTrue(wait(status, contains: "bound=1 canvas=1"), status.label)
        app.buttons["journal-add-page"].tap()
        XCTAssertTrue(wait(status, contains: "bound=1 canvas=0"), status.label)
        XCTAssertEqual(app.staticTexts["journal-page-count"].label, "Page 2 of 2")
        draw(in: app)
        XCTAssertTrue(wait(status, contains: "bound=2 canvas=1"), status.label)
        app.buttons["journal-previous-page"].tap()
        XCTAssertTrue(wait(status, contains: "bound=2 canvas=1"), status.label)
        draw(in: app, y: 0.5)
        XCTAssertTrue(wait(status, contains: "bound=3 canvas=2"), status.label)
        app.buttons["journal-next-page"].tap()
        XCTAssertTrue(wait(status, contains: "bound=3 canvas=1"), status.label)
    }
    @MainActor func testAutomaticContinuationCoordinates() {
        let app = XCUIApplication(); app.launchArguments = ["--long-note"]; app.launch()
        let status = app.staticTexts["ink-test-status"]; XCTAssertTrue(status.waitForExistence(timeout: 10))
        app.buttons["journal-next-page"].tap()
        app.buttons["journal-mode-write"].tap()
        XCTAssertTrue(wait(status, contains: "origin=688"), status.label)
        draw(in: app)
        XCTAssertTrue(wait(status, contains: "bound=1 canvas=1"), status.label)
        app.buttons["journal-previous-page"].tap()
        XCTAssertTrue(wait(status, contains: "origin=0"), status.label)
        app.buttons["journal-next-page"].tap()
        XCTAssertTrue(wait(status, contains: "origin=688"), status.label)
        XCTAssertTrue(status.label.contains("bound=1 canvas=1"), status.label)
    }
    @MainActor func testWritingToolsReturnToCapture() {
        let app = XCUIApplication(); app.launch()
        let status = app.staticTexts["ink-test-status"]; XCTAssertTrue(status.waitForExistence(timeout: 10))
        app.buttons["journal-mode-write"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Writing Tools:")).firstMatch.tap()
        let blue = app.buttons["Blue ink"]
        XCTAssertTrue(blue.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(blue.frame.width, 43.5)
        XCTAssertGreaterThanOrEqual(blue.frame.height, 43.5)
        blue.tap()
        app.buttons["Close writing tools"].tap()
        XCTAssertTrue(wait(status, contains: "enabled=true gesture=true hit=true"), status.label)
        draw(in: app)
        XCTAssertTrue(wait(status, contains: "bound=1 canvas=1"), status.label)
    }
    @MainActor func testBarePencilKitControl() {
        let app = XCUIApplication(); app.launchArguments = ["--bare-canvas"]; app.launch()
        let status = app.staticTexts["ink-test-status"]; XCTAssertTrue(status.waitForExistence(timeout: 10))
        app.buttons["journal-mode-write"].tap(); draw(in: app)
        XCTAssertTrue(wait(status, contains: "canvas=1"), status.label)
    }
    @MainActor private func draw(in app: XCUIApplication, y: CGFloat = 0.4) {
        let canvas = app.descendants(matching: .any).matching(identifier: "journal-ink-canvas").firstMatch
        let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: y))
        let end = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: y + 0.1))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.05)
    }
    @MainActor private func wait(_ element: XCUIElement, contains text: String) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text), object: element)], timeout: 5) == .completed
    }
}
