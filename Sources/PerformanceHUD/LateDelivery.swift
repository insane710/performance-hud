/// The late-time rule shared by the live ten-second window and the scroll check.
enum LateDelivery {
    private static let timingTolerance = 0.000_001

    /// Seconds by which the callback ending this interval was late, counting only the part between
    /// `windowStart` and `windowEnd`.
    static func seconds(
        from start: Double, to end: Double, expectedPeriod: Double, windowStart: Double, windowEnd: Double
    ) -> Double {
        // Less than half a period late is delivery jitter, as in the missed-opportunity estimate.
        guard end - start + timingTolerance >= 1.5 * expectedPeriod else { return 0 }
        return max(0, min(end, windowEnd) - max(start + expectedPeriod, windowStart))
    }
}
