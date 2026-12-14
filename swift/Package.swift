// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Moneta",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [
        .library(name: "Moneta", targets: ["Moneta"])
    ],
    targets: [
        .target(name: "Moneta", swiftSettings: [.enableUpcomingFeature("NonisolatedNonsendingByDefault")]),
        .testTarget(name: "MonetaTests", dependencies: ["Moneta"]),
        .testTarget(name: "MonetaEndToEndTests", dependencies: ["Moneta"]),
    ],
    swiftLanguageModes: [.v6]
)
