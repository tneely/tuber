// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "TuberKit",
    // macOS is only here so the tests run without a simulator.
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "TuberKit", targets: ["TuberKit"])],
    targets: [
        .target(name: "TuberKit"),
        .testTarget(name: "TuberKitTests", dependencies: ["TuberKit"]),
    ]
)
