import Foundation
import Darwin

public enum ArchiveFormat: String, Sendable, CaseIterable, Identifiable {
    case sevenZip = "7z", zip, tar
    public var id: Self { self }
    public var title: String { self == .sevenZip ? "7z" : rawValue.uppercased() }

    public func validate(password: String) throws {
        guard !password.isEmpty else { return }
        guard self != .tar else { throw ArchiveError.message("TAR 格式不支持密码。") }
        if self == .zip && !password.utf8.allSatisfy({ (32...126).contains($0) }) {
            throw ArchiveError.message("ZIP 密码请使用英文字母、数字、空格或半角符号。中文密码可选择 7z 格式。")
        }
        guard password.utf8.count <= 512, !password.contains(where: \.isNewline), !password.utf8.contains(0) else {
            throw ArchiveError.message("密码不能包含换行或空字符，且不能超过 512 字节。")
        }
    }
}

public enum CompressionLevel: Int, Sendable, CaseIterable, Identifiable {
    case store = 0, fast = 1, balanced = 5, high = 7, maximum = 9
    public var id: Self { self }
    public var title: String {
        switch self {
        case .store: "仅存储"
        case .fast: "快速"
        case .balanced: "标准"
        case .high: "高压缩率"
        case .maximum: "极限压缩"
        }
    }
}

private struct StagingArea {
    let root: URL
    let folder: URL
    let list: URL

    init(at parent: URL) throws {
        root = parent.resolvingSymlinksInPath().appendingPathComponent(".sanzip-" + UUID().uuidString, isDirectory: true)
        folder = root.appendingPathComponent("contents", isDirectory: true)
        list = root.appendingPathComponent("items.txt")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }

    func dispose() { try? FileManager.default.removeItem(at: root) }

    func filter(_ names: [String]) throws -> [String] {
        if names.isEmpty { return [] }
        guard !names.contains(where: { $0.contains(where: \.isNewline) }) else {
            throw ArchiveError.message("文件名含有换行，无法将其写入 7-Zip 文件清单。")
        }
        try (names.joined(separator: "\n") + "\n").write(to: list, atomically: false, encoding: .utf8)
        return ["-i@" + list.path]
    }

    // The final rename is on the same volume and may never overwrite another item,
    // even if it appeared while the worker was running.
    func publish(_ source: URL, as target: URL, directory: Bool) throws -> URL {
        try Task.checkCancellation()
        for index in 1...9999 {
            let name = directory ? target.lastPathComponent : target.deletingPathExtension().lastPathComponent
            let suffix = directory ? "" : "." + target.pathExtension
            let candidate = index == 1 ? target : target.deletingLastPathComponent()
                .appendingPathComponent("\(name) \(index)\(suffix)", isDirectory: directory)
            if renamex_np(source.path, candidate.path, UInt32(RENAME_EXCL)) == 0 { return candidate }
            let code = errno
            guard code == EEXIST || code == ENOTEMPTY else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
        }
        throw ArchiveError.message("同名项目过多，请更换保存位置。")
    }
}

private struct ArchiveReader {
    let source: URL
    var tar: URL?

    var directory: URL { (tar ?? source).deletingLastPathComponent() }
    var isStandaloneLzip: Bool { tar == nil && source.pathExtension.lowercased() == "lz" }
    var arguments: [String] {
        if let tar { return ["-ttar", "--", tar.path] }
        return ["--", source.path]
    }
}

extension SevenZip {
    // Use a seekable TAR so the same parser, path checks and selection rules
    // apply as for a plain .tar. No filename from the outer header is used.
    private func withReader<T>(for url: URL, _ operation: (ArchiveReader) async throws -> T) async throws -> T {
        guard let wrapper = CompressedTar(url) else {
            return try await operation(ArchiveReader(source: url))
        }
        let temporary = try StagingArea(at: FileManager.default.temporaryDirectory)
        defer { temporary.dispose() }
        let tar = temporary.root.appendingPathComponent("contents.tar")
        try await unwrap(url, codec: wrapper.codec, to: tar)
        try Task.checkCancellation()
        return try await operation(ArchiveReader(source: url, tar: tar))
    }

