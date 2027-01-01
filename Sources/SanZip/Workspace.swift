import AppKit
import Observation
import SanZipCore
import UniformTypeIdentifiers

struct Record: Codable, Identifiable, Hashable {
    enum Kind: String, Codable {
        case create = "压缩完成"
        case extract = "解压完成"
        case verify = "校验通过"

        var symbol: String {
            switch self {
            case .create: "archivebox"
            case .extract: "folder"
            case .verify: "checkmark.shield"
            }
        }
    }

    var id = UUID()
    var date = Date()
    let kind: Kind
    let url: URL
}

enum Screen: Hashable {
    case home, compose, preview, history, result(Record)
}

enum Operation {
    enum AfterOpening {
        case browse, verify, append([URL])
    }

    case inspect(URL, then: AfterOpening = .browse)
    case compress(URL)
    case extract(URL, Set<String>)
    case extractHere(ArraySlice<URL>, destination: URL? = nil, layout: ExtractionLayout? = nil)
    case quickLook(ArchiveItem)
    case hash(URL)
    case hashMember(ArchiveItem)
    case edit(ArchiveEdit)
    case unlockDrag
    case verify

    var title: String {
        switch self {
        case .inspect(_, .verify): "正在校验"
        case .inspect(_, .append): "正在添加到压缩包"
        case .inspect(_, .browse): "正在读取目录"
        case .quickLook: "正在准备预览"
        case .edit: "正在更新压缩包"
        case .hash, .hashMember: "正在计算文件哈希"
        case .unlockDrag: "正在解锁压缩包"
        case .compress: "正在压缩"
        case .extract: "正在解压"
        case .extractHere(let files, _, _): files.count > 1 ? "正在解压（剩余 \(files.count) 项）" : "正在解压"
        case .verify: "正在校验"
        }
    }
}

enum PasswordRequest: Identifiable {
    case set
    case unlock(Operation, failed: Bool)
    var id: Int { switch self { case .set: 0; case .unlock: 1 } }
}

enum EditRequest: Identifiable {
    case rename(ArchiveItem)
    case remove(Set<String>)
    var id: Int { switch self { case .rename: 0; case .remove: 1 } }
}

enum Setting {
    static let animations = "playfulAnimations"
    static let format = "archiveFormat"
    static let level = "compressionLevel"
    static let history = "keepHistory"
    static let reveal = "revealOutput"
    static let extractOnOpen = "extractOnFinderOpen"
    static let records = "recentRecords"
    static let windows = "windowsCompatible"
    static let smart = "smartExtraction"
}

struct InputFile: Identifiable, Hashable {
    let url: URL
    let isFolder: Bool
    let bytes: Int64?
    var id: URL { url }
    var name: String { url.lastPathComponent }
    var base: String { isFolder ? name : url.deletingPathExtension().lastPathComponent }

    init(_ url: URL) {
        self.url = url
        let info = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        isFolder = info?.isDirectory ?? url.hasDirectoryPath
        bytes = isFolder ? nil : info?.fileSize.map(Int64.init)
    }
}

@MainActor @Observable
final class Workspace {
    static let shared = Workspace()
    private let engine = SevenZip()
    private let defaults = UserDefaults.standard
    private var task: Task<Void, Never>?
    private var currentID: UUID?
    private(set) var archivePassword: String?
    private var pendingQuit = false
    var screen = Screen.home
    var sources = [InputFile]()
    var inputSelection = Set<URL>()
    var format = ArchiveFormat.sevenZip
    var level = CompressionLevel.balanced
    var creationPassword = ""
    var volumeBytes: Int64?
    var windowsCompatible: Bool { defaults.bool(forKey: Setting.windows) }
    var smartExtraction: Bool { defaults.bool(forKey: Setting.smart) }
    var archive: ArchiveIndex?
    var folder = ""
    var query = ""
    var selection = Set<String>()
    var history = [Record]()
    var passwordRequest: PasswordRequest?
    var editRequest: EditRequest?
    var previewFile: PreviewFile?
    var hashes: FileHashes?
    var errorMessage: String?
    var job: Operation?
    var progress: Double?
    var cancelling = false

