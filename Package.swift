// swift-tools-version: 6.1

import PackageDescription

let package = Package(
    name: "SwiftTexMath",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
        .tvOS(.v17),
        .watchOS(.v10),
        .visionOS(.v1)
    ],
    products: [
        .library(
            name: "SwiftTexMathCore",
            targets: ["SwiftTexMathCore"]
        ),
        .library(
            name: "SwiftTexMath",
            targets: ["SwiftTexMath"]
        )
    ],
    targets: [
        .target(
            name: "SwiftTexMathCore",
            resources: [
                .copy("Resources/mathFonts.bundle")
            ]
        ),
        .target(
            name: "SwiftTexMath",
            dependencies: ["SwiftTexMathCore"]
        ),
        .testTarget(
            name: "SwiftTexMathCoreTests",
            dependencies: ["SwiftTexMathCore"],
            exclude: ["__Snapshots__"],
            resources: [
                .copy("Goldens"),
                .copy("Tex2MathCorpus"),
                .copy("Fixtures")
            ]
        ),
        .testTarget(
            name: "SwiftTexMathTests",
            dependencies: ["SwiftTexMath", "SwiftTexMathCore"],
            exclude: ["__Snapshots__"]
        ),
        .executableTarget(
            name: "SwiftTexMathDemo",
            dependencies: ["SwiftTexMathCore"],
            path: "Examples/Demo"
        )
    ]
)
