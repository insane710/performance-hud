// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PerformanceHUD",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "PerformanceHUD", targets: ["PerformanceHUD"])],
    targets: [
        .target(name: "PerformanceHUD"),
        .testTarget(name: "PerformanceHUDTests", dependencies: ["PerformanceHUD"])
    ]
)
