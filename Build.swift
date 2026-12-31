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

do {
    try prepareEngine()
    if !options.contains("--engine") { try buildIcon() }
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
