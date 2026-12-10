import Foundation
import XCTest
@testable import PerformanceHUD

final class ScrollScopeTests: XCTestCase {
    private let period = 1.0 / 60

    func testCountsOnlyScrollingTime() throws {
        var check = ScrollCheck(startedAt: 0)
        // Two idle seconds with a 200 ms freeze, as when tapping Start and loading.
        record(&check, from: 0, to: 1, isScrolling: false)
        check.recordInterval(from: 1, to: 1.2, expectedPeriod: period, isScrolling: false)
        record(&check, from: 1.2, to: 2, isScrolling: false)
        XCTAssertEqual(check.elapsed, 0)
        XCTAssertEqual(check.pauseCount, 0)

        // The first scrolling callback ends a gap that started while idle, so the gap counts.
        check.recordInterval(from: 2, to: 2.1, expectedPeriod: period, isScrolling: true)
        record(&check, from: 2.1, to: 7, isScrolling: true)
        record(&check, from: 7, to: 9, isScrolling: false)
        XCTAssertFalse(check.isComplete)
        record(&check, from: 9, to: 14.2, isScrolling: true)
        XCTAssertTrue(check.isComplete)
        XCTAssertEqual(check.elapsed, 10)
        // 0.1 + 4.9 seconds of scrolling before the idle stretch, so five more end it at 14.
        XCTAssertEqual(try XCTUnwrap(check.endedAt), 14, accuracy: 0.000_001)
        XCTAssertEqual(check.pauseCount, 1)
        XCTAssertEqual(check.observation, .occasionalPauses)
    }

    func testAggregatorCountsAnIntervalWhenEitherCallbackScrolled() {
        var session = FrameSamplingSession()
        session.start()
        _ = session.record(at: 0, scheduledInterval: period, isScrolling: false)
        session.toggleScrollCheck(at: 0)
        _ = session.record(at: 0.5, scheduledInterval: period, isScrolling: false)
        // Idle to scrolling: the 100 ms gap before the scroll's first callback counts.
        _ = session.record(at: 0.6, scheduledInterval: period, isScrolling: true)
        // Scrolling to idle: the gap after the scroll's last callback counts too.
        _ = session.record(at: 0.7, scheduledInterval: period, isScrolling: false)
        _ = session.record(at: 0.8, scheduledInterval: period, isScrolling: false)
        XCTAssertEqual(session.scrollCheck?.pauseCount, 2)
        XCTAssertEqual(session.scrollCheck?.elapsed ?? 0, 0.2, accuracy: 0.000_001)
    }

    func testGivesUpWithInsufficientDataWithoutEnoughScrolling() {
        var check = ScrollCheck(startedAt: 0)
        record(&check, from: 0, to: 3, isScrolling: true)
        record(&check, from: 3, to: 29.9, isScrolling: false)
        XCTAssertFalse(check.isComplete)
        record(&check, from: 29.9, to: 30.1, isScrolling: false)
        XCTAssertEqual(check.observation, .insufficientData)
        XCTAssertEqual(check.elapsed, 3, accuracy: 0.02)

        // Half the duration is enough to give a verdict.
        var half = ScrollCheck(startedAt: 0)
        record(&half, from: 0, to: 5, isScrolling: true)
        record(&half, from: 5, to: 30.1, isScrolling: false)
        XCTAssertEqual(half.observation, .steady)
    }

    func testWallClockModeCountsEverything() {
        var settings = ScrollCheckSettings()
        settings.countsOnlyScrolling = false
        var check = ScrollCheck(startedAt: 0, settings: settings)
        check.recordInterval(from: 0, to: 0.2, expectedPeriod: period, isScrolling: false)
        record(&check, from: 0.2, to: 10, isScrolling: false)
        XCTAssertTrue(check.isComplete)
        XCTAssertEqual(check.pauseCount, 1)
        XCTAssertEqual(check.observation, .uneven)
    }

    func testEveryObservationIsReachable() {
        var uneven = ScrollCheck(startedAt: 0)
        uneven.recordInterval(from: 0, to: 0.2, expectedPeriod: period)
        record(&uneven, from: 0.2, to: 10, isScrolling: true)

        var occasional = ScrollCheck(startedAt: 0)
        occasional.recordInterval(from: 0, to: 0.05, expectedPeriod: period)
        record(&occasional, from: 0.05, to: 10, isScrolling: true)

        var steady = ScrollCheck(startedAt: 0)
        record(&steady, from: 0, to: 10, isScrolling: true)

        var insufficient = ScrollCheck(startedAt: 0)
        record(&insufficient, from: 0, to: 30, isScrolling: false)

        XCTAssertEqual(
            [uneven, occasional, steady, insufficient].map(\.observation),
            [.uneven, .occasionalPauses, .steady, .insufficientData]
        )
    }

