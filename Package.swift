// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FnLock",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "FnLock", targets: ["FnLock"]),
    ],
    dependencies: [
        .package(url: "https://github.com/mxcl/AppUpdater.git", from: "4.1.0"),
    ],
    targets: [
        .executableTarget(
            name: "FnLock",
            dependencies: [
                .product(name: "AppUpdater", package: "AppUpdater"),
            ],
            path: "Sources/FnLock",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreFoundation"),
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("SwiftUI"),
            ]
        ),
        .testTarget(
            name: "FnLockTests",
            dependencies: ["FnLock"],
            path: "Tests/FnLockTests"
        ),
    ]
)
