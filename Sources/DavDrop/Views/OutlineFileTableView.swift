import AppKit
import SwiftUI

/// 原生多列可展开大纲表格（表头右键选列、悬停自动展开、原地改名、表内拖拽移动/复制、⌘V 粘贴上传）
struct OutlineFileTableView: NSViewRepresentable {
    let appState: AppState
    let treeRevision: Int
    let searchText: String
    let sortKey: FileSortKey
    let sortAscending: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(appState: appState)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        // 透出窗口底色；系统列表自带底色在深色模式下会与底栏不一致
        scrollView.drawsBackground = false

        let outlineView = DavOutlineView()
        outlineView.keyHandler = { [weak coordinator = context.coordinator] event in
            coordinator?.handleKeyDown(event) ?? false
        }
        outlineView.dragEndedHandler = { [weak coordinator = context.coordinator] in
            coordinator?.endDragFeedback()
        }
        outlineView.style = .inset
        outlineView.backgroundColor = .clear
        outlineView.selectionHighlightStyle = .regular
        outlineView.rowHeight = 28
        outlineView.intercellSpacing = NSSize(width: 6, height: 0)
        outlineView.indentationPerLevel = 16
        outlineView.allowsMultipleSelection = true
        outlineView.allowsEmptySelection = true
        outlineView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle

        let nameCol = NSTableColumn(identifier: ColumnID.name)
        nameCol.title = "文件名"
        nameCol.width = 280
        nameCol.minWidth = 140
        nameCol.resizingMask = [.autoresizingMask, .userResizingMask]
        nameCol.sortDescriptorPrototype = NSSortDescriptor(key: FileSortKey.name.rawValue, ascending: true)

        let sizeCol = NSTableColumn(identifier: ColumnID.size)
        sizeCol.title = "大小"
        sizeCol.headerCell.alignment = .right
        sizeCol.width = 84
        sizeCol.minWidth = 56
        sizeCol.maxWidth = 140
        sizeCol.resizingMask = .userResizingMask
        sizeCol.sortDescriptorPrototype = NSSortDescriptor(key: FileSortKey.size.rawValue, ascending: true)

        let dateCol = NSTableColumn(identifier: ColumnID.date)
        dateCol.title = "修改日期"
        dateCol.width = 148
        dateCol.minWidth = 110
        dateCol.maxWidth = 220
        dateCol.resizingMask = .userResizingMask
        dateCol.sortDescriptorPrototype = NSSortDescriptor(key: FileSortKey.date.rawValue, ascending: false)

        let kindCol = NSTableColumn(identifier: ColumnID.kind)
        kindCol.title = "种类"
        kindCol.width = 90
        kindCol.minWidth = 60
        kindCol.maxWidth = 180
        kindCol.resizingMask = .userResizingMask
        kindCol.sortDescriptorPrototype = NSSortDescriptor(key: FileSortKey.kind.rawValue, ascending: true)
        kindCol.isHidden = true

        outlineView.addTableColumn(nameCol)
        outlineView.addTableColumn(sizeCol)
        outlineView.addTableColumn(dateCol)
        outlineView.addTableColumn(kindCol)
        outlineView.outlineTableColumn = nameCol

        // 在添加列并设置默认隐藏状态后再启用列宽/可见性自动保存
        outlineView.autosaveName = "DavDropOutlineColumnsV6"
        outlineView.autosaveTableColumns = true

        outlineView.dataSource = context.coordinator
        outlineView.delegate = context.coordinator
        outlineView.target = context.coordinator
        outlineView.doubleAction = #selector(Coordinator.handleDoubleClick(_:))

        // 同时支持外部访达文件拖入上传 + 表内远程文件拖拽移动/复制
        outlineView.registerForDraggedTypes([.fileURL, Coordinator.internalPasteboardType])
        outlineView.setDraggingSourceOperationMask([.move, .copy], forLocal: true)

        let contextMenu = NSMenu()
        contextMenu.delegate = context.coordinator
        outlineView.menu = contextMenu

