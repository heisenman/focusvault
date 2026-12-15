// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FocusVaultCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "FocusVaultCore", targets: ["FocusVaultCore"])
    ],
    targets: [
        // On Apple platforms the SDK provides the `SQLite3` module. On Linux we use this
        // system-library shim (requires libsqlite3-dev) so the FTS5 index is testable there too.
        .systemLibrary(name: "CSQLite", path: "Sources/CSQLite"),
        .target(
            name: "FocusVaultCore",
            dependencies: [
                .target(name: "CSQLite", condition: .when(platforms: [.linux]))
            ]
        ),
        .testTarget(name: "FocusVaultCoreTests", dependencies: ["FocusVaultCore"])
    ]
)
