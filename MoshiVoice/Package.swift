// swift-tools-version:5.9
import Foundation
let package = Package(
    name: "Mini",
    platforms: [.macOS(.available(macOSVersion: "13.0"))],
    targets: [ .executableTarget(name: "Mini", sources: ["Sources/Mini"]) ]
)
