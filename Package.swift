// swift-tools-version: 6.4
// Changed from swiftlang/swift-subprocess 1.0.3: the packages of rule.codes beneath it, and the platforms they need.

import PackageDescription

let package = Package(
    name: "swift-subprocess",
    platforms: [
        .macOS(.v27),
        .iOS(.v27),
        .tvOS(.v27),
        .watchOS(.v27),
        .visionOS(.v27),
    ],
    products: [
        .library(name: "Subprocess", targets: ["Subprocess"])
    ],
    traits: [
        .trait(name: "SubprocessFoundation"),
        .default(enabledTraits: ["SubprocessFoundation"]),
    ],
    dependencies: [
        .package(url: "https://github.com/rule-forks/swift-system", branch: "main"),
        .package(url: "https://github.com/rule-codes/byte", branch: "main"),
        .package(url: "https://github.com/rule-codes/kernel", branch: "main"),
        .package(url: "https://github.com/rule-codes/stream", branch: "main"),
        .package(url: "https://github.com/rule-codes/thread", branch: "main", traits: ["Event"]),
        .package(url: "https://github.com/rule-codes/standard-library-extensions", branch: "main"),
    ],
    targets: [
        .target(
            name: "Subprocess",
            dependencies: [
                .target(name: "_SubprocessCShims"),
                .product(name: "SystemPackage", package: "swift-system", condition: .when(platforms: [.linux, .windows])),
                .product(name: "Byte", package: "byte"),
                .product(name: "Stream", package: "stream"),
                .product(name: "Kernel", package: "kernel", condition: .when(platforms: [.macOS, .linux])),
                .product(name: "Kernel Event", package: "kernel", condition: .when(platforms: [.macOS, .linux])),
                .product(name: "Thread Event", package: "thread", condition: .when(platforms: [.macOS, .linux])),
            ],
            path: "Sources/Subprocess"
        ),
        .testTarget(
            name: "SubprocessTests",
            dependencies: [
                .target(name: "_SubprocessCShims"),
                .target(name: "Subprocess"),
                .target(name: "TestResources"),
                .product(name: "SystemPackage", package: "swift-system", condition: .when(platforms: [.linux, .windows])),
            ]
        ),
        .testTarget(
            name: "Subprocess Fork Tests",
            dependencies: [
                .target(name: "Subprocess"),
                .product(name: "SystemPackage", package: "swift-system", condition: .when(platforms: [.linux, .windows])),
                .product(name: "Standard Library Extensions Test Support", package: "standard-library-extensions"),
            ],
            path: "Fork Tests"
        ),
        .target(
            name: "TestResources",
            dependencies: [
                .product(name: "SystemPackage", package: "swift-system", condition: .when(platforms: [.linux, .windows]))
            ],
            path: "Tests/TestResources",
            resources: [.copy("Resources")]
        ),
        .target(
            name: "_SubprocessCShims",
            path: "Sources/_SubprocessCShims",
            linkerSettings: [.linkedLibrary("dl", .when(platforms: [.linux]))]
        ),
    ],
    swiftLanguageModes: [.v6]
)

for target in package.targets where ![.system, .binary, .plugin, .macro].contains(target.type) {
    target.swiftSettings =
        (target.swiftSettings ?? []) + [
            .strictMemorySafety(),
            .enableUpcomingFeature("ExistentialAny"),
            .enableUpcomingFeature("InternalImportsByDefault"),
            .enableUpcomingFeature("MemberImportVisibility"),
            .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
            .enableUpcomingFeature("InferIsolatedConformances"),
            .enableExperimentalFeature("Lifetimes"),
            .treatAllWarnings(as: .error),
        ]
}

let original: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .swiftLanguageMode(.v6),
]
let library: [SwiftSetting] = [
    .enableExperimentalFeature("StrictConcurrency"),
    .enableExperimentalFeature("Lifetimes"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
]
for target in package.targets where ["Subprocess", "SubprocessTests", "TestResources"].contains(target.name) {
    target.swiftSettings = target.name == "Subprocess" ? library + original : original
}
