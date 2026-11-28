// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SoulTouch",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "SoulTouch", targets: ["SoulTouchApp"]),
        .library(name: "SoulTouchCore", targets: ["SoulTouchCore"]),
    ],
    targets: [
        .target(
            name: "CMultitouchShim",
            path: "Sources/CMultitouchShim",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("CoreFoundation"),
                .linkedFramework("ApplicationServices")
            ]
        ),
        .target(
            name: "SoulTouchCore",
            path: "Sources/SoulTouchCore"
        ),
        .target(
            name: "SoulTouchPlatform",
            dependencies: ["SoulTouchCore", "CMultitouchShim"],
            path: "Sources/SoulTouchPlatform",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreGraphics")
            ]
        ),
        .executableTarget(
            name: "SoulTouchApp",
            dependencies: ["SoulTouchCore", "SoulTouchPlatform", "CMultitouchShim"],
            path: "Sources/SoulTouchApp"
        ),
        .testTarget(
            name: "SoulTouchCoreTests",
            dependencies: ["SoulTouchCore"],
            path: "Tests/SoulTouchCoreTests"
        ),
        .testTarget(
            name: "SoulTouchPlatformTests",
            dependencies: ["SoulTouchPlatform"],
            path: "Tests/SoulTouchPlatformTests"
        ),
        .testTarget(
            name: "SoulTouchAppTests",
            dependencies: ["SoulTouchApp"],
            path: "Tests/SoulTouchAppTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)