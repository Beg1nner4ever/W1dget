// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "W1dgetKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "W1dgetKit", targets: ["W1dgetKit"]),
        .executable(name: "w1dget", targets: ["w1dget"]),
    ],
    targets: [
        .target(name: "W1dgetKit", path: "Sources/W1dgetKit"),
        .executableTarget(
            name: "w1dget",
            dependencies: ["W1dgetKit"],
            path: "Sources/w1dget"
        ),
        .testTarget(
            name: "W1dgetKitTests",
            dependencies: ["W1dgetKit"],
            path: "Tests/W1dgetKitTests",
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v5]
)
