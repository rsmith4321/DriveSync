// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DriveSync",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "DriveSync", targets: ["DriveSync"]),
        .library(name: "DriveSyncCore", targets: ["DriveSyncCore"]),
    ],
    targets: [
        .target(
            name: "DriveSyncCore",
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("Security")]
        ),
        .executableTarget(name: "DriveSync", dependencies: ["DriveSyncCore"]),
        .testTarget(name: "DriveSyncCoreTests", dependencies: ["DriveSyncCore", "DriveSync"]),
    ],
    swiftLanguageModes: [.v5]
)
