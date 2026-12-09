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
    private let publish: (FrameMetrics, ScrollCheck?) -> Void

    init(scene: UIWindowScene, publish: @escaping (FrameMetrics, ScrollCheck?) -> Void) {
        self.scene = scene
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
        publishSnapshot()
    }

    func reset() {
        sampling.reset()
        publishSnapshot()
    }

    func setGraphVisible(_ isVisible: Bool) {
        includeGraph = isVisible
        publishSnapshot()
    }

    func toggleScrollCheck() {
        sampling.toggleScrollCheck(at: CACurrentMediaTime())
        publishSnapshot()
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
        let arrival = CACurrentMediaTime()
        guard let scene else {
            stop()
            return
        }
        if scene.screen !== sampledScreen {
            stop()
            start()
            return
        }
        if sampling.record(at: arrival, scheduledInterval: displayLink.targetTimestamp - displayLink.timestamp) {
            publishSnapshot()
        }
    }

    private func publishSnapshot() {
        publish(sampling.snapshot(
            maximumRefreshRate: scene?.screen.maximumFramesPerSecond ?? 0, includeGraph: includeGraph
        ), sampling.scrollCheck)
    }
}
#endif
