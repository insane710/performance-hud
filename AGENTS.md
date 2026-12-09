# PerformanceHUD engineering notes

- Build in Swift 6. Keep the UIKit entry point and display-link lifecycle on the main actor.
- Keep timing calculations independent of UIKit and QuartzCore. Use synthetic timestamps in deterministic tests.
- Preserve the distinction between delivered callbacks, scheduled cadence, screen maximum, and rendered frames.
- Keep the callback path bounded and allocation-free after setup. Publish snapshots at most four times per second.
- Use public Apple APIs and keep the package free of third-party dependencies and network access.
- Run `swift test` and build the PerformanceLab Xcode scheme after changes. Record simulator and device coverage in `docs/VALIDATION.md`.
