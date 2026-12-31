import SwiftUI
import SanZipCore

struct HashSheet: View {
    let hashes: FileHashes
    @ViewState private var reference = ""
    @ViewState private var copied: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("文件哈希", systemImage: "number").font(.title3.bold())
                Spacer()
                Text(byteLabel(hashes.bytes)).foregroundStyle(.secondary)
            }
            Text(hashes.name).lineLimit(1).truncationMode(.middle).help(hashes.name)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(hashes.results.indices, id: \.self) { i in
                    let result = hashes.results[i]
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(result.algorithm).fontWeight(.medium).frame(width: 70, alignment: .leading)
                        Text(result.digest).font(.system(.body, design: .monospaced))
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(result.digest, forType: .string)
                            copied = result.algorithm
                        } label: {
                            Image(systemName: copied == result.algorithm ? "checkmark" : "doc.on.doc")
                                .frame(width: 16)
                        }.buttonStyle(.borderless).help("复制 \(result.algorithm)")
                    }
                    if i != hashes.results.count - 1 { Divider() }
                }
            }.padding(16).fileSurface()
            TextField("粘贴预期的哈希值进行比对", text: $reference)
                .textFieldStyle(.roundedBorder).controlSize(.large)
            HStack {
                if !reference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if let algorithm = hashes.matchingAlgorithm(reference) {
                        Label("\(algorithm) 一致", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Label("哈希值不一致", systemImage: "xmark.circle.fill").foregroundStyle(.red)
                    }
                } else if let copied {
                    Text("已复制 \(copied)").foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 570)
    }
}
