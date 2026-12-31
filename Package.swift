// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SanZip",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "SanZip", targets: ["SanZip"])],
    targets: [
        .target(name: "SanZipCore"),
        .executableTarget(name: "SanZip", dependencies: ["SanZipCore"])
    ]
)
