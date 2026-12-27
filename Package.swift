// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TrackTap",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "TrackTap", targets: ["TrackTap"]),
    ],
    targets: [
        .target(
            name: "CMultitouch",
            path: "Sources/CMultitouch",
            publicHeadersPath: "include"
        ),
        .target(
            name: "TrackTapCore",
            dependencies: ["CMultitouch"],
            path: "Sources/TrackTapCore"
        ),
        .executableTarget(
            name: "TrackTap",
            dependencies: ["CMultitouch", "TrackTapCore"],
            path: "Sources/TrackTap",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
            ]
        ),
        .testTarget(
            name: "TrackTapCoreTests",
            dependencies: ["TrackTapCore", "CMultitouch"],
            path: "Tests/TrackTapCoreTests"
        ),
    ]
)
