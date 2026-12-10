// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "sticky-md",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "StickyKit", targets: ["StickyKit"])
    ],
    targets: [
        .target(name: "StickyKit"),
        .testTarget(name: "StickyKitTests", dependencies: ["StickyKit"], resources: [.copy("Fixtures")]),
    ]
)
