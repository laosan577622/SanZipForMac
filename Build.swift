import Foundation
import CryptoKit

// Standalone build entry point. Only the build machine needs Swift and network access.
let fm = FileManager.default
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().standardizedFileURL
let vendor = root.appendingPathComponent(".build/vendor")
let options = Set(CommandLine.arguments.dropFirst())
let configuration = options.contains("--debug") ? "debug" : "release"
#if arch(arm64)
let release = "7z2607-mac.tar.xz"
let checksum = "c3278c141c50d4dbd3a6e884a88ef25802f1b64bdbdd49ee1525c180c58cf400"
#elseif arch(x86_64)
let release = "7z2607-mac-x64.tar.xz"
let checksum = "83490a0d33191e104116c885673b9f1174e78884e70d981dbdc513e027dac359"
#else
#error("Unsupported processor")
#endif

struct BuildError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

@discardableResult
func run(_ tool: String, _ arguments: [String], capture: Bool = false) throws -> Data {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/\(tool)")
    task.arguments = arguments
    task.currentDirectoryURL = root
    let pipe = Pipe()
    if capture { task.standardOutput = pipe }
    try task.run()
    let data = capture ? pipe.fileHandleForReading.readDataToEndOfFile() : Data()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { throw BuildError("\(tool) 运行失败") }
    return data
}

func prepareEngine() throws {
    try fm.createDirectory(at: vendor, withIntermediateDirectories: true)
    let cached = vendor.appendingPathComponent(release)
    let source = URL(string: "https://github.com/ip7z/7zip/releases/download/26.07/\(release)")!
    let data: Data
    if fm.fileExists(atPath: cached.path) {
        data = try Data(contentsOf: cached)
    } else {
        print("下载 7-Zip 26.07 …")
        data = try Data(contentsOf: source)
    }
    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    guard digest == checksum else { throw BuildError("7-Zip 校验失败，请检查 \(cached.path)") }
    if !fm.fileExists(atPath: cached.path) { try data.write(to: cached, options: .atomic) }
    let listing = try run("tar", ["-tf", cached.path], capture: true)
    let names = String(decoding: listing, as: UTF8.self).split(separator: "\n").map(String.init)
    for item in ["7zz", "License.txt"] {
        guard let name = names.first(where: { $0.lowercased() == item.lowercased() || $0.lowercased() == "./" + item.lowercased() }) else {
            throw BuildError("官方发行包中找不到 \(item)")
        }
        let contents = try run("tar", ["-xOf", cached.path, name], capture: true)
        let url = vendor.appendingPathComponent(item)
        try contents.write(to: url, options: .atomic)
        if item == "7zz" { try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
    }
    print("7-Zip 26.07 校验通过")
}

func buildIcon() throws {
    let iconTool = vendor.appendingPathComponent("IconTool")
    try run("swiftc", ["-parse-as-library", "-swift-version", "6", "Sources/SanZip/Artwork.swift",
                       "Tools/Icon.swift", "-o", iconTool.path])
    let process = Process()
    process.executableURL = iconTool
    process.arguments = [vendor.appendingPathComponent("SanZip.icns").path]
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw BuildError("无法生成应用图标") }
}

