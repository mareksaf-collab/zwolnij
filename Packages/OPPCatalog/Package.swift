// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OPPCatalog",
    platforms: [.macOS(.v13), .iOS("26.0")],
    products: [.library(name: "OPPCatalog", targets: ["OPPCatalog"])],
    dependencies: [.package(path: "../OPPCore")],
    targets: [
        .target(name: "OPPCatalog", dependencies: ["OPPCore"]),
        .testTarget(name: "OPPCatalogTests", dependencies: ["OPPCatalog", "OPPCore"])
    ]
)
