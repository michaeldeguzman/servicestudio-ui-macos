// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ss-vision-mcp",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "ss-vision-mcp",
            path: "Sources/ss-vision-mcp"
        )
    ]
)
