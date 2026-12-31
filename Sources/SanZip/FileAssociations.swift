import AppKit
import UniformTypeIdentifiers
import Observation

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