// Only use numeric version tags in the macOS bundle and installer filename.
// Other valid Git tags still publish with the version from Info.plist.
func prepareVersion(in contents: URL) throws -> String {
    let url = contents.appendingPathComponent("Info.plist")
    let data = try Data(contentsOf: url)
    guard var info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
          let version = info["CFBundleShortVersionString"] as? String else {
        throw BuildError("Info.plist 缺少应用版本号")
    }
    guard let tag = ProcessInfo.processInfo.environment["SANZIP_RELEASE_TAG"],
          tag.range(of: #"^v?[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil else { return version }
    let taggedVersion = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
    if taggedVersion != version {
        info["CFBundleShortVersionString"] = taggedVersion
        let updated = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try updated.write(to: url, options: .atomic)
    }
    return taggedVersion
}

func buildFinderExtension(in contents: URL, signing: [String]) throws {
    let bundle = contents.appendingPathComponent("PlugIns/SanZipFinder.appex")
    let folder = bundle.appendingPathComponent("Contents")
    let executable = folder.appendingPathComponent("MacOS/SanZipFinder")
    try fm.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)

    // Keep the version, deployment target and identifier in sync with the
    // actual app, including releases built with SANZIP_RELEASE_TAG.
    let data = try Data(contentsOf: contents.appendingPathComponent("Info.plist"))
    guard let app = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
          let identifier = app["CFBundleIdentifier"] as? String,
          let minimum = app["LSMinimumSystemVersion"] as? String else {
        throw BuildError("无法读取访达扩展的应用信息")
    }
    var info = app.filter { ["CFBundleShortVersionString", "CFBundleVersion", "CFBundleDevelopmentRegion",
                             "CFBundleInfoDictionaryVersion", "LSMinimumSystemVersion", "NSHumanReadableCopyright"].contains($0.key) }
    info["CFBundleIdentifier"] = identifier + ".FinderSync"
    info["CFBundleDisplayName"] = "SanZip"
    info["CFBundleName"] = "SanZip"
    info["CFBundleExecutable"] = executable.lastPathComponent
    info["CFBundlePackageType"] = "XPC!"
    info["NSExtension"] = ["NSExtensionPointIdentifier": "com.apple.FinderSync",
                           "NSExtensionPrincipalClass": "SanZipFinderSync"]
    let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
    try plist.write(to: folder.appendingPathComponent("Info.plist"))

    #if arch(arm64)
    let arch = "arm64"
    #else
    let arch = "x86_64"
    #endif
    try run("swiftc", ["-parse-as-library", "-swift-version", "6", "-module-name", "SanZipFinder",
                       "-target", "\(arch)-apple-macosx\(minimum)", "-application-extension",
                       "-Xlinker", "-e", "-Xlinker", "_NSExtensionMain",
                       configuration == "release" ? "-O" : "-Onone",
                       "Sources/SanZipFinder/FinderSync.swift", "Sources/SanZip/FinderRequest.swift",
                       "Sources/SanZip/ArchiveType.swift", "Sources/SanZipCore/ArchiveNames.swift",
                       "-o", executable.path])
    try run("codesign", signing + ["--entitlements", "Resources/FinderSync.entitlements", bundle.path])
}

func bundle() throws {
    let args = ["build", "-c", configuration]
    try run("swift", args + ["--product", "SanZip"])
    let output = try run("swift", args + ["--show-bin-path"], capture: true)
    let products = URL(fileURLWithPath: String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    let dist = root.appendingPathComponent("dist")
    let staging = dist.appendingPathComponent(".pack-" + UUID().uuidString)
    let payload = staging.appendingPathComponent("payload", isDirectory: true)
    let app = payload.appendingPathComponent("SanZip.app")
    let contents = app.appendingPathComponent("Contents")
    defer { try? fm.removeItem(at: staging) }
    for folder in ["MacOS", "Helpers", "Resources"] {
        try fm.createDirectory(at: contents.appendingPathComponent(folder), withIntermediateDirectories: true)
    }
    for (source, name) in [(products.appendingPathComponent("SanZip"), "MacOS/SanZip"),
                           (root.appendingPathComponent("Resources/Info.plist"), "Info.plist"),
                           (vendor.appendingPathComponent("7zz"), "Helpers/7zz"),
                           (root.appendingPathComponent("LICENSE"), "Resources/SanZip-License.txt"),
                           (vendor.appendingPathComponent("License.txt"), "Resources/License.txt"),
                           (vendor.appendingPathComponent("SanZip.icns"), "Resources/SanZip.icns")] {
        try fm.copyItem(at: source, to: contents.appendingPathComponent(name))
    }
    let version = try prepareVersion(in: contents)
    let signing = ["--force", "--sign", "-", "--timestamp=none"]
    try buildFinderExtension(in: contents, signing: signing)
    try run("codesign", signing + [contents.appendingPathComponent("Helpers/7zz").path])
    try run("codesign", signing + [app.path])
    try run("codesign", ["--verify", "--deep", "--strict", app.path])
    func publish(_ item: URL) throws {
        let final = dist.appendingPathComponent(item.lastPathComponent)
        if fm.fileExists(atPath: final.path) {
            _ = try fm.replaceItemAt(final, withItemAt: item, options: .usingNewMetadataOnly)
        } else {
            try fm.moveItem(at: item, to: final)
        }
        print(final.path)
    }
    if configuration == "release" {
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        try fm.createSymbolicLink(at: payload.appendingPathComponent("Applications"),
                                  withDestinationURL: URL(fileURLWithPath: "/Applications", isDirectory: true))
        let image = staging.appendingPathComponent("SanZip-\(version)-\(arch).dmg")
        try run("hdiutil", ["create", "-volname", "SanZip", "-fs", "HFS+",
                            "-srcfolder", payload.path, "-format", "UDZO", image.path])
        try run("hdiutil", ["verify", image.path])
        try publish(image)
    } else {
        try publish(app)
    }
}

do {
    try prepareEngine()
    if !options.contains("--engine") { try buildIcon() }
    if options.isDisjoint(with: ["--engine", "--icon"]) { try bundle() }
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
