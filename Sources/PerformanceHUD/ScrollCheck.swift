struct ScrollCheck: Sendable {
    enum Observation: Equatable, Sendable {
        case uneven, occasionalPauses, steady, insufficientData
    }

    static let duration = 10.0
    /// Sustained lateness that reads as uneven even when no single gap is a pause. A local
    /// screening threshold, to be tuned on devices.
    private static let unevenLateMillisecondsPerSecond = 50.0
    private static let timingTolerance = 0.000_001

    private let startedAt: Double
    private var hasSamples = false
    private(set) var elapsed = 0.0
    private(set) var pauseCount = 0
    private(set) var longestPause = 0.0
    private var scheduledTime = 0.0
    private var scheduledCallbacks = 0.0
    private var deliveredCallbacks = 0.0
    private var lateTime = 0.0

    init(startedAt: Double) {
        self.startedAt = startedAt
    }

    var isComplete: Bool { elapsed >= Self.duration }

    /// Estimated milliseconds of late callback delivery per second of time with a known cadence.
    /// This is derived from callback arrival, not from presented frames.
    var lateMillisecondsPerSecond: Double? {
        scheduledTime > 0 ? lateTime * 1_000 / scheduledTime : nil
    }

    /// Fraction of scheduled callbacks delivered when known cadence covers at least half the
    /// check and delivery falls into the live HUD's orange or red range.
    var lowCallbackAchievement: Double? {
        guard scheduledTime + Self.timingTolerance >= Self.duration / 2 else { return nil }
        let achievement = deliveredCallbacks / scheduledCallbacks
        return FrameHealth(achievement: achievement + Self.timingTolerance) >= .orange ? achievement : nil
    }

    var observation: Observation? {
        guard isComplete else { return nil }
        guard hasSamples else { return .insufficientData }
        let hasHighLateTime = (lateMillisecondsPerSecond ?? 0) + Self.timingTolerance
            >= Self.unevenLateMillisecondsPerSecond
        if pauseCount >= 3 || longestPause + Self.timingTolerance >= 0.150
            || hasHighLateTime || lowCallbackAchievement != nil {
            return .uneven
        }
        return pauseCount > 0 ? .occasionalPauses : .steady
    }

    mutating func recordInterval(from start: Double, to end: Double, expectedPeriod: Double?) {
        guard !isComplete, end > startedAt else { return }
        elapsed = min(end - startedAt, Self.duration)
        let overlap = min(end, startedAt + Self.duration) - max(start, startedAt)
        guard overlap > 0 else { return }
        hasSamples = true

        if let expectedPeriod {
            scheduledTime += overlap
            scheduledCallbacks += overlap / expectedPeriod
            deliveredCallbacks += overlap / (end - start)
            lateTime += LateDelivery.seconds(
                from: start, to: end, expectedPeriod: expectedPeriod,
                windowStart: startedAt, windowEnd: startedAt + Self.duration
            )
        }

        // At slower cadences, two scheduled intervals can already exceed 33 ms.
        let threshold = expectedPeriod.map { max(0.033, 2 * $0) } ?? 0.050
        guard overlap + Self.timingTolerance >= threshold else { return }
        pauseCount += 1
        longestPause = max(longestPause, overlap)
    }
}
