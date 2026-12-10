#if os(iOS)
import os

/// Marks the scroll check in Instruments so its numbers can be compared with the system's own
/// hitch detection. Scrolling stretches inside a check are animation intervals, which the Hitches
/// instrument attributes hitches to. Pauses and stalls are events.
@MainActor
struct Signposts {
    static let signposter = OSSignposter(subsystem: "PerformanceHUD", category: "ScrollCheck")

    private var check: (startedAt: Double, state: OSSignpostIntervalState)?
    private var scrolling: OSSignpostIntervalState?
    private var reportedPauses = 0

    /// Call after every recorded callback and every check change. Does not allocate.
    mutating func update(for scrollCheck: ScrollCheck?, isScrolling: Bool) {
        let running = scrollCheck.flatMap { $0.isComplete ? nil : $0 }
        if let current = check, running?.startedAt != current.startedAt {
            endScrolling()
            Self.signposter.endInterval("Scroll check", current.state)
            check = nil
        }
        guard let running else { return }
        if check == nil {
            check = (running.startedAt, Self.signposter.beginInterval("Scroll check"))
            reportedPauses = 0
        }
        if isScrolling, scrolling == nil {
            scrolling = Self.signposter.beginAnimationInterval("Scrolling")
        } else if !isScrolling {
            endScrolling()
        }
        if running.pauseCount > reportedPauses, let pause = running.latestPause {
            reportedPauses = running.pauseCount
            Self.signposter.emitEvent("Pause", "\(Int((pause.duration * 1_000).rounded())) ms")
        }
    }

    private mutating func endScrolling() {
        guard let scrolling else { return }
        Self.signposter.endInterval("Scrolling", scrolling)
        self.scrolling = nil
    }

    static func stall(_ stall: MainThreadStall) {
        signposter.emitEvent("Stall", "\(Int((stall.duration * 1_000).rounded())) ms")
    }
}
#endif
