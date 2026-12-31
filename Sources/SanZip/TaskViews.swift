import SwiftUI
import SanZipCore

struct PasswordSheet: View {
    @Bindable var model: Workspace
    let request: PasswordRequest
    @ViewState private var password = ""
    @ViewState private var repeated = ""
    @ViewState private var validation: String?
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.playful) private var playful
    @ViewState private var attempts = 0.0

    private var creating: Bool {
        if case .set = request { return true }
        return false
    }
    private var hint: String {
        if creating {
            return model.format == .sevenZip ? "使用 AES-256 同时加密文件内容和文件名。" :
                "ZIP 使用 AES-256 加密内容，文件名仍可见。密码仅支持英文、数字与半角符号。"
        }
        if case .unlock(let operation, _) = request, case .inspect(let file, _) = operation {
            return file.lastPathComponent
        }
        if case .unlock(.extractHere(let files, _, _), _) = request { return files.first?.lastPathComponent ?? "" }
        if case .unlock(.unlockDrag, _) = request { return "解锁后，请重新拖出需要的项目。" }
        return model.archive?.url.lastPathComponent ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(creating ? "设置密码" : "输入压缩包密码", systemImage: "lock.fill")
                .font(.title3.weight(.semibold))
            Text(hint).foregroundStyle(.secondary).lineLimit(3).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 9) {
                SecureField("密码", text: $password).focused($focused)
                if creating { SecureField("再次输入密码", text: $repeated) }
            }
            .textFieldStyle(.roundedBorder).controlSize(.large)
            .modifier(PasswordNudge(attempt: attempts))
            if let validation {
                Text(validation).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            } else if case .unlock(_, failed: true) = request {
                Text("密码不正确，请重试。").foregroundStyle(.red)
            }
            HStack {
                if creating && !model.creationPassword.isEmpty {
                    Button("移除密码", role: .destructive) {
                        model.creationPassword = ""
                        dismiss()
                    }
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(creating ? "确定" : "解锁") { submit() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.glassProminent).disabled(password.isEmpty)
            }
        }
        .padding(24).frame(width: 380)
        .onAppear {
            focused = true
            if case .unlock(_, failed: true) = request { nudge() }
        }
    }

    private func nudge() {
        if playful { withAnimation(.linear(duration: 0.34)) { attempts += 1 } }
    }

    private func submit() {
        switch request {
        case .set:
            guard repeated == password else { validation = "两次输入的密码不同。"; nudge(); return }
            do { try model.format.validate(password: password) }
            catch { validation = error.localizedDescription; nudge(); return }
            model.creationPassword = password
            dismiss()
        case .unlock(let operation, _):
            model.passwordRequest = nil
            model.run(operation, password: password)
        }
    }
}

struct TaskView: View {
    let model: Workspace
    let operation: Operation
    @Environment(\.playful) private var playful

    private var name: String {
        switch operation {
        case .inspect(let url, _), .compress(let url), .hash(let url): return url.lastPathComponent
        case .quickLook(let item), .hashMember(let item): return item.name
        case .extractHere(let urls, _, _): return urls.first?.lastPathComponent ?? ""
        default: return model.archive?.url.lastPathComponent ?? ""
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            WorkingFolder(operation: operation).frame(height: 112)
            Text(model.cancelling ? "正在取消" : operation.title).font(.title2.bold())
            Text(name).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            HStack {
                if let fraction = model.progress {
                    ProgressView(value: fraction)
                    Text(fraction, format: .percent.precision(.fractionLength(0)))
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        .contentTransition(.numericText(value: fraction))
                        .animation(playful ? .easeOut(duration: 0.15) : nil, value: fraction)
                } else {
                    ProgressView().progressViewStyle(.linear)
                }
            }
            .frame(height: 20)
            Button("取消") { model.cancel() }
                .keyboardShortcut(.cancelAction).buttonStyle(.glass).controlSize(.large).disabled(model.cancelling)
        }
        .frame(width: 350).padding(.bottom, 42)
    }
}

struct Completion: View {
    let model: Workspace
    let record: Record

