import XCTest
@testable import PerformanceHUD

final class MetricsAggregatorTests: XCTestCase {
    func testStable60And120HzCadence() {
        for rate in [60.0, 120.0] {
            var aggregator = MetricsAggregator()
            for frame in 0...Int(rate * 12) {
                aggregator.record(at: Double(frame) / rate, scheduledInterval: 1 / rate)
            }
            let metrics = aggregator.snapshot(maximumRefreshRate: 120)
            XCTAssertEqual(metrics.observedCallbackRate ?? 0, rate, accuracy: 0.001)
            XCTAssertEqual(metrics.scheduledCadence ?? 0, rate, accuracy: 0.001)
            XCTAssertEqual(metrics.maximumRefreshRate, 120)
            XCTAssertEqual(metrics.estimatedMissedOpportunities, 0)
            XCTAssertEqual(metrics.worstCallbackInterval ?? 0, 1 / rate, accuracy: 0.000_001)
            XCTAssertEqual(metrics.health, .green)
            XCTAssertEqual(metrics.graph.compactMap { $0 }.count, FrameMetrics.graphBarCount)
        }
    }

    func testJitterDoesNotOverstate60Or120HzCallbackRates() throws {
        for rate in [60.0, 120.0] {
            var aggregator = MetricsAggregator()
            for frame in 0...Int(rate * 2) {
                let deliveryDelay = frame.isMultiple(of: 7) ? 0.002 : 0
                aggregator.record(at: Double(frame) / rate + deliveryDelay, scheduledInterval: 1 / rate)

                // Check both the first short interval and windows crossing jittered callbacks.
                if frame == 1 || frame >= Int(rate) {
                    let metrics = aggregator.snapshot(maximumRefreshRate: 120, includeGraph: false)
                    let observed = try XCTUnwrap(metrics.observedCallbackRate)
                    XCTAssertLessThanOrEqual(observed, rate, "callback \(frame) at \(rate) Hz")
                    XCTAssertGreaterThan(observed, rate - 0.5)
                }
            }
        }
    }

    func testRollingRateCreditsOnlyThePartOfAnIntervalInsideTheWindow() throws {
        var aggregator = MetricsAggregator()
        for frame in 0...40 {
            aggregator.record(at: Double(frame) * 0.03, scheduledInterval: 1.0 / 60)
        }

        let metrics = aggregator.snapshot(maximumRefreshRate: 60)
        XCTAssertEqual(try XCTUnwrap(metrics.observedCallbackRate), 1 / 0.03, accuracy: 0.001)
    }

    func testProMotionDownshiftRetainsFasterCallbacksInTheRollingWindow() throws {
        var aggregator = MetricsAggregator()
        for frame in 0...120 {
            aggregator.record(at: Double(frame) / 120, scheduledInterval: 1.0 / 120)
        }
        for frame in 1...30 {
            aggregator.record(at: 1 + Double(frame) / 60, scheduledInterval: 1.0 / 60)
        }

        let metrics = aggregator.snapshot(maximumRefreshRate: 120)
        XCTAssertEqual(try XCTUnwrap(metrics.observedCallbackRate), 90, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(metrics.scheduledCadence), 60, accuracy: 0.001)
    }

    func testUnknownCadenceUsesScreenMaximumAsRateCeiling() throws {
        var aggregator = MetricsAggregator()
        aggregator.record(at: 0, scheduledInterval: .nan)
        aggregator.record(at: 0.01, scheduledInterval: .nan)

        XCTAssertEqual(aggregator.snapshot(maximumRefreshRate: 60).observedCallbackRate, 60)
        let fasterScreen = aggregator.snapshot(maximumRefreshRate: 120)
        XCTAssertEqual(try XCTUnwrap(fasterScreen.observedCallbackRate), 100, accuracy: 0.001)
    }

