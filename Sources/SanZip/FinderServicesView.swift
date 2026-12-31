import AppKit
import CoreServices
import FinderSync
import SwiftUI

struct FinderServicesView: View {
    @ViewState private var registered = false
    @ViewState private var enabled = false
    @ViewState private var problem: String?

    private struct Service: Identifiable {
        let id: String
        let title: String
        let symbol: String
    }

    private let services: [Service] = {
        let icons = ["compose": "archivebox", "append": "plus.rectangle.on.folder",
                     "zip": "doc.zipper", "sevenZip": "doc.zipper",
                     "extractCurrent": "tray.and.arrow.down", "extract": "folder", "extractTo": "folder.badge.plus",
                     "preview": "eye", "verify": "checkmark.shield", "hash": "number"]
        let items = Bundle.main.object(forInfoDictionaryKey: "NSServices") as? [[String: Any]] ?? []
        return items.compactMap { item in
            guard let id = item["NSUserData"] as? String,
                  let titles = item["NSMenuItem"] as? [String: String], let title = titles["default"] else { return nil }
            return Service(id: id, title: title, symbol: icons[id] ?? "doc")
        }
    }()

    var body: some View {
        Form {
            Section("访达右键一级菜单") {
                HStack {
                    Label("SanZip", systemImage: "menubar.rectangle")
                    Spacer()
                    Text(enabled ? "已启用" : "未启用").foregroundStyle(.secondary)
                    Button(enabled ? "管理扩展…" : "前往启用…") {
                        guard register() else { return }
                        FIFinderSyncController.showExtensionManagementInterface()
                    }
                    .buttonStyle(.glassProminent)
                }
                if !enabled {
                    Text("在系统设置的“访达扩展”中打开 SanZip，然后右键单击文件或文件夹。")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                DisclosureGroup("查看服务菜单项") {
                    ForEach(services) { service in
                        Label(service.title, systemImage: service.symbol)
                    }
                }
                HStack {
                    if registered {
                        Label("已刷新服务注册", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("重新注册服务") { _ = register() }
                }
            } header: {
                Text("访达右键菜单 → 服务")
            } footer: {
                Text("服务菜单可独立使用。在“系统设置 → 键盘 → 键盘快捷键 → 服务”中选择要显示的命令。")
            }
        }
        .formStyle(.grouped)
        .onAppear { enabled = FIFinderSyncController.isExtensionEnabled }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            enabled = FIFinderSyncController.isExtensionEnabled
        }
        .alert("无法注册访达菜单", isPresented: Binding(get: { problem != nil },
                                                    set: { if !$0 { problem = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(problem ?? "") }
    }

    private func register() -> Bool {
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app", !services.isEmpty,
              !app.path.contains("/AppTranslocation/"),
              (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) != true else {
            problem = "请先把 SanZip 拖入“应用程序”文件夹，并从那里打开。"
            return false
        }
        let status = LSRegisterURL(app as CFURL, true)
        guard status == noErr else {
            problem = "macOS 未能注册 SanZip（错误 \(status)）。"
            return false
        }
        NSUpdateDynamicServices()
        registered = true
        return true
    }
}
