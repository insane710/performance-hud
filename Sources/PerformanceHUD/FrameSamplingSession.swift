struct FrameSamplingSession {
    private static let publicationInterval = 0.25

    private var aggregator = MetricsAggregator()
    private var lastPublication: Double?
    private(set) var isRunning = false

    var scrollCheck: ScrollCheck? { aggregator.scrollCheck }

    mutating func start() {
        guard !isRunning else { return }
        reset()
        isRunning = true
    }

    mutating func stop() {
        guard isRunning else { return }
        isRunning = false
        reset()
    }

    mutating func reset() {
        aggregator.reset()
        lastPublication = nil
    }

    mutating func toggleScrollCheck(at time: Double) {
        guard isRunning, time.isFinite else { return }
        aggregator.toggleScrollCheck(at: time)
    }

    mutating func record(at time: Double, scheduledInterval: Double) -> Bool {
        guard isRunning, time.isFinite else { return false }
        aggregator.record(at: time, scheduledInterval: scheduledInterval)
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
