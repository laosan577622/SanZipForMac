// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SanZip",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "SanZip", targets: ["SanZip"])],
    targets: [
        .systemLibrary(name: "SystemArchive"),
        .target(name: "SanZipCore", dependencies: ["SystemArchive"]),
        .executableTarget(name: "SanZip", dependencies: ["SanZipCore"])
    ]
)
