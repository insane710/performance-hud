#if os(iOS)
import QuartzCore
import UIKit

@MainActor
final class FrameMonitor {
    @MainActor
    private final class Target: NSObject {
        weak var monitor: FrameMonitor?

        @objc func tick(_ link: CADisplayLink) {
            monitor?.tick(link)
        }
    }

    private weak var scene: UIWindowScene?
    private weak var sampledScreen: UIScreen?
    private let target = Target()
    private var link: CADisplayLink?
    private var sampling = FrameSamplingSession()
    private var includeGraph = true
    private var signposts = Signposts()
    private let publish: (FrameMetrics, ScrollCheck?) -> Void
    private let screenName: () -> String?
    /// UIKit keeps the main run loop in this mode while a scroll view tracks a touch or decelerates.
    private let trackingMode = CFRunLoopMode(RunLoop.Mode.tracking.rawValue as CFString)

    init(
        scene: UIWindowScene, screenName: @escaping () -> String?,
        publish: @escaping (FrameMetrics, ScrollCheck?) -> Void
    ) {
        self.scene = scene
        self.screenName = screenName
        self.publish = publish
        target.monitor = self
    }

    isolated deinit {
        link?.invalidate()
    }

    func start() {
        guard link == nil, let scene, let displayLink = makeDisplayLink(for: scene) else { return }
        sampledScreen = scene.screen
        sampling.start()
        link = displayLink
        displayLink.add(to: .main, forMode: .common)
    }

    func stop() {
        link?.invalidate()
        link = nil
        sampledScreen = nil
        sampling.stop()
        signposts.update(for: sampling.scrollCheck, isScrolling: false)
        publishSnapshot()
    }

    func reset() {
        sampling.reset()
        signposts.update(for: sampling.scrollCheck, isScrolling: false)
        publishSnapshot()
    }

    func setGraphVisible(_ isVisible: Bool) {
        includeGraph = isVisible
        publishSnapshot()
    }

    func toggleScrollCheck(settings: ScrollCheckSettings) {
        sampling.toggleScrollCheck(at: CACurrentMediaTime(), settings: settings)
        signposts.update(for: sampling.scrollCheck, isScrolling: false)
        publishSnapshot()
    }

    /// Adds a main-thread stall to the running scroll check, if any. It shows on the next snapshot.
    func recordStall(_ stall: MainThreadStall) {
        sampling.recordStall(stall)
    }

    private func makeDisplayLink(for scene: UIWindowScene) -> CADisplayLink? {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            return scene.displayLink(target: target, selector: #selector(Target.tick(_:)))
        } else {
            return scene.screen.displayLink(withTarget: target, selector: #selector(Target.tick(_:)))
        }
        #else
        return scene.screen.displayLink(withTarget: target, selector: #selector(Target.tick(_:)))
        #endif
    }

    private func tick(_ displayLink: CADisplayLink) {
        // The link's timestamp is the refresh this callback belongs to, so lateness in running the
        // callback does not show up as a long interval. A blocked main thread still does, because
        // the next callback belongs to a later refresh.
        let arrival = displayLink.timestamp > 0 ? displayLink.timestamp : CACurrentMediaTime()
        guard let scene else {
            stop()
            return
        }
        if scene.screen !== sampledScreen {
            stop()
            start()
            return
        }
        let isScrolling = CFRunLoopCopyCurrentMode(CFRunLoopGetMain()) == trackingMode
        let shouldPublish = sampling.record(
            at: arrival, scheduledInterval: displayLink.targetTimestamp - displayLink.timestamp, isScrolling: isScrolling
        )
        signposts.update(for: sampling.scrollCheck, isScrolling: isScrolling)
        if shouldPublish { publishSnapshot() }
    }

    private func publishSnapshot() {
        // Sample the context at most four times a second, and only while a check runs.
        if let check = sampling.scrollCheck, !check.isComplete {
            sampling.noteCheckContext(conditions: .current(), screen: screenName())
        }
        publish(sampling.snapshot(
            maximumRefreshRate: scene?.screen.maximumFramesPerSecond ?? 0, includeGraph: includeGraph
        ), sampling.scrollCheck)
    }
}
#endif
