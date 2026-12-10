#if os(iOS)
import os
import UIKit

/// A display-link diagnostics overlay for one UIKit or SwiftUI window scene at a time.
@MainActor
public final class PerformanceHUD: NSObject {
    public static let shared = PerformanceHUD()

    private weak var scene: UIWindowScene?
    private var window: HUDWindow?
    private var monitor: FrameMonitor?
    private var stallMonitor: StallMonitor?

    /// Records the main thread's call stack when it stays busy for `stallStackThreshold` or
    /// longer, and writes it to the log (subsystem `PerformanceHUD`, category `Stalls`). The scroll
    /// check's copied result names the app frame behind each pause it can explain. Off by default
    /// because capture briefly suspends the main thread. Use it in debug and internal builds.
    public var capturesStallStacks = false {
        didSet {
            stallMonitor?.setCaptureThreshold(stackCaptureThreshold)
            if !capturesStallStacks {
                (window?.rootViewController as? HUDViewController)?.clearStall()
            }
        }
    }

    /// How long the main thread must stay busy before its stack is captured, in seconds. Values
    /// below 0.033 are raised to 0.033. Defaults to 0.075, short enough for most scroll hitches.
    /// The stack is read up to 10 ms after the threshold, so a stall must last a little longer
    /// than this to get one.
    public var stallStackThreshold: TimeInterval = 0.075 {
        didSet { stallMonitor?.setCaptureThreshold(stackCaptureThreshold) }
    }

    /// Thresholds for the Summary scroll check. Changes apply to the next check.
    public var scrollCheckSettings = ScrollCheckSettings.standard {
        didSet { controller?.plannedCheckDuration = scrollCheckSettings.clampedDuration }
    }

    private var controller: HUDViewController? { window?.rootViewController as? HUDViewController }

    /// A name for the screen being measured, included in scroll check results. When `nil`, the
    /// HUD names the top view controller in the scene, such as `FeedViewController`.
    public var screenName: String?

    private var stackCaptureThreshold: Double? {
        capturesStallStacks ? max(stallStackThreshold, StallMonitor.minimumCaptureThreshold) : nil
    }

    private override init() {
        super.init()
    }

    /// Shows the overlay in the supplied scene and enables sampling while that scene is active.
    public func show(in windowScene: UIWindowScene) {
        guard scene !== windowScene || window == nil else { return }
        hide()

        let controller = HUDViewController()
        controller.plannedCheckDuration = scrollCheckSettings.clampedDuration
        let monitor = FrameMonitor(scene: windowScene, screenName: { [weak self] in
            self?.currentScreenName()
        }) { [weak controller] metrics, scrollCheck in
            controller?.update(metrics, scrollCheck: scrollCheck)
        }
        controller.onGraphVisibilityChange = { [weak monitor] isVisible in
            monitor?.setGraphVisible(isVisible)
        }
        controller.onScrollCheckAction = { [weak self, weak monitor] in
            guard let self else { return }
            monitor?.toggleScrollCheck(settings: scrollCheckSettings)
        }

        let hudWindow = HUDWindow(windowScene: windowScene)
        hudWindow.backgroundColor = .clear
        hudWindow.windowLevel = .alert + 1
        hudWindow.rootViewController = controller
        scene = windowScene
        window = hudWindow
        self.monitor = monitor
        resetMetrics()

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(sceneDidActivate), name: UIScene.didActivateNotification,
                           object: windowScene)
        center.addObserver(self, selector: #selector(sceneDidPause), name: UIScene.willDeactivateNotification,
                           object: windowScene)
        center.addObserver(self, selector: #selector(sceneDidPause), name: UIScene.didEnterBackgroundNotification,
                           object: windowScene)
        center.addObserver(self, selector: #selector(sceneDidDisconnect), name: UIScene.didDisconnectNotification,
                           object: windowScene)
        hudWindow.isHidden = false
        if windowScene.activationState == .foregroundActive { sceneDidActivate() }
    }

    /// Disables sampling and removes the overlay.
    public func hide() {
        NotificationCenter.default.removeObserver(self)
        window?.isHidden = true
        stopStallMonitor()
        monitor?.stop()
        window = nil
        monitor = nil
        scene = nil
    }

    /// Clears the callback baseline, rolling history, and retained hitch indicator.
    public func resetMetrics() {
        monitor?.reset()
        (window?.rootViewController as? HUDViewController)?.clearStall()
    }

    @objc private func sceneDidActivate() {
        monitor?.start()
        startStallMonitor()
    }

    @objc private func sceneDidPause() {
        stopStallMonitor()
        monitor?.stop()
    }

    @objc private func sceneDidDisconnect() { hide() }

    private func currentScreenName() -> String? {
        if let screenName { return screenName }
        let windows = scene?.windows.filter { !($0 is HUDWindow) && !$0.isHidden } ?? []
        var controller = (windows.first(where: \.isKeyWindow) ?? windows.last)?.rootViewController
        while let child = controller.flatMap(Self.visibleChild) { controller = child }
        // Drop generic arguments, which are long for SwiftUI hosting controllers.
        return controller.map { String(describing: type(of: $0)).prefix { $0 != "<" } }.map(String.init)
    }

    private static func visibleChild(of controller: UIViewController) -> UIViewController? {
        if let presented = controller.presentedViewController, !presented.isBeingDismissed { return presented }
        if let navigation = controller as? UINavigationController { return navigation.topViewController }
        if let tabs = controller as? UITabBarController { return tabs.selectedViewController }
        return nil
    }

    /// Stall timing always runs while sampling so the scroll check can match pauses to stalls.
    /// Only stack capture is opt-in.
    private func startStallMonitor() {
        guard stallMonitor == nil, window != nil else { return }
        let stallMonitor = StallMonitor { [weak self] stall in
            self?.handle(stall)
        }
        stallMonitor.setCaptureThreshold(stackCaptureThreshold)
        self.stallMonitor = stallMonitor
        stallMonitor.start()
    }

    private func stopStallMonitor() {
        stallMonitor?.stop()
        stallMonitor = nil
    }

    private func handle(_ stall: MainThreadStall) {
        monitor?.recordStall(stall)
        Signposts.stall(stall)
        guard let threshold = stackCaptureThreshold, stall.duration >= threshold else { return }
        let milliseconds = Int((stall.duration * 1_000).rounded())
        (window?.rootViewController as? HUDViewController)?.showStall(milliseconds: milliseconds, stack: stall.stack)
        guard !stall.stack.isEmpty else { return }
        // Symbol lookup stays off the main thread so reporting does not add to the delay.
        let stack = stall.stack
        DispatchQueue.global(qos: .utility).async {
            let logger = Logger(subsystem: "PerformanceHUD", category: "Stalls")
            logger.warning("Main thread busy for \(milliseconds) ms")
            for line in ThreadBacktrace.describe(stack) {
                logger.warning("\(line, privacy: .public)")
            }
        }
    }
}
#endif
