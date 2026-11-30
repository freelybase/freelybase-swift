// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Freelybase",
    platforms: [
        .iOS(.v13),
        .macOS(.v10_15),
        .tvOS(.v13),
        .watchOS(.v6),
        .visionOS(.v1)
    ],
    products: [
        .library(name: "Freelybase", targets: ["Freelybase"])
    ],
    targets: [
        .target(
            name: "Freelybase",
            path: "Sources/Freelybase"
        ),
        .testTarget(
            name: "FreelybaseTests",
            dependencies: ["Freelybase"],
            path: "Tests/FreelybaseTests"
        )
    ]
)