        let headerMenu = NSMenu()
        headerMenu.delegate = context.coordinator
        outlineView.headerView?.menu = headerMenu
        context.coordinator.headerMenu = headerMenu

        scrollView.documentView = outlineView
        context.coordinator.outlineView = outlineView
        context.coordinator.syncFromState(
            revision: treeRevision,
            searchText: searchText,
            sortKey: sortKey,
            sortAscending: sortAscending,
            force: true
        )
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.appState = appState
        context.coordinator.syncFromState(
            revision: treeRevision,
            searchText: searchText,
            sortKey: sortKey,
            sortAscending: sortAscending,
            force: false
        )
    }

    enum ColumnID {
        static let name = NSUserInterfaceItemIdentifier("name")
        static let size = NSUserInterfaceItemIdentifier("size")
        static let date = NSUserInterfaceItemIdentifier("date")
        static let kind = NSUserInterfaceItemIdentifier("kind")
    }

    final class OutlineNode: NSObject {
        var item: RemoteItem
        var children: [AnyObject] = []

        init(item: RemoteItem) {
            self.item = item
        }
    }

    final class LoadingPlaceholderNode: NSObject {
        let parentPath: String

        init(parentPath: String) {
            self.parentPath = parentPath
        }
    }

    /// 名称列单元格：响应系统蓝选中状态，确保搜索路径后缀反白清晰（图标使用 macOS 原生彩色图标，不染色）
    final class NameTableCellView: NSTableCellView {
        var displayItem: RemoteItem?
        var showsParentPath: Bool = false

        override var backgroundStyle: NSView.BackgroundStyle {
            didSet {
                refreshAppearanceForSelection()
            }
        }

        func refreshAppearanceForSelection() {
            let emphasized = backgroundStyle == .emphasized

            guard let textField, let item = displayItem, !textField.isEditable else { return }
            let font = NSFont.systemFont(ofSize: 13)
            if showsParentPath {
                let text = NSMutableAttributedString(
                    string: item.name,
                    attributes: [
                        .foregroundColor: emphasized ? NSColor.white : NSColor.labelColor,
                        .font: font,
                    ]
                )
                text.append(NSAttributedString(
                    string: "  " + item.parentPath,
                    attributes: [
                        .foregroundColor: emphasized ? NSColor.white.withAlphaComponent(0.78) : NSColor.secondaryLabelColor,
                        .font: NSFont.systemFont(ofSize: 11.5),
                    ]
                ))
                textField.attributedStringValue = text
            } else {
                textField.font = font
                textField.textColor = .labelColor
                textField.stringValue = item.name
            }
        }
    }

    final class DavOutlineView: NSOutlineView {
        var keyHandler: ((NSEvent) -> Bool)?
        var dragEndedHandler: (() -> Void)?

        /// 没有横向滚动条，列总宽超出时收窄名称列，避免右侧列被裁掉
        override func tile() {
            super.tile()
            guard let nameColumn = outlineTableColumn, let visibleWidth = enclosingScrollView?.contentView.bounds.width, visibleWidth > 0
            else { return }
            let fitted = max(nameColumn.minWidth, nameColumn.width - (frame.width - visibleWidth))
            if fitted < nameColumn.width {
                nameColumn.width = fitted
            }
        }

        override func keyDown(with event: NSEvent) {
            if let keyHandler, keyHandler(event) {
                return
            }
            super.keyDown(with: event)
        }

        /// 正悬停在列表上的拖拽
        private var hoveringDrag: (any NSDraggingInfo)?

        /// 列表刷新会清掉拖放目标行的高亮，而鼠标不动时系统不会重新判断目标；
        /// 这里按当前位置重新进入一次，高亮的显示和清除仍由系统管理
        func restoreDropHighlight() {
            guard let hoveringDrag else { return }
            super.draggingExited(hoveringDrag)
            _ = super.draggingEntered(hoveringDrag)
        }

        override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
            hoveringDrag = sender
            return super.draggingEntered(sender)
        }

        override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            hoveringDrag = nil
            return super.performDragOperation(sender)
        }

        override func draggingExited(_ sender: (any NSDraggingInfo)?) {
            hoveringDrag = nil
            dragEndedHandler?()
            super.draggingExited(sender)
        }

        /// 不能调用 super：NSOutlineView 没有实现这个可选方法，调用会抛异常导致闪退
        override func draggingEnded(_ sender: any NSDraggingInfo) {
            hoveringDrag = nil
            dragEndedHandler?()
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate, NSTextFieldDelegate {
        static let internalPasteboardType = NSPasteboard.PasteboardType("com.davdrop.remote-item-path")

        var appState: AppState
        weak var outlineView: DavOutlineView?
        weak var headerMenu: NSMenu?

        private var nodesByPath: [String: OutlineNode] = [:]
        private var rootNodes: [OutlineNode] = []
        private var lastRevision: Int = -1
        private var lastSearchText: String = ""
        private var lastSortKey: FileSortKey = .name
        private var lastSortAscending: Bool = true
        private var isSyncingSelection = false
        private var isProgrammaticExpandCollapse = false

        private var contextTargetItems: [RemoteItem] = []
        private var contextSingleNode: OutlineNode?

        // 悬停自动展开（Spring-Loaded Folders）状态
        private var springHoverPath: String?
        private var springTask: Task<Void, Never>?

        // 表内原地重命名当前目标
        private var inlineRenamingItem: RemoteItem?

        init(appState: AppState) {
            self.appState = appState
        }

        // MARK: 增量同步树结构

        func syncFromState(
            revision: Int,
            searchText: String,
            sortKey: FileSortKey,
            sortAscending: Bool,
            force: Bool
        ) {
            guard force
                || revision != lastRevision
                || searchText != lastSearchText
                || sortKey != lastSortKey
                || sortAscending != lastSortAscending
            else { return }

            lastRevision = revision
            lastSearchText = searchText
            lastSortKey = sortKey
            lastSortAscending = sortAscending

            guard let outlineView else { return }

            let expectedDescriptor = NSSortDescriptor(key: sortKey.rawValue, ascending: sortAscending)
            if outlineView.sortDescriptors.first?.key != expectedDescriptor.key
                || outlineView.sortDescriptors.first?.ascending != expectedDescriptor.ascending
            {
                outlineView.sortDescriptors = [expectedDescriptor]
            }

            let savedSelectedPaths = Set(appState.selectedItems.map(\.path))
            let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

            var nextNodesByPath: [String: OutlineNode] = [:]

            func obtainNode(for item: RemoteItem) -> OutlineNode {
                if let existing = nodesByPath[item.path] {
                    existing.item = item
                    nextNodesByPath[item.path] = existing
                    return existing
                }
                let created = OutlineNode(item: item)
                nextNodesByPath[item.path] = created
                return created
            }

            if keyword.isEmpty {
                func buildChildren(of dirPath: String) -> [AnyObject] {
                    if appState.loadingPaths.contains(dirPath) && appState.childrenByPath[dirPath] == nil {
                        return [LoadingPlaceholderNode(parentPath: dirPath)]
                    }
                    let sorted = appState.sortedChildren(of: dirPath)
                    return sorted.map { item in
                        let node = obtainNode(for: item)
                        if item.isDirectory {
                            if appState.expandedPaths.contains(item.path) || appState.childrenByPath[item.path] != nil {
                                node.children = buildChildren(of: item.path)
                            } else {
                                node.children = []
                            }
                        } else {
                            node.children = []
                        }
                        return node
                    }
                }

                let topObjects = buildChildren(of: appState.currentPath)
                rootNodes = topObjects.compactMap { $0 as? OutlineNode }
            } else {
                var matched: [RemoteItem] = []
                var seen = Set<String>()
                for (_, list) in appState.childrenByPath {
                    for item in list where item.name.lowercased().contains(keyword) {
                        if seen.insert(item.path).inserted {
                            matched.append(item)
                        }
                    }
                }
                let sortedMatched = appState.sortItems(matched)
                rootNodes = sortedMatched.map { item in
                    let node = obtainNode(for: item)
                    node.children = []
                    return node
                }
            }

            nodesByPath = nextNodesByPath

            isSyncingSelection = true
            isProgrammaticExpandCollapse = true
            outlineView.reloadData()

            if keyword.isEmpty {
                let orderedExpanded = appState.expandedPaths.sorted { $0.count < $1.count }
                for path in orderedExpanded {
                    if let node = nodesByPath[path], !outlineView.isItemExpanded(node) {
                        outlineView.expandItem(node)
                    }
                }
                for (path, node) in nodesByPath where !appState.expandedPaths.contains(path) {
                    if outlineView.isItemExpanded(node) {
                        outlineView.collapseItem(node)
                    }
                }
            }

            var indexSet = IndexSet()
            for row in 0..<outlineView.numberOfRows {
                if let node = outlineView.item(atRow: row) as? OutlineNode,
                   savedSelectedPaths.contains(node.item.path)
                {
                    indexSet.insert(row)
                }
            }
            outlineView.selectRowIndexes(indexSet, byExtendingSelection: false)
            isProgrammaticExpandCollapse = false
            isSyncingSelection = false

            // 重新判断目标会改动界面状态，要等这次视图更新结束
            DispatchQueue.main.async { [weak outlineView] in
                outlineView?.restoreDropHighlight()
            }
        }

        // MARK: NSOutlineViewDataSource

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            if item == nil { return rootNodes.count }
            if let node = item as? OutlineNode { return node.children.count }
            return 0
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            if item == nil { return rootNodes[index] }
            if let node = item as? OutlineNode { return node.children[index] }
            fatalError("Unexpected outline child request")
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            guard lastSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return false
            }
            return (item as? OutlineNode)?.item.isDirectory ?? false
        }

        func outlineView(_ outlineView: NSOutlineView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard let descriptor = outlineView.sortDescriptors.first,
                  let keyStr = descriptor.key,
                  let newKey = FileSortKey(rawValue: keyStr)
            else { return }
            appState.sortKey = newKey
            appState.sortAscending = descriptor.ascending
        }

        /// 表内拖拽起始：写入被拖拽远程条目的路径
        func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
            guard let node = item as? OutlineNode else { return nil }
            let pbItem = NSPasteboardItem()
            pbItem.setString(node.item.path, forType: Self.internalPasteboardType)
            return pbItem
        }

        // MARK: NSOutlineViewDelegate

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let colId = tableColumn?.identifier else { return nil }

            if item is LoadingPlaceholderNode {
                guard colId == ColumnID.name else { return nil }
                let id = NSUserInterfaceItemIdentifier("LoadingCell")
                let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                    let view = NSTableCellView()
                    view.identifier = id
                    let spinner = NSProgressIndicator()
                    spinner.style = .spinning
                    spinner.controlSize = .small
                    spinner.translatesAutoresizingMaskIntoConstraints = false
                    spinner.startAnimation(nil)

                    let label = NSTextField(labelWithString: "正在加载...")
                    label.font = .systemFont(ofSize: 12)
                    label.textColor = .secondaryLabelColor
                    label.translatesAutoresizingMaskIntoConstraints = false

                    view.addSubview(spinner)
                    view.addSubview(label)
                    view.textField = label
                    NSLayoutConstraint.activate([
                        spinner.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 2),
                        spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                        label.leadingAnchor.constraint(equalTo: spinner.trailingAnchor, constant: 6),
                        label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                    ])
                    return view
                }()
                return cell
            }

            guard let node = item as? OutlineNode else { return nil }
            let remote = node.item

            switch colId {
            case ColumnID.name:
                let id = NSUserInterfaceItemIdentifier("NameCell")
                let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? NameTableCellView) ?? {
                    let view = NameTableCellView()
                    view.identifier = id

                    let iconView = NSImageView()
                    iconView.translatesAutoresizingMaskIntoConstraints = false
                    iconView.imageScaling = .scaleProportionallyDown

                    let textField = NSTextField(labelWithString: "")
                    textField.translatesAutoresizingMaskIntoConstraints = false
                    textField.font = .systemFont(ofSize: 13)
                    textField.textColor = .labelColor
                    textField.lineBreakMode = .byTruncatingMiddle
                    textField.isEditable = false
                    textField.isBezeled = false
                    textField.drawsBackground = false

                    view.addSubview(iconView)
                    view.addSubview(textField)
                    view.imageView = iconView
                    view.textField = textField

                    NSLayoutConstraint.activate([
                        iconView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 2),
                        iconView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                        iconView.widthAnchor.constraint(equalToConstant: 16),
                        iconView.heightAnchor.constraint(equalToConstant: 16),
                        textField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
                        textField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
                        textField.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                    ])
                    return view
                }()
                cell.imageView?.image = FileIconCache.shared.icon(for: remote, size: 16)
                cell.displayItem = remote
                cell.showsParentPath = !lastSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                cell.textField?.isEditable = false
                cell.textField?.delegate = self
                cell.refreshAppearanceForSelection()
                cell.toolTip = remote.path
                return cell

            case ColumnID.size:
                return makeTextCell(
                    in: outlineView,
                    id: "SizeCell",
                    text: remote.formattedSize,
                    alignment: .right,
                    monospacedDigits: true
                )

            case ColumnID.date:
                return makeTextCell(
                    in: outlineView,
                    id: "DateCell",
                    text: remote.formattedDate,
                    alignment: .left,
                    monospacedDigits: true
                )

            case ColumnID.kind:
                return makeTextCell(
                    in: outlineView,
                    id: "KindCell",
                    text: FileIconCache.shared.kindDescription(for: remote),
                    alignment: .left,
                    monospacedDigits: false
                )

            default:
                return nil
            }
        }

        private func makeTextCell(
            in outlineView: NSOutlineView,
            id: String,
            text: String,
            alignment: NSTextAlignment,
            monospacedDigits: Bool
        ) -> NSTableCellView {
            let identifier = NSUserInterfaceItemIdentifier(id)
            let cell = (outlineView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView) ?? {
                let view = NSTableCellView()
                view.identifier = identifier
                let label = NSTextField(labelWithString: "")
                label.translatesAutoresizingMaskIntoConstraints = false
                label.font = monospacedDigits
                    ? .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
                    : .systemFont(ofSize: 12)
                label.textColor = .secondaryLabelColor
                label.alignment = alignment
                label.lineBreakMode = .byTruncatingTail
                view.addSubview(label)
                view.textField = label
                NSLayoutConstraint.activate([
                    label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 2),
                    label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
                    label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                ])
                return view
            }()
            cell.textField?.stringValue = text
            return cell
        }

        func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
            item is OutlineNode
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard !isSyncingSelection, let outlineView else { return }
            appState.selectedItems = outlineView.selectedRowIndexes.compactMap { row in
                (outlineView.item(atRow: row) as? OutlineNode)?.item
            }
        }

        func outlineViewItemWillExpand(_ notification: Notification) {
            guard !isProgrammaticExpandCollapse,
                  let node = notification.userInfo?["NSObject"] as? OutlineNode,
                  node.item.isDirectory
            else { return }
            if appState.childrenByPath[node.item.path] == nil {
                node.children = [LoadingPlaceholderNode(parentPath: node.item.path)]
            }
            appState.handleDirectoryExpanded(node.item.path)
        }

        func outlineViewItemDidCollapse(_ notification: Notification) {
            guard !isProgrammaticExpandCollapse,
                  let node = notification.userInfo?["NSObject"] as? OutlineNode,
                  node.item.isDirectory
            else { return }
            appState.handleDirectoryCollapsed(node.item.path)
        }

        // MARK: 表内原地重命名（按 Return、右键重命名或工具栏「操作 -> 重命名」）

        func beginInlineRename(row: Int) {
            guard let outlineView,
                  row >= 0,
                  let node = outlineView.item(atRow: row) as? OutlineNode,
                  let cell = outlineView.view(atColumn: 0, row: row, makeIfNecessary: false) as? NameTableCellView,
                  let textField = cell.textField
            else { return }

            inlineRenamingItem = node.item
            textField.stringValue = node.item.name
            textField.textColor = .labelColor
            textField.isEditable = true
            textField.isBordered = true
            textField.drawsBackground = true
            textField.backgroundColor = .textBackgroundColor
            outlineView.window?.makeFirstResponder(textField)

            // 选中文件名主体（保留扩展名不误删，与访达行为一致）
            if let editor = textField.currentEditor() {
                let name = node.item.name as NSString
                if !node.item.isDirectory {
                    let extLen = name.pathExtension.count
                    if extLen > 0 && name.length > extLen + 1 {
                        editor.selectedRange = NSRange(location: 0, length: name.length - extLen - 1)
                    } else {
                        editor.selectAll(nil)
                    }
                } else {
                    editor.selectAll(nil)
                }
            }
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let textField = obj.object as? NSTextField else { return }
            let targetItem = inlineRenamingItem
            inlineRenamingItem = nil

            textField.isEditable = false
            textField.isBordered = false
            textField.drawsBackground = false

            let cell = textField.superview as? NameTableCellView
            guard let item = targetItem else { return }
            let movement = (obj.userInfo?["NSTextMovement"] as? Int) ?? 0
            if movement == NSTextMovement.cancel.rawValue {
                cell?.refreshAppearanceForSelection()
                return
            }
            let proposed = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if proposed.isEmpty || proposed.contains("/") || proposed == item.name {
                cell?.refreshAppearanceForSelection()
                return
            }
            Task { await appState.rename(item: item, to: proposed) }
        }

        // MARK: 双击与键盘快捷键

        @objc func handleDoubleClick(_ sender: NSOutlineView) {
            let row = sender.clickedRow
            guard row >= 0, let node = sender.item(atRow: row) as? OutlineNode else { return }
            if node.item.isDirectory {
                if sender.isItemExpanded(node) {
                    sender.collapseItem(node)
                } else {
                    sender.expandItem(node)
                }
            } else {
                appState.downloadItems([node.item])
            }
        }

        func handleKeyDown(_ event: NSEvent) -> Bool {
            // 只比较修饰键：方向键事件自带 function / numericPad 标记，按全部标记比较永远不等于 .command
            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])

            // ⌘⌫ 删除选中项
            if flags == .command && event.keyCode == 51 {
                if !appState.selectedItems.isEmpty {
                    appState.requestDelete(appState.selectedItems)
                    return true
                }
            }
            // ⌘↓ 进入选中的单个文件夹
            if flags == .command && event.keyCode == 125 {
                if appState.selectedItems.count == 1, let single = appState.selectedItems.first, single.isDirectory {
                    appState.navigate(to: single.path)
                    return true
                }
            }
            // ⌘↑ 返回上级目录
            if flags == .command && event.keyCode == 126 {
                appState.goUp()
                return true
            }
            // ⌘V 从访达粘贴上传
            if flags == .command && event.charactersIgnoringModifiers?.lowercased() == "v" {
                appState.pasteFilesFromClipboard()
                return true
            }
            // Return 原地重命名单个选中项
            if flags.isEmpty && event.keyCode == 36 {
                if let outlineView, outlineView.selectedRowIndexes.count == 1, let row = outlineView.selectedRowIndexes.first {
                    beginInlineRename(row: row)
                    return true
                }
            }
            return false
        }

        // MARK: 原生拖拽（外部文件上传 + 内部移动/复制 + 悬停 0.6s 自动展开文件夹）

        /// 拖拽离开列表或结束时，收起自动展开计时与上传目标提示
        func endDragFeedback() {
            cancelSpringLoadTimer()
            appState.uploadDropTarget = nil
        }

        private func cancelSpringLoadTimer() {
            springTask?.cancel()
            springTask = nil
            springHoverPath = nil
        }

        private func scheduleSpringLoadIfNeeded(node: OutlineNode, in outlineView: NSOutlineView) {
            guard appState.store.preferences.springLoadedFolders,
                  node.item.isDirectory,
                  !outlineView.isItemExpanded(node)
            else {
                cancelSpringLoadTimer()
                return
            }

            let targetPath = node.item.path
            guard springHoverPath != targetPath else { return }
            cancelSpringLoadTimer()
            springHoverPath = targetPath

            springTask = Task { [weak outlineView, weak node] in
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled, let outlineView, let node else { return }
                if !outlineView.isItemExpanded(node) {
                    outlineView.expandItem(node)
                }
            }
        }

        /// 拖放目标目录：文件夹为其自身，文件为所在目录，空白处为当前目录
        private func uploadDirectory(for item: Any?) -> String {
            guard let node = item as? OutlineNode else { return appState.currentPath }
            return node.item.isDirectory ? node.item.path : node.item.parentPath
        }

        func outlineView(
            _ outlineView: NSOutlineView,
            validateDrop info: any NSDraggingInfo,
            proposedItem item: Any?,
            proposedChildIndex index: Int
        ) -> NSDragOperation {
            guard appState.connectedServer != nil else { return [] }
            let pasteboard = info.draggingPasteboard

            let isInternal = pasteboard.types?.contains(Self.internalPasteboardType) == true
            let isExternalFiles = !isInternal
                && pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])

            guard isInternal || isExternalFiles else {
                endDragFeedback()
                return []
            }

            if isExternalFiles {
                let target = uploadDirectory(for: item)
                if appState.uploadDropTarget != target {
                    appState.uploadDropTarget = target
                }
            }

            if let node = item as? OutlineNode {
                if node.item.isDirectory {
                    outlineView.setDropItem(node, dropChildIndex: NSOutlineViewDropOnItemIndex)
                    scheduleSpringLoadIfNeeded(node: node, in: outlineView)
                } else {
                    cancelSpringLoadTimer()
                    let parentNode = outlineView.parent(forItem: node)
                    outlineView.setDropItem(parentNode, dropChildIndex: NSOutlineViewDropOnItemIndex)
                }
            } else {
                cancelSpringLoadTimer()
                outlineView.setDropItem(nil, dropChildIndex: NSOutlineViewDropOnItemIndex)
            }

            if isInternal {
                return NSEvent.modifierFlags.contains(.option) ? .copy : .move
            }
            return .copy
        }

        func outlineView(
            _ outlineView: NSOutlineView,
            acceptDrop info: any NSDraggingInfo,
            item: Any?,
            childIndex index: Int
        ) -> Bool {
            endDragFeedback()
            let pasteboard = info.draggingPasteboard
            let targetDir = uploadDirectory(for: item)

            // 1. 表内远程条目拖拽移动或按住 Option 复制
            if let pbItems = pasteboard.pasteboardItems {
                let paths = pbItems.compactMap { $0.string(forType: Self.internalPasteboardType) }
                if !paths.isEmpty {
                    let remoteItems = paths.compactMap { nodesByPath[$0]?.item }
                    guard !remoteItems.isEmpty else { return false }
                    let isCopy = NSEvent.modifierFlags.contains(.option)
                    Task { await appState.moveOrCopyRemoteItems(remoteItems, to: targetDir, isCopy: isCopy) }
                    return true
                }
            }

            // 2. 外部访达文件/文件夹拖入上传
            guard let urls = pasteboard.readObjects(
                forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]
            ) as? [URL], !urls.isEmpty else {
                return false
            }

            appState.startUpload(localURLs: urls, targetDir: targetDir)
            return true
        }

        // MARK: 表头右键选列菜单 & 文件列表右键菜单

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let outlineView else { return }

            if menu === headerMenu {
                for column in outlineView.tableColumns {
                    let item = NSMenuItem(
                        title: column.title,
                        action: #selector(toggleTableColumn(_:)),
                        keyEquivalent: ""
                    )
                    item.target = self
                    item.representedObject = column
                    item.state = column.isHidden ? .off : .on
                    item.isEnabled = column.identifier != ColumnID.name
                    menu.addItem(item)
                }
                return
            }

            let clickedRow = outlineView.clickedRow
            let clickedNode = clickedRow >= 0 ? (outlineView.item(atRow: clickedRow) as? OutlineNode) : nil

            if let node = clickedNode {
                if !outlineView.selectedRowIndexes.contains(clickedRow) {
                    outlineView.selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: false)
                    appState.selectedItems = [node.item]
                }
                contextTargetItems = appState.selectedItems
                contextSingleNode = contextTargetItems.count == 1 ? node : nil
            } else {
                contextTargetItems = []
                contextSingleNode = nil
            }

            if let singleNode = contextSingleNode, singleNode.item.isDirectory {
                let expanded = outlineView.isItemExpanded(singleNode)
                addItem(to: menu, title: expanded ? "折叠文件夹" : "展开文件夹", action: #selector(menuToggleExpand))
                addItem(to: menu, title: "进入此目录", action: #selector(menuEnterFolder))
                menu.addItem(.separator())
                addItem(to: menu, title: "上传到此文件夹...", action: #selector(menuUploadToFolder))
                addItem(to: menu, title: "在此新建文件夹...", action: #selector(menuNewSubfolder))
                menu.addItem(.separator())
            }

            if !contextTargetItems.isEmpty {
                let dlTitle = contextTargetItems.count > 1 ? "下载选中的 \(contextTargetItems.count) 项..." : "下载..."
                addItem(to: menu, title: dlTitle, action: #selector(menuDownload))

                if contextTargetItems.count == 1 {
                    addItem(to: menu, title: "重命名", action: #selector(menuRename))
                    addItem(to: menu, title: "复制远程地址", action: #selector(menuCopyURL))
                }

                menu.addItem(.separator())
                let delTitle = contextTargetItems.count > 1 ? "删除选中的 \(contextTargetItems.count) 项" : "删除"
                addItem(to: menu, title: delTitle, action: #selector(menuDelete))
            } else {
                addItem(to: menu, title: "上传到当前目录...", action: #selector(menuUploadRoot))
                addItem(to: menu, title: "粘贴上传剪贴板文件", action: #selector(menuPasteUpload))
                addItem(to: menu, title: "新建文件夹...", action: #selector(menuNewRootFolder))
                menu.addItem(.separator())
                addItem(to: menu, title: "刷新", action: #selector(menuRefresh))
            }
        }

        @objc private func toggleTableColumn(_ sender: NSMenuItem) {
            guard let column = sender.representedObject as? NSTableColumn,
                  column.identifier != ColumnID.name
            else { return }
            column.isHidden.toggle()
        }

        private func addItem(to menu: NSMenu, title: String, action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }

        @objc private func menuToggleExpand() {
            guard let outlineView, let node = contextSingleNode else { return }
            if outlineView.isItemExpanded(node) {
                outlineView.collapseItem(node)
            } else {
                outlineView.expandItem(node)
            }
        }

        @objc private func menuEnterFolder() {
            guard let node = contextSingleNode else { return }
            appState.navigate(to: node.item.path)
        }

        @objc private func menuUploadToFolder() {
            guard let node = contextSingleNode else { return }
            appState.openUploadPicker(targetDir: node.item.path)
        }

        @objc private func menuNewSubfolder() {
            guard let node = contextSingleNode else { return }
            appState.presentNewFolderSheet(in: node.item.path)
        }

        @objc private func menuDownload() {
            appState.downloadItems(contextTargetItems)
        }

        @objc private func menuRename() {
            guard let outlineView, let node = contextSingleNode else { return }
            let row = outlineView.row(forItem: node)
            beginInlineRename(row: row)
        }

        @objc private func menuCopyURL() {
            guard let item = contextTargetItems.first else { return }
            appState.copyFullURL(for: item)
        }

        @objc private func menuDelete() {
            appState.requestDelete(contextTargetItems)
        }

        @objc private func menuUploadRoot() {
            appState.openUploadPicker(targetDir: appState.currentPath)
        }

        @objc private func menuPasteUpload() {
            appState.pasteFilesFromClipboard(targetDir: appState.currentPath)
        }

        @objc private func menuNewRootFolder() {
            appState.presentNewFolderSheet(in: appState.currentPath)
        }

        @objc private func menuRefresh() {
            Task { await appState.refresh() }
        }
    }
}
