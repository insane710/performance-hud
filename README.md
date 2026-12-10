# PerformanceHUD

PerformanceHUD is a standalone Swift package for spotting UI hitches while interacting with an iOS app. Its floating, draggable overlay shows display-link callback timing over navigation stacks, tabs, and app-presented modals. The overlay requires iOS 16 or later and a Swift 6.2 or later toolchain. The timing engine also runs in macOS unit tests.

## Install

In Xcode, use **File → Add Package Dependencies → Add Local**, select the directory containing `Package.swift`, and add the **PerformanceHUD** product to your app target. Call the API on the main actor from your debug or internal tooling.

### UIKit

Use your app window's scene. For example, call this from your scene delegate after setting up the root window.

```swift
import PerformanceHUD
import UIKit

@MainActor
func enablePerformanceHUD(for window: UIWindow) {
    guard let scene = window.windowScene else { return }
    PerformanceHUD.shared.show(in: scene)
}
```

### SwiftUI

Resolve the scene from a view attached to your SwiftUI window. The bridge below keeps scene selection correct when the app has more than one window.

```swift
import PerformanceHUD
import SwiftUI
import UIKit

struct HUDSceneAnchor: UIViewRepresentable {
    func makeUIView(context: Context) -> Anchor { Anchor() }
    func updateUIView(_ view: Anchor, context: Context) {}

    final class Anchor: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let scene = window?.windowScene {
                PerformanceHUD.shared.show(in: scene)
            }
        }
    }
}
```

Attach it to the root of the window where you want the overlay, for example `ContentView().background(HUDSceneAnchor())`. The singleton tracks one scene at a time. Showing it in a different scene moves the overlay and starts a fresh sample history.

```swift
PerformanceHUD.shared.resetMetrics()
PerformanceHUD.shared.hide()
```

Drag the HUD header to move it and tap the chevron to collapse or expand it. Sampling stops when the overlay is hidden or its scene becomes inactive.

## Make the case for a scroll fix

