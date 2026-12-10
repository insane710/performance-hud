struct FrameSamplingSession {
    private static let publicationInterval = 0.25

    private var aggregator = MetricsAggregator()
    private var lastPublication: Double?
    private(set) var isRunning = false

    var scrollCheck: ScrollCheck? { aggregator.scrollCheck }

    /// Starts with a fresh baseline. A finished scroll check from before is kept.
    mutating func start() {
        guard !isRunning else { return }
        aggregator.reset(keepingCompletedCheck: true)
        lastPublication = nil
        isRunning = true
    }

    /// Clears timing and cancels a running scroll check. A finished one is kept.
    mutating func stop() {
        guard isRunning else { return }
        isRunning = false
        aggregator.reset(keepingCompletedCheck: true)
        lastPublication = nil
    }

    mutating func reset() {
        aggregator.reset()
        lastPublication = nil
    }

    mutating func toggleScrollCheck(at time: Double, settings: ScrollCheckSettings = .standard) {
        guard isRunning, time.isFinite else { return }
        aggregator.toggleScrollCheck(at: time, settings: settings)
    }

    mutating func noteCheckContext(conditions: ScrollCheck.Conditions, screen: String?) {
        aggregator.noteCheckContext(conditions: conditions, screen: screen)
    }

    mutating func recordStall(_ stall: MainThreadStall) {
        guard isRunning else { return }
        aggregator.recordStall(stall)
    }

    mutating func record(at time: Double, scheduledInterval: Double, isScrolling: Bool = true) -> Bool {
        guard isRunning, time.isFinite else { return false }
        aggregator.record(at: time, scheduledInterval: scheduledInterval, isScrolling: isScrolling)
        if let lastPublication, time - lastPublication < Self.publicationInterval {
            return false
        }
        lastPublication = time
        return true
    }

    func snapshot(maximumRefreshRate: Int, includeGraph: Bool) -> FrameMetrics {
        aggregator.snapshot(maximumRefreshRate: maximumRefreshRate, includeGraph: includeGraph)
    }
}
