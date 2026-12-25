// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OPPCore",
    platforms: [.macOS(.v13), .iOS("26.0")],
    products: [.library(name: "OPPCore", targets: ["OPPCore"])],
    targets: [
        .target(name: "OPPCore"),
        .testTarget(name: "OPPCoreTests", dependencies: ["OPPCore"])
    ]
)
