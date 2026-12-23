// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AimExtenderMath",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "AimExtenderMath", targets: ["AimExtenderMath"])
    ],
    targets: [
        .target(
            name: "AimExtenderMath",
            path: "Sources",
            sources: [
                "Math",
                "Shared"
            ]
        ),
        .testTarget(
            name: "AimExtenderMathTests",
            dependencies: ["AimExtenderMath"],
            path: "Tests"
        )
    ]
)