    func testLenientSettingsCountPausesBeyondTheExpectedFrame() {
        let standard = ScrollCheckSettings.standard
        let lenient = ScrollCheckSettings.lenient
        XCTAssertEqual(standard.pauseThreshold(period: period), 0.033 + 1.0 / 3_000, accuracy: 0.001)
        XCTAssertEqual(lenient.pauseThreshold(period: period), period + 0.033, accuracy: 0.000_001)
        XCTAssertEqual(lenient.pauseThreshold(period: 1.0 / 120), 1.0 / 120 + 0.033, accuracy: 0.000_001)

        // A 40 ms gap at 60 Hz is a pause by default but not with the lenient preset.
        var check = ScrollCheck(startedAt: 0, settings: lenient)
        check.recordInterval(from: 0, to: 0.04, expectedPeriod: period)
        XCTAssertEqual(check.pauseCount, 0)
        check.recordInterval(from: 0.04, to: 0.1, expectedPeriod: period)
        XCTAssertEqual(check.pauseCount, 1)

        // Settings can never make ordinary jitter a pause.
        var zero = ScrollCheckSettings()
        zero.pauseMinimumInterval = 0
        zero.pauseMinimumPeriods = 0
        XCTAssertEqual(zero.pauseThreshold(period: 0.01), 0.015, accuracy: 0.000_001)
    }

    func testDurationIsClampedAndUsedForCompletion() {
        var settings = ScrollCheckSettings()
        settings.duration = 0.1
        var check = ScrollCheck(startedAt: 0, settings: settings)
        XCTAssertEqual(check.duration, 1)
        record(&check, from: 0, to: 1.01, isScrolling: true)
        XCTAssertTrue(check.isComplete)
        settings.duration = 600
        XCTAssertEqual(ScrollCheck(startedAt: 0, settings: settings).duration, 60)
    }

    func testFinishedCheckSurvivesStopAndStartButARunningOneDoesNot() {
        var session = FrameSamplingSession()
        session.start()
        _ = session.record(at: 0, scheduledInterval: period)
        session.toggleScrollCheck(at: 0)
        for frame in 1...601 { _ = session.record(at: Double(frame) * period, scheduledInterval: period) }
        XCTAssertEqual(session.scrollCheck?.observation, .steady)

        session.stop()
        session.start()
        XCTAssertEqual(session.scrollCheck?.observation, .steady)

        session.toggleScrollCheck(at: 20)
        session.stop()
        XCTAssertNil(session.scrollCheck)

        session.start()
        session.toggleScrollCheck(at: 30)
        for frame in 1...601 { _ = session.record(at: 30 + Double(frame) * period, scheduledInterval: period) }
        session.reset()
        XCTAssertNil(session.scrollCheck, "Reset Metrics clears even a finished result")
    }

    func testKeepsWorstConditionsAndDistinctScreensWhileRunning() {
        var check = ScrollCheck(startedAt: 0)
        check.noteConditions(.init(isLowPowerModeEnabled: false, thermalState: 2, isDebuggerAttached: false))
        check.noteConditions(.init(isLowPowerModeEnabled: true, thermalState: 0, isDebuggerAttached: false))
        for name in ["Feed", "Feed", "Detail", "Feed"] { check.noteScreen(name) }
        check.noteScreen(nil)
        XCTAssertEqual(check.conditions, .init(isLowPowerModeEnabled: true, thermalState: 2, isDebuggerAttached: false))
        XCTAssertEqual(check.conditions.warnings, ["Thermal: serious", "Low Power Mode"])
        XCTAssertEqual(check.screens, ["Feed", "Detail", "Feed"])

        record(&check, from: 0, to: 10, isScrolling: true)
        check.noteConditions(.init(isLowPowerModeEnabled: false, thermalState: 3, isDebuggerAttached: true))
        check.noteScreen("Settings")
        XCTAssertEqual(check.conditions.thermalState, 2, "a finished result does not change")
        XCTAssertEqual(check.screens.last, "Feed")
        XCTAssertEqual(ScrollCheck.Conditions().warnings, [])
    }

    func testPauseHistogram() {
        var check = ScrollCheck(startedAt: 0)
        var time = 0.0
        for gap in [0.04, 0.049, 0.05, 0.1, 0.2, 0.3, 0.6] {
            check.recordInterval(from: time, to: time + gap, expectedPeriod: period)
            time += gap
        }
        XCTAssertEqual(check.pauseHistogram, [2, 2, 1, 1, 1])
    }

    /// Records on-time callbacks from `start` to `end`.
    private func record(_ check: inout ScrollCheck, from start: Double, to end: Double, isScrolling: Bool) {
        var time = start
        while time < end - 0.000_001 {
            let next = min(time + period, end)
            check.recordInterval(from: time, to: next, expectedPeriod: period, isScrolling: isScrolling)
            time = next
        }
    }
}

