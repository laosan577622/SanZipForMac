import SwiftUI
import UniformTypeIdentifiers
import SanZipCore

func byteLabel(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

private struct FileGlyph: View {
    let name: String
    let folder: Bool
    var body: some View {
        let ext = (name as NSString).pathExtension
        let type: UTType = folder ? .folder : (UTType(filenameExtension: ext) ?? .data)
        Image(nsImage: NSWorkspace.shared.icon(for: type))
            .resizable().scaledToFit().frame(width: 23, height: 23)
            .accessibilityHidden(true)
    }
}

extension View {
    func fileSurface() -> some View {
        self.scrollContentBackground(.hidden)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.71))
            .clipShape(.rect(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.07)))
    }
}

struct Composer: View {
    @Bindable var model: Workspace
    @Environment(\.playful) private var playful
    @ViewState private var showingVolumes = false

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                Picker("格式", selection: $model.format) {
                    ForEach(ArchiveFormat.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu).frame(width: 215)
                .onChange(of: model.format) { _, new in
                    if !new.supportsPassword { model.creationPassword = "" }
                    if !new.supportsVolumes { model.volumeBytes = nil }
                    if !new.levels.contains(model.level) { model.level = .balanced }
                }
                Spacer()
                if model.format != .tar {
                    Picker("压缩级别", selection: $model.level) {
                        ForEach(model.format.levels) { Text($0.title).tag($0) }
                    }.frame(width: 172)
                } else {
                    Text("TAR 仅打包，不压缩").foregroundStyle(.secondary)
                }
                if model.format.supportsPassword {
                    Button {
                        model.passwordRequest = .set
                    } label: {
                        Label(model.creationPassword.isEmpty ? "设置密码" : "已加密",
                              systemImage: model.creationPassword.isEmpty ? "lock.open" : "lock.fill")
                    }
                    .buttonStyle(.glass)
                }
            }
            if model.sources.isEmpty {
                ContentUnavailableView {
                    Label("没有文件", systemImage: "tray")
                } actions: {
                    Button("添加文件或文件夹…") { model.chooseSources(appending: true) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).fileSurface()
            } else {
                Table(model.sources, selection: $model.inputSelection) {
                    TableColumn("名称") { source in
                        HStack(spacing: 9) {
                            FileGlyph(name: source.name, folder: source.isFolder)
                            Text(source.name).lineLimit(1).truncationMode(.middle)
                        }.padding(.vertical, 4).help(source.url.path)
                    }.width(min: 170, ideal: 295)
                    TableColumn("所在位置") { source in
                        let directory = source.url.deletingLastPathComponent().path
                        Text((directory as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1).truncationMode(.head).foregroundStyle(.secondary).help(directory)
                    }.width(min: 100, ideal: 195)
                    TableColumn("大小") { source in
                        Text(source.bytes.map(byteLabel) ?? "文件夹")
                            .monospacedDigit().foregroundStyle(.secondary)
                    }.width(92)
                    TableColumn("") { source in
                        Button { model.remove([source.id]) } label: {
                            Image(systemName: "xmark.circle.fill").symbolRenderingMode(.hierarchical)
                        }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                        .accessibilityLabel("移除 \(source.name)").help("从列表移除")
                    }.width(27)
                }
                .contextMenu(forSelectionType: URL.self) { ids in
                    if !ids.isEmpty {
                        Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting(Array(ids)) }
                        Button("从列表移除") { model.remove(ids) }
                    }
                }
                .onDeleteCommand { model.remove(model.inputSelection) }
                .animation(playful ? .snappy(duration: 0.24) : nil, value: model.sources.count)
                .fileSurface()
            }
            HStack(spacing: 10) {
                Text("共 \(model.sources.count) 项").foregroundStyle(.secondary)
                    .contentTransition(.numericText(value: Double(model.sources.count)))
                    .animation(playful ? .snappy : nil, value: model.sources.count)
                if !model.inputSelection.isEmpty {
                    Button("移除所选") { model.remove(model.inputSelection) }.buttonStyle(.glass)
                }
                Spacer()
                if model.format.supportsVolumes {
                    Button {
                        showingVolumes = true
                    } label: {
                        Label(model.volumeBytes.map(VolumeSheet.label) ?? "分卷…", systemImage: "square.split.2x1")
                    }
                    .buttonStyle(.glass).help("设置分卷大小")
                    .sheet(isPresented: $showingVolumes) { VolumeSheet(model: model) }
                }
                Button { model.saveArchive() } label: {
                    Label("压缩…", systemImage: "archivebox").frame(minWidth: 90)
                }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large).buttonStyle(.glassProminent).disabled(model.sources.isEmpty)
            }
        }.padding(.horizontal, 22).padding(.top, 8).padding(.bottom, 20)
    }
}

