/// Decides when the main thread is hung. The caller supplies monotonic times in seconds and
/// does the pinging and stack capture.
struct HangTracker {
    enum Action: Equatable {
        case wait
        /// Ask the main thread to answer this ping.
        case ping(Int)
        /// The ping is overdue, so record what the main thread is running.
        case capture(Int)
    }

    struct Hang: Equatable {
        let duration: Double
        /// Empty if no stack was read while the main thread was still hung.
        let stack: [UInt]
    }

    static let threshold = 0.250
    static let checkInterval = 0.050
    /// If the watcher itself stops running for this long, the whole process was probably
    /// suspended (background or debugger), so the wait says nothing about the main thread.
    private static let suspensionGap = 0.200

    private var pending: (id: Int, sentAt: Double)?
    private var nextID = 0
    private var requestedCapture = false
    private var isCapturing = false
    private var captured: (stack: [UInt], suspendedAt: Double)?
    /// A hang that ended while its stack was still being saved.
    private var recovered: (id: Int, duration: Double, time: Double)?
    private var lastCheck: Double?

    mutating func check(at time: Double) -> Action {
        if let lastCheck, time - lastCheck > Self.suspensionGap { pending = nil }
        lastCheck = time

        guard let pending else {
            nextID += 1
            self.pending = (nextID, time)
            requestedCapture = false
            isCapturing = false
            captured = nil
            recovered = nil
            return .ping(nextID)
        }
        guard !requestedCapture, time - pending.sentAt >= Self.threshold else { return .wait }
        requestedCapture = true
        isCapturing = true
        return .capture(pending.id)
    }

    /// Records the outcome of a `.capture` action. `suspendedAt` is when the main thread was
    /// stopped to read it. Returns the hang if the main thread has already recovered.
    mutating func finishCapture(_ id: Int, stack: [UInt], suspendedAt: Double) -> Hang? {
        if let recovered, recovered.id == id {
            self.recovered = nil
            isCapturing = false
            return Hang(duration: recovered.duration, stack: suspendedAt <= recovered.time ? stack : [])
        }
        if pending?.id == id {
            isCapturing = false
            captured = (stack, suspendedAt)
        }
        return nil
    }

    /// Returns the hang if answering this ping ends one and no capture is still in progress.
    mutating func answer(_ id: Int, at time: Double) -> Hang? {
        guard let pending, pending.id == id else { return nil }
        self.pending = nil
        if let lastCheck, time - lastCheck > Self.suspensionGap { return nil }
        let duration = time - pending.sentAt
        guard duration >= Self.threshold else { return nil }
        if isCapturing {
            recovered = (id, duration, time)
            return nil
        }
        // A stack read after the main thread answered shows the wrong code.
        let stack = captured.flatMap { $0.suspendedAt <= time ? $0.stack : nil } ?? []
        return Hang(duration: duration, stack: stack)
    }
}
