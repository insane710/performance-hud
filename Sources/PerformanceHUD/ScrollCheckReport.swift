import Foundation

/// Builds the text that **Copy result** puts on the clipboard. Symbol lookup happens here, so
/// call it when the result is copied rather than on every snapshot.
enum ScrollCheckReport {
    static let version = 1

    static func text(summary: String, check: ScrollCheck, appPath: String) -> String {
        let reports = check.pauseReports
        let frames = reports.map { report in
            report.stall.flatMap { stall -> ThreadBacktrace.Frame? in
                let frames = ThreadBacktrace.symbolicate(stall.stack)
                return ThreadBacktrace.firstAppFrame(in: frames, appPath: appPath) ?? frames.first
            }
        }
        var lines = [summary]
        if !check.screens.isEmpty {
            lines.append("Screen: \(check.screens.joined(separator: " → "))")
        }
        lines.append("Settings: \(settingsName(check.settings))")
        if check.pauseCount > 0 {
            lines.append("Pauses by length: \(histogramText(check.pauseHistogram))")
        }
        lines += pauseDetails(reports, frames: frames)
        let symbolized = frames.compactMap { $0 }
        if !symbolized.isEmpty {
            lines.append("Images (symbolicate with atos -o <dSYM> -arch arm64 -l <load> <address>):")
            lines += ThreadBacktrace.imageLines(for: symbolized).map { "  \($0)" }
            lines.append("Demangle Swift names with: xcrun swift-demangle")
        }
        lines.append("From main-thread callback and run-loop timing, not rendered frames.")
        lines.append("JSON: \(json(check: check, reports: reports, frames: frames))")
        return lines.joined(separator: "\n")
    }

    /// One line per pause, longest first, naming the main-thread stall and app frame behind it.
    static func pauseDetails(_ reports: [ScrollCheck.PauseReport], frames: [ThreadBacktrace.Frame?]) -> [String] {
        guard !reports.isEmpty else { return [] }
        let pausesPerStall = Dictionary(grouping: reports.compactMap(\.stall), by: \.start).mapValues(\.count)
        let lines = zip(reports, frames).map { report, frame in
            let pause = String(format: "- %.0f ms at %.1f s: ", report.pause.duration * 1_000, report.offset)
            guard let stall = report.stall else {
                return pause + "no main-thread stall, so look at rendering or GPU work"
            }
            let shared = pausesPerStall[stall.start] ?? 1
            let busy = shared > 1
                ? String(format: "main thread never slept for %.0f ms, behind %d pauses", stall.duration * 1_000, shared)
                : String(format: "main thread busy %.0f ms", stall.duration * 1_000)
            guard let frame else { return pause + busy + ", no stack" }
            return pause + busy + ", in \(frame.line)"
        }
        return ["Pauses, longest first:"] + lines
    }

    static func histogramText(_ counts: [Int]) -> String {
        let labels = ["<50 ms", "50–149 ms", "150–249 ms", "250–499 ms", "≥500 ms"]
        return zip(labels, counts).map { "\($0) \($1)" }.joined(separator: ", ")
    }

    static func settingsName(_ settings: ScrollCheckSettings) -> String {
        var base = settings
        base.duration = ScrollCheckSettings.standard.duration
        base.countsOnlyScrolling = ScrollCheckSettings.standard.countsOnlyScrolling
        let name = base == .standard ? "standard" : base == .lenient ? "lenient" : "custom"
        let scope = settings.countsOnlyScrolling ? "scrolling time only" : "wall-clock time"
        return String(format: "%@, %.0f s of %@", name, settings.clampedDuration, scope)
    }

    private struct Payload: Encodable {
        struct Pause: Encodable {
            let offsetSeconds: Double
            let durationMs: Double
            let stallMs: Double?
            let appFrame: String?
        }

        let version: Int
        let observation: String?
        let settings: String
        let measuredSeconds: Double
        let pauseCount: Int
        let longestPauseMs: Double
        let lateMsPerSecond: Double?
        let callbackDelivery: Double?
        let pausesWithStalls: Int
        let pauseHistogram: [Int]
        let screens: [String]
        let lowPowerMode: Bool
        let thermalState: Int
        let debuggerAttached: Bool
        let pauses: [Pause]
    }

    static func json(
        check: ScrollCheck, reports: [ScrollCheck.PauseReport], frames: [ThreadBacktrace.Frame?]
    ) -> String {
        func round(_ value: Double, _ places: Double = 1) -> Double {
            (value * pow(10, places)).rounded() / pow(10, places)
        }
        let payload = Payload(
            version: version,
            observation: check.observation.map { "\($0)" },
            settings: settingsName(check.settings),
            measuredSeconds: round(check.elapsed, 2),
            pauseCount: check.pauseCount,
            longestPauseMs: round(check.longestPause * 1_000),
            lateMsPerSecond: check.lateMillisecondsPerSecond.map { round($0) },
            callbackDelivery: check.lowCallbackAchievement.map { round($0, 3) },
            pausesWithStalls: reports.filter { $0.stall != nil }.count,
            pauseHistogram: check.pauseHistogram,
            screens: check.screens,
            lowPowerMode: check.conditions.isLowPowerModeEnabled,
            thermalState: check.conditions.thermalState,
            debuggerAttached: check.conditions.isDebuggerAttached,
            pauses: zip(reports, frames).map { report, frame in
                Payload.Pause(
                    offsetSeconds: round(report.offset, 3), durationMs: round(report.pause.duration * 1_000),
                    stallMs: report.stall.map { round($0.duration * 1_000) }, appFrame: frame?.line
                )
            }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(payload)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}
