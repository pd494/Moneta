// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HotReload",
    platforms: [.iOS("26.0")],
    products: [.library(name: "HotReload", type: .dynamic, targets: ["HotReloadBoot"])],
    dependencies: [.package(url: "https://github.com/johnno1962/InjectionLite", exact: "3.0.4")],
    targets: [
        .target(name: "HotReload", dependencies: ["InjectionLite"], path: ".", sources: ["HotReload.swift"]),
        .target(name: "HotReloadBoot", dependencies: ["HotReload"], path: ".", sources: ["Boot.c"], publicHeadersPath: "."),
    ],
    swiftLanguageModes: [.v5]
)
