// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OutageKit",
    defaultLocalization: "uk",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "OutageKit", targets: ["OutageKit"]),
    ],
    targets: [
        .target(name: "OutageKit", resources: [.copy("Resources/alert-locations.json")]),
        .testTarget(
            name: "OutageKitTests",
            dependencies: ["OutageKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
