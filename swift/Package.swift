// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Moneta",
    platforms: [.iOS("18.2"), .macOS("15.2")],
    products: [
        .library(name: "MonetaCore", targets: ["MonetaCore"]),
        .executable(name: "moneta", targets: ["MonetaCLI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.0.0"),
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
    ],
    targets: [
        .target(name: "MonetaDomain"),
        .target(
            name: "MonetaCore",
            dependencies: ["MonetaDomain", .product(name: "GRDB", package: "GRDB.swift")]
        ),
        .executableTarget(
            name: "MonetaCLI",
            dependencies: ["MonetaCore", .product(name: "ArgumentParser", package: "swift-argument-parser")]
        ),
        .testTarget(name: "MonetaDomainTests", dependencies: ["MonetaDomain"]),
        .testTarget(name: "MonetaCoreTests", dependencies: ["MonetaCore"], resources: [.copy("Fixtures")]),
        .testTarget(name: "MonetaCLITests", dependencies: ["MonetaCLI", "MonetaCore"]),
    ],
    swiftLanguageModes: [.v6]
)
