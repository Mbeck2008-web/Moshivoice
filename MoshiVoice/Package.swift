// swift-tools-version:5.9
import Foundation
import PackageDescription

let package = Package(
    name: "MoshiVoice",
    platforms: [.macOS(.available(macOSVersion: "13.0", minimum: .v13))],
    dependencies: [],
    targets: [
        .executableTarget(
            name: "MoshiVoiceApp",
            sources: ["Sources/MoshiVoiceApp"]
        )
    ]
)
