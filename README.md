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

Open the affected screen, tap **Summary → Start check**, and scroll as you normally would for ten seconds. While the check runs, the HUD shrinks to a circle with the live callback FPS, using the same colors as Details, the seconds left, and a progress ring. Tap it to open the controls. When the check ends, the summary expands and keeps the number of pauses, the longest one, and the hitch figure on screen. **Copy result** puts them on the clipboard. **Hitch** is how many milliseconds per second callbacks ran behind schedule: 200 ms of total lateness in a ten-second run reads 20 ms/s. Use it to compare runs of the same gesture. It comes from callback timing, so despite the name it is not the hitch time ratio of presented frames that Instruments reports, and the two will not match.

| Result | How to use it |
| --- | --- |
| **Uneven scrolling** (red) | Three or more pauses, a pause of at least 0.15 seconds, Hitch of at least 50 ms/s, or callback delivery below 80% of target when the schedule is known for at least half the check. Capture the result with the screen and the gesture that reproduced it. |
| **Occasional pauses** (yellow) | One or two shorter pauses below the thresholds for uneven scrolling. Repeat the same gesture to see if it recurs. |
| **Mostly steady** (green) | The check found no qualifying pauses or sustained callback slowdown. |

Tap **Details** to return to the callback metrics. The check samples the whole window while you scroll, so use one screen and gesture per run. The summary is a prioritization signal based on callback pauses. See [measurement rules](docs/DESIGN.md#scroll-check).

## Find what blocked the main thread

Hang stack capture is off by default. Turn it on in debug or internal builds:

```swift
PerformanceHUD.shared.capturesHangStacks = true
```

When the main thread stops responding for about 250 ms or more while the HUD is shown, Details adds a **Last hang · Copy stack** button, which puts the stack on the clipboard. The stack is also logged under subsystem `PerformanceHUD`, category `Hangs`. Read it in the Xcode console, or from a booted simulator, with Swift names demangled:

```sh
xcrun simctl spawn booted log show --predicate 'subsystem == "PerformanceHUD"' --last 5m | xcrun swift-demangle
```

Shorter stutters are not captured. Capture briefly suspends the main thread, works on arm64 only, and stops while the HUD is hidden or its scene is inactive. See [hang capture rules](docs/DESIGN.md#hang-stacks).

## Reading the overlay

| Display | Meaning |
| --- | --- |
| FPS (callback) | Rolling estimate of main-thread display-link callbacks per second, bounded by the fastest scheduled cadence in the window when known and by the screen maximum. |
| Hz beside “callback” | Latest schedule reported by the link. Reads “60 of 120 Hz” when it differs from the screen's maximum refresh capability. |
| FPS color | Share of expected callbacks delivered over the rate window. Green ≥95%, yellow ≥80%, orange ≥60%, red below 60%. |
| Worst / Hitch | The longest callback gap, and late callback milliseconds per second, over the last ten seconds. The line turns red for 2.5 seconds after a severe gap. |
| Graph | The worst gap per quarter-second across ten seconds, capped visually at 100 ms. |

These metrics describe main-thread callback delivery. Actual rendered FPS, GPU presentation, and rendered frame drops require other instrumentation. PerformanceHUD leaves the system's preferred frame-rate settings alone. See [measurement semantics](docs/DESIGN.md) and Apple's [ProMotion guidance](https://developer.apple.com/documentation/quartzcore/optimizing-iphone-and-ipad-apps-to-support-promotion-displays).

## PerformanceLab

Open [PerformanceLab.xcodeproj](PerformanceLab/PerformanceLab.xcodeproj), select the **PerformanceLab** scheme and an iOS simulator or signed device, then run. The **Lab** tab has UIKit and SwiftUI scrolling, modal presentation, HUD controls, and configurable one-time or repeating 16, 33, 50, 100, 250, and 500 ms stalls. Turn on **Capture Hang Stacks** and use the 500 ms stall to try hang capture. Switch to **Feed** for full-height paging through synthetic clips. A repeating stall stays active when you change screens and stops when the app leaves the foreground.

Run `swift test` for the deterministic measurement tests. See [validation](docs/VALIDATION.md) for Xcode commands and device checks.
