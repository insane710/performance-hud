#if os(iOS)
import UIKit

@MainActor
final class HUDViewController: UIViewController {
    private enum Mode {
        case details, summary
    }

    private struct Stall {
        let milliseconds: Int
        let stack: [UInt]
    }

    private static let liveDiameter: CGFloat = 72
    private static let secondaryColor = UIColor(white: 0.74, alpha: 1)

    private let panel = UIView()
    private let header = UIView()
    private let details = UIView()
    private let summary = UIView()
    private let rate = HUDViewController.label(size: 14, weight: .semibold)
    private let rateCaption = HUDViewController.label(size: 10)
    private let history = HUDViewController.label(size: 11, weight: .semibold)
    private let graph = FrameTimingGraph()
    private let graphSpan = HUDViewController.label(size: 9)
    private let stallButton = UIButton(type: .system)
    private let toggle = UIButton(type: .system)
    private let modeButton = UIButton(type: .system)
    private let liveFPS = UIButton(type: .custom)
    private let liveFPSLabel = HUDViewController.label(size: 20, weight: .semibold)
    private let liveCaption = HUDViewController.label(size: 9)
    private let liveRemaining = HUDViewController.label(size: 9)
    private let progressTrack = CAShapeLayer()
    private let progress = CAShapeLayer()
    private let summaryHeadline = HUDViewController.label(size: 17, weight: .semibold)
    private let summaryEvidence = HUDViewController.label(size: 13)
    private let summaryWarning = HUDViewController.label(size: 12, weight: .semibold)
    private let checkButton = UIButton(type: .system)
    private let copyButton = UIButton(type: .system)
    private var position = CGPoint(x: 1, y: 0)
    private var isCollapsed = false
    private var mode: Mode = .details
    private var isCheckRunning = false
    private var showsCheckControls = false
    private var stall: Stall?
    private var resultText: String?
    /// The finished check behind `resultText`. Its pause details are symbolicated only on copy.
    private var resultCheck: ScrollCheck?

    private var showsLiveFPS: Bool {
        mode == .summary && isCheckRunning && !showsCheckControls
    }

    /// Seconds of scrolling the next check collects, for the idle prompt.
    var plannedCheckDuration = ScrollCheckSettings.standard.clampedDuration {
        didSet { if isViewLoaded, mode == .summary { layoutPanel() } }
    }
    var onGraphVisibilityChange: ((Bool) -> Void)?
    var onScrollCheckAction: (() -> Void)?

