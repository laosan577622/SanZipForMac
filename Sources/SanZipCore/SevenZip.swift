import Foundation
import Darwin

public enum ArchiveError: LocalizedError, Equatable, Sendable {
    case needsPassword
    case message(String)

    public var errorDescription: String? {
        switch self {
        case .needsPassword: "请输入正确的压缩包密码。"
        case .message(let message): message
        }
    }
}

public typealias ProgressHandler = @Sendable (Double) -> Void
typealias StreamWriter = @Sendable (Data) throws -> Void

// A task owns exactly one child. Serializing launch and cancellation closes the
// race between the last cancellation check and Process.run().
private final class Child: @unchecked Sendable {
    private let lock = NSLock()
    private let process = Process()
    private var cancelled = false

    func cancel() {
        lock.withLock {
            cancelled = true
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { [self] in
            lock.withLock {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
    }

    func execute(binary: URL, arguments: [String], directory: URL, writable: URL?,
                 input: Data, listing: Bool, stream: StreamWriter?, volumes: ArchiveVolumes?,
                 progress: ProgressHandler) throws -> String {
        let output = Pipe()
        let stdin = Pipe()
        // The bounded input fits in an empty kernel pipe. It never appears in argv.
        if !input.isEmpty { try stdin.fileHandleForWriting.write(contentsOf: input) }
        try stdin.fileHandleForWriting.close()
        try lock.withLock {
            if cancelled { throw CancellationError() }
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
            let profile = """
                (version 1)
                (allow default)
                (deny network*)
                (deny file-write*)
                (allow file-write* (literal "/dev/null") (literal "/dev/tty"))
                """ + (writable == nil ? "" : "\n(allow file-write* (subpath (param \"WORK\")))")
            var prefix = ["-p", profile]
            if let writable {
                // Foundation may shorten /private/var to /var. Seatbelt matches
                // the canonical kernel path instead of the display alias.
                guard let physical = realpath(writable.path, nil) else { throw POSIXError(.ENOENT) }
                defer { free(physical) }
                prefix = ["-D", "WORK=" + String(cString: physical)] + prefix
            }
            process.arguments = prefix + [binary.path] + arguments
            process.environment = ["LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8", "PATH": "/usr/bin:/bin"]
            process.currentDirectoryURL = directory
            process.standardOutput = output
            // Never mix diagnostic text with a binary stream.
            process.standardError = stream == nil ? output : FileHandle.nullDevice
            process.standardInput = stdin.fileHandleForReading
            try process.run()
        }
        var data = Data()
        var overflow = false
        var writeError: Error?
        var previous = -1
        while true {
            let block = output.fileHandleForReading.availableData
            if block.isEmpty { break }
            if let stream {
                do {
                    try stream(block)
                } catch {
                    writeError = error
                    cancel()
                    break
                }
                continue
            }
            data.append(block)
            if listing {
                if data.count > 64 * 1024 * 1024 {
                    overflow = true
                    cancel()
                    break
                }
            } else {
                // 7zz rewrites progress in place. Retain enough bytes to include
                // a percentage split across two reads and the final diagnostic.
                if let percent = data.lastIndex(of: 37) {
                    let digits = data[..<percent].suffix(3).reversed().prefix { $0 >= 48 && $0 <= 57 }
                    if let n = Int(String(decoding: digits.reversed(), as: UTF8.self)),
                       n > previous && n <= 100 {
                        previous = n
                        progress(Double(n) / 100)
                    }
                }
                if data.count > 32768 { data = Data(data.suffix(16384)) }
            }
        }
        process.waitUntilExit()
        if let writeError { throw writeError }
        if overflow { throw ArchiveError.message("压缩包目录过大，无法完整预览。") }
        if lock.withLock({ cancelled }) { throw CancellationError() }
        let result = String(decoding: data, as: UTF8.self)
        guard process.terminationStatus == 0 else {
            if stream != nil {
                throw ArchiveError.message("无法解开 TAR 外层压缩，请检查格式和文件完整性。")
            }
            let lower = result.lowercased()
            if lower.contains("wrong password") || lower.contains("enter password") ||
               lower.contains("encrypted archive") || lower.contains("password is incorrect") {
                throw ArchiveError.needsPassword
            }
            if lower.contains("no space left") {
                throw ArchiveError.message("磁盘空间不足，请换一个位置或清理磁盘。")
            }
            if lower.contains("dangerous link path") {
                throw ArchiveError.message("已停止解压，压缩包中包含不安全的链接。")
            }
            if let line = result.split(separator: "\n").first(where: {
                $0.hasPrefix("ERROR = Missing volume : ") || $0.hasPrefix("Missing volume : ")
            }), let separator = line.range(of: "Missing volume : ") {
                let missing = String(line[separator.upperBound...]) as NSString
                throw ArchiveVolumes.missing(missing.lastPathComponent)
            }
            if let volumes, volumes.numbered, lower.contains("unexpected end") {
                let next = volumes.first.filename(volumes.files.count + 1)
                throw ArchiveError.message("分卷压缩包不完整，请检查是否缺少「\(next)」或已有分卷下载不完整。")
            }
            if listing && arguments.contains("-ttar") {
                throw ArchiveError.message("无法读取内层 TAR 目录，请检查文件是否完整、格式是否正确。")
            }
            if lower.contains("can not open the file as") || lower.contains("is not archive") {
                throw ArchiveError.message("无法打开压缩包，请检查格式、分卷是否齐全或文件是否损坏。")
            }
            if lower.contains("crc failed") || lower.contains("data error") || lower.contains("unexpected end") {
                throw ArchiveError.message("校验失败，压缩包可能已损坏或下载不完整。")
            }
            if listing && (!arguments.contains("-ba") || result.hasPrefix("Path = ")) {
                throw ArchiveError.message("无法完整读取压缩包，请检查是否缺少分卷或文件已损坏。")
            }
            let detail = result.components(separatedBy: .newlines)
                .filter { !$0.isEmpty && !$0.hasPrefix("7-Zip") && !$0.contains("Threads:") }
                .suffix(4).joined(separator: "\n").suffix(480)
            throw ArchiveError.message("7-Zip 未能完成操作（代码 \(process.terminationStatus)）。\n\(detail)")
        }
        if listing && !arguments.contains("-ba") { return try ArchiveVolumes.listing(result, matching: volumes) }
        return result
    }
}

public struct SevenZip: Sendable {
    private let binary: URL

    public init(executable: URL? = nil) {
        let bundle = Bundle.main.bundleURL
        let embedded = bundle.appendingPathComponent("Contents/Helpers/7zz")
        let local = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/vendor/7zz")
        binary = executable ?? (bundle.pathExtension == "app" ? embedded : local)
    }

    @discardableResult
    func invoke(_ command: String, _ arguments: [String], in directory: URL,
                writable: URL? = nil, password: String?, stream: StreamWriter? = nil,
                volumes: ArchiveVolumes? = nil,
                progress: @escaping ProgressHandler) async throws -> String {
        guard FileManager.default.isExecutableFile(atPath: binary.path) else {
            throw ArchiveError.message("找不到 7-Zip 引擎，请重新构建或安装 SanZip。")
        }
        let listing = command == "l"
        var flags = [command, "-sccUTF-8", "-scsUTF-8", "-y"]
        if command != "a" || !arguments.contains("-xr!._*") { flags.append("-spd") }
        if stream != nil {
            flags += ["-so", "-bso0", "-bse2", "-bsp0"]
        } else {
            flags += ["-bse1"] + (listing ? ["-slt", "-bd"] : ["-bsp1", "-bb0"])
            // A lone .zip or .rar can still report a missing .z01 or .r00.
            if listing, volumes == nil, let archive = arguments.last,
               !["zip", "rar"].contains((archive as NSString).pathExtension.lowercased()) {
                flags.append("-ba")
            }
        }
        var input = Data()
        if let password, !password.isEmpty {
            guard password.utf8.count <= 512, !password.contains(where: \.isNewline), !password.utf8.contains(0) else {
                throw ArchiveError.message("密码不能包含换行或空字符，且不能超过 512 字节。")
            }
            // Only creation needs -p to enable encryption. For reading, 7zz
            // prompts on demand, while an explicit bare -p means an empty key.
            if command == "a" { flags.append("-p") }
            input = Data(String(repeating: password + "\n", count: command == "a" ? 2 : 1).utf8)
        }
        let child = Child()
        let args = flags + arguments
        let passwordInput = input
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result {
                        try child.execute(binary: binary, arguments: args, directory: directory,
                                          writable: writable, input: passwordInput, listing: listing,
                                          stream: stream, volumes: volumes, progress: progress)
                    })
                }
            }
        } onCancel: {
            child.cancel()
        }
    }
}
