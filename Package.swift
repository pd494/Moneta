// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Moneta",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [
        .library(name: "Moneta", targets: ["Moneta"]),
        .executable(name: "moneta", targets: ["MonetaCLI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.12.1"),
    ],
    targets: [
        .target(
            name: "Moneta", dependencies: [.product(name: "GRDB", package: "GRDB.swift")], path: "src/core",
            swiftSettings: [.enableUpcomingFeature("NonisolatedNonsendingByDefault")]
        ),
        .executableTarget(
            name: "MonetaCLI",
            dependencies: ["Moneta", .product(name: "ArgumentParser", package: "swift-argument-parser")], path: "src/cli"
        ),
        .testTarget(
            name: "MonetaTests", dependencies: ["Moneta", "MonetaCLI", .product(name: "GRDB", package: "GRDB.swift")], path: "tests/core"
        ),
        .testTarget(name: "MonetaEndToEndTests", dependencies: ["Moneta"], path: "tests/e2e"),
    ],
    swiftLanguageModes: [.v6]
)
