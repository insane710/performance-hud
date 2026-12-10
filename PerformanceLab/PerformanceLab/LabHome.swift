import PerformanceHUD
import SwiftUI
import UIKit

@MainActor
final class LabControls: ObservableObject {
    @Published var stallMilliseconds = 100
    @Published private(set) var hudVisible = false
    @Published private(set) var isRepeating = false
    @Published var capturesStallStacks = false {
        didSet { PerformanceHUD.shared.capturesStallStacks = capturesStallStacks }
    }

    private weak var scene: UIWindowScene?
    private var periodicTask: Task<Void, Never>?

    init(scene: UIWindowScene) {
        self.scene = scene
    }

    func showHUD() {
        guard let scene else { return }
        PerformanceHUD.shared.show(in: scene)
        hudVisible = true
    }

    func hideHUD() {
        PerformanceHUD.shared.hide()
        hudVisible = false
    }

    func resetHUD() {
        PerformanceHUD.shared.resetMetrics()
    }

    func stallOnce() {
        Thread.sleep(forTimeInterval: Double(stallMilliseconds) / 1_000)
    }

    func startPeriodicStalls() {
        guard periodicTask == nil else { return }
        isRepeating = true
        periodicTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    return
                }
                guard let self else { return }
                self.stallOnce()
            }
        }
    }

    func stopPeriodicStalls() {
        periodicTask?.cancel()
        periodicTask = nil
        isRepeating = false
    }
}

struct LabHome: View {
    enum Route {
        case collection, list, modal
    }

    @ObservedObject var controls: LabControls
    let open: (Route) -> Void

    var body: some View {
        List {
            Section("Scrolling") {
                destination("UIKit Collection", icon: "square.grid.2x2", route: .collection)
                destination("SwiftUI Lazy List", icon: "list.bullet", route: .list)
            }
            Section("Presentation") {
                destination("Present Modal", icon: "rectangle.on.rectangle", route: .modal)
            }
            Section {
                Picker("Stall duration", selection: $controls.stallMilliseconds) {
                    ForEach([16, 33, 50, 100, 250, 500], id: \.self) { duration in
                        Text("\(duration) ms").tag(duration)
                    }
                }
                Button("Stall Once") { controls.stallOnce() }
                Toggle("Repeat Stalls", isOn: Binding(
                    get: { controls.isRepeating },
                    set: { $0 ? controls.startPeriodicStalls() : controls.stopPeriodicStalls() }
                ))
            } header: {
                Text("Main-thread Stalls")
            } footer: {
                Text("Repeated stalls run about once a second and continue as you navigate.")
            }
            Section("Performance HUD") {
                Button(controls.hudVisible ? "Hide HUD" : "Show HUD") {
                    if controls.hudVisible { controls.hideHUD() } else { controls.showHUD() }
                }
                Button("Reset Metrics") { controls.resetHUD() }
                    .disabled(!controls.hudVisible)
                Toggle("Capture Stall Stacks", isOn: $controls.capturesStallStacks)
            }
        }
    }

    private func destination(_ title: String, icon: String, route: Route) -> some View {
        Button {
            open(route)
        } label: {
            HStack {
                Label(title, systemImage: icon)
                    .foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
    }
}

struct LazyListDemo: View {
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(0..<400) { index in
                    HStack(spacing: 14) {
                        let palette = DemoContent.palette(at: index)
                        Image(systemName: palette.symbol)
                            .font(.title3)
                            .frame(width: 48, height: 48)
                            .background(Color(uiColor: palette.color).opacity(0.22), in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Field note \(index + 1)").font(.headline)
                            Text(palette.title).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 9)
                    Divider()
                }
            }
            .padding(.horizontal, 16)
        }
        .accessibilityIdentifier("LazyListContent")
    }
}