    func testObservedRateAndMissedCallbackEstimation() {
        var aggregator = MetricsAggregator()
        for frame in [0, 1, 2, 5, 6] {
            aggregator.record(at: Double(frame) / 60, scheduledInterval: 1.0 / 60)
        }
        let metrics = aggregator.snapshot(maximumRefreshRate: 60)
        XCTAssertEqual(metrics.observedCallbackRate ?? 0, 40, accuracy: 0.001)
        XCTAssertEqual(metrics.scheduledCadence ?? 0, 60, accuracy: 0.001)
        XCTAssertEqual(metrics.estimatedMissedOpportunities, 2)
        XCTAssertEqual(metrics.worstCallbackInterval ?? 0, 0.05, accuracy: 0.001)
        XCTAssertEqual(metrics.health, .orange)
        XCTAssertEqual(metrics.recentSevereHitch ?? 0, 0.05, accuracy: 0.001)
    }

    func testIntentionalDownshiftAndUpshift() {
        var aggregator = MetricsAggregator()
        let periods = [1.0 / 120, 1.0 / 60, 1.0 / 24, 1.0 / 120]
        var time = 0.0
        aggregator.record(at: time, scheduledInterval: periods[0])
        for (index, period) in periods.enumerated() {
            for frame in 0..<8 {
                time += frame == 0 && index > 0 ? max(period, periods[index - 1]) : period
                aggregator.record(at: time, scheduledInterval: period)
            }
            let metrics = aggregator.snapshot(maximumRefreshRate: 120)
            XCTAssertEqual(metrics.estimatedMissedOpportunities, 0)
            XCTAssertEqual(metrics.scheduledCadence ?? 0, 1 / period, accuracy: 0.001)
            XCTAssertEqual(metrics.health, .green)
            XCTAssertNil(metrics.recentSevereHitch)
        }
    }

    func testStableLowCadenceIsNotASevereHitch() {
        var aggregator = MetricsAggregator()
        aggregator.record(at: 0, scheduledInterval: 0.1)
        aggregator.record(at: 0.1, scheduledInterval: 0.1)
        let metrics = aggregator.snapshot(maximumRefreshRate: 120)
        XCTAssertEqual(metrics.health, .green)
        XCTAssertEqual(metrics.estimatedMissedOpportunities, 0)
        XCTAssertNil(metrics.recentSevereHitch)
    }

    func testLongGapShowsOnRecoveryAndSevereIndicatorExpires() {
        var aggregator = MetricsAggregator()
        aggregator.record(at: 0, scheduledInterval: 1.0 / 60)
        aggregator.record(at: 2, scheduledInterval: 1.0 / 60)
        let recovery = aggregator.snapshot(maximumRefreshRate: 60)
        XCTAssertEqual(recovery.observedCallbackRate, 0.5)
        XCTAssertEqual(recovery.estimatedMissedOpportunities, 119)
        XCTAssertEqual(recovery.worstCallbackInterval, 2)
        XCTAssertEqual(recovery.recentSevereHitch, 2)
        XCTAssertEqual(recovery.graph.last!, .init(interval: 2, health: .red))

        for frame in 1..<150 {
            aggregator.record(at: 2 + Double(frame) / 60, scheduledInterval: 1.0 / 60)
        }
        XCTAssertEqual(aggregator.snapshot(maximumRefreshRate: 60).recentSevereHitch, 2)
        aggregator.record(at: 4.5, scheduledInterval: 1.0 / 60)
        let expired = aggregator.snapshot(maximumRefreshRate: 60)
        XCTAssertNil(expired.recentSevereHitch)
        XCTAssertEqual(expired.worstCallbackInterval, 2)
    }

    func testRollingHistoryDropsIntervalsAtTenSecondBoundary() {
        var aggregator = MetricsAggregator()
        aggregator.record(at: 0, scheduledInterval: 0.01)
        aggregator.record(at: 0.1, scheduledInterval: 0.01)
        for frame in 11..<1_010 {
            aggregator.record(at: Double(frame) / 100, scheduledInterval: 0.01)
        }
        let before = aggregator.snapshot(maximumRefreshRate: 120)
        XCTAssertEqual(before.estimatedMissedOpportunities, 9)
        XCTAssertEqual(before.worstCallbackInterval, 0.1)
        XCTAssertEqual(before.graph.first!, .init(interval: 0.1, health: .red))

        aggregator.record(at: 10.1, scheduledInterval: 0.01)
        let after = aggregator.snapshot(maximumRefreshRate: 120)
        XCTAssertEqual(after.estimatedMissedOpportunities, 0)
        XCTAssertEqual(after.worstCallbackInterval ?? 0, 0.01, accuracy: 0.000_001)
        XCTAssertEqual(after.observedCallbackRate ?? 0, 100, accuracy: 0.001)
    }

