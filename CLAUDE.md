# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Engineering rules live in AGENTS.md, imported here:

@AGENTS.md

## What this is

PerformanceHUD is a Swift package that shows a floating overlay of main-thread display-link callback timing in an iOS app. It targets iOS 16+ (macOS 13+ for the timing engine) with tools version 6.2. `PerformanceLab/` is a demo app that consumes the package by local path.

## Commands

Run from the repository root. No linter or formatter is configured.

```sh
swift test                                                         # timing engine, on macOS
swift test --filter MetricsAggregatorTests/testHealthBoundaries    # one test

# Compile the demo app and the iOS-only package code (no booted simulator needed)
xcodebuild -project PerformanceLab/PerformanceLab.xcodeproj -scheme PerformanceLab \
  -destination 'generic/platform=iOS Simulator' build

# UI tests; get SIMULATOR_ID from `xcrun simctl list devices booted`
xcodebuild -project PerformanceLab/PerformanceLab.xcodeproj -scheme PerformanceLab \
  -destination 'platform=iOS Simulator,id=SIMULATOR_ID' -parallel-testing-enabled NO test
# One UI test: add -only-testing:PerformanceLabUITests/PerformanceLabUITests/testStallResetHideAndSceneReactivation

# Package tests on a simulator
xcodebuild -scheme PerformanceHUD \
  -destination 'platform=iOS Simulator,id=SIMULATOR_ID' -parallel-testing-enabled NO test
```

`swift test` skips everything inside `#if os(iOS)` (the public API, display link, and all views), so a passing run says nothing about whether that code compiles. Build the PerformanceLab scheme too.

## Architecture

The package has a platform-free core and an iOS shell.

```
CADisplayLink → FrameMonitor → FrameSamplingSession → MetricsAggregator (RingBuffer, ScrollCheck)
                     │ publish(FrameMetrics, ScrollCheck?)
                     ▼
              HUDViewController (in HUDWindow) → FrameTimingGraph
```

- `PerformanceHUD.shared` is the only public type. It serves one `UIWindowScene` at a time, wires the monitor and view controller together with closures, and starts and stops sampling from that scene's notifications.
- `FrameMonitor` supplies the two inputs: arrival time (`CACurrentMediaTime()`) and scheduled interval (`targetTimestamp - timestamp`). The scene-based display link API is behind `#if compiler(>=6.4)` plus an iOS 27 availability check; keep the screen-based fallback for older toolchains and systems.
- `FrameSamplingSession` owns running state and the 250 ms publication throttle. User actions (reset, mode or collapse changes, scroll check start/cancel) publish immediately, outside the throttle.
- `MetricsAggregator` classifies each interval when recorded and computes windowed values at snapshot time. `start`, `stop`, and `reset` clear all of its state, including any scroll check.
- `HUDViewController` has two modes: details (live metrics and graph) and summary (a 10-second `ScrollCheck` that reports an observation, and shrinks to a countdown circle with the FPS while running). The graph is only built while it is visible.
- Hang stack capture is separate from the display-link pipeline and opt-in: `PerformanceHUD` runs `HangWatchdog` (background thread, `HangTracker` for timing decisions, `ThreadBacktrace` to read the main thread). Nothing may allocate or lock while the main thread is suspended.

Read `docs/DESIGN.md` before changing a metric. Several rules there are deliberate, such as excluding cadence-change intervals from missed counts and crediting only the part of an interval inside the rate window. The README's "Reading the overlay" table repeats the user-facing thresholds.

## UI tests

`PerformanceLabUITests` finds elements by the `PerformanceHUD.*` accessibility identifiers, by patterns in the `Worst … ms  ·  Hitch … ms/s` line, by that line's `Recent severe hitch` accessibility value, and by demo app button titles. Change them together. The header label's identifier is `PerformanceHUD.callbackRate` in details mode and `PerformanceHUD.summaryTitle` in summary mode.

The Xcode project lists its source files explicitly, so a new file under `PerformanceLab/` must also be added to `project.pbxproj`. Package sources are picked up automatically.
