// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "W1dget",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "W1dget", targets: ["W1dget"]),
        .executable(name: "w1dgetctl", targets: ["w1dgetctl"])
    ],
    targets: [
        .target(name: "W1dgetCore"),
        .executableTarget(
            name: "W1dget",
            dependencies: ["W1dgetCore"],
            resources: [
                .copy("Resources/ExampleWidgets")
            ]
        ),
        .executableTarget(
            name: "w1dgetctl",
            dependencies: ["W1dgetCore"]
        )
    ]
)
