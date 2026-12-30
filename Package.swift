// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Pagdandi",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "DashCore", targets: ["DashCore"]), .library(name: "DashLink", targets: ["DashLink"]), .library(name: "DashMap", targets: ["DashMap"]), .library(name: "Roads", targets: ["Roads"]), .library(name: "PagdandiApp", targets: ["PagdandiApp"])],
    targets: [
        // Rules and maths only: no sockets, no clock, no Apple frameworks beyond Foundation.
        .target(name: "DashCore"),
        // The iPhone side of it: video encoder and sockets.
        .target(name: "DashLink", dependencies: ["DashCore"]),
        // Offline map files, drawn on the processor because iPhones forbid the graphics chip while locked.
        .target(name: "DashMap", dependencies: ["DashCore", "Bytework"]),
        // Offline routes, turn instructions and place search.
        .target(name: "Roads", dependencies: ["DashCore"]),
        // The app: screens, location, voice, weather, music and downloads.
        .target(name: "PagdandiApp", dependencies: ["DashCore", "DashLink", "DashMap", "Roads"]),
        // Turns OpenStreetMap data into the road file that Roads reads. Runs on a computer.
        .executableTarget(name: "roadpack", dependencies: ["DashCore", "Roads", "Bytework"]),
        .target(name: "Bytework", linkerSettings: [.linkedLibrary("z")]),
        // Draws dash pictures to PNG files, to look at them without a bike.
        .executableTarget(name: "preview", dependencies: ["DashCore", "DashMap", "Roads"]),
        // Plans a route or finds a place from the command line.
        .executableTarget(name: "route", dependencies: ["DashCore", "Roads"]),
        // Shows the phone screens in a Mac window and saves a picture of them.
        .executableTarget(name: "trial", dependencies: ["PagdandiApp"]),
        // Tests as a plain program, because Apple's command line tools alone cannot run XCTest.
        .executableTarget(name: "checks", dependencies: ["DashCore", "DashLink", "DashMap", "Roads", "PagdandiApp"]),
    ],
    swiftLanguageModes: [.v5]
)
