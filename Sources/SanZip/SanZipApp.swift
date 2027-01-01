import SwiftUI
import AppKit
import QuickLook
import SanZipCore

// Prefer the property wrapper, available even in Command Line Tools without
// the separate SwiftUIMacros plug-in included with the full IDE.
typealias ViewState<Value> = SwiftUI.State<Value>

@main
struct SanZipApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let model = Workspace.shared

    var body: some Scene {
        Window("SanZip", id: "main") {
            MainWindow(model: model)
                .windowDismissBehavior(model.busy ? .disabled : .automatic)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 780, height: 540)
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("新建压缩包…") { model.chooseSources() }
                    .keyboardShortcut("n").disabled(model.busy)
                Button("打开压缩包…") { model.chooseArchive() }
                    .keyboardShortcut("o").disabled(model.busy)
                Button("校验文件哈希…") { model.chooseHashFile() }
                    .keyboardShortcut("k", modifiers: [.shift, .command]).disabled(model.busy)
                if model.screen == .compose {
                    Button("添加文件…") { model.chooseSources(appending: true) }
                        .keyboardShortcut("o", modifiers: [.shift, .command]).disabled(model.busy)
                }
                if model.screen == .preview {
                    Button("校验压缩包") { model.run(.verify) }
                        .keyboardShortcut("t").disabled(model.busy)
                    Button("全部解压…") { model.chooseDestination(for: []) }
                        .keyboardShortcut("e").disabled(model.busy)
                }
            }
        }

        Settings {
            Preferences(model: model)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc(handleFiles:userData:error:)
    func handleFiles(_ board: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let legacy = board.propertyList(forType: .init("NSFilenamesPboardType")) as? [String] ?? []
        let urls = legacy.count > files.count ? legacy.map { URL(fileURLWithPath: $0) } : files
        guard let action = userData.flatMap(FinderCommand.init(rawValue:)) else {
            error.pointee = "无法识别所选服务。"
            return
        }
        if let problem = performFinderCommand(action, urls: urls) { error.pointee = problem as NSString }
    }

    private func performFinderCommand(_ action: FinderCommand, urls: [URL]) -> String? {
        guard !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return "请在访达中选择文件或文件夹。" }
        let model = Workspace.shared
        let window = NSApp.windows.first { $0.identifier?.rawValue == "main" } ?? NSApp.mainWindow
        window?.deminiaturize(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        guard !model.busy, model.passwordRequest == nil, model.hashes == nil, model.editRequest == nil,
              window?.attachedSheet == nil else {
            return "请先完成或取消 SanZip 中的当前操作。"
        }
        switch action {
        case .compose:
            model.add(urls, appending: model.screen == .compose)
        case .append:
            model.chooseExistingArchive(for: urls)
        case .zip:
            model.quickCompress(urls, as: .zip)
        case .sevenZip:
            model.quickCompress(urls, as: .sevenZip)
        case .extract, .extractCurrent:
            model.home()
            model.run(.extractHere(urls[...], layout: action == .extractCurrent ? .currentFolder : .namedFolder))
        case .extractTo:
            model.chooseExtractionFolder(for: urls)
        case .hash:
            guard urls.count == 1, !InputFile(urls[0]).isFolder else {
                return "请一次选择一个文件进行校验。"
            }
            model.run(.hash(urls[0]))
        case .preview, .verify:
            guard ArchiveNames.grouped(urls).count == 1, !InputFile(urls[0]).isFolder else {
                return "请一次选择一个压缩包。"
            }
            model.run(.inspect(urls[0], then: action == .verify ? .verify : .browse))
        }
        return nil
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if urls.contains(where: { $0.scheme == FinderRequest.scheme }) {
            guard urls.count == 1, let request = FinderRequest.consume(urls[0]) else { return }
            // Allow SwiftUI to finish creating the main window on a cold launch.
            DispatchQueue.main.async { [self] in
                if let problem = performFinderCommand(request.command, urls: request.urls) {
                    Workspace.shared.errorMessage = problem
                }
            }
            return
        }
        Workspace.shared.accept(urls, fromFinder: true)
        application.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
        application.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) {
        Workspace.shared.previewFile = nil
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Workspace.shared.shouldQuit()
    }
}

struct MainWindow: View {
    @Bindable var model: Workspace
    @ViewState private var targeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(Setting.animations) private var animations = true
    @Environment(\.openSettings) private var openSettings
    private var muted: Bool {
        if model.busy { return false }
        switch model.screen {
        case .home, .result: return false
        default: return true
        }
    }

