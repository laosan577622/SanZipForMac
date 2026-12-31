import Foundation
import Darwin

public enum ArchiveEdit: Sendable {
    case add([URL], folder: String)
    case remove(Set<String>)
    case rename(String, to: String)
}

struct ArchiveRevision: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let size: off_t
    let modified: Int
    let nanos: Int

    init(_ url: URL) throws {
        var info = stat()
        guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1 else {
            throw ArchiveError.message("只能编辑独立的普通压缩包文件。")
        }
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        modified = info.st_mtimespec.tv_sec
        nanos = info.st_mtimespec.tv_nsec
    }
}

extension ArchiveIndex {
    public var editRestriction: String? {
        if url.pathExtension == "001" { return "分卷压缩包只支持读取。" }
        if !["zip", "7z", "tar"].contains(url.pathExtension.lowercased()),
           !["gzip", "xz", "bzip2"].contains(CompressedTar(url)?.codec ?? "") {
            return "此格式只支持读取。"
        }
        if revision == nil { return "无法安全替换这个文件。" }
        if !renamedComponents.isEmpty { return "旧编码 ZIP 需先解压，再创建 UTF-8 压缩包。" }
        if encrypted && items.contains(where: { !$0.isFolder && !$0.encrypted }) { return "混合加密的压缩包只支持读取。" }
        if fileCount != items.lazy.filter({ !$0.isFolder }).count { return "压缩包内有重复路径，无法安全编辑。" }
        return nil
    }

    private func requireVacant(_ paths: [String], except: String? = nil) throws {
        var names = Set(items.lazy.filter { $0.path != except }.map { $0.path.lowercased() })
        for path in paths {
            guard names.insert(path.lowercased()).inserted else {
                throw ArchiveError.message("压缩包中已存在「\(path)」，请使用其他名称。")
            }
        }
    }

    func prepareEdit(_ edit: ArchiveEdit, in stage: StagingArea, windows: Bool) throws -> EditPlan {
        if let editRestriction { throw ArchiveError.message(editRestriction) }
        switch edit {
        case .add(let urls, let folder):
            guard folder.isEmpty || items.contains(where: { $0.path == folder && $0.isFolder }) else {
                throw ArchiveError.message("目标文件夹已不存在。")
            }
            let files = urls.filter { !windows || !WindowsNames.metadata($0.lastPathComponent) }
            guard !files.isEmpty else { throw ArchiveError.message("没有可添加的项目。") }
            let paths = files.map { (folder.isEmpty ? "" : folder + "/") + $0.lastPathComponent }
            try requireVacant(paths)
            let base = stage.folder
            let destination = base.appendingPathComponent(folder, isDirectory: true)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            let original = url.resolvingSymlinksInPath().path
            for file in files {
                try Task.checkCancellation()
                let path = file.resolvingSymlinksInPath().path
                guard path != "/", path != original, !original.hasPrefix(path + "/"),
                      !file.lastPathComponent.contains(where: \.isNewline) else {
                    throw ArchiveError.message("不能添加压缩包本身、它的父目录或名称含换行的文件。")
                }
                try FileManager.default.copyItem(at: file, to: destination.appendingPathComponent(file.lastPathComponent))
            }
            var flags = ["-sse", "-snl"] + (try stage.filter(paths))
            if windows {
                flags += try stage.windowsOptions(for: paths.map { base.appendingPathComponent($0) },
                                                  zip: url.pathExtension.lowercased() == "zip")
            }
            return EditPlan(command: "a", flags: flags, required: Set(paths))
        case .remove(let paths):
            guard !paths.isEmpty else { throw ArchiveError.message("请选择要删除的项目。") }
            let originals = try filterPaths(paths)
            guard !originals.isEmpty else { throw ArchiveError.message("无法定位要删除的项目。") }
            return EditPlan(command: "d", flags: try stage.filter(originals), deleted: paths)
        case .rename(let path, let name):
            guard let item = items.first(where: { $0.path == path }), let original = try filterPaths([path]).first,
                  !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, ![".", ".."].contains(name),
                  !name.contains("/"), !name.contains("\\"), !name.contains("\0"), !name.contains(where: \.isNewline),
                  name.utf8.count <= 255 else {
                throw ArchiveError.message("请输入有效的单个文件或文件夹名称。")
            }
            let newPath = item.parent.isEmpty ? name : item.parent + "/" + name
            try requireVacant([newPath], except: path)
            let prefix = original.hasPrefix("./") ? "./" : ""
            return EditPlan(command: "rn", arguments: [original, prefix + newPath], required: [newPath],
                            deleted: [path], rename: (path, newPath))
        }
    }
}

