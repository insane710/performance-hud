/// Thresholds for the Summary scroll check. Changes apply to the next check.
public struct ScrollCheckSettings: Equatable, Sendable {
    /// Seconds of measured time a check collects. Clamped to 1 through 60.
    public var duration: Double = 10
    /// When `true`, only callback intervals that touch a scroll (the main run loop in tracking
    /// mode, which covers dragging and deceleration) count toward the check. When `false`, the
    /// check counts wall-clock time, including taps, loading, and idle time.
    public var countsOnlyScrolling = true
    /// A gap is a pause when it is at least this long...
    public var pauseMinimumInterval: Double = 0.033
    /// ...and at least this many scheduled frame periods...
    public var pauseMinimumPeriods: Double = 2
    /// ...and at least this much longer than one scheduled frame period.
    public var pauseMinimumLateness: Double = 0
    /// The check reads "Uneven scrolling" at this many pauses...
    public var unevenPauseCount = 3
    /// ...or with one pause at least this long...
    public var unevenLongestPause: Double = 0.150
    /// ...or with at least this much late callback time per measured second...
    public var unevenLateMillisecondsPerSecond: Double = 50
    /// ...or when fewer than this share of scheduled callbacks arrive.
    public var unevenCallbackAchievement: Double = 0.80

    public init() {}

    /// The defaults: a pause is at least 33 ms and at least two scheduled frames.
    public static let standard = ScrollCheckSettings()

    /// Counts a pause only when a gap is at least 33 ms longer than the expected frame. At 60 Hz
    /// that is a 50 ms gap rather than the standard 33 ms.
    public static let lenient: ScrollCheckSettings = {
        var settings = ScrollCheckSettings()
        settings.pauseMinimumInterval = 0
        settings.pauseMinimumPeriods = 0
        settings.pauseMinimumLateness = 0.033
        return settings
    }()

    var clampedDuration: Double { min(max(duration, 1), 60) }

    /// The shortest gap that counts as a pause at this scheduled period. Unknown cadence uses
    /// 50 ms, three frames at 60 Hz. A gap under 1.5 periods is delivery jitter, never a pause.
    func pauseThreshold(period: Double?) -> Double {
        guard let period else { return 0.050 }
        return max(pauseMinimumInterval, pauseMinimumPeriods * period, period + pauseMinimumLateness, 1.5 * period)
    }
}