    private func unwrap(_ source: URL, codec: String, to tar: URL) async throws {
        try Task.checkCancellation()
        try Data().write(to: tar, options: .withoutOverwriting)
        let file = try FileHandle(forWritingTo: tar)
        defer { try? file.close() }
        // Opening a compressed TAR can itself consume disk space. Bound actual
        // output, not the untrusted size in the header, and leave space for macOS.
        let available = try tar.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        let limit = available.map { UInt64(max(0, $0 - 256 * 1024 * 1024)) }
        let write: StreamWriter = { data in
            if let limit, try file.offset() + UInt64(data.count) > limit {
                throw ArchiveError.message("临时磁盘空间不足，无法展开 TAR 压缩包。")
            }
            try file.write(contentsOf: data)
        }
        if codec == "lzip" {
            try LzipStream.read(source, output: write)
        } else {
            try await invoke("x", ["-t" + codec, "--", source.path], in: source.deletingLastPathComponent(),
                             password: nil, stream: write, progress: { _ in })
        }
    }

    public func inspect(_ archive: URL, password: String? = nil) async throws -> ArchiveIndex {
        try await withReader(for: archive) { try await inspect($0, password: password) }
    }

    private func inspect(_ reader: ArchiveReader, password: String?) async throws -> ArchiveIndex {
        if reader.isStandaloneLzip {
            try LzipStream.read(reader.source, headerOnly: true)
            return try ArchiveIndex(url: reader.source, listing: "Size = \n")
        }
        let text = try await invoke("l", reader.arguments, in: reader.directory, password: password, progress: { _ in })
        try Task.checkCancellation()
        return try ArchiveIndex(url: reader.source, listing: text)
    }

    public func verify(_ archive: URL, password: String? = nil, progress: @escaping ProgressHandler = { _ in }) async throws {
        try await withReader(for: archive) { reader in
            if reader.isStandaloneLzip {
                return try LzipStream.read(archive, progress: progress)
            }
            try await invoke("t", reader.arguments, in: reader.directory, password: password, progress: progress)
        }
    }

    public func create(_ sources: [URL], at destination: URL, format: ArchiveFormat, level: CompressionLevel,
                       password: String? = nil, progress: @escaping ProgressHandler = { _ in }) async throws -> URL {
        guard !sources.isEmpty else { throw ArchiveError.message("请先添加文件或文件夹。") }
        let parent = destination.deletingLastPathComponent().resolvingSymlinksInPath()
        var names = Set<String>()
        for url in sources {
            let key = url.lastPathComponent.precomposedStringWithCanonicalMapping.lowercased()
            guard names.insert(key).inserted else {
                throw ArchiveError.message("有多个项目名为「\(url.lastPathComponent)」，请先改名或分别压缩。")
            }
            let info = try url.resourceValues(forKeys: [.isDirectoryKey])
            if info.isDirectory == true {
                let resolved = url.resolvingSymlinksInPath().path
                if resolved == "/" || parent.path == resolved || parent.path.hasPrefix(resolved + "/") {
                    throw ArchiveError.message("请将压缩包保存到所选文件夹以外的位置。")
                }
            }
        }
        let stage = try StagingArea(at: parent)
        defer { stage.dispose() }
        let output = stage.root.appendingPathComponent("archive." + format.rawValue)
        var flags = ["-t" + format.rawValue, "-sse", "-snl", "-mmt=4"]
        if format != .tar { flags.append("-mx=\(level.rawValue)") }
        if password?.isEmpty == false {
            try format.validate(password: password ?? "")
            flags.append(format == .sevenZip ? "-mhe=on" : "-mem=AES256")
        }
        flags += try stage.filter(sources.map(\.path))
        try await invoke("a", flags + ["--", output.path], in: stage.root, writable: stage.root,
                         password: password, progress: progress)
        return try stage.publish(output, as: destination, directory: false)
    }

    public func extract(_ archive: ArchiveIndex, to parent: URL, selection: Set<String> = [],
                        password: String? = nil, progress: @escaping ProgressHandler = { _ in }) async throws -> URL {
        try await withReader(for: archive.url) { reader in
            try await extract(archive, reading: reader, to: parent, selection: selection, password: password, progress: progress)
        }
    }

