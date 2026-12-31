import SwiftUI
import AppKit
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
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Workspace.shared.accept(urls)
        application.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
        application.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Workspace.shared.shouldQuit()
    }
}

struct MainWindow: View {
    @Bindable var model: Workspace
    @ViewState private var targeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                ToolbarItemGroup(placement: .primaryAction) {
                    if model.screen == .home {
                        Button("最近任务", systemImage: "clock.arrow.circlepath") { model.screen = .history }
                            .keyboardShortcut("h", modifiers: [.shift, .command])
                            .help("最近任务")
                        Button("设置", systemImage: "gearshape") { openSettings() }.help("设置")
                    } else if model.screen == .compose {
                        Button("添加文件", systemImage: "plus") { model.chooseSources(appending: true) }
                            .labelStyle(.titleAndIcon).help("添加文件或文件夹")
                    } else if model.screen == .preview {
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
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(.tint, style: StrokeStyle(lineWidth: 2.5, dash: [8, 5]))
                    .background(.tint.opacity(0.06), in: .rect(cornerRadius: 22))
                    .padding(12).allowsHitTesting(false)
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
                FolderArtwork()
                    .frame(height: min(188, max(140, proxy.size.height * 0.34)))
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
    }
}
