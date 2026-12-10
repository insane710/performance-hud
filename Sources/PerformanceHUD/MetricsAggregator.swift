struct MetricsAggregator {
    private struct Callback {
        let time: Double
        let period: Double?
        let isScrolling: Bool
    }

    private struct Sample {
        let end: Double
        let interval: Double
        let startingPeriod: Double?
        let expectedPeriod: Double?
        let estimatedMisses: Int
        let health: FrameHealth
    }

    private static let rateWindow = 1.0
    private static let hitchHold = 2.5
    private static let severeInterval = 0.050
    private static let boundaryTolerance = 0.000_001

    private var samples = RingBuffer<Sample>(capacity: 2_048)
    private var previous: Callback?
    private var latestSevere: Sample?
    private(set) var scrollCheck: ScrollCheck?

    /// Clears the timing history. A finished scroll check survives when `keepingCompletedCheck`
    /// is set, so a brief deactivation such as pulling down Control Center keeps the result.
    mutating func reset(keepingCompletedCheck: Bool = false) {
        samples.removeAll()
        previous = nil
        latestSevere = nil
        if !keepingCompletedCheck || scrollCheck?.isComplete != true {
            scrollCheck = nil
        }
    }

    mutating func toggleScrollCheck(at time: Double, settings: ScrollCheckSettings = .standard) {
        if let scrollCheck, !scrollCheck.isComplete {
            self.scrollCheck = nil
        } else {
            scrollCheck = ScrollCheck(startedAt: time, settings: settings)
        }
    }

    mutating func recordStall(_ stall: MainThreadStall) {
        scrollCheck?.recordStall(stall)
    }

    mutating func noteCheckContext(conditions: ScrollCheck.Conditions, screen: String?) {
        scrollCheck?.noteConditions(conditions)
        scrollCheck?.noteScreen(screen)
    }

    /// Records a callback. `isScrolling` says whether it arrived during a scroll; an interval
    /// counts as scrolling when either of its callbacks did.
    mutating func record(at time: Double, scheduledInterval: Double, isScrolling: Bool = true) {
        guard time.isFinite else { return }
        // Treat unusable cadence as unknown rather than substituting the screen maximum.
        let period = (0.001...1.0).contains(scheduledInterval) ? scheduledInterval : nil
        let callback = Callback(time: time, period: period, isScrolling: isScrolling)
        guard let last = previous else {
            previous = callback
            return
        }

        let interval = time - last.time
        guard interval.isFinite, interval > 0 else { return }
        previous = callback

        var expectedPeriod: Double?
        var estimatedMisses = 0
        if let oldPeriod = last.period, let period {
            if abs(period - oldPeriod) <= 0.10 * max(period, oldPeriod) {
                expectedPeriod = oldPeriod
                // Round to the nearest opportunity, allowing for callback delivery jitter.
                let opportunities = min((interval / oldPeriod).rounded(), Double(Int32.max))
                estimatedMisses = max(0, Int(opportunities) - 1)
            } else {
                // The boundary may span either cadence. Exclude it from missed counts and
                // use the longer period so a normal downshift doesn't look like a hitch.
                expectedPeriod = max(period, oldPeriod)
            }
        }

        // Round so that delivery jitter of under half a frame does not count as a missed frame.
        let health = expectedPeriod.map {
            FrameHealth(missedFrames: Int(min((interval / $0).rounded(), Double(Int32.max))) - 1)
        } ?? .green
        let sample = Sample(
            end: time, interval: interval, startingPeriod: last.period, expectedPeriod: expectedPeriod,
            estimatedMisses: estimatedMisses, health: health
        )
        samples.append(sample)
        scrollCheck?.recordInterval(
            from: last.time, to: time, expectedPeriod: expectedPeriod, isScrolling: last.isScrolling || isScrolling
        )

        if interval + Self.boundaryTolerance >= Self.severeInterval {
            let minimumHitch = (expectedPeriod ?? 0) * 1.5
            if interval + Self.boundaryTolerance >= minimumHitch {
                latestSevere = sample
            }
        }
    }

    func snapshot(maximumRefreshRate: Int, includeGraph: Bool = true) -> FrameMetrics {
        guard let current = previous else {
            return .empty(maximumRefreshRate: maximumRefreshRate)
        }

        let historyStart = current.time - FrameMetrics.historyDuration
        let rateStart = current.time - Self.rateWindow
        let binWidth = FrameMetrics.historyDuration / Double(FrameMetrics.graphBarCount)
        var graph: [FrameMetrics.GraphBar?] = includeGraph
            ? Array(repeating: nil, count: FrameMetrics.graphBarCount) : []
        var deliveredCallbacks = 0.0
        var measuredTime = 0.0
        var comparableCallbacks = 0.0
        var expectedCallbacks = 0.0
        var fastestScheduledPeriod = current.period
        var missed = 0
        var worst: Double?
        var knownCadenceTime = 0.0
        var lateTime = 0.0

        for index in (0..<samples.count).reversed() {
            let sample = samples[index]
            let end = sample.end
            guard end > historyStart + Self.boundaryTolerance else { break }
            missed += sample.estimatedMisses
            worst = max(worst ?? 0, sample.interval)
            if let period = sample.expectedPeriod {
                knownCadenceTime += min(sample.interval, end - historyStart)
                lateTime += LateDelivery.seconds(
                    from: end - sample.interval, to: end, expectedPeriod: period,
                    windowStart: historyStart, windowEnd: current.time
                )
            }

            if end > rateStart + Self.boundaryTolerance {
                let duration = min(sample.interval, end - rateStart)
                let callbackShare = duration / sample.interval
                deliveredCallbacks += callbackShare
                measuredTime += duration
                if let period = sample.expectedPeriod {
                    comparableCallbacks += callbackShare
                    expectedCallbacks += duration / period
                }
                // Keep faster cadences in the window after a downshift. If any cadence
                // is unknown, only the screen maximum can bound the observed rate.
                if let fastest = fastestScheduledPeriod, let period = sample.startingPeriod {
                    fastestScheduledPeriod = min(fastest, period)
                } else {
                    fastestScheduledPeriod = nil
                }
            }

            if includeGraph {
                let bin = min(Int((end - historyStart) / binWidth), FrameMetrics.graphBarCount - 1)
                let previous = graph[bin]
                graph[bin] = .init(
                    interval: max(previous?.interval ?? 0, sample.interval),
                    health: max(previous?.health ?? .green, sample.health)
                )
            }
        }

        let severe = latestSevere.flatMap {
            current.time - $0.end < Self.hitchHold - Self.boundaryTolerance ? $0.interval : nil
        }
        var observedRate: Double?
        if measuredTime > 0 {
            var rate = deliveredCallbacks / measuredTime
            if let period = fastestScheduledPeriod {
                rate = min(rate, 1 / period)
            }
            if maximumRefreshRate > 0 {
                rate = min(rate, Double(maximumRefreshRate))
            }
            observedRate = rate
        }
        return FrameMetrics(
            observedCallbackRate: observedRate,
            scheduledCadence: current.period.map { 1 / $0 },
            maximumRefreshRate: maximumRefreshRate,
            health: expectedCallbacks > 0
                ? FrameHealth(achievement: comparableCallbacks / expectedCallbacks) : nil,
            estimatedMissedOpportunities: missed, worstCallbackInterval: worst,
            recentSevereHitch: severe,
            lateMillisecondsPerSecond: knownCadenceTime > 0 ? lateTime * 1_000 / knownCadenceTime : nil,
            graph: graph
        )
    }
}