    var busy: Bool { job != nil }
    var title: String {
        if let job { return job.title }
        switch screen {
        case .home, .result: return "SanZip"
        case .compose: return "新建压缩包"
        case .preview: return archive?.url.lastPathComponent ?? "压缩包"
        case .history: return "最近任务"
        }
    }

    init() {
        defaults.register(defaults: [Setting.format: ArchiveFormat.sevenZip.rawValue,
                                     Setting.level: CompressionLevel.balanced.rawValue,
                                     Setting.windows: true, Setting.smart: true,
                                     Setting.history: true, Setting.reveal: false])
        if defaults.bool(forKey: Setting.history), let data = defaults.data(forKey: Setting.records),
           let records = try? JSONDecoder().decode([Record].self, from: data) {
            history = records
        }
    }

    func home() {
        guard !busy else { return }
        sources = []
        inputSelection = []
        creationPassword = ""
        volumeBytes = nil
        archivePassword = nil
        previewFile = nil
        hashes = nil
        archive = nil
        folder = ""
        query = ""
        selection = []
        screen = .home
    }

    func back() {
        if case .result(let record) = screen, record.kind != .create, archive != nil {
            screen = .preview
        } else { home() }
    }

    func chooseSources(appending: Bool = false) {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.title = "选择要压缩的项目"
        panel.prompt = "添加"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        present(panel) { [self] in add(panel.urls, appending: appending) }
    }

