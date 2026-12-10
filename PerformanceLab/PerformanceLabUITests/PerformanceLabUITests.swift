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
        let repeating = app.switches["Repeat Stalls"]
        if !repeating.isHittable { app.swipeUp() }
        // Tap the control itself; the row's center does not flip a SwiftUI toggle.
        repeating.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(repeating.value as? String, "1")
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

        liveFPS.tap()
        XCTAssertEqual(check.label, "Cancel check")
        mode.tap()
        XCTAssertTrue(app.staticTexts["PerformanceHUD.history"].exists)
        mode.tap()
        XCTAssertTrue(liveFPS.isHittable)

        // Only scrolling counts, so the repeating stalls on an idle screen leave the countdown alone.
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(liveFPS.label.hasSuffix("10 seconds left"), liveFPS.label)

        if !app.buttons["UIKit Collection"].isHittable { app.swipeDown() }
        app.buttons["UIKit Collection"].tap()
        let collection = app.collectionViews["CollectionContent"]
        XCTAssertTrue(collection.waitForExistence(timeout: 3))
        let deadline = Date().addingTimeInterval(60)
        while !headline.exists, Date() < deadline {
            collection.swipeUp(velocity: .fast)
            collection.swipeDown(velocity: .fast)
        }
        XCTAssertEqual(headline.label, "Uneven scrolling")
        XCTAssertFalse(liveFPS.exists)
        let evidence = app.staticTexts["PerformanceHUD.summaryEvidence"].label
        XCTAssertTrue(evidence.contains("of scrolling"), evidence)
        XCTAssertTrue(evidence.contains("Longest pause:"), evidence)
        // The last line is the hitch figure, or callback delivery when that falls below target.
        XCTAssertTrue(evidence.contains("ms/s") || evidence.contains("Callback delivery:"), evidence)
        // The stalls run on the main thread, so the stall timer explains at least one pause.
        XCTAssertNotNil(evidence.range(of: "Main-thread stalls: [1-9]", options: .regularExpression), evidence)
        XCTAssertEqual(check.label, "Run again")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Scroll check result"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let copy = app.buttons["PerformanceHUD.copyResult"]
        XCTAssertEqual(copy.label, "Copy result")
        copy.tap()
        XCTAssertEqual(copy.label, "Copied")

        mode.tap()
        mode.tap()
        XCTAssertEqual(headline.label, "Uneven scrolling")
    }

    func testStallStackCaptureIsOptInAndClearsOnReset() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["PerformanceHUD.callbackRate"].waitForExistence(timeout: 5))
        let note = app.buttons["PerformanceHUD.stall"]
        // The default 100 ms stall: scroll-sized, and past the 75 ms capture threshold.
        app.buttons["Stall Once"].tap()
        XCTAssertFalse(note.waitForExistence(timeout: 1))

        let capture = app.switches["Capture Stall Stacks"]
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

/// Compares the HUD's late ms/s with Apple's hitch time ratio for the same scrolling. It records
/// both in an attachment rather than asserting a ratio, since the HUD measures callback delivery
/// and Apple measures presented frames.
@MainActor
final class HitchCalibrationUITests: XCTestCase {
    func testRecordsHUDLatenessNextToXCTHitchMetric() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("XCTHitchMetric needs iOS 26") }
        let app = XCUIApplication()
        app.launch()
        let mode = app.buttons["PerformanceHUD.mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        let repeating = app.switches["Repeat Stalls"]
        if !repeating.isHittable { app.swipeUp() }
        repeating.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(repeating.value as? String, "1")
        mode.tap()
        if !app.buttons["UIKit Collection"].isHittable { app.swipeDown() }
        app.buttons["UIKit Collection"].tap()
        let collection = app.collectionViews["CollectionContent"]
        XCTAssertTrue(collection.waitForExistence(timeout: 3))

        let check = app.buttons["PerformanceHUD.scrollCheck"]
        let headline = app.staticTexts["PerformanceHUD.summaryHeadline"]
        let evidence = app.staticTexts["PerformanceHUD.summaryEvidence"]
        var hudFigures: [Double] = []
        RecordingHitchMetric.measurements.removeAll()
        let options = XCTMeasureOptions()
        options.iterationCount = 1
        options.invocationOptions = [.manuallyStart, .manuallyStop]
        measure(metrics: [RecordingHitchMetric(application: app)], options: options) {
            XCTAssertTrue(check.waitForExistence(timeout: 5))
            check.tap()
            startMeasuring()
            let deadline = Date().addingTimeInterval(60)
            while !headline.exists, Date() < deadline {
                collection.swipeUp(velocity: .fast)
                collection.swipeDown(velocity: .fast)
            }
            stopMeasuring()
            if let match = evidence.label.firstMatch(of: /Hitch: (\d+) ms\/s/), let value = Double(match.1) {
                hudFigures.append(value)
            }
        }

        let apple = RecordingHitchMetric.measurements
        var lines = ["HUD late ms/s per run: \(hudFigures)"]
        for (name, values) in apple.sorted(by: { $0.key < $1.key }) {
            lines.append("\(name) per run: \(values)")
        }
        let attachment = XCTAttachment(string: lines.joined(separator: "\n"))
        attachment.name = "Hitch calibration"
        attachment.lifetime = .keepAlways
        add(attachment)
        print(lines.joined(separator: "\n"))
        XCTAssertFalse(hudFigures.isEmpty, "The HUD reported no hitch figure: \(evidence.label)")
        // A 100 ms stall about every 1.1 seconds of scrolling is roughly 90 late ms/s, plus whatever
        // the synthesized swipes add.
        for figure in hudFigures {
            XCTAssertTrue((60...180).contains(figure), "HUD read \(figure) ms/s for ~90 ms/s of injected stalls")
        }
        if apple.isEmpty { throw XCTSkip("XCTHitchMetric reported nothing on this destination") }
    }
}

@available(iOS 26.0, *)
private final class RecordingHitchMetric: XCTHitchMetric {
    nonisolated(unsafe) static var measurements: [String: [Double]] = [:]

    override func reportMeasurements(
        from start: XCTPerformanceMeasurementTimestamp, to end: XCTPerformanceMeasurementTimestamp
    ) throws -> [XCTPerformanceMeasurement] {
        let measurements = try super.reportMeasurements(from: start, to: end)
        for measurement in measurements {
            Self.measurements["\(measurement.displayName) (\(measurement.unitSymbol))", default: []]
                .append(measurement.doubleValue)
        }
        return measurements
    }
}
