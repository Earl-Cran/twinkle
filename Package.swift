// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Twinkle",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Twinkle",
            path: "Sources/Twinkle"
        )
    ]
)
