import XCTest
@testable import PerformanceHUD

final class SamplingAndStorageTests: XCTestCase {
    func testRingBufferWrapAndReset() {
        var buffer = RingBuffer<Int>(capacity: 3)
        for element in 1...5 { buffer.append(element) }
        XCTAssertEqual(buffer.count, 3)
        XCTAssertEqual((0..<buffer.count).map { buffer[$0] }, [3, 4, 5])

        buffer.removeAll()
        XCTAssertEqual(buffer.count, 0)
        XCTAssertEqual(buffer.capacity, 3)
        buffer.append(6)
        XCTAssertEqual(buffer[0], 6)
    }

    func testRingBufferCapacityOne() {
        var buffer = RingBuffer<Int>(capacity: 1)
        buffer.append(1)
        buffer.append(2)
        XCTAssertEqual(buffer.count, 1)
        XCTAssertEqual(buffer[0], 2)
    }

    func testLifecycleAndResetDiscardOldTiming() {
        var session = FrameSamplingSession()
        XCTAssertFalse(session.record(at: 0, scheduledInterval: 0.01))
        session.start()
        XCTAssertTrue(session.record(at: 1, scheduledInterval: 0.01))
        session.start()
        XCTAssertFalse(session.record(at: 1.1, scheduledInterval: 0.01))
        XCTAssertEqual(session.snapshot(maximumRefreshRate: 120, includeGraph: false)
            .estimatedMissedOpportunities, 9)

        session.stop()
        XCTAssertFalse(session.isRunning)
        XCTAssertFalse(session.record(at: 50, scheduledInterval: 0.01))
        XCTAssertEqual(session.snapshot(maximumRefreshRate: 120, includeGraph: true),
                       .empty(maximumRefreshRate: 120))

        session.start()
        XCTAssertTrue(session.record(at: 100, scheduledInterval: 0.01))
        XCTAssertNil(session.snapshot(maximumRefreshRate: 120, includeGraph: true).worstCallbackInterval)
        XCTAssertFalse(session.record(at: 100.1, scheduledInterval: 0.01))

        session.reset()
        XCTAssertTrue(session.isRunning)
        XCTAssertTrue(session.record(at: 100.2, scheduledInterval: 0.01))
        let fresh = session.snapshot(maximumRefreshRate: 120, includeGraph: false)
        XCTAssertNil(fresh.observedCallbackRate)
        XCTAssertNil(fresh.recentSevereHitch)
        XCTAssertEqual(fresh.estimatedMissedOpportunities, 0)
        XCTAssertTrue(fresh.graph.isEmpty)
    }

    func testSamplesEveryCallbackButPublishesAtMostFourTimesPerSecond() {
        var session = FrameSamplingSession()
        session.start()
        var publicationTimes: [Double] = []
        for frame in 0...60 {
            let time = Double(frame) / 60
            if session.record(at: time, scheduledInterval: 1.0 / 60) {
                publicationTimes.append(time)
            }
        }
        XCTAssertEqual(publicationTimes, [0, 0.25, 0.5, 0.75, 1])
        let metrics = session.snapshot(maximumRefreshRate: 60, includeGraph: true)
        XCTAssertEqual(metrics.observedCallbackRate ?? 0, 60, accuracy: 0.001)
    }
}
