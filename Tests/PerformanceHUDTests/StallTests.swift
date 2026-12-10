import Darwin
import QuartzCore
import XCTest
@testable import PerformanceHUD

final class StallTrackerTests: XCTestCase {
    func testReportsBusyPeriodsAtLeastTheMinimum() {
        var tracker = StallTracker()
        tracker.begin(at: 1)
        XCTAssertNil(tracker.end(at: 1.024))
        tracker.begin(at: 2)
        // A second begin inside the same busy period does not move its start.
        tracker.begin(at: 2.01)
        XCTAssertEqual(tracker.end(at: 2.025), MainThreadStall(start: 2, end: 2.025, stack: []))
        XCTAssertNil(tracker.end(at: 2.5))
    }

    func testDoesNotCaptureWithoutAThreshold() {
        var tracker = StallTracker()
        tracker.begin(at: 0)
        XCTAssertEqual(tracker.check(at: 1), .wait)
    }

    func testCapturesOnceAtTheThresholdAndAttachesTheStack() {
        var tracker = StallTracker()
        tracker.captureThreshold = 0.075
        tracker.begin(at: 0)
        XCTAssertEqual(tracker.check(at: 0.07), .wait)
        XCTAssertEqual(tracker.check(at: 0.08), .capture(1))
        XCTAssertNil(tracker.finishCapture(1, stack: [42], suspendedAt: 0.081))
        XCTAssertEqual(tracker.check(at: 0.09), .wait)
        XCTAssertEqual(tracker.end(at: 0.2), MainThreadStall(start: 0, end: 0.2, stack: [42]))

        // The next busy period gets its own capture.
        tracker.begin(at: 1)
        XCTAssertEqual(tracker.check(at: 1.08), .capture(2))
    }

    func testKeepsTheStackWhenTheStallEndsWhileItIsSaved() {
        var tracker = capturingTracker()
        // The main thread was sampled at 0.081, then ended the busy period before the save.
        XCTAssertNil(tracker.end(at: 0.09))
        XCTAssertEqual(
            tracker.finishCapture(1, stack: [42], suspendedAt: 0.081),
            MainThreadStall(start: 0, end: 0.09, stack: [42])
        )
        XCTAssertNil(tracker.finishCapture(1, stack: [42], suspendedAt: 0.081))
    }

    func testDropsAStackSampledAfterTheStallEnded() {
        var tracker = capturingTracker()
        XCTAssertNil(tracker.end(at: 0.09))
        XCTAssertEqual(
            tracker.finishCapture(1, stack: [42], suspendedAt: 0.095),
            MainThreadStall(start: 0, end: 0.09, stack: [])
        )
    }

    func testAProcessSuspensionIsNotAStall() {
        var tracker = StallTracker()
        tracker.captureThreshold = 0.075
        tracker.begin(at: 0)
        XCTAssertEqual(tracker.check(at: 0.01), .wait)
        // The watcher did not run for 30 seconds, so neither did the app.
        XCTAssertEqual(tracker.check(at: 30), .wait)
        XCTAssertNil(tracker.end(at: 30.01))

        // A busy period that starts after the gap is measured normally.
        tracker.begin(at: 31)
        XCTAssertEqual(tracker.check(at: 31.08), .capture(2))
    }

    func testABusyPeriodStartingAfterTheGapIsNotTainted() {
        var tracker = StallTracker()
        XCTAssertEqual(tracker.check(at: 0), .wait)
        tracker.begin(at: 29.99)
        XCTAssertEqual(tracker.check(at: 30), .wait)
        XCTAssertEqual(tracker.end(at: 30.1), MainThreadStall(start: 29.99, end: 30.1, stack: []))
    }

    private func capturingTracker() -> StallTracker {
        var tracker = StallTracker()
        tracker.captureThreshold = 0.075
        tracker.begin(at: 0)
        XCTAssertEqual(tracker.check(at: 0.08), .capture(1))
        return tracker
    }
}

final class StallMonitorTests: XCTestCase {
    func testStallClockMatchesTheDisplayLinkClock() {
        // Pauses use CACurrentMediaTime and stalls use ThreadBacktrace.now; matching them needs one clock.
        XCTAssertEqual(ThreadBacktrace.now(), CACurrentMediaTime(), accuracy: 0.001)
    }

    @MainActor
    func testTimesABlockedRunLoopIteration() {
        let reported = expectation(description: "stall reported")
        reported.assertForOverFulfill = false
        var stalls: [MainThreadStall] = []
        let monitor = StallMonitor { stall in
            stalls.append(stall)
            if stall.duration >= 0.2 { reported.fulfill() }
        }
        monitor.start()
        defer { monitor.stop() }
        DispatchQueue.main.async { blockMainThreadForStallTest(0.2) }
        wait(for: [reported], timeout: 5)
        let stall = try? XCTUnwrap(stalls.first { $0.duration >= 0.2 })
        XCTAssertLessThan(stall?.duration ?? 1, 0.3)
        XCTAssertEqual(stall?.stack, [])
    }

    #if arch(arm64)
    @MainActor
    func testCapturesTheFunctionBlockingTheMainThread() {
        let reported = expectation(description: "stall with stack reported")
        reported.assertForOverFulfill = false
        let monitor = StallMonitor { stall in
            let lines = ThreadBacktrace.describe(stall.stack)
            guard lines.contains(where: { $0.contains("blockMainThreadForStallTest") }) else { return }
            XCTAssertGreaterThanOrEqual(stall.duration, 0.15)
            reported.fulfill()
        }
        monitor.setCaptureThreshold(0.075)
        monitor.start()
        defer { monitor.stop() }
        DispatchQueue.main.async { blockMainThreadForStallTest(0.15) }
        wait(for: [reported], timeout: 5)
    }
    #endif

    func testDoesNotSuspendTheCallingThread() {
        XCTAssertTrue(ThreadBacktrace.sample(pthread_mach_thread_np(pthread_self())).addresses.isEmpty)
    }

    func testFirstAppFrameSkipsSystemFrames() {
        let frames = [
            frame(0, "/usr/lib/system/libsystem_kernel.dylib"),
            frame(1, "/System/Library/Frameworks/UIKitCore.framework/UIKitCore"),
            frame(2, "/apps/Lab.app/Lab.debug.dylib"),
            frame(3, "/apps/Lab.app/Lab"),
        ]
        XCTAssertEqual(ThreadBacktrace.firstAppFrame(in: frames, appPath: "/apps/Lab.app")?.index, 2)
        // A sibling directory that shares the prefix is not inside the bundle.
        XCTAssertNil(ThreadBacktrace.firstAppFrame(in: [frame(0, "/apps/Lab.appex/Lab")], appPath: "/apps/Lab.app"))
    }

    private func frame(_ index: Int, _ path: String) -> ThreadBacktrace.Frame {
        .init(index: index, address: UInt(index), imagePath: path, imageBase: 0, imageOffset: 0, symbol: "f\(index)")
    }
}

@inline(never)
private func blockMainThreadForStallTest(_ seconds: Double) {
    Thread.sleep(forTimeInterval: seconds)
}
