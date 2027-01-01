import Foundation
import Darwin

public enum ArchiveFormat: String, Sendable, CaseIterable, Identifiable {
    case sevenZip = "7z", zip, tar, tarGzip = "tar.gz", tarBzip2 = "tar.bz2", tarXZ = "tar.xz"
    public var id: Self { self }
    public var title: String { self == .sevenZip ? "7z" : rawValue.uppercased() }
    public var supportsPassword: Bool { self == .sevenZip || self == .zip }
    public var supportsVolumes: Bool { self == .sevenZip || self == .zip }
    public var levels: [CompressionLevel] {
        outerCodec == nil ? CompressionLevel.allCases : CompressionLevel.allCases.filter { $0 != .store }
    }
    var outerCodec: String? {
        switch self {
        case .tarGzip: "gzip"
        case .tarBzip2: "bzip2"
        case .tarXZ: "xz"
        default: nil
        }
    }

    public func validate(password: String) throws {
        guard !password.isEmpty else { return }
        guard supportsPassword else { throw ArchiveError.message("\(title) 格式不支持密码。") }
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

public enum ExtractionLayout: Sendable {
    case smart, namedFolder, currentFolder
}

struct StagingArea {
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
    func publish(_ source: URL, as target: URL, directory: Bool, fileExtension: String? = nil) throws -> URL {
        try Task.checkCancellation()
        for index in 1...9999 {
            let suffix = directory || target.pathExtension.isEmpty ? "" : "." + (fileExtension ?? target.pathExtension)
            let name = String(target.lastPathComponent.dropLast(suffix.count))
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
    let volumes: ArchiveVolumes?
    var tar: URL?

    var entry: URL { volumes?.entry ?? source }
    var files: [URL] { volumes?.files ?? [source] }
    var logical: URL { ArchiveNames.logicalURL(for: source) }
    var directory: URL { (tar ?? entry).deletingLastPathComponent() }
    var isStandaloneLzip: Bool { tar == nil && logical.pathExtension.lowercased() == "lz" }
    var arguments: [String] {
        if let tar { return ["-ttar", "--", tar.path] }
        if volumes?.numbered == true {
            let ext = logical.pathExtension.lowercased()
            if ["7z", "zip", "tar"].contains(ext) { return ["-t" + ext + ".split", "--", entry.path] }
        }
        return ["--", entry.path]
    }
}

extension SevenZip {
    // Use a seekable TAR so the same parser, path checks and selection rules
    // apply as for a plain .tar. No filename from the outer header is used.
    private func withReader<T>(for url: URL, _ operation: (ArchiveReader) async throws -> T) async throws -> T {
        try Task.checkCancellation()
        var reader = ArchiveReader(source: url, volumes: try ArchiveVolumes(url))
        guard let wrapper = CompressedTar(reader.logical) else { return try await operation(reader) }
        let temporary = try StagingArea(at: FileManager.default.temporaryDirectory)
        defer { temporary.dispose() }
        let tar = temporary.root.appendingPathComponent("contents.tar")
        try await unwrap(reader.entry, codec: wrapper.codec, to: tar, volumes: reader.volumes)
        try Task.checkCancellation()
        reader.tar = tar
        return try await operation(reader)
    }

    func unwrap(_ source: URL, codec: String, to tar: URL, volumes: ArchiveVolumes? = nil) async throws {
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
            try LzipStream.read(volumes?.files ?? [source], output: write)
        } else {
            let type = codec + (volumes?.numbered == true ? ".split" : "")
            try await invoke("x", ["-t" + type, "--", source.path], in: source.deletingLastPathComponent(),
                             password: nil, stream: write, progress: { _ in })
        }
    }

    public func inspect(_ archive: URL, password: String? = nil, windowsCompatible: Bool = true) async throws -> ArchiveIndex {
        try await withReader(for: archive) { try await inspect($0, password: password, windowsCompatible: windowsCompatible) }
    }

    private func inspect(_ reader: ArchiveReader, password: String?, windowsCompatible: Bool) async throws -> ArchiveIndex {
        if reader.isStandaloneLzip {
            try LzipStream.read(reader.files, headerOnly: true)
            return try ArchiveIndex(url: reader.source, listing: "Size = \n", volumeCount: reader.volumes?.files.count)
        }
        let text = try await invoke("l", reader.arguments, in: reader.directory, password: password,
                                    volumes: reader.tar == nil ? reader.volumes : nil, progress: { _ in })
        try Task.checkCancellation()
        return try ArchiveIndex(url: reader.source, listing: text, windowsCompatible: windowsCompatible,
                                volumeCount: reader.volumes?.files.count)
    }

    public func verify(_ archive: URL, password: String? = nil, progress: @escaping ProgressHandler = { _ in }) async throws {
        try await withReader(for: archive) { reader in
            if reader.isStandaloneLzip {
                return try LzipStream.read(reader.files, progress: progress)
            }
            try await invoke("t", reader.arguments, in: reader.directory, password: password,
                             volumes: reader.volumes, progress: progress)
        }
    }

    public func create(_ sources: [URL], at destination: URL, format: ArchiveFormat, level: CompressionLevel,
                       password: String? = nil, windowsCompatible: Bool = true, volumeBytes: Int64? = nil,
                       progress: @escaping ProgressHandler = { _ in }) async throws -> URL {
        let sources = sources.filter { !windowsCompatible || !WindowsNames.metadata($0.lastPathComponent) }
        guard !sources.isEmpty else { throw ArchiveError.message("请先添加文件或文件夹。") }
        if let volumeBytes {
            guard format.supportsVolumes, volumeBytes >= 1024, volumeBytes <= 1 << 50 else {
                throw ArchiveError.message("分卷仅支持 ZIP 和 7z，每卷至少为 1 KiB。")
            }
        }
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
        let intermediate = format.outerCodec == nil ? output : stage.root.appendingPathComponent("archive.tar")
        var flags = ["-t" + (format.outerCodec == nil ? format.rawValue : "tar"), "-sse", "-snl", "-mmt=4"]
        if format != .tar && format.outerCodec == nil { flags.append("-mx=\(level.rawValue)") }
        if let volumeBytes { flags.append("-v\(volumeBytes)b") }
        if windowsCompatible { flags += try stage.windowsOptions(for: sources, zip: format == .zip) }
        if password?.isEmpty == false {
            try format.validate(password: password ?? "")
            flags.append(format == .sevenZip ? "-mhe=on" : "-mem=AES256")
        }
        flags += try stage.filter(sources.map(\.path))
        try await invoke("a", flags + ["--", intermediate.path], in: stage.root, writable: stage.root,
                         password: password, progress: { progress($0 * (format.outerCodec == nil ? 1 : 0.3)) })
        if let codec = format.outerCodec {
            try await compressTar(intermediate, to: output, codec: codec, level: level, progress: { progress(0.3 + 0.7 * $0) })
        }
        if volumeBytes != nil { return try stage.publishParts(of: output, as: destination) }
        let suffix = destination.lastPathComponent.lowercased().hasSuffix("." + format.rawValue) ? format.rawValue : nil
        return try stage.publish(output, as: destination, directory: false, fileExtension: suffix)
    }

    public func extract(_ archive: ArchiveIndex, to parent: URL, selection: Set<String> = [],
                        password: String? = nil, smart: Bool = true, progress: @escaping ProgressHandler = { _ in }) async throws -> URL {
        try await withReader(for: archive.url) { reader in
            try await extract(archive, reading: reader, to: parent, selection: selection, password: password,
                              layout: smart ? .smart : .namedFolder, progress: progress)
        }
    }

    public func extractHere(_ url: URL, password: String? = nil,
                            smart: Bool = true, windowsCompatible: Bool = true,
                            progress: @escaping ProgressHandler = { _ in }) async throws -> (ArchiveIndex, URL) {
        try await extractHere(url, password: password, layout: smart ? .smart : .namedFolder,
                              windowsCompatible: windowsCompatible, progress: progress)
    }

    // A Finder operation lists and extracts the same payload in one pass.
    public func extractHere(_ url: URL, destination: URL? = nil, password: String? = nil,
                            layout: ExtractionLayout, windowsCompatible: Bool = true,
                            progress: @escaping ProgressHandler = { _ in }) async throws -> (ArchiveIndex, URL) {
        try await withReader(for: url) { reader in
            let index = try await inspect(reader, password: password, windowsCompatible: windowsCompatible)
            if index.encrypted && password == nil { throw ArchiveError.needsPassword }
            let result = try await extract(index, reading: reader, to: destination ?? url.deletingLastPathComponent(),
                                           selection: [], password: password, layout: layout, progress: progress)
            return (index, result)
        }
    }

    private func extract(_ archive: ArchiveIndex, reading reader: ArchiveReader, to parent: URL,
                         selection: Set<String>, password: String?, layout: ExtractionLayout,
                         progress: @escaping ProgressHandler) async throws -> URL {
        try Task.checkCancellation()
        guard archive.volumeCount == reader.volumes?.files.count else {
            throw ArchiveError.message("分卷数量已变化，请检查文件是否齐全并重新打开压缩包。")
        }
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
            try LzipStream.read(reader.files, output: { try output.write(contentsOf: $0) }, progress: progress)
            try output.synchronize()
        } else {
            let filter = try stage.filter(names)
            let args = ["-o" + stage.folder.path, "-aou", "-ssc"] + filter + reader.arguments
            try await invoke("x", args, in: stage.root, writable: stage.folder, password: password,
                             volumes: reader.volumes, progress: progress)
        }
        try Task.checkCancellation()
        try stage.restoreNames(archive.renamedComponents)
        if layout == .smart, selection.isEmpty, archive.contents(in: "").count == 1, let only = try stage.singleFolder() {
            _ = try validateExtractedFiles(in: only, archive: archive.url, volumes: reader.volumes)
            return try stage.publish(only, as: parent.appendingPathComponent(only.lastPathComponent, isDirectory: true), directory: true)
        }
        let itemCount = try validateExtractedFiles(in: stage.folder, archive: archive.url, volumes: reader.volumes,
                                                   separateRoots: layout == .currentFolder)
        if itemCount == 0 && !archive.items.isEmpty {
            throw ArchiveError.message("没有解压出匹配的文件，请重新打开压缩包。")
        }
        if layout == .currentFolder {
            try stage.publishContents(to: parent)
            return parent
        }
        let target = parent.appendingPathComponent(archive.extractionFolderName, isDirectory: true)
        return try stage.publish(stage.folder, as: target, directory: true)
    }

    func validateExtractedFiles(in folder: URL, archive: URL, volumes: ArchiveVolumes? = nil,
                                separateRoots: Bool = false) throws -> Int {
        let base = folder.resolvingSymlinksInPath().path + "/"
        let fm = FileManager.default
        let quarantine = try DownloadQuarantine(sources: volumes?.files ?? [archive])
        try quarantine.apply(to: folder)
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
                // A top-level item may be renamed on collision. A link between
                // roots could then point to a pre-existing item in the destination.
                if separateRoots {
                    var depth = iterator.level - 2
                    for part in link.split(separator: "/") where part != "." {
                        depth += part == ".." ? -1 : 1
                        if depth < 0 { break }
                    }
                    guard iterator.level > 1, depth >= 0,
                          let root = url.pathComponents.suffix(iterator.level).first,
                          resolved.path == base + root || resolved.path.hasPrefix(base + root + "/") else {
                        throw ArchiveError.message("压缩包中有跨目录的符号链接，请选择解压到同名文件夹。")
                    }
                }
            } else if info.isDirectory != true && (info.isRegularFile != true || (info.linkCount ?? 1) > 1) {
                throw ArchiveError.message("已停止解压，压缩包中包含不支持的特殊文件或硬链接。")
            }
            if info.isSymbolicLink != true { try quarantine.apply(to: url) }
        }
        if let failure { throw failure }
        return count
    }
}
