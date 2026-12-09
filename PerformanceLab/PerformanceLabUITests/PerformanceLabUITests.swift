import XCTest

@MainActor
final class PerformanceLabUITests: XCTestCase {
    func testDragCollapseAndUIKitNavigation() {
        let app = XCUIApplication()
        app.launch()
        let hud = app.staticTexts["PerformanceHUD.callbackRate"]
        let toggle = app.buttons["PerformanceHUD.toggle"]
        XCTAssertTrue(hud.waitForExistence(timeout: 5))
        XCTAssertTrue(toggle.isHittable)

        toggle.tap()
        XCTAssertFalse(app.staticTexts["PerformanceHUD.history"].exists)
        let initialFrame = toggle.frame
        let header = hud.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let destination = header.withOffset(CGVector(dx: -100, dy: 230))
        header.press(forDuration: 0.1, thenDragTo: destination)
        XCTAssertGreaterThan(toggle.frame.minY, initialFrame.minY + 100)

        app.buttons["UIKit Collection"].tap()
        let collection = app.collectionViews["CollectionContent"]
        XCTAssertTrue(collection.waitForExistence(timeout: 3))
        collection.swipeUp()
        XCTAssertTrue(hud.exists)
        toggle.tap()
        XCTAssertTrue(app.staticTexts["PerformanceHUD.history"].exists)
    }

    func testOverlayFollowsTabsAndModal() {
        let app = XCUIApplication()
        app.launch()
        let hud = app.staticTexts["PerformanceHUD.callbackRate"]
        XCTAssertTrue(hud.waitForExistence(timeout: 5))

        app.buttons["Feed"].tap()
        let feed = app.collectionViews["FeedContent"]
        XCTAssertTrue(feed.waitForExistence(timeout: 3))
        XCTAssertTrue(feed.cells["CLIP 1, Alpine"].isHittable)
        feed.swipeUp()
        XCTAssertTrue(feed.cells["CLIP 2, High Desert"].isHittable)
        XCTAssertTrue(hud.exists)
        app.buttons["Lab"].tap()

        app.buttons["Present Modal"].tap()
        XCTAssertTrue(app.navigationBars["Modal Test"].waitForExistence(timeout: 3))
        XCTAssertTrue(hud.exists)
        app.buttons["Open Collection in Modal"].tap()
        XCTAssertTrue(app.collectionViews["CollectionContent"].waitForExistence(timeout: 3))
        XCTAssertTrue(hud.exists)
    }

    func testOverlayRemainsVisibleDuringSwiftUIScrolling() {
        let app = XCUIApplication()
        app.launch()
        let hud = app.staticTexts["PerformanceHUD.callbackRate"]
        XCTAssertTrue(hud.waitForExistence(timeout: 5))
        app.buttons["PerformanceHUD.toggle"].tap()

        app.buttons["SwiftUI Lazy List"].tap()
        let list = app.scrollViews["LazyListContent"]
        XCTAssertTrue(list.waitForExistence(timeout: 3))
        list.swipeUp()
        XCTAssertTrue(hud.exists)
    }

