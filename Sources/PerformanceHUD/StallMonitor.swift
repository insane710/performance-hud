import Darwin
import Foundation
import os

/// Times main run-loop busy periods with run-loop observers, and can sample the main thread's
/// stack while a long one is still running. An instance runs once: create a new one after `stop()`.
@MainActor
final class StallMonitor {
    typealias Handler = @MainActor @Sendable (MainThreadStall) -> Void

    /// How often the watcher thread looks at the open busy period. A stack is sampled at most this
    /// long after a busy period crosses the capture threshold.
    nonisolated static let checkInterval = 0.010
    /// Sampling suspends the main thread, so very short thresholds are not allowed.
    nonisolated static let minimumCaptureThreshold = 0.033

    private let core: Core
    private var observers: [CFRunLoopObserver] = []
    private var isStarted = false

    init(onStall: @escaping Handler) {
        core = Core(mainThread: pthread_mach_thread_np(pthread_self()), onStall: onStall)
    }

    /// Busy periods at least this long get a stack. `nil` turns sampling off.
    func setCaptureThreshold(_ threshold: Double?) {
        let threshold = threshold.map { max($0, Self.minimumCaptureThreshold) }
        core.state.withLock { $0.tracker.captureThreshold = threshold }
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        let core = core
        // The begin observer runs before every other observer, and the end observer after every
        // other one, so the busy period includes Core Animation's commit before the run loop sleeps.
        let beginActivities: CFRunLoopActivity = [.entry, .beforeTimers, .beforeSources, .afterWaiting]
        let begin = CFRunLoopObserverCreateWithHandler(nil, beginActivities.rawValue, true, CFIndex.min) { _, _ in
            core.begin(at: ThreadBacktrace.now())
        }
        let endActivities: CFRunLoopActivity = [.beforeWaiting, .exit]
        let end = CFRunLoopObserverCreateWithHandler(nil, endActivities.rawValue, true, CFIndex.max) { _, _ in
            core.end(at: ThreadBacktrace.now())
        }
        for observer in [begin, end].compactMap({ $0 }) {
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            observers.append(observer)
        }

        let thread = Thread { core.watch() }
        thread.name = "PerformanceHUD.StallMonitor"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    func stop() {
        for observer in observers {
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
            CFRunLoopObserverInvalidate(observer)
        }
        observers.removeAll()
        core.state.withLock { $0.isStopped = true }
    }

    private final class Core: Sendable {
        struct State {
            var tracker = StallTracker()
            var isStopped = false
        }

        let state = OSAllocatedUnfairLock(initialState: State())
        private let mainThread: thread_t
        private let onStall: Handler

        init(mainThread: thread_t, onStall: @escaping Handler) {
            self.mainThread = mainThread
            self.onStall = onStall
        }

        /// Main thread. Takes the lock briefly and does not allocate.
        func begin(at time: Double) {
            state.withLock { state in
                if !state.isStopped { state.tracker.begin(at: time) }
            }
        }

        /// Main thread. This runs after Core Animation's commit, so the stall is handed over on the
        /// next run-loop pass, where any UI it changes is committed normally.
        func end(at time: Double) {
            let stall = state.withLock { $0.isStopped ? nil : $0.tracker.end(at: time) }
            guard let stall else { return }
            DispatchQueue.main.async { self.deliver(stall) }
        }

        func watch() {
            while true {
                let time = ThreadBacktrace.now()
                let action: StallTracker.Action? = state.withLock {
                    $0.isStopped ? nil : $0.tracker.check(at: time)
                }
                switch action {
                case nil:
                    return
                case .wait:
                    break
                case .capture(let id):
                    // Never hold the lock here: the main thread could be suspended while owning it.
                    let sample = ThreadBacktrace.sample(mainThread)
                    let stall = state.withLock {
                        $0.tracker.finishCapture(id, stack: sample.addresses, suspendedAt: sample.suspendedAt)
                    }
                    // The busy period ended while the stack was being saved.
                    if let stall { DispatchQueue.main.async { self.deliver(stall) } }
                }
                Thread.sleep(forTimeInterval: StallMonitor.checkInterval)
            }
        }

        @MainActor
        private func deliver(_ stall: MainThreadStall) {
            guard !state.withLock({ $0.isStopped }) else { return }
            onStall(stall)
        }
    }
}
