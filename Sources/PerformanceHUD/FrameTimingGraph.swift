#if os(iOS)
import UIKit

extension FrameHealth {
    var color: UIColor {
        switch self {
        case .green: UIColor(red: 0.36, green: 0.89, blue: 0.64, alpha: 1)
        case .yellow: UIColor(red: 1, green: 0.86, blue: 0.42, alpha: 1)
        case .orange: UIColor(red: 1, green: 0.62, blue: 0.34, alpha: 1)
        case .red: UIColor(red: 1, green: 0.43, blue: 0.46, alpha: 1)
        }
    }
}

@MainActor
final class FrameTimingGraph: UIView {
    private static let scale = 0.100
    private static let barColors = FrameHealthColors()
    private var bars: [FrameMetrics.GraphBar?] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = true
        backgroundColor = UIColor(white: 0.13, alpha: 1)
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { nil }

    func update(_ bars: [FrameMetrics.GraphBar?]) {
        guard self.bars != bars else { return }
        self.bars = bars
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.setFillColor(backgroundColor?.cgColor ?? UIColor.black.cgColor)
        context.fill(bounds)
        let barWidth = bounds.width / CGFloat(FrameMetrics.graphBarCount)
        for (index, bar) in bars.enumerated() {
            guard let bar else { continue }
            let height = max(1, bounds.height * CGFloat(min(1, bar.interval / Self.scale)))
            context.setFillColor(Self.barColors.values[bar.health.rawValue])
            context.fill(CGRect(
                x: CGFloat(index) * barWidth, y: bounds.height - height,
                width: max(1, barWidth - 1), height: height
            ))
        }
    }

    private struct FrameHealthColors {
        let values = [FrameHealth.green, .yellow, .orange, .red].map { $0.color.cgColor }
    }
}
#endif
