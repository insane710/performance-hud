import XCTest
@testable import PerformanceHUD

final class ScrollCheckTests: XCTestCase {
    func testClassifiesRepeatedPausesOrOneLongPauseAsUneven() {
        var repeated = ScrollCheck(startedAt: 0)
        for second in 1...3 {
            let start = Double(second)
            repeated.recordInterval(from: start, to: start + 1.0 / 30, expectedPeriod: 1.0 / 60)
        }
        XCTAssertNil(repeated.observation)
        repeated.recordInterval(from: 9.99, to: 10.01, expectedPeriod: 1.0 / 60)
        XCTAssertEqual(repeated.observation, .uneven)
        XCTAssertEqual(repeated.pauseCount, 3)
        XCTAssertEqual(repeated.longestPause, 1.0 / 30, accuracy: 0.000_001)

        var long = ScrollCheck(startedAt: 0)
        long.recordInterval(from: 2, to: 2.15, expectedPeriod: 1.0 / 60)
        long.recordInterval(from: 9.99, to: 10.01, expectedPeriod: 1.0 / 60)
        XCTAssertEqual(long.observation, .uneven)
        XCTAssertEqual(long.pauseCount, 1)
    }

    func testRecordsAnOccasionalPauseAndFreezesAtEndOfWindow() {
        var check = ScrollCheck(startedAt: 1)
        check.recordInterval(from: 0.30, to: 1.02, expectedPeriod: 1.0 / 60)
        fill(&check, from: 1.02, to: 10.93)
        check.recordInterval(from: 10.93, to: 11.25, expectedPeriod: 1.0 / 60)

        XCTAssertEqual(check.elapsed, 10)
        XCTAssertEqual(check.observation, .occasionalPauses)
        XCTAssertEqual(check.pauseCount, 1)
        XCTAssertEqual(check.longestPause, 0.07, accuracy: 0.000_001)

        check.recordInterval(from: 11.25, to: 12, expectedPeriod: 1.0 / 60)
        XCTAssertEqual(check.observation, .occasionalPauses)
        XCTAssertEqual(check.pauseCount, 1)
    }

    func testReportsLateTimePerSecondIncludingLongFreezes() throws {
        for late in [0.2, 2.0] {
            var check = ScrollCheck(startedAt: 0)
            check.recordInterval(from: 0, to: 0.01 + late, expectedPeriod: 0.01)
            var time = 0.01 + late
            while !check.isComplete {
                check.recordInterval(from: time, to: time + 0.01, expectedPeriod: 0.01)
                time += 0.01
            }
            XCTAssertEqual(try XCTUnwrap(check.lateMillisecondsPerSecond), late * 100, accuracy: 0.001)
        }
    }

    func testLateTimeIgnoresJitterAndClipsToTheCheck() throws {
        var jitter = ScrollCheck(startedAt: 0)
        jitter.recordInterval(from: 0, to: 0.014, expectedPeriod: 0.01)
        XCTAssertEqual(jitter.lateMillisecondsPerSecond, 0)

        var boundary = ScrollCheck(startedAt: 10)
        // Late from 9.6 to 10.4, of which 10.0 to 10.4 falls inside the check.
        boundary.recordInterval(from: 9.5, to: 10.4, expectedPeriod: 0.1)
        XCTAssertEqual(try XCTUnwrap(boundary.lateMillisecondsPerSecond), 1_000, accuracy: 0.001)

        var unknown = ScrollCheck(startedAt: 0)
        unknown.recordInterval(from: 0, to: 1, expectedPeriod: nil)
        XCTAssertNil(unknown.lateMillisecondsPerSecond)
    }

    func testSustainedSlowdownWithoutPausesIsUneven() {
        // 60 Hz delivered at 33 FPS, and 120 Hz delivered at 60 FPS.
        for (period, gap) in [(1.0 / 60, 0.030), (1.0 / 120, 1.0 / 60)] {
            var check = ScrollCheck(startedAt: 0)
            var time = 0.0
            while !check.isComplete {
                check.recordInterval(from: time, to: time + gap, expectedPeriod: period)
                time += gap
            }
            XCTAssertEqual(check.pauseCount, 0)
            XCTAssertEqual(check.observation, .uneven)
        }
    }

