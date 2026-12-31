import AppKit
import CoreServices
import SwiftUI

struct FinderServicesView: View {
    @ViewState private var registered = false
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
            Section {
                ForEach(services) { service in
                    Label(service.title, systemImage: service.symbol)
                }
            } header: {
                Text("访达右键菜单 → 服务")
            } footer: {
                Text("若菜单项未显示，请在“系统设置 → 键盘 → 键盘快捷键 → 服务”中勾选。")
            }
            Section {
                HStack {
                    if registered {
                        Label("已刷新服务注册", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(registered ? "重新注册" : "添加到右键菜单") { register() }
                        .buttonStyle(.glassProminent)
                }
            }
        }
        .formStyle(.grouped)
        .alert("无法注册右键服务", isPresented: Binding(get: { problem != nil },
                                                    set: { if !$0 { problem = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(problem ?? "") }
    }

    private func register() {
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app", !services.isEmpty,
              !app.path.contains("/AppTranslocation/"),
              (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) != true else {
            problem = "请先把 SanZip 拖入“应用程序”文件夹，并从那里打开。"
            return
        }
        let status = LSRegisterURL(app as CFURL, true)
        guard status == noErr else {
            problem = "macOS 未能注册 SanZip（错误 \(status)）。"
            return
        }
        NSUpdateDynamicServices()
        registered = true
    }
}
