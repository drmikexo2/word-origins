// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WordOriginsCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "WordOriginsCore",
            targets: ["WordOriginsCore"]
        )
    ],
    targets: [
        .target(
            name: "WordOriginsCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedLibrary("z")
            ]
        ),
        .testTarget(
            name: "WordOriginsCoreTests",
            dependencies: ["WordOriginsCore"]
        )
    ]
)
