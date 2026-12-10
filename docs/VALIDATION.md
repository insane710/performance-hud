# Validation

## Reproduce

With the Xcode toolchain selected, run the host tests from the repository root.

```sh
swift test
```

Use `xcrun simctl list devices booted` to find a simulator ID. Run the package tests and the demo tests on that destination.

```sh
xcodebuild -scheme PerformanceHUD \
  -destination 'platform=iOS Simulator,id=SIMULATOR_ID' \
  -parallel-testing-enabled NO test

xcodebuild -project PerformanceLab/PerformanceLab.xcodeproj -scheme PerformanceLab \
  -destination 'platform=iOS Simulator,id=SIMULATOR_ID' \
  -parallel-testing-enabled NO test
```

## Local results

Xcode 27.1 (27A9275), Apple Swift 6.4, iOS 27.1 SDK, macOS 26.6.2.

- All 16 package tests passed on macOS and on the iPhone 17 Pro (iOS 26.5) and iPhone Duo (iOS 27.1) simulators after the callback-rate fix. The regression cases cover jitter at 60 and 120 Hz, fractional intervals, downshifts, and the screen maximum fallback.
- After adding Summary, all 20 package tests passed on macOS and the iPhone Duo simulator (iOS 27.1). The added tests cover the classification thresholds, cadence changes, capture boundaries, frozen results, cancellation, and reset. All 20 macOS tests passed again after the Summary copy and live FPS changes.
- PerformanceLab built in Release for the generic iOS device destination with code signing disabled. This checks device compilation and linking.
- Both README integration examples type-checked in Swift 6 mode against the iOS 16 deployment target.
- All five PerformanceLab UI tests passed on the iPhone 17 Pro simulator (iOS 26.5) after the live FPS changes. The Summary UI test also passed on the iPhone Duo simulator (iOS 27.1). It verifies the number-only view, tap-to-open controls, and automatic return to the neutral summary with the recorded pause evidence.
- After restoring color on the result headline, the Summary UI test passed again on iOS 26.5. All 20 macOS unit tests and the unsigned iOS Release build also passed.
- After adding color to the live FPS number, all 20 macOS unit tests, the iOS Release build, and the Summary UI test on iOS 26.5 passed. A simulator screenshot confirmed a readable yellow FPS number during the check.
- After adding late time and opt-in hang capture, all 27 package tests passed on macOS and the iPhone 17 Pro simulator (iOS 26.5), all six UI tests passed on that simulator, and the unsigned iOS Release build passed. The logged stack for a 500 ms demo stall named `LabControls.stallOnce()`. Hang capture has not run on a physical device or the other simulators.
- After the UI changes (countdown ring, copy buttons, slimmer Details), all 29 package tests passed on macOS, all six UI tests passed on the iPhone 17 Pro simulator (iOS 26.5), and the unsigned iOS Release build passed. Screenshots confirmed the Details, hang, running, and result layouts. Pasted clipboard contents were not inspected. The reactivation UI test was intermittent before this change (two failures in six runs); its assertions now check for a suspension-sized gap.
- After fixing three review findings (sustained lateness in the scroll result, the hang capture and recovery race, and a stale "Copied" title), 33 package tests passed on macOS and 34 on the iPhone 17 Pro simulator (iOS 26.5), including an iOS-only copy button test that fails without its fix. All six UI tests and the unsigned iOS Release build passed. The capture race is tested with synthetic times, not reproduced live.
- After replacing the ping-based hang watchdog with run-loop stall timing and matching scroll check pauses to stalls, 42 package tests passed on macOS (the stall monitor tests five times in a row) and 44 on the iPhone 17 Pro simulator (iOS 26.5). All six PerformanceLab UI tests passed on that simulator, including a new assertion that the 250 ms stall during the scroll check is reported as a main-thread stall. The demo app built for the generic iOS Simulator destination. The four-line summary layout was not checked in a screenshot, and stall timing has not run on a physical device.
- After renaming hang capture to stall capture (`capturesStallStacks`, log category `Stalls`, identifier `PerformanceHUD.stall`), 42 package tests passed on macOS and 44 on the iPhone 17 Pro simulator (iOS 26.5), and all six UI tests passed there. The stack capture UI test now uses the default 100 ms stall, which got a stack at the 75 ms threshold.
- After scoping the scroll check to scrolling (run loop in tracking mode), adding `ScrollCheckSettings` with a lenient preset, recording thermal state, Low Power Mode, debugger, and screen names, keeping finished results across deactivation, and expanding Copy result (pause-length counts, image UUIDs, versioned JSON), 56 package tests passed on macOS and 58 on the iPhone 17 Pro simulator (iOS 26.5). All six PerformanceLab UI tests passed there; the scroll check test now scrolls the UIKit collection with repeating 250 ms stalls and read "Main-thread stalls: 9 of 11". A screenshot confirmed the four-line summary fits; the warning line is covered by a layout test, not a screenshot. Signposts for the check, scrolling, pauses, and stalls appeared in `log show --signpost` on the simulator. The new `HitchCalibrationUITests` read 110 and 113 HUD ms/s for about 90 ms/s of injected stalls, and skipped the Apple comparison because `XCTHitchMetric` reported nothing on the simulator. None of this has run on a physical device.
- After timing intervals from the display link's `timestamp` and grading graph bars by missed refreshes (one yellow, two orange, three or more red), 57 package tests passed on macOS and 59 on the iPhone 17 Pro simulator (iOS 26.5), and all six PerformanceLab UI tests passed, including stall-to-pause matching. `HitchCalibrationUITests` read 100 and 92 HUD ms/s for about 90 ms/s of injected stalls, down from 110 and 113 with arrival-time timing. How `timestamp` behaves after a long main-thread block has not been checked on a device.

## Physical-device checks

These checks require hardware. Choose a development team for PerformanceLab if signing is required.

- On a 60 Hz iPhone, scroll the collection and list and check that the observed rate stays close to the scheduled cadence during steady motion. Confirm the hardware maximum reads 60 Hz.
- On a ProMotion iPhone and iPad, compare idle, scrolling, and Low Power Mode. Check that the schedule can change separately from the hardware maximum and that a clean transition does not raise the hitch figure. Compare with a host app's current frame-rate policy if the system stays at 60 Hz.
- Trigger each stall duration, then run repeated stalls during scrolling. Check that severe gaps latch for about 2.5 seconds and that each peak leaves the graph after ten seconds. The shortest stall can land between callbacks.
- Cover lock/unlock, foreground return, scene defocus, rotation, and iPad window resizing. Check that the HUD stays inside the safe area, leaves unrelated controls interactive, and resumes without a suspension-sized gap.
- Turn on stall stack capture in a signed build, trigger 100 ms and 500 ms stalls repeatedly during scrolling, and check that the app never deadlocks, the logged stack names the stall, the scroll check matches each stall to its pause, and backgrounding or a debugger pause reports no stall.
- Run `HitchCalibrationUITests` on a 60 Hz and a ProMotion device and record the HUD's late ms/s next to `XCTHitchMetric`'s figures, then repeat with an Animation Hitches trace to see which HUD pauses were presentation hitches.
- Profile the same scrolling workload with the HUD hidden and shown. Compare main-thread CPU and allocations with Time Profiler and Allocations. Verify that frame sampling stops when hidden and sampling remains bounded at 120 Hz.
