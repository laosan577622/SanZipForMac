import AppKit
import FinderSync
import OSLog

@objc(SanZipFinderSync)
final class SanZipFinderSync: FIFinderSync {
    private static let log = Logger(subsystem: "xyz.577622.SanZip.FinderSync", category: "Menu")

    override init() {
        super.init()
        let workspace = NSWorkspace.shared
        for event in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                      NSWorkspace.didRenameVolumeNotification] {
            workspace.notificationCenter.addObserver(self, selector: #selector(updateVolumes),
                                                     name: event, object: nil)
        }
        updateVolumes()
    }

    @objc private func updateVolumes() {
        // Supply contextual menus on the startup disk and mounted volumes.
        // No directory enumeration, badge requests or filesystem observers.
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil,
                                                            options: [.skipHiddenVolumes]) ?? []
        FIFinderSyncController.default().directoryURLs = Set(volumes + [URL(fileURLWithPath: "/", isDirectory: true)])
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForItems,
              let urls = FIFinderSyncController.default().selectedItemURLs() else { return nil }
        if Thread.isMainThread {
            // Finder's SDK callback is nonisolated. NSMenu stays on the main
            // thread throughout this synchronous call and is not Sendable.
            nonisolated(unsafe) var menu: NSMenu?
            MainActor.assumeIsolated { menu = Self.makeMenu(for: urls) }
            return menu
        }
        return DispatchQueue.main.sync { Self.makeMenu(for: urls) }
    }

    @MainActor static func makeMenu(for urls: [URL]) -> NSMenu? {
        guard let first = urls.first, urls.allSatisfy(\.isFileURL) else { return nil }
        let root = NSMenu()
        let item = root.addItem(withTitle: "SanZip", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "SanZip")
        item.submenu = menu

        func add(_ title: String, _ selector: Selector) {
            menu.addItem(withTitle: title, action: selector, keyEquivalent: "")
        }

        let singleFile = urls.count == 1 && !first.hasDirectoryPath
        let archives = urls.allSatisfy {
            !$0.hasDirectoryPath && (ArchiveType.openExtensions.contains($0.pathExtension.lowercased()) ||
                                     ArchiveNames.isVolume($0))
        }
        if archives {
            let singleArchive = ArchiveNames.grouped(urls).count == 1
            if singleArchive { add("查看压缩包", #selector(preview(_:))) }
            add("解压到当前文件夹", #selector(extractCurrent(_:)))
            let title = singleArchive ? "解压到「\(ArchiveNames.extractionFolder(for: first))」文件夹" : "分别解压到同名文件夹"
            add(title, #selector(extract(_:)))
            add("解压到…", #selector(extractTo(_:)))
            if singleArchive { add("校验压缩包", #selector(verify(_:))) }
            menu.addItem(.separator())
        }
        add("添加到压缩包…", #selector(compose(_:)))
        add("添加到已有压缩包…", #selector(append(_:)))
        add("快速压缩为 ZIP", #selector(zip(_:)))
        add("快速压缩为 7z", #selector(sevenZip(_:)))
        if singleFile {
            menu.addItem(.separator())
            add("校验文件哈希", #selector(hashFile(_:)))
        }
        return root
    }

    // Finder invokes these Objective-C selectors on its XPC queue. An actor
    // check at the selector boundary would trap before we can switch queues.
    @objc nonisolated func compose(_ sender: Any?) { send(.compose) }
    @objc nonisolated func append(_ sender: Any?) { send(.append) }
    @objc nonisolated func zip(_ sender: Any?) { send(.zip) }
    @objc nonisolated func sevenZip(_ sender: Any?) { send(.sevenZip) }
    @objc nonisolated func extractCurrent(_ sender: Any?) { send(.extractCurrent) }
    @objc nonisolated func extract(_ sender: Any?) { send(.extract) }
    @objc nonisolated func extractTo(_ sender: Any?) { send(.extractTo) }
    @objc nonisolated func preview(_ sender: Any?) { send(.preview) }
    @objc nonisolated func verify(_ sender: Any?) { send(.verify) }
    @objc nonisolated func hashFile(_ sender: Any?) { send(.hash) }

    private nonisolated func send(_ command: FinderCommand) {
        // The selection is valid only during this action. Snapshot it before
        // returning to Finder and keep the sender and controller on this queue.
        guard let urls = FIFinderSyncController.default().selectedItemURLs(), !urls.isEmpty else {
            Self.log.error("访达未提供选中的项目。")
            return
        }
        let request = FinderRequest(command, urls: urls)
        DispatchQueue.main.async { Self.open(request) }
    }

    @MainActor private static func open(_ request: FinderRequest) {
        guard let requestURL = request.prepare() else {
            log.error("无法准备访达菜单请求。")
            return
        }
        // Select the containing app explicitly, even if multiple copies exist.
        let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let options = NSWorkspace.OpenConfiguration()
        options.addsToRecentItems = false
        options.allowsRunningApplicationSubstitution = false
        NSWorkspace.shared.open([requestURL], withApplicationAt: app, configuration: options) { @Sendable _, error in
            if let error {
                Self.log.error("无法打开 SanZip，错误代码 \((error as NSError).code)。")
                Task { @MainActor in _ = FinderRequest.consume(requestURL) }
            }
        }
    }
}
