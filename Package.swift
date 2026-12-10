// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DavDrop",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "DavDrop", targets: ["DavDrop"])
    ],
    targets: [
        .executableTarget(
            name: "DavDrop",
            path: "Sources/DavDrop"
        )
    ]
)
