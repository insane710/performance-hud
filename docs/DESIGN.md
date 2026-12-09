# PerformanceHUD design

## Components

- `PerformanceHUD` owns the overlay and monitor for one explicitly selected `UIWindowScene`. Scene notifications are scoped to that scene. Showing the same scene twice is idempotent, and switching scenes replaces the timing session.
- `FrameMonitor` owns the display link on the main actor. A weak forwarding target breaks the display link's target-retention cycle. The link is installed on the main run loop in common mode so it runs during touch tracking. Hiding, deactivation, backgrounding, and disconnection invalidate it. Reactivation starts with a new baseline.
- `FrameSamplingSession` accepts each callback while running and throttles snapshot publication to one every 250 ms. Reset and presentation actions can publish an immediate snapshot. Reset clears the previous timestamp, graph, counters, and hitch indicator.
- `MetricsAggregator` accepts monotonic timestamps and scheduled intervals as plain Swift values. Its 2,048-element `RingBuffer` is allocated once, with enough slots for ten seconds at 120 Hz. `FrameMetrics` is an immutable snapshot. The engine and its tests run without UIKit.
- `HUDWindow` uses the selected scene, floats above app windows, declines key-window status, and only handles touches inside the panel. `HUDViewController` lays out the panel inside the safe area. `FrameTimingGraph` fills rectangles in one Core Graphics view. Collapsing skips graph construction and drawing while measurement continues.

## Timing semantics

| Metric | Calculation |
| --- | --- |
| Observed callback rate | Divide the callback count by elapsed time covered in the most recent second. A callback interval that crosses the window boundary contributes only the fraction of its duration inside the window. Arrival uses monotonic `CACurrentMediaTime()` at selector entry, and the first callback establishes the baseline. Bound the estimate by the screen maximum when available and by the fastest scheduled cadence in the window when all cadence samples are known. This limits spikes from delivery jitter and keeps faster samples in the rate after a downshift. |
| Scheduled cadence | Invert the latest positive, usable `targetTimestamp - timestamp`. The link provides the interval for the current refresh opportunity. |
| Maximum refresh rate | Read `maximumFramesPerSecond` from the scene's screen independently of the display link. |
| Callback rate color | Divide the delivered count, including fractional interval credit at the window boundary, by expected opportunities over the same rate window. Each comparable interval contributes elapsed time divided by the applicable scheduled period. Weighting by period lets a window span multiple cadences. |
| Estimated missed opportunities | For each interval with adjacent periods within 10% of each other, round the arrival interval divided by the earlier scheduled period and subtract one, clamping at zero. Sum over ten seconds. Intervals spanning a larger schedule change or missing schedule information contribute zero to the estimate. |
| Worst interval and graph | Intervals are assigned by the arrival timestamp at the end of the gap. Keep the worst gap over ten seconds. Each of 40 graph bars represents the largest gap and lowest callback achievement in its quarter-second bin. |
| Hitch (ms/s) | Late callback milliseconds per second of known-cadence time over ten seconds, using the late-time rule under Scroll check, clipped to the window. The name is the HUD's label; it is not a presentation-based hitch time ratio. |
| Severe hitch | Hold the latest interval of at least 50 ms and at least 1.5 times the applicable scheduled period for 2.5 seconds. When schedule data is unavailable, use the 50 ms floor. For color and hitch classification at a cadence boundary, use the longer of the two reported periods. |

The panel shows the callback rate, scheduled cadence (with the screen maximum when different), worst interval, hitch figure, and graph. Estimated missed opportunities are still computed in `FrameMetrics` but are not displayed, since the hitch figure covers the same lateness.

See Apple's [CADisplayLink reference](https://developer.apple.com/documentation/quartzcore/cadisplaylink) and [ProMotion timing guidance](https://developer.apple.com/documentation/quartzcore/optimizing-iphone-and-ipad-apps-to-support-promotion-displays).

## Scroll check

The Summary view starts a user-directed ten-second check. The user chooses the screen and scroll gesture while the check aggregates display-link intervals across the scene. Intervals crossing the start or end count only for the portion inside the check. A pause is a callback gap of at least 33 ms and at least twice its applicable scheduled interval, or at least 50 ms when cadence is unknown. At a cadence transition the check uses the longer period, matching the technical view's hitch comparison.

The summary reads “Uneven scrolling” for three or more pauses, a single pause of at least 150 ms, at least 50 late ms/s, or delivery below 80% of the scheduled callback count. The rate rule uses only intervals with a known schedule and requires them to cover at least half the check. It divides delivered callbacks by expected callbacks over that time, with fractional credit for intervals that cross the check boundaries. The summary shows the delivered percentage when this rule applies. Otherwise, one or two pauses read “Occasional pauses” and none reads “Mostly steady.” These local screening thresholds need tuning on devices. Use a consistent gesture when comparing runs and a presentation trace to confirm the cause.

The hitch figure (late time) covers intervals with a known cadence. An interval counts when it is at least 1.5 times its applicable period, matching the missed-opportunity rounding, and its late portion runs from one period after the previous callback to its arrival, clipped to the check. The result is late milliseconds per second of known-cadence time. Long gaps are included. It describes callback delivery and is not comparable with a presentation-based hitch time ratio.

During the check, Summary shows the rolling callback FPS, seconds left, and a progress ring that steps with each snapshot without animation. Tapping it opens the controls, and the completed summary expands automatically. Results stay available when switching modes or collapsing the HUD. Canceling, resetting, hiding, or deactivating the scene clears the check. Copying a result or hang stack writes to the system pasteboard only when its button is tapped.

## Hang stacks

Capture is opt-in. `HangWatchdog` runs a background thread only while it is enabled, the HUD is shown, and the scene is active. Every 50 ms it consults `HangTracker`, which takes plain times so it can be tested with synthetic values. One ping is outstanding on the main queue at a time. A ping unanswered for 250 ms triggers one stack capture. The hang is reported once the main thread has answered and the capture has been saved, in either order. A stack is kept only if the main thread was suspended for it before it answered. Duration starts when the ping was sent, so it can be up to one check short, and a hang near the threshold can be missed. If the watcher itself did not run for 200 ms, the process was probably suspended and the wait is discarded.

`ThreadBacktrace` suspends the main thread, follows frame pointers, and resumes it. Nothing allocates, locks, or logs while it is suspended. Symbol lookup runs later on a utility queue. Swift names are logged mangled because demangling inside the app would need a private runtime entry point. Stripped builds need the dSYM. The walk can omit the caller of a leaf function. The approach is adapted from an MIT-licensed project, credited in the source file.

## Limits

A display link observes delivery on the main thread. GPU stalls, compositor behavior, and repeated presentations can occur independently of its delivery rate. A late callback can also reflect main-thread scheduling jitter. The missed-opportunity count is a heuristic, and a real hitch that coincides with a cadence change can be undercounted. The panel updates when the main thread recovers, so a stall freezes the overlay until sampling resumes. Gaps are assigned to their ending time, even if they started before the rolling window. If a host can deliver more than 2,048 callbacks in ten seconds, the buffer retains the latest 2,048 intervals.

App windows within the selected scene are within scope. System UI, other scenes, and other processes have independent presentation. iOS and app configuration determine available cadences. The package sets no preferred cadence. The demo's plist enables access to higher rates on compatible iPhones for device testing.