    override func loadView() {
        view = UIView()
        view.backgroundColor = .clear
        panel.backgroundColor = UIColor(white: 0.08, alpha: 0.96)
        panel.clipsToBounds = true

        view.addSubview(panel)
        panel.addSubview(header)
        panel.addSubview(details)
        panel.addSubview(summary)
        for child in [rate, rateCaption, modeButton, toggle, liveFPS] { header.addSubview(child) }
        for child in [history, graph, graphSpan, stallButton] { details.addSubview(child) }
        for child in [summaryHeadline, summaryEvidence, summaryWarning, checkButton, copyButton] {
            summary.addSubview(child)
        }

        rateCaption.textColor = Self.secondaryColor
        rateCaption.accessibilityIdentifier = "PerformanceHUD.cadence"
        history.accessibilityIdentifier = "PerformanceHUD.history"
        graphSpan.text = "10 s"
        graphSpan.textColor = Self.secondaryColor
        graphSpan.textAlignment = .right
        graphSpan.isAccessibilityElement = false
        stallButton.accessibilityIdentifier = "PerformanceHUD.stall"
        stallButton.titleLabel?.font = .systemFont(ofSize: 12, weight: .semibold)
        stallButton.tintColor = FrameHealth.orange.color
        stallButton.backgroundColor = UIColor(white: 0.17, alpha: 1)
        stallButton.layer.cornerRadius = 7
        stallButton.isHidden = true
        stallButton.addTarget(self, action: #selector(copyStall), for: .touchUpInside)
        toggle.tintColor = .white
        toggle.accessibilityIdentifier = "PerformanceHUD.toggle"
        toggle.addTarget(self, action: #selector(toggleCollapsed), for: .touchUpInside)
        modeButton.accessibilityIdentifier = "PerformanceHUD.mode"
        modeButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        modeButton.tintColor = UIColor(red: 0.67, green: 0.80, blue: 1, alpha: 1)
        modeButton.addTarget(self, action: #selector(toggleMode), for: .touchUpInside)
        configureLiveFPS()

        summaryHeadline.accessibilityIdentifier = "PerformanceHUD.summaryHeadline"
        summaryHeadline.accessibilityTraits.insert(.header)
        summaryEvidence.accessibilityIdentifier = "PerformanceHUD.summaryEvidence"
        summaryEvidence.numberOfLines = 4
        summaryEvidence.textColor = UIColor(white: 0.82, alpha: 1)
        summaryWarning.accessibilityIdentifier = "PerformanceHUD.summaryWarning"
        summaryWarning.textColor = FrameHealth.orange.color
        summaryWarning.isHidden = true
        checkButton.accessibilityIdentifier = "PerformanceHUD.scrollCheck"
        checkButton.addTarget(self, action: #selector(scrollCheckTapped), for: .touchUpInside)
        copyButton.accessibilityIdentifier = "PerformanceHUD.copyResult"
        copyButton.addTarget(self, action: #selector(copyResult), for: .touchUpInside)
        for button in [checkButton, copyButton] {
            button.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
            button.tintColor = .white
            button.backgroundColor = UIColor(red: 0.20, green: 0.30, blue: 0.48, alpha: 1)
            button.layer.cornerRadius = 8
        }
        copyButton.isHidden = true

        updateChrome()
        header.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(drag(_:))))
        update(.empty(maximumRefreshRate: 0), scrollCheck: nil)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutPanel()
    }

    func containsPanel(at point: CGPoint) -> Bool {
        panel.frame.contains(point)
    }

    func update(_ metrics: FrameMetrics, scrollCheck: ScrollCheck?) {
        loadViewIfNeeded()
        let checkWasRunning = isCheckRunning
        isCheckRunning = scrollCheck.map { !$0.isComplete } ?? false
        if !isCheckRunning { showsCheckControls = false }
        if isCheckRunning && !checkWasRunning {
            // Forget the last result so an identical one does not inherit "Copied".
            resultText = nil
            resultCheck = nil
            copyButton.isHidden = true
            setTitle(copyButton, "Copy result")
        }
        if mode == .summary && checkWasRunning != isCheckRunning {
            updateChrome()
            layoutPanel()
        }

        let observed = metrics.observedCallbackRate.map { String(format: "%.0f", $0) } ?? "–"
        let rateColor = metrics.health?.color ?? .white
        if showsLiveFPS, let scrollCheck {
            updateLiveFPS(observed, color: rateColor, check: scrollCheck)
            return
        }
        if mode == .summary {
            updateSummary(scrollCheck)
            return
        }
        let hasHitch = metrics.recentSevereHitch != nil
        set(rate, "\(observed) FPS\(hasHitch && isCollapsed ? " !" : "")")
        if rate.textColor != rateColor { rate.textColor = rateColor }
        rate.accessibilityLabel = "\(observed) callback FPS"
        rate.accessibilityValue = hasHitch && isCollapsed ? "Recent severe hitch" : nil
        updateCaption(metrics)

        guard !isCollapsed else { return }
        let worst = metrics.worstCallbackInterval.map { String(format: "%.0f", $0 * 1_000) } ?? "–"
        let late = metrics.lateMillisecondsPerSecond.map { String(format: "%.0f", $0) } ?? "–"
        set(history, "Worst \(worst) ms  ·  Hitch \(late) ms/s")
        let historyColor = hasHitch ? FrameHealth.red.color : UIColor.white
        if history.textColor != historyColor { history.textColor = historyColor }
        history.accessibilityValue = hasHitch ? "Recent severe hitch" : nil
        graph.update(metrics.graph)
    }

    /// Shows the scheduled cadence, and the screen maximum only when the two differ.
    private func updateCaption(_ metrics: FrameMetrics) {
        guard let scheduled = metrics.scheduledCadence.map({ Int($0.rounded()) }) else {
            set(rateCaption, "callback")
            rateCaption.accessibilityLabel = "Scheduled rate unknown"
            return
        }
        let maximum = metrics.maximumRefreshRate
        let differs = maximum > 0 && maximum != scheduled
        set(rateCaption, differs ? "callback  ·  \(scheduled) of \(maximum) Hz" : "callback  ·  \(scheduled) Hz")
        let screen = maximum > 0 ? ", screen maximum \(maximum) hertz" : ""
        rateCaption.accessibilityLabel = "Scheduled \(scheduled) hertz\(screen)"
    }

    /// Keeps the latest stall available to copy from Details until it is replaced or cleared.
    func showStall(milliseconds: Int, stack: [UInt]) {
        loadViewIfNeeded()
        stall = Stall(milliseconds: milliseconds, stack: stack)
        let title = "Stall \(milliseconds) ms  ·  \(stack.isEmpty ? "No stack" : "Copy stack")"
        setTitle(stallButton, title)
        stallButton.isEnabled = !stack.isEmpty
        stallButton.isHidden = false
        layoutPanel()
    }

    func clearStall() {
        stall = nil
        stallButton.isHidden = true
        if isViewLoaded { layoutPanel() }
    }

    private func configureLiveFPS() {
        for label in [liveFPSLabel, liveCaption, liveRemaining] {
            label.textAlignment = .center
            label.isAccessibilityElement = false
            liveFPS.addSubview(label)
        }
        liveCaption.text = "callback"
        liveCaption.textColor = Self.secondaryColor
        liveRemaining.textColor = Self.secondaryColor

        let center = CGPoint(x: Self.liveDiameter / 2, y: Self.liveDiameter / 2)
        let ring = UIBezierPath(
            arcCenter: center, radius: Self.liveDiameter / 2 - 3,
            startAngle: -.pi / 2, endAngle: 3 * .pi / 2, clockwise: true
        ).cgPath
        for layer in [progressTrack, progress] {
            layer.path = ring
            layer.fillColor = nil
            layer.lineWidth = 3
            liveFPS.layer.addSublayer(layer)
        }
        progressTrack.strokeColor = UIColor(white: 0.28, alpha: 1).cgColor
        progress.strokeColor = UIColor(red: 0.67, green: 0.80, blue: 1, alpha: 1).cgColor
        progress.strokeEnd = 0

        liveFPS.accessibilityIdentifier = "PerformanceHUD.liveFPS"
        liveFPS.accessibilityHint = "Opens scroll check controls"
        liveFPS.addTarget(self, action: #selector(revealCheckControls), for: .touchUpInside)
    }

    private func updateLiveFPS(_ observed: String, color: UIColor, check: ScrollCheck) {
        set(liveFPSLabel, observed)
        if liveFPSLabel.textColor != color { liveFPSLabel.textColor = color }
        let remaining = Int(ceil(check.duration - check.elapsed))
        set(liveRemaining, "\(remaining) s left")
        liveFPS.accessibilityValue = observed
        liveFPS.accessibilityLabel = "Callback FPS, scroll check running, \(Self.seconds(remaining)) left"
        // Step the ring with each snapshot; an animation would add rendering work to the measurement.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        progress.strokeEnd = CGFloat(check.elapsed / check.duration)
        CATransaction.commit()
    }

    private func updateSummary(_ check: ScrollCheck?) {
        let headline: String
        let evidence: String
        let action: String
        var headlineColor: UIColor = .white
        var result: String?
        var resultCheck: ScrollCheck?
        var warning: String?

        if let check, let observation = check.observation {
            switch observation {
            case .uneven:
                headline = "Uneven scrolling"
                headlineColor = FrameHealth.red.color
            case .occasionalPauses:
                headline = "Occasional pauses"
                headlineColor = FrameHealth.yellow.color
            case .steady:
                headline = "Mostly steady"
                headlineColor = FrameHealth.green.color
            case .insufficientData:
                headline = "Too little data"
            }
            if observation == .insufficientData {
                evidence = String(
                    format: "Scrolled for %.0f of %.0f seconds before the check ran out of time. Keep scrolling during the check.",
                    check.elapsed, check.duration
                )
            } else {
                let pauses = check.pauseCount == 1 ? "1 pause" : "\(check.pauseCount) pauses"
                let reports = check.pauseCount > 0 ? check.pauseReports : []
                let explained = reports.filter { $0.stall != nil }.count
                let stalls = reports.isEmpty ? "" : "\nMain-thread stalls: \(explained) of \(reports.count)"
                let longest = check.pauseCount > 0
                    ? String(format: "\nLongest pause: %.2f seconds", check.longestPause) : ""
                let delivery = check.lowCallbackAchievement
                    .map { String(format: "\nCallback delivery: %.0f%% of target", $0 * 100) }
                let late = check.lateMillisecondsPerSecond
                    .map { String(format: "\nHitch: %.0f ms/s", $0) } ?? ""
                let span = String(format: "%.0f seconds", check.elapsed)
                let measured = check.settings.countsOnlyScrolling ? "\(span) of scrolling" : span
                evidence = "\(pauses) in \(measured)\(stalls)\(longest)\(delivery ?? late)"
            }
            let warnings = check.conditions.warnings
            warning = warnings.isEmpty ? nil : warnings.joined(separator: " · ")
            result = """
            PerformanceHUD scroll check: \(headline)
            \(evidence)\(warning.map { "\nConditions: \($0)" } ?? "")
            """
            resultCheck = check
            action = "Run again"
        } else if let check {
            headline = "Checking scroll"
            let remaining = Int(ceil(check.duration - check.elapsed))
            evidence = check.settings.countsOnlyScrolling
                ? "Keep scrolling. \(Self.seconds(remaining)) of scrolling left."
                : "Keep scrolling. \(Self.seconds(remaining)) left."
            action = "Cancel check"
        } else {
            headline = "Check scroll performance"
            evidence = "Scroll the affected screen for \(Self.seconds(Int(plannedCheckDuration.rounded())))."
            action = "Start check"
        }

        if resultText != result {
            resultText = result
            self.resultCheck = resultCheck
            setTitle(copyButton, "Copy result")
            copyButton.isHidden = result == nil
            layoutPanel()
        }
        if summaryWarning.text != warning || summaryWarning.isHidden != (warning == nil) {
            summaryWarning.text = warning
            summaryWarning.isHidden = warning == nil
            layoutPanel()
        }
        set(rate, isCollapsed ? headline : "Scroll check")
        let rateColor = isCollapsed ? headlineColor : UIColor.white
        if rate.textColor != rateColor { rate.textColor = rateColor }
        rate.accessibilityLabel = nil
        rate.accessibilityValue = nil
        guard !isCollapsed else { return }
        set(summaryHeadline, headline)
        if summaryHeadline.textColor != headlineColor { summaryHeadline.textColor = headlineColor }
        set(summaryEvidence, evidence)
        if checkButton.title(for: .normal) != action { setTitle(checkButton, action) }
    }

    private static func seconds(_ count: Int) -> String {
        count == 1 ? "1 second" : "\(count) seconds"
    }

    private static func label(size: CGFloat, weight: UIFont.Weight = .regular) -> UILabel {
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: size, weight: weight)
        label.textColor = .white
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.75
        return label
    }

    private func set(_ label: UILabel, _ text: String) {
        if label.text != text { label.text = text }
    }

    /// System buttons cross-fade title changes, which briefly leaves them blank.
    private func setTitle(_ button: UIButton, _ title: String) {
        UIView.performWithoutAnimation {
            button.setTitle(title, for: .normal)
            button.layoutIfNeeded()
        }
    }

    private var placement: CGRect {
        let safe = view.safeAreaLayoutGuide.layoutFrame.insetBy(dx: 8, dy: 8)
        return safe.isEmpty ? view.bounds : safe
    }

    private func layoutPanel() {
        let available = placement
        let showsLiveFPS = self.showsLiveFPS
        let regularWidth: CGFloat = isCollapsed ? 184 : 256
        let width = min(showsLiveFPS ? Self.liveDiameter : regularWidth, available.width)
        let detailsHeight: CGFloat = stall == nil ? 70 : 106
        let warningHeight: CGFloat = summaryWarning.isHidden ? 0 : 16
        let expandedHeight: CGFloat = mode == .summary ? 200 + warningHeight : 44 + detailsHeight
        let regularHeight: CGFloat = isCollapsed ? 44 : expandedHeight
        let height = showsLiveFPS ? Self.liveDiameter : regularHeight
        let x = available.minX + position.x * max(0, available.width - width)
        let y = available.minY + position.y * max(0, available.height - height)
        panel.frame = CGRect(x: x, y: y, width: width, height: height)
        panel.layer.cornerRadius = showsLiveFPS ? Self.liveDiameter / 2 : 12
        header.frame = CGRect(x: 0, y: 0, width: width, height: showsLiveFPS ? height : 44)
        liveFPS.frame = header.bounds
        liveFPSLabel.frame = CGRect(x: 10, y: 12, width: width - 20, height: 24)
        liveCaption.frame = CGRect(x: 10, y: 36, width: width - 20, height: 11)
        liveRemaining.frame = CGRect(x: 10, y: 48, width: width - 20, height: 11)
        guard !showsLiveFPS else { return }
        let modeWidth: CGFloat = isCollapsed ? 0 : 72
        let titleWidth = max(0, width - 54 - modeWidth)
        rate.frame = mode == .details
            ? CGRect(x: 10, y: 6, width: titleWidth, height: 19)
            : CGRect(x: 10, y: 0, width: titleWidth, height: 44)
        rateCaption.frame = CGRect(x: 10, y: 25, width: titleWidth, height: 13)
        modeButton.frame = CGRect(x: max(0, width - 44 - modeWidth), y: 0, width: modeWidth, height: 44)
        toggle.frame = CGRect(x: max(0, width - 44), y: 0, width: 44, height: 44)
        details.frame = CGRect(x: 0, y: 44, width: width, height: detailsHeight)
        let contentWidth = max(0, width - 20)
        history.frame = CGRect(x: 10, y: 0, width: contentWidth, height: 16)
        graph.frame = CGRect(x: 10, y: 20, width: contentWidth, height: 42)
        graphSpan.frame = CGRect(x: 10, y: 21, width: max(0, contentWidth - 3), height: 11)
        stallButton.frame = CGRect(x: 10, y: 68, width: contentWidth, height: 30)
        summary.frame = CGRect(x: 0, y: 44, width: width, height: 156 + warningHeight)
        summaryHeadline.frame = CGRect(x: 10, y: 0, width: contentWidth, height: 24)
        summaryEvidence.frame = CGRect(x: 10, y: 29, width: contentWidth, height: 66)
        summaryWarning.frame = CGRect(x: 10, y: 97, width: contentWidth, height: 14)
        let checkWidth = resultText == nil ? contentWidth : max(0, (contentWidth - 8) / 2)
        checkButton.frame = CGRect(x: 10, y: 102 + warningHeight, width: checkWidth, height: 44)
        copyButton.frame = CGRect(x: 18 + checkWidth, y: 102 + warningHeight, width: checkWidth, height: 44)
    }

    @objc private func drag(_ gesture: UIPanGestureRecognizer) {
        guard gesture.state == .changed || gesture.state == .ended else { return }
        let delta = gesture.translation(in: view)
        let available = placement
        let rangeX = available.width - panel.bounds.width
        let rangeY = available.height - panel.bounds.height
        if rangeX > 0 {
            position.x = min(1, max(0, (panel.frame.minX + delta.x - available.minX) / rangeX))
        }
        if rangeY > 0 {
            position.y = min(1, max(0, (panel.frame.minY + delta.y - available.minY) / rangeY))
        }
        gesture.setTranslation(.zero, in: view)
        layoutPanel()
    }

    @objc private func toggleCollapsed() {
        if mode == .summary && isCheckRunning {
            showsCheckControls = false
        } else {
            isCollapsed.toggle()
        }
        presentationDidChange()
    }

    @objc private func toggleMode() {
        mode = mode == .details ? .summary : .details
        showsCheckControls = false
        presentationDidChange()
    }

    @objc private func revealCheckControls() {
        showsCheckControls = true
        isCollapsed = false
        presentationDidChange()
    }

    @objc private func scrollCheckTapped() {
        onScrollCheckAction?()
    }

    @objc private func copyResult() {
        guard let resultText else { return }
        UIPasteboard.general.string = resultCheck.map {
            ScrollCheckReport.text(summary: resultText, check: $0, appPath: Bundle.main.bundlePath)
        } ?? resultText
        setTitle(copyButton, "Copied")
    }

    @objc private func copyStall() {
        guard let stall else { return }
        let frames = ThreadBacktrace.symbolicate(stall.stack)
        UIPasteboard.general.string = """
        PerformanceHUD stall: main thread busy for \(stall.milliseconds) ms
        Demangle Swift names with: xcrun swift-demangle
        \(frames.map(\.line).joined(separator: "\n"))
        Images (symbolicate with atos -o <dSYM> -arch arm64 -l <load> <address>):
        \(ThreadBacktrace.imageLines(for: frames).joined(separator: "\n"))
        """
        setTitle(stallButton, "Stall \(stall.milliseconds) ms  ·  Copied")
    }

    private func presentationDidChange() {
        updateChrome()
        layoutPanel()
        onGraphVisibilityChange?(!isCollapsed && mode == .details)
    }

    private func updateChrome() {
        let compact = showsLiveFPS
        details.isHidden = isCollapsed || mode != .details
        summary.isHidden = compact || isCollapsed || mode != .summary
        rate.isHidden = compact
        rateCaption.isHidden = compact || mode != .details
        liveFPS.isHidden = !compact
        toggle.isHidden = compact
        modeButton.isHidden = compact || isCollapsed
        modeButton.setTitle(mode == .details ? "Summary" : "Details", for: .normal)
        rate.accessibilityIdentifier = mode == .details ? "PerformanceHUD.callbackRate" : "PerformanceHUD.summaryTitle"
        let symbol = isCollapsed ? "chevron.down" : "chevron.up"
        toggle.setImage(UIImage(systemName: symbol), for: .normal)
        if mode == .summary && isCheckRunning {
            toggle.accessibilityLabel = "Show just FPS"
        } else {
            toggle.accessibilityLabel = isCollapsed ? "Expand performance HUD" : "Collapse performance HUD"
        }
    }
}
#endif
