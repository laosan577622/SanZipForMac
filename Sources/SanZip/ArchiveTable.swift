import AppKit
import SwiftUI
import UniformTypeIdentifiers
import SanZipCore

// Finder chooses the final URL, including any name change at drop time.
// No archive data is extracted when a drag starts or is cancelled.
final class ArchivePromise: NSObject, NSFilePromiseProviderDelegate, Sendable {
    let archive: ArchiveIndex
    let item: ArchiveItem
    let password: String?

    init(archive: ArchiveIndex, item: ArchiveItem, password: String?) {
        self.archive = archive
        self.item = item
        self.password = password
    }

    @MainActor func provider() -> NSFilePromiseProvider {
        let ext = (item.name as NSString).pathExtension
        let type = UTType(filenameExtension: ext) ?? .data
        let content: UTType = item.isFolder ? .folder : (type.conforms(to: .data) ? type : .data)
        let provider = NSFilePromiseProvider(fileType: content.identifier, delegate: self)
        provider.userInfo = self // The provider's delegate property is weak.
        return provider
    }

    @MainActor func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType type: String) -> String {
        item.name
    }

    private struct Callback: @unchecked Sendable {
        let finish: (Error?) -> Void
    }

    nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                                         completionHandler: @escaping (Error?) -> Void) {
        let callback = Callback(finish: completionHandler)
        Task {
            do {
                try await SevenZip().export(item, from: archive, to: url, password: password)
                callback.finish(nil)
            } catch {
                callback.finish(error)
            }
        }
    }
}

private final class Listing: NSTableView {
    var preview: (() -> Void)?
    var removeSelection: (() -> Void)?
    var rename: (() -> Void)?
    var buildMenu: (() -> NSMenu?)?

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
            if event.keyCode == 51 || event.keyCode == 117 { removeSelection?(); return }
            if event.keyCode == 36 { rename?(); return }
        }
        if event.keyCode == 49, event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            if !event.isARepeat { preview?() }
            return
        }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0 else { return nil }
        if !selectedRowIndexes.contains(row) { selectRowIndexes([row], byExtendingSelection: false) }
        return buildMenu?()
    }
}

struct ArchiveTable: NSViewRepresentable {
    let model: Workspace
    let archive: ArchiveIndex
    let items: [ArchiveItem]
    let selected: Set<String>
    let searching: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = Listing()
        let coordinator = context.coordinator
        table.style = .inset
        table.backgroundColor = .clear
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = false
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        for (title, width) in [("名称", 360.0), ("大小", 100.0), ("修改时间", 150.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(title))
            column.title = title
            column.minWidth = title == "名称" ? 210 : width
            column.width = width
            column.resizingMask = title == "名称" ? [.autoresizingMask, .userResizingMask] : []
            table.addTableColumn(column)
        }
        table.dataSource = coordinator
        table.delegate = coordinator
        table.target = coordinator
        table.doubleAction = #selector(Coordinator.openSelection)
        table.preview = { [weak model] in model?.togglePreview() }
        table.removeSelection = { [weak model] in model?.requestRemoval() }
        table.rename = { [weak model] in model?.requestRename() }
        table.buildMenu = { [weak coordinator] in coordinator?.menu() }
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.setDraggingSourceOperationMask([], forLocal: true)
        let view = NSScrollView()
        view.drawsBackground = false
        view.hasVerticalScroller = true
        view.autohidesScrollers = true
        view.documentView = table
        return view
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        guard let table = view.documentView as? NSTableView else { return }
        let coordinator = context.coordinator
        let reload = !coordinator.loaded || coordinator.parent.items != items || coordinator.parent.searching != searching
        coordinator.parent = self
        coordinator.updating = true
        defer { coordinator.updating = false }
        if reload {
            coordinator.loaded = true
            table.rowHeight = searching ? 42 : 31
            table.reloadData()
            if !items.isEmpty { table.scrollRowToVisible(0) }
        }
        let rows = IndexSet(items.indices.filter { selected.contains(items[$0].path) })
        if rows != table.selectedRowIndexes { table.selectRowIndexes(rows, byExtendingSelection: false) }
    }

    @MainActor final class Coordinator: NSObject, NSTableViewDelegate, NSTableViewDataSource {
        var parent: ArchiveTable
        var loaded = false
        var updating = false
        var model: Workspace { parent.model }
        init(_ parent: ArchiveTable) { self.parent = parent }
        func numberOfRows(in tableView: NSTableView) -> Int { parent.items.count }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let column, parent.items.indices.contains(row) else { return nil }
            let item = parent.items[row]
            let cell = AnyView(cell(item, column.title))
            if let view = tableView.makeView(withIdentifier: column.identifier, owner: self) as? NSHostingView<AnyView> {
                view.rootView = cell
                return view
            }
            let view = NSHostingView(rootView: cell)
            view.identifier = column.identifier
            view.sizingOptions = []
            return view
        }

        @ViewBuilder private func cell(_ item: ArchiveItem, _ column: String) -> some View {
            switch column {
            case "名称":
                HStack(spacing: 9) {
                    FileGlyph(name: item.name, folder: item.isFolder)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).lineLimit(1).truncationMode(.middle)
                        if parent.searching && !item.parent.isEmpty {
                            Text(item.parent).lineLimit(1).truncationMode(.head).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if item.encrypted { Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.secondary) }
                }.frame(maxWidth: .infinity, alignment: .leading).help(item.path)
            case "大小":
                Text(item.size.map(byteLabel) ?? "大小未知").foregroundStyle(.secondary)
                    .monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
            default:
                Text(item.modified).foregroundStyle(.secondary).monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating, let table = notification.object as? NSTableView else { return }
            model.selection = Set(table.selectedRowIndexes.compactMap { row in
                parent.items.indices.contains(row) ? parent.items[row].path : nil
            })
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard !model.busy, model.passwordRequest == nil, parent.items.indices.contains(row) else { return nil }
            if parent.archive.encrypted && model.archivePassword == nil {
                model.run(.unlockDrag)
                return nil
            }
            return ArchivePromise(archive: parent.archive, item: parent.items[row], password: model.archivePassword).provider()
        }

        private var single: ArchiveItem? {
            guard model.selection.count == 1 else { return nil }
            return parent.items.first { model.selection.contains($0.path) }
        }

        @objc func openSelection() {
            if let item = single, item.isFolder { model.navigate(to: item.path) }
            else if !model.selection.isEmpty { extractSelection() }
        }

        @objc private func preview() { model.togglePreview() }
        @objc private func hashFile() { if let single { model.run(.hashMember(single)) } }
        @objc private func extractSelection() { model.chooseDestination(for: model.selection) }
        @objc private func rename() { model.requestRename() }
        @objc private func removeSelection() { model.requestRemoval() }
        @objc private func addFiles() { model.chooseAddition() }

        func menu() -> NSMenu {
            let menu = NSMenu()
            func add(_ title: String, _ action: Selector) {
                menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
            }
            if let item = single {
                if item.isFolder {
                    add("打开文件夹", #selector(openSelection))
                } else {
                    add("快速预览", #selector(preview))
                    add("校验文件哈希", #selector(hashFile))
                }
            }
            add("解压所选…", #selector(extractSelection))
            if parent.archive.editRestriction == nil {
                menu.addItem(.separator())
                add("添加到当前目录…", #selector(addFiles))
                if single != nil { add("重命名…", #selector(rename)) }
                add("从压缩包删除…", #selector(removeSelection))
            }
            return menu
        }
    }
}