    func testUnknownCadenceAndOutOfOrderTimestamps() {
        var aggregator = MetricsAggregator()
        aggregator.record(at: 1, scheduledInterval: .nan)
        aggregator.record(at: 0.9, scheduledInterval: 0.01)
        aggregator.record(at: 1, scheduledInterval: 0.01)
        aggregator.record(at: 1.1, scheduledInterval: 0)
        let metrics = aggregator.snapshot(maximumRefreshRate: 60)
        XCTAssertEqual(metrics.observedCallbackRate ?? 0, 10, accuracy: 0.001)
        XCTAssertNil(metrics.scheduledCadence)
        XCTAssertNil(metrics.health)
        XCTAssertEqual(metrics.estimatedMissedOpportunities, 0)
    }

    func testLateTimeCoversTheRollingTenSecondsAndAgesOut() throws {
        var aggregator = MetricsAggregator()
        aggregator.record(at: 0, scheduledInterval: 0.01)
        aggregator.record(at: 0.21, scheduledInterval: 0.01)
        for frame in 22...1_000 {
            aggregator.record(at: Double(frame) / 100, scheduledInterval: 0.01)
        }
        // 200 ms late in ten seconds.
        let full = aggregator.snapshot(maximumRefreshRate: 120)
        XCTAssertEqual(try XCTUnwrap(full.lateMillisecondsPerSecond), 20, accuracy: 0.001)

        for frame in 1_001...1_021 {
            aggregator.record(at: Double(frame) / 100, scheduledInterval: 0.01)
        }
        let aged = aggregator.snapshot(maximumRefreshRate: 120)
        XCTAssertEqual(try XCTUnwrap(aged.lateMillisecondsPerSecond), 0, accuracy: 0.001)
    }

    func testLateTimeNeedsAKnownCadence() {
        var aggregator = MetricsAggregator()
        aggregator.record(at: 0, scheduledInterval: .nan)
        aggregator.record(at: 1, scheduledInterval: .nan)
        XCTAssertNil(aggregator.snapshot(maximumRefreshRate: 60).lateMillisecondsPerSecond)
    }

    func testHealthBoundaries() {
        XCTAssertEqual(FrameHealth(achievement: 1.1), .green)
        XCTAssertEqual(FrameHealth(achievement: 0.95), .green)
        XCTAssertEqual(FrameHealth(achievement: 0.949), .yellow)
        XCTAssertEqual(FrameHealth(achievement: 0.80), .yellow)
        XCTAssertEqual(FrameHealth(achievement: 0.799), .orange)
        XCTAssertEqual(FrameHealth(achievement: 0.60), .orange)
        XCTAssertEqual(FrameHealth(achievement: 0.599), .red)
        XCTAssertEqual(FrameHealth(missedFrames: -1), .green)
        XCTAssertEqual(FrameHealth(missedFrames: 0), .green)
        XCTAssertEqual(FrameHealth(missedFrames: 1), .yellow)
        XCTAssertEqual(FrameHealth(missedFrames: 2), .orange)
        XCTAssertEqual(FrameHealth(missedFrames: 3), .red)
    }

    func testGraphGradesIntervalsByMissedFramesAt120Hz() {
        let period = 1.0 / 120
        func health(forIntervalOf frames: Double) -> FrameHealth? {
            var aggregator = MetricsAggregator()
            aggregator.record(at: 0, scheduledInterval: period)
            aggregator.record(at: frames * period, scheduledInterval: period)
            return aggregator.snapshot(maximumRefreshRate: 120).graph.last??.health
        }
        // A callback running a few milliseconds late is not a missed frame.
        XCTAssertEqual(health(forIntervalOf: 1.4), .green)
        XCTAssertEqual(health(forIntervalOf: 2), .yellow)
        XCTAssertEqual(health(forIntervalOf: 3), .orange)
        XCTAssertEqual(health(forIntervalOf: 4), .red)
    }
}
