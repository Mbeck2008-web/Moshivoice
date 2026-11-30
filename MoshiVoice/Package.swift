// swift-tools-version: 6.3
import PackageDescription

let package = Package(
    name: "MoshiVoice",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "MoshiVoice", targets: ["MoshiVoiceApp"])
    ],
    targets: [
        .executableTarget(
            name: "MoshiVoiceApp",
            path: "Sources/MoshiVoiceApp",
            exclude: ["main.swift"]  // Exclude to avoid conflicts
        ),
        .executableTarget(
            name: "MoshiVoiceAppRunner",
            path: "Sources/MoshiVoiceAppRunner"
        )
    ]
)
