// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "VitalsCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "VitalsCore", targets: ["VitalsCore"]),
    ],
    targets: [
        .target(name: "VitalsCore"),
        .testTarget(name: "VitalsCoreTests", dependencies: ["VitalsCore"]),
    ]
)