struct ArchiveBrowser: View {
    @Bindable var model: Workspace
    let index: ArchiveIndex
    @FocusState private var searching: Bool
    @Environment(\.playful) private var playful

    private var visible: [ArchiveItem] {
        if model.query.isEmpty { return index.contents(in: model.folder) }
        return index.items.filter { $0.name.localizedStandardContains(model.query) }
    }
    private var parent: String {
        model.folder.lastIndex(of: "/").map { String(model.folder[..<$0]) } ?? ""
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Button("上一级", systemImage: "arrow.up") { model.navigate(to: parent) }
                    .buttonStyle(.glass).labelStyle(.iconOnly).disabled(model.folder.isEmpty)
                    .keyboardShortcut(.upArrow, modifiers: .command).help("上一级")
                if index.encrypted { Image(systemName: "lock.fill").foregroundStyle(.secondary).help("加密压缩包") }
                if !model.query.isEmpty {
                    Text("搜索结果").fontWeight(.medium)
                } else if model.folder.isEmpty {
                    Text("根目录").fontWeight(.medium)
                } else {
                    Button("根目录") { model.navigate(to: "") }.buttonStyle(.link)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    Text(model.folder).lineLimit(1).truncationMode(.head).help(model.folder)
                }
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        .symbolEffect(.bounce, value: playful && searching)
                    TextField("搜索压缩包", text: $model.query)
                        .textFieldStyle(.plain).focused($searching)
                        .onChange(of: model.query) { model.selection = [] }
                    if !model.query.isEmpty {
                        Button("清除", systemImage: "xmark.circle.fill") { model.query = "" }
                            .labelStyle(.iconOnly).buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12).frame(width: 194, height: 32)
                .glassEffect(.regular, in: .capsule)
                .background {
                    Button("搜索") { searching = true }.keyboardShortcut("f").hidden()
                }
            }
            entries
            HStack(spacing: 12) {
                Text("\(index.fileCount) 个文件" + (index.totalBytes.map { " · " + byteLabel($0) } ?? ""))
                    .foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if !model.selection.isEmpty {
                    Button("全部解压…") { model.chooseDestination(for: []) }.buttonStyle(.glass)
                }
                Button {
                    model.chooseDestination(for: model.selection)
                } label: {
                    Label(model.selection.isEmpty ? "全部解压…" : "解压所选 \(model.selection.count) 项…",
                          systemImage: "arrow.down.to.line").frame(minWidth: 105)
                }
                .buttonStyle(.glassProminent).controlSize(.large).disabled(index.items.isEmpty)
            }
        }.padding(.horizontal, 22).padding(.top, 8).padding(.bottom, 20)
    }

    private var entries: some View {
        let items = visible
        return Table(items, selection: $model.selection) {
            TableColumn("名称") { item in
                HStack(spacing: 9) {
                    FileGlyph(name: item.name, folder: item.isFolder)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).lineLimit(1).truncationMode(.middle)
                        if !model.query.isEmpty && !item.parent.isEmpty {
                            Text(item.parent).lineLimit(1).truncationMode(.head).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if item.encrypted {
                        Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 4).help(item.path)
            }.width(min: 210, ideal: 360)
            TableColumn("大小") { item in
                Text(item.size.map(byteLabel) ?? "大小未知").foregroundStyle(.secondary).monospacedDigit()
            }.width(100)
            TableColumn("修改时间") { item in
                Text(item.modified).foregroundStyle(.secondary).monospacedDigit()
            }.width(150)
        }
        .contextMenu(forSelectionType: String.self) { paths in
            if let path = paths.first, paths.count == 1, items.first(where: { $0.path == path })?.isFolder == true {
                Button("打开文件夹") { model.navigate(to: path) }
            }
            if !paths.isEmpty { Button("解压所选…") { model.chooseDestination(for: paths) } }
        } primaryAction: { paths in
            if let path = paths.first, paths.count == 1, items.first(where: { $0.path == path })?.isFolder == true {
                model.navigate(to: path)
            } else if !paths.isEmpty { model.chooseDestination(for: paths) }
        }
        .overlay {
            if items.isEmpty {
                ContentUnavailableView(model.query.isEmpty ? "目录为空" : "没有匹配项",
                                       systemImage: model.query.isEmpty ? "tray" : "magnifyingglass")
            }
        }
        .fileSurface()
    }
}
