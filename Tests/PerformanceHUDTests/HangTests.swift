import Darwin
import XCTest
@testable import PerformanceHUD

final class HangTrackerTests: XCTestCase {
    func testPingsCapturesOnceAndReportsAnOverduePing() throws {
        var tracker = HangTracker()
        XCTAssertEqual(tracker.check(at: 0), .ping(1))
        for step in 1...4 {
            XCTAssertEqual(tracker.check(at: Double(step) * 0.05), .wait)
        }
        XCTAssertEqual(tracker.check(at: 0.25), .capture(1))
        XCTAssertEqual(tracker.check(at: 0.30), .wait)
        XCTAssertNil(tracker.finishCapture(1, stack: [42], suspendedAt: 0.26))
        let hang = try XCTUnwrap(tracker.answer(1, at: 0.32))
        XCTAssertEqual(hang.duration, 0.32, accuracy: 0.000_001)
        XCTAssertEqual(hang.stack, [42])
        XCTAssertNil(tracker.answer(1, at: 0.33))
        XCTAssertEqual(tracker.check(at: 0.35), .ping(2))
    }

    func testPromptAnswerIsNotAHang() {
        var tracker = HangTracker()
        XCTAssertEqual(tracker.check(at: 0), .ping(1))
        XCTAssertNil(tracker.answer(1, at: 0.1))
    }

    func testKeepsTheStackWhenRecoveryBeatsTheSave() {
        var tracker = overdueTracker()
        // The main thread answers after it was sampled but before the sample is saved.
        XCTAssertNil(tracker.answer(1, at: 0.27))
        XCTAssertEqual(
            tracker.finishCapture(1, stack: [42], suspendedAt: 0.26),
            .init(duration: 0.27, stack: [42])
        )
        XCTAssertNil(tracker.finishCapture(1, stack: [42], suspendedAt: 0.26))
    }

    func testDropsAStackSampledAfterRecovery() {
        var early = overdueTracker()
        XCTAssertNil(early.answer(1, at: 0.27))
        XCTAssertEqual(early.finishCapture(1, stack: [42], suspendedAt: 0.28), .init(duration: 0.27, stack: []))

        var saved = overdueTracker()
        XCTAssertNil(saved.finishCapture(1, stack: [42], suspendedAt: 0.28))
        XCTAssertEqual(saved.answer(1, at: 0.27), .init(duration: 0.27, stack: []))
    }

    private func overdueTracker() -> HangTracker {
        var tracker = HangTracker()
        XCTAssertEqual(tracker.check(at: 0), .ping(1))
        for step in 1...4 { XCTAssertEqual(tracker.check(at: Double(step) * 0.05), .wait) }
        XCTAssertEqual(tracker.check(at: 0.25), .capture(1))
        return tracker
    }

    func testSuspendedProcessIsNotAHang() {
        var tracker = HangTracker()
        XCTAssertEqual(tracker.check(at: 0), .ping(1))
        // The watcher did not run either, so the old ping is abandoned.
        XCTAssertEqual(tracker.check(at: 30), .ping(2))
        XCTAssertNil(tracker.answer(1, at: 30.01))
        // The main thread can also answer before the watcher wakes up.
        XCTAssertNil(tracker.answer(2, at: 60))
    }
}

final class HangCaptureTests: XCTestCase {
    #if arch(arm64)
    @MainActor
    func testWatchdogCapturesTheFunctionBlockingTheMainThread() {
        let reported = expectation(description: "hang reported")
        reported.assertForOverFulfill = false
        let watchdog = HangWatchdog { duration, stack in
            let lines = ThreadBacktrace.describe(stack)
            guard lines.contains(where: { $0.contains("blockMainThreadForHangTest") }) else { return }
            XCTAssertGreaterThanOrEqual(duration, HangTracker.threshold)
            reported.fulfill()
        }
        watchdog.start()
        defer { watchdog.stop() }
        DispatchQueue.main.async { blockMainThreadForHangTest() }
        wait(for: [reported], timeout: 5)
    }
    #endif

    func testDoesNotSuspendTheCallingThread() {
        XCTAssertTrue(ThreadBacktrace.sample(pthread_mach_thread_np(pthread_self())).addresses.isEmpty)
    }
}

@inline(never)
private func blockMainThreadForHangTest() {
    Thread.sleep(forTimeInterval: 0.6)
}