    func testScrollCheckShowsLiveFPSAndRestoresSummary() {
        let app = XCUIApplication()
        app.launch()
        let mode = app.buttons["PerformanceHUD.mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 5))

        app.buttons["Stall duration, 100 ms"].tap()
        app.buttons["250 ms"].tap()
        XCTAssertEqual(mode.label, "Summary")
        mode.tap()
        XCTAssertEqual(mode.label, "Details")
        XCTAssertFalse(app.staticTexts["PerformanceHUD.history"].exists)

        let check = app.buttons["PerformanceHUD.scrollCheck"]
        let liveFPS = app.buttons["PerformanceHUD.liveFPS"]
        let headline = app.staticTexts["PerformanceHUD.summaryHeadline"]
        XCTAssertEqual(check.label, "Start check")
        check.tap()
        XCTAssertTrue(liveFPS.isHittable)
        XCTAssertNotNil(Int(liveFPS.value as? String ?? ""))
        XCTAssertTrue(liveFPS.label.hasSuffix("left"), liveFPS.label)
        XCTAssertFalse(mode.isHittable)
        XCTAssertFalse(check.isHittable)
        XCTAssertFalse(headline.exists)
        app.buttons["Stall Once"].tap()

        liveFPS.tap()
        XCTAssertEqual(check.label, "Cancel check")
        mode.tap()
        XCTAssertTrue(app.staticTexts["PerformanceHUD.history"].exists)
        mode.tap()
        XCTAssertTrue(liveFPS.isHittable)

        let uneven = NSPredicate(format: "label == %@", "Uneven scrolling")
        XCTAssertEqual(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: uneven, object: headline)], timeout: 12),
            .completed
        )
        XCTAssertFalse(liveFPS.exists)
        XCTAssertTrue(app.staticTexts["PerformanceHUD.summaryEvidence"].label.contains("Longest pause:"))
        XCTAssertTrue(app.staticTexts["PerformanceHUD.summaryEvidence"].label.contains("ms/s"))
        XCTAssertEqual(check.label, "Run again")
        let copy = app.buttons["PerformanceHUD.copyResult"]
        XCTAssertEqual(copy.label, "Copy result")
        copy.tap()
        XCTAssertEqual(copy.label, "Copied")

        mode.tap()
        mode.tap()
        XCTAssertEqual(headline.label, "Uneven scrolling")
    }

    func testHangStackCaptureIsOptInAndClearsOnReset() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["PerformanceHUD.callbackRate"].waitForExistence(timeout: 5))
        let note = app.buttons["PerformanceHUD.hang"]
        app.buttons["Stall duration, 100 ms"].tap()
        app.buttons["500 ms"].tap()
        app.buttons["Stall Once"].tap()
        XCTAssertFalse(note.waitForExistence(timeout: 1))

        let capture = app.switches["Capture Hang Stacks"]
        if !capture.isHittable { app.swipeUp() }
        // Tap the control itself; the row's center does not flip a SwiftUI toggle.
        capture.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(capture.value as? String, "1")
        let stall = app.buttons["Stall Once"]
        if !stall.isHittable { app.swipeDown() }
        stall.tap()
        XCTAssertTrue(note.waitForExistence(timeout: 3))
        XCTAssertTrue(note.label.hasSuffix("Copy stack"), note.label)
        note.tap()
        XCTAssertTrue(note.label.hasSuffix("Copied"), note.label)

        let reset = app.buttons["Reset Metrics"]
        if !reset.isHittable { app.swipeUp() }
        reset.tap()
        XCTAssertFalse(note.exists)
    }

    func testStallResetHideAndSceneReactivation() {
        let app = XCUIApplication()
        app.launch()
        let rate = app.staticTexts["PerformanceHUD.callbackRate"]
        let history = app.staticTexts["PerformanceHUD.history"]
        XCTAssertTrue(rate.waitForExistence(timeout: 5))
        XCTAssertTrue(history.label.hasSuffix("ms/s"), history.label)

        app.buttons["Stall Once"].tap()
        let severe = NSPredicate(format: "value == %@", "Recent severe hitch")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: severe, object: history)], timeout: 2),
                       .completed)

        let reset = app.buttons["Reset Metrics"]
        if !reset.isHittable { app.swipeUp() }
        XCTAssertTrue(reset.isHittable)
        reset.tap()
        // A worst gap under 100 ms means the 100 ms stall is gone.
        let cleared = NSPredicate(format: "label MATCHES %@", "Worst [0-9]{1,2} ms.*")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: cleared, object: history)], timeout: 3),
                       .completed)

        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1)
        app.activate()
        XCTAssertTrue(rate.waitForExistence(timeout: 5))
        // The second spent in the background must not show up as a gap.
        let resumed = NSPredicate(format: "label MATCHES %@", "Worst [0-4]?[0-9]{1,2} ms.*")
        XCTAssertTrue(resumed.evaluate(with: history), history.label)

        app.buttons["Hide HUD"].tap()
        XCTAssertFalse(rate.exists)
        app.buttons["Show HUD"].tap()
        XCTAssertTrue(rate.waitForExistence(timeout: 3))
    }
}
