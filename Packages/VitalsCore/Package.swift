// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "VitalsCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "VitalsCore", targets: ["VitalsCore"]),
        .executable(name: "vitals-dump", targets: ["VitalsDump"]),
    ],
    targets: [
        .target(name: "VitalsCore"),
        .executableTarget(name: "VitalsDump", dependencies: ["VitalsCore"]),
        .testTarget(name: "VitalsCoreTests", dependencies: ["VitalsCore"], resources: [.copy("Fixtures")]),
    ]
)
