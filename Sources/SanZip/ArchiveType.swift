import Foundation
import UniformTypeIdentifiers

struct ArchiveType: Identifiable {
    let title: String
    let type: UTType
    var id: String { type.identifier }

    private static let extensions = ["zip", "7z", "rar", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz",
                                     "txz", "zst", "lzma", "lz", "cab", "cpio", "xar", "wim"]

    // Finder dispatches all filename tags of a type, including .gzip, .bz and .pax.
    static let openExtensions = Set(extensions).union([
        "gzip", "bz", "bzip2", "zstd", "tzst", "iso", "ar", "jar", "apk", "deb", "rpm", "001"
    ]).union(supported.flatMap {
        ($0.type.tags[.filenameExtension] ?? []).map { $0.lowercased() }
    })

    static let supported: [ArchiveType] = {
        var entries = [ArchiveType]()
        // On some systems aliases like .tbz and .tbz2 resolve to one UTI.
        // Never offer to reassign a broad supertype such as public.data.
        for ext in extensions {
            guard let type = UTType(filenameExtension: ext), type.isDeclared, type != .archive,
                  type != .data, type != .item, type != .content, !type.conforms(to: .directory) else { continue }
            guard !entries.contains(where: { $0.type == type }) else { continue }
            var tags = [ext]
            for alias in type.tags[.filenameExtension] ?? [] where !tags.contains(alias.lowercased()) {
                tags.append(alias.lowercased())
            }
            let title = tags.map { $0 == "7z" ? $0 : $0.uppercased() }.joined(separator: " / ")
            entries.append(ArchiveType(title: title, type: type))
        }
        return entries
    }()
}
