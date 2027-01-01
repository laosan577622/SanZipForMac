import Foundation

// Resolve from any member. 7-Zip reads the original files in place, starting
// at .001, .part1.rar, .rar or the ZIP central directory in the final .zip.
struct ArchiveVolumes: Sendable {
    let entry: URL
    let files: [URL]
    let first: VolumeName

    var numbered: Bool { first.kind == .numbered }

    static func missing(_ name: String) -> ArchiveError {
        .message("缺少分卷「\(name)」。请将所有分卷放在同一文件夹，保留原文件名后重试。")
    }

    init?(_ url: URL) throws {
        guard let selected = VolumeName(url.lastPathComponent) else { return nil }
        let fm = FileManager.default
        let parent = url.deletingLastPathComponent()
        func file(_ name: String) -> URL { parent.appendingPathComponent(name, isDirectory: false) }

        // Do not enumerate the parent of each ordinary ZIP or RAR.
        if selected.number == nil {
            let suffix = selected.kind == .zip ? ".z01" : ".r00"
            guard fm.fileExists(atPath: file(selected.stem + suffix).path) ||
                  fm.fileExists(atPath: file(selected.stem + suffix.uppercased()).path) else { return nil }
        }

        var anchor: URL?
        var parts = [Int: URL]()
        let prefix = selected.stem + "."
        for name in try fm.contentsOfDirectory(atPath: parent.path) where name.hasPrefix(prefix) {
            try Task.checkCancellation()
            guard let part = VolumeName(name), part.kind == selected.kind, part.stem == selected.stem else { continue }
            if let number = part.number {
                guard parts.updateValue(file(name), forKey: number) == nil else {
                    throw ArchiveError.message("「\(name)」的分卷编号重复，请检查文件名。")
                }
            } else {
                guard anchor == nil else { throw ArchiveError.message("有多个同名压缩包，请检查分卷文件名。") }
                anchor = file(name)
            }
        }
        if let expected = selected.anchor, anchor == nil { throw Self.missing(expected) }
        let start = selected.firstNumber
        guard let initial = parts[start], let pattern = VolumeName(initial.lastPathComponent) else {
            // A selected part10.rar might belong to part1.rar or part01.rar.
            let earliest = parts.keys.min().flatMap { parts[$0] }.flatMap { VolumeName($0.lastPathComponent) }
            throw Self.missing((earliest ?? selected).filename(start))
        }
        // Walk the number of actual files, never the largest untrusted suffix.
        var ordered = anchor.map { [$0] } ?? []
        for number in start..<(start + parts.count) {
            try Task.checkCancellation()
            let expected = pattern.filename(number)
            guard let part = parts[number] else { throw Self.missing(expected) }
            guard part.lastPathComponent.lowercased() == expected.lowercased() else {
                throw ArchiveError.message("分卷编号不一致，请检查「\(part.lastPathComponent)」，应为「\(expected)」。")
            }
            ordered.append(part)
        }
        if let number = selected.number, parts[number] == nil { throw Self.missing(url.lastPathComponent) }
        for part in ordered {
            try Task.checkCancellation()
            let info = try part.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .isReadableKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true, info.isReadable == true,
                  (info.fileSize ?? 0) > 0 else {
                throw ArchiveError.message("分卷「\(part.lastPathComponent)」为空或无法读取，请检查文件。")
            }
        }
        entry = anchor ?? initial
        files = ordered
        first = pattern
    }

    // With -ba 7-Zip hides both missing-volume errors and the actual number
    // opened. Keep the technical header for sets, then pass only entries on.
    static func listing(_ output: String, matching volumes: ArchiveVolumes?) throws -> String {
        guard let divider = output.range(of: "\n\n----------\n") else {
            throw ArchiveError.message("无法读取压缩包目录，请检查文件是否完整。")
        }
        if let volumes {
            let count = output[..<divider.lowerBound].split(separator: "\n")
                .first { $0.hasPrefix("Volumes = ") }.flatMap { Int($0.dropFirst("Volumes = ".count)) } ?? 1
            guard count == volumes.files.count else {
                throw ArchiveError.message("找到 \(volumes.files.count) 个分卷，引擎读取了 \(count) 个。请检查文件名和分卷是否匹配。")
            }
        }
        return String(output[divider.upperBound...])
    }
}