    // A Finder operation lists and extracts the same payload in one pass.
    public func extractHere(_ url: URL, password: String? = nil,
                            progress: @escaping ProgressHandler = { _ in }) async throws -> (ArchiveIndex, URL) {
        try await withReader(for: url) { reader in
            let index = try await inspect(reader, password: password)
            if index.encrypted && password == nil { throw ArchiveError.needsPassword }
            let result = try await extract(index, reading: reader, to: url.deletingLastPathComponent(),
                                           selection: [], password: password, progress: progress)
            return (index, result)
        }
    }

    private func extract(_ archive: ArchiveIndex, reading reader: ArchiveReader, to parent: URL,
                         selection: Set<String>, password: String?, progress: @escaping ProgressHandler) async throws -> URL {
        try Task.checkCancellation()
        let stage = try StagingArea(at: parent)
        defer { stage.dispose() }
        try FileManager.default.createDirectory(at: stage.folder, withIntermediateDirectories: false)
        let names = try archive.filterPaths(selection)
        if reader.isStandaloneLzip {
            guard let name = archive.items.first?.name, !["", ".", ".."].contains(name) else {
                throw ArchiveError.message("LZIP 输出文件名无效。")
            }
            let target = stage.folder.appendingPathComponent(name)
            try Data().write(to: target, options: .withoutOverwriting)
            let output = try FileHandle(forWritingTo: target)
            defer { try? output.close() }
            try LzipStream.read(archive.url, output: { try output.write(contentsOf: $0) }, progress: progress)
            try output.synchronize()
        } else {
            let filter = try stage.filter(names)
            let args = ["-o" + stage.folder.path, "-aou", "-ssc"] + filter + reader.arguments
            try await invoke("x", args, in: stage.root, writable: stage.folder, password: password, progress: progress)
        }
        try Task.checkCancellation()
        let itemCount = try validateExtractedFiles(in: stage.folder, archive: archive.url)
        if itemCount == 0 && !archive.items.isEmpty {
            throw ArchiveError.message("没有解压出匹配的文件，请重新打开压缩包。")
        }
        let target = parent.appendingPathComponent(archive.extractionFolderName, isDirectory: true)
        return try stage.publish(stage.folder, as: target, directory: true)
    }

    private func validateExtractedFiles(in folder: URL, archive: URL) throws -> Int {
        let base = folder.resolvingSymlinksInPath().path + "/"
        let fm = FileManager.default
        let quarantine = "com.apple.quarantine"
        let length = getxattr(archive.path, quarantine, nil, 0, 0, XATTR_NOFOLLOW)
        var mark = [UInt8](repeating: 0, count: max(0, length))
        if length > 0 {
            guard getxattr(archive.path, quarantine, &mark, length, 0, XATTR_NOFOLLOW) == length else {
                throw ArchiveError.message("无法读取下载文件的隔离信息。")
            }
        }
        var count = 0
        var failure: Error?
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .linkCountKey]
        guard let iterator = fm.enumerator(at: folder, includingPropertiesForKeys: Array(keys), errorHandler: { _, error in
            failure = error
            return false
        }) else { throw ArchiveError.message("无法检查解压结果。") }
        for case let url as URL in iterator {
            try Task.checkCancellation()
            count += 1
            let info = try url.resourceValues(forKeys: keys)
            if info.isSymbolicLink == true {
                let link = try fm.destinationOfSymbolicLink(atPath: url.path)
                let resolved = url.deletingLastPathComponent().appendingPathComponent(link).standardizedFileURL.resolvingSymlinksInPath()
                guard !link.hasPrefix("/"), resolved.path.hasPrefix(base) else {
                    throw ArchiveError.message("已停止解压，压缩包含有指向目标文件夹以外的链接。")
                }
            } else if info.isDirectory != true && (info.isRegularFile != true || (info.linkCount ?? 1) > 1) {
                throw ArchiveError.message("已停止解压，压缩包中包含不支持的特殊文件或硬链接。")
            }
            if length > 0 && info.isSymbolicLink != true {
                guard setxattr(url.path, quarantine, mark, length, 0, XATTR_NOFOLLOW) == 0 else {
                    throw ArchiveError.message("无法保留文件的下载隔离信息，请更换解压位置。")
                }
            }
        }
        if let failure { throw failure }
        return count
    }
}