    func test42FPSOnA60HzScheduleIsUnevenWithoutPausesOrLateGaps() throws {
        var session = FrameSamplingSession()
        let scheduledPeriod = 1.0 / 60
        let callbackInterval = 0.024
        session.start()
        _ = session.record(at: 0, scheduledInterval: scheduledPeriod)
        session.toggleScrollCheck(at: 0)

        let lastFrame = Int(ceil(ScrollCheck.duration / callbackInterval))
        for frame in 1...lastFrame {
            _ = session.record(at: Double(frame) * callbackInterval, scheduledInterval: scheduledPeriod)
        }

        let metrics = session.snapshot(maximumRefreshRate: 60, includeGraph: false)
        XCTAssertEqual(try XCTUnwrap(metrics.observedCallbackRate), 1 / callbackInterval, accuracy: 0.001)
        let result = try XCTUnwrap(session.scrollCheck)
        XCTAssertEqual(result.pauseCount, 0)
        XCTAssertEqual(result.lateMillisecondsPerSecond, 0)
        XCTAssertEqual(try XCTUnwrap(result.lowCallbackAchievement), scheduledPeriod / callbackInterval, accuracy: 0.001)
        XCTAssertEqual(result.observation, .uneven)
    }

    func testSustainedLatenessThreshold() {
        // One 20 ms gap on a 10 ms schedule is 10 ms late and not a pause.
        for (lateGaps, expected) in [(49, ScrollCheck.Observation.steady), (50, .uneven)] {
            var check = ScrollCheck(startedAt: 0)
            var time = 0.0
            for _ in 0..<lateGaps {
                check.recordInterval(from: time, to: time + 0.02, expectedPeriod: 0.01)
                time += 0.02
            }
            fill(&check, from: time, to: 10, period: 0.01)
            XCTAssertEqual(check.pauseCount, 0)
            XCTAssertEqual(check.observation, expected, "\(lateGaps) late gaps")
        }
    }

    /// Records on-time callbacks, ending exactly at `end`.
    private func fill(_ check: inout ScrollCheck, from start: Double, to end: Double, period: Double = 1.0 / 60) {
        var time = start
        while time < end - 0.000_001 {
            let next = end - time < 1.5 * period ? end : time + period
            check.recordInterval(from: time, to: next, expectedPeriod: period)
            time = next
        }
    }

    func testCleanCadenceChangeStaysClear() {
        var session = FrameSamplingSession()
        session.start()
        session.toggleScrollCheck(at: 0)
        for frame in 0...600 {
            _ = session.record(at: Double(frame) / 120, scheduledInterval: 1.0 / 120)
        }
        for frame in 1...150 {
            _ = session.record(at: 5 + Double(frame) / 30, scheduledInterval: 1.0 / 30)
        }

        XCTAssertEqual(session.scrollCheck?.observation, .steady)
        XCTAssertEqual(session.scrollCheck?.pauseCount, 0)
        XCTAssertEqual(session.scrollCheck?.lateMillisecondsPerSecond, 0)
    }

    func testCheckCanBeCanceledRerunAndClearedWithSampling() {
        var session = FrameSamplingSession()
        session.toggleScrollCheck(at: 0)
        XCTAssertNil(session.scrollCheck)

        session.start()
        _ = session.record(at: 0, scheduledInterval: 1.0 / 60)
        session.toggleScrollCheck(at: 0)
        _ = session.record(at: 0.1, scheduledInterval: 1.0 / 60)
        XCTAssertEqual(session.scrollCheck?.pauseCount, 1)
        session.toggleScrollCheck(at: 0.2)
        XCTAssertNil(session.scrollCheck)

        session.toggleScrollCheck(at: 1)
        for frame in 0...600 {
            _ = session.record(at: 1 + Double(frame) / 60, scheduledInterval: 1.0 / 60)
        }
        XCTAssertEqual(session.scrollCheck?.observation, .steady)
        session.toggleScrollCheck(at: 11.1)
        XCTAssertNil(session.scrollCheck?.observation)
        XCTAssertEqual(session.scrollCheck?.pauseCount, 0)
        session.stop()
        XCTAssertNil(session.scrollCheck)

        session.start()
        session.toggleScrollCheck(at: 20)
        session.reset()
        XCTAssertNil(session.scrollCheck)
    }
}
