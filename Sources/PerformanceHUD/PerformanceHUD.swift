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
    private var watchdog: HangWatchdog?

    /// Records the main thread's call stack when it stops responding for 250 ms or more, and
    /// writes it to the log (subsystem `PerformanceHUD`, category `Hangs`). Off by default because
    /// capture briefly suspends the main thread. Use it in debug and internal builds.
    public var capturesHangStacks = false {
        didSet {
            if capturesHangStacks, scene?.activationState == .foregroundActive {
                startHangCapture()
            } else if !capturesHangStacks {
                stopHangCapture()
                (window?.rootViewController as? HUDViewController)?.clearHang()
            }
        }
    }

    private override init() {
        super.init()
    }

    /// Shows the overlay in the supplied scene and enables sampling while that scene is active.
    public func show(in windowScene: UIWindowScene) {
        guard scene !== windowScene || window == nil else { return }
        hide()

        let controller = HUDViewController()
        let monitor = FrameMonitor(scene: windowScene) { [weak controller] metrics, scrollCheck in
            controller?.update(metrics, scrollCheck: scrollCheck)
        }
        controller.onGraphVisibilityChange = { [weak monitor] isVisible in
            monitor?.setGraphVisible(isVisible)
        }
        controller.onScrollCheckAction = { [weak monitor] in
            monitor?.toggleScrollCheck()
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
        stopHangCapture()
        monitor?.stop()
        window = nil
        monitor = nil
        scene = nil
    }

    /// Clears the callback baseline, rolling history, and retained hitch indicator.
    public func resetMetrics() {
        monitor?.reset()
        (window?.rootViewController as? HUDViewController)?.clearHang()
    }

    @objc private func sceneDidActivate() {
        monitor?.start()
        if capturesHangStacks { startHangCapture() }
    }

    @objc private func sceneDidPause() {
        stopHangCapture()
        monitor?.stop()
    }

    @objc private func sceneDidDisconnect() { hide() }

    private func startHangCapture() {
        guard watchdog == nil, window != nil else { return }
        let watchdog = HangWatchdog { [weak self] duration, stack in
            self?.report(hang: duration, stack: stack)
        }
        self.watchdog = watchdog
        watchdog.start()
    }

    private func stopHangCapture() {
        watchdog?.stop()
        watchdog = nil
    }

    private func report(hang duration: Double, stack: [UInt]) {
        let milliseconds = Int((duration * 1_000).rounded())
        // The duration goes to the log and clipboard only. It starts at the watchdog's ping, so on
        // screen it would disagree with the callback gap shown beside it.
        (window?.rootViewController as? HUDViewController)?.showHang(milliseconds: milliseconds, stack: stack)
        // Symbol lookup stays off the main thread so reporting does not add to the delay.
        DispatchQueue.global(qos: .utility).async {
            let logger = Logger(subsystem: "PerformanceHUD", category: "Hangs")
            logger.warning("Main thread hung for at least \(milliseconds) ms")
            for line in ThreadBacktrace.describe(stack) {
                logger.warning("\(line, privacy: .public)")
            }
        }
    }
}
#endif
