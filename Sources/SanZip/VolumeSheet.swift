import SwiftUI

struct VolumeSheet: View {
    let model: Workspace
    @Environment(\.dismiss) private var dismiss
    @ViewState private var size = "100"
    @ViewState private var unit = 1
    @ViewState private var preset: Int64 = 0
    private static let units = ["KiB", "MiB", "GiB"]
    private static let sizes: [Int64] = [10 << 20, 100 << 20, 500 << 20, 1 << 30, 2 << 30, 4 << 30]

    static func label(_ bytes: Int64) -> String {
        let (amount, unit) = components(bytes)
        return "\(amount) \(units[unit])"
    }

    private static func components(_ bytes: Int64) -> (Int64, Int) {
        for i in units.indices.reversed() {
            let multiplier: Int64 = 1024 << (i * 10)
            if bytes.isMultiple(of: multiplier) { return (bytes / multiplier, i) }
        }
        return (max(1, bytes / 1024), 0)
    }

    private var value: Int64? {
        if preset >= 0 { return preset }
        let multiplier: Int64 = 1024 << (unit * 10)
        guard let number = Int64(size), number > 0, number <= (1 << 50) / multiplier else { return nil }
        return number * multiplier
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("分卷压缩", systemImage: "square.split.2x1").font(.title3.bold())
            Picker("每卷大小", selection: $preset) {
                Text("不分卷").tag(Int64(0))
                ForEach(Self.sizes, id: \.self) { Text(Self.label($0)).tag($0) }
                Text("自定义").tag(Int64(-1))
            }
            if preset < 0 {
                HStack {
                    TextField("正整数", text: $size).textFieldStyle(.roundedBorder)
                    Picker("单位", selection: $unit) {
                        ForEach(Self.units.indices, id: \.self) { Text(Self.units[$0]).tag($0) }
                    }.labelsHidden().frame(width: 86)
                }
            }
            if value == nil {
                Text("请输入有效的每卷大小，最小为 1 KiB。").foregroundStyle(.red)
            } else if preset != 0 {
                Text("解压时请将所有分卷放在一起，打开 .001 文件。").foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("完成") {
                    model.volumeBytes = value == 0 ? nil : value
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(value == nil)
            }
        }
        .padding(24).frame(width: 380)
        .onAppear {
            guard let bytes = model.volumeBytes else { return }
            preset = Self.sizes.contains(bytes) ? bytes : -1
            let parts = Self.components(bytes)
            size = String(parts.0)
            unit = parts.1
        }
    }
}
