import Foundation

// Only named TAR wrappers are transparent. A standalone .gz or a ZIP containing
// another archive must keep its own entries and extraction semantics.
struct CompressedTar {
    let codec: String
    let name: String

    init?(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        let stem = url.deletingPathExtension()
        switch ext {
        case "tgz": codec = "gzip"
        case "tbz", "tbz2": codec = "bzip2"
        case "txz": codec = "xz"
        case "tzst": codec = "zstd"
        default:
            guard stem.pathExtension.lowercased() == "tar" else { return nil }
            switch ext {
            case "gz", "gzip": codec = "gzip"
            case "bz", "bz2", "bzip2": codec = "bzip2"
            case "xz", "lzma": codec = ext
            case "zst", "zstd": codec = "zstd"
            case "lz": codec = "lzip"
            default: return nil
            }
            name = stem.deletingPathExtension().lastPathComponent
            return
        }
        name = stem.lastPathComponent
    }
}

public struct ArchiveItem: Sendable, Identifiable, Hashable {
    public let path: String
    public let isFolder: Bool
    public let size: Int64?
    public let modified: String
    public let encrypted: Bool
    public var id: String { path }
    public var name: String { String(path.split(separator: "/").last ?? "") }
    public var parent: String { path.lastIndex(of: "/").map { String(path[..<$0]) } ?? "" }
}

public struct ArchiveIndex: Sendable {
    public let url: URL
    public let items: [ArchiveItem]
    public let fileCount: Int
    public let totalBytes: Int64?
    public let encrypted: Bool
    private let children: [String: [ArchiveItem]]
    private let sourcePaths: [String: String]
    private let singleStream: Bool

    public var extractionFolderName: String {
        let name = CompressedTar(url)?.name ?? url.deletingPathExtension().lastPathComponent
        return ["", ".", ".."].contains(name) ? "解压文件" : name
    }

    public func contents(in folder: String) -> [ArchiveItem] { children[folder] ?? [] }

    func filterPaths(_ selection: Set<String>) throws -> [String] {
        if singleStream, selection == Set(sourcePaths.keys) { return [] }
        return try selection.sorted().compactMap { path in
            guard let original = sourcePaths[path] else { throw ArchiveError.message("所选项目已不存在，请重新打开压缩包。") }
            var prefix = path[...]
            while let slash = prefix.lastIndex(of: "/") {
                prefix = prefix[..<slash]
                if selection.contains(String(prefix)) { return nil }
            }
            return original
        }
    }

    init(url: URL, listing: String) throws {
        var byPath = [String: ArchiveItem]()
        var paths = [String: String]()
        var sizes = [String: Int64]()
        var unknownSizes = Set<String>()
        var count = 0
        var total: Int64 = 0
        var locked = false
        var unnamedStream = false
        let streamName = url.deletingPathExtension().lastPathComponent
        var fields = [String: String]()

        func finishItem() throws {
            defer { fields.removeAll(keepingCapacity: true) }
            guard fields["Path"] != nil || fields["Size"] != nil else { return }
            try Task.checkCancellation()
            // Raw compression streams (notably .xz) have no path field.
            if fields["Path"] == nil { unnamedStream = true }
            let original = fields["Path"] ?? streamName
            let parts = original.split(separator: "/").filter { $0 != "." }
            guard !original.hasPrefix("/"), !parts.contains(".."), !original.contains("\0"),
                  !original.contains(where: \.isNewline), parts.count <= 512 else {
                throw ArchiveError.message("压缩包中包含不安全或过深的路径。")
            }
            guard !parts.isEmpty else { return }
            let path = parts.joined(separator: "/")
            let folder = fields["Folder"] == "+" || fields["Attributes"]?.hasPrefix("D") == true ||
                fields["Mode"]?.hasPrefix("d") == true || original.hasSuffix("/")
            // Some streams (BZip2, Zstandard) omit the unpacked size until decoded.
            let size = Int64(fields["Size"] ?? "").map { max(0, $0) }
            let encrypted = fields["Encrypted"] == "+"
            locked = locked || encrypted
            if !folder {
                count += 1
                if let size {
                    guard total <= Int64.max - size else { throw ArchiveError.message("压缩包报告的文件大小异常。") }
                    total += size
                } else { unknownSizes.insert("") }
            }
            var parent = ""
            for part in parts.dropLast() {
                parent = parent.isEmpty ? String(part) : parent + "/" + part
                if !folder {
                    if let size { sizes[parent, default: 0] += size }
                    else { unknownSizes.insert(parent) }
                }
                if paths[parent] == nil { paths[parent] = (original.hasPrefix("./") ? "./" : "") + parent }
                if byPath[parent] == nil {
                    byPath[parent] = ArchiveItem(path: parent, isFolder: true, size: 0, modified: "", encrypted: false)
                }
            }
            paths[path] = original
            byPath[path] = ArchiveItem(path: path, isFolder: folder, size: size,
                                       modified: String((fields["Modified"] ?? "").prefix(16)), encrypted: encrypted)
        }

        for line in listing.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.isEmpty { try finishItem(); continue }
            guard let sep = line.range(of: " = ") else { continue }
            let key = String(line[..<sep.lowerBound])
            if key == "Path" && fields["Path"] != nil { try finishItem() }
            fields[key] = String(line[sep.upperBound...])
        }
        try finishItem()
        let all = byPath.values.map { item in
            guard item.isFolder else { return item }
            return ArchiveItem(path: item.path, isFolder: true, size: unknownSizes.contains(item.path) ? nil : (sizes[item.path] ?? 0),
                               modified: item.modified, encrypted: item.encrypted)
        }.sorted {
            if $0.isFolder != $1.isFolder { return $0.isFolder }
            return $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
        self.url = url
        items = all
        children = Dictionary(grouping: all, by: \.parent)
        sourcePaths = paths
        singleStream = unnamedStream && count == 1 && all.count == 1
        fileCount = count
        totalBytes = unknownSizes.isEmpty ? total : nil
        self.encrypted = locked
    }
}
