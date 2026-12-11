// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "servicestudio-ui-macos",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "servicestudio-ui-macos",
            path: "Sources/servicestudio-ui-macos"
        )
    ]
)
