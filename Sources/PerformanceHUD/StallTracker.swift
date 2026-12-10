/// A period in which the main run loop was busy without going to sleep, in monotonic seconds.
struct MainThreadStall: Equatable, Sendable {
    let start: Double
    let end: Double
    /// Return addresses read while the stall was running, innermost first. Empty when no stack
    /// was requested or the sample could not be tied to this stall.
    let stack: [UInt]

    var duration: Double { end - start }
}

/// Times main run-loop busy periods and decides when to sample the main thread's stack. The
/// caller supplies monotonic times in seconds, observes the run loop, and does the sampling.
///
/// A busy period starts when the run loop wakes up or is entered, and ends when it is about to
/// sleep or exits. A run loop that never sleeps counts as one long busy period.
struct StallTracker {
    enum Action: Equatable {
        case wait
        /// The busy period with this id has reached the capture threshold. Sample the main thread.
        case capture(UInt64)
    }

    /// Shorter busy periods are not reported. A pause is at least 33 ms, and the work behind it
    /// can be shorter than the pause by up to one frame.
    static let minimumDuration = 0.025
    /// If the watcher itself does not run for this long, the process was probably suspended
    /// (debugger or system), so a busy period spanning the gap says nothing about the app.
    static let suspensionGap = 0.200
    private static let timingTolerance = 0.000_001

    /// How long a busy period must run before its stack is sampled. `nil` disables sampling.
    var captureThreshold: Double?

    private var busy: (id: UInt64, start: Double)?
    private var nextID: UInt64 = 0
    private var isTainted = false
    private var lastCheck: Double?
    /// The sample requested for one busy period. `stack` is set once the sample is saved.
    private var capture: (id: UInt64, stack: [UInt]?)?
    /// A busy period that ended while its sample was still being saved.
    private var awaitingCapture: (id: UInt64, stall: MainThreadStall)?

    // MARK: Main thread

    /// The run loop woke up or was entered. Has no effect while a busy period is already open.
    mutating func begin(at time: Double) {
        guard busy == nil else { return }
        nextID &+= 1
        busy = (nextID, time)
        isTainted = false
    }

    /// The run loop is about to sleep or exit. Returns the busy period if it is long enough to
    /// report and its stack is settled.
    mutating func end(at time: Double) -> MainThreadStall? {
        guard let busy else { return nil }
        self.busy = nil
        let isReportable = !isTainted && time - busy.start + Self.timingTolerance >= Self.minimumDuration
        guard let capture, capture.id == busy.id else {
            return isReportable ? MainThreadStall(start: busy.start, end: time, stack: []) : nil
        }
        guard isReportable else {
            self.capture = nil
            return nil
        }
        guard let stack = capture.stack else {
            // The watcher is still saving the sample. It delivers the stall when it finishes.
            awaitingCapture = (busy.id, MainThreadStall(start: busy.start, end: time, stack: []))
            return nil
        }
        self.capture = nil
        return MainThreadStall(start: busy.start, end: time, stack: stack)
    }

    // MARK: Watcher thread

    mutating func check(at time: Double) -> Action {
        if let lastCheck, time - lastCheck > Self.suspensionGap, let busy, busy.start < lastCheck {
            isTainted = true
        }
        lastCheck = time
        guard let captureThreshold, let busy, !isTainted, capture?.id != busy.id,
              time - busy.start + Self.timingTolerance >= captureThreshold else { return .wait }
        capture = (busy.id, nil)
        return .capture(busy.id)
    }

    /// Records the outcome of a `.capture` action. `suspendedAt` is when the main thread was
    /// stopped to read it. Returns the stall if its busy period already ended.
    mutating func finishCapture(_ id: UInt64, stack: [UInt], suspendedAt: Double) -> MainThreadStall? {
        if let awaitingCapture, awaitingCapture.id == id {
            self.awaitingCapture = nil
            if capture?.id == id { capture = nil }
            let stall = awaitingCapture.stall
            // A stack read after the busy period ended shows the wrong code.
            return MainThreadStall(start: stall.start, end: stall.end, stack: suspendedAt <= stall.end ? stack : [])
        }
        guard let capture, capture.id == id else { return nil }
        // The busy period was still open while the thread was suspended, so the stack is its own.
        self.capture = (id, stack)
        return nil
    }
}
