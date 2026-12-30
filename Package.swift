// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Pagdandi",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "DashCore", targets: ["DashCore"]), .library(name: "DashLink", targets: ["DashLink"])],
    targets: [
        // Rules and maths only: no sockets, no clock, no Apple frameworks beyond Foundation.
        .target(name: "DashCore"),
        // The iPhone side of it: video encoder and sockets.
        .target(name: "DashLink", dependencies: ["DashCore"]),
        // Tests as a plain program, because Apple's command line tools alone cannot run XCTest.
        .executableTarget(name: "checks", dependencies: ["DashCore", "DashLink"]),
    ],
    swiftLanguageModes: [.v5]
)
