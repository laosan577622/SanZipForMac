import SwiftUI

struct AssociationView: View {
    @ViewState private var state = FileAssociations()
    @AppStorage(Setting.extractOnOpen) private var extractOnOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("从访达打开后", selection: $extractOnOpen) {
                Text("预览内容").tag(false)
                Text("解压到同名文件夹").tag(true)
            }.pickerStyle(.segmented)
            Divider()
            HStack {
                Text("默认打开方式").font(.headline)
                Spacer()
                Button(state.allSelected ? "取消全选" : "全选") {
                    state.selection = state.allSelected ? [] : state.available
                }.disabled(state.available.isEmpty || state.processing != nil)
                Button("刷新", systemImage: "arrow.clockwise") { state.refresh() }
                    .labelStyle(.iconOnly).help("重新读取系统关联").disabled(state.processing != nil)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(state.rows) { row in
                        if row.id != state.rows.first?.id { Divider() }
                        association(row)
                    }
                }.padding(.horizontal, 12)
            }
            .fileSurface()
            HStack {
                if let processing = state.processing {
                    ProgressView().controlSize(.small)
                    Text("正在设置 \(processing)…")
                } else if let status = state.status, state.selection.isEmpty {
                    Text(status).foregroundStyle(.secondary)
                } else {
                    Text("macOS 可能会逐项请求确认。").foregroundStyle(.secondary)
                }
                Spacer()
                Button(state.selection.isEmpty ? "将 SanZip 设为默认" : "关联所选 \(state.selection.count) 项") {
                    Task { await state.apply() }
                }
                .buttonStyle(.glassProminent)
                .disabled(state.selection.isEmpty || state.processing != nil)
            }
        }
        .padding(20)
        .onAppear { state.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            state.refresh()
        }
        .alert("默认打开方式", isPresented: Binding(get: { state.problem != nil },
                                                set: { if !$0 { state.problem = nil } })) {
            Button("好", role: .cancel) { state.problem = nil }
        } message: { Text(state.problem ?? "") }
    }

    private func association(_ row: FileAssociations.Row) -> some View {
        HStack(spacing: 9) {
            if row.isSanZip {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).frame(width: 16)
                Text(row.format.title).fontWeight(.medium)
            } else {
                Toggle(row.format.title, isOn: Binding(get: { state.selection.contains(row.id) }, set: { new in
                    if new { state.selection.insert(row.id) } else { state.selection.remove(row.id) }
                }))
                .toggleStyle(.checkbox).disabled(state.processing != nil)
            }
            Spacer()
            if let app = row.application {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                    .resizable().scaledToFit().frame(width: 21, height: 21)
            }
            Text(row.name).foregroundStyle(.secondary).lineLimit(1)
                .help(row.application?.path ?? "未指定")
            if row.isSanZip, let original = row.previous {
                Button("恢复") { Task { await state.apply(restoring: row) } }
                    .help("恢复为 \(original.deletingPathExtension().lastPathComponent)")
                    .disabled(state.processing != nil)
            }
        }
        .frame(height: 38)
    }
}
