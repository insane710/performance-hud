enum FrameHealth: Int, Sendable, Comparable {
    case green, yellow, orange, red

    init(achievement: Double) {
        switch achievement {
        case 0.95...: self = .green
        case 0.80...: self = .yellow
        case 0.60...: self = .orange
        default: self = .red
        }
    }

    /// Grades one callback interval by the refresh opportunities it skipped, the way frame hitches
    /// are graded: one missed frame is yellow, two orange, three or more red.
    init(missedFrames: Int) {
        switch missedFrames {
        case ...0: self = .green
        case 1: self = .yellow
        case 2: self = .orange
        default: self = .red
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

struct FrameMetrics: Equatable, Sendable {
    struct GraphBar: Equatable, Sendable {
        let interval: Double
        let health: FrameHealth
    }

    static let historyDuration = 10.0
    static let graphBarCount = 40

    let observedCallbackRate: Double?
    let scheduledCadence: Double?
    let maximumRefreshRate: Int
    let health: FrameHealth?
    let estimatedMissedOpportunities: Int
    let worstCallbackInterval: Double?
    let recentSevereHitch: Double?
    /// Estimated late callback time over the history window, from time with a known cadence.
    let lateMillisecondsPerSecond: Double?
    let graph: [GraphBar?]

    static func empty(maximumRefreshRate: Int) -> Self {
        Self(
            observedCallbackRate: nil, scheduledCadence: nil, maximumRefreshRate: maximumRefreshRate,
            health: nil, estimatedMissedOpportunities: 0, worstCallbackInterval: nil,
            recentSevereHitch: nil, lateMillisecondsPerSecond: nil, graph: []
        )
    }
}
