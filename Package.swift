// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Location4Race",
    platforms: [.iOS(.v15), .macOS(.v14)],
    products: [.library(name: "Location4RaceCore", targets: ["Location4RaceCore"])],
    targets: [
        .target(name: "Location4RaceCore", path: "Sources/Location4RaceCore"),
        .testTarget(name: "Location4RaceCoreTests", dependencies: ["Location4RaceCore"], path: "Tests/Location4RaceCoreTests")
    ]
)
