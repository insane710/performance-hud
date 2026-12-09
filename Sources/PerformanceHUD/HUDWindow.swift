#if os(iOS)
import UIKit

@MainActor
final class HUDWindow: UIWindow {
    override var canBecomeKey: Bool { false }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let controller = rootViewController as? HUDViewController,
              controller.containsPanel(at: convert(point, to: controller.view)) else { return nil }
        return super.hitTest(point, with: event)
    }
}
#endif
