// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "mtile",
    platforms: [.macOS(.v12)],
    targets: [
        .executableTarget(
            name: "mtile",
            path: "Sources/mtile"
        )
    ]
)
