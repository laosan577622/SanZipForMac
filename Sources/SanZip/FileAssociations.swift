import AppKit
import UniformTypeIdentifiers
import Observation

struct ArchiveType: Identifiable {
    let title: String
    let type: UTType
    var id: String { type.identifier }

    private static let extensions = ["zip", "7z", "rar", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz",
                                     "txz", "zst", "lzma", "lz", "cab", "cpio", "xar", "wim"]

    // Finder dispatches all filename tags of a type, including .gzip, .bz and .pax.
    static let openExtensions = Set(extensions).union(supported.flatMap {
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

@MainActor @Observable
final class FileAssociations {
    struct Row: Identifiable {
        let format: ArchiveType
        let application: URL?
        let isSanZip: Bool
        let previous: URL?
        var id: String { format.id }
        var name: String { application?.deletingPathExtension().lastPathComponent ?? "未指定" }
    }

    private let target: URL
    private let defaults: UserDefaults
    private let previousKey = "previousDefaultApplications"
    private let lookup: (UTType) -> URL?
    private let change: (URL, UTType) async throws -> Void
    var rows = [Row]()
    var selection = Set<String>()
    var processing: String?
    var status: String?
    var problem: String?

    init(target: URL = Bundle.main.bundleURL, defaults: UserDefaults = .standard,
         lookup: @escaping (UTType) -> URL? = { NSWorkspace.shared.urlForApplication(toOpen: $0) },
         change: @escaping (URL, UTType) async throws -> Void = { app, type in
             try await NSWorkspace.shared.setDefaultApplication(at: app, toOpen: type)
         }) {
        self.target = target
        self.defaults = defaults
        self.lookup = lookup
        self.change = change
        refresh()
    }

    var available: Set<String> { Set(rows.filter { !$0.isSanZip }.map(\.id)) }
    var allSelected: Bool { !available.isEmpty && selection == available }

    private func matches(_ first: URL?, _ second: URL) -> Bool {
        guard let first else { return false }
        if first.standardizedFileURL.path == second.standardizedFileURL.path { return true }
        guard let id = Bundle(url: first)?.bundleIdentifier else { return false }
        return id == Bundle(url: second)?.bundleIdentifier
    }

    func refresh() {
        guard processing == nil else { return }
        let old = defaults.dictionary(forKey: previousKey) as? [String: String] ?? [:]
        rows = ArchiveType.supported.map { kind in
            let app = lookup(kind.type)
            let previous = old[kind.id].flatMap { path -> URL? in
                FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
            }
            return Row(format: kind, application: app, isSanZip: matches(app, target), previous: previous)
        }
        selection.formIntersection(available)
    }

    func apply(restoring: Row? = nil) async {
        guard processing == nil else { return }
        let requested = restoring.map { [$0] } ?? rows.filter { selection.contains($0.id) && !$0.isSanZip }
        guard !requested.isEmpty else { return }
        status = nil
        problem = nil
        var changed = 0
        defer {
            processing = nil
            refresh()
            if changed > 0 { status = restoring == nil ? "已关联 \(changed) 种格式" : "已恢复原打开方式" }
        }
        for row in requested {
            let before = lookup(row.format.type)
            let desired: URL
            if restoring != nil {
                guard matches(before, target), let old = row.previous else { return }
                desired = old
            } else {
                if matches(before, target) { continue }
                desired = target
            }
            processing = row.format.title
            do {
                try await change(desired, row.format.type)
                // A completed request alone does not mean Launch Services accepted it.
                guard matches(lookup(row.format.type), desired) else {
                    problem = "\(row.format.title) 的默认打开方式未改变。请检查系统提示后重试。"
                    break
                }
                var old = defaults.dictionary(forKey: previousKey) as? [String: String] ?? [:]
                old[row.id] = restoring == nil ? before?.path : nil
                defaults.set(old, forKey: previousKey)
                changed += 1
                selection.remove(row.id)
            } catch {
                problem = "\(row.format.title) 的默认打开方式未更改。\n\(error.localizedDescription)"
                break
            }
        }
    }
}
