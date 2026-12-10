struct ScrollCheck: Sendable {
    enum Observation: Equatable, Sendable {
        case uneven, occasionalPauses, steady, insufficientData
    }

    /// A callback gap long enough to count as a pause, clipped to the check.
    struct Pause: Equatable, Sendable {
        let start: Double
        let end: Double

        var duration: Double { end - start }
    }

    /// A pause and the main-thread stall that explains it, if one does.
    struct PauseReport: Equatable, Sendable {
        let pause: Pause
        /// Seconds from the start of the check to the start of the pause.
        let offset: Double
        let stall: MainThreadStall?
    }

    /// Conditions that make a result hard to compare with others. Each is the worst seen
    /// during the check.
    struct Conditions: Equatable, Sendable {
        var isLowPowerModeEnabled = false
        /// `ProcessInfo.ThermalState.rawValue`: 0 nominal, 1 fair, 2 serious, 3 critical.
        var thermalState = 0
        var isDebuggerAttached = false

        mutating func merge(_ other: Conditions) {
            isLowPowerModeEnabled = isLowPowerModeEnabled || other.isLowPowerModeEnabled
            thermalState = max(thermalState, other.thermalState)
            isDebuggerAttached = isDebuggerAttached || other.isDebuggerAttached
        }
    }

    /// Without enough scrolling, a check gives up after this many times its duration.
    static let wallClockLimitFactor = 3.0
    private static let timingTolerance = 0.000_001

    let settings: ScrollCheckSettings
    let startedAt: Double
    /// The wall-clock time the check finished, if it has.
    private(set) var endedAt: Double?
    /// Measured seconds: scrolling time, or wall-clock time when the settings count everything.
    private(set) var elapsed = 0.0
    private(set) var pauseCount = 0
    private(set) var longestPause = 0.0
    private(set) var conditions = Conditions()
    /// The screens the check ran on, in order, from the host app or the top view controller.
    private(set) var screens: [String] = []
    private var scheduledTime = 0.0
    private var scheduledCallbacks = 0.0
    private var deliveredCallbacks = 0.0
    private var lateTime = 0.0
    private var pauses: RingBuffer<Pause>
    private var stalls: RingBuffer<MainThreadStall>

    init(startedAt: Double, settings: ScrollCheckSettings = .standard) {
        self.startedAt = startedAt
        self.settings = settings
        let duration = settings.clampedDuration
        // A pause is at least 1.5 frames at 120 Hz, and a reported stall at least 25 ms.
        pauses = RingBuffer(capacity: min(4_096, Int(duration / 0.0125) + 16))
        stalls = RingBuffer(capacity: min(4_096, Int(Self.wallClockLimitFactor * duration / 0.025) + 16))
    }

    var duration: Double { settings.clampedDuration }
    var isComplete: Bool { endedAt != nil }

    /// Estimated milliseconds of late callback delivery per second of measured time with a known
    /// cadence. This is derived from callback arrival, not from presented frames.
    var lateMillisecondsPerSecond: Double? {
        scheduledTime > 0 ? lateTime * 1_000 / scheduledTime : nil
    }

    /// Fraction of scheduled callbacks delivered when known cadence covers at least half the
    /// check and delivery falls below the uneven threshold.
    var lowCallbackAchievement: Double? {
        guard scheduledTime + Self.timingTolerance >= duration / 2 else { return nil }
        let achievement = deliveredCallbacks / scheduledCallbacks
        return achievement + Self.timingTolerance < settings.unevenCallbackAchievement ? achievement : nil
    }

    var observation: Observation? {
        guard isComplete else { return nil }
        guard elapsed + Self.timingTolerance >= duration / 2 else { return .insufficientData }
        let hasHighLateTime = (lateMillisecondsPerSecond ?? 0) + Self.timingTolerance
            >= settings.unevenLateMillisecondsPerSecond
        if pauseCount >= settings.unevenPauseCount
            || longestPause + Self.timingTolerance >= settings.unevenLongestPause
            || hasHighLateTime || lowCallbackAchievement != nil {
            return .uneven
        }
        return pauseCount > 0 ? .occasionalPauses : .steady
    }

    /// Records the callback interval from `start` to `end`. `isScrolling` says whether either
    /// callback arrived during a scroll; other intervals only advance the wall-clock limit.
    mutating func recordInterval(from start: Double, to end: Double, expectedPeriod: Double?, isScrolling: Bool = true) {
        guard !isComplete, end > startedAt else { return }
        defer { if !isComplete { finishIfOutOfTime(at: end) } }
        guard isScrolling || !settings.countsOnlyScrolling else { return }
        let clippedStart = max(start, startedAt)
        let clippedEnd = min(end, clippedStart + (duration - elapsed))
        let overlap = clippedEnd - clippedStart
        guard overlap > 0 else { return }
        elapsed += overlap
        if elapsed + Self.timingTolerance >= duration {
            elapsed = duration
            endedAt = clippedEnd
        }

        if let expectedPeriod {
            scheduledTime += overlap
            scheduledCallbacks += overlap / expectedPeriod
            deliveredCallbacks += overlap / (end - start)
            lateTime += LateDelivery.seconds(
                from: start, to: end, expectedPeriod: expectedPeriod,
                windowStart: startedAt, windowEnd: clippedEnd
            )
        }

        guard overlap + Self.timingTolerance >= settings.pauseThreshold(period: expectedPeriod) else { return }
        pauseCount += 1
        longestPause = max(longestPause, overlap)
        pauses.append(Pause(start: clippedStart, end: clippedEnd))
    }

    private mutating func finishIfOutOfTime(at time: Double) {
        if time - startedAt + Self.timingTolerance >= Self.wallClockLimitFactor * duration {
            endedAt = time
        }
    }

    /// Keeps main-thread stalls that overlap the check. A stall can arrive after the pause it
    /// caused, or after the check ends, so pauses are matched to stalls only when read.
    mutating func recordStall(_ stall: MainThreadStall) {
        guard stall.end > startedAt, stall.start < endedAt ?? .infinity else { return }
        stalls.append(stall)
    }

    mutating func noteConditions(_ current: Conditions) {
        guard !isComplete else { return }
        conditions.merge(current)
    }

    mutating func noteScreen(_ name: String?) {
        guard !isComplete, let name, screens.last != name, screens.count < 8 else { return }
        screens.append(name)
    }

    /// The most recent pause, if any.
    var latestPause: Pause? {
        pauses.count > 0 ? pauses[pauses.count - 1] : nil
    }

    /// Every pause, longest first, each with the stall that covers at least half of it. When
    /// several stalls qualify, the one overlapping the pause most is chosen. A pause without a
    /// stall happened while the main thread kept going to sleep, so look outside the main thread.
    var pauseReports: [PauseReport] {
        var reports: [PauseReport] = []
        reports.reserveCapacity(pauses.count)
        for pauseIndex in 0..<pauses.count {
            let pause = pauses[pauseIndex]
            var best: (stall: MainThreadStall, overlap: Double)?
            for stallIndex in 0..<stalls.count {
                let stall = stalls[stallIndex]
                let overlap = min(pause.end, stall.end) - max(pause.start, stall.start)
                if overlap + Self.timingTolerance >= pause.duration / 2, overlap > best?.overlap ?? 0 {
                    best = (stall, overlap)
                }
            }
            reports.append(PauseReport(pause: pause, offset: pause.start - startedAt, stall: best?.stall))
        }
        return reports.sorted { $0.pause.duration > $1.pause.duration }
    }

    /// Pause counts by duration: under 50, 50–149, 150–249, 250–499, and 500 ms or more.
    var pauseHistogram: [Int] {
        var counts = [0, 0, 0, 0, 0]
        for index in 0..<pauses.count {
            let duration = pauses[index].duration + Self.timingTolerance
            let bucket = Self.histogramBounds.lastIndex { duration >= $0 } ?? 0
            counts[bucket] += 1
        }
        return counts
    }

    static let histogramBounds = [0.0, 0.050, 0.150, 0.250, 0.500]
}