Open the affected screen, tap **Summary → Start check**, and scroll as you normally would. The check collects ten seconds of scrolling: only callbacks during a drag or deceleration count, so tapping Start, loading, and idle time do not. While the check runs, the HUD shrinks to a circle with the live callback FPS, using the same colors as Details, the seconds of scrolling left, and a progress ring. Tap it to open the controls. If you scroll for less than half the time within 30 seconds, the check ends with **Too little data**. When the check ends, the summary expands and keeps the number of pauses, the longest one, and the hitch figure on screen. **Hitch** is how many milliseconds per second callbacks ran behind schedule: 200 ms of total lateness over ten seconds of scrolling reads 20 ms/s. Use it to compare runs of the same gesture. It comes from callback timing, so despite the name it is not the hitch time ratio of presented frames that Instruments reports, and the two will not match exactly. See [Compare with Instruments](#compare-with-instruments).

An orange line under the evidence flags conditions that make a run hard to compare: a fair, serious, or critical thermal state, Low Power Mode (which caps ProMotion displays at 60 Hz), or an attached debugger. Each is the worst seen during the check.

| Result | How to use it |
| --- | --- |
| **Uneven scrolling** (red) | Three or more pauses, a pause of at least 0.15 seconds, Hitch of at least 50 ms/s, or callback delivery below 80% of target when the schedule is known for at least half the check. Capture the result with the screen and the gesture that reproduced it. |
| **Occasional pauses** (yellow) | One or two shorter pauses below the thresholds for uneven scrolling. Repeat the same gesture to see if it recurs. |
| **Mostly steady** (green) | The check found no qualifying pauses or sustained callback slowdown. |

The summary also says how many pauses a main-thread stall explains, for example **Main-thread stalls: 2 of 3**. The HUD times every main run-loop pass while it is shown, and a pause counts as explained when one busy period covers at least half of it. A pause with no stall happened while the main thread kept up, so look at rendering or GPU work instead. **Copy result** lists each pause, longest first, with the stall behind it and, when [stack capture](#find-what-blocked-the-main-thread) is on, the innermost frame from your app.

**Copy result** puts the summary on the clipboard with more detail for a bug report:

- the screens the check ran on, from `PerformanceHUD.shared.screenName` or the top view controller's class name
- the settings, and pause counts by length: under 50, 50–149, 150–249, 250–499, and 500 ms or more
- each pause, longest first, with the stall behind it, or a note when one busy period with no sleep was behind several pauses
- with stack capture on, the innermost app frame for each stall, plus each image's UUID and load address for `atos`
- a versioned JSON line with the same numbers, for comparing runs

Tap **Details** to return to the callback metrics. Use one screen and gesture per run. The summary is a prioritization signal based on callback pauses. See [measurement rules](docs/DESIGN.md#scroll-check).

### Settings

Thresholds live in `PerformanceHUD.shared.scrollCheckSettings` and apply to the next check:

```swift
var settings = ScrollCheckSettings.standard
settings.duration = 20                 // seconds of scrolling, 1 to 60
settings.countsOnlyScrolling = false   // count wall-clock time instead
PerformanceHUD.shared.scrollCheckSettings = settings

// Count a pause only when a gap is 33 ms longer than the expected frame.
PerformanceHUD.shared.scrollCheckSettings = .lenient
```

The pause rule (`pauseMinimumInterval`, `pauseMinimumPeriods`, `pauseMinimumLateness`) and the uneven rules (`unevenPauseCount`, `unevenLongestPause`, `unevenLateMillisecondsPerSecond`, `unevenCallbackAchievement`) can be set individually. A gap shorter than 1.5 scheduled frames never counts as a pause.

### Compare with Instruments

While a check runs, the HUD writes signposts under subsystem `PerformanceHUD`, category `ScrollCheck`: an interval for the check, an animation interval for each stretch of scrolling, and an event for each pause and each main-thread stall. Record with the Animation Hitches template and the signposts show alongside the hitches Instruments detects, so you can see which HUD pauses were real presentation hitches. `HitchCalibrationUITests` in PerformanceLab does the same comparison automatically with `XCTHitchMetric`. That metric reports nothing on the simulator, so run it on a device.

## Find what blocked the main thread

Stack capture is off by default. Turn it on in debug or internal builds:

```swift
PerformanceHUD.shared.capturesStallStacks = true
PerformanceHUD.shared.stallStackThreshold = 0.075 // the default, in seconds
```

When one main run-loop pass stays busy for the threshold or longer while the HUD is shown, the HUD reads the main thread's stack while the stall is still running. Details then shows **Stall 180 ms · Copy stack**, which puts the stack on the clipboard, and the scroll check's copied result names the app frame behind each pause. The stack is also logged under subsystem `PerformanceHUD`, category `Stalls`. Read it in the Xcode console, or from a booted simulator, with Swift names demangled:

```sh
xcrun simctl spawn booted log show --predicate 'subsystem == "PerformanceHUD"' --last 5m | xcrun swift-demangle
```

The default of 75 ms catches most scroll hitches. The stack is read up to 10 ms after the threshold, so a stall must run a little longer than that to get one, and thresholds below 33 ms are raised to 33 ms. Capture briefly suspends the main thread, works on arm64 only, and stops while the HUD is hidden or its scene is inactive. Stall timing without stacks always runs while the HUD samples. See [stall rules](docs/DESIGN.md#main-thread-stalls).

## Reading the overlay

| Display | Meaning |
| --- | --- |
| FPS (callback) | Rolling estimate of main-thread display-link callbacks per second, bounded by the fastest scheduled cadence in the window when known and by the screen maximum. |
| Hz beside “callback” | Latest schedule reported by the link. Reads “60 of 120 Hz” when it differs from the screen's maximum refresh capability. |
| FPS color | Share of expected callbacks delivered over the rate window. Green ≥95%, yellow ≥80%, orange ≥60%, red below 60%. |
| Worst / Hitch | The longest callback gap, and late callback milliseconds per second, over the last ten seconds. The line turns red for 2.5 seconds after a severe gap. |
| Graph | The worst gap per quarter-second across ten seconds, capped visually at 100 ms. A bar is colored by the most refreshes any gap in it missed: none green, one yellow, two orange, three or more red. |

These metrics describe main-thread callback delivery. Actual rendered FPS, GPU presentation, and rendered frame drops require other instrumentation. PerformanceHUD leaves the system's preferred frame-rate settings alone. See [measurement semantics](docs/DESIGN.md) and Apple's [ProMotion guidance](https://developer.apple.com/documentation/quartzcore/optimizing-iphone-and-ipad-apps-to-support-promotion-displays).

## PerformanceLab

Open [PerformanceLab.xcodeproj](PerformanceLab/PerformanceLab.xcodeproj), select the **PerformanceLab** scheme and an iOS simulator or signed device, then run. The **Lab** tab has UIKit and SwiftUI scrolling, modal presentation, HUD controls, and configurable one-time or repeating 16, 33, 50, 100, 250, and 500 ms stalls. Turn on **Capture Stall Stacks** and use the 100 ms or 500 ms stall to try stack capture. Switch to **Feed** for full-height paging through synthetic clips. A repeating stall stays active when you change screens and stops when the app leaves the foreground.

Run `swift test` for the deterministic measurement tests. See [validation](docs/VALIDATION.md) for Xcode commands and device checks.