    var body: some View {
        ZStack {
            TideBackground(muted: muted)
            Group {
                if let job = model.job {
                    TaskView(model: model, operation: job)
                } else {
                    switch model.screen {
                    case .home: Welcome(model: model, targeted: targeted)
                    case .compose: Composer(model: model)
                    case .preview:
                        if let archive = model.archive { ArchiveBrowser(model: model, index: archive) }
                    case .history: RecentTasks(model: model)
                    case .result(let record): Completion(model: model, record: record)
                    }
                }
            }
            .transition(.opacity)
        }
        .frame(minWidth: 664, maxWidth: .infinity, minHeight: 442, maxHeight: .infinity)
        .contentShape(.rect)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.screen)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .toolbar {
            if !model.busy && model.screen != .home {
                ToolbarItem(placement: .navigation) {
                    Button("返回", systemImage: "chevron.left") { model.back() }
                        .keyboardShortcut("[", modifiers: .command)
                        .help("返回")
                }
            }
            ToolbarItem(placement: .navigation) {
                Text(model.title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle)
                    .help(model.title)
            }.sharedBackgroundVisibility(.hidden)
            if !model.busy {
                ToolbarSpacer(.flexible, placement: .primaryAction)
                ToolbarItemGroup(placement: .primaryAction) {
                    if model.screen == .home {
                        Button("校验文件哈希", systemImage: "number") { model.chooseHashFile() }
                            .labelStyle(.iconOnly).help("校验文件哈希")
                        Button("最近任务", systemImage: "clock.arrow.circlepath") { model.screen = .history }
                            .keyboardShortcut("h", modifiers: [.shift, .command])
                            .help("最近任务")
                        Button("设置", systemImage: "gearshape") { openSettings() }.help("设置")
                    } else if model.screen == .compose {
                        Button("添加文件", systemImage: "plus") { model.chooseSources(appending: true) }
                            .labelStyle(.titleAndIcon).help("添加文件或文件夹")
                    } else if model.screen == .preview {
                        if let archive = model.archive {
                            Menu {
                                Button("添加文件或文件夹…", systemImage: "plus") { model.chooseAddition() }
                                Button("重命名…", systemImage: "pencil") { model.requestRename() }
                                    .disabled(model.selectedItem == nil)
                                Divider()
                                Button("删除所选…", systemImage: "trash", role: .destructive) { model.requestRemoval() }
                                    .disabled(model.selection.isEmpty)
                            } label: {
                                Label("编辑", systemImage: "square.and.pencil")
                            }.disabled(archive.editRestriction != nil)
                                .help(archive.editRestriction ?? "编辑压缩包")
                        }
                        Button("文件哈希", systemImage: "number") {
                            if let archive = model.archive { model.run(.hash(archive.url)) }
                        }.labelStyle(.iconOnly).help("计算压缩包文件的哈希")
                        Button("校验", systemImage: "checkmark.shield") { model.run(.verify) }
                            .labelStyle(.titleAndIcon).help("校验完整性")
                        Button("打开其他压缩包", systemImage: "folder") { model.chooseArchive() }
                            .help("打开其他压缩包")
                    } else if model.screen == .history, !model.history.isEmpty {
                        Button("清空记录", systemImage: "trash") { model.clearHistory() }
                            .help("清空记录，保留磁盘上的文件")
                    }
                }
            }
        }
        .overlay {
            if targeted {
                DropHighlight().padding(12).allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self, isEnabled: !model.busy) { urls, _ in
            targeted = false
            model.accept(urls)
        }
        .onDropSessionUpdated { session in
            targeted = !model.busy && (session.phase == .entering || session.phase == .active)
        }
        .sheet(item: $model.passwordRequest) { request in
            PasswordSheet(model: model, request: request)
        }
        .sheet(item: $model.hashes) { HashSheet(hashes: $0) }
        .sheet(item: $model.editRequest) { ArchiveEditSheet(model: model, request: $0) }
        .quickLookPreview(Binding(get: { model.previewFile?.url }, set: { if $0 == nil { model.previewFile = nil } }))
        .environment(\.playful, animations && !reduceMotion)
        .alert("无法完成操作", isPresented: Binding(get: { model.errorMessage != nil },
                                                   set: { if !$0 { model.errorMessage = nil } })) {
            Button("好", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

struct Welcome: View {
    let model: Workspace
    let targeted: Bool

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                Spacer()
                PlayfulFolder(height: min(188, max(140, proxy.size.height * 0.34)), targeted: targeted)
                Text(targeted ? "松开以添加" : "拖放到这里")
                    .font(.system(size: 27, weight: .bold, design: .rounded))
                    .padding(.top, 16)
                Text("压缩文件和文件夹，或打开压缩包查看内容")
                    .font(.system(size: 14)).foregroundStyle(.secondary)
                    .padding(.top, 8)
                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 14) {
                        Button { model.chooseSources() } label: {
                            Label("新建压缩包", systemImage: "plus")
                                .frame(minWidth: 115, minHeight: 25)
                        }.buttonStyle(.glassProminent)
                        Button { model.chooseArchive() } label: {
                            Label("打开压缩包", systemImage: "folder")
                                .frame(minWidth: 115, minHeight: 25)
                        }.buttonStyle(.glass)
                    }
                    .font(.system(size: 14, weight: .medium))
                    .controlSize(.large)
                }.padding(.top, 27)
                Spacer()
            }
            .padding(.bottom, 50)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .contentShape(.rect)
        .contextMenu {
            Button("新建压缩包…", systemImage: "plus") { model.chooseSources() }
            Button("打开压缩包…", systemImage: "folder") { model.chooseArchive() }
            Divider()
            Button("最近任务", systemImage: "clock.arrow.circlepath") { model.screen = .history }
        }
    }
}
