import Foundation
import SystemArchive

// 7zz doesn't recognize the LZIP wrapper. Let macOS decode just this stream,
// using a caller-provided writer so the decoder never chooses an output path.
enum LzipStream {
    static func read(_ files: [URL], headerOnly: Bool = false, output: StreamWriter? = nil,
                     progress: ProgressHandler = { _ in }) throws {
        try Task.checkCancellation()
        // libarchive treats the null-terminated list as one continuous stream.
        let paths = files.map { strdup($0.path) }
        defer { for path in paths { free(path) } }
        guard !paths.isEmpty, !paths.contains(nil) else { throw ArchiveError.message("无法读取 LZIP 文件路径。") }
        var names = paths.map { UnsafePointer($0) } + [nil]
        guard let reader = archive_read_new() else { throw ArchiveError.message("无法初始化 LZIP 解码器。") }
        defer { archive_read_free(reader) }
        var entry: OpaquePointer?
        let blockSize = 128 * 1024
        guard archive_read_support_filter_lzip(reader) == 0,
              archive_read_support_format_raw(reader) == 0,
              archive_read_open_filenames(reader, &names, blockSize) == 0,
              archive_filter_code(reader, 0) == ARCHIVE_FILTER_LZIP,
              archive_read_next_header(reader, &entry) == 0 else {
            throw ArchiveError.message("无法打开 LZIP 文件，请检查文件是否完整。")
        }
        if headerOnly { return }
        let total = try files.reduce(0.0) { $0 + Double(try $1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
        var buffer = Data(count: blockSize)
        var percent = -1
        while true {
            try Task.checkCancellation()
            let count = buffer.withUnsafeMutableBytes { archive_read_data(reader, $0.baseAddress, $0.count) }
            guard count >= 0 else { throw ArchiveError.message("LZIP 数据校验失败。") }
            if count == 0 { break }
            try output?(buffer.prefix(count))
            if total > 0 {
                let next = min(99, Int(Double(archive_filter_bytes(reader, -1)) * 100 / total))
                if next > percent { percent = next; progress(Double(next) / 100) }
            }
        }
        progress(1)
    }
}
