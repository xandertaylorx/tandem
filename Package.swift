// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Tandem",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "TandemCore"),
        .executableTarget(name: "Tandem", dependencies: ["TandemCore"]),
        .testTarget(name: "TandemCoreTests", dependencies: ["TandemCore"]),
    ]
)
