// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "MonetaCLI",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "moneta", targets: ["MonetaCLI"])
    ],
    dependencies: [
        .package(path: "../swift"),
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
    ],
    targets: [
        .executableTarget(
            name: "MonetaCLI",
            dependencies: [.product(name: "Moneta", package: "swift"), .product(name: "ArgumentParser", package: "swift-argument-parser")],
            packageAccess: false,
            swiftSettings: [.unsafeFlags(["-package-name", "swift"])]
        ),
        .testTarget(name: "MonetaCLITests", dependencies: ["MonetaCLI", .product(name: "Moneta", package: "swift")], packageAccess: false, swiftSettings: [.unsafeFlags(["-package-name", "swift"])]),
    ],
    swiftLanguageModes: [.v6]
)
