// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "ProductivityTimer",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TimerCore", targets: ["TimerCore"]),
        .executable(name: "ProductivityTimer", targets: ["ProductivityTimer"]),
    ],
    targets: [
        .target(name: "TimerCore", path: "Sources/TimerCore"),
        .executableTarget(
            name: "ProductivityTimer",
            dependencies: ["TimerCore"],
            path: "Sources/ProductivityTimer"
        ),
        .testTarget(
            name: "TimerCoreTests",
            dependencies: ["TimerCore"],
            path: "Tests/TimerCoreTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)
