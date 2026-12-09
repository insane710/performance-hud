#if os(iOS)
import UIKit
import XCTest
@testable import PerformanceHUD

@MainActor
final class HUDViewControllerTests: XCTestCase {
    func testIdenticalSecondResultDoesNotStartAsCopied() throws {
        let controller = HUDViewController()
        controller.loadViewIfNeeded()
        let mode = try button("PerformanceHUD.mode", in: controller.view)
        let copy = try button("PerformanceHUD.copyResult", in: controller.view)
        try tap(mode, on: controller)

        var finished = ScrollCheck(startedAt: 0)
        finished.recordInterval(from: 0, to: 10, expectedPeriod: nil)
        let metrics = FrameMetrics.empty(maximumRefreshRate: 60)
        controller.update(metrics, scrollCheck: finished)
        try tap(copy, on: controller)
        XCTAssertEqual(copy.title(for: .normal), "Copied")

        controller.update(metrics, scrollCheck: ScrollCheck(startedAt: 20))
        controller.update(metrics, scrollCheck: finished)
        XCTAssertEqual(copy.title(for: .normal), "Copy result")
        XCTAssertFalse(copy.isHidden)
    }

    private func button(_ identifier: String, in view: UIView) throws -> UIButton {
        func find(_ view: UIView) -> UIButton? {
            if let button = view as? UIButton, button.accessibilityIdentifier == identifier { return button }
            return view.subviews.lazy.compactMap(find).first
        }
        return try XCTUnwrap(find(view), identifier)
    }

    /// Package tests have no host application to route control events, so call the action directly.
    private func tap(_ button: UIButton, on target: NSObject) throws {
        let action = try XCTUnwrap(button.actions(forTarget: target, forControlEvent: .touchUpInside)?.first)
        target.perform(NSSelectorFromString(action))
    }
}
#endif
