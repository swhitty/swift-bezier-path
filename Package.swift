// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "BezierPath",
    platforms: [
        .macOS(.v10_15), .iOS(.v13), .tvOS(.v13)
    ],
    products: [
        .library(
            name: "BezierPath",
            targets: ["BezierPath"]
        )
    ],
    targets: [
        .target(
            name: "BezierPath",
            path: "Sources"
        ),
        .testTarget(
            name: "BezierPathTests",
            dependencies: ["BezierPath"],
            path: "Tests"
        )
    ]
)
