import Darwin
import Foundation
import os

/// Watches the main thread from a background thread and captures its stack during a hang.
/// An instance runs once: create a new one after `stop()`.
final class HangWatchdog: Sendable {
    typealias Handler = @MainActor @Sendable (_ duration: Double, _ stack: [UInt]) -> Void

    private struct State {
        var tracker = HangTracker()
        var isStopped = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let mainThread: thread_t
    private let onHang: Handler

    @MainActor
    init(onHang: @escaping Handler) {
        mainThread = pthread_mach_thread_np(pthread_self())
        self.onHang = onHang
    }

    func start() {
        let thread = Thread { self.watch() }
        thread.name = "PerformanceHUD.HangWatchdog"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    func stop() {
        state.withLock { $0.isStopped = true }
    }

    private func watch() {
        while true {
            let time = ThreadBacktrace.now()
            let action: HangTracker.Action? = state.withLock {
                $0.isStopped ? nil : $0.tracker.check(at: time)
            }
            switch action {
            case nil:
                return
            case .wait:
                break
            case .ping(let id):
                DispatchQueue.main.async { self.answer(id) }
            case .capture(let id):
                // Never hold the lock here: the main thread could be suspended while owning it.
                let sample = ThreadBacktrace.sample(mainThread)
                let hang = state.withLock {
                    $0.tracker.finishCapture(id, stack: sample.addresses, suspendedAt: sample.suspendedAt)
                }
                // The main thread recovered while the stack was being saved.
                if let hang { DispatchQueue.main.async { self.deliver(hang) } }
            }
            Thread.sleep(forTimeInterval: HangTracker.checkInterval)
        }
    }

    @MainActor
    private func answer(_ id: Int) {
        let time = ThreadBacktrace.now()
        let hang = state.withLock { $0.tracker.answer(id, at: time) }
        if let hang { deliver(hang) }
    }

    @MainActor
    private func deliver(_ hang: HangTracker.Hang) {
        guard !state.withLock({ $0.isStopped }) else { return }
        onHang(hang.duration, hang.stack)
    }
}
