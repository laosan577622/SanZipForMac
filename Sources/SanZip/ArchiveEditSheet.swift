import SwiftUI
import SanZipCore

struct ArchiveEditSheet: View {
    let model: Workspace
    let request: EditRequest
    @ViewState private var name = ""
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    private var validName: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.utf8.count <= 255 &&
        ![".", ".."].contains(name) && !name.contains("/") && !name.contains("\\") && !name.contains(where: \.isNewline)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch request {
            case .rename(let item):
                Label("重命名", systemImage: "pencil").font(.title3.bold())
                Text(item.path).lineLimit(2).truncationMode(.middle).foregroundStyle(.secondary)
                TextField("新名称", text: $name).textFieldStyle(.roundedBorder).focused($focused)
                    .onAppear { name = item.name; focused = true }
                if !validName && !name.isEmpty {
                    Text("名称不能包含路径分隔符，长度最多为 255 字节。").foregroundStyle(.red)
                }
            case .remove(let paths):
                let target = paths.count == 1 ? "「\(model.selectedItem?.name ?? "")」" : "所选 \(paths.count) 项"
                Label("从压缩包删除\(target)？", systemImage: "trash")
                    .font(.title3.bold()).lineLimit(3).truncationMode(.middle)
                Text("将更新原压缩包，所选文件夹中的内容也会一并删除。此操作无法撤销。")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                switch request {
                case .rename(let item):
                    Button("保存") { apply(.rename(item.path, to: name)) }
                        .keyboardShortcut(.defaultAction).disabled(!validName || name == item.name)
                case .remove(let paths):
                    Button("删除", role: .destructive) { apply(.remove(paths)) }
                }
            }
        }
        .padding(24).frame(width: 380)
    }

    private func apply(_ change: ArchiveEdit) {
        model.editRequest = nil
        model.run(.edit(change))
    }
}
