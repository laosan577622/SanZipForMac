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

// Finder Sync uses only the names supplied by Finder. Directory access and
// validation are left to the host, off the menu's main thread.
struct VolumeName {
    enum Kind { case numbered, zip, partRAR, oldRAR }
    let kind: Kind
    let stem: String
    let number: Int?   // nil for the .zip or .rar file that can also stand alone
    let width: Int

    init?(_ name: String) {
        let file = name as NSString
        let ext = file.pathExtension.lowercased()
        let base = file.deletingPathExtension
        let inner = (base as NSString).pathExtension.lowercased()
        func digits(_ text: String, minimum: Int) -> Int? {
            guard (minimum...9).contains(text.utf8.count),
                  text.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int(text)
        }

        if ext == "rar", inner.hasPrefix("part"),
           let n = digits(String(inner.dropFirst(4)), minimum: 1), n > 0 {
            kind = .partRAR
            stem = (base as NSString).deletingPathExtension
            number = n
            width = inner.count - 4
        } else if ext == "zip" || ext == "rar" {
            kind = ext == "zip" ? .zip : .oldRAR
            stem = base
            number = nil
            width = 2
        } else if ext.hasPrefix("z"), let n = digits(String(ext.dropFirst()), minimum: 2), n > 0 {
            kind = .zip
            stem = base
            number = n
            width = 2
        } else if ext.hasPrefix("r"), ext.count == 3, let n = digits(String(ext.dropFirst()), minimum: 2) {
            kind = .oldRAR
            stem = base
            number = n
            width = 2
        } else if let n = digits(ext, minimum: 2), n > 0,
                  ext.count == 3 || (ext.count > 3 && ext.hasPrefix("0")) ||
                  ["7z", "zip", "rar", "tar", "gz", "bz2", "xz", "zst", "tgz", "lz", "lzma"].contains(inner) {
            kind = .numbered
            stem = base
            number = n
            width = ext.count
        } else {
            return nil
        }
        guard !["", ".", ".."].contains(stem) else { return nil }
    }

    var firstNumber: Int { kind == .oldRAR ? 0 : 1 }
    var anchor: String? {
        switch kind {
        case .zip: stem + ".zip"
        case .oldRAR: stem + ".rar"
        default: nil
        }
    }

    func filename(_ position: Int) -> String {
        let digits = String(position)
        let padded = String(repeating: "0", count: max(0, width - digits.count)) + digits
        switch kind {
        case .numbered: return stem + "." + padded
        case .partRAR: return stem + ".part" + padded + ".rar"
        case .zip: return stem + ".z" + padded
        case .oldRAR: return stem + ".r" + padded
        }
    }
}

public enum ArchiveNames {
    public static func isVolume(_ url: URL) -> Bool {
        VolumeName(url.lastPathComponent)?.number != nil
    }

    // Keep one original URL per set, in selection order. Compression and
    // per-file hashing must always receive the unmodified selection.
    public static func grouped(_ urls: [URL]) -> [URL] {
        struct Group: Hashable {
            let directory: URL
            let stem: String
            let kind: VolumeName.Kind
        }
        var seen = Set<Group>()
        return urls.filter { url in
            guard let volume = VolumeName(url.lastPathComponent) else { return true }
            return seen.insert(Group(directory: url.deletingLastPathComponent().standardizedFileURL,
                                     stem: volume.stem, kind: volume.kind)).inserted
        }
    }

    static func logicalURL(for url: URL) -> URL {
        guard let part = VolumeName(url.lastPathComponent), part.number != nil else { return url }
        let name = part.anchor ?? (part.kind == .partRAR ? part.stem + ".rar" : part.stem)
        return url.deletingLastPathComponent().appendingPathComponent(name, isDirectory: false)
    }

    public static func extractionFolder(for url: URL) -> String {
        let base = logicalURL(for: url)
        let name = CompressedTar(base)?.name ?? base.deletingPathExtension().lastPathComponent
        return ["", ".", ".."].contains(name) ? "解压文件" : name
    }
}
