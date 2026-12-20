// swift-tools-version: 6.4

import PackageDescription

let strictSwiftSettings: [SwiftSetting] = [
    // Actor isolation
    .defaultIsolation(nil),

    // Concurrency
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),

    // Language
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("ImmutableWeakCaptures"),

    // Module boundaries
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("InternalImportsByDefault"),

    // Memory safety
    .strictMemorySafety(),

    // Experimental: @_lifetime annotations for ~Escapable types (Span, MutableSpan)
    .enableExperimentalFeature("Lifetimes"),

    // Experimental: @_extern(c) declares libm on bare-metal Embedded Swift
    .enableExperimentalFeature("Extern"),

    // Diagnostics
    .treatAllWarnings(as: .error)
]

let package = Package(
    name: "swift-bezier-path",
    platforms: [
        .macOS(.v27), .iOS(.v27), .tvOS(.v27)
    ],
    products: [
        .library(
            name: "BezierPath",
            targets: ["BezierPath"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/hfutrell/BezierKit.git", .upToNextMajor(from: "0.16.5")),
    ],
    targets: [
        .target(
            name: "BezierPath",
            path: "Sources",
            swiftSettings: strictSwiftSettings
        ),
        .testTarget(
            name: "BezierPathTests",
            dependencies: [
                "BezierPath",
                .product(name: "BezierKit", package: "BezierKit")
            ],
            path: "Tests",
            swiftSettings: strictSwiftSettings
        ),
        .executableTarget(
            name: "BezierPathWasm",
            dependencies: ["BezierPath"],
            path: "Demo/Wasm",
            swiftSettings: strictSwiftSettings
        )
    ],
    swiftLanguageModes: [.v6]
)
