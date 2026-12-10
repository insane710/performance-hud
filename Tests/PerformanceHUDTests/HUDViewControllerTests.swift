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

    func testWarningLineSitsBetweenEvidenceAndButtons() throws {
        let controller = HUDViewController()
        controller.view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        controller.loadViewIfNeeded()
        try tap(try button("PerformanceHUD.mode", in: controller.view), on: controller)

        var finished = ScrollCheck(startedAt: 0)
        finished.noteConditions(.init(isLowPowerModeEnabled: true, thermalState: 2, isDebuggerAttached: false))
        finished.recordInterval(from: 0, to: 10, expectedPeriod: nil)
        controller.update(.empty(maximumRefreshRate: 60), scrollCheck: finished)
        controller.view.layoutIfNeeded()

        let warning = try label("PerformanceHUD.summaryWarning", in: controller.view)
        let evidence = try label("PerformanceHUD.summaryEvidence", in: controller.view)
        let check = try button("PerformanceHUD.scrollCheck", in: controller.view)
        XCTAssertFalse(warning.isHidden)
        XCTAssertEqual(warning.text, "Thermal: serious · Low Power Mode")
        XCTAssertGreaterThanOrEqual(warning.frame.minY, evidence.frame.maxY)
        XCTAssertGreaterThanOrEqual(check.frame.minY, warning.frame.maxY)
        XCTAssertLessThanOrEqual(check.frame.maxY, check.superview?.bounds.height ?? 0)
    }

    private func label(_ identifier: String, in view: UIView) throws -> UILabel {
        func find(_ view: UIView) -> UILabel? {
            if let label = view as? UILabel, label.accessibilityIdentifier == identifier { return label }
            return view.subviews.lazy.compactMap(find).first
        }
        return try XCTUnwrap(find(view), identifier)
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
