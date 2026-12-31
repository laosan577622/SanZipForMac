import Foundation
import CoreFoundation

enum WindowsNames {
    static func metadata(_ name: String) -> Bool {
        name == ".DS_Store" || name == "__MACOSX" || name.hasPrefix("._")
    }

    // 7zz on macOS represents undecodable ZIP bytes as U+EFxx. Convert only
    // such components. Keep the unconverted path for 7-Zip selection lists.
    static func decoded(_ component: String) -> String {
        guard component.unicodeScalars.contains(where: { (0xEF80...0xEFFF).contains($0.value) }) else { return component }
        var bytes = Data()
        for scalar in component.unicodeScalars {
            if (0xEF80...0xEFFF).contains(scalar.value) {
                bytes.append(UInt8(scalar.value - 0xEF00))
            } else {
                bytes.append(contentsOf: scalar.utf8)
            }
        }
        let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(0x0632)) // GB18030
        guard let name = String(data: bytes, encoding: encoding), !["", ".", ".."].contains(name),
              !name.contains("/"), !name.contains("\0"), !name.contains(where: \.isNewline) else { return component }
        return name
    }
}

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
    public private(set) var url: URL
    private(set) var revision: ArchiveRevision?
    public let items: [ArchiveItem]
    public let fileCount: Int
    public let totalBytes: Int64?
    public let encrypted: Bool
    private let children: [String: [ArchiveItem]]
    private let sourcePaths: [String: String]
    private let singleStream: Bool
    let renamedComponents: [String: String]
    public let windowsCompatible: Bool

    public func suggestedFolderName(smart: Bool) -> String {
        let roots = contents(in: "")
        if smart, roots.count == 1, let first = roots.first, first.isFolder { return first.name }
        return extractionFolderName
    }

    public var extractionFolderName: String { Self.extractionFolderName(for: url) }

    public static func extractionFolderName(for url: URL) -> String {
        let base = url.pathExtension == "001" ? url.deletingPathExtension() : url
        let name = CompressedTar(base)?.name ?? base.deletingPathExtension().lastPathComponent
        return ["", ".", ".."].contains(name) ? "解压文件" : name
    }

    public func contents(in folder: String) -> [ArchiveItem] { children[folder] ?? [] }

    mutating func relocate(to source: URL) {
        url = source
        revision = try? ArchiveRevision(source)
    }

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

    init(url: URL, listing: String, windowsCompatible: Bool = true) throws {
        self.windowsCompatible = windowsCompatible
        let decode = windowsCompatible && (url.pathExtension.lowercased() == "zip" || url.lastPathComponent.lowercased().hasSuffix(".zip.001"))
        var renames = [String: String]()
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
            let raw = original.split(separator: "/").filter { $0 != "." }
            guard !original.hasPrefix("/"), !raw.contains(".."), !original.contains("\0"),
                  !original.contains(where: \.isNewline), raw.count <= 512 else {
                throw ArchiveError.message("压缩包中包含不安全或过深的路径。")
            }
            let convert = decode && fields["Characteristics"]?.contains("UTF8") != true
            let parts = raw.map { convert ? WindowsNames.decoded(String($0)) : String($0) }
            guard !parts.isEmpty else { return }
            let path = parts.joined(separator: "/")
            if convert {
                for i in raw.indices where parts[i] != raw[i] {
                    renames[raw[...i].joined(separator: "/")] = parts[i]
                }
            }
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
            var rawParent = ""
            for (i, part) in parts.dropLast().enumerated() {
                parent = parent.isEmpty ? part : parent + "/" + part
                rawParent = rawParent.isEmpty ? String(raw[i]) : rawParent + "/" + raw[i]
                if !folder {
                    if let size { sizes[parent, default: 0] += size }
                    else { unknownSizes.insert(parent) }
                }
                if paths[parent] == nil { paths[parent] = (original.hasPrefix("./") ? "./" : "") + rawParent }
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
        revision = try? ArchiveRevision(url)
        items = all
        children = Dictionary(grouping: all, by: \.parent)
        sourcePaths = paths
        renamedComponents = renames
        singleStream = unnamedStream && count == 1 && all.count == 1
        fileCount = count
        totalBytes = unknownSizes.isEmpty ? total : nil
        self.encrypted = locked
    }
}
