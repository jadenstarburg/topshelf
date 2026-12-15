// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "TopShelf",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "TopShelf", path: "Sources/TopShelf"),
        .executableTarget(name: "topshelf-hook", path: "Sources/topshelf-hook"),
    ]
)
