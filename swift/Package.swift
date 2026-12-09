// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Moneta",
    platforms: [.iOS("18.2"), .macOS("15.2")],
    products: [
        .executable(name: "moneta", targets: ["MonetaCLI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
    ],
    targets: [
        .target(name: "MonetaDomain"),
        .executableTarget(
            name: "MonetaCLI",
            dependencies: [.product(name: "ArgumentParser", package: "swift-argument-parser")]
        ),
        .testTarget(name: "MonetaDomainTests", dependencies: ["MonetaDomain"]),
    ],
    swiftLanguageModes: [.v6]
)
