// swift-tools-version: 5.10
import PackageDescription
let package = Package(name: "Foray", platforms: [.macOS("27.0")], targets: [
    .target(name: "CatalogCore"),
    .target(name: "Catalog", dependencies: ["CatalogCore"]),
    .executableTarget(name: "Foray", dependencies: ["Catalog"]),
    .executableTarget(name: "ForayTabsHost"),
    .testTarget(name: "CatalogTests", dependencies: ["Catalog", "CatalogCore"]),
    .testTarget(name: "PreferencesTests", dependencies: ["Foray", "Catalog"])
])
