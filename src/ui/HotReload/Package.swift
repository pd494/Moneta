// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HotReload",
    platforms: [.iOS("26.0")],
    products: [
        .library(name: "HotReload", type: .dynamic, targets: ["HotReloadBoot"]),
        .library(name: "PhoneReload", type: .dynamic, targets: ["PhoneReload"]),
    ],
    dependencies: [.package(url: "https://github.com/johnno1962/InjectionLite", exact: "3.0.4")],
    targets: [
        .target(name: "Pill", path: ".", sources: ["Pill.swift"]),
        .target(name: "HotReload", dependencies: ["InjectionLite", "Pill"], path: ".", sources: ["HotReload.swift"]),
        .target(name: "HotReloadBoot", dependencies: ["HotReload"], path: ".", sources: ["Boot.c"], publicHeadersPath: "."),
        .target(name: "PhoneReload", dependencies: [.product(name: "InjectionImpl", package: "InjectionLite"), "Pill"], path: ".", sources: ["Phone.swift"]),
    ],
    swiftLanguageModes: [.v5]
)