    func chooseArchive() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.title = "打开压缩包"
        panel.prompt = "打开"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.message = "将所有分卷放在同一文件夹，选择任意一卷即可。"
        present(panel) { [self] in openArchives(ArchiveNames.grouped(panel.urls)) }
    }

    func chooseHashFile() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.title = "校验文件哈希"
        panel.prompt = "计算哈希"
        panel.canChooseDirectories = false
        present(panel) { [self] in
            if let url = panel.url { run(.hash(url)) }
        }
    }

    func quickCompress(_ urls: [URL], as kind: ArchiveFormat) {
        guard !busy, !urls.isEmpty else { return }
        add(urls, appending: false)
        guard let first = sources.first else { return }
        format = kind
        let name = sources.count == 1 ? first.base : "归档"
        let destination = first.url.deletingLastPathComponent().appendingPathComponent(name + "." + kind.rawValue)
        run(.compress(destination))
    }

    func chooseExistingArchive(for urls: [URL]) {
        guard let first = urls.first, !busy else { return }
        let panel = NSOpenPanel()
        panel.title = "添加到已有压缩包"
        panel.directoryURL = first.deletingLastPathComponent()
        panel.prompt = "添加"
        panel.canChooseDirectories = false
        panel.message = "将所选 \(urls.count) 项添加到目标压缩包的根目录并保存。遇到同名项目时停止。"
        present(panel) { [self] in
            if let target = panel.url { run(.inspect(target, then: .append(urls))) }
        }
    }

    func chooseExtractionFolder(for urls: [URL]) {
        guard let first = urls.first, !busy else { return }
        let panel = NSOpenPanel()
        panel.title = "解压到"
        panel.prompt = "解压"
        panel.directoryURL = first.deletingLastPathComponent()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.message = "在所选位置为每个压缩包单独生成文件夹，重名时自动编号。"
        present(panel) { [self] in
            guard let destination = panel.url else { return }
            home()
            run(.extractHere(urls[...], destination: destination))
        }
    }

    func chooseAddition() {
        guard !busy, let archive, archive.editRestriction == nil else { return }
        let panel = NSOpenPanel()
        panel.title = "添加到压缩包"
        panel.prompt = "添加"
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        let location = folder.isEmpty ? archive.url.lastPathComponent : archive.url.lastPathComponent + "/" + folder
        panel.message = "添加到「\(location)」并更新原压缩包。同名项目不会被覆盖。"
        present(panel) { [self] in run(.edit(.add(panel.urls, folder: folder))) }
    }

    var selectedItem: ArchiveItem? {
        guard selection.count == 1, let path = selection.first else { return nil }
        return archive?.items.first { $0.path == path }
    }

    func requestRename() {
        guard !busy, archive?.editRestriction == nil, let selectedItem else { return }
        editRequest = .rename(selectedItem)
    }

    func requestRemoval() {
        guard !busy, archive?.editRestriction == nil, !selection.isEmpty else { return }
        editRequest = .remove(selection)
    }

    func togglePreview() {
        if previewFile != nil { previewFile = nil; return }
        guard !busy, selection.count == 1, let item = archive?.items.first(where: { selection.contains($0.path) && !$0.isFolder }) else { return }
        run(.quickLook(item))
    }

    private func present(_ panel: NSSavePanel, accept: @escaping @MainActor () -> Void) {
        if let window = NSApp.mainWindow {
            panel.beginSheetModal(for: window) { if $0 == .OK { accept() } }
        } else if panel.runModal() == .OK { accept() }
    }

    func accept(_ urls: [URL], fromFinder: Bool = false) {
        guard !busy, passwordRequest == nil else {
            errorMessage = "请先完成或取消当前操作。"
            return
        }
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        let areArchives = files.allSatisfy {
            (ArchiveType.openExtensions.contains($0.pathExtension.lowercased()) || ArchiveNames.isVolume($0)) &&
            !InputFile($0).isFolder
        }
        guard areArchives, fromFinder || (screen != .compose &&
              (files.count == 1 || files.contains(where: ArchiveNames.isVolume))) else {
            add(files, appending: screen == .compose)
            return
        }
        openArchives(ArchiveNames.grouped(files), fromFinder: fromFinder)
    }

    private func openArchives(_ files: [URL], fromFinder: Bool = false) {
        guard let first = files.first else { return }
        if fromFinder, defaults.bool(forKey: Setting.extractOnOpen) {
            home()
            run(.extractHere(files[...]))
        } else if files.count == 1 {
            run(.inspect(first))
        } else {
            let dialog = NSAlert()
            dialog.messageText = "选中了 \(files.count) 个压缩包"
            dialog.informativeText = "预览时一次打开一个压缩包。全部解压会在原位置分别生成文件夹。"
            dialog.addButton(withTitle: "预览第一个")
            dialog.addButton(withTitle: "全部解压")
            dialog.addButton(withTitle: "取消")
            switch dialog.runModal() {
            case .alertFirstButtonReturn: run(.inspect(first))
            case .alertSecondButtonReturn:
                home()
                run(.extractHere(files[...]))
            default: break
            }
        }
    }

    func add(_ urls: [URL], appending: Bool) {
        guard !busy, !urls.isEmpty else { return }
        if !appending {
            home()
            format = ArchiveFormat(rawValue: defaults.string(forKey: Setting.format) ?? "") ?? .sevenZip
            level = CompressionLevel(rawValue: defaults.integer(forKey: Setting.level)) ?? .balanced
            if !format.levels.contains(level) { level = .balanced }
        }
        var existing = Set(sources.map { $0.url.standardizedFileURL.path })
        for url in urls where existing.insert(url.standardizedFileURL.path).inserted {
            sources.append(InputFile(url))
        }
        screen = .compose
    }

    func remove(_ urls: Set<URL>) {
        sources.removeAll { urls.contains($0.url) }
        inputSelection.subtract(urls)
    }

    func saveArchive() {
        guard let first = sources.first, !busy else { return }
        let panel = NSSavePanel()
        panel.title = "保存压缩包"
        panel.prompt = "压缩"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.directoryURL = first.url.deletingLastPathComponent()
        let name = sources.count == 1 ? first.base : "归档"
        panel.nameFieldStringValue = name + "." + format.rawValue
        if !format.rawValue.contains("."), let type = UTType(filenameExtension: format.rawValue) {
            panel.allowedContentTypes = [type]
        }
        panel.message = volumeBytes == nil ? "如果已有同名文件，SanZip 会自动为新文件编号。" :
            "分卷按 .001、.002 依次命名，请将所有分卷保存在同一位置。"
        present(panel) { [self] in
            guard var url = panel.url else { return }
            if !url.lastPathComponent.lowercased().hasSuffix("." + format.rawValue) { url.appendPathExtension(format.rawValue) }
            run(.compress(url))
        }
    }

    func chooseDestination(for paths: Set<String>) {
        guard let archive, !busy else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = archive.url.deletingLastPathComponent()
        panel.prompt = "解压"
        let name = archive.suggestedFolderName(smart: smartExtraction && paths.isEmpty)
        panel.message = "将在所选位置新建「\(name)」文件夹。重名时自动编号。"
        present(panel) { [self] in
            if let url = panel.url { run(.extract(url, paths)) }
        }
    }

    func navigate(to path: String) {
        selection = []
        query = ""
        folder = path
    }

    func run(_ operation: Operation, password: String? = nil) {
        guard !busy else { return }
        let key: String?
        switch operation {
        case .inspect, .extractHere, .hash: key = password
        case .compress: key = creationPassword.isEmpty || !format.supportsPassword ? nil : creationPassword
        case .extract, .verify, .quickLook, .hashMember, .unlockDrag, .edit:
            guard let archive else { return }
            key = password ?? archivePassword
            if archive.encrypted && key == nil {
                passwordRequest = .unlock(operation, failed: false)
                return
            }
        }
        let id = UUID()
        previewFile = nil
        currentID = id
        job = operation
        progress = nil
        let update: ProgressHandler = { [weak self] fraction in
            Task { @MainActor [weak self] in
                guard self?.currentID == id else { return }
                self?.progress = fraction
            }
        }
        task = Task {
            var retry = operation
            var triedKey = key
            defer {
                job = nil
                currentID = nil
                cancelling = false
                task = nil
                if pendingQuit { NSApp.reply(toApplicationShouldTerminate: true) }
            }
            do {
                switch operation {
                case .inspect(let url, let action):
                    var index = try await engine.inspect(url, password: key, windowsCompatible: windowsCompatible)
                    try Task.checkCancellation()
                    switch action {
                    case .browse: break
                    case .verify:
                        if index.encrypted && key == nil { throw ArchiveError.needsPassword }
                        try await engine.verify(url, password: key, progress: update)
                    case .append(let files):
                        if index.encrypted && key == nil { throw ArchiveError.needsPassword }
                        index = try await engine.edit(.add(files, folder: ""), in: index, password: key,
                                                      windowsCompatible: windowsCompatible, progress: update)
                    }
                    archive = index
                    archivePassword = key
                    creationPassword = ""
                    sources = []
                    navigate(to: "")
                    if case .append(let urls) = action {
                        let names = Set(urls.map(\.lastPathComponent))
                        selection = Set(index.contents(in: "").filter { names.contains($0.name) }.map(\.path))
                    }
                    if case .verify = action { finish(.verify, url) }
                    else { screen = .preview }
                case .compress(let url):
                    let output = try await engine.create(sources.map(\.url), at: url, format: format, level: level,
                                                         password: key, windowsCompatible: windowsCompatible,
                                                         volumeBytes: format.supportsVolumes ? volumeBytes : nil, progress: update)
                    creationPassword = ""
                    sources = []
                    finish(.create, output)
                case .extract(let parent, let paths):
                    guard let archive else { return }
                    let output = try await engine.extract(archive, to: parent, selection: paths, password: key,
                                                          smart: smartExtraction, progress: update)
                    archivePassword = key
                    finish(.extract, output)
                case .extractHere(let selection, let destination, let layout):
                    var files = ArchiveNames.grouped(Array(selection))[...]
                    let resolved = layout ?? (smartExtraction ? .smart : .namedFolder)
                    while let url = files.first {
                        try Task.checkCancellation()
                        retry = .extractHere(files, destination: destination, layout: resolved)
                        job = retry
                        progress = nil
                        let (index, output) = try await engine.extractHere(url, destination: destination, password: triedKey,
                                                                         layout: resolved, windowsCompatible: windowsCompatible,
                                                                         progress: update)
                        archive = index
                        archivePassword = triedKey
                        files = files.dropFirst()
                        finish(.extract, output, revealWhenDone: files.isEmpty)
                        triedKey = nil
                    }
                case .verify:
                    guard let archive else { return }
                    try await engine.verify(archive.url, password: key, progress: update)
                    archivePassword = key
                    finish(.verify, archive.url)
                case .quickLook(let item), .hashMember(let item):
                    guard let archive else { return }
                    let file = try await engine.preview(item, in: archive, password: key, progress: update)
                    try Task.checkCancellation()
                    archivePassword = key
                    if case .quickLook = operation {
                        previewFile = file
                    } else {
                        progress = nil
                        defer { withExtendedLifetime(file) {} }
                        hashes = try await FileHashes.calculate(file.url, progress: update)
                    }
                case .hash(let url):
                    hashes = try await FileHashes.calculate(url, progress: update)
                case .unlockDrag:
                    guard let archive else { return }
                    try await engine.verify(archive.url, password: key, progress: update)
                    archivePassword = key
                case .edit(let edit):
                    guard let current = archive else { return }
                    let updated = try await engine.edit(edit, in: current, password: key,
                                                        windowsCompatible: windowsCompatible, progress: update)
                    archive = updated
                    archivePassword = key
                    let previous = folder
                    switch edit {
                    case .rename(let path, let name):
                        let parent = current.items.first { $0.path == path }?.parent ?? ""
                        navigate(to: parent)
                        selection = [parent.isEmpty ? name : parent + "/" + name]
                    case .add(let files, let target):
                        navigate(to: target)
                        let added = Set(files.map(\.lastPathComponent))
                        selection = Set(updated.contents(in: target).filter { added.contains($0.name) }.map(\.path))
                    case .remove:
                        navigate(to: updated.items.contains { $0.path == previous && $0.isFolder } ? previous : "")
                    }
                    screen = .preview
                }
            } catch is CancellationError {
                return
            } catch ArchiveError.needsPassword {
                if case .compress = operation {
                    errorMessage = "无法使用此密码创建压缩包，请检查密码和格式。"
                } else {
                    archivePassword = nil
                    passwordRequest = .unlock(retry, failed: triedKey != nil)
                }
            } catch {
                if case .extractHere(let files, _, _) = retry, let file = files.first {
                    errorMessage = "「\(file.lastPathComponent)」解压失败。\(error.localizedDescription)" +
                        (files.count > 1 ? "\n另有 \(files.count - 1) 个压缩包尚未处理。" : "")
                } else { errorMessage = error.localizedDescription }
            }
        }
    }

    func cancel() {
        cancelling = true
        task?.cancel()
    }

    func shouldQuit() -> NSApplication.TerminateReply {
        guard busy else { return .terminateNow }
        pendingQuit = true
        cancel()
        return .terminateLater
    }

    private func finish(_ kind: Record.Kind, _ url: URL, revealWhenDone: Bool = true) {
        let record = Record(kind: kind, url: url)
        if defaults.bool(forKey: Setting.history) {
            history.insert(record, at: 0)
            history = Array(history.prefix(30))
            defaults.set(try? JSONEncoder().encode(history), forKey: Setting.records)
        }
        screen = .result(record)
        if kind != .verify && revealWhenDone && defaults.bool(forKey: Setting.reveal) { reveal(url) }
    }

    func clearHistory() {
        history = []
        defaults.removeObject(forKey: Setting.records)
    }

    func reveal(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = "找不到「\(url.lastPathComponent)」，它可能已移动或删除。"
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
