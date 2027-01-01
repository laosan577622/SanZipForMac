import Foundation
import Darwin

struct DownloadQuarantine {
    private let name = "com.apple.quarantine"
    private let value: [UInt8]

    // Opening an unmarked part must not discard another part's quarantine.
    init(sources: [URL]) throws {
        for url in sources {
            try Task.checkCancellation()
            let marker = try Self(of: url)
            if !marker.value.isEmpty {
                value = marker.value
                return
            }
        }
        value = []
    }

    init(of url: URL) throws {
        let count = getxattr(url.path, name, nil, 0, 0, XATTR_NOFOLLOW)
        if count < 0 && errno != ENOATTR && errno != ENOTSUP {
            throw ArchiveError.message("无法读取下载文件的隔离信息。")
        }
        var bytes = [UInt8](repeating: 0, count: max(0, count))
        if count > 0 && getxattr(url.path, name, &bytes, count, 0, XATTR_NOFOLLOW) != count {
            throw ArchiveError.message("无法读取下载文件的隔离信息。")
        }
        value = bytes
    }

    func apply(to url: URL) throws {
        guard !value.isEmpty else { return }
        guard setxattr(url.path, name, value, value.count, 0, XATTR_NOFOLLOW) == 0 else {
            throw ArchiveError.message("无法保留文件的下载隔离信息，请更换保存位置。")
        }
    }
}

extension StagingArea {
    // Wildcards are safe only when every source path is literal. For unusual
    // source names, keep -spd and pass explicit AppleDouble names instead.
    func windowsOptions(for sources: [URL], zip: Bool) throws -> [String] {
        var flags = ["-xr!.DS_Store", "-xr!__MACOSX"]
        if zip { flags.append("-mcu=on") }
        if !sources.contains(where: { $0.path.contains("*") || $0.path.contains("?") }) {
            return flags + ["-xr!._*"]
        }
        var names = Set<String>()
        for source in sources {
            let info = try source.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard info.isDirectory == true, info.isSymbolicLink != true else { continue }
            for relative in try FileManager.default.subpathsOfDirectory(atPath: source.path) {
                try Task.checkCancellation()
                let name = (relative as NSString).lastPathComponent
                if name.hasPrefix("._") {
                    guard !name.contains(where: \.isNewline) else { throw ArchiveError.message("文件名中包含换行。") }
                    names.insert(name)
                }
            }
        }
        if !names.isEmpty {
            let skip = root.appendingPathComponent("exclude.txt")
            try names.joined(separator: "\n").write(to: skip, atomically: false, encoding: .utf8)
            flags.append("-xr@" + skip.path)
        }
        return flags
    }

    func restoreNames(_ replacements: [String: String]) throws {
        guard !replacements.isEmpty else { return }
        let fm = FileManager.default
        var tasks = [(URL, String)]()
        var failure: Error?
        guard let files = fm.enumerator(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey],
            errorHandler: { _, error in failure = error; return false }) else {
            throw ArchiveError.message("无法读取解压目录。")
        }
        for case let file as URL in files {
            try Task.checkCancellation()
            if try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true { files.skipDescendants() }
            let relative = file.pathComponents.suffix(files.level).joined(separator: "/")
            if let name = replacements[relative] { tasks.append((file, name)) }
        }
        if let failure { throw failure }
        for (file, name) in tasks.reversed() {
            let target = file.deletingLastPathComponent().appendingPathComponent(name)
            guard renamex_np(file.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
                throw ArchiveError.message("转换中文文件名时发生冲突，请关闭 Windows 兼容后重试。")
            }
        }
    }

    func singleFolder() throws -> URL? {
        let children = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard children.count == 1, let child = children.first else { return nil }
        let info = try child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return info.isDirectory == true && info.isSymbolicLink != true ? child : nil
    }

    // Only move validated top-level items. Never merge into an existing folder
    // or apply the archive's quarantine to the user's destination directory.
    func publishContents(to parent: URL) throws {
        let fm = FileManager.default
        let names = try fm.contentsOfDirectory(atPath: folder.path)
        var moved = [(source: URL, output: URL, inode: ino_t)]()
        do {
            for name in names {
                try Task.checkCancellation()
                let source = folder.appendingPathComponent(name)
                var info = stat()
                guard lstat(source.path, &info) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                let directory = info.st_mode & S_IFMT == S_IFDIR
                let target = parent.appendingPathComponent(name, isDirectory: directory)
                let output = try publish(source, as: target, directory: directory)
                moved.append((source, output, info.st_ino))
            }
        } catch {
            for item in moved.reversed() {
                var info = stat()
                guard lstat(item.output.path, &info) == 0, info.st_ino == item.inode else { continue }
                _ = renamex_np(item.output.path, item.source.path, UInt32(RENAME_EXCL))
            }
            throw error
        }
    }

    // Allocate one common basename for the whole set. Publish .001 last so a
    // reader cannot open an incomplete set. Roll back only files we just moved.
    func publishParts(of output: URL, as target: URL) throws -> URL {
        let fm = FileManager.default
        let prefix = output.lastPathComponent + "."
        let parts = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(prefix) && Int($0.pathExtension) != nil }
            .sorted { (Int($0.pathExtension) ?? 0) > (Int($1.pathExtension) ?? 0) }
        guard parts.last?.pathExtension == "001" else { throw ArchiveError.message("没有生成首个分卷。") }
        let parent = target.deletingLastPathComponent()
        let existing = try fm.contentsOfDirectory(atPath: parent.path)
        let used = Set(existing.compactMap { name -> String? in
            let path = name as NSString
            guard path.pathExtension.count >= 3, Int(path.pathExtension) != nil else { return nil }
            return path.deletingPathExtension.lowercased()
        })
        for i in 1...9999 {
            try Task.checkCancellation()
            let base = i == 1 ? target : parent.appendingPathComponent("\(target.deletingPathExtension().lastPathComponent) \(i).\(target.pathExtension)")
            if used.contains(base.lastPathComponent.lowercased()) { continue }
            var moved = [(URL, URL)]()
            do {
                for part in parts {
                    try Task.checkCancellation()
                    let final = base.appendingPathExtension(part.pathExtension)
                    guard renamex_np(part.path, final.path, UInt32(RENAME_EXCL)) == 0 else {
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                    moved.append((part, final))
                }
                return base.appendingPathExtension("001")
            } catch {
                for (part, final) in moved.reversed() { try? fm.moveItem(at: final, to: part) }
                throw error
            }
        }
        throw ArchiveError.message("同名分卷过多，请更换保存位置。")
    }
}

extension SevenZip {
    func compressTar(_ tar: URL, to destination: URL, codec: String, level: CompressionLevel,
                     progress: @escaping ProgressHandler) async throws {
        try Task.checkCancellation()
        let directory = tar.deletingLastPathComponent()
        let strength = level == .store ? CompressionLevel.balanced.rawValue : level.rawValue
        let args = ["-t" + codec, "-mx=\(strength)", "-sse", "--", destination.path, tar.lastPathComponent]
        try await invoke("a", args, in: directory, writable: directory, password: nil, progress: progress)
    }
}
