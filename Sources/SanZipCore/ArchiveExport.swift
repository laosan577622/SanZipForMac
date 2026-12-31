import Foundation
import Darwin

// A Quick Look URL remains available only while the presenter owns this object.
public final class PreviewFile: Sendable {
    public let url: URL
    private let stage: StagingArea

    fileprivate init(url: URL, stage: StagingArea) {
        self.url = url
        self.stage = stage
    }

    deinit { stage.dispose() }
}

extension SevenZip {
    public func preview(_ item: ArchiveItem, in archive: ArchiveIndex, password: String? = nil,
                        progress: @escaping ProgressHandler = { _ in }) async throws -> PreviewFile {
        guard !item.isFolder else { throw ArchiveError.message("请选择一个文件进行预览。") }
        let stage = try StagingArea(at: FileManager.default.temporaryDirectory)
        do {
            let url = try await materialize(item, from: archive, at: stage, password: password, progress: progress)
            return PreviewFile(url: url, stage: stage)
        } catch {
            stage.dispose()
            throw error
        }
    }

    public func export(_ item: ArchiveItem, from archive: ArchiveIndex, to destination: URL,
                       password: String? = nil) async throws {
        let stage = try StagingArea(at: destination.deletingLastPathComponent())
        defer { stage.dispose() }
        let source = try await materialize(item, from: archive, at: stage, password: password, progress: { _ in })
        try Task.checkCancellation()
        // Finder supplies the exact promised name. Never replace a pre-existing file.
        guard renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    private func materialize(_ item: ArchiveItem, from archive: ArchiveIndex, at stage: StagingArea,
                             password: String?, progress: @escaping ProgressHandler) async throws -> URL {
        guard archive.items.contains(item) else { throw ArchiveError.message("请重新打开压缩包。") }
        let root = try await extract(archive, to: stage.root, selection: [item.path],
                                     password: password, smart: false, progress: progress)
        var url = root
        for component in item.path.split(separator: "/") {
            url.appendPathComponent(String(component))
            guard try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
                throw ArchiveError.message("无法单独预览或拖出符号链接。")
            }
        }
        if item.isFolder {
            guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                throw ArchiveError.message("文件夹内容已变化，请重新打开压缩包。")
            }
            // Relative links must remain contained after removing the parent directories.
            _ = try validateExtractedFiles(in: url, archive: archive.url)
        } else if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile != true {
            throw ArchiveError.message("无法读取所选文件。")
        }
        try Task.checkCancellation()
        return url
    }
}
