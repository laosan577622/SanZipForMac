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

public enum ArchiveNames {
    public static func extractionFolder(for url: URL) -> String {
        let base = url.pathExtension == "001" ? url.deletingPathExtension() : url
        let name = CompressedTar(base)?.name ?? base.deletingPathExtension().lastPathComponent
        return ["", ".", ".."].contains(name) ? "解压文件" : name
    }
}
