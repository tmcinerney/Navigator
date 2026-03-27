// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "GeminiLiveClient",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "GeminiLiveClient",
            targets: ["GeminiLiveClient"]
        ),
    ],
    targets: [
        .target(
            name: "GeminiLiveClient",
            dependencies: []
        ),
        .testTarget(
            name: "GeminiLiveClientTests",
            dependencies: ["GeminiLiveClient"]
        ),
    ]
)