    var body: some View {
        VStack(spacing: 0) {
            SuccessBadge()
            Text(record.kind.rawValue).font(.system(size: 25, weight: .bold)).padding(.top, 22)
            Text(record.url.lastPathComponent).font(.headline)
                .lineLimit(1).truncationMode(.middle).padding(.top, 10)
            Text((record.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                .foregroundStyle(.secondary).lineLimit(1).truncationMode(.head).padding(.top, 5)
            HStack(spacing: 12) {
                Button("返回首页") { model.home() }.buttonStyle(.glass)
                if record.kind == .create {
                    Button("打开压缩包") { model.run(.inspect(record.url)) }.buttonStyle(.glass)
                } else {
                    Button("查看目录") { model.back() }.buttonStyle(.glass)
                }
                Button("在访达中显示", systemImage: "folder") { model.reveal(record.url) }
                    .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
            }.controlSize(.large).padding(.top, 26)
        }.frame(maxWidth: 520).padding(.bottom, 42)
    }
}

struct RecentTasks: View {
    let model: Workspace

    var body: some View {
        Group {
            if model.history.isEmpty {
                ContentUnavailableView("暂无最近任务", systemImage: "clock.arrow.circlepath")
            } else {
                List(model.history) { record in
                    HStack(spacing: 12) {
                        Image(systemName: record.kind.symbol)
                            .font(.title3).foregroundStyle(.tint).frame(width: 30)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(record.url.lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                            Text(record.url.deletingLastPathComponent().path)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                        }.help(record.url.path)
                        Spacer()
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(record.kind.rawValue)
                            Text(record.date, style: .relative).font(.caption).foregroundStyle(.secondary)
                        }
                        Button("在访达中显示", systemImage: "magnifyingglass") { model.reveal(record.url) }
                            .labelStyle(.iconOnly).buttonStyle(.glass).help("在访达中显示")
                    }
                    .padding(.vertical, 5)
                    .contextMenu {
                        if record.kind != .extract {
                            Button("打开压缩包") { model.run(.inspect(record.url)) }
                            Divider()
                            Button("解压到当前文件夹") {
                                model.run(.extractHere([record.url][...], layout: .currentFolder))
                            }
                            Button("解压到「\(ArchiveIndex.extractionFolderName(for: record.url))」文件夹") {
                                model.run(.extractHere([record.url][...], layout: .namedFolder))
                            }
                            Button("解压到…") { model.chooseExtractionFolder(for: [record.url]) }
                            Divider()
                            Button("校验压缩包") { model.run(.inspect(record.url, then: .verify)) }
                            Button("校验文件哈希") { model.run(.hash(record.url)) }
                            Divider()
                        }
                        Button("在访达中显示") { model.reveal(record.url) }
                    }
                }.listStyle(.inset).fileSurface()
            }
        }.padding(.horizontal, 22).padding(.top, 8).padding(.bottom, 22)
    }
}

struct Preferences: View {
    let model: Workspace
    @AppStorage(Setting.animations) private var animations = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(Setting.format) private var format: ArchiveFormat = .sevenZip
    @AppStorage(Setting.level) private var level: CompressionLevel = .balanced
    @AppStorage(Setting.history) private var history = true
    @AppStorage(Setting.reveal) private var reveal = false
    @AppStorage(Setting.windows) private var windows = true
    @AppStorage(Setting.smart) private var smart = true

    var body: some View {
        TabView {
            Tab("通用", systemImage: "gearshape") { general }
            Tab("右键菜单", systemImage: "menubar.rectangle") { FinderServicesView() }
            Tab("默认打开方式", systemImage: "doc.badge.gearshape.fill") { AssociationView() }
        }
        .frame(width: 500, height: 520)
    }

    private var general: some View {
        Form {
            Section("压缩") {
                Picker("默认格式", selection: $format) {
                    ForEach(ArchiveFormat.allCases) { Text($0.title).tag($0) }
                }
                Picker("默认压缩级别", selection: $level) {
                    ForEach(format.levels) { Text($0.title).tag($0) }
                }.disabled(format == .tar)
                .onChange(of: format) { _, new in if !new.levels.contains(level) { level = .balanced } }
                Toggle(isOn: $windows) {
                    Text("Windows 兼容")
                    Text("压缩时过滤 Mac 元数据，创建 UTF-8 ZIP，识别旧 ZIP 的中文文件名。")
                }
                Toggle(isOn: $smart) {
                    Text("智能解压")
                    Text("全部解压时，保留唯一的顶层文件夹，避免重复嵌套。")
                }
                Toggle("完成压缩或解压后在访达中显示", isOn: $reveal)
                Toggle("趣味动画", isOn: $animations)
                    .help(reduceMotion ? "系统已开启减少动态效果" : "点按首页的拉链文件夹可以切换彩蛋")
            }
            Section("最近任务") {
                Toggle("在本机保留最近 30 条记录", isOn: $history)
                    .onChange(of: history) { _, enabled in if !enabled { model.clearHistory() } }
                Button("清空记录") { model.clearHistory() }.disabled(model.history.isEmpty)
            }
            Section("关于") {
                LabeledContent(appTitle, value: "老三 · www.577622.xyz")
                LabeledContent("GPL-3.0 许可，不提供任何担保") {
                    Button("查看许可") { openLicense("SanZip-License") }
                        .accessibilityLabel("查看 SanZip 许可")
                }
                LabeledContent("7-Zip 26.07") {
                    Button("查看许可") { openLicense("License") }
                        .accessibilityLabel("查看 7-Zip 许可")
                }
            }
        }.formStyle(.grouped)
    }

    private var appTitle: String {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return "SanZip" }
        return "SanZip \(version)"
    }

    private func openLicense(_ name: String) {
        if let license = Bundle.main.url(forResource: name, withExtension: "txt") {
            NSWorkspace.shared.open(license)
        }
    }
}