final class ScrollCheckReportTests: XCTestCase {
    func testPauseDetailsNameTheStallFrameAndSaturation() {
        let longStall = MainThreadStall(start: 4, end: 6.4, stack: [])
        let reports = [
            ScrollCheck.PauseReport(
                pause: .init(start: 2, end: 2.25), offset: 2, stall: MainThreadStall(start: 2, end: 2.24, stack: [1])
            ),
            ScrollCheck.PauseReport(pause: .init(start: 4, end: 4.2), offset: 4, stall: longStall),
            ScrollCheck.PauseReport(pause: .init(start: 5, end: 5.1), offset: 5, stall: longStall),
            ScrollCheck.PauseReport(
                pause: .init(start: 7, end: 7.05), offset: 7, stall: MainThreadStall(start: 7, end: 7.04, stack: [])
            ),
            ScrollCheck.PauseReport(pause: .init(start: 8, end: 8.04), offset: 8, stall: nil),
        ]
        let frame = ThreadBacktrace.Frame(
            index: 3, address: 0x1_0000_1234, imagePath: "/apps/Lab.app/Lab", imageBase: 0x1_0000_0000,
            imageOffset: 0x1234, symbol: "$s3Lab5stallyyF"
        )
        let lines = ScrollCheckReport.pauseDetails(reports, frames: [frame, nil, nil, nil, nil])
        XCTAssertEqual(lines, [
            "Pauses, longest first:",
            "- 250 ms at 2.0 s: main thread busy 240 ms, in #3 Lab+0x1234 $s3Lab5stallyyF",
            "- 200 ms at 4.0 s: main thread never slept for 2400 ms, behind 2 pauses, no stack",
            "- 100 ms at 5.0 s: main thread never slept for 2400 ms, behind 2 pauses, no stack",
            "- 50 ms at 7.0 s: main thread busy 40 ms, no stack",
            "- 40 ms at 8.0 s: no main-thread stall, so look at rendering or GPU work",
        ])
        XCTAssertEqual(ScrollCheckReport.pauseDetails([], frames: []), [])
    }

    func testTextIncludesContextAndVersionedJSON() throws {
        var check = ScrollCheck(startedAt: 0, settings: .lenient)
        check.noteScreen("FeedViewController")
        check.noteConditions(.init(isLowPowerModeEnabled: true, thermalState: 0, isDebuggerAttached: false))
        check.recordInterval(from: 0, to: 0.3, expectedPeriod: 1.0 / 60)
        check.recordStall(MainThreadStall(start: 0.01, end: 0.29, stack: []))
        var time = 0.3
        while !check.isComplete {
            check.recordInterval(from: time, to: time + 1.0 / 60, expectedPeriod: 1.0 / 60)
            time += 1.0 / 60
        }

        let text = ScrollCheckReport.text(summary: "PerformanceHUD scroll check: Uneven scrolling", check: check, appPath: "/")
        let lines = text.components(separatedBy: "\n")
        XCTAssertEqual(lines[0], "PerformanceHUD scroll check: Uneven scrolling")
        XCTAssertTrue(lines.contains("Screen: FeedViewController"))
        XCTAssertTrue(lines.contains("Settings: lenient, 10 s of scrolling time only"))
        XCTAssertTrue(lines.contains("Pauses by length: <50 ms 0, 50–149 ms 0, 150–249 ms 0, 250–499 ms 1, ≥500 ms 0"))
        XCTAssertTrue(lines.contains("- 300 ms at 0.0 s: main thread busy 280 ms, no stack"))

        let json = try XCTUnwrap(lines.last?.dropFirst("JSON: ".count))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(object["version"] as? Int, 1)
        XCTAssertEqual(object["observation"] as? String, "uneven")
        XCTAssertEqual(object["pausesWithStalls"] as? Int, 1)
        XCTAssertEqual(object["lowPowerMode"] as? Bool, true)
        XCTAssertEqual(object["screens"] as? [String], ["FeedViewController"])
        XCTAssertEqual(object["pauseHistogram"] as? [Int], [0, 0, 0, 1, 0])
    }

    func testSettingsNames() {
        var custom = ScrollCheckSettings()
        custom.unevenPauseCount = 5
        custom.countsOnlyScrolling = false
        custom.duration = 20
        XCTAssertEqual(ScrollCheckReport.settingsName(.standard), "standard, 10 s of scrolling time only")
        XCTAssertEqual(ScrollCheckReport.settingsName(custom), "custom, 20 s of wall-clock time")
    }

    func testReadsTheUUIDOfALoadedImage() throws {
        let frames = ThreadBacktrace.symbolicate([UInt(bitPattern: dlsym(UnsafeMutableRawPointer(bitPattern: -2), "malloc"))])
        let frame = try XCTUnwrap(frames.first)
        XCTAssertNotNil(ThreadBacktrace.imageUUID(at: frame.imageBase))
        let line = try XCTUnwrap(ThreadBacktrace.imageLines(for: frames + frames).first)
        XCTAssertEqual(ThreadBacktrace.imageLines(for: frames + frames).count, 1)
        XCTAssertNotNil(line.range(of: "^\\S+ [0-9A-F-]{36} load 0x[0-9a-f]+$", options: .regularExpression), line)
    }
}