struct EditPlan {
    let command: String
    var flags: [String] = []
    var arguments: [String] = []
    var required: Set<String> = []
    var deleted: Set<String> = []
    var rename: (from: String, to: String)?

    func validate(before: ArchiveIndex, after: ArchiveIndex) throws {
        let paths = Set(after.items.map(\.path))
        guard required.isSubset(of: paths), deleted.isDisjoint(with: paths) else {
            throw ArchiveError.message("压缩包目录未按预期更新，已保留原文件。")
        }
        if before.encrypted && (!after.encrypted || after.items.contains(where: { !$0.isFolder && !$0.encrypted })) {
            throw ArchiveError.message("修改会改变加密保护，已保留原文件。加密包内需至少保留一个加密文件。")
        }
        let files = Dictionary(uniqueKeysWithValues: after.items.filter { !$0.isFolder }.map { ($0.path, $0) })
        for file in before.items where !file.isFolder {
            try Task.checkCancellation()
            var path = file.path
            if let rename, path == rename.from || path.hasPrefix(rename.from + "/") {
                path = rename.to + path.dropFirst(rename.from.count)
            } else if deleted.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
                continue
            }
            guard let updated = files[path], updated.size == file.size, updated.encrypted == file.encrypted else {
                throw ArchiveError.message("检测到其他文件受到影响，已取消修改。")
            }
        }
    }
}

extension SevenZip {
    public func edit(_ edit: ArchiveEdit, in archive: ArchiveIndex, password: String? = nil,
                     windowsCompatible: Bool = true, progress: @escaping ProgressHandler = { _ in }) async throws -> ArchiveIndex {
        let source = archive.url
        let conflict = ArchiveError.message("压缩包已在其他位置更改，请重新打开后再编辑。")
        guard try ArchiveRevision(source) == archive.revision else { throw conflict }
        let stage = try StagingArea(at: source.deletingLastPathComponent())
        defer { stage.dispose() }
        let plan = try archive.prepareEdit(edit, in: stage, windows: windowsCompatible)
        let wrapper = CompressedTar(source)
        let format = wrapper == nil ? source.pathExtension.lowercased() : "tar"
        let working = stage.root.appendingPathComponent("edit." + format)
        let fm = FileManager.default
        let key = archive.encrypted ? password : nil
        var flags = ["-t" + format, "-ssc"] + plan.flags
        if archive.encrypted {
            guard let key, !key.isEmpty else { throw ArchiveError.needsPassword }
            try await verify(source, password: key)
            flags.append(format == "7z" ? "-mhe=on" : "-mem=AES256")
        }
        if let wrapper {
            try await unwrap(source, codec: wrapper.codec, to: working)
        } else {
            try fm.copyItem(at: source, to: working)
        }
        try Task.checkCancellation()
        let directory = plan.command == "a" ? stage.folder : stage.root
        try await invoke(plan.command, flags + ["--", working.path] + plan.arguments,
                         in: directory, writable: stage.root, password: key, progress: { progress($0 * 0.5) })
        let result: URL
        if let wrapper {
            result = stage.root.appendingPathComponent(source.lastPathComponent)
            try await compressTar(working, to: result, codec: wrapper.codec, level: .balanced, progress: { progress(0.5 + 0.25 * $0) })
        } else {
            result = working
        }
        try await verify(result, password: key, progress: { progress(0.75 + 0.24 * $0) })
        var updated = try await inspect(result, password: key, windowsCompatible: archive.windowsCompatible)
        try plan.validate(before: archive, after: updated)
        try DownloadQuarantine(of: source).apply(to: result)
        try Task.checkCancellation()
        guard try ArchiveRevision(source) == archive.revision else { throw conflict }
        // Both files are on the same volume. Preserve the original's metadata.
        _ = try fm.replaceItemAt(source, withItemAt: result)
        updated.relocate(to: source)
        progress(1)
        return updated
    }
}
